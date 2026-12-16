from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager
from typing import Any

import httpx
from fastapi import FastAPI, Header, HTTPException, Query, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import StreamingResponse
from pydantic import BaseModel

from app.ace_worker.worker import (
    ACEMusicWorkerLoop,
    HttpACEMusicBackend,
    MockACEMusicBackend,
)
from app.config import settings
from app.live_gateway.moss_adapter import AudioChunkMeta, MOSSLiveProviderAdapter
from app.mixer.audio_mixer import RoomAudioMixer
from app.storage.audio_store import LocalDiskAudioStore

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s [%(name)s] %(message)s")
logger = logging.getLogger("ai-radio.media-main")

store = LocalDiskAudioStore(settings.storage_root)
mixers: dict[str, RoomAudioMixer] = {}
moss_adapter: MOSSLiveProviderAdapter | None = None
ace_worker: ACEMusicWorkerLoop | None = None
control_http = httpx.AsyncClient(timeout=5.0, trust_env=settings.http_trust_env)


async def _report_mixer_event(room_slug: str, event: str, **extra: Any) -> None:
    try:
        await control_http.post(
            f"{settings.control_plane_base_url}/internal/v1/mixer/events",
            headers={"X-Internal-Token": settings.internal_token},
            json={"room_slug": room_slug, "event": event, **extra},
        )
    except Exception as exc:
        logger.debug("Mixer event %s report failed: %s", event, exc)


async def get_or_create_mixer(room_key: str) -> RoomAudioMixer:
    mixer = mixers.get(room_key)
    if mixer is None:
        mixer = RoomAudioMixer(
            room_id=room_key,
            store=store,
            on_track_nearly_ended=lambda rid: _report_mixer_event(rid, "track_nearly_ended"),
            on_track_ended=lambda rid: _report_mixer_event(rid, "track_ended"),
            on_dj_chunk_completed=lambda r, t, c: moss_adapter.notify_chunk_completed(r, t, c)
            if moss_adapter
            else asyncio.sleep(0),
            on_dj_run_completed=lambda r, t: moss_adapter.notify_playback_completed(r, t)
            if moss_adapter
            else asyncio.sleep(0),
            on_dj_run_stopped=lambda r, t, ms: moss_adapter.notify_playback_stopped(r, t, ms)
            if moss_adapter
            else asyncio.sleep(0),
        )
        await mixer.start()
        mixers[room_key] = mixer
    return mixer


@asynccontextmanager
async def lifespan(_app: FastAPI):
    global moss_adapter, ace_worker

    default_mixer = await get_or_create_mixer(settings.default_room_slug)

    async def on_dj_audio(meta: AudioChunkMeta, pcm16: bytes) -> None:
        default_mixer.enqueue_dj_audio(meta, pcm16)

    async def on_dj_audio_done(run_id: str, turn_id: str) -> None:
        default_mixer.mark_dj_audio_done(run_id, turn_id)

    async def on_dj_audio_stop(run_id: str, turn_id: str) -> None:
        await default_mixer.stop_dj_audio(run_id, turn_id)

    async def on_dj_state(dj_state: str, transcript: str) -> None:
        for rid in list(mixers.keys()):
            await _report_mixer_event(rid, "dj_speech_state", dj_state=dj_state, transcript=transcript)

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
        on_dj_state=on_dj_state,
    )
    await moss_adapter.start()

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
    ace_worker = ACEMusicWorkerLoop(
        worker_id=settings.worker_id,
        control_plane_url=settings.control_plane_base_url,
        internal_token=settings.internal_token,
        store=store,
        backend=backend,
        model_name="ace-music-http" if settings.ace_backend == "http" else "ace-music-mock",
        http_trust_env=settings.http_trust_env,
    )
    await ace_worker.start()

    async def _bootstrap_room_playback() -> None:
        # The media worker and control plane start in parallel (and containers
        # may start in either order). Retry until the control plane is up, then
        # restore the authoritative current track.
        for attempt in range(60):
            try:
                resp = await control_http.get(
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

    if ace_worker:
        await ace_worker.stop()
    if moss_adapter:
        await moss_adapter.stop()
    for m in mixers.values():
        await m.stop()
    await control_http.aclose()


app = FastAPI(title="AI Radio Media & ACE Worker", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


def _require_internal(x_internal_token: str | None) -> None:
    if x_internal_token != settings.internal_token:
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


class DeleteStoragePayload(BaseModel):
    storage_key: str


@app.get("/media/v1/health")
async def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "active_mixers": len(mixers),
        "moss_ready": moss_adapter.is_ready if moss_adapter else False,
        "moss_seconds_until_rotation": moss_adapter.seconds_until_rotation if moss_adapter else None,
        "ace_backend": settings.ace_backend,
    }


@app.post("/media/v1/rooms/{room_slug}/commands")
async def room_command(
    room_slug: str,
    payload: RoomCommandPayload,
    x_internal_token: str | None = Header(default=None),
) -> dict[str, bool]:
    _require_internal(x_internal_token)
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
    elif payload.type == "force_dj_announce" and moss_adapter and payload.instructions:
        await moss_adapter.announce(payload.kind or "radio_event", payload.instructions)
    return {"ok": True}


@app.post("/media/v1/storage/delete")
async def delete_storage(
    payload: DeleteStoragePayload,
    x_internal_token: str | None = Header(default=None),
) -> dict[str, bool]:
    _require_internal(x_internal_token)
    return {"deleted": store.delete(payload.storage_key)}


@app.websocket("/ws/media/rooms/{room_slug}/listen")
async def ws_listen(ws: WebSocket, room_slug: str) -> None:
    await ws.accept()
    mixer = await get_or_create_mixer(room_slug)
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
    # Verify mic_lease_token against NestJS control plane before accepting uplink audio
    try:
        resp = await control_http.post(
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
    await ws.accept()
    mixer = await get_or_create_mixer(room_slug)
    mixer.set_listener_speaking(True)
    try:
        while True:
            data = await ws.receive_bytes()
            if moss_adapter:
                moss_adapter.push_mic_pcm16_16k(data, session_id=session_id)
    except WebSocketDisconnect:
        pass
    finally:
        mixer.set_listener_speaking(False)
        if moss_adapter:
            moss_adapter.clear_active_speaker()
