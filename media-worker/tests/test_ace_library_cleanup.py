import json
from pathlib import Path

import httpx
import pytest
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, Response

from app.ace_worker.worker import HttpACEMusicBackend


class FakeACEMusic:
    """Small ASGI stand-in for the host ACE Music API (port 23765)."""

    def __init__(
        self,
        *,
        song_id: str = "song-1",
        events_status: str = "complete",
        library_status: int = 200,
    ) -> None:
        self.song_id = song_id
        self.events_status = events_status
        self.library_status = library_status
        self.library_calls: list[dict] = []
        self.created_payloads: list[dict] = []
        self.app = FastAPI()

        @self.app.post("/api/sessions")
        async def create_session(request: Request) -> dict:
            self.created_payloads.append(await request.json())
            return {"id": self.song_id, "status": "running"}

        @self.app.get("/api/sessions/{song_id}/events")
        async def session_events(song_id: str, since: int = 0) -> dict:
            return {
                "status": self.events_status,
                "events": [
                    {
                        "seq": 1,
                        "event": "metadata",
                        "metadata": {"duration": 42.0, "bpm": 110, "keyscale": "D minor"},
                    }
                ],
            }

        @self.app.get("/api/sessions/{song_id}/flac")
        async def session_flac(song_id: str) -> Response:
            return Response(b"fLaC-fake-audio-bytes", media_type="audio/flac")

        @self.app.post("/api/library")
        async def library(request: Request) -> JSONResponse:
            body = await request.json()
            self.library_calls.append(body)
            if self.library_status >= 400:
                return JSONResponse(
                    {"error": "unknown library action"}, status_code=self.library_status
                )
            return JSONResponse({"workspaces": [], "playlists": []})


def _client_for(fake: FakeACEMusic) -> httpx.AsyncClient:
    return httpx.AsyncClient(
        transport=httpx.ASGITransport(app=fake.app), base_url="http://ace.test"
    )


async def _generate_with(fake: FakeACEMusic, tmp_path: Path, **kwargs):
    async with _client_for(fake) as client:
        backend = HttpACEMusicBackend("http://ace.test", http_client=client, **kwargs)
        result = await backend.generate(
            {"id": "req-1", "prompt": "雨夜城市民谣", "target_duration_sec": 30},
            tmp_path,
        )
    return result


@pytest.mark.asyncio
async def test_http_ace_deletes_library_song_after_fetch(tmp_path: Path) -> None:
    fake = FakeACEMusic(song_id="song-1")
    result = await _generate_with(fake, tmp_path)

    assert result.wav_path.exists()
    assert result.wav_path.read_bytes() == b"fLaC-fake-audio-bytes"
    assert result.actual_duration_sec == 42.0
    assert result.bpm == 110
    assert result.musical_key == "D minor"

    # Exactly one delete, aimed at the song this call just rendered.
    assert fake.library_calls == [{"action": "delete_song", "id": "song-1"}]
    assert fake.created_payloads[0]["caption"] == "雨夜城市民谣"
    assert "bpm" not in fake.created_payloads[0]
    assert "keyscale" not in fake.created_payloads[0]


@pytest.mark.asyncio
async def test_http_ace_omits_language_for_instrumental(tmp_path: Path) -> None:
    fake = FakeACEMusic(song_id="song-instrumental")
    async with _client_for(fake) as client:
        backend = HttpACEMusicBackend("http://ace.test", http_client=client)
        await backend.generate(
            {
                "id": "req-instrumental",
                "prompt": "清晨 Lo-Fi 纯音乐",
                "language": "instrumental",
                "target_duration_sec": 30,
            },
            tmp_path,
        )
    payload = fake.created_payloads[0]
    assert "language" not in payload
    assert payload["caption"] == "清晨 Lo-Fi 纯音乐"

@pytest.mark.asyncio
async def test_http_ace_forwards_explicit_bpm_and_keyscale(tmp_path: Path) -> None:
    fake = FakeACEMusic(song_id="song-options")
    async with _client_for(fake) as client:
        backend = HttpACEMusicBackend("http://ace.test", http_client=client)
        await backend.generate(
            {
                "id": "req-options",
                "prompt": "雨夜城市民谣",
                "target_duration_sec": 30,
                "target_bpm": 128,
                "target_musical_key": "F# minor",
            },
            tmp_path,
        )
    payload = fake.created_payloads[0]
    assert payload["bpm"] == 128
    assert payload["keyscale"] == "F# minor"
@pytest.mark.asyncio
async def test_http_ace_library_delete_failure_keeps_finished_audio(
    tmp_path: Path, caplog
) -> None:
    fake = FakeACEMusic(song_id="song-2", library_status=500)
    result = await _generate_with(fake, tmp_path)

    # A failed cleanup must never lose the finished song.
    assert result.wav_path.exists()
    assert result.wav_path.read_bytes() == b"fLaC-fake-audio-bytes"
    assert fake.library_calls == [{"action": "delete_song", "id": "song-2"}]
    assert any("ACE library cleanup" in record.message for record in caplog.records)


@pytest.mark.asyncio
async def test_http_ace_library_transport_error_is_only_a_warning(tmp_path: Path) -> None:
    calls: list[str] = []

    def handler(request: httpx.Request) -> httpx.Response:
        path = request.url.path
        calls.append(path)
        if path == "/api/sessions":
            return httpx.Response(200, json={"id": "song-3", "status": "complete"})
        if path.endswith("/flac"):
            return httpx.Response(200, content=b"fLaC-transport")
        if path == "/api/library":
            raise httpx.ConnectError("ACE library unreachable", request=request)
        return httpx.Response(404, json={"error": "not found"})

    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as client:
        backend = HttpACEMusicBackend("http://ace.test", http_client=client)
        result = await backend.generate({"id": "req-3", "prompt": "清晨", "target_duration_sec": 30}, tmp_path)

    assert result.wav_path.read_bytes() == b"fLaC-transport"
    assert calls.count("/api/library") == 1


@pytest.mark.asyncio
async def test_http_ace_failed_generation_cleans_library(tmp_path: Path) -> None:
    fake = FakeACEMusic(song_id="song-4", events_status="failed")

    with pytest.raises(RuntimeError, match="song-4 ended with status failed"):
        await _generate_with(fake, tmp_path)

    assert fake.library_calls == [{"action": "delete_song", "id": "song-4"}]
    assert list(tmp_path.iterdir()) == []


@pytest.mark.asyncio
async def test_http_ace_delete_switch_can_be_disabled(tmp_path: Path) -> None:
    fake = FakeACEMusic(song_id="song-5")
    result = await _generate_with(fake, tmp_path, delete_after_fetch=False)

    assert result.wav_path.exists()
    assert fake.library_calls == []


@pytest.mark.asyncio
async def test_library_delete_only_targets_the_new_song(tmp_path: Path) -> None:
    fake = FakeACEMusic(song_id="fresh-abc123")
    await _generate_with(fake, tmp_path)

    ids = [call.get("id") for call in fake.library_calls]
    assert ids == ["fresh-abc123"]
    assert all(call.get("action") == "delete_song" for call in fake.library_calls)
    # No pre-existing user song id is ever sent to the library endpoint.
    assert "fresh-abc123" in json.dumps(fake.library_calls)
@pytest.mark.asyncio
async def test_ace_http_client_bypasses_system_proxy_by_default() -> None:
    backend = HttpACEMusicBackend("http://127.0.0.1:23765")
    async with backend._client() as client:
        assert client.trust_env is False
