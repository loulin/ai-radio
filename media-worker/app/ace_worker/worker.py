from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import shutil
import subprocess
import tempfile
import time
import wave
from abc import ABC, abstractmethod
from contextlib import asynccontextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any, AsyncIterator

import httpx
import numpy as np

from app.storage.audio_store import AudioStore

logger = logging.getLogger("ai-radio.ace-worker")


@dataclass
class GenerationResult:
    wav_path: Path
    title: str
    actual_duration_sec: float
    seed: int
    bpm: int
    musical_key: str
    tags: list[str]


class ACEMusicBackend(ABC):
    @abstractmethod
    async def generate(self, task: dict[str, Any], out_dir: Path) -> GenerationResult: ...


def _synthesize_mock_wav(wav_path: Path, dur: int, seed: int) -> None:
    rng = np.random.default_rng(seed)
    sr = 48000
    t = np.linspace(0, dur, sr * dur, endpoint=False, dtype=np.float32)
    chords = [
        [220.0, 261.63, 329.63, 392.0, 493.88],
        [174.61, 220.0, 261.63, 329.63, 392.0],
        [196.0, 246.94, 293.66, 349.23, 440.0],
        [164.81, 196.0, 246.94, 293.66, 392.0],
    ]
    signal = np.zeros_like(t)
    seg_len = sr * 4
    for idx in range(0, len(t), seg_len):
        chord = chords[(idx // seg_len) % len(chords)]
        seg_t = t[idx : idx + seg_len]
        # Floating-point error at the endpoints can make sin() slightly negative;
        # clipping avoids NaN samples in the mock signal.
        env = np.clip(
            np.sin(np.pi * np.linspace(0, 1, len(seg_t), dtype=np.float32)),
            0.0,
            1.0,
        ) ** 0.5
        layer = np.zeros_like(seg_t)
        for freq in chord:
            detune = float(rng.uniform(-0.4, 0.4))
            layer += np.sin(2.0 * np.pi * (freq + detune) * seg_t)
        signal[idx : idx + seg_len] = (layer / (len(chord) * 2.2)) * env

    fade = min(sr * 2, len(signal) // 4)
    signal[:fade] *= np.linspace(0, 1, fade, dtype=np.float32)
    signal[-fade:] *= np.linspace(1, 0, fade, dtype=np.float32)

    pcm16 = (np.clip(signal, -1.0, 1.0) * 32767.0).astype(np.int16)
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(pcm16.tobytes())


class MockACEMusicBackend(ACEMusicBackend):
    """Generates warm, musical polyphonic ambient chords so end-to-end radio works offline."""

    async def generate(self, task: dict[str, Any], out_dir: Path) -> GenerationResult:
        prompt = str(task.get("prompt", "深夜电台"))
        target_dur = int(task.get("target_duration_sec", 30))
        dur = max(10, min(target_dur, 45))  # cap mock render length for fast local iteration
        seed = int(hashlib.sha256(prompt.encode("utf-8")).hexdigest()[:8], 16)

        # Simulate realistic GPU generation time (~2.5x realtime capped at 4s in mock mode)
        await asyncio.sleep(min(4.0, max(1.5, dur / 12.0)))

        wav_path = out_dir / f"{task['id']}.wav"
        await asyncio.to_thread(_synthesize_mock_wav, wav_path, dur, seed)

        short_title = prompt.strip().replace("\n", " ")[:24] or "深夜即兴曲"
        return GenerationResult(
            wav_path=wav_path,
            title=short_title,
            actual_duration_sec=float(dur),
            seed=seed,
            bpm=92,
            musical_key="A minor",
            tags=["ai-radio", "mock-ace"],
        )


class HttpACEMusicBackend(ACEMusicBackend):
    """Adapter for the official local ACE Music HTTP API (default port 23765)."""

    def __init__(
        self,
        base_url: str,
        *,
        delete_after_fetch: bool = True,
        http_client: httpx.AsyncClient | None = None,
        library_timeout_s: float = 15.0,
        trust_env: bool = False,
    ) -> None:
        self._base_url = base_url.rstrip("/")
        self._delete_after_fetch = delete_after_fetch
        self._http = http_client
        self._library_timeout_s = library_timeout_s
        self._trust_env = trust_env

    @asynccontextmanager
    async def _client(self) -> AsyncIterator[httpx.AsyncClient]:
        if self._http is not None:
            yield self._http
        else:
            async with httpx.AsyncClient(timeout=300.0, trust_env=self._trust_env) as client:
                yield client

    async def _delete_library_song(self, song_id: str | None, *, context: str) -> bool:
        """Delete only the song created by this call from the host ACE library.

        The ACE library keeps its own copy of every render; without this the host
        disk grows even though our storage quota evicts tracks. Never deletes any
        pre-existing user song: the id is always the session we just created.
        """
        if not self._delete_after_fetch or not song_id:
            return False
        try:
            async with self._client() as client:
                resp = await client.post(
                    f"{self._base_url}/api/library",
                    json={"action": "delete_song", "id": song_id},
                    timeout=self._library_timeout_s,
                )
        except Exception as exc:
            logger.warning(
                "ACE library cleanup failed for song %s (%s): %s", song_id, context, exc
            )
            return False
        if resp.is_success:
            logger.info("Deleted ACE library copy of song %s (%s)", song_id, context)
            return True
        logger.warning(
            "ACE library cleanup for song %s (%s) returned HTTP %s: %s",
            song_id,
            context,
            resp.status_code,
            (resp.text or "")[:200],
        )
        return False

    async def generate(self, task: dict[str, Any], out_dir: Path) -> GenerationResult:
        prompt = str(task.get("prompt", "")).strip()
        vocal = str(task.get("vocal_style") or "").strip()
        caption = f"{prompt}, {vocal} vocal" if vocal else prompt
        payload: dict[str, Any] = {
            "caption": caption[:2048],
            "lyrics": str(task.get("lyrics") or ""),
            "language": str(task.get("language") or "zh"),
            "duration": int(task.get("target_duration_sec", 60)),
            "streaming": True,
        }

        song_id: str | None = None
        try:
            async with self._client() as client:
                created = await client.post(f"{self._base_url}/api/sessions", json=payload)
                created.raise_for_status()
                song = created.json()
                song_id = str(song["id"])
                seen = 0
                metadata: dict[str, Any] = {}
                status = str(song.get("status") or "running")

                deadline = time.monotonic() + 600
                while status not in ("complete", "stopped", "failed", "paused"):
                    if time.monotonic() > deadline:
                        raise TimeoutError(
                            f"ACE Music song {song_id} did not finish in 10 minutes"
                        )
                    page_resp = await client.get(
                        f"{self._base_url}/api/sessions/{song_id}/events",
                        params={"since": seen},
                    )
                    page_resp.raise_for_status()
                    page = page_resp.json()
                    status = str(page.get("status") or status)
                    for event in page.get("events", []):
                        seen = max(seen, int(event.get("seq", 0)))
                        if event.get("event") == "metadata":
                            metadata = event.get("metadata") or {}
                        if event.get("event") == "error":
                            raise RuntimeError(
                                str(event.get("message") or "ACE Music generation failed")
                            )
                    if status in ("complete", "stopped", "failed", "paused"):
                        break
                    await asyncio.sleep(1.0)

                if status != "complete":
                    raise RuntimeError(f"ACE Music song {song_id} ended with status {status}")

                audio_resp = await client.get(f"{self._base_url}/api/sessions/{song_id}/flac")
                audio_resp.raise_for_status()
                flac_path = out_dir / f"{task['id']}.flac"
                flac_path.write_bytes(audio_resp.content)
        except Exception:
            # Best effort: a failed/aborted generation must not leave audio in the
            # host ACE library. Cleanup errors are logged and never mask the failure.
            await self._delete_library_song(song_id, context="generation failed")
            raise

        options = song.get("options") or {}
        seed_value = options.get("seed")
        seed = int(seed_value) if seed_value is not None else 0
        duration = float(metadata.get("duration") or task.get("target_duration_sec", 60))
        bpm = int(metadata.get("bpm") or 92)
        key = str(metadata.get("keyscale") or "C minor")
        result = GenerationResult(
            wav_path=flac_path,
            title=prompt[:24] or f"ACE Music {song_id[:8]}",
            actual_duration_sec=duration,
            seed=seed,
            bpm=bpm,
            musical_key=key,
            tags=["ace-music"],
        )

        # The audio is already on disk: a library cleanup failure must not lose it.
        await self._delete_library_song(song_id, context="fetched")
        return result


def transcode_to_opus_or_wav(wav_path: Path, out_dir: Path) -> tuple[Path, str]:
    """Transcode WAV to Opus 128kbps if ffmpeg is installed; otherwise keep WAV."""
    if shutil.which("ffmpeg"):
        opus_path = out_dir / f"{wav_path.stem}.opus"
        try:
            subprocess.run(
                [
                    "ffmpeg",
                    "-v",
                    "error",
                    "-y",
                    "-i",
                    str(wav_path),
                    "-c:a",
                    "libopus",
                    "-b:a",
                    "128k",
                    str(opus_path),
                ],
                check=True,
                capture_output=True,
            )
            return opus_path, "opus"
        except subprocess.CalledProcessError as exc:
            logger.warning("ffmpeg opus transcode failed, falling back to wav: %s", exc)
    return wav_path, "wav"


class ACEMusicWorkerLoop:
    def __init__(
        self,
        *,
        worker_id: str,
        control_plane_url: str,
        internal_token: str,
        store: AudioStore,
        backend: ACEMusicBackend,
        model_name: str = "ace-music-local",
        http_trust_env: bool = False,
    ) -> None:
        self._worker_id = worker_id
        self._control_plane_url = control_plane_url.rstrip("/")
        self._internal_token = internal_token
        self._store = store
        self._backend = backend
        self._model_name = model_name

        self._running = False
        self._active_request_id: str | None = None
        self._tasks: list[asyncio.Task[None]] = []
        self._http = httpx.AsyncClient(timeout=10.0, trust_env=http_trust_env)

    async def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._tasks = [
            asyncio.create_task(self._heartbeat_loop()),
            asyncio.create_task(self._poll_loop()),
        ]

    async def stop(self) -> None:
        self._running = False
        for t in self._tasks:
            t.cancel()
        await self._http.aclose()

    async def _heartbeat_loop(self) -> None:
        while self._running:
            try:
                await self._http.post(
                    f"{self._control_plane_url}/internal/v1/workers/heartbeat",
                    headers={"X-Internal-Token": self._internal_token},
                    json={
                        "worker_id": self._worker_id,
                        "model_name": self._model_name,
                        "status": "busy" if self._active_request_id else "online",
                        "active_request_id": self._active_request_id,
                    },
                )
            except Exception as exc:
                logger.debug("Worker heartbeat skipped: %s", exc)
            await asyncio.sleep(10.0)

    async def _poll_loop(self) -> None:
        while self._running:
            try:
                resp = await self._http.post(
                    f"{self._control_plane_url}/internal/v1/workers/lease-next",
                    headers={"X-Internal-Token": self._internal_token},
                    json={"worker_id": self._worker_id},
                )
                if resp.is_success:
                    task = (resp.json() or {}).get("task")
                    if task:
                        await self._process_task(task)
                        continue
            except Exception as exc:
                logger.debug("Worker lease poll failed: %s", exc)
            await asyncio.sleep(2.0)

    async def _process_task(self, task: dict[str, Any]) -> None:
        req_id = str(task["id"])
        station_id = str(task["station_id"])
        self._active_request_id = req_id
        started = time.monotonic()

        with tempfile.TemporaryDirectory(prefix="ai-radio-gen-") as tmp:
            tmp_dir = Path(tmp)
            try:
                gen = await self._backend.generate(task, tmp_dir)
                final_path, codec = await asyncio.to_thread(transcode_to_opus_or_wav, gen.wav_path, tmp_dir)
                ext = "opus" if codec == "opus" else "wav"
                storage_key = f"tracks/{station_id}/{req_id}.{ext}"
                size_bytes = self._store.put_file(storage_key, final_path)
                wall_sec = max(0.1, time.monotonic() - started)

                complete_resp = await self._http.post(
                    f"{self._control_plane_url}/internal/v1/workers/requests/{req_id}/complete",
                    headers={"X-Internal-Token": self._internal_token},
                    json={
                        "worker_id": self._worker_id,
                        "title": gen.title,
                        "storage_key": storage_key,
                        "audio_codec": codec,
                        "audio_size_bytes": size_bytes,
                        "actual_duration_sec": gen.actual_duration_sec,
                        "generation_wall_sec": round(wall_sec, 3),
                        "seed": gen.seed,
                        "bpm": gen.bpm,
                        "musical_key": gen.musical_key,
                        "tags": gen.tags,
                    },
                )
                complete_resp.raise_for_status()
                logger.info("Completed song request %s -> %s (%.1fs wall)", req_id, storage_key, wall_sec)
            except Exception as exc:
                logger.exception("Generation failed for %s: %s", req_id, exc)
                try:
                    fail_resp = await self._http.post(
                        f"{self._control_plane_url}/internal/v1/workers/requests/{req_id}/fail",
                        headers={"X-Internal-Token": self._internal_token},
                        json={
                            "worker_id": self._worker_id,
                            "error_code": "GENERATION_ERROR",
                            "retryable": True,
                        },
                    )
                    fail_resp.raise_for_status()
                except Exception:
                    pass
            finally:
                self._active_request_id = None
