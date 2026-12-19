import json
import time

import httpx
import pytest

from app.live_gateway import moss_adapter as moss
from app.live_gateway.moss_adapter import (
    DJ_PERSONA,
    MOSSLiveProviderAdapter,
    ROTATE_HARD_SECONDS,
    ROTATE_SOFT_SECONDS,
)
from app.live_gateway.radio_context import RadioStateBrief, parse_room_context

STATION_VOICE = "11111111-2222-3333-4444-555555555555"
DEFAULT_VOICE = "6c3152b1-1d4f-4e49-ade3-09f447712fec"

ROOM_STATE = {
    "id": "room-1",
    "slug": "main",
    "name": "公共主频道 · Midnight FM",
    "mode": "public",
    "version": 3,
    "station": {
        "id": "st-1",
        "slug": "midnight-fm",
        "name": "Midnight FM · 24h AI 电台",
        "dj_persona": "你是夜航，Midnight FM 的 24 小时 AI 电台主播。性格低沉克制、懂音乐，每次只说一两句。",
        "dj_voice": STATION_VOICE,
        "default_bpm": 92,
        "default_key": "C minor",
        "default_duration_sec": 60,
    },
    "playback_state": "playing",
    "current_track": {"id": "t1", "title": "雨夜末班车", "duration_sec": 180},
    "playback_started_at": "2026-12-15T15:00:00.000Z",
    "elapsed_seconds": 85,
    "next_track": {"id": "t2", "title": "旧城灯火", "duration_sec": 120},
    "play_queue": [{"id": "q1"}, {"id": "q2"}],
    "generation_queue": [{"id": "g1", "eta_seconds": 45}, {"id": "g2", "eta_seconds": 130}],
    "mic": {"holder_session_id": None, "expires_at": None},
    "listener_count": 3,
}


class FakeWS:
    def __init__(self) -> None:
        self.sent: list[dict] = []
        self.closed = False

    async def send(self, raw) -> None:
        self.sent.append(json.loads(raw) if isinstance(raw, (str, bytes, bytearray)) else raw)

    async def close(self) -> None:
        self.closed = True

    def actions(self, name: str) -> list[dict]:
        return [m for m in self.sent if m.get("action") == name]


def _state_transport(holder: dict, calls: list[httpx.Request] | None = None, fail: bool = False):
    def handler(request: httpx.Request) -> httpx.Response:
        if calls is not None:
            calls.append(request)
        if fail:
            raise httpx.ConnectError("control plane down", request=request)
        if request.url.path.endswith("/state"):
            return httpx.Response(200, json=holder["state"])
        return httpx.Response(404, json={"error": "not found"})

    return httpx.MockTransport(handler)


@pytest.mark.asyncio
async def test_session_payload_defaults_to_english_reply_language(make_adapter) -> None:
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}))
    public_payload = adapter._build_session_payload()
    assert public_payload["reply_language"] == "en"
    private_adapter = make_adapter(_state_transport({"state": ROOM_STATE}), is_private=True)
    private_payload = private_adapter._build_session_payload()
    assert private_payload["reply_language"] == "en"


@pytest.fixture
async def make_adapter():
    clients: list[httpx.AsyncClient] = []

    def factory(transport: httpx.MockTransport, **kwargs) -> MOSSLiveProviderAdapter:
        client = httpx.AsyncClient(transport=transport)
        clients.append(client)
        kwargs.setdefault("default_voice", DEFAULT_VOICE)
        return MOSSLiveProviderAdapter(
            ws_url="wss://moss.invalid/v1/realtime",
            api_key="test-key",
            room_slug="main",
            control_plane_url="http://control.test",
            internal_token="tok",
            http_client=client,
            **kwargs,
        )

    yield factory
    for client in clients:
        await client.aclose()


async def _attach(adapter: MOSSLiveProviderAdapter, ws: FakeWS) -> None:
    adapter._ws = ws
    adapter._running = False  # keep the 20ms audio pump idle in tests
    await adapter._handle_server_event("session_attached", {"session_id": "sess-1"})
    await adapter._handle_server_event("voice_changed", {})
    await adapter._handle_server_event("session.updated", {})


def test_radio_state_brief_text_contains_playing_next_and_queue() -> None:
    brief = RadioStateBrief(
        playback_state="playing",
        current_track_title="雨夜末班车",
        current_track_remaining_sec=95,
        next_track_title="旧城灯火",
        generation_queue_length=2,
        next_eta_seconds=45,
        play_queue_length=2,
    )
    text = brief.to_brief()
    assert text.startswith("【电台状态】")
    assert "正在播放《雨夜末班车》" in text
    assert "1 分 35 秒" in text
    assert "下一首《旧城灯火》" in text
    assert "播放队列还有 2 首待播" in text
    assert "生成队列 2 首" in text
    assert "45 秒后完成" in text
    assert brief.to_context()["current_track_remaining_sec"] == 95


def test_default_dj_persona_uses_warmth_name() -> None:
    assert DJ_PERSONA["name"] == "暖暖"
    assert "暖暖" in DJ_PERSONA["aliases"]
    assert DJ_PERSONA["prompt"].startswith("你是暖暖")


def test_parse_room_context_tolerates_partial_payload() -> None:
    context = parse_room_context({"slug": "main", "playback_state": "idle"}, "main")
    assert context.station.dj_persona == ""
    assert context.station.station_name == ""
    assert context.brief.playback_state == "idle"
    assert context.brief.generation_queue_length == 0
    assert "当前没有在播曲目" in context.brief.to_brief()


@pytest.mark.asyncio
async def test_session_attach_uses_station_persona_voice_and_state_brief(make_adapter) -> None:
    calls: list[httpx.Request] = []
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}, calls))
    ws = FakeWS()
    await _attach(adapter, ws)

    assert len(calls) == 1
    assert calls[0].url.path == "/api/v1/rooms/main/state"
    assert adapter.current_voice == STATION_VOICE

    change_voice = ws.actions("change_voice")[0]
    assert change_voice["voice_name"] == STATION_VOICE

    update = ws.actions("session.update")[0]["session"]
    assert update["persona"]["name"] == "夜航"
    assert update["persona"]["prompt"].startswith("你是夜航")
    assert update["persona"]["prompt"] != DJ_PERSONA["prompt"]
    assert "【电台状态】" in update["instructions"]
    assert "雨夜末班车" in update["instructions"]
    assert "Midnight FM · 24h AI 电台" in update["scenario"]["description"]
    assert update["tools"] == moss.RADIO_TOOLS

    contexts = ws.actions("client_context.update")
    assert len(contexts) == 1
    brief = contexts[0]["context"]["radio_state_brief"]
    assert brief["current_track_title"] == "雨夜末班车"
    assert brief["current_track_remaining_sec"] == 95
    assert brief["next_track_title"] == "旧城灯火"
    assert brief["generation_queue_length"] == 2
    assert brief["next_eta_seconds"] == 45
    assert contexts[0]["context"]["time_zone"] == "Asia/Shanghai"
    assert adapter.is_ready is True


@pytest.mark.asyncio
async def test_session_attach_falls_back_when_control_plane_is_down(make_adapter) -> None:
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}, fail=True))
    ws = FakeWS()
    await _attach(adapter, ws)

    assert adapter.current_voice == DEFAULT_VOICE
    assert ws.actions("change_voice")[0]["voice_name"] == DEFAULT_VOICE
    update = ws.actions("session.update")[0]["session"]
    assert update["persona"]["name"] == DJ_PERSONA["name"]
    assert update["persona"]["prompt"] == DJ_PERSONA["prompt"]
    assert "【电台状态】" not in update["instructions"]
    assert ws.actions("client_context.update")[0]["context"] == {"time_zone": "Asia/Shanghai"}
    assert adapter.is_ready is True

    await adapter.announce("radio_event", "【电台事件】随便聊聊。")
    payload = ws.actions("response.create")[-1]["response"]["instructions"]
    assert payload == "【电台事件】随便聊聊。"


@pytest.mark.asyncio
async def test_announce_refreshes_radio_state_before_speaking(make_adapter) -> None:
    holder = {"state": ROOM_STATE}
    calls: list[httpx.Request] = []
    adapter = make_adapter(_state_transport(holder, calls))
    ws = FakeWS()
    await _attach(adapter, ws)
    assert len(calls) == 1
    assert ws.actions("response.create") == []

    await adapter.announce("new_track", "【电台事件】新歌《雨夜末班车》已完成。")
    assert len(calls) == 2  # refreshed right before the proactive line
    first = ws.actions("response.create")[-1]["response"]["instructions"]
    assert first.startswith("【电台状态】")
    assert "正在播放《雨夜末班车》" in first
    assert first.endswith("【电台事件】新歌《雨夜末班车》已完成。")

    # Track changed on the control plane: the next announcement must not repeat stale state.
    holder["state"] = {
        **ROOM_STATE,
        "current_track": {"id": "t9", "title": "清晨第一班地铁", "duration_sec": 200},
        "elapsed_seconds": 10,
        "next_track": None,
        "generation_queue": [],
        "play_queue": [],
    }
    await adapter.announce("song_ready", "【电台事件】下一首已就绪。")
    second = ws.actions("response.create")[-1]["response"]["instructions"]
    assert "清晨第一班地铁" in second
    assert "雨夜末班车" not in second
    assert "生成队列为空" in second
    assert len(calls) == 3


@pytest.mark.asyncio
async def test_announce_cooldown_does_not_refresh_or_repeat(make_adapter) -> None:
    calls: list[httpx.Request] = []
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}, calls))
    ws = FakeWS()
    await _attach(adapter, ws)

    await adapter.announce("new_track", "第一个事件")
    sends_after_first = len(ws.actions("response.create"))
    fetches_after_first = len(calls)

    await adapter.announce("new_track", "重复事件")
    assert len(ws.actions("response.create")) == sends_after_first
    assert len(calls) == fetches_after_first

    # A DJ turn in progress must not be interrupted by a proactive line.
    adapter._dj_speaking = True
    await adapter.announce("other_kind", "第三个事件")
    assert len(ws.actions("response.create")) == sends_after_first


@pytest.mark.asyncio
async def test_structured_context_rejection_degrades_without_losing_brief(make_adapter) -> None:
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}))
    ws = FakeWS()
    await _attach(adapter, ws)
    assert adapter._structured_context_sent is True

    await adapter._handle_server_event(
        "client_context.updated", {"error": "unknown field radio_state_brief"}
    )
    assert adapter._structured_context_failed is True
    fallback = ws.actions("client_context.update")[-1]["context"]
    assert fallback == {"time_zone": "Asia/Shanghai"}

    # The brief still reaches the model through instructions after degradation.
    assert "【电台状态】" in adapter._instructions
    await adapter.announce("radio_event", "报幕")
    payload = ws.actions("response.create")[-1]["response"]["instructions"]
    assert payload.startswith("【电台状态】")
    assert "正在播放《雨夜末班车》" in payload
    assert adapter._build_client_context() == {"time_zone": "Asia/Shanghai"}


@pytest.mark.asyncio
async def test_set_voice_tool_override_survives_persona_refresh(make_adapter) -> None:
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}))
    ws = FakeWS()
    await _attach(adapter, ws)

    await adapter._execute_tool_call(
        {"call_id": "call-1", "name": "set_voice", "arguments": json.dumps({"voice": "沐夏"})}
    )
    overridden = adapter.current_voice
    assert overridden != STATION_VOICE

    await adapter.refresh_radio_state()
    assert adapter.current_voice == overridden
    assert ws.actions("change_voice")[-1]["voice_name"] == overridden


@pytest.mark.asyncio
async def test_rotation_soft_window_requires_idle_and_hard_window_forces(make_adapter) -> None:
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}))
    now = time.monotonic()
    adapter._session_attached_at = now - (ROTATE_SOFT_SECONDS - 60)
    assert adapter._should_rotate_now() is False

    adapter._session_attached_at = now - (ROTATE_SOFT_SECONDS + 5)
    assert adapter._should_rotate_now() is True

    adapter._dj_speaking = True
    assert adapter._should_rotate_now() is False  # never cut a DJ turn mid-sentence
    adapter._dj_speaking = False

    adapter._active_speaker_session_id = "mic-session"
    assert adapter._should_rotate_now() is False  # listener is on the mic
    adapter._active_speaker_session_id = None

    adapter._pending_calls.add("call-1")
    assert adapter._should_rotate_now() is False  # tool call still pending
    adapter._pending_calls.clear()

    adapter._session_attached_at = now - (ROTATE_HARD_SECONDS + 1)
    assert adapter._should_rotate_now() is True
    adapter._dj_speaking = True
    assert adapter._should_rotate_now() is False

    # Once the in-flight turn ends, the hard window wins and the session is recycled.
    adapter._dj_speaking = False
    assert adapter._should_rotate_now() is True
    assert adapter.seconds_until_rotation == 0


@pytest.mark.asyncio
async def test_rotation_sends_session_close_once(make_adapter) -> None:
    adapter = make_adapter(_state_transport({"state": ROOM_STATE}))
    ws = FakeWS()
    adapter._ws = ws

    adapter._session_attached_at = time.monotonic()
    assert await adapter._rotate_if_needed() is False
    assert ws.actions("session.close") == []

    adapter._session_attached_at = time.monotonic() - (ROTATE_SOFT_SECONDS + 1)
    assert await adapter._rotate_if_needed() is True
    assert ws.actions("session.close") == [{"action": "session.close"}]


@pytest.mark.asyncio
async def test_barge_in_stops_dj_audio_and_reports_played_ms(make_adapter) -> None:
    stops: list[tuple[str, str]] = []
    states: list[tuple[str, str]] = []

    async def on_stop(run_id: str, turn_id: str) -> None:
        stops.append((run_id, turn_id))

    async def on_state(state: str, text: str) -> None:
        states.append((state, text))

    adapter = make_adapter(
        _state_transport({"state": ROOM_STATE}),
        on_dj_audio_stop=on_stop,
        on_dj_state=on_state,
    )
    ws = FakeWS()
    adapter._ws = ws

    await adapter._handle_server_event("response.audio.started", {})
    assert adapter._dj_speaking is True
    assert states[-1][0] == "speaking"

    await adapter._handle_server_event(
        "response.audio.context", {"run_id": "r1", "turn_id": "t1", "chunk_id": "c1"}
    )
    assert adapter._awaiting_audio_meta is not None
    assert adapter._awaiting_audio_meta.chunk_id == "c1"

    await adapter._handle_server_event("response.audio.stop", {"run_id": "r1", "turn_id": "t1"})
    assert adapter._dj_speaking is False
    assert adapter._awaiting_audio_meta is None
    assert stops == [("r1", "t1")]

    await adapter.notify_playback_stopped("r1", "t1", 1200)
    assert ws.actions("playback.stopped")[-1] == {
        "action": "playback.stopped",
        "run_id": "r1",
        "turn_id": "t1",
        "played_audio_ms": 1200,
        "reason": "response.audio.stop",
    }

    await adapter._handle_server_event("response.ended", {})
    assert states[-1][0] == "idle"
@pytest.mark.asyncio
async def test_local_http_client_bypasses_system_proxy_by_default() -> None:
    adapter = MOSSLiveProviderAdapter(
        ws_url="wss://moss.invalid/v1/realtime",
        api_key="",
        default_voice=DEFAULT_VOICE,
        room_slug="main",
        control_plane_url="http://127.0.0.1:3300",
        internal_token="tok",
    )
    try:
        # macOS proxy exceptions are not honored by httpx; localhost calls must be direct.
        assert adapter._http.trust_env is False
    finally:
        await adapter.stop()


@pytest.mark.asyncio
async def test_http_trust_env_can_be_enabled_for_remote_deployments() -> None:
    adapter = MOSSLiveProviderAdapter(
        ws_url="wss://moss.invalid/v1/realtime",
        api_key="",
        default_voice=DEFAULT_VOICE,
        room_slug="main",
        control_plane_url="http://127.0.0.1:3300",
        internal_token="tok",
        http_trust_env=True,
    )
    try:
        assert adapter._http.trust_env is True
    finally:
        await adapter.stop()

@pytest.mark.asyncio
async def test_station_voice_change_is_pushed_before_next_announcement(make_adapter) -> None:
    holder = {"state": ROOM_STATE}
    adapter = make_adapter(_state_transport(holder))
    ws = FakeWS()
    await _attach(adapter, ws)
    assert adapter.current_voice == STATION_VOICE

    new_voice = "99999999-8888-7777-6666-555555555555"
    holder["state"] = {
        **ROOM_STATE,
        "station": {**ROOM_STATE["station"], "dj_voice": new_voice},
    }
    await adapter.announce("radio_event", "报幕")
    assert adapter.current_voice == new_voice
    change_voice = ws.actions("change_voice")
    assert change_voice[-1] == {"action": "change_voice", "voice_name": new_voice}
