from __future__ import annotations

import asyncio
import hashlib
import hmac
import logging
from contextlib import asynccontextmanager
from email.utils import formatdate
from pathlib import Path
from typing import Any

import httpx
from fastapi import FastAPI, Header, HTTPException, Query, Request, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, Response, StreamingResponse
from pydantic import BaseModel

from app.ace_worker.worker import (
    ACEMusicWorkerLoop,
    HttpACEMusicBackend,
    MockACEMusicBackend,
)
from app.config import settings
from app.live_gateway.moss_adapter import AudioChunkMeta, MOSSLiveProviderAdapter
from app.live_gateway.private_pool import PrivateLiveManager, PrivateLivePoolLimitError
from app.mixer.audio_mixer import RoomAudioMixer
from app.storage.audio_store import LocalDiskAudioStore
from app.text_model.generator import TrackCopyGenerator

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s [%(name)s] %(message)s")
logger = logging.getLogger("ai-radio.media-main")

store = LocalDiskAudioStore(settings.storage_root)
mixers: dict[str, RoomAudioMixer] = {}
moss_adapter: MOSSLiveProviderAdapter | None = None
private_live_manager: PrivateLiveManager | None = None
ace_worker: ACEMusicWorkerLoop | None = None
control_http: httpx.AsyncClient | None = None
_mixer_creation_lock = asyncio.Lock()


def _require_legacy_runtime() -> None:
    if not settings.legacy_runtime_enabled:
        raise HTTPException(status_code=404, detail="Not Found")


def _get_control_http() -> httpx.AsyncClient:
    global control_http
    if control_http is None or control_http.is_closed:
        control_http = httpx.AsyncClient(timeout=5.0, trust_env=settings.http_trust_env)
    return control_http


async def _report_mixer_event(room_slug: str, event: str, **extra: Any) -> None:
    try:
        await _get_control_http().post(
            f"{settings.control_plane_base_url}/internal/v1/mixer/events",
            headers={"X-Internal-Token": settings.internal_token},
            json={"room_slug": room_slug, "event": event, **extra},
        )
    except Exception as exc:
        logger.debug("Mixer event %s report failed: %s", event, exc)


def _get_live_adapter_for_room(room_slug: str) -> MOSSLiveProviderAdapter | None:
    if room_slug == settings.default_room_slug:
        return moss_adapter
    return private_live_manager.get(room_slug) if private_live_manager else None


async def get_or_create_mixer(room_key: str) -> RoomAudioMixer:
    _require_legacy_runtime()
    mixer = mixers.get(room_key)
    if mixer is not None:
        return mixer
    # Serialize creation so concurrent private-room requests cannot both
    # pass the MAX_PRIVATE_ROOMS capacity check before a mixer is registered.
    async with _mixer_creation_lock:
        mixer = mixers.get(room_key)
        if mixer is not None:
            return mixer
        is_private = room_key != settings.default_room_slug
        if is_private:
            if not settings.private_room_enabled:
                raise HTTPException(status_code=403, detail="Private rooms are disabled")
            private_count = sum(1 for k in mixers if k != settings.default_room_slug)
            if private_count >= settings.max_private_rooms:
                raise HTTPException(
                    status_code=429,
                    detail=f"Maximum active private rooms ({settings.max_private_rooms}) reached",
                )

        async def _on_chunk_completed(r: str, t: str, c: str) -> None:
            adapter = _get_live_adapter_for_room(room_key)
            if adapter is not None:
                await adapter.notify_chunk_completed(r, t, c)

        async def _on_run_completed(r: str, t: str) -> None:
            adapter = _get_live_adapter_for_room(room_key)
            if adapter is not None:
                await adapter.notify_playback_completed(r, t)

        async def _on_run_stopped(r: str, t: str, ms: int) -> None:
            adapter = _get_live_adapter_for_room(room_key)
            if adapter is not None:
                await adapter.notify_playback_stopped(r, t, ms)

        mixer = RoomAudioMixer(
            room_id=room_key,
            store=store,
            on_track_nearly_ended=lambda rid: _report_mixer_event(rid, "track_nearly_ended"),
            on_track_ended=lambda rid: _report_mixer_event(rid, "track_ended"),
            on_dj_chunk_completed=_on_chunk_completed,
            on_dj_run_completed=_on_run_completed,
            on_dj_run_stopped=_on_run_stopped,
            track_gap_ms=settings.track_gap_ms,
        )
        await mixer.start()
        mixers[room_key] = mixer
    return mixer


async def _close_copy_generator(copy_generator: TrackCopyGenerator) -> None:
    # Shutdown continues even if the text-model client refuses to close.
    try:
        await copy_generator.aclose()
    except Exception as exc:
        logger.warning("Track copy generator shutdown failed: %s", exc)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    global moss_adapter, private_live_manager, ace_worker

    if not settings.legacy_runtime_enabled:
        logger.info("AI Radio media worker ready in CDN-only mode (legacy runtime disabled)")
        yield
        return

    settings.validate_text_model_transport()
    default_mixer = await get_or_create_mixer(settings.default_room_slug)
    _get_control_http()

    async def on_dj_audio(meta: AudioChunkMeta, pcm16: bytes) -> None:
        default_mixer.enqueue_dj_audio(meta, pcm16)

    async def on_dj_audio_done(run_id: str, turn_id: str) -> None:
        default_mixer.mark_dj_audio_done(run_id, turn_id)

    async def on_dj_audio_stop(run_id: str, turn_id: str) -> None:
        await default_mixer.stop_dj_audio(run_id, turn_id)

    async def on_public_dj_state(dj_state: str, transcript: str) -> None:
        await _report_mixer_event(
            settings.default_room_slug, "dj_speech_state", dj_state=dj_state, transcript=transcript
        )

    async def on_private_dj_state(room_slug: str, dj_state: str, transcript: str) -> None:
        await _report_mixer_event(
            room_slug, "dj_speech_state", dj_state=dj_state, transcript=transcript
        )

    moss_adapter = MOSSLiveProviderAdapter(
        ws_url=settings.moss_ws_url,
        api_key=settings.moss_api_key,
        default_voice=settings.moss_default_voice,
        room_slug=settings.default_room_slug,
        control_plane_url=settings.control_plane_base_url,
        internal_token=settings.internal_token,
        idle_timeout_s=settings.idle_timeout_s,
        ws_proxy=settings.moss_ws_proxy,
        http_trust_env=settings.http_trust_env,
        on_dj_audio=on_dj_audio,
        on_dj_audio_done=on_dj_audio_done,
        on_dj_audio_stop=on_dj_audio_stop,
        on_dj_state=on_public_dj_state,
    )
    await moss_adapter.start()

    private_live_manager = PrivateLiveManager(
        ws_url=settings.moss_ws_url,
        api_key=settings.moss_api_key,
        default_voice=settings.moss_default_voice,
        control_plane_url=settings.control_plane_base_url,
        internal_token=settings.internal_token,
        max_concurrent_sessions=settings.max_concurrent_live_sessions,
        idle_timeout_s=settings.private_live_idle_timeout_s,
        moss_idle_timeout_s=settings.idle_timeout_s,
        ws_proxy=settings.moss_ws_proxy,
        http_trust_env=settings.http_trust_env,
        on_dj_state=on_private_dj_state,
    )
    await private_live_manager.start()

    backend = (
        HttpACEMusicBackend(
            settings.ace_api_base_url,
            delete_after_fetch=settings.ace_delete_after_fetch,
            trust_env=settings.http_trust_env,
        )
        if settings.ace_backend == "http"
        else MockACEMusicBackend()
    )
    logger.info(
        "ACE backend=%s base_url=%s delete_after_fetch=%s",
        settings.ace_backend,
        settings.ace_api_base_url if settings.ace_backend == "http" else "n/a (mock)",
        settings.ace_delete_after_fetch,
    )
    copy_generator: TrackCopyGenerator | None = None
    try:
        copy_generator = TrackCopyGenerator(
            enabled=settings.text_model_enabled,
            base_url=settings.text_model_base_url,
            model_name=settings.text_model_name,
            api_key=settings.text_model_api_key,
            timeout_s=settings.text_model_timeout_s,
            total_budget_s=settings.text_model_total_budget_s,
            disable_thinking=settings.text_model_disable_thinking,
            lyrics_mode=settings.text_model_lyrics_mode,
            lyrics_probability=settings.text_model_lyrics_probability,
            title_hard_width=settings.title_hard_width,
            http_trust_env=settings.http_trust_env,
        )
        logger.info(
            "Track copy generator enabled=%s base_url=%s lyrics_mode=%s",
            settings.text_model_enabled,
            settings.text_model_base_url if settings.text_model_enabled else "n/a (fallback)",
            settings.text_model_lyrics_mode,
        )
        ace_worker = ACEMusicWorkerLoop(
            worker_id=settings.worker_id,
            control_plane_url=settings.control_plane_base_url,
            internal_token=settings.internal_token,
            store=store,
            backend=backend,
            copy_generator=copy_generator,
            model_name="ace-music-http" if settings.ace_backend == "http" else "ace-music-mock",
            http_trust_env=settings.http_trust_env,
            title_hard_width=settings.title_hard_width,
        )
        await ace_worker.start()

        async def _bootstrap_room_playback() -> None:
            for attempt in range(60):
                try:
                    resp = await _get_control_http().get(
                        f"{settings.control_plane_base_url}/api/v1/rooms/{settings.default_room_slug}/state"
                    )
                    if resp.is_success:
                        data = resp.json()
                        track = data.get("current_track") or {}
                        if data.get("playback_state") == "playing" and track.get("storage_key"):
                            await default_mixer.play_track(track["storage_key"], crossfade_ms=0)
                            logger.info(
                                "Bootstrapped room %s playback at %s",
                                settings.default_room_slug,
                                track.get("title"),
                            )
                        return
                except Exception as exc:
                    if attempt in (0, 10, 30):
                        logger.info("Waiting for control plane to bootstrap playback: %s", exc)
                await asyncio.sleep(1.5)

        asyncio.create_task(_bootstrap_room_playback())

        yield
    finally:
        try:
            if ace_worker:
                await ace_worker.stop()
        except Exception:
            logger.exception("ACE worker shutdown failed")
        if copy_generator is not None:
            await _close_copy_generator(copy_generator)
        try:
            if private_live_manager:
                await private_live_manager.stop()
        except Exception:
            logger.exception("Private live manager shutdown failed")
        try:
            if moss_adapter:
                await moss_adapter.stop()
        except Exception:
            logger.exception("MOSS adapter shutdown failed")
        for m in mixers.values():
            try:
                await m.stop()
            except Exception:
                logger.exception("Mixer shutdown failed")
        if control_http is not None:
            try:
                await control_http.aclose()
            except Exception:
                logger.exception("Control HTTP client shutdown failed")


app = FastAPI(title="AI Radio Media & ACE Worker", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


def _require_internal(x_internal_token: str | None) -> None:
    # Compare fixed-length digests so neither bytes nor length of the expected
    # token leak through the comparison path.
    provided_digest = hashlib.sha256((x_internal_token or "").encode("utf-8")).digest()
    expected_digest = hashlib.sha256(settings.internal_token.encode("utf-8")).digest()
    if not x_internal_token or not hmac.compare_digest(provided_digest, expected_digest):
        raise HTTPException(status_code=401, detail="Invalid X-Internal-Token")


class RoomCommandPayload(BaseModel):
    type: str
    storage_key: str | None = None
    track_id: str | None = None
    title: str | None = None
    crossfade_ms: int = 2500
    restart: bool = False
    kind: str | None = None
    instructions: str | None = None
    settings: dict[str, Any] | None = None


class DeleteStoragePayload(BaseModel):
    storage_key: str


@app.get("/media/v1/health")
async def health() -> dict[str, Any]:
    legacy = settings.legacy_runtime_enabled
    return {
        "status": "ok",
        "mode": "legacy" if legacy else "cdn_only",
        "legacy_runtime_enabled": legacy,
        "active_mixers": len(mixers),
        "private_room_enabled": legacy and settings.private_room_enabled,
        "active_private_rooms": sum(1 for k in mixers if k != settings.default_room_slug),
        "active_private_live_sessions": private_live_manager.active_count if private_live_manager else 0,
        "moss_ready": moss_adapter.is_ready if moss_adapter else False,
        "moss_seconds_until_rotation": moss_adapter.seconds_until_rotation if moss_adapter else None,
        "ace_backend": settings.ace_backend if legacy else None,
    }


@app.post("/media/v1/rooms/{room_slug}/commands")
async def room_command(
    room_slug: str,
    payload: RoomCommandPayload,
    x_internal_token: str | None = Header(default=None),
) -> dict[str, bool]:
    _require_legacy_runtime()
    _require_internal(x_internal_token)

    if payload.type == "close_room":
        if room_slug != settings.default_room_slug:
            if private_live_manager:
                await private_live_manager.close_room(room_slug)
            mixer = mixers.pop(room_slug, None)
            if mixer is not None:
                await mixer.stop()
        return {"ok": True}

    mixer = await get_or_create_mixer(room_slug)

    if payload.type == "play_track" and payload.storage_key:
        await mixer.play_track(
            payload.storage_key,
            crossfade_ms=payload.crossfade_ms,
            restart=payload.restart,
        )
    elif payload.type == "preload_track" and payload.storage_key:
        await mixer.preload_track(payload.storage_key)
    elif payload.type == "pause":
        mixer.pause()
    elif payload.type == "resume":
        mixer.resume()
    elif payload.type == "update_audio_settings" and payload.settings:
        s = payload.settings
        mixer.update_audio_settings(
            music_volume=s.get("music_volume"),
            dj_volume=s.get("dj_volume"),
            ducking_db=s.get("ducking_db"),
        )
        if room_slug != settings.default_room_slug and private_live_manager:
            await private_live_manager.apply_room_settings(room_slug, s)
    elif payload.type == "force_dj_announce" and payload.instructions:
        adapter = _get_live_adapter_for_room(room_slug)
        if adapter is not None:
            await adapter.announce(payload.kind or "radio_event", payload.instructions)
    return {"ok": True}


@app.post("/media/v1/storage/delete")
async def delete_storage(
    payload: DeleteStoragePayload,
    x_internal_token: str | None = Header(default=None),
) -> dict[str, bool]:
    _require_legacy_runtime()
    _require_internal(x_internal_token)
    return {"deleted": store.delete(payload.storage_key)}


@app.get("/media/v1/storage/audio")
async def download_storage_audio(
    storage_key: str = Query(..., min_length=1, max_length=255),
    x_internal_token: str | None = Header(default=None),
) -> FileResponse:
    """Serve a stored audio asset to the control plane (which owns download access checks)."""
    _require_legacy_runtime()
    _require_internal(x_internal_token)
    try:
        path = store.resolve_path(storage_key)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if not path.is_file():
        raise HTTPException(status_code=404, detail="Audio asset not found")
    return FileResponse(path, media_type="audio/ogg")




CDN_CONTENT_TYPES = {
    ".m4a": "audio/mp4",
    ".opus": "audio/ogg",
    ".json": "application/json; charset=utf-8",
    ".webp": "image/webp",
    ".png": "image/png",
}


def _resolve_cdn_file(rel_path: str) -> Path:
    """Resolve a CDN path inside MEDIA_CDN_DIR, rejecting traversal/escapes."""
    root = settings.cdn_root
    cleaned = (rel_path or "").strip()
    if not cleaned or "\\" in cleaned or "\x00" in cleaned:
        raise HTTPException(status_code=404, detail="CDN file not found")
    candidate = (root / cleaned).resolve()
    try:
        candidate.relative_to(root)
    except ValueError as exc:
        raise HTTPException(status_code=404, detail="CDN file not found") from exc
    if not candidate.is_file():
        raise HTTPException(status_code=404, detail="CDN file not found")
    return candidate


def _parse_byte_range(range_header: str, size: int) -> tuple[int, int]:
    """Parse a single `bytes=start-end` range; raises ValueError if unsatisfiable."""
    value = range_header.strip()
    if not value.lower().startswith("bytes="):
        raise ValueError("unsupported range unit")
    spec = value[6:].strip()
    if not spec or "," in spec or "-" not in spec:
        raise ValueError("unsupported range")
    start_raw, end_raw = spec.split("-", 1)
    start_raw = start_raw.strip()
    end_raw = end_raw.strip()
    if size <= 0:
        raise ValueError("empty file")
    if start_raw == "":
        if end_raw == "" or not end_raw.isdigit():
            raise ValueError("invalid suffix range")
        suffix = int(end_raw)
        if suffix <= 0:
            raise ValueError("invalid suffix range")
        start = max(0, size - suffix)
        end = size - 1
    else:
        if not start_raw.isdigit() or (end_raw != "" and not end_raw.isdigit()):
            raise ValueError("invalid range")
        start = int(start_raw)
        end = size - 1 if end_raw == "" else min(int(end_raw), size - 1)
        if start >= size or end < start:
            raise ValueError("unsatisfiable range")
    return start, end


@app.api_route("/media/v1/cdn/{file_path:path}", methods=["GET", "HEAD"])
async def serve_cdn_file(
    file_path: str,
    request: Request,
    x_internal_token: str | None = Header(default=None),
) -> Response:
    """Internal read-only CDN static route used by the control-plane proxy.

    Supports Range and HEAD with Content-Length, Content-Range, Accept-Ranges,
    ETag and Content-Type, and never serves outside MEDIA_CDN_DIR.
    """
    _require_internal(x_internal_token)
    path = _resolve_cdn_file(file_path)
    stat = path.stat()
    size = stat.st_size
    etag = f'"{stat.st_mtime_ns:x}-{size:x}"'
    content_type = CDN_CONTENT_TYPES.get(path.suffix.lower()) or "application/octet-stream"
    common_headers = {
        "Content-Type": content_type,
        "Accept-Ranges": "bytes",
        "ETag": etag,
        "Last-Modified": formatdate(stat.st_mtime, usegmt=True),
        "Cache-Control": "public, max-age=86400, immutable",
    }

    if_none_match = request.headers.get("if-none-match")
    if if_none_match and (if_none_match.strip() == etag or if_none_match.strip() == "*"):
        return Response(status_code=304, headers=common_headers)

    range_header = request.headers.get("range")
    if range_header:
        try:
            start, end = _parse_byte_range(range_header, size)
        except ValueError:
            headers = {**common_headers, "Content-Range": f"bytes */{size}"}
            return Response(status_code=416, content=b"", headers=headers)
        length = end - start + 1
        headers = {
            **common_headers,
            "Content-Range": f"bytes {start}-{end}/{size}",
            "Content-Length": str(length),
        }
        if request.method == "HEAD":
            return Response(status_code=206, content=b"", headers=headers)
        with path.open("rb") as handle:
            handle.seek(start)
            payload = handle.read(length)
        return Response(status_code=206, content=payload, headers=headers)

    headers = {**common_headers, "Content-Length": str(size)}
    if request.method == "HEAD":
        return Response(status_code=200, content=b"", headers=headers)
    return Response(status_code=200, content=path.read_bytes(), headers=headers)


@app.websocket("/ws/media/rooms/{room_slug}/listen")
async def ws_listen(ws: WebSocket, room_slug: str) -> None:
    if not settings.legacy_runtime_enabled:
        await ws.close(code=4404, reason="Legacy media runtime is disabled")
        return
    try:
        mixer = await get_or_create_mixer(room_slug)
    except HTTPException as exc:
        await ws.close(code=4403 if exc.status_code == 403 else 4429, reason=str(exc.detail))
        return
    await ws.accept()
    q = mixer.subscribe()
    try:
        while True:
            frame = await q.get()
            await ws.send_bytes(frame)
    except WebSocketDisconnect:
        pass
    finally:
        mixer.unsubscribe(q)


@app.get("/stream/rooms/{room_slug}/live.pcm")
async def stream_live(room_slug: str) -> StreamingResponse:
    _require_legacy_runtime()
    mixer = await get_or_create_mixer(room_slug)
    q = mixer.subscribe()

    async def pcm_generator():
        try:
            while True:
                yield await q.get()
        finally:
            mixer.unsubscribe(q)

    return StreamingResponse(pcm_generator(), media_type="audio/L16;rate=48000;channels=1")


@app.websocket("/ws/media/rooms/{room_slug}/mic")
async def ws_mic(ws: WebSocket, room_slug: str, token: str = Query(...)) -> None:
    if not settings.legacy_runtime_enabled:
        await ws.close(code=4404, reason="Legacy media runtime is disabled")
        return
    # Verify mic_lease_token against NestJS control plane before accepting uplink audio
    try:
        resp = await _get_control_http().post(
            f"{settings.control_plane_base_url}/internal/v1/live/verify-mic-lease",
            headers={"X-Internal-Token": settings.internal_token},
            json={"room_slug": room_slug, "token": token},
        )
        verdict = resp.json() if resp.is_success else {"valid": False}
    except Exception:
        verdict = {"valid": False}

    if not verdict.get("valid"):
        await ws.close(code=4403, reason="Invalid or expired mic lease")
        return

    session_id = str(verdict.get("session_id") or "anonymous")
    try:
        mixer = await get_or_create_mixer(room_slug)
    except HTTPException as exc:
        await ws.close(code=4403 if exc.status_code == 403 else 4429, reason=str(exc.detail))
        return

    is_private = room_slug != settings.default_room_slug
    active_adapter: MOSSLiveProviderAdapter | None = moss_adapter
    if is_private:
        if not settings.private_room_enabled or private_live_manager is None:
            await ws.close(code=4403, reason="Private rooms are disabled")
            return
        try:
            active_adapter = await private_live_manager.acquire(room_slug, mixer)
        except PrivateLivePoolLimitError as exc:
            await ws.close(code=4429, reason=str(exc))
            return

    await ws.accept()
    mixer.set_listener_speaking(True)
    try:
        while True:
            data = await ws.receive_bytes()
            if active_adapter:
                active_adapter.push_mic_pcm16_16k(data, session_id=session_id)
    except WebSocketDisconnect:
        pass
    finally:
        mixer.set_listener_speaking(False)
        if active_adapter:
            active_adapter.clear_active_speaker()
