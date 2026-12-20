from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from pydantic import ValidationError
from starlette.websockets import WebSocketDisconnect

import app.main as main_module
from app.config import Settings
from app.main import app, settings


def test_worker_settings_default_to_cdn_only_and_allow_non_prod_dev_token() -> None:
    configured = Settings(_env_file=None)
    assert configured.legacy_runtime_enabled is False
    assert configured.internal_token == "ai-radio-local-internal-token"


def test_production_requires_nonempty_internal_token() -> None:
    with pytest.raises(ValidationError, match="INTERNAL_TOKEN is required"):
        Settings(_env_file=None, environment="production", internal_token="")
    with pytest.raises(ValidationError, match="non-default secret of at least 32 characters"):
        Settings(_env_file=None, environment="production", internal_token="ai-radio-local-internal-token")
    with pytest.raises(ValidationError, match="non-default secret of at least 32 characters"):
        Settings(_env_file=None, environment="production", internal_token="too-short")
    production_token = "unit-test-production-token-0123456789"
    configured = Settings(
        _env_file=None,
        environment="production",
        internal_token=production_token,
    )
    assert configured.legacy_runtime_enabled is False
    assert configured.internal_token == production_token


def test_production_rejects_legacy_runtime() -> None:
    with pytest.raises(ValidationError, match="LEGACY_RUNTIME_ENABLED cannot be enabled in production"):
        Settings(
            _env_file=None,
            environment="production",
            internal_token="unit-test-production-token-0123456789",
            legacy_runtime_enabled=True,
        )


def test_cdn_only_lifespan_does_not_initialize_legacy_components(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[str] = []

    def forbidden(name: str):
        def fail(*_args, **_kwargs):
            calls.append(name)
            raise AssertionError(f"legacy runtime initialized in CDN-only mode: {name}")
        return fail

    monkeypatch.setattr(settings, "legacy_runtime_enabled", False)
    monkeypatch.setattr(main_module, "settings", settings)
    monkeypatch.setattr(main_module.MOSSLiveProviderAdapter, "start", forbidden("moss.start"))
    monkeypatch.setattr(main_module.PrivateLiveManager, "start", forbidden("private.start"))
    monkeypatch.setattr(main_module.ACEMusicWorkerLoop, "start", forbidden("ace.start"))
    monkeypatch.setattr(main_module.TrackCopyGenerator, "__init__", forbidden("text_model.init"))
    monkeypatch.setattr(main_module, "get_or_create_mixer", forbidden("mixer.create"))
    monkeypatch.setattr(main_module, "_get_control_http", forbidden("control_http"))

    with TestClient(app) as client:
        response = client.get("/media/v1/health")
        assert response.status_code == 200
    assert calls == []


def test_cdn_only_health_and_protected_read_routes(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    cdn_root = tmp_path / "cdn"
    tracks = cdn_root / "tracks"
    tracks.mkdir(parents=True)
    payload = bytes(range(32))
    (tracks / "sample.m4a").write_bytes(payload)
    monkeypatch.setattr(settings, "legacy_runtime_enabled", False)
    monkeypatch.setattr(settings, "media_cdn_dir", str(cdn_root))
    monkeypatch.setattr(settings, "internal_token", "unit-test-internal-token")
    monkeypatch.setattr(main_module, "settings", settings)

    with TestClient(app) as client:
        health = client.get("/media/v1/health")
        assert health.status_code == 200
        body = health.json()
        assert body["status"] == "ok"
        assert body["mode"] == "cdn_only"
        assert body["legacy_runtime_enabled"] is False
        assert body["private_room_enabled"] is False
        assert body["active_mixers"] == 0
        assert body["active_private_live_sessions"] == 0
        assert body["moss_ready"] is False
        assert body["ace_backend"] is None

        assert client.get("/media/v1/cdn/tracks/sample.m4a").status_code == 401
        assert client.get(
            "/media/v1/cdn/tracks/sample.m4a",
            headers={"X-Internal-Token": "wrong"},
        ).status_code == 401
        full = client.get(
            "/media/v1/cdn/tracks/sample.m4a",
            headers={"X-Internal-Token": "unit-test-internal-token"},
        )
        assert full.status_code == 200
        assert full.content == payload
        assert full.headers["content-type"] == "audio/mp4"
        partial = client.get(
            "/media/v1/cdn/tracks/sample.m4a",
            headers={"X-Internal-Token": "unit-test-internal-token", "Range": "bytes=4-7"},
        )
        assert partial.status_code == 206
        assert partial.content == payload[4:8]
        assert partial.headers["content-range"] == "bytes 4-7/32"
        head = client.head(
            "/media/v1/cdn/tracks/sample.m4a",
            headers={"X-Internal-Token": "unit-test-internal-token"},
        )
        assert head.status_code == 200
        assert head.content == b""


def test_cdn_only_rejects_legacy_routes_without_starting_runtime(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    cdn_root = tmp_path / "cdn"
    cdn_root.mkdir()
    monkeypatch.setattr(settings, "legacy_runtime_enabled", False)
    monkeypatch.setattr(settings, "media_cdn_dir", str(cdn_root))
    monkeypatch.setattr(settings, "internal_token", "unit-test-internal-token")
    monkeypatch.setattr(main_module, "settings", settings)

    with TestClient(app) as client:
        command = client.post(
            "/media/v1/rooms/main/commands",
            headers={"X-Internal-Token": "unit-test-internal-token"},
            json={"type": "pause"},
        )
        assert command.status_code == 404
        assert client.post(
            "/media/v1/storage/delete",
            headers={"X-Internal-Token": "unit-test-internal-token"},
            json={"storage_key": "tracks/must-not-delete.wav"},
        ).status_code == 404
        assert client.get(
            "/media/v1/storage/audio",
            params={"storage_key": "tracks/must-not-delete.wav"},
            headers={"X-Internal-Token": "unit-test-internal-token"},
        ).status_code == 404
        assert client.get("/stream/rooms/main/live.pcm").status_code == 404
        for path in (
            "/ws/media/rooms/main/listen",
            "/ws/media/rooms/main/mic?token=not-a-legacy-lease",
        ):
            with pytest.raises(WebSocketDisconnect):
                with client.websocket_connect(path):
                    pytest.fail(f"legacy websocket unexpectedly accepted: {path}")
    assert main_module.mixers == {}
    assert main_module.moss_adapter is None
    assert main_module.private_live_manager is None
    assert main_module.ace_worker is None


def test_internal_token_check_is_constant_time_and_rejects_mismatch(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(settings, "internal_token", "unit-test-internal-token")
    original = main_module.hmac.compare_digest
    compared: list[tuple[bytes, bytes]] = []

    def spy(left: bytes, right: bytes) -> bool:
        compared.append((left, right))
        return original(left, right)

    monkeypatch.setattr(main_module.hmac, "compare_digest", spy)
    main_module._require_internal("unit-test-internal-token")
    expected_digest = hashlib.sha256(b"unit-test-internal-token").digest()
    assert compared == [(expected_digest, expected_digest)]
    with pytest.raises(HTTPException) as exc_info:
        main_module._require_internal("wrong")
    assert exc_info.value.status_code == 401
    assert len(compared) == 2
    with pytest.raises(HTTPException) as missing:
        main_module._require_internal(None)
    assert missing.value.status_code == 401
    assert len(compared) == 2


def test_cdn_only_health_is_public_but_reports_no_private_runtime(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "legacy_runtime_enabled", False)
    with TestClient(app) as client:
        response = client.get("/media/v1/health")
    assert response.status_code == 200
    assert json.loads(response.content)["mode"] == "cdn_only"
