from __future__ import annotations

import json
import logging
import wave
from pathlib import Path
from typing import Any

import httpx
import pytest
from pydantic import ValidationError

from app.ace_worker.worker import ACEMusicBackend, ACEMusicWorkerLoop, GenerationResult
from app.config import Settings
from app.storage.audio_store import LocalDiskAudioStore
from app.text_model.generator import (
    DEFAULT_FALLBACK_TITLE,
    TITLE_HARD_WIDTH_DEFAULT,
    GeneratedTrackCopy,
    fallback_title,
    is_valid_title,
)


def _write_tiny_wav(path: Path) -> None:
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(48000)
        wf.writeframes(b"\x00\x00" * 480)


class _FakeBackend(ACEMusicBackend):
    def __init__(self) -> None:
        self.tasks: list[dict[str, Any]] = []

    async def generate(self, task: dict[str, Any], out_dir: Path) -> GenerationResult:
        self.tasks.append(dict(task))
        wav_path = out_dir / f"{task['id']}.wav"
        _write_tiny_wav(wav_path)
        return GenerationResult(
            wav_path=wav_path,
            title="ACE 兜底标题",
            actual_duration_sec=30.0,
            seed=77,
            bpm=104,
            musical_key="D minor",
            tags=["fake-ace"],
        )


class _FakeCopyGenerator:
    def __init__(
        self,
        result: GeneratedTrackCopy | None = None,
        error: Exception | None = None,
    ) -> None:
        self.result = result
        self.error = error
        self.tasks: list[dict[str, Any]] = []
        self.closed = False

    async def generate(self, task: dict[str, Any]) -> GeneratedTrackCopy:
        self.tasks.append(dict(task))
        if self.error is not None:
            raise self.error
        assert self.result is not None
        return self.result

    async def aclose(self) -> None:
        self.closed = True


class _ControlPlane:
    def __init__(self) -> None:
        self.requests: list[httpx.Request] = []
        self.payloads: list[dict[str, Any]] = []

    def handler(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        body = json.loads(request.content) if request.content else None
        self.payloads.append(body or {})
        assert request.headers.get("X-Internal-Token") == "internal-test-token"
        if request.url.path.endswith("/complete"):
            return httpx.Response(200, json={"ok": True})
        return httpx.Response(500, json={"error": "unexpected endpoint"})


@pytest.fixture
def no_transcode(monkeypatch: pytest.MonkeyPatch) -> None:
    import app.ace_worker.worker as worker_module

    monkeypatch.setattr(
        worker_module,
        "transcode_to_opus_or_wav",
        lambda wav_path, out_dir: (wav_path, "wav"),
    )


def _requested_task(**overrides: Any) -> dict[str, Any]:
    task: dict[str, Any] = {
        "id": "req-test-1",
        "station_id": "station-a",
        "source_type": "text",
        "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
        "lyrics": None,
        "vocal_style": "female",
        "language": "zh",
        "target_duration_sec": 60,
    }
    task.update(overrides)
    return task


async def _run_worker(
    tmp_path: Path,
    task: dict[str, Any],
    *,
    copy_result: GeneratedTrackCopy | None = None,
    copy_error: Exception | None = None,
    title_hard_width: int = TITLE_HARD_WIDTH_DEFAULT,
) -> tuple[_FakeBackend, _FakeCopyGenerator, _ControlPlane, LocalDiskAudioStore]:
    backend = _FakeBackend()
    copy_generator = _FakeCopyGenerator(copy_result, copy_error)
    control = _ControlPlane()
    store = LocalDiskAudioStore(tmp_path / "audio")
    async with httpx.AsyncClient(transport=httpx.MockTransport(control.handler)) as client:
        worker = ACEMusicWorkerLoop(
            worker_id="worker-test-1",
            control_plane_url="http://control.test",
            internal_token="internal-test-token",
            store=store,
            backend=backend,
            copy_generator=copy_generator,  # type: ignore[arg-type]
            http_client=client,
            title_hard_width=title_hard_width,
        )
        await worker._process_task(task)
    return backend, copy_generator, control, store


@pytest.mark.asyncio
async def test_requested_llm_lyrics_reach_ace_and_complete_payload(
    tmp_path: Path, no_transcode: None
) -> None:
    task = _requested_task(id="req-llm-1")
    lyrics = "细雨敲着玻璃窗\n桌角台灯还没关\n旧磁带转了一圈"
    copy = GeneratedTrackCopy(
        title="Old Cassette",
        lyrics=lyrics,
        title_source="llm",
        lyrics_source="llm",
    )
    backend, copy_generator, control, store = await _run_worker(
        tmp_path, task, copy_result=copy
    )

    assert copy_generator.tasks[0]["prompt"] == task["prompt"]
    assert backend.tasks[0]["lyrics"] == lyrics
    assert task["lyrics"] is None

    assert [r.url.path for r in control.requests] == [
        "/internal/v1/workers/requests/req-llm-1/complete"
    ]
    payload = control.payloads[0]
    assert set(payload) == {
        "worker_id",
        "title",
        "storage_key",
        "audio_codec",
        "audio_size_bytes",
        "actual_duration_sec",
        "generation_wall_sec",
        "seed",
        "bpm",
        "musical_key",
        "tags",
        "lyrics",
        "title_source",
        "lyrics_source",
    }
    assert payload["worker_id"] == "worker-test-1"
    assert payload["title"] == "Old Cassette"
    assert payload["title_source"] == "llm"
    assert payload["lyrics"] == lyrics
    assert payload["lyrics_source"] == "llm"
    assert payload["storage_key"] == "tracks/station-a/req-llm-1.wav"
    assert payload["audio_codec"] == "wav"
    assert payload["audio_size_bytes"] == store.resolve_path(payload["storage_key"]).stat().st_size
    assert store.exists(payload["storage_key"])
    assert payload["actual_duration_sec"] == 30.0
    assert payload["generation_wall_sec"] >= 0.1
    assert payload["seed"] == 77
    assert payload["bpm"] == 104
    assert payload["musical_key"] == "D minor"
    assert payload["tags"] == ["fake-ace"]


@pytest.mark.parametrize(
    ("source_type", "language"),
    [("autofill", "zh"), ("text", "instrumental")],
)
@pytest.mark.asyncio
async def test_autofill_or_instrumental_copy_lyrics_never_reach_ace(
    tmp_path: Path, no_transcode: None, source_type: str, language: str
) -> None:
    task = _requested_task(
        id="req-blocked-1", source_type=source_type, language=language
    )
    copy = GeneratedTrackCopy(
        title="Accidental Lyric Title",
        lyrics="这是不应送进 ACE 的歌词",
        title_source="llm",
        lyrics_source="llm",
    )
    backend, _, control, _ = await _run_worker(tmp_path, task, copy_result=copy)

    assert not str(backend.tasks[0].get("lyrics") or "").strip()
    payload = control.payloads[0]
    assert payload["title"] == copy.title
    assert payload["lyrics"] == copy.lyrics
    assert payload["lyrics_source"] == "llm"
    assert payload["title_source"] == "llm"


@pytest.mark.asyncio
async def test_user_lyrics_are_never_overwritten_by_copy(
    tmp_path: Path, no_transcode: None
) -> None:
    user_lyrics = "用户亲手写的歌词\n第二句"
    task = _requested_task(id="req-user-1", lyrics=user_lyrics)
    copy = GeneratedTrackCopy(
        title="Generated Title",
        lyrics="模型生成的不同歌词",
        title_source="llm",
        lyrics_source="llm",
    )
    backend, _, control, _ = await _run_worker(tmp_path, task, copy_result=copy)

    assert backend.tasks[0]["lyrics"] == user_lyrics
    payload = control.payloads[0]
    assert payload["lyrics"] == copy.lyrics
    assert payload["lyrics_source"] == "llm"


@pytest.mark.asyncio
async def test_copy_generator_error_uses_fallback_and_still_completes_audio(
    tmp_path: Path, no_transcode: None, caplog: pytest.LogCaptureFixture
) -> None:
    caplog.set_level(logging.WARNING, logger="ai-radio.ace-worker")
    prompt = "雨夜城市民谣，窗外细雨与暖黄台灯（微光版 #22:45）"
    task = _requested_task(id="req-copy-error", prompt=prompt)
    backend, copy_generator, control, store = await _run_worker(
        tmp_path, task, copy_error=RuntimeError("text model unavailable")
    )

    assert copy_generator.tasks
    assert len(backend.tasks) == 1
    assert not str(backend.tasks[0].get("lyrics") or "").strip()
    assert [r.url.path for r in control.requests] == [
        "/internal/v1/workers/requests/req-copy-error/complete"
    ]
    payload = control.payloads[0]
    assert payload["title"] == fallback_title(prompt) == DEFAULT_FALLBACK_TITLE
    assert payload["title"].isascii()
    assert payload["title_source"] == "fallback"
    assert payload["lyrics"] is None
    assert payload["lyrics_source"] == "none"
    assert store.exists(payload["storage_key"])
    assert any("Track copy generation failed" in record.message for record in caplog.records)


@pytest.fixture
def clean_text_model_env(monkeypatch: pytest.MonkeyPatch) -> None:
    for key in (
        "TEXT_MODEL_ENABLED",
        "TEXT_MODEL_BASE_URL",
        "TEXT_MODEL_NAME",
        "TEXT_MODEL_API_KEY",
        "TEXT_MODEL_TIMEOUT_S",
        "TEXT_MODEL_TOTAL_BUDGET_S",
        "TEXT_MODEL_DISABLE_THINKING",
        "TEXT_MODEL_LYRICS_MODE",
        "TEXT_MODEL_LYRICS_PROBABILITY",
        "TITLE_HARD_WIDTH",
    ):
        monkeypatch.delenv(key, raising=False)


def test_text_model_defaults_are_safe(clean_text_model_env: None) -> None:
    settings = Settings(_env_file=None)
    assert settings.text_model_enabled is False
    assert settings.text_model_lyrics_mode == "off"
    assert settings.text_model_total_budget_s == 8.0
    assert settings.title_hard_width == TITLE_HARD_WIDTH_DEFAULT == 40


@pytest.mark.parametrize("mode", ["requested_random", "requested_only"])
def test_explicit_requested_lyrics_modes_remain_available(
    clean_text_model_env: None, mode: str
) -> None:
    settings = Settings(_env_file=None, text_model_lyrics_mode=mode)
    assert settings.text_model_lyrics_mode == mode


@pytest.mark.parametrize(
    "base_url",
    [
        "http://localhost:8000/v1",
        "http://127.0.0.1:8000/v1",
        "http://[::1]:8000/v1",
        "https://text-model.example.com/v1",
    ],
)
def test_enabled_text_model_allows_loopback_http_and_remote_https(
    clean_text_model_env: None, base_url: str
) -> None:
    settings = Settings(
        _env_file=None,
        text_model_enabled=True,
        text_model_base_url=base_url,
        text_model_api_key="",
    )
    assert settings.text_model_enabled is True


@pytest.mark.parametrize(
    "base_url",
    ["http://192.168.1.5:8000/v1", "http://text-model.example.com/v1"],
)
@pytest.mark.parametrize("api_key", ["", "secret-key"])
def test_enabled_text_model_rejects_remote_plain_http(
    clean_text_model_env: None, base_url: str, api_key: str
) -> None:
    with pytest.raises(ValidationError, match="plain HTTP"):
        Settings(
            _env_file=None,
            text_model_enabled=True,
            text_model_base_url=base_url,
            text_model_api_key=api_key,
        )


def test_disabled_text_model_does_not_validate_endpoint(clean_text_model_env: None) -> None:
    settings = Settings(
        _env_file=None,
        text_model_enabled=False,
        text_model_base_url="http://text-model.example.com/v1",
    )
    assert settings.text_model_enabled is False


def test_env_example_matches_safe_lyrics_default() -> None:
    env_example = Path(__file__).resolve().parents[1] / ".env.example"
    lines = env_example.read_text(encoding="utf-8").splitlines()
    assert "TEXT_MODEL_ENABLED=false" in lines
    assert "TEXT_MODEL_LYRICS_MODE=off" in lines
    assert "TITLE_HARD_WIDTH=40" in lines


@pytest.mark.asyncio
async def test_generated_non_english_copy_title_is_replaced_with_english_fallback(
    tmp_path: Path, no_transcode: None
) -> None:
    task = _requested_task(
        id="req-non-en-title",
        prompt="Rainy evening drive, warm lamp by the window",
    )
    copy = GeneratedTrackCopy(
        title="夜里的歌",
        lyrics=None,
        title_source="llm",
        lyrics_source="none",
    )
    _, _, control, _ = await _run_worker(tmp_path, task, copy_result=copy)
    payload = control.payloads[0]
    assert payload["title"] == "Rainy evening drive"
    assert payload["title_source"] == "fallback"
    assert payload["title"].isascii()
    assert is_valid_title(payload["title"])


@pytest.mark.asyncio
async def test_user_requested_title_passes_through_worker(
    tmp_path: Path, no_transcode: None
) -> None:
    task = _requested_task(id="req-user-title", requested_title="《末班车》")
    copy = GeneratedTrackCopy(
        title="《末班车》",
        lyrics=None,
        title_source="user",
        lyrics_source="none",
    )
    _, _, control, _ = await _run_worker(tmp_path, task, copy_result=copy)
    payload = control.payloads[0]
    assert payload["title"] == "《末班车》"
    assert payload["title_source"] == "user"


@pytest.mark.asyncio
async def test_worker_without_copy_generator_normalizes_backend_title(
    tmp_path: Path, no_transcode: None
) -> None:
    task = _requested_task(
        id="req-backend-title", source_type="autofill", prompt="雨夜城市民谣"
    )
    task.pop("language", None)
    backend = _FakeBackend()
    control = _ControlPlane()
    store = LocalDiskAudioStore(tmp_path / "audio")
    async with httpx.AsyncClient(transport=httpx.MockTransport(control.handler)) as client:
        worker = ACEMusicWorkerLoop(
            worker_id="worker-test-1",
            control_plane_url="http://control.test",
            internal_token="internal-test-token",
            store=store,
            backend=backend,
            copy_generator=None,
            http_client=client,
        )
        await worker._process_task(task)
    assert backend.tasks[0]["prompt"] == "雨夜城市民谣"
    payload = control.payloads[0]
    assert payload["title"] == DEFAULT_FALLBACK_TITLE
    assert payload["title"] != "ACE 兜底标题"
    assert payload["title"].isascii()
    assert is_valid_title(payload["title"])


@pytest.mark.asyncio
async def test_autofill_missing_language_falls_back_to_english(
    tmp_path: Path, no_transcode: None
) -> None:
    task = _requested_task(
        id="req-autofill-en",
        source_type="autofill",
        prompt="清晨微风原声吉他民谣，明亮通透的晨间咖啡馆氛围",
    )
    task.pop("language", None)
    _, copy_generator, control, _ = await _run_worker(
        tmp_path, task, copy_error=RuntimeError("text model offline")
    )
    assert copy_generator.tasks[0].get("language") is None
    payload = control.payloads[0]
    assert payload["title"] == DEFAULT_FALLBACK_TITLE
    assert payload["title_source"] == "fallback"
    assert payload["title"].isascii()
    assert is_valid_title(payload["title"])


@pytest.mark.asyncio
async def test_copy_generator_shutdown_error_does_not_escape() -> None:
    from app.main import _close_copy_generator

    class _ExplodingClose:
        async def aclose(self) -> None:
            raise RuntimeError("close failed")

    await _close_copy_generator(_ExplodingClose())  # type: ignore[arg-type]
