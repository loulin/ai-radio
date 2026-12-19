from __future__ import annotations

import asyncio
import logging
import math
import subprocess
import wave
from collections import deque
from dataclasses import dataclass
from pathlib import Path
from typing import Awaitable, Callable

import numpy as np

from app.live_gateway.moss_adapter import AudioChunkMeta
from app.storage.audio_store import AudioStore

logger = logging.getLogger("ai-radio.mixer")

SAMPLE_RATE = 48000
FRAME_MS = 20
SAMPLES_PER_FRAME = SAMPLE_RATE * FRAME_MS // 1000  # 960 samples = 1920 bytes mono PCM16
CROSSFADE_MS = 2500
CROSSFADE_SAMPLES = SAMPLE_RATE * CROSSFADE_MS // 1000
DEFAULT_TRACK_GAP_MS = 2000
DUCK_GAIN = 10 ** (-14.0 / 20.0)  # ~0.1995 (-14 dB)
ATTACK_STEPS = max(1, 200 // FRAME_MS)  # 200ms duck down
RELEASE_HOLD_FRAMES = 500 // FRAME_MS  # 500ms hold
RELEASE_STEPS = max(1, 600 // FRAME_MS)  # 600ms restore


def decode_audio_to_48k_mono_pcm(path: Path) -> np.ndarray:
    """Decode Opus/OGG/WAV audio file to float32 mono 48kHz numpy array in [-1, 1]."""
    if path.suffix.lower() == ".wav":
        with wave.open(str(path), "rb") as wf:
            channels = wf.getnchannels()
            rate = wf.getframerate()
            raw = wf.readframes(wf.getnframes())
            pcm = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
            if channels > 1:
                pcm = pcm.reshape(-1, channels).mean(axis=1)
            if rate != SAMPLE_RATE and len(pcm) > 0:
                target_len = int(len(pcm) * SAMPLE_RATE / rate)
                pcm = np.interp(
                    np.linspace(0, len(pcm) - 1, target_len),
                    np.arange(len(pcm)),
                    pcm,
                ).astype(np.float32)
            return pcm

    proc = subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-i",
            str(path),
            "-f",
            "s16le",
            "-acodec",
            "pcm_s16le",
            "-ac",
            "1",
            "-ar",
            str(SAMPLE_RATE),
            "pipe:1",
        ],
        capture_output=True,
        check=True,
    )
    return np.frombuffer(proc.stdout, dtype=np.int16).astype(np.float32) / 32768.0


@dataclass
class _QueuedDjChunk:
    meta: AudioChunkMeta
    samples: np.ndarray
    offset: int = 0


class RoomAudioMixer:
    """Single-mix-per-room 48 kHz mixer with ducking, crossfade & listener fan-out."""

    def __init__(
        self,
        *,
        room_id: str,
        store: AudioStore,
        on_track_nearly_ended: Callable[[str], Awaitable[None]] | None = None,
        on_track_ended: Callable[[str], Awaitable[None]] | None = None,
        on_dj_chunk_completed: Callable[[str, str, str], Awaitable[None]] | None = None,
        on_dj_run_completed: Callable[[str, str], Awaitable[None]] | None = None,
        on_dj_run_stopped: Callable[[str, str, int], Awaitable[None]] | None = None,
        track_gap_ms: int = DEFAULT_TRACK_GAP_MS,
    ) -> None:
        self.room_id = room_id
        self._store = store
        self._on_track_nearly_ended = on_track_nearly_ended
        self._on_track_ended = on_track_ended
        self._on_dj_chunk_completed = on_dj_chunk_completed
        self._on_dj_run_completed = on_dj_run_completed
        self._on_dj_run_stopped = on_dj_run_stopped

        self._paused = False
        self._running = False
        self._task: asyncio.Task[None] | None = None

        self._music_samples: np.ndarray | None = None
        self._music_pos = 0
        self._current_storage_key: str | None = None
        self._preloaded_key: str | None = None
        self._preloaded_samples: np.ndarray | None = None
        self._fadeout_samples: np.ndarray | None = None
        self._fadeout_pos = 0
        self._crossfade_frames = 0
        self._nearly_ended_sent = False
        self._track_gap_frames = max(0, round(track_gap_ms / FRAME_MS))
        self._gap_frames_remaining = 0

        self._dj_chunks: deque[_QueuedDjChunk] = deque()
        self._dj_done_runs: set[tuple[str, str]] = set()
        self._dj_run_played_samples: dict[tuple[str, str], int] = {}

        self._duck_gain = 1.0
        self._duck_hold_frames = 0
        self._listener_active = False

        # Per-room adjustable soundstage controls (primarily used by private rooms)
        self._music_volume = 1.0
        self._dj_volume = 1.0
        self._duck_target_gain = DUCK_GAIN

        self._listeners: set[asyncio.Queue[bytes]] = set()

    def update_audio_settings(
        self,
        *,
        music_volume: float | None = None,
        dj_volume: float | None = None,
        ducking_db: float | None = None,
    ) -> None:
        if music_volume is not None and math.isfinite(music_volume):
            self._music_volume = max(0.0, min(1.0, float(music_volume)))
        if dj_volume is not None and math.isfinite(dj_volume):
            self._dj_volume = max(0.0, min(1.0, float(dj_volume)))
        if ducking_db is not None and math.isfinite(ducking_db):
            clamped_db = max(-30.0, min(0.0, float(ducking_db)))
            self._duck_target_gain = 10 ** (clamped_db / 20.0)

    def subscribe(self) -> asyncio.Queue[bytes]:
        q: asyncio.Queue[bytes] = asyncio.Queue(maxsize=64)
        self._listeners.add(q)
        return q

    def unsubscribe(self, q: asyncio.Queue[bytes]) -> None:
        self._listeners.discard(q)

    def set_listener_speaking(self, active: bool) -> None:
        self._listener_active = active

    async def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._task = asyncio.create_task(self._mix_loop())

    async def stop(self) -> None:
        self._running = False
        if self._task:
            self._task.cancel()

    async def preload_track(self, storage_key: str) -> None:
        """Decode the next track ahead of the transition, without playing it."""
        if storage_key == self._current_storage_key or storage_key == self._preloaded_key:
            return
        path = self._store.resolve_path(storage_key)
        if not path.exists():
            logger.warning("Preload target missing for storage_key=%s", storage_key)
            return
        samples = await asyncio.to_thread(decode_audio_to_48k_mono_pcm, path)
        self._preloaded_key = storage_key
        self._preloaded_samples = samples

    async def play_track(
        self,
        storage_key: str,
        crossfade_ms: int = 2500,
        restart: bool = False,
    ) -> None:
        # A track auto-started from the preloaded buffer has already advanced the
        # mixer; ignore the control-plane's follow-up play command for that same
        # track instead of restarting it from zero.
        if (
            not restart
            and storage_key == self._current_storage_key
            and self._music_samples is not None
            and self._music_pos < len(self._music_samples)
        ):
            return

        path = self._store.resolve_path(storage_key)
        if not path.exists():
            logger.warning("Track file missing for storage_key=%s", storage_key)
            return
        if storage_key == self._preloaded_key and self._preloaded_samples is not None:
            new_samples = self._preloaded_samples
            self._preloaded_key = None
            self._preloaded_samples = None
        else:
            new_samples = await asyncio.to_thread(decode_audio_to_48k_mono_pcm, path)
        if self._music_samples is not None and self._music_pos < len(self._music_samples) and crossfade_ms > 0:
            self._fadeout_samples = self._music_samples[self._music_pos :]
            self._fadeout_pos = 0
            self._crossfade_frames = max(1, crossfade_ms // FRAME_MS)
        else:
            self._fadeout_samples = None
            self._crossfade_frames = 0
        self._music_samples = new_samples
        self._music_pos = 0
        self._current_storage_key = storage_key
        self._nearly_ended_sent = False
        self._gap_frames_remaining = 0
        self._paused = False

    def pause(self) -> None:
        self._paused = True

    def resume(self) -> None:
        self._paused = False

    def enqueue_dj_audio(self, meta: AudioChunkMeta, pcm16_48k: bytes) -> None:
        samples = np.frombuffer(pcm16_48k, dtype=np.int16).astype(np.float32) / 32768.0
        self._dj_chunks.append(_QueuedDjChunk(meta=meta, samples=samples))

    def mark_dj_audio_done(self, run_id: str, turn_id: str) -> None:
        key = (run_id, turn_id)
        has_remaining = any((c.meta.run_id, c.meta.turn_id) == key for c in self._dj_chunks)
        if not has_remaining:
            self._dj_done_runs.discard(key)
            self._dj_run_played_samples.pop(key, None)
            if self._on_dj_run_completed:
                asyncio.create_task(self._on_dj_run_completed(run_id, turn_id))
            return
        self._dj_done_runs.add(key)

    async def stop_dj_audio(self, run_id: str, turn_id: str) -> int:
        key = (run_id, turn_id)
        played_samples = self._dj_run_played_samples.pop(key, 0)
        self._dj_chunks = deque(
            c for c in self._dj_chunks if (c.meta.run_id, c.meta.turn_id) != key
        )
        self._dj_done_runs.discard(key)
        played_ms = int(played_samples * 1000 / SAMPLE_RATE)
        if self._on_dj_run_stopped:
            await self._on_dj_run_stopped(run_id, turn_id, played_ms)
        return played_ms

    def step_duck_gain(self, speech_active: bool) -> float:
        target = self._duck_target_gain
        if speech_active:
            self._duck_hold_frames = RELEASE_HOLD_FRAMES
            step = max(0.001, (1.0 - target) / ATTACK_STEPS)
            self._duck_gain = max(target, self._duck_gain - step)
        else:
            if self._duck_hold_frames > 0:
                self._duck_hold_frames -= 1
            else:
                step = max(0.001, (1.0 - target) / RELEASE_STEPS)
                self._duck_gain = min(1.0, self._duck_gain + step)
        return self._duck_gain

    def render_next_frame(self) -> tuple[bytes, list[AudioChunkMeta], list[tuple[str, str]], bool, bool]:
        """Render one 20ms 48kHz mono PCM16 frame and return playback events."""
        music = np.zeros(SAMPLES_PER_FRAME, dtype=np.float32)
        nearly_ended = False
        track_ended = False

        if not self._paused:
            if self._music_samples is not None:
                rem = len(self._music_samples) - self._music_pos
                take = min(SAMPLES_PER_FRAME, max(0, rem))
                if take > 0:
                    music[:take] = self._music_samples[self._music_pos : self._music_pos + take]
                    self._music_pos += take

                # Apply crossfade with previous track tail if active. This is only
                # used for explicit mid-track transitions (for example skip).
                if self._fadeout_samples is not None and self._crossfade_frames > 0:
                    fade_rem = len(self._fadeout_samples) - self._fadeout_pos
                    ftake = min(SAMPLES_PER_FRAME, max(0, fade_rem))
                    if ftake > 0:
                        alpha = min(1.0, self._music_pos / max(1, self._crossfade_frames * SAMPLES_PER_FRAME))
                        tail = self._fadeout_samples[self._fadeout_pos : self._fadeout_pos + ftake]
                        music[:ftake] = music[:ftake] * alpha + tail * (1.0 - alpha)
                        self._fadeout_pos += ftake
                        if alpha >= 1.0:
                            self._fadeout_samples = None
                    else:
                        self._fadeout_samples = None

                rem_after = len(self._music_samples) - self._music_pos
                if not self._nearly_ended_sent and rem_after <= SAMPLE_RATE * 5:
                    self._nearly_ended_sent = True
                    nearly_ended = True

                # Let the track play through its natural ending, then enter a
                # short silence before the next track starts. The preloaded
                # next track is not started until the gap has fully elapsed.
                if rem_after <= 0:
                    self._music_samples = None
                    self._music_pos = 0
                    self._current_storage_key = None
                    self._fadeout_samples = None
                    self._fadeout_pos = 0
                    self._crossfade_frames = 0
                    if self._track_gap_frames > 0:
                        self._gap_frames_remaining = self._track_gap_frames
                    else:
                        self._finish_track_gap()
                        track_ended = True
            elif self._gap_frames_remaining > 0:
                self._gap_frames_remaining -= 1
                if self._gap_frames_remaining == 0:
                    self._finish_track_gap()
                    # Report the transition once the next track actually starts
                    # (or once the control plane must pick a fallback).
                    track_ended = True

        # Render DJ voice frame
        dj = np.zeros(SAMPLES_PER_FRAME, dtype=np.float32)
        completed_chunks: list[AudioChunkMeta] = []
        completed_runs: list[tuple[str, str]] = []
        filled = 0
        while filled < SAMPLES_PER_FRAME and self._dj_chunks:
            head = self._dj_chunks[0]
            avail = len(head.samples) - head.offset
            take = min(SAMPLES_PER_FRAME - filled, avail)
            dj[filled : filled + take] = head.samples[head.offset : head.offset + take]
            head.offset += take
            filled += take
            run_key = (head.meta.run_id, head.meta.turn_id)
            self._dj_run_played_samples[run_key] = self._dj_run_played_samples.get(run_key, 0) + take
            if head.offset >= len(head.samples):
                completed_chunks.append(head.meta)
                self._dj_chunks.popleft()
                if run_key in self._dj_done_runs and not any(
                    (c.meta.run_id, c.meta.turn_id) == run_key for c in self._dj_chunks
                ):
                    self._dj_done_runs.discard(run_key)
                    self._dj_run_played_samples.pop(run_key, None)
                    completed_runs.append(run_key)

        speech_active = filled > 0 or self._listener_active
        gain = self.step_duck_gain(speech_active)
        mixed = np.clip(music * (gain * self._music_volume) + dj * self._dj_volume, -1.0, 1.0)
        pcm16 = (mixed * 32767.0).astype(np.int16).tobytes()
        return pcm16, completed_chunks, completed_runs, nearly_ended, track_ended

    def _finish_track_gap(self) -> None:
        """Promote the preloaded track, if any, when the inter-track gap is over."""
        self._gap_frames_remaining = 0
        if self._preloaded_samples is not None:
            self._music_samples = self._preloaded_samples
            self._music_pos = 0
            self._current_storage_key = self._preloaded_key
            self._preloaded_samples = None
            self._preloaded_key = None
            self._nearly_ended_sent = False

    async def _mix_loop(self) -> None:
        loop = asyncio.get_running_loop()
        next_tick = loop.time()
        while self._running:
            now = loop.time()
            if now < next_tick:
                await asyncio.sleep(next_tick - now)
            elif now - next_tick > 0.2:
                # Avoid bursting stale frames back-to-back after an event-loop stall
                next_tick = now
            next_tick += FRAME_MS / 1000.0

            pcm16, completed_chunks, completed_runs, nearly_ended, track_ended = self.render_next_frame()

            for q in list(self._listeners):
                if q.full():
                    try:
                        q.get_nowait()
                    except asyncio.QueueEmpty:
                        pass
                try:
                    q.put_nowait(pcm16)
                except asyncio.QueueFull:
                    pass

            for meta in completed_chunks:
                if self._on_dj_chunk_completed:
                    asyncio.create_task(
                        self._on_dj_chunk_completed(meta.run_id, meta.turn_id, meta.chunk_id)
                    )
            for run_id, turn_id in completed_runs:
                if self._on_dj_run_completed:
                    asyncio.create_task(self._on_dj_run_completed(run_id, turn_id))
            if nearly_ended and self._on_track_nearly_ended:
                asyncio.create_task(self._on_track_nearly_ended(self.room_id))
            if track_ended and self._on_track_ended:
                asyncio.create_task(self._on_track_ended(self.room_id))
