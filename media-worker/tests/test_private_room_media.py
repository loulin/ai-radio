from __future__ import annotations

import asyncio
import unittest
from pathlib import Path

import numpy as np

from app.live_gateway.moss_adapter import (
    MOSSLiveProviderAdapter,
    PRIVATE_ROOM_TOOLS,
    RADIO_TOOLS,
)
from app.live_gateway.private_pool import PrivateLiveManager, PrivateLivePoolLimitError
from app.mixer.audio_mixer import RoomAudioMixer, SAMPLES_PER_FRAME
from app.storage.audio_store import LocalDiskAudioStore


class _FakePrivateAdapter:
    def __init__(self, **kwargs):
        self.kwargs = kwargs
        self.started = False
        self.stopped = False
        self.idle = False
        self.settings_applied: list[dict] = []

    async def start(self) -> None:
        self.started = True

    async def stop(self) -> None:
        self.stopped = True

    def touch_activity(self) -> None:
        self.idle = False

    def is_idle_for(self, _seconds: float) -> bool:
        return self.idle

    async def apply_room_settings(self, settings: dict) -> None:
        self.settings_applied.append(dict(settings))


class PrivateRoomMediaTests(unittest.IsolatedAsyncioTestCase):
    async def test_mixer_applies_music_volume_and_ducking_clamping(self) -> None:
        store = LocalDiskAudioStore(Path("/tmp/ai-radio-test-audio"))
        mixer = RoomAudioMixer(room_id="priv-test", store=store)
        mixer._music_samples = np.full(SAMPLES_PER_FRAME * 2, 0.5, dtype=np.float32)

        mixer.update_audio_settings(music_volume=0.0, dj_volume=0.8, ducking_db=-24.0)
        pcm_muted, *_ = mixer.render_next_frame()
        arr_muted = np.frombuffer(pcm_muted, dtype=np.int16)
        self.assertEqual(int(np.max(np.abs(arr_muted))), 0)

        mixer.update_audio_settings(music_volume=1.5, ducking_db=-50.0)
        self.assertEqual(mixer._music_volume, 1.0)
        self.assertAlmostEqual(mixer._duck_target_gain, 10 ** (-30.0 / 20.0), places=5)

    async def test_private_adapter_registers_private_tools_only_when_private(self) -> None:
        pub = MOSSLiveProviderAdapter(
            ws_url="wss://example.invalid",
            api_key="",
            default_voice="6c3152b1-1d4f-4e49-ade3-09f447712fec",
            room_slug="main",
            control_plane_url="http://127.0.0.1:3300",
            internal_token="tok",
            is_private=False,
        )
        priv = MOSSLiveProviderAdapter(
            ws_url="wss://example.invalid",
            api_key="",
            default_voice="6c3152b1-1d4f-4e49-ade3-09f447712fec",
            room_slug="priv-12345678",
            control_plane_url="http://127.0.0.1:3300",
            internal_token="tok",
            is_private=True,
            persona_preset="focus_buddy",
        )
        try:
            pub_names = {t["name"] for t in pub._build_session_payload()["tools"]}
            priv_names = {t["name"] for t in priv._build_session_payload()["tools"]}
            self.assertEqual(pub_names, {t["name"] for t in RADIO_TOOLS})
            self.assertEqual(priv_names, {t["name"] for t in RADIO_TOOLS + PRIVATE_ROOM_TOOLS})
            self.assertIn("set_music_volume", priv_names)
            self.assertNotIn("set_music_volume", pub_names)
        finally:
            await pub.stop()
            await priv.stop()

    def test_request_song_schema_exposes_all_song_controls(self) -> None:
        tool = next(t for t in RADIO_TOOLS if t["name"] == "request_song")
        props = tool["parameters"]["properties"]
        self.assertTrue(
            {
                "description",
                "title",
                "lyrics",
                "lyrics_mode",
                "vocal",
                "duration",
                "language",
                "bpm",
                "musical_key",
            }.issubset(props)
        )
        self.assertEqual(props["lyrics_mode"]["enum"], ["default", "generate", "none"])
    async def test_private_pool_concurrency_cap_and_idle_eviction(self) -> None:
        created: list[_FakePrivateAdapter] = []

        def factory(**kwargs):
            a = _FakePrivateAdapter(**kwargs)
            created.append(a)
            return a

        pool = PrivateLiveManager(
            ws_url="wss://example.invalid",
            api_key="",
            default_voice="6c3152b1-1d4f-4e49-ade3-09f447712fec",
            control_plane_url="http://127.0.0.1:3300",
            internal_token="tok",
            max_concurrent_sessions=2,
            idle_timeout_s=30,
            adapter_factory=factory,  # type: ignore[arg-type]
        )
        store = LocalDiskAudioStore(Path("/tmp/ai-radio-test-audio"))
        m1 = RoomAudioMixer(room_id="priv-1", store=store)
        m2 = RoomAudioMixer(room_id="priv-2", store=store)
        m3 = RoomAudioMixer(room_id="priv-3", store=store)

        a1 = await pool.acquire("priv-1", m1)
        a2 = await pool.acquire("priv-2", m2)
        self.assertEqual(pool.active_count, 2)
        self.assertTrue(a1.started and a2.started)

        with self.assertRaises(PrivateLivePoolLimitError):
            await pool.acquire("priv-3", m3)

        # Mark priv-1 idle; acquiring priv-3 should reap priv-1 first and succeed
        a1.idle = True
        a3 = await pool.acquire("priv-3", m3)
        self.assertTrue(a1.stopped)
        self.assertTrue(a3.started)
        self.assertEqual(pool.active_count, 2)

        await pool.apply_room_settings("priv-2", {"dj_voice": "御姐"})
        self.assertEqual(a2.settings_applied[-1]["dj_voice"], "御姐")

        await pool.close_all()
        self.assertEqual(pool.active_count, 0)
        self.assertTrue(a2.stopped and a3.stopped)


if __name__ == "__main__":
    unittest.main()
