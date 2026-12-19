from __future__ import annotations

import asyncio
import logging
from typing import Any, Awaitable, Callable

from app.live_gateway.moss_adapter import AudioChunkMeta, MOSSLiveProviderAdapter
from app.mixer.audio_mixer import RoomAudioMixer

logger = logging.getLogger("ai-radio.private-live-pool")


class PrivateLivePoolLimitError(RuntimeError):
    """Raised when the private room concurrent MOSS-Live session cap is reached."""


class PrivateLiveManager:
    """On-demand MOSS-Live session pool for private rooms with idle eviction."""

    def __init__(
        self,
        *,
        ws_url: str,
        api_key: str,
        default_voice: str,
        control_plane_url: str,
        internal_token: str,
        max_concurrent_sessions: int = 2,
        idle_timeout_s: int = 150,
        moss_idle_timeout_s: int = 60,
        ws_proxy: str = "none",
        http_trust_env: bool = False,
        on_dj_state: Callable[[str, str, str], Awaitable[None]] | None = None,
        adapter_factory: Callable[..., MOSSLiveProviderAdapter] | None = None,
    ) -> None:
        self._ws_url = ws_url
        self._api_key = api_key
        self._default_voice = default_voice
        self._control_plane_url = control_plane_url
        self._internal_token = internal_token
        self._max_concurrent = max(1, max_concurrent_sessions)
        self._idle_timeout_s = max(15, idle_timeout_s)
        self._moss_idle_timeout_s = moss_idle_timeout_s
        self._ws_proxy = ws_proxy
        self._http_trust_env = http_trust_env
        self._on_dj_state = on_dj_state
        self._adapter_factory = adapter_factory or MOSSLiveProviderAdapter

        self._sessions: dict[str, MOSSLiveProviderAdapter] = {}
        self._room_settings: dict[str, dict[str, Any]] = {}
        self._lock = asyncio.Lock()
        self._reaper_task: asyncio.Task[None] | None = None
        self._running = False

    @property
    def active_count(self) -> int:
        return len(self._sessions)

    def get(self, room_slug: str) -> MOSSLiveProviderAdapter | None:
        return self._sessions.get(room_slug)

    async def start(self) -> None:
        if self._running:
            return
        self._running = True
        self._reaper_task = asyncio.create_task(self._reaper_loop())

    async def stop(self) -> None:
        self._running = False
        if self._reaper_task:
            self._reaper_task.cancel()
            self._reaper_task = None
        await self.close_all()

    async def acquire(self, room_slug: str, mixer: RoomAudioMixer) -> MOSSLiveProviderAdapter:
        async with self._lock:
            existing = self._sessions.get(room_slug)
            if existing is not None:
                existing.touch_activity()
                return existing

            if len(self._sessions) >= self._max_concurrent:
                # Reap any already-idle session before rejecting
                await self._reap_idle_locked()
            if len(self._sessions) >= self._max_concurrent:
                raise PrivateLivePoolLimitError(
                    f"Concurrent private live session cap ({self._max_concurrent}) reached"
                )

            async def on_dj_audio(meta: AudioChunkMeta, pcm16: bytes) -> None:
                mixer.enqueue_dj_audio(meta, pcm16)

            async def on_dj_audio_done(run_id: str, turn_id: str) -> None:
                mixer.mark_dj_audio_done(run_id, turn_id)

            async def on_dj_audio_stop(run_id: str, turn_id: str) -> None:
                await mixer.stop_dj_audio(run_id, turn_id)

            async def on_room_dj_state(dj_state: str, transcript: str) -> None:
                if self._on_dj_state:
                    await self._on_dj_state(room_slug, dj_state, transcript)

            saved_settings = self._room_settings.get(room_slug) or {}
            adapter = self._adapter_factory(
                ws_url=self._ws_url,
                api_key=self._api_key,
                default_voice=self._default_voice,
                room_slug=room_slug,
                control_plane_url=self._control_plane_url,
                internal_token=self._internal_token,
                idle_timeout_s=self._moss_idle_timeout_s,
                ws_proxy=self._ws_proxy,
                http_trust_env=self._http_trust_env,
                on_dj_audio=on_dj_audio,
                on_dj_audio_done=on_dj_audio_done,
                on_dj_audio_stop=on_dj_audio_stop,
                on_dj_state=on_room_dj_state,
                is_private=True,
                persona_preset=saved_settings.get("persona_preset"),
                voice_override=saved_settings.get("dj_voice"),
            )
            await adapter.start()
            self._sessions[room_slug] = adapter
            logger.info(
                "Started on-demand private Live session for room=%s (active=%d/%d)",
                room_slug,
                len(self._sessions),
                self._max_concurrent,
            )
            return adapter

    async def apply_room_settings(self, room_slug: str, settings: dict[str, Any]) -> None:
        self._room_settings[room_slug] = dict(settings)
        adapter = self._sessions.get(room_slug)
        if adapter is not None:
            await adapter.apply_room_settings(settings)

    async def close_room(self, room_slug: str) -> None:
        async with self._lock:
            self._room_settings.pop(room_slug, None)
            adapter = self._sessions.pop(room_slug, None)
        if adapter is not None:
            logger.info("Closing private Live session for room=%s", room_slug)
            await adapter.stop()

    async def close_all(self) -> None:
        async with self._lock:
            items = list(self._sessions.items())
            self._sessions.clear()
        for slug, adapter in items:
            try:
                await adapter.stop()
            except Exception:
                logger.exception("Failed to stop private Live session for room=%s", slug)

    async def reap_idle_once(self) -> list[str]:
        async with self._lock:
            return await self._reap_idle_locked()

    async def _reap_idle_locked(self) -> list[str]:
        to_close: list[tuple[str, MOSSLiveProviderAdapter]] = []
        for slug, adapter in list(self._sessions.items()):
            if adapter.is_idle_for(self._idle_timeout_s):
                to_close.append((slug, adapter))
                self._sessions.pop(slug, None)
        closed_slugs: list[str] = []
        for slug, adapter in to_close:
            logger.info(
                "Reaping idle private Live session for room=%s (idle >= %ds)",
                slug,
                self._idle_timeout_s,
            )
            try:
                await adapter.stop()
            except Exception:
                logger.exception("Idle private Live stop failed for room=%s", slug)
            closed_slugs.append(slug)
        return closed_slugs

    async def _reaper_loop(self) -> None:
        while self._running:
            try:
                await asyncio.sleep(15.0)
                await self.reap_idle_once()
            except asyncio.CancelledError:
                break
            except Exception:
                logger.exception("PrivateLiveManager reaper tick failed")
