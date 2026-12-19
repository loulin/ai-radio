import wave
from pathlib import Path
import numpy as np
import pytest

from app.live_gateway.moss_adapter import AudioChunkMeta, MOSS_VOICES
from app.mixer.audio_mixer import DUCK_GAIN, RoomAudioMixer, SAMPLES_PER_FRAME
from app.storage.audio_store import LocalDiskAudioStore
from app.ace_worker.worker import MockACEMusicBackend
from app.text_model.generator import DEFAULT_FALLBACK_TITLE, is_valid_title


def _write_constant_wav(path: Path, *, frames: int, value: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    samples = np.full(frames * SAMPLES_PER_FRAME, value, dtype=np.int16)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(48000)
        wf.writeframes(samples.tobytes())


def _frame_value(pcm16: bytes) -> int:
    return int(np.frombuffer(pcm16, dtype=np.int16)[0])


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


def test_moss_voice_catalog_contains_warmth_preset() -> None:
    assert MOSS_VOICES["暖暖"] == "6c3152b1-1d4f-4e49-ade3-09f447712fec"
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
    # Backend fallback titles stay ASCII English even for a Chinese prompt.
    assert res.title == DEFAULT_FALLBACK_TITLE
    assert res.title.isascii()
    assert is_valid_title(res.title)


@pytest.mark.asyncio
async def test_natural_track_end_plays_full_track_then_gap_then_preloaded_next(
    tmp_path: Path,
) -> None:
    store = LocalDiskAudioStore(tmp_path / "audio")
    _write_constant_wav(store.resolve_path("first.wav"), frames=3, value=10000)
    _write_constant_wav(store.resolve_path("next.wav"), frames=3, value=5000)
    mixer = RoomAudioMixer(room_id="room-1", store=store, track_gap_ms=100)

    await mixer.play_track("first.wav", crossfade_ms=0)
    await mixer.preload_track("next.wav")

    rendered = [mixer.render_next_frame() for _ in range(8)]

    # The current track is never cut short and the next track never overlaps it.
    assert [_frame_value(row[0]) for row in rendered[:3]] == [9999, 9999, 9999]
    assert [_frame_value(row[0]) for row in rendered[3:]] == [0, 0, 0, 0, 0]
    # The transition is reported after the 100ms gap, when the next track starts.
    assert [row[4] for row in rendered] == [False] * 7 + [True]

    next_frame = mixer.render_next_frame()
    assert _frame_value(next_frame[0]) == 4999
    assert next_frame[4] is False


@pytest.mark.asyncio
async def test_without_preload_track_ended_fires_after_gap_and_play_starts_immediately(
    tmp_path: Path,
) -> None:
    store = LocalDiskAudioStore(tmp_path / "audio")
    _write_constant_wav(store.resolve_path("first.wav"), frames=2, value=10000)
    _write_constant_wav(store.resolve_path("next.wav"), frames=2, value=5000)
    mixer = RoomAudioMixer(room_id="room-1", store=store, track_gap_ms=60)

    await mixer.play_track("first.wav", crossfade_ms=0)
    assert [mixer.render_next_frame()[4] for _ in range(2)] == [False, False]
    # 60ms gap = 3 silent frames; the control plane is asked for the next track on the last one.
    gap_frames = [mixer.render_next_frame() for _ in range(3)]
    assert [_frame_value(row[0]) for row in gap_frames] == [0, 0, 0]
    assert [row[4] for row in gap_frames] == [False, False, True]

    await mixer.play_track("next.wav", crossfade_ms=2500)
    started = mixer.render_next_frame()
    assert _frame_value(started[0]) == 4999
    second = mixer.render_next_frame()
    assert _frame_value(second[0]) == 4999
    assert second[4] is False
    next_gap = [mixer.render_next_frame() for _ in range(3)]
    assert [row[4] for row in next_gap] == [False, False, True]


@pytest.mark.asyncio
async def test_manual_skip_during_track_does_not_wait_for_gap(tmp_path: Path) -> None:
    store = LocalDiskAudioStore(tmp_path / "audio")
    _write_constant_wav(store.resolve_path("first.wav"), frames=4, value=10000)
    _write_constant_wav(store.resolve_path("next.wav"), frames=2, value=5000)
    mixer = RoomAudioMixer(room_id="room-1", store=store, track_gap_ms=5000)

    await mixer.play_track("first.wav", crossfade_ms=0)
    assert _frame_value(mixer.render_next_frame()[0]) == 9999
    await mixer.play_track("next.wav", crossfade_ms=0)
    assert _frame_value(mixer.render_next_frame()[0]) == 4999


@pytest.mark.asyncio
async def test_pause_freezes_inter_track_gap(tmp_path: Path) -> None:
    store = LocalDiskAudioStore(tmp_path / "audio")
    _write_constant_wav(store.resolve_path("first.wav"), frames=1, value=10000)
    _write_constant_wav(store.resolve_path("next.wav"), frames=1, value=5000)
    mixer = RoomAudioMixer(room_id="room-1", store=store, track_gap_ms=40)

    await mixer.play_track("first.wav", crossfade_ms=0)
    await mixer.preload_track("next.wav")
    mixer.render_next_frame()
    assert mixer._gap_frames_remaining == 2
    mixer.pause()
    paused = [mixer.render_next_frame() for _ in range(4)]
    assert all(_frame_value(row[0]) == 0 and row[4] is False for row in paused)
    assert mixer._gap_frames_remaining == 2
    mixer.resume()
    assert mixer.render_next_frame()[4] is False
    assert mixer.render_next_frame()[4] is True
    assert _frame_value(mixer.render_next_frame()[0]) == 4999


def test_track_gap_setting_defaults_and_validation(monkeypatch: pytest.MonkeyPatch) -> None:
    from app.config import Settings

    monkeypatch.delenv("TRACK_GAP_MS", raising=False)
    assert Settings(_env_file=None).track_gap_ms == 2000
    monkeypatch.setenv("TRACK_GAP_MS", "0")
    assert Settings(_env_file=None).track_gap_ms == 0
    monkeypatch.setenv("TRACK_GAP_MS", "-1")
    with pytest.raises(ValueError):
        Settings(_env_file=None)
