#!/usr/bin/env python3
"""HISTORICAL legacy room/PCM acceptance (not the lean-launch acceptance).

This script submits legacy room requests, acquires microphone leases and reads
PCM. It mutates shared legacy queues and is therefore refused unless the caller
explicitly opts in with --allow-legacy-writes. That opt-in also requires an
isolated legacy deployment; lean-launch leaves AI_RADIO_LEGACY_ROOM_API_ENABLED
disabled and those routes return 410. For launch, verify /v1/config,
/v1/station/now, /v1/library and CDN Range instead (see container.sh verify).

Legacy debugging example (never against a shared/production station):
    python scripts/acceptance.py --allow-legacy-writes --skip-generation
"""

from __future__ import annotations

import argparse
import asyncio
import json
import math
import re
import sys
import time
import traceback
import uuid
from array import array
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Awaitable
from urllib.parse import quote, urlsplit

try:
    import httpx
    import websockets
except ImportError as exc:
    httpx = None
    websockets = None
    _DEPS_IMPORT_ERROR = exc
else:
    _DEPS_IMPORT_ERROR = None

PASS = "PASS"
FAIL = "FAIL"
SKIP = "SKIP"

DEFAULT_BASE_URL = "http://127.0.0.1:3300"
DEFAULT_MEDIA_URL = "ws://127.0.0.1:3310"
DEFAULT_ROOM = "main"
DEFAULT_TIMEOUT = 180.0

SAMPLE_RATE = 48000
FRAME_MS = 20
FRAME_SAMPLES = SAMPLE_RATE * FRAME_MS // 1000
FRAME_BYTES = FRAME_SAMPLES * 2
FRAME_RATE = SAMPLE_RATE / FRAME_SAMPLES

MAIN_DURATION_SEC = 20
CONCURRENCY_DURATION_SEC = 15
PCM_GENERATION_FRAMES = 100
PCM_SKIP_GENERATION_FRAMES = 50
SILENCE_PEAK = 32
MIN_NON_SILENT_RMS = 16.0
SOAK_STALL_SECONDS = 1.0
SOAK_MIN_COVERAGE = 0.85

PLAYBACK_STATES = {"idle", "playing", "dj_holding", "paused"}
ROOM_MODES = {"public", "private"}
TRACK_AUDIO_STATUSES = {"pending", "available", "evicted"}
WAIT_POLICIES = {"wait", "old_first"}
REQUEST_SOURCE_TYPES = {"voice", "text", "regenerate", "autofill"}
REQUEST_STATUSES = {"queued", "generating", "ready", "playing", "played", "cancelled", "failed"}
PLAY_QUEUE_ITEM_TYPES = {"requested", "cached_fallback", "replay", "autofill"}
PLAY_QUEUE_ITEM_STATUSES = {"queued", "playing", "played", "skipped"}
ACTIVE_REQUEST_STATUSES = {"queued", "generating"}


class AcceptanceFailure(Exception):
    """A required acceptance check failed."""


class CheckSkipped(Exception):
    """The check is conditional and does not apply in this run."""


@dataclass(frozen=True)
class CreatedRequest:
    request_id: str
    session_id: str
    prompt: str


@dataclass(frozen=True)
class CheckResult:
    name: str
    status: str
    detail: str
    elapsed_s: float


class Reporter:
    def __init__(self) -> None:
        self.results: list[CheckResult] = []

    def add(self, name: str, status: str, detail: str, elapsed_s: float) -> None:
        result = CheckResult(name=name, status=status, detail=_one_line(detail), elapsed_s=elapsed_s)
        self.results.append(result)
        print(f"[{status}] {name} ({elapsed_s:.2f}s) - {result.detail}", flush=True)

    def counts(self) -> tuple[int, int, int]:
        passed = sum(1 for r in self.results if r.status == PASS)
        failed = sum(1 for r in self.results if r.status == FAIL)
        skipped = sum(1 for r in self.results if r.status == SKIP)
        return passed, failed, skipped

    def summary(self, context: str, notes: list[str]) -> bool:
        passed, failed, skipped = self.counts()
        print("")
        print("=" * 96)
        print(f"AI Radio acceptance summary | {context}")
        print("-" * 96)
        for result in self.results:
            print(f"{result.status:<4} {result.name:<38} {result.detail}")
        if notes:
            print("-" * 96)
            for note in notes:
                print(f"NOTE {note}")
        print("-" * 96)
        overall = FAIL if failed else PASS
        print(f"Overall: {overall} | checks={len(self.results)} pass={passed} fail={failed} skip={skipped}")
        print("=" * 96)
        return overall == PASS


@dataclass
class PcmStats:
    frames: int = 0
    messages: int = 0
    text_frames: int = 0
    bad_frame_sizes: dict[int, int] = field(default_factory=dict)
    silent_frames: int = 0
    non_silent_frames: int = 0
    max_rms: float = 0.0
    max_peak: int = 0
    first_ts: float | None = None
    last_ts: float | None = None
    max_gap: float = 0.0
    stalls: int = 0

    def add(self, raw: Any, now: float) -> None:
        self.messages += 1
        if self.first_ts is None:
            self.first_ts = now
        else:
            self.max_gap = max(self.max_gap, now - self.last_ts)
        self.last_ts = now

        if isinstance(raw, str):
            self.text_frames += 1
            return
        if not isinstance(raw, (bytes, bytearray, memoryview)):
            self.bad_frame_sizes[-1] = self.bad_frame_sizes.get(-1, 0) + 1
            return
        data = bytes(raw)
        if len(data) != FRAME_BYTES:
            self.bad_frame_sizes[len(data)] = self.bad_frame_sizes.get(len(data), 0) + 1
            return

        rms, peak = pcm16_rms_peak(data)
        self.frames += 1
        self.max_rms = max(self.max_rms, rms)
        self.max_peak = max(self.max_peak, peak)
        if peak < SILENCE_PEAK:
            self.silent_frames += 1
        else:
            self.non_silent_frames += 1

    @property
    def observed_fps(self) -> float:
        if self.frames < 2 or self.first_ts is None or self.last_ts is None:
            return 0.0
        span = self.last_ts - self.first_ts
        return (self.frames - 1) / span if span > 0 else 0.0

    @property
    def silence_ratio(self) -> float:
        return self.silent_frames / self.frames if self.frames else 1.0

    def describe(self) -> str:
        return (
            f"frames={self.frames} messages={self.messages} text_frames={self.text_frames} "
            f"bad_sizes={dict(self.bad_frame_sizes)} silent={self.silent_frames} "
            f"silence_ratio={self.silence_ratio:.3f} max_rms={self.max_rms:.1f} "
            f"max_peak={self.max_peak} observed_fps={self.observed_fps:.1f} "
            f"max_gap={self.max_gap:.3f}s stalls={self.stalls}"
        )


def pcm16_rms_peak(data: bytes) -> tuple[float, int]:
    samples = array("h")
    samples.frombytes(data)
    if sys.byteorder != "little":
        samples.byteswap()
    total = 0
    peak = 0
    for sample in samples:
        value = abs(sample)
        if value > peak:
            peak = value
        total += sample * sample
    rms = math.sqrt(total / len(samples)) if samples else 0.0
    return rms, peak


def _one_line(value: str, limit: int = 800) -> str:
    text = " ".join(str(value).split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def _snippet(response: Any, limit: int = 300) -> str:
    try:
        text = response.text or ""
    except Exception:
        text = ""
    text = " ".join(text.split())
    return text if len(text) <= limit else text[: limit - 1] + "…"


def describe_response(response: Any) -> str:
    try:
        reason = response.reason_phrase or ""
    except Exception:
        reason = ""
    prefix = f"HTTP {response.status_code}"
    if reason:
        prefix += f" {reason}"
    return f"{prefix}; body={_snippet(response)!r}"


def _is_int(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def _is_num(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(float(value))


def _obj(value: Any, path: str) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise AcceptanceFailure(f"{path}: expected object, got {type(value).__name__}")
    return value


def _field(obj: dict[str, Any], key: str, path: str) -> Any:
    if key not in obj:
        raise AcceptanceFailure(f"{path}.{key}: missing field")
    return obj[key]


def _req_str(obj: dict[str, Any], key: str, path: str, *, nullable: bool = False, empty_ok: bool = False) -> str | None:
    value = _field(obj, key, path)
    if value is None and nullable:
        return None
    if not isinstance(value, str):
        raise AcceptanceFailure(f"{path}.{key}: expected string, got {type(value).__name__}")
    if not empty_ok and value == "":
        raise AcceptanceFailure(f"{path}.{key}: must be non-empty")
    return value


def _req_int(obj: dict[str, Any], key: str, path: str, *, nullable: bool = False, minimum: int | None = None) -> int | None:
    value = _field(obj, key, path)
    if value is None and nullable:
        return None
    if not _is_int(value):
        raise AcceptanceFailure(f"{path}.{key}: expected integer, got {value!r}")
    if minimum is not None and value < minimum:
        raise AcceptanceFailure(f"{path}.{key}: expected >= {minimum}, got {value!r}")
    return value


def _req_num(obj: dict[str, Any], key: str, path: str, *, nullable: bool = False, minimum: float | None = None) -> float | None:
    value = _field(obj, key, path)
    if value is None and nullable:
        return None
    if not _is_num(value):
        raise AcceptanceFailure(f"{path}.{key}: expected number, got {value!r}")
    if minimum is not None and float(value) < minimum:
        raise AcceptanceFailure(f"{path}.{key}: expected >= {minimum}, got {value!r}")
    return float(value)


def _req_bool(obj: dict[str, Any], key: str, path: str) -> bool:
    value = _field(obj, key, path)
    if not isinstance(value, bool):
        raise AcceptanceFailure(f"{path}.{key}: expected boolean, got {value!r}")
    return value


def _req_list(obj: dict[str, Any], key: str, path: str) -> list[Any]:
    value = _field(obj, key, path)
    if not isinstance(value, list):
        raise AcceptanceFailure(f"{path}.{key}: expected array, got {type(value).__name__}")
    return value


def _req_enum(obj: dict[str, Any], key: str, path: str, allowed: set[str]) -> str:
    value = _req_str(obj, key, path)
    assert value is not None
    if value not in allowed:
        raise AcceptanceFailure(f"{path}.{key}: expected one of {sorted(allowed)}, got {value!r}")
    return value


def validate_station(value: Any, path: str = "state.station") -> None:
    station = _obj(value, path)
    _req_str(station, "id", path)
    _req_str(station, "slug", path)
    _req_str(station, "name", path)
    _req_str(station, "dj_persona", path, empty_ok=True)
    _req_str(station, "dj_voice", path, empty_ok=True)
    _req_int(station, "default_bpm", path, minimum=1)
    _req_str(station, "default_key", path)
    _req_int(station, "default_duration_sec", path, minimum=1)


def validate_track(value: Any, path: str) -> None:
    track = _obj(value, path)
    _req_str(track, "id", path)
    _req_int(track, "track_no", path, minimum=1)
    _req_str(track, "station_id", path)
    _req_str(track, "title", path)
    _req_str(track, "caption", path, empty_ok=True)
    _req_str(track, "lyrics", path, nullable=True)
    _req_str(track, "vocal_style", path, nullable=True)
    _req_str(track, "language", path)
    tags = _req_list(track, "tags", path)
    for index, tag in enumerate(tags):
        if not isinstance(tag, str):
            raise AcceptanceFailure(f"{path}.tags[{index}]: expected string, got {tag!r}")
    _req_num(track, "duration_sec", path, minimum=0)
    _req_num(track, "bpm", path, nullable=True)
    _req_str(track, "musical_key", path, nullable=True)
    _req_enum(track, "audio_status", path, TRACK_AUDIO_STATUSES)
    _req_str(track, "storage_key", path, nullable=True)
    _req_bool(track, "is_pinned", path)
    _req_int(track, "play_count", path, minimum=0)
    _req_str(track, "last_played_at", path, nullable=True)
    _req_str(track, "created_at", path)


def validate_play_queue_item(value: Any, path: str) -> None:
    item = _obj(value, path)
    _req_str(item, "id", path)
    validate_track(_field(item, "track", path), f"{path}.track")
    _req_str(item, "song_request_id", path, nullable=True)
    _req_enum(item, "item_type", path, PLAY_QUEUE_ITEM_TYPES)
    _req_enum(item, "status", path, PLAY_QUEUE_ITEM_STATUSES)
    _req_num(item, "position", path, minimum=0)
    _req_str(item, "enqueued_by_session_id", path, nullable=True)


def validate_song_request(value: Any, path: str, *, active_only: bool = False) -> dict[str, Any]:
    request = _obj(value, path)
    _req_str(request, "id", path)
    _req_str(request, "room_id", path)
    _req_str(request, "requester_session_id", path)
    _req_enum(request, "source_type", path, REQUEST_SOURCE_TYPES)
    _req_str(request, "prompt", path)
    _req_str(request, "lyrics", path, nullable=True)
    _req_str(request, "vocal_style", path, nullable=True)
    _req_str(request, "language", path)
    _req_int(request, "target_duration_sec", path, minimum=1)
    _req_enum(request, "wait_policy", path, WAIT_POLICIES)
    status = _req_enum(request, "status", path, REQUEST_STATUSES)
    if active_only and status not in ACTIVE_REQUEST_STATUSES:
        raise AcceptanceFailure(f"{path}.status: expected active status, got {status!r}")
    _req_int(request, "priority", path)
    _req_num(request, "queue_position", path, nullable=True, minimum=0)
    _req_num(request, "eta_seconds", path, nullable=True, minimum=0)
    _req_str(request, "result_track_id", path, nullable=True)
    _req_str(request, "created_at", path)
    return request


def validate_room_state(value: Any, room_slug: str, path: str = "state") -> dict[str, Any]:
    state = _obj(value, path)
    _req_str(state, "id", path)
    slug = _req_str(state, "slug", path)
    assert slug is not None
    if slug != room_slug:
        raise AcceptanceFailure(f"{path}.slug: expected {room_slug!r}, got {slug!r}")
    _req_str(state, "name", path)
    _req_enum(state, "mode", path, ROOM_MODES)
    _req_int(state, "version", path, minimum=0)
    validate_station(_field(state, "station", path), f"{path}.station")
    playback_state = _req_enum(state, "playback_state", path, PLAYBACK_STATES)
    current_track = _field(state, "current_track", path)
    if current_track is not None:
        validate_track(current_track, f"{path}.current_track")
    started_at = _req_str(state, "playback_started_at", path, nullable=True)
    _req_int(state, "elapsed_seconds", path, minimum=0)
    next_track = _field(state, "next_track", path)
    if next_track is not None:
        validate_track(next_track, f"{path}.next_track")

    play_queue = _req_list(state, "play_queue", path)
    for index, item in enumerate(play_queue):
        validate_play_queue_item(item, f"{path}.play_queue[{index}]")
    generation_queue = _req_list(state, "generation_queue", path)
    for index, request in enumerate(generation_queue):
        validate_song_request(request, f"{path}.generation_queue[{index}]", active_only=True)

    mic = _obj(_field(state, "mic", path), f"{path}.mic")
    holder = _req_str(mic, "holder_session_id", f"{path}.mic", nullable=True)
    expires = _req_str(mic, "expires_at", f"{path}.mic", nullable=True)
    if (holder is None) != (expires is None):
        raise AcceptanceFailure(f"{path}.mic: holder_session_id and expires_at must both be null or both be set")
    _req_int(state, "listener_count", path, minimum=0)

    if playback_state == "playing" and (current_track is None or started_at is None):
        raise AcceptanceFailure(f"{path}: playback_state=playing requires current_track and playback_started_at")
    if play_queue:
        first_track = play_queue[0]["track"]
        if next_track is None:
            raise AcceptanceFailure(f"{path}.next_track: must not be null when play_queue is non-empty")
        if next_track.get("id") != first_track.get("id"):
            raise AcceptanceFailure(f"{path}.next_track: must match play_queue[0].track.id")
    elif next_track is not None:
        raise AcceptanceFailure(f"{path}.next_track: must be null when play_queue is empty")
    return state


def validate_envelope(value: Any, path: str = "ws event") -> dict[str, Any]:
    envelope = _obj(value, path)
    _req_str(envelope, "event", path)
    _req_str(envelope, "room_id", path)
    _req_int(envelope, "version", path, minimum=0)
    _req_str(envelope, "timestamp", path)
    _obj(_field(envelope, "payload", path), f"{path}.payload")
    return envelope

@dataclass(frozen=True)
class Endpoints:
    control_http: str
    control_ws: str
    media_http: str
    media_ws: str


def _parse_origin(
    raw: str, label: str, schemes: set[str], allowed_paths: set[str] | None = None
) -> tuple[str, str]:
    text = raw.strip()
    parts = urlsplit(text)
    scheme = parts.scheme.lower()
    if scheme not in schemes:
        raise ValueError(f"{label} 必须是 {sorted(schemes)} 开头的源地址，当前为 {raw!r}")
    if not parts.netloc:
        raise ValueError(f"{label} 缺少主机端口: {raw!r}")
    if parts.username is not None or parts.password is not None:
        raise ValueError(f"{label} 不得包含凭据: {raw!r}")
    paths = allowed_paths if allowed_paths is not None else {"", "/"}
    if parts.path not in paths or parts.query or parts.fragment:
        raise ValueError(f"{label} 路径不在允许范围内或带有查询/片段: {raw!r}")
    return scheme, parts.netloc


def resolve_endpoints(base_url: str, media_url: str, room: str | None = None) -> Endpoints:
    base_scheme, base_netloc = _parse_origin(base_url, "--base-url", {"http", "https"})
    media_paths = {"", "/"}
    if room is not None:
        media_paths.add(f"/ws/media/rooms/{quote(room, safe='')}/listen")
    media_scheme, media_netloc = _parse_origin(
        media_url, "--media-url", {"ws", "wss", "http", "https"}, media_paths
    )
    control_http = f"{base_scheme}://{base_netloc}"
    control_ws_scheme = "ws" if base_scheme == "http" else "wss"
    control_ws = f"{control_ws_scheme}://{base_netloc}"
    if media_scheme in ("ws", "wss"):
        media_ws = f"{media_scheme}://{media_netloc}"
        media_http_scheme = "http" if media_scheme == "ws" else "https"
        media_http = f"{media_http_scheme}://{media_netloc}"
    else:
        media_http = f"{media_scheme}://{media_netloc}"
        media_ws_scheme = "ws" if media_scheme == "http" else "wss"
        media_ws = f"{media_ws_scheme}://{media_netloc}"
    return Endpoints(
        control_http=control_http,
        control_ws=control_ws,
        media_http=media_http,
        media_ws=media_ws,
    )


async def connect_websocket(url: str, open_timeout: float, max_size: int = 4 * 1024 * 1024) -> Any:
    assert websockets is not None
    try:
        return await asyncio.wait_for(
            websockets.connect(
                url,
                open_timeout=open_timeout,
                close_timeout=2.0,
                max_size=max_size,
                proxy=None,
            ),
            timeout=open_timeout + 0.5,
        )
    except Exception as exc:
        raise AcceptanceFailure(f"WebSocket 连接失败: {url}; {type(exc).__name__}: {exc}") from exc


class RoomEventCollector:
    def __init__(self, url: str, open_timeout: float) -> None:
        self.url = url
        self.open_timeout = open_timeout
        self.ws: Any = None
        self.snapshot: dict[str, Any] | None = None
        self.messages: list[dict[str, Any]] = []
        self.parse_errors = 0
        self.envelope_errors = 0
        self.reader_error: str | None = None
        self._reader: asyncio.Task[None] | None = None

    @staticmethod
    def _decode_json(raw: Any) -> dict[str, Any]:
        if isinstance(raw, bytes):
            text = raw.decode("utf-8", errors="replace")
        elif isinstance(raw, str):
            text = raw
        else:
            raise ValueError(f"unexpected websocket payload type {type(raw).__name__}")
        value = json.loads(text)
        if not isinstance(value, dict):
            raise ValueError(f"expected JSON object, got {type(value).__name__}")
        return value

    async def connect(self) -> dict[str, Any]:
        self.ws = await connect_websocket(self.url, self.open_timeout)
        deadline = time.monotonic() + self.open_timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise AcceptanceFailure(f"房间 WebSocket 在 {self.open_timeout:.2f}s 内未发送 room.snapshot: {self.url}")
            try:
                raw = await asyncio.wait_for(self.ws.recv(), timeout=remaining)
            except TimeoutError as exc:
                raise AcceptanceFailure(f"房间 WebSocket 在 {self.open_timeout:.2f}s 内未发送 room.snapshot: {self.url}") from exc
            except Exception as exc:
                raise AcceptanceFailure(f"房间 WebSocket 在 room.snapshot 前关闭: {type(exc).__name__}: {exc}") from exc
            try:
                message = self._decode_json(raw)
            except Exception as exc:
                raise AcceptanceFailure(f"房间 WebSocket 首帧不是 JSON 对象: {exc}; raw={str(raw)[:160]!r}") from exc
            validate_envelope(message, "room websocket event")
            self.messages.append(message)
            if message.get("event") == "room.snapshot":
                self.snapshot = message
                break
        self._reader = asyncio.create_task(self._read_loop())
        return self.snapshot

    async def _read_loop(self) -> None:
        try:
            while True:
                raw = await self.ws.recv()
                try:
                    message = self._decode_json(raw)
                except Exception:
                    self.parse_errors += 1
                    continue
                self.messages.append(message)
                try:
                    validate_envelope(message, "room websocket event")
                except AcceptanceFailure:
                    self.envelope_errors += 1
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            self.reader_error = f"{type(exc).__name__}: {exc}"

    def event_counts(self) -> dict[str, int]:
        counts: dict[str, int] = {}
        for message in self.messages:
            event = message.get("event")
            name = event if isinstance(event, str) else "<invalid>"
            counts[name] = counts.get(name, 0) + 1
        return counts

    async def close(self) -> None:
        if self._reader is not None:
            self._reader.cancel()
            try:
                await self._reader
            except asyncio.CancelledError:
                pass
            except Exception:
                pass
            self._reader = None
        if self.ws is not None:
            try:
                await self.ws.close()
            except Exception:
                pass
            self.ws = None

class Acceptance:
    def __init__(self, args: argparse.Namespace, endpoints: Endpoints, run_id: str) -> None:
        if not getattr(args, "allow_legacy_writes", False):
            raise PermissionError(
                "Legacy acceptance writes shared queues/mic state; pass --allow-legacy-writes "
                "against an isolated legacy-enabled deployment to opt in."
            )
        self.args = args
        self.endpoints = endpoints
        self.run_id = run_id
        self.room = args.room
        self.room_q = quote(args.room, safe="")
        self.reporter = Reporter()
        self.notes: list[str] = []
        self.http: Any = None
        self.collector: RoomEventCollector | None = None
        self.initial_state: dict[str, Any] | None = None
        self.main_request_id: str | None = None
        self.main_prompt: str | None = None
        self.main_track_id: str | None = None
        self.limit_probe_response: Any = None
        self.limit_probe_error: str | None = None
        self.created_requests: dict[str, CreatedRequest] = {}
        self.mic_session_id = f"{args.session_prefix}-{run_id}-mic-a"
        self.mic_other_session_id = f"{args.session_prefix}-{run_id}-mic-b"
        self.mic_acquired = False
        self.mic_released = False
        self.resume_restore_needed = False
        self._last_state_snippet = ""
        self._last_tracks_snippet = ""
        self._last_tracks_error: str | None = None
        self.http_timeout = max(2.0, min(10.0, float(args.timeout)))
        self.ws_open_timeout = min(5.0, max(0.5, float(args.timeout)))
        self.requests_path = f"/api/v1/rooms/{self.room_q}/requests"
        self.state_path = f"/api/v1/rooms/{self.room_q}/state"
        self.tracks_path = f"/api/v1/rooms/{self.room_q}/tracks"
        self.room_ws_url = f"{endpoints.control_ws}/ws/rooms/{self.room_q}"
        self.media_ws_url = f"{endpoints.media_ws}/ws/media/rooms/{self.room_q}/listen"

    def _context(self) -> str:
        mode = "skip-generation" if self.args.skip_generation else "generation"
        return (
            f"room={self.room} mode={mode} base={self.endpoints.control_http} "
            f"media={self.endpoints.media_http} timeout={self.args.timeout:.1f}s "
            f"concurrency={self.args.concurrency} soak={self.args.soak_seconds:.1f}s run_id={self.run_id}"
        )

    async def run(self) -> int:
        assert httpx is not None
        self.http = httpx.AsyncClient(
            timeout=httpx.Timeout(self.http_timeout, connect=min(5.0, self.http_timeout)),
            limits=httpx.Limits(max_connections=64, max_keepalive_connections=16),
        )
        try:
            await self._run_checks()
        except AcceptanceFailure as exc:
            self.reporter.add("unexpected.failure", FAIL, str(exc), 0.0)
        except Exception as exc:
            traceback.print_exc()
            self.reporter.add("unexpected.error", FAIL, f"{type(exc).__name__}: {exc}", 0.0)
        finally:
            await self._teardown()
            if self.http is not None:
                await self.http.aclose()
        ok = self.reporter.summary(self._context(), self.notes)
        return 0 if ok else 1

    async def _check(self, name: str, coro: Awaitable[str]) -> bool:
        started = time.monotonic()
        try:
            detail = await coro
        except CheckSkipped as exc:
            self.reporter.add(name, SKIP, str(exc), time.monotonic() - started)
            return False
        except AcceptanceFailure as exc:
            self.reporter.add(name, FAIL, str(exc), time.monotonic() - started)
            return False
        except Exception as exc:
            self.reporter.add(name, FAIL, f"{type(exc).__name__}: {exc}", time.monotonic() - started)
            return False
        self.reporter.add(name, PASS, detail, time.monotonic() - started)
        return True

    def _skip(self, name: str, reason: str) -> None:
        self.reporter.add(name, SKIP, reason, 0.0)

    async def _request_url(
        self,
        method: str,
        url: str,
        label: str,
        *,
        session_id: str | None = None,
        json_body: Any = None,
        params: Any = None,
    ) -> Any:
        assert self.http is not None
        headers: dict[str, str] = {}
        if session_id is not None:
            headers["X-Client-Session-Id"] = session_id
        try:
            return await self.http.request(method, url, headers=headers, json=json_body, params=params)
        except Exception as exc:
            raise AcceptanceFailure(f"{method} {label} 请求失败: {type(exc).__name__}: {exc}") from exc

    async def _request(
        self,
        method: str,
        label: str,
        *,
        session_id: str | None = None,
        json_body: Any = None,
        params: Any = None,
    ) -> Any:
        return await self._request_url(
            method,
            f"{self.endpoints.control_http}{label}",
            label,
            session_id=session_id,
            json_body=json_body,
            params=params,
        )

    def _expect_success(self, response: Any, method: str, label: str) -> Any:
        if not getattr(response, "is_success", False):
            raise AcceptanceFailure(f"{method} {label} -> {describe_response(response)}")
        return response

    def _json(self, response: Any, method: str, label: str) -> Any:
        try:
            return response.json()
        except Exception as exc:
            raise AcceptanceFailure(
                f"{method} {label} -> HTTP {response.status_code} 但响应不是 JSON; body={_snippet(response)!r}"
            ) from exc

    async def _get_state(self) -> dict[str, Any]:
        response = await self._request("GET", self.state_path)
        self._expect_success(response, "GET", self.state_path)
        data = self._json(response, "GET", self.state_path)
        try:
            state = validate_room_state(data, self.room, "state")
        except AcceptanceFailure as exc:
            raise AcceptanceFailure(
                f"{exc}; GET {self.state_path} -> HTTP {response.status_code} body={_snippet(response)!r}"
            ) from exc
        self._last_state_snippet = _snippet(response)
        return state

    async def _post_snapshot(self, action: str) -> dict[str, Any]:
        label = f"/api/v1/rooms/{self.room_q}/playback/{action}"
        response = await self._request("POST", label)
        self._expect_success(response, "POST", label)
        data = self._json(response, "POST", label)
        try:
            return validate_room_state(data, self.room, f"playback.{action}")
        except AcceptanceFailure as exc:
            raise AcceptanceFailure(
                f"{exc}; POST {label} -> HTTP {response.status_code} body={_snippet(response)!r}"
            ) from exc

    async def _query_tracks(self) -> list[dict[str, Any]]:
        response = await self._request("GET", self.tracks_path, params={"q": self.run_id, "limit": 20})
        self._expect_success(response, "GET", self.tracks_path)
        data = self._json(response, "GET", self.tracks_path)
        if not isinstance(data, dict) or not isinstance(data.get("items"), list):
            raise AcceptanceFailure(
                f"GET {self.tracks_path} -> HTTP {response.status_code} 缺少 items 数组; body={_snippet(response)!r}"
            )
        items = data["items"]
        for index, item in enumerate(items):
            try:
                validate_track(item, f"tracks[{index}]")
            except AcceptanceFailure as exc:
                raise AcceptanceFailure(
                    f"{exc}; GET {self.tracks_path} -> HTTP {response.status_code} body={_snippet(response)!r}"
                ) from exc
        self._last_tracks_snippet = _snippet(response)
        return items

    @staticmethod
    def _queue_entry(state: dict[str, Any], request_id: str) -> dict[str, Any] | None:
        for entry in state["generation_queue"]:
            if entry["id"] == request_id:
                return entry
        return None

    @staticmethod
    def _find_track_in_state(
        state: dict[str, Any], prompt: str, request_id: str | None
    ) -> dict[str, Any] | None:
        current = state.get("current_track")
        if isinstance(current, dict) and current.get("caption") == prompt:
            return current
        for item in state["play_queue"]:
            track = item["track"]
            if request_id is not None and item.get("song_request_id") == request_id:
                return track
            if track.get("caption") == prompt:
                return track
        return None

    async def _find_track_via_query(self, prompt: str) -> dict[str, Any] | None:
        items = await self._query_tracks()
        for item in items:
            if item.get("caption") == prompt and item.get("audio_status") == "available":
                return item
        return None

    async def _try_find_track_via_query(self, prompt: str) -> dict[str, Any] | None:
        try:
            track = await self._find_track_via_query(prompt)
        except Exception as exc:
            self._last_tracks_error = f"{type(exc).__name__}: {exc}"
            return None
        self._last_tracks_error = None
        return track

    def parse_iso_utc(self, value: str) -> datetime:
        try:
            parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
        except ValueError as exc:
            raise AcceptanceFailure(f"无法解析时间戳 {value!r}: {exc}") from exc
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=timezone.utc)
        return parsed.astimezone(timezone.utc)

    async def _run_checks(self) -> None:
        control_ok = await self._check("health.control_plane", self._check_control_health())
        media_ok = await self._check("health.media", self._check_media_health())

        state_ok = False
        if control_ok:
            state_ok = await self._check("state.room_snapshot_structure", self._check_initial_state())
        else:
            self._skip("state.room_snapshot_structure", "控制面 /health 未通过，无法验证房间状态")

        if state_ok:
            await self._check("ws.room_snapshot", self._check_room_ws())
        else:
            self._skip("ws.room_snapshot", "房间状态未通过，无法验证 room.snapshot")

        if state_ok:
            mic_ok = await self._check("mic.acquire", self._check_mic_acquire())
            if mic_ok:
                await self._check("mic.second_session_409", self._check_mic_conflict())
                await self._check("mic.release", self._check_mic_release())
            else:
                self._skip("mic.second_session_409", "mic.acquire 未通过")
                self._skip("mic.release", "mic.acquire 未通过")
        else:
            self._skip("mic.acquire", "房间状态未通过")
            self._skip("mic.second_session_409", "房间状态未通过")
            self._skip("mic.release", "房间状态未通过")

        generation_checks = [
            "request.submit",
            "request.session_conflict_409",
            "request.queue_ready_playing",
            "media.pcm_non_silent",
            "playback.pause_resume",
            "concurrency.requests_enqueued",
        ]

        if self.args.skip_generation:
            if media_ok:
                await self._check("media.pcm_stream_frames", self._check_pcm_stream_skip_generation())
            else:
                self._skip("media.pcm_stream_frames", "媒体面 /media/v1/health 未通过")
            for name in generation_checks:
                self._skip(name, "--skip-generation 已启用")
        elif not state_ok:
            for name in generation_checks:
                self._skip(name, "房间状态未通过")
        elif not media_ok:
            for name in generation_checks:
                self._skip(name, "媒体面 /media/v1/health 未通过")
        else:
            setup_ok = True
            if self.initial_state is not None and self.initial_state["playback_state"] == "paused":
                setup_ok = await self._check("setup.resume_paused_room", self._resume_initial_pause())
            if not setup_ok:
                for name in generation_checks:
                    self._skip(name, "初始暂停恢复失败，未继续点歌")
            else:
                submit_ok = await self._check("request.submit", self._check_request_submit())
                life_ok = False
                if submit_ok:
                    await self._check("request.session_conflict_409", self._check_request_conflict())
                    life_ok = await self._check("request.queue_ready_playing", self._check_request_lifecycle())
                else:
                    self._skip("request.session_conflict_409", "request.submit 未通过")
                    self._skip("request.queue_ready_playing", "request.submit 未通过")
                if life_ok:
                    await self._check("media.pcm_non_silent", self._check_pcm_non_silent())
                else:
                    self._skip("media.pcm_non_silent", "生成曲目未到达 playing")
                await self._check("playback.pause_resume", self._check_pause_resume())
                if self.args.concurrency >= 2:
                    await self._check("concurrency.requests_enqueued", self._check_concurrency())
                else:
                    self._skip("concurrency.requests_enqueued", f"--concurrency={self.args.concurrency} (<2)")

        if self.args.soak_seconds > 0:
            if media_ok and state_ok:
                await self._check("soak.pcm_and_state", self._check_soak())
            else:
                self._skip("soak.pcm_and_state", "媒体面或房间状态未通过")
        else:
            self._skip("soak.pcm_and_state", "--soak-seconds=0，未启用")

    async def _check_control_health(self) -> str:
        response = await self._request("GET", "/health")
        self._expect_success(response, "GET", "/health")
        data = self._json(response, "GET", "/health")
        if not isinstance(data, dict):
            raise AcceptanceFailure(f"GET /health -> {describe_response(response)}; expected JSON object")
        if data.get("status") != "ok":
            raise AcceptanceFailure(f"GET /health -> {describe_response(response)}; status={data.get('status')!r}")
        return f"HTTP {response.status_code} status=ok service={data.get('service')!r}"

    async def _check_media_health(self) -> str:
        url = f"{self.endpoints.media_http}/media/v1/health"
        label = "/media/v1/health"
        response = await self._request_url("GET", url, label)
        self._expect_success(response, "GET", label)
        data = self._json(response, "GET", label)
        if not isinstance(data, dict):
            raise AcceptanceFailure(f"GET {label} -> {describe_response(response)}; expected JSON object")
        if data.get("status") != "ok":
            raise AcceptanceFailure(f"GET {label} -> {describe_response(response)}; status={data.get('status')!r}")
        return (
            f"HTTP {response.status_code} status=ok ace_backend={data.get('ace_backend')!r} "
            f"moss_ready={data.get('moss_ready')!r} active_mixers={data.get('active_mixers')!r}"
        )

    async def _check_initial_state(self) -> str:
        state = await self._get_state()
        self.initial_state = state
        current = state["current_track"]
        current_title = current["title"] if isinstance(current, dict) else None
        return (
            f"HTTP 200 slug={state['slug']} version={state['version']} "
            f"playback={state['playback_state']} current={current_title!r} "
            f"play_queue={len(state['play_queue'])} generation_queue={len(state['generation_queue'])} "
            f"mic_held={state['mic']['holder_session_id'] is not None} listeners={state['listener_count']}"
        )

    async def _check_room_ws(self) -> str:
        collector = RoomEventCollector(self.room_ws_url, self.ws_open_timeout)
        self.collector = collector
        envelope = await collector.connect()
        if envelope.get("event") != "room.snapshot":
            raise AcceptanceFailure(f"房间 WebSocket 首条匹配事件不是 room.snapshot，而是 {envelope.get('event')!r}")
        payload = validate_room_state(envelope["payload"], self.room, "ws.room_snapshot.payload")
        if envelope["room_id"] != payload["id"]:
            raise AcceptanceFailure(
                f"room.snapshot envelope.room_id={envelope['room_id']!r} 与 payload.id={payload['id']!r} 不一致"
            )
        if self.initial_state is not None and payload["id"] != self.initial_state["id"]:
            raise AcceptanceFailure("room.snapshot 的 room id 与 GET state 不一致")
        return (
            f"event=room.snapshot room_id={payload['id']} version={envelope['version']} "
            f"playback={payload['playback_state']} elapsed={payload['elapsed_seconds']} "
            f"listeners={payload['listener_count']}"
        )

    async def _check_mic_acquire(self) -> str:
        state = await self._get_state()
        holder = state["mic"]["holder_session_id"]
        if holder is not None:
            raise AcceptanceFailure(
                f"麦克风当前被其他会话占用（expires_at={state['mic']['expires_at']}）；"
                "本脚本不会抢占他人租约，请释放后重试"
            )
        label = f"/api/v1/rooms/{self.room_q}/mic/acquire"
        response = await self._request("POST", label, session_id=self.mic_session_id)
        if not response.is_success:
            raise AcceptanceFailure(f"POST {label} -> {describe_response(response)}")
        self.mic_acquired = True
        try:
            data = response.json()
        except Exception as exc:
            raise AcceptanceFailure(
                f"POST {label} -> HTTP {response.status_code} 但响应不是 JSON（省略响应体以避免输出租约令牌）"
            ) from exc
        if not isinstance(data, dict):
            raise AcceptanceFailure(f"POST {label} -> HTTP {response.status_code} 但响应不是对象（省略响应体）")
        token = data.get("mic_lease_token")
        if not isinstance(token, str) or not token:
            raise AcceptanceFailure(f"POST {label} -> HTTP {response.status_code} 缺少 mic_lease_token")
        expires = data.get("expires_at")
        room_id = data.get("room_id")
        if not isinstance(expires, str) or not expires:
            raise AcceptanceFailure(f"POST {label} -> HTTP {response.status_code} 缺少 expires_at")
        try:
            expires_at = self.parse_iso_utc(expires)
        except AcceptanceFailure as exc:
            raise AcceptanceFailure(
                f"POST {label} -> HTTP {response.status_code} expires_at 不可解析: {expires!r}"
            ) from exc
        if expires_at <= datetime.now(timezone.utc):
            raise AcceptanceFailure(f"POST {label} -> HTTP {response.status_code} expires_at 已过期: {expires!r}")
        if room_id != state["id"]:
            raise AcceptanceFailure(
                f"POST {label} -> HTTP {response.status_code} room_id={room_id!r} 与房间状态 id 不一致"
            )
        fresh = await self._get_state()
        if fresh["mic"]["holder_session_id"] != self.mic_session_id:
            raise AcceptanceFailure(f"POST {label} 成功后 GET state 的 mic.holder_session_id 未指向本脚本会话")
        return f"HTTP {response.status_code}; token=present; expires_at={expires}; state holder matches"

    async def _check_mic_conflict(self) -> str:
        if not self.mic_acquired:
            raise CheckSkipped("本脚本未持有麦克风租约")
        label = f"/api/v1/rooms/{self.room_q}/mic/acquire"
        response = await self._request("POST", label, session_id=self.mic_other_session_id)
        if response.is_success:
            raise AcceptanceFailure(
                f"POST {label}（第二会话）期望 HTTP 409 MIC_OCCUPIED，实际 HTTP {response.status_code} 成功（响应可能含租约令牌，已脱敏省略）"
            )
        if response.status_code != 409:
            raise AcceptanceFailure(f"POST {label}（第二会话）期望 HTTP 409，实际 {describe_response(response)}")
        try:
            data = response.json()
        except Exception as exc:
            raise AcceptanceFailure(
                f"POST {label}（第二会话）-> HTTP 409 但响应不是 JSON; body={_snippet(response)!r}"
            ) from exc
        if not isinstance(data, dict) or data.get("code") != "MIC_OCCUPIED":
            raise AcceptanceFailure(
                f"POST {label}（第二会话）-> HTTP 409 但 code={data.get('code') if isinstance(data, dict) else data!r}; "
                f"body={_snippet(response)!r}"
            )
        fresh = await self._get_state()
        if fresh["mic"]["holder_session_id"] != self.mic_session_id:
            raise AcceptanceFailure("第二会话被拒绝后，麦克风持有者发生变化")
        return "第二会话 HTTP 409 code=MIC_OCCUPIED；原持有者保持不变"

    async def _check_mic_release(self) -> str:
        if not self.mic_acquired:
            raise CheckSkipped("本脚本未持有麦克风租约")
        label = f"/api/v1/rooms/{self.room_q}/mic/release"
        response = await self._request("POST", label, session_id=self.mic_session_id)
        self._expect_success(response, "POST", label)
        data = self._json(response, "POST", label)
        if not isinstance(data, dict) or data.get("ok") is not True:
            raise AcceptanceFailure(f"POST {label} -> {describe_response(response)}; 期望 ok=true")
        fresh = await self._get_state()
        if fresh["mic"]["holder_session_id"] is not None:
            raise AcceptanceFailure(
                f"POST {label} -> HTTP {response.status_code} 成功后 GET state 仍显示麦克风被占用"
            )
        self.mic_acquired = False
        return f"HTTP {response.status_code} ok=true; state holder=null"

    async def _resume_initial_pause(self) -> str:
        self.resume_restore_needed = True
        snapshot = await self._post_snapshot("resume")
        if snapshot["playback_state"] == "paused":
            raise AcceptanceFailure("POST playback/resume 后 playback_state 仍为 paused")
        self.notes.append("房间初始为 paused，已临时 resume 以验证播放链路，结束时恢复 paused")
        return f"初始 paused；resume 后 playback_state={snapshot['playback_state']}"

    def _session(self, tag: str) -> str:
        return f"{self.args.session_prefix}-{self.run_id}-{tag}"

    def _prompt(self, tag: str) -> str:
        return f"[{self.args.session_prefix}:{self.run_id}] {tag}"

    def _record_request(self, session_id: str, prompt: str, request_id: str) -> None:
        if request_id not in self.created_requests:
            self.created_requests[request_id] = CreatedRequest(
                request_id=request_id,
                session_id=session_id,
                prompt=prompt,
            )

    async def _check_request_submit(self) -> str:
        self.main_prompt = self._prompt("深夜城市民谣，温柔女声（自动验收）")
        self.main_session = self._session("main")
        label = self.requests_path
        body = {
            "prompt": self.main_prompt,
            "target_duration_sec": MAIN_DURATION_SEC,
            "wait_policy": "wait",
            "language": "zh",
        }
        response = await self._request("POST", label, session_id=self.main_session, json_body=body)
        self._expect_success(response, "POST", label)
        data = self._json(response, "POST", label)
        if not isinstance(data, dict):
            raise AcceptanceFailure(f"POST {label} -> {describe_response(response)}; expected JSON object")
        outcome = data.get("outcome")
        if outcome != "queued":
            raise AcceptanceFailure(
                f"POST {label} 期望 outcome=queued（唯一 prompt 不应命中缓存），实际 outcome={outcome!r}; "
                f"body={_snippet(response)!r}"
            )
        request = data.get("request")
        try:
            request = validate_song_request(request, "request")
        except AcceptanceFailure as exc:
            raise AcceptanceFailure(
                f"POST {label} -> HTTP {response.status_code} 响应 request 结构异常: {exc}; body={_snippet(response)!r}"
            ) from exc
        request_status = request["status"]
        if request_status not in ACTIVE_REQUEST_STATUSES:
            raise AcceptanceFailure(
                f"POST {label} 响应 request.status={request_status!r}，期望 queued/generating; "
                f"body={_snippet(response)!r}"
            )
        self.main_request_id = request["id"]
        self.main_initial_status = request_status
        self._record_request(self.main_session, self.main_prompt, self.main_request_id)

        probe_prompt = self._prompt("第二请求（用于验证同会话单活跃点歌限制）")
        probe_body = {
            "prompt": probe_prompt,
            "target_duration_sec": CONCURRENCY_DURATION_SEC,
            "wait_policy": "wait",
            "language": "zh",
        }
        try:
            self.limit_probe_response = await self._request(
                "POST", label, session_id=self.main_session, json_body=probe_body
            )
            if self.limit_probe_response.is_success:
                try:
                    probe_data = self.limit_probe_response.json()
                except Exception:
                    probe_data = None
                if isinstance(probe_data, dict) and isinstance(probe_data.get("request"), dict):
                    probe_request = probe_data["request"]
                    probe_id = probe_request.get("id")
                    if isinstance(probe_id, str) and probe_id:
                        self._record_request(self.main_session, probe_prompt, probe_id)
        except Exception as exc:
            self.limit_probe_error = f"{type(exc).__name__}: {exc}"

        state = await self._get_state()
        entry = self._queue_entry(state, self.main_request_id)
        early_track = self._find_track_in_state(state, self.main_prompt, self.main_request_id)
        if entry is None and early_track is None:
            early_track = await self._try_find_track_via_query(self.main_prompt)
        deadline = time.monotonic() + min(3.0, max(0.5, float(self.args.timeout)))
        while entry is None and early_track is None and time.monotonic() < deadline:
            await asyncio.sleep(0.2)
            state = await self._get_state()
            entry = self._queue_entry(state, self.main_request_id)
            early_track = self._find_track_in_state(state, self.main_prompt, self.main_request_id)
            if entry is None and early_track is None:
                early_track = await self._try_find_track_via_query(self.main_prompt)
        if entry is None and early_track is None:
            raise AcceptanceFailure(
                f"POST {label} 已接受 request={self.main_request_id}，但生成队列与曲库均未观察到该请求；"
                f"GET state -> HTTP 200 body={self._last_state_snippet!r}; "
                f"GET tracks -> HTTP 200 body={self._last_tracks_snippet!r}; "
                f"tracks_error={self._last_tracks_error!r}"
            )
        if entry is not None:
            queue_status = entry["status"]
            queue_position = entry.get("queue_position")
            eta = entry.get("eta_seconds")
            queue_detail = f"queue_status={queue_status} position={queue_position} eta={eta}"
        else:
            queue_detail = "queue 已在首次状态轮询前排空，但已找到生成曲目"
            self.main_track_id = early_track["id"]
        probe_status = "none"
        if self.limit_probe_error is not None:
            probe_status = f"probe_error={self.limit_probe_error}"
        elif self.limit_probe_response is not None:
            probe_status = f"same-session probe=HTTP {self.limit_probe_response.status_code}"
        return (
            f"HTTP {response.status_code} outcome=queued request={self.main_request_id} "
            f"initial_status={self.main_initial_status}; {queue_detail}; {probe_status}"
        )

    async def _check_request_conflict(self) -> str:
        if self.limit_probe_error is not None:
            raise AcceptanceFailure(f"同会话第二个点歌请求未完成: {self.limit_probe_error}")
        response = self.limit_probe_response
        if response is None:
            raise CheckSkipped("未发送同会话第二个点歌请求")
        label = self.requests_path
        if response.is_success:
            raise AcceptanceFailure(
                f"POST {label}（同会话第二请求）期望 HTTP 409 SESSION_ACTIVE_REQUEST_LIMIT，实际 HTTP {response.status_code} 成功; "
                f"body={_snippet(response)!r}"
            )
        if response.status_code != 409:
            raise AcceptanceFailure(
                f"POST {label}（同会话第二请求）期望 HTTP 409 SESSION_ACTIVE_REQUEST_LIMIT，实际 {describe_response(response)}"
            )
        try:
            data = response.json()
        except Exception as exc:
            raise AcceptanceFailure(
                f"POST {label}（同会话第二请求）-> HTTP 409 但响应不是 JSON; body={_snippet(response)!r}"
            ) from exc
        code = data.get("code") if isinstance(data, dict) else None
        if code != "SESSION_ACTIVE_REQUEST_LIMIT":
            raise AcceptanceFailure(
                f"POST {label}（同会话第二请求）-> HTTP 409 但 code={code!r}，期望 SESSION_ACTIVE_REQUEST_LIMIT; "
                f"body={_snippet(response)!r}"
            )
        return "同会话第二请求 HTTP 409 code=SESSION_ACTIVE_REQUEST_LIMIT（并发限制状态码为 409，不是 408）"

    async def _check_request_lifecycle(self) -> str:
        if self.main_request_id is None or self.main_prompt is None:
            raise CheckSkipped("没有已提交的主点歌请求")
        start = time.monotonic()
        deadline = start + float(self.args.timeout)
        transitions: list[str] = []
        initial_status = getattr(self, "main_initial_status", None)
        if initial_status in ACTIVE_REQUEST_STATUSES:
            transitions.append(initial_status)
        last_queue_status: str | None = None
        last_query_at = 0.0
        track: dict[str, Any] | None = None
        while True:
            state = await self._get_state()
            entry = self._queue_entry(state, self.main_request_id)
            queue_status = entry["status"] if entry is not None else None
            if queue_status is not None and queue_status != last_queue_status:
                if queue_status not in transitions:
                    transitions.append(queue_status)
                last_queue_status = queue_status
            now = time.monotonic()
            candidate = self._find_track_in_state(state, self.main_prompt, self.main_request_id)
            if candidate is None and entry is None and now - last_query_at >= 0.5:
                last_query_at = now
                candidate = await self._try_find_track_via_query(self.main_prompt)
            if candidate is not None:
                track = candidate
                self.main_track_id = track["id"]
                track_id = track["id"]
                track_status = track["audio_status"]
                track_title = track["title"]
                track_duration = track["duration_sec"]
                if track_status != "available":
                    raise AcceptanceFailure(
                        f"生成曲目 {track_id} audio_status={track_status!r}，期望 available"
                    )
                if "ready" not in transitions:
                    transitions.append("ready")
                current = state.get("current_track")
                if (
                    state["playback_state"] == "playing"
                    and isinstance(current, dict)
                    and current.get("id") == track_id
                ):
                    transitions.append("playing")
                    elapsed = time.monotonic() - start
                    ordered = list(dict.fromkeys(transitions))
                    return (
                        f"request={self.main_request_id}; transitions={ordered}; "
                        f"track={track_title!r} id={track_id} duration={track_duration}s; "
                        f"playing after {elapsed:.1f}s"
                    )
            if time.monotonic() >= deadline:
                break
            await asyncio.sleep(0.25)
        last_track_id = track["id"] if track else None
        ordered = list(dict.fromkeys(transitions))
        raise AcceptanceFailure(
            f"request={self.main_request_id} 未在 {float(self.args.timeout):.1f}s 内从 queue 到 ready/playing; "
            f"transitions={ordered}; last queue status={last_queue_status!r}; last track={last_track_id!r}; "
            f"GET state -> HTTP 200 body={self._last_state_snippet!r}; "
            f"GET tracks -> HTTP 200 body={self._last_tracks_snippet!r}; "
            f"tracks_error={self._last_tracks_error!r}"
        )

    async def _capture_pcm(self, target_frames: int, timeout: float) -> PcmStats:
        stats = PcmStats()
        ws = await connect_websocket(self.media_ws_url, self.ws_open_timeout)
        deadline = time.monotonic() + timeout
        try:
            while stats.frames < target_frames:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    break
                try:
                    raw = await asyncio.wait_for(ws.recv(), timeout=remaining)
                except TimeoutError:
                    break
                except Exception as exc:
                    raise AcceptanceFailure(
                        f"媒体 WebSocket 读取失败（已收 {stats.frames} 帧）: {type(exc).__name__}: {exc}"
                    ) from exc
                stats.add(raw, time.monotonic())
        finally:
            try:
                await ws.close()
            except Exception:
                pass
        return stats

    def _validate_pcm_common(self, stats: PcmStats, target_frames: int) -> None:
        if stats.text_frames:
            raise AcceptanceFailure(f"媒体 WebSocket 收到文本帧而非 PCM16 二进制帧: {stats.describe()}")
        if stats.bad_frame_sizes:
            raise AcceptanceFailure(
                f"媒体 PCM 帧长度异常，期望 {FRAME_BYTES} bytes: {stats.describe()}"
            )
        if stats.frames < target_frames:
            raise AcceptanceFailure(
                f"媒体 PCM 帧不足: expected={target_frames} got={stats.frames}; {stats.describe()}"
            )

    async def _check_pcm_stream_skip_generation(self) -> str:
        target = PCM_SKIP_GENERATION_FRAMES
        stats = await self._capture_pcm(target, target / FRAME_RATE + 2.0)
        self._validate_pcm_common(stats, target)
        return (
            f"{stats.describe()}; frame_bytes={FRAME_BYTES} (960 samples @ 48k mono 20ms); "
            "skip-generation 不要求非静音"
        )

    async def _check_pcm_non_silent(self) -> str:
        if self.main_track_id is None:
            raise CheckSkipped("未记录生成曲目 id")
        state = await self._get_state()
        current = state.get("current_track")
        if state["playback_state"] != "playing" or not isinstance(current, dict):
            playback_state = state["playback_state"]
            raise AcceptanceFailure(
                f"生成曲目播放期间状态不是 playing/current_track: playback={playback_state!r}; "
                f"GET state -> HTTP 200 body={self._last_state_snippet!r}"
            )
        current_id = current.get("id")
        if current_id != self.main_track_id:
            raise AcceptanceFailure(
                f"当前曲目 {current_id!r} 不是本次生成曲目 {self.main_track_id!r}，无法归属 PCM 帧"
            )
        target = PCM_GENERATION_FRAMES
        stats = await self._capture_pcm(target, target / FRAME_RATE + 2.0)
        self._validate_pcm_common(stats, target)
        min_non_silent = max(1, target // 10)
        if stats.non_silent_frames < min_non_silent:
            raise AcceptanceFailure(
                f"生成曲目播放期间非静音帧不足: non_silent={stats.non_silent_frames} < {min_non_silent}; "
                f"{stats.describe()}"
            )
        if stats.max_rms < MIN_NON_SILENT_RMS:
            raise AcceptanceFailure(
                f"生成曲目播放期间 PCM 电平过低: max_rms={stats.max_rms:.2f} < {MIN_NON_SILENT_RMS}; "
                f"{stats.describe()}"
            )
        return (
            f"track={self.main_track_id}; {stats.describe()}; frame_bytes={FRAME_BYTES} "
            "(960 samples @ 48k mono 20ms)"
        )

    async def _check_pause_resume(self) -> str:
        state = await self._get_state()
        if state["current_track"] is None:
            raise CheckSkipped("当前没有在播曲目，跳过暂停/恢复")
        branch: list[str] = []
        if state["playback_state"] == "paused":
            resumed_initial = await self._post_snapshot("resume")
            if resumed_initial["playback_state"] == "paused":
                raise AcceptanceFailure("初始 paused，POST resume 后仍为 paused")
            branch.append("resume-initial")
        paused = await self._post_snapshot("pause")
        if paused["playback_state"] != "paused":
            paused_state = paused["playback_state"]
            raise AcceptanceFailure(f"POST pause 后 playback_state={paused_state!r}，期望 paused")
        if paused["current_track"] is None:
            raise AcceptanceFailure("POST pause 后 current_track 变为 null")
        paused_track_id = paused["current_track"]["id"]
        paused_elapsed = paused["elapsed_seconds"]
        await asyncio.sleep(0.8)
        frozen = await self._get_state()
        frozen_state = frozen["playback_state"]
        if frozen_state != "paused":
            raise AcceptanceFailure(f"暂停 0.8s 后 playback_state={frozen_state!r}，期望 paused")
        if frozen["elapsed_seconds"] != paused_elapsed:
            frozen_elapsed = frozen["elapsed_seconds"]
            raise AcceptanceFailure(
                f"暂停期间 elapsed_seconds 未冻结: pause={paused_elapsed} after_0.8s={frozen_elapsed}"
            )
        if frozen["current_track"] is None or frozen["current_track"]["id"] != paused_track_id:
            raise AcceptanceFailure("暂停期间 current_track 发生变化")
        resumed = await self._post_snapshot("resume")
        if resumed["playback_state"] != "playing":
            resumed_state = resumed["playback_state"]
            raise AcceptanceFailure(f"POST resume 后 playback_state={resumed_state!r}，期望 playing")
        if resumed["current_track"] is None or resumed["current_track"]["id"] != paused_track_id:
            raise AcceptanceFailure("恢复后 current_track 与暂停前不一致")
        fresh = await self._get_state()
        fresh_state = fresh["playback_state"]
        if fresh_state != "playing":
            raise AcceptanceFailure(f"恢复后 GET state playback_state={fresh_state!r}，期望 playing")
        branch_text = f"branch={branch}; " if branch else ""
        return (
            f"{branch_text}pause -> paused; elapsed frozen at {paused_elapsed}s for 0.8s; "
            f"resume -> playing; track={paused_track_id}"
        )

    async def _check_concurrency(self) -> str:
        count = int(self.args.concurrency)
        if count < 2:
            raise CheckSkipped(f"--concurrency={count} (<2)")
        label = self.requests_path

        async def submit_one(index: int) -> tuple[int, str, str, Any]:
            session_id = self._session(f"conc-{index}")
            prompt = self._prompt(f"并发验收轨道 {index}")
            body = {
                "prompt": prompt,
                "target_duration_sec": CONCURRENCY_DURATION_SEC,
                "wait_policy": "wait",
                "language": "zh",
            }
            response = await self._request("POST", label, session_id=session_id, json_body=body)
            return index, session_id, prompt, response

        tasks = [asyncio.create_task(submit_one(index)) for index in range(1, count + 1)]
        raw_results = await asyncio.gather(*tasks, return_exceptions=True)
        errors: list[str] = []
        request_ids: list[str] = []
        prompt_by_id: dict[str, str] = {}
        accepted_detail: list[str] = []
        for item in raw_results:
            if isinstance(item, BaseException):
                errors.append(f"transport {type(item).__name__}: {item}")
                continue
            index, session_id, prompt, response = item
            if not response.is_success:
                errors.append(f"#{index} HTTP {response.status_code} body={_snippet(response)!r}")
                continue
            try:
                data = response.json()
            except Exception as exc:
                errors.append(f"#{index} HTTP {response.status_code} non-JSON: {type(exc).__name__}")
                continue
            if not isinstance(data, dict):
                errors.append(f"#{index} HTTP {response.status_code} non-object body={_snippet(response)!r}")
                continue
            outcome = data.get("outcome")
            if outcome != "queued":
                errors.append(f"#{index} outcome={outcome!r} HTTP {response.status_code} body={_snippet(response)!r}")
                continue
            request = data.get("request")
            try:
                request = validate_song_request(request, f"concurrency[{index}].request")
            except AcceptanceFailure as exc:
                errors.append(f"#{index} HTTP {response.status_code} {exc}; body={_snippet(response)!r}")
                continue
            request_id = request["id"]
            request_ids.append(request_id)
            prompt_by_id[request_id] = prompt
            self._record_request(session_id, prompt, request_id)
            accepted_detail.append(f"#{index}={request_id[:8]}:{request['status']}")

        if errors:
            raise AcceptanceFailure(
                f"并发 {count} 个不同 session 点歌失败: " + "; ".join(errors[:6])
            )
        if len(set(request_ids)) != count:
            raise AcceptanceFailure(f"并发请求未返回 {count} 个唯一 request id: {request_ids}")

        deadline = time.monotonic() + min(3.0, max(0.5, float(self.args.timeout)))
        missing: list[str] = []
        last_state: dict[str, Any] | None = None
        ready_ids: set[str] = set()
        while True:
            last_state = await self._get_state()
            entries = {entry["id"]: entry for entry in last_state["generation_queue"]}
            missing = []
            ready_ids = set()
            for request_id in request_ids:
                if request_id in entries:
                    continue
                probe = self._find_track_in_state(last_state, prompt_by_id[request_id], request_id)
                if probe is not None:
                    ready_ids.add(request_id)
                else:
                    missing.append(request_id)
            if not missing or time.monotonic() >= deadline:
                break
            await asyncio.sleep(0.25)
        if missing:
            raise AcceptanceFailure(
                f"并发 {count} 个请求中 {len(missing)} 个未在生成队列/已生成曲目中观察到: {missing[:5]}; "
                f"GET state -> HTTP 200 body={self._last_state_snippet!r}"
            )
        assert last_state is not None
        entries = {entry["id"]: entry for entry in last_state["generation_queue"]}
        positions = [entries[rid].get("queue_position") for rid in request_ids if rid in entries]
        detail = (
            f"{count} 个不同 session 均 HTTP 2xx outcome=queued；state 观察到 {len(request_ids) - len(ready_ids)} 个在生成队列、"
            f"{len(ready_ids)} 个已转为可播放；queue_positions={positions}; accepted={accepted_detail}"
        )
        return detail

    async def _soak_reader(self, ws: Any, deadline: float, stats: PcmStats) -> None:
        while True:
            now = time.monotonic()
            if now >= deadline:
                return
            remaining = deadline - now
            timeout = min(SOAK_STALL_SECONDS, max(0.05, remaining))
            try:
                raw = await asyncio.wait_for(ws.recv(), timeout=timeout)
            except TimeoutError:
                if time.monotonic() < deadline - 0.05:
                    stats.stalls += 1
                continue
            except Exception as exc:
                raise AcceptanceFailure(
                    f"soak 期间媒体 WebSocket 中断（已收 {stats.frames} 帧）: {type(exc).__name__}: {exc}"
                ) from exc
            stats.add(raw, time.monotonic())

    async def _check_soak(self) -> str:
        duration = float(self.args.soak_seconds)
        if duration <= 0:
            raise CheckSkipped("--soak-seconds=0")
        stats = PcmStats()
        ws = await connect_websocket(self.media_ws_url, self.ws_open_timeout)
        start = time.monotonic()
        deadline = start + duration
        reader = asyncio.create_task(self._soak_reader(ws, deadline, stats))
        state_samples = 0
        state_errors: list[str] = []
        playback_states: dict[str, int] = {}
        reader_error: str | None = None
        try:
            while True:
                if time.monotonic() >= deadline:
                    break
                try:
                    state = await self._get_state()
                except Exception as exc:
                    state_errors.append(f"{type(exc).__name__}: {exc}")
                else:
                    state_samples += 1
                    state_name = state["playback_state"]
                    playback_states[state_name] = playback_states.get(state_name, 0) + 1
                now = time.monotonic()
                if now >= deadline:
                    break
                await asyncio.sleep(min(1.0, deadline - now))
            try:
                await reader
            except AcceptanceFailure as exc:
                reader_error = str(exc)
            except Exception as exc:
                reader_error = f"{type(exc).__name__}: {exc}"
        finally:
            if not reader.done():
                reader.cancel()
                try:
                    await reader
                except BaseException:
                    pass
            try:
                await ws.close()
            except Exception:
                pass

        expected = max(1, int(round(duration * FRAME_RATE)))
        coverage = stats.frames / expected
        detail = (
            f"duration={duration:.1f}s expected_frames={expected} coverage={coverage:.2f} {stats.describe()} "
            f"state_samples={state_samples} playback_states={playback_states} state_errors={len(state_errors)}"
        )
        problems: list[str] = []
        if reader_error:
            problems.append(f"reader_error={reader_error}")
        if stats.text_frames:
            problems.append(f"text_frames={stats.text_frames}")
        if stats.bad_frame_sizes:
            problems.append(f"bad_frame_sizes={dict(stats.bad_frame_sizes)}")
        if stats.stalls:
            problems.append(f"stalls={stats.stalls}")
        if coverage < SOAK_MIN_COVERAGE:
            problems.append(f"coverage={coverage:.2f} < {SOAK_MIN_COVERAGE}")
        if state_errors:
            problems.append(f"state_errors={state_errors[:2]}")
        if playback_states.get("playing", 0) > 0 and stats.non_silent_frames == 0:
            problems.append("state 采样包含 playing，但 PCM 全为静音帧")
        if problems:
            raise AcceptanceFailure("; ".join(problems) + f"; {detail}")
        return detail

    async def _release_mic_if_needed(self) -> None:
        if not self.mic_acquired or self.http is None:
            return
        label = f"/api/v1/rooms/{self.room_q}/mic/release"
        try:
            response = await self._request("POST", label, session_id=self.mic_session_id)
            if response.is_success:
                self.mic_acquired = False
                self.notes.append("teardown: 已释放本脚本持有的麦克风租约")
            else:
                self.notes.append(f"teardown: 释放麦克风失败 {describe_response(response)}")
        except Exception as exc:
            self.notes.append(f"teardown: 释放麦克风异常 {type(exc).__name__}: {exc}")

    async def _restore_paused_if_needed(self) -> None:
        if not self.resume_restore_needed or self.http is None:
            return
        label = f"/api/v1/rooms/{self.room_q}/playback/pause"
        try:
            response = await self._request("POST", label)
            if not response.is_success:
                self.notes.append(f"teardown: 恢复初始 paused 失败 {describe_response(response)}")
                return
            try:
                data = response.json()
            except Exception:
                data = None
            state_name = data.get("playback_state") if isinstance(data, dict) else None
            if state_name == "paused":
                self.notes.append("teardown: 已恢复房间初始 paused 状态")
            else:
                self.notes.append(f"teardown: 恢复 paused 响应 playback_state={state_name!r}")
            self.resume_restore_needed = False
        except Exception as exc:
            self.notes.append(f"teardown: 恢复 paused 异常 {type(exc).__name__}: {exc}")

    async def _cleanup_queued_requests(self) -> None:
        if not self.created_requests or self.http is None:
            return
        try:
            state = await self._get_state()
        except Exception as exc:
            self.notes.append(f"cleanup: 跳过，读取房间状态失败 {type(exc).__name__}: {exc}")
            return
        entries = {entry["id"]: entry for entry in state["generation_queue"]}
        cancelled = 0
        skipped = 0
        errors: list[str] = []
        for request_id, created in self.created_requests.items():
            entry = entries.get(request_id)
            if entry is None or entry.get("status") != "queued":
                skipped += 1
                continue
            label = f"{self.requests_path}/{request_id}"
            try:
                response = await self._request("DELETE", label, session_id=created.session_id)
                if response.is_success:
                    cancelled += 1
                else:
                    errors.append(f"{request_id[:8]} HTTP {response.status_code} body={_snippet(response)!r}")
            except Exception as exc:
                errors.append(f"{request_id[:8]} {type(exc).__name__}: {exc}")
        self.notes.append(
            f"cleanup: owned_requests={len(self.created_requests)} cancelled_queued={cancelled} "
            f"skipped_not_queued={skipped} errors={len(errors)}"
        )
        if errors:
            self.notes.append("cleanup errors: " + "; ".join(errors[:3]))

    async def _teardown(self) -> None:
        if self.http is not None:
            await self._release_mic_if_needed()
            if self.resume_restore_needed:
                await self._restore_paused_if_needed()
            if self.args.cleanup_queued:
                await self._cleanup_queued_requests()
        if self.collector is not None:
            counts = self.collector.event_counts()
            parse_errors = self.collector.parse_errors
            envelope_errors = self.collector.envelope_errors
            reader_error = self.collector.reader_error
            if counts or parse_errors or envelope_errors or reader_error:
                note = f"room WS events={counts} parse_errors={parse_errors} envelope_errors={envelope_errors}"
                if reader_error:
                    note += f" reader_error={_one_line(reader_error, 200)}"
                self.notes.append(note)
            await self.collector.close()
            self.collector = None

def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "历史 legacy 房间/PCM 验收（会修改共享队列并申请麦克风租约，默认拒绝）。"
            "仅在隔离的 legacy-enabled 部署上显式传 --allow-legacy-writes 使用；"
            "lean-launch 请用 scripts/container.sh verify 或针对 /v1 的只读检查。"
        ),
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    parser.add_argument("--base-url", default=DEFAULT_BASE_URL, help="控制面 HTTP 源地址（协议://主机:端口，不带路径）")
    parser.add_argument("--media-url", default=DEFAULT_MEDIA_URL, help="媒体面源地址，或完整 /ws/media/rooms/:room/listen 地址；ws/wss/http/https 均可")
    parser.add_argument("--room", default=DEFAULT_ROOM, help="房间 slug")
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT, help="单个生成到播放等待、WS 与状态检查的超时秒数")
    parser.add_argument("--concurrency", type=int, default=1, help="可选并发点歌数；>=2 时用 N 个不同 session 验证全部入队")
    parser.add_argument("--skip-generation", action="store_true", help="只做健康、房间状态、WebSocket、PCM 帧格式与麦克风检查，不点歌")
    parser.add_argument("--soak-seconds", type=float, default=0.0, help="可选 soak 秒数；>0 时持续读取 PCM 并轮询状态")
    parser.add_argument("--session-prefix", default="acceptance", help="X-Client-Session-Id 前缀；每次运行仍会附加唯一 run id")
    parser.add_argument("--cleanup-queued", action="store_true", help="结束后可选取消本脚本创建且仍为 queued 的请求（默认不删除任何请求）")
    parser.add_argument(
        "--allow-legacy-writes",
        action="store_true",
        help="显式确认允许旧脚本写入共享 legacy 队列/mic；仅对隔离部署使用（默认拒绝）",
    )
    return parser


def validate_args(parser: argparse.ArgumentParser, args: argparse.Namespace) -> Endpoints:
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout 必须是大于 0 的有限数字")
    if args.concurrency < 0:
        parser.error("--concurrency 不能为负数")
    if not math.isfinite(args.soak_seconds) or args.soak_seconds < 0:
        parser.error("--soak-seconds 必须是非负有限数字")
    if re.fullmatch(r"[A-Za-z0-9_-]+", args.room) is None:
        parser.error("--room 只能包含字母、数字、下划线和连字符")
    if re.fullmatch(r"[A-Za-z0-9_.:-]{1,48}", args.session_prefix) is None:
        parser.error("--session-prefix 只能包含字母、数字、_ . : -，长度 1-48")
    try:
        return resolve_endpoints(args.base_url, args.media_url, args.room)
    except ValueError as exc:
        parser.error(str(exc))
        raise AssertionError("unreachable")


def make_run_id() -> str:
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"{stamp}-{uuid.uuid4().hex[:8]}"


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    endpoints = validate_args(parser, args)
    if not args.allow_legacy_writes:
        print(
            "拒绝运行：scripts/acceptance.py 是历史 legacy 验收，会提交房间请求、修改共享队列并申请 mic。\n"
            "默认不写任何数据。仅在隔离的 legacy-enabled 环境显式加 --allow-legacy-writes；\n"
            "lean-launch 默认关闭 legacy 路由，请改用 scripts/container.sh verify。",
            file=sys.stderr,
        )
        return 2
    if _DEPS_IMPORT_ERROR is not None:
        print(
            f"缺少 Python 依赖: {_DEPS_IMPORT_ERROR}. "
            "请使用 media-worker/.venv/bin/python 运行本脚本。",
            file=sys.stderr,
        )
        return 2
    run_id = make_run_id()
    acceptance = Acceptance(args, endpoints, run_id)
    try:
        return asyncio.run(acceptance.run())
    except KeyboardInterrupt:
        print("Interrupted by user.", file=sys.stderr)
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
