from pathlib import Path
import numpy as np
import pytest

from app.live_gateway.moss_adapter import AudioChunkMeta, MOSS_VOICES
from app.mixer.audio_mixer import DUCK_GAIN, RoomAudioMixer, SAMPLES_PER_FRAME
from app.storage.audio_store import LocalDiskAudioStore
from app.ace_worker.worker import MockACEMusicBackend


def test_local_disk_audio_store_roundtrip_and_traversal_guard(tmp_path: Path) -> None:
    store = LocalDiskAudioStore(tmp_path / "audio")
    src = tmp_path / "sample.wav"
    src.write_bytes(b"RIFFtest")

    size = store.put_file("tracks/st1/t1.wav", src)
    assert size == 8
    assert store.exists("tracks/st1/t1.wav")
    assert store.delete("tracks/st1/t1.wav") is True
    assert not store.exists("tracks/st1/t1.wav")

    with pytest.raises(ValueError):
        store.resolve_path("../../etc/passwd")


def test_default_moss_voice_catalog_contains_nefer() -> None:
    assert MOSS_VOICES["奈芙尔"] == "84f41cc8-f60e-4f3b-9d83-e7c0a7823f27"
    assert len(MOSS_VOICES) == 9


@pytest.mark.asyncio
async def test_audio_mixer_ducking_and_barge_in(tmp_path: Path) -> None:
    store = LocalDiskAudioStore(tmp_path / "audio")
    stopped_events: list[tuple[str, str, int]] = []

    async def on_stopped(run_id: str, turn_id: str, ms: int) -> None:
        stopped_events.append((run_id, turn_id, ms))

    mixer = RoomAudioMixer(room_id="room-1", store=store, on_dj_run_stopped=on_stopped)

    # Enqueue 100ms (5 frames) of DJ audio
    dj_pcm = (np.ones(SAMPLES_PER_FRAME * 5, dtype=np.int16) * 5000).tobytes()
    mixer.enqueue_dj_audio(AudioChunkMeta(run_id="r1", turn_id="t1", chunk_id="c1"), dj_pcm)

    # Render 2 frames (40ms) -> duck gain must drop below 1.0
    mixer.render_next_frame()
    mixer.render_next_frame()
    assert mixer._duck_gain < 1.0
    assert mixer._duck_gain >= DUCK_GAIN

    # Barge-in stop reports ~40ms played
    played_ms = await mixer.stop_dj_audio("r1", "t1")
    assert played_ms == 40
    assert stopped_events == [("r1", "t1", 40)]


@pytest.mark.asyncio
async def test_mock_ace_backend_generates_playable_wav(tmp_path: Path) -> None:
    backend = MockACEMusicBackend()
    res = await backend.generate(
        {"id": "req-1", "prompt": "雨夜城市民谣", "target_duration_sec": 10},
        tmp_path,
    )
    assert res.wav_path.exists()
    assert res.wav_path.stat().st_size > 10000
    assert res.actual_duration_sec == 10.0
