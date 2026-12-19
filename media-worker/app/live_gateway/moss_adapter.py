from __future__ import annotations

import asyncio
import json
import logging
import re
import time
from abc import ABC, abstractmethod
from collections import deque
from dataclasses import dataclass
from typing import Any, Awaitable, Callable

import httpx
import websockets

from app.live_gateway.radio_context import (
    RadioContextClient,
    RadioStateBrief,
    RoomContext,
    build_instructions,
    build_persona,
)

logger = logging.getLogger("ai-radio.live-gateway")

MOSS_VOICES: dict[str, str] = {
    "奈芙尔": "84f41cc8-f60e-4f3b-9d83-e7c0a7823f27",
    "沐夏": "026875b7-a94a-4e63-b127-dad7c59ccc30",
    "曼妮": "f6eca449-6624-4a90-bf62-108a7009980b",
    "女播音腔": "e51acd68-5fa1-47ad-838a-a2a781f4bf88",
    "御姐": "93a6375f-e9ae-466b-8fc9-5c860259bae3",
    "青年男声": "92976e8a-860d-4dc6-86f9-856b5cb14f3f",
    "温柔男声": "6cc93520-3207-4f7a-bca9-2d560b9c306b",
    "暖暖": "6c3152b1-1d4f-4e49-ade3-09f447712fec",
    "大叔": "b29f313f-c303-4dcf-bf98-aa9e5921b796",
}

RADIO_TOOLS: list[dict[str, Any]] = [
    {
        "type": "function",
        "name": "request_song",
        "execution_mode": "sync",
        "description": "提交听众点歌请求。听众说出的歌名、歌词、人声、语言、时长、BPM、调性，以及风格、乐器、情绪、主题等所有要求都要传入对应参数，不要只传一个风格；立即返回排队位置和等待时间。",
        "parameters": {
            "type": "object",
            "properties": {
                "description": {"type": "string", "description": "完整音乐描述：风格、乐器、曲风、节奏、情绪、主题、场景等，保留听众原话和所有细节"},
                "title": {"type": "string", "description": "可选：听众指定的歌名（例如‘这首歌叫《末班车》’）。只在听众明确命名时填写，不要自行编造"},
                "lyrics": {"type": "string", "description": "可选：听众口述或提供的歌词原文"},
                "lyrics_mode": {"type": "string", "enum": ["default", "generate", "none"], "description": "可选：听众让你写歌词或随机生成歌词时填 generate；明确不要歌词填 none；未表态则省略（default 按电台默认策略）"},
                "vocal": {"type": "string", "description": "可选人声风格，例如女声、温柔男声、说唱、纯音乐"},
                "duration": {"type": "integer", "description": "目标时长（秒），30到180之间"},
                "language": {"type": "string", "description": "语言代码：en、zh、ja 或 instrumental（纯音乐），默认 en"},
                "bpm": {"type": "integer", "description": "可选：目标速度 BPM，40到220的整数"},
                "musical_key": {"type": "string", "description": "可选：目标调性，例如 C major、A minor、D 大调"},
            },
            "required": ["description"],
        },
    },
    {
        "type": "function",
        "name": "play_cached",
        "execution_mode": "sync",
        "description": "从本电台历史缓存中立即播放或插队播放一首旧歌。",
        "parameters": {
            "type": "object",
            "properties": {
                "track_id": {"type": "string", "description": "已知曲目 ID"},
                "query": {"type": "string", "description": "按风格或歌名检索旧歌"},
            },
        },
    },
    {
        "type": "function",
        "name": "set_wait_policy",
        "execution_mode": "sync",
        "description": "设置点歌的等待策略：wait 表示等新歌由你聊天撑场，old_first 表示先播一首风格接近的旧歌。",
        "parameters": {
            "type": "object",
            "properties": {
                "request_id": {"type": "string", "description": "点歌单 ID"},
                "policy": {"type": "string", "enum": ["wait", "old_first"]},
            },
            "required": ["request_id", "policy"],
        },
    },
    {
        "type": "function",
        "name": "get_radio_state",
        "execution_mode": "sync",
        "read_only": True,
        "description": "查询当前在播曲目、剩余时长、下一首和生成队列长度与 ETA。",
        "parameters": {"type": "object", "properties": {}},
    },
    {
        "type": "function",
        "name": "skip_track",
        "execution_mode": "sync",
        "description": "跳过当前正在播放的歌曲。",
        "parameters": {
            "type": "object",
            "properties": {"reason": {"type": "string"}},
        },
    },
    {
        "type": "function",
        "name": "pause",
        "execution_mode": "sync",
        "description": "暂停电台播放。",
        "parameters": {"type": "object", "properties": {}},
    },
    {
        "type": "function",
        "name": "resume",
        "execution_mode": "sync",
        "description": "恢复电台播放。",
        "parameters": {"type": "object", "properties": {}},
    },
    {
        "type": "function",
        "name": "set_voice",
        "execution_mode": "sync",
        "description": "切换 AI DJ 说话音色，下一句生效。",
        "parameters": {
            "type": "object",
            "properties": {"voice": {"type": "string", "enum": list(MOSS_VOICES.keys())}},
            "required": ["voice"],
        },
    },
]

PRIVATE_ROOM_TOOLS: list[dict[str, Any]] = [
    {
        "type": "function",
        "name": "set_music_volume",
        "execution_mode": "sync",
        "description": "调整私人房间的背景音乐音量。可传绝对值 level (0.0 到 1.0) 或相对变化 delta (如 -0.25 调小、0.2 调大)。",
        "parameters": {
            "type": "object",
            "properties": {
                "level": {"type": "number", "description": "目标音量 0.0-1.0"},
                "delta": {"type": "number", "description": "相对调整量，如 -0.2 或 0.2"},
            },
        },
    },
    {
        "type": "function",
        "name": "set_dj_volume",
        "execution_mode": "sync",
        "description": "调整私人房间里主播自己说话的音量。可传 level (0.0 到 1.0) 或 delta。",
        "parameters": {
            "type": "object",
            "properties": {
                "level": {"type": "number", "description": "目标音量 0.0-1.0"},
                "delta": {"type": "number", "description": "相对调整量"},
            },
        },
    },
    {
        "type": "function",
        "name": "set_ambient_sound",
        "execution_mode": "sync",
        "description": "开关或切换私人房间的环境底噪音效。",
        "parameters": {
            "type": "object",
            "properties": {
                "preset": {
                    "type": "string",
                    "enum": ["none", "rain", "cafe", "train", "white_noise"],
                    "description": "环境音类型：none 关闭，rain 雨声，cafe 咖啡馆，train 夜行列车，white_noise 柔白噪音",
                },
                "volume": {"type": "number", "description": "可选环境音音量 0.0-1.0"},
            },
            "required": ["preset"],
        },
    },
    {
        "type": "function",
        "name": "set_sleep_timer",
        "execution_mode": "sync",
        "description": "设置私人房间的睡眠定时关播分钟数，传 0 表示取消定时。",
        "parameters": {
            "type": "object",
            "properties": {
                "minutes": {"type": "integer", "description": "倒计时分钟数，0 为取消"},
            },
            "required": ["minutes"],
        },
    },
    {
        "type": "function",
        "name": "set_persona_preset",
        "execution_mode": "sync",
        "description": "切换私人房间的主播陪伴风格。",
        "parameters": {
            "type": "object",
            "properties": {
                "preset": {
                    "type": "string",
                    "enum": ["late_night_companion", "casual_friend", "focus_buddy", "sleep_whisper"],
                }
            },
            "required": ["preset"],
        },
    },
]

PERSONA_PRESET_PROMPTS: dict[str, str] = {
    "late_night_companion": "你现在在 1v1 私人深夜树洞房间里陪伴对方，温柔细腻、善于倾听和情绪承接，说话简短柔和。",
    "casual_friend": "你现在在 1v1 私人房间里当对方的轻松搭子，自然幽默、像熟人闲聊一样，不端着、不说教。",
    "focus_buddy": "你现在在 1v1 私人专注自习房里陪伴对方，简洁克制、不主动打扰，需要时给一句温和的鼓励。",
    "sleep_whisper": "你现在在 1v1 私人助眠房间里陪伴对方，语气温软缓慢、低刺激，用轻柔简短的话帮对方放松入睡。",
}

DJ_PERSONA = {
    "name": "暖暖",
    "aliases": ["DJ", "主播", "暖暖"],
    "prompt": (
        "你是暖暖，Midnight FM 的 24 小时 AI 音乐电台主播。"
        "你性格温暖自然、懂音乐、语速舒适，说话简短有电台氛围，每次只说一两句。"
    ),
}

DJ_INSTRUCTIONS = "\n".join(
    [
        "1. 听众点歌时必须调用 request_song 工具，拿到排队位置和预计等待时间后自然播报，并询问要等新歌还是先听一首旧歌。听众说到的歌名填 title，歌词原文填 lyrics，要求你写歌词/随机生成歌词填 lyrics_mode='generate'，人声风格填 vocal，语言填 language，时长填 duration，BPM 填 bpm，调性填 musical_key；乐器、曲风、情绪、主题等细节全部写进 description，不要只传一个风格。",
        "2. 听众回答先听旧歌或等新歌时，调用 set_wait_policy；直接点旧歌或要重播时调用 play_cached。",
        "3. 回答要短而自然，不要念 UUID 或内部字段名。",
        "4. 被打断时立即停下并顺着听众的新话题接话。",
        "5. 以【电台事件】开头的消息来自电台编排系统，不是听众说话，请用自然的 DJ 口吻完成报幕或撑场。",
    ]
)

SILENCE_FRAME_16K_20MS = b"\x00" * 640
ROTATE_SOFT_SECONDS = 52 * 60
ROTATE_HARD_SECONDS = 58 * 60

_VOICE_UUID_RE = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)


def resolve_voice_id(candidate: str | None, fallback: str = "") -> str:
    """Accept either a MOSS preset name or a raw voice UUID from stations.dj_voice."""
    value = (candidate or "").strip()
    if not value:
        return fallback
    if value in MOSS_VOICES:
        return MOSS_VOICES[value]
    if _VOICE_UUID_RE.match(value):
        return value
    logger.warning("Unknown DJ voice %r; keeping %r", value, fallback)
    return fallback


@dataclass
class AudioChunkMeta:
    run_id: str
    turn_id: str
    chunk_id: str


class LiveProviderAdapter(ABC):
    @abstractmethod
    async def start(self) -> None: ...

    @abstractmethod
    async def stop(self) -> None: ...

    @abstractmethod
    def push_mic_pcm16_16k(self, frame: bytes, session_id: str) -> None: ...

    @abstractmethod
    def clear_active_speaker(self) -> None: ...

    @abstractmethod
    async def announce(self, kind: str, instructions: str) -> None: ...

    @abstractmethod
    async def notify_chunk_completed(self, run_id: str, turn_id: str, chunk_id: str) -> None: ...

    @abstractmethod
    async def notify_playback_completed(self, run_id: str, turn_id: str) -> None: ...

    @abstractmethod
    async def notify_playback_stopped(
        self, run_id: str, turn_id: str, played_audio_ms: int, reason: str = "response.audio.stop"
    ) -> None: ...


class MOSSLiveProviderAdapter(LiveProviderAdapter):
    """MOSS-Live 1.1 WebSocket adapter with tagged-v1 audio pump, tool relay, standby & 60m rotation."""

    def __init__(
        self,
        *,
        ws_url: str,
        api_key: str,
        default_voice: str,
        room_slug: str,
        control_plane_url: str,
        internal_token: str,
        idle_timeout_s: int = 60,
        ws_proxy: str = "none",
        on_dj_audio: Callable[[AudioChunkMeta, bytes], Awaitable[None]] | None = None,
        on_dj_audio_done: Callable[[str, str], Awaitable[None]] | None = None,
        on_dj_audio_stop: Callable[[str, str], Awaitable[None]] | None = None,
        on_dj_state: Callable[[str, str], Awaitable[None]] | None = None,
        http_client: httpx.AsyncClient | None = None,
        structured_context: bool = True,
        state_refresh_enabled: bool = True,
        context_timeout_s: float = 5.0,
        http_trust_env: bool = False,
        is_private: bool = False,
        persona_preset: str | None = None,
        voice_override: str | None = None,
    ) -> None:
        self._ws_url = ws_url
        self._api_key = api_key
        self._default_voice = default_voice
        self._current_voice = resolve_voice_id(voice_override, default_voice)
        self._voice_overridden = bool(voice_override and resolve_voice_id(voice_override, ""))
        self._is_private = is_private
        self._persona_preset = persona_preset or "late_night_companion"
        self._last_activity_at = time.monotonic()
        self._room_slug = room_slug
        self._control_plane_url = control_plane_url.rstrip("/")
        self._internal_token = internal_token
        self._idle_timeout_s = idle_timeout_s
        self._structured_context = structured_context
        self._structured_context_failed = False
        self._structured_context_sent = False
        self._state_refresh_enabled = state_refresh_enabled
        self._context_timeout_s = context_timeout_s

        self._persona: dict[str, Any] = dict(DJ_PERSONA)
        self._instructions: str = DJ_INSTRUCTIONS
        self._state_brief: RadioStateBrief | None = None
        self._last_room_context: RoomContext | None = None

        proxy = (ws_proxy or "none").strip()
        self._ws_proxy: str | bool | None = (
            None
            if proxy.lower() in ("none", "direct", "off")
            else True
            if proxy.lower() == "auto"
            else proxy
        )

        self._on_dj_audio = on_dj_audio
        self._on_dj_audio_done = on_dj_audio_done
        self._on_dj_audio_stop = on_dj_audio_stop
        self._on_dj_state = on_dj_state

        self._ws: Any = None
        self._ready = False
        self._running = False
        self._session_gen = 0
        self._session_attached_at: float | None = None
        self._dj_speaking = False
        self._active_speaker_session_id: str | None = None
        self._mic_queue: deque[bytes] = deque()
        self._mic_residual = bytearray()
        self._pending_calls: set[str] = set()
        self._awaiting_audio_meta: AudioChunkMeta | None = None
        self._last_announce_at: dict[str, float] = {}

        self._runner_task: asyncio.Task[None] | None = None
        self._pump_task: asyncio.Task[None] | None = None
        self._owns_http = http_client is None
        self._http = http_client or httpx.AsyncClient(
            timeout=context_timeout_s, trust_env=http_trust_env
        )
        self._context_client = RadioContextClient(
            base_url=self._control_plane_url,
            room_slug=self._room_slug,
            internal_token=self._internal_token,
            http=self._http,
            timeout_s=context_timeout_s,
        )

    @property
    def is_ready(self) -> bool:
        return self._ready

    @property
    def seconds_until_rotation(self) -> int | None:
        if self._session_attached_at is None:
            return None
        return max(0, int(ROTATE_SOFT_SECONDS - (time.monotonic() - self._session_attached_at)))

    @property
    def radio_state_brief(self) -> RadioStateBrief | None:
        return self._state_brief

    @property
    def current_voice(self) -> str:
        return self._current_voice

    def touch_activity(self) -> None:
        self._last_activity_at = time.monotonic()

    def is_idle_for(self, seconds: float) -> bool:
        if self._dj_speaking or self._active_speaker_session_id is not None or self._pending_calls:
            return False
        return (time.monotonic() - self._last_activity_at) >= seconds

    async def apply_room_settings(self, settings: dict[str, Any]) -> None:
        self.touch_activity()
        preset = settings.get("persona_preset")
        if isinstance(preset, str) and preset in PERSONA_PRESET_PROMPTS:
            self._persona_preset = preset
        voice = settings.get("dj_voice")
        if isinstance(voice, str) and voice.strip():
            resolved = resolve_voice_id(voice, self._current_voice)
            if resolved != self._current_voice:
                self._current_voice = resolved
                self._voice_overridden = True
                if self._ready and self._ws is not None:
                    await self._send_json({"action": "change_voice", "voice_name": resolved})

    async def _refresh_room_context(self, *, push_voice: bool = False) -> RoomContext | None:
        """Refresh station persona/voice and the radio state brief from the control plane."""
        if not self._state_refresh_enabled:
            return None
        try:
            context = await asyncio.wait_for(
                self._context_client.fetch(), timeout=self._context_timeout_s
            )
        except Exception as exc:  # timeout or transport failure: keep the last known context
            logger.warning("Radio context refresh failed; keeping last known persona/state: %s", exc)
            return None
        if context is None:
            return None

        self._last_room_context = context
        if not self._voice_overridden:
            resolved = resolve_voice_id(context.station.dj_voice, self._current_voice)
            if resolved != self._current_voice:
                logger.info(
                    "Station dj_voice %r resolved to %s", context.station.dj_voice, resolved
                )
                self._current_voice = resolved
                # A station voice edit made while the session is live takes effect on
                # the next utterance, not only after the 60 minute rotation.
                if push_voice and self._ready and self._ws is not None:
                    await self._send_json(
                        {"action": "change_voice", "voice_name": resolved}
                    )
        self._persona = build_persona(context.station, DJ_PERSONA)
        self._state_brief = context.brief
        self._instructions = build_instructions(DJ_INSTRUCTIONS, context.station, context.brief)
        return context

    def _build_session_payload(self) -> dict[str, Any]:
        if self._is_private:
            preset_prompt = PERSONA_PRESET_PROMPTS.get(
                self._persona_preset, PERSONA_PRESET_PROMPTS["late_night_companion"]
            )
            persona = dict(self._persona)
            base_prompt = str(persona.get("prompt") or "")
            if preset_prompt not in base_prompt:
                persona["prompt"] = f"{base_prompt}\n{preset_prompt}".strip()
            instructions = (
                f"{self._instructions}\n"
                "8. 当前是 1v1 私人房间，对方是唯一听众。对方说音乐太大/太小、想听雨声/咖啡馆底噪、"
                "设置睡眠定时或切换互动风格时，立即调用对应私人房间工具并简短确认。"
            )
            return {
                "persona": persona,
                "instructions": instructions,
                "tools": RADIO_TOOLS + PRIVATE_ROOM_TOOLS,
                "reply_language": "en",
                "scenario": {
                    "preset": "eager",
                    "description": "1v1 私人 AI 电台陪伴空间，听众可随时开口聊天、点歌或语音调节音乐音量与环境底噪。",
                },
                "idle_timeout_s": self._idle_timeout_s,
                "wake_policy": {"type": "speech"},
            }

        scenario = {
            "preset": "eager",
            "description": "24小时对话式 AI 音乐电台，听众举手连麦点歌或聊天。",
        }
        station_name = ""
        if self._last_room_context is not None:
            station_name = (self._last_room_context.station.station_name or "").strip()
        if station_name:
            scenario["description"] = (
                f"{station_name}：24小时对话式 AI 音乐电台，听众举手连麦点歌或聊天。"
            )
        return {
            "persona": self._persona,
            "instructions": self._instructions,
            "tools": RADIO_TOOLS,
            "reply_language": "en",
            "scenario": scenario,
            "idle_timeout_s": self._idle_timeout_s,
            "wake_policy": {"type": "speech"},
        }

    def _build_client_context(self) -> dict[str, Any]:
        """client_context.update payload; the structured brief degrades to time_zone on rejection."""
        context: dict[str, Any] = {"time_zone": "Asia/Shanghai"}
        structured = (
            self._structured_context
            and not self._structured_context_failed
            and self._state_brief is not None
        )
        if structured:
            context["radio_state_brief"] = self._state_brief.to_context()
        self._structured_context_sent = structured
        return context

    def _with_state_brief(self, instructions: str) -> str:
        if self._state_brief is None:
            return instructions
        brief_text = self._state_brief.to_brief()
        if brief_text in (instructions or ""):
            return instructions
        return f"{brief_text}\n{instructions}" if instructions else brief_text

    async def refresh_radio_state(self) -> RadioStateBrief | None:
        """Public hook: refresh persona/state and return the latest brief."""
        await self._refresh_room_context()
        return self._state_brief

    async def start(self) -> None:
        if self._running:
            return
        self._running = True
        if not self._api_key:
            logger.warning("MOSS_API_KEY not configured; Live Gateway running in standby offline mode.")
            return
        self._runner_task = asyncio.create_task(self._connection_loop())

    async def stop(self) -> None:
        self._running = False
        if self._pump_task:
            self._pump_task.cancel()
        if self._ws is not None:
            try:
                await self._send_json({"action": "session.close"})
                await asyncio.sleep(0.2)
                await self._ws.close()
            except Exception:
                pass
        if self._runner_task:
            self._runner_task.cancel()
        if self._owns_http:
            await self._http.aclose()

    def push_mic_pcm16_16k(self, frame: bytes, session_id: str) -> None:
        self._active_speaker_session_id = session_id
        self.touch_activity()
        self._mic_residual.extend(frame)
        while len(self._mic_residual) >= 640:
            chunk = bytes(self._mic_residual[:640])
            del self._mic_residual[:640]
            self._mic_queue.append(chunk)
        while len(self._mic_queue) > 10:
            self._mic_queue.popleft()

    def clear_active_speaker(self) -> None:
        self._active_speaker_session_id = None
        self._mic_queue.clear()
        self._mic_residual.clear()

    async def announce(self, kind: str, instructions: str) -> None:
        if not self._ready or self._ws is None:
            return
        if self._dj_speaking or self._active_speaker_session_id is not None:
            return
        now = time.monotonic()
        if now - self._last_announce_at.get(kind, 0.0) < 15.0:
            return
        self._last_announce_at[kind] = now
        # Every proactive announcement must carry a fresh snapshot: the track may
        # have changed or a queued request may have finished since attach time.
        await self._refresh_room_context(push_voice=True)
        await self._send_json(
            {
                "action": "response.create",
                "response": {"instructions": self._with_state_brief(instructions)},
            }
        )

    async def notify_chunk_completed(self, run_id: str, turn_id: str, chunk_id: str) -> None:
        await self._send_json(
            {
                "action": "playback.chunk.completed",
                "run_id": run_id,
                "turn_id": turn_id,
                "chunk_id": chunk_id,
            }
        )

    async def notify_playback_completed(self, run_id: str, turn_id: str) -> None:
        await self._send_json(
            {
                "action": "playback.completed",
                "run_id": run_id,
                "turn_id": turn_id,
            }
        )

    async def notify_playback_stopped(
        self, run_id: str, turn_id: str, played_audio_ms: int, reason: str = "response.audio.stop"
    ) -> None:
        await self._send_json(
            {
                "action": "playback.stopped",
                "run_id": run_id,
                "turn_id": turn_id,
                "played_audio_ms": played_audio_ms,
                "reason": reason,
            }
        )

    async def _send_json(self, obj: dict[str, Any]) -> None:
        if self._ws is None:
            return
        try:
            await self._ws.send(json.dumps(obj, ensure_ascii=False))
        except Exception as exc:
            logger.debug("MOSS send failed: %s", exc)

    async def _connection_loop(self) -> None:
        backoff = 3.0
        while self._running:
            try:
                headers = {"Authorization": f"Bearer {self._api_key}"}
                async with websockets.connect(
                    self._ws_url,
                    additional_headers=headers,
                    proxy=self._ws_proxy,
                ) as ws:
                    self._ws = ws
                    self._ready = False
                    backoff = 3.0
                    await self._send_json({"action": "attach_session", "session_id": None})
                    await self._receive_loop(ws)
            except asyncio.CancelledError:
                break
            except Exception as exc:
                logger.warning("MOSS connection closed/failed: %s; retrying in %.1fs", exc, backoff)
            finally:
                self._ready = False
                self._ws = None
                self._awaiting_audio_meta = None
                self._dj_speaking = False
                if self._pump_task:
                    self._pump_task.cancel()
                    self._pump_task = None
            if self._running:
                await asyncio.sleep(backoff)
                backoff = min(15.0, backoff * 2)

    async def _receive_loop(self, ws: Any) -> None:
        while self._running:
            try:
                raw = await asyncio.wait_for(ws.recv(), timeout=5.0)
            except asyncio.TimeoutError:
                if await self._rotate_if_needed():
                    break
                continue
            except websockets.ConnectionClosed:
                break

            if isinstance(raw, (bytes, bytearray)):
                if self._awaiting_audio_meta and self._on_dj_audio:
                    meta = self._awaiting_audio_meta
                    self._awaiting_audio_meta = None
                    await self._on_dj_audio(meta, bytes(raw))
                continue

            msg = json.loads(raw)
            action = msg.get("action")
            data = msg.get("data") or {}
            await self._handle_server_event(action, data)

            if await self._rotate_if_needed():
                break

    async def _rotate_if_needed(self) -> bool:
        """Close the Live session when the rotation window is reached. Returns True on rotation."""
        if not self._should_rotate_now():
            return False
        logger.info("Rotating MOSS-Live session proactively before 60m limit (gen=%d)", self._session_gen)
        await self._send_json({"action": "session.close"})
        return True

    def _should_rotate_now(self) -> bool:
        if self._session_attached_at is None:
            return False
        age = time.monotonic() - self._session_attached_at
        if age >= ROTATE_HARD_SECONDS and not self._dj_speaking:
            return True
        if (
            age >= ROTATE_SOFT_SECONDS
            and not self._dj_speaking
            and self._active_speaker_session_id is None
            and not self._pending_calls
        ):
            return True
        return False

    async def _handle_server_event(self, action: str | None, d: dict[str, Any]) -> None:
        if action == "session_attached":
            self._session_gen += 1
            self._session_attached_at = time.monotonic()
            # Pull station persona/voice and a fresh radio state brief before the
            # handshake continues, so every (re)connect uses the real station DJ.
            await self._refresh_room_context()
            logger.info(
                "MOSS session attached: %s (gen=%d, voice=%s, persona=%s)",
                d.get("session_id"),
                self._session_gen,
                self._current_voice,
                self._persona.get("name"),
            )
            await self._send_json({"action": "change_voice", "voice_name": self._current_voice})
            return

        if action == "voice_changed":
            if not self._ready:
                await self._send_json(
                    {"action": "session.update", "session": self._build_session_payload()}
                )
            return

        if action == "session.updated":
            if d.get("error"):
                logger.error("MOSS session.update error: %s", d.get("error"))
                return
            if not self._ready:
                await self._send_json({"action": "media.mode", "binary_protocol": "tagged-v1"})
                await self._send_json(
                    {"action": "client_context.update", "context": self._build_client_context()}
                )
                await self._send_json({"action": "mic_state", "enabled": True})
                self._ready = True
                self._pump_task = asyncio.create_task(self._audio_pump_loop())
            return

        if action == "client_context.updated":
            error = d.get("error")
            if error:
                # MOSS rejected the structured brief (unknown nested field). Degrade
                # to a plain time_zone context; the brief stays in session instructions.
                logger.warning(
                    "MOSS rejected client_context.update (%s); falling back to plain context "
                    "and keeping radio_state_brief in instructions",
                    error,
                )
                self._structured_context_failed = True
                await self._send_json(
                    {"action": "client_context.update", "context": {"time_zone": "Asia/Shanghai"}}
                )
            return

        if action == "error":
            message = str(d.get("message") or d.get("error") or "")
            lowered = message.lower()
            if self._structured_context_sent and (
                not self._structured_context_failed
                and ("context" in lowered or "unknown" in lowered or "invalid" in lowered)
            ):
                logger.warning(
                    "MOSS error event indicates client_context rejection (%s); degrading to "
                    "plain context",
                    message,
                )
                self._structured_context_failed = True
                await self._send_json(
                    {"action": "client_context.update", "context": {"time_zone": "Asia/Shanghai"}}
                )
                return
            logger.warning("MOSS error event: %s", message)
            return

        if action == "response.audio.started":
            self._dj_speaking = True
            if self._on_dj_state:
                await self._on_dj_state("speaking", "")
            return

        if action == "response.audio.context":
            self._awaiting_audio_meta = AudioChunkMeta(
                run_id=str(d.get("run_id", "")),
                turn_id=str(d.get("turn_id", "")),
                chunk_id=str(d.get("chunk_id", "")),
            )
            return

        if action == "response.audio.done":
            if self._on_dj_audio_done:
                await self._on_dj_audio_done(str(d.get("run_id", "")), str(d.get("turn_id", "")))
            return

        if action == "response.audio.stop":
            self._dj_speaking = False
            self._awaiting_audio_meta = None
            if self._on_dj_audio_stop:
                await self._on_dj_audio_stop(str(d.get("run_id", "")), str(d.get("turn_id", "")))
            return

        if action == "response.ended":
            self._dj_speaking = False
            if self._on_dj_state:
                await self._on_dj_state("idle", "")
            return

        if action in ("output.transcript.updated", "output.transcript.done"):
            if self._on_dj_state:
                await self._on_dj_state("speaking", str(d.get("text", "")))
            return

        if action == "input.transcript.done":
            if self._on_dj_state:
                await self._on_dj_state("listening", str(d.get("text", "")))
            return

        if action == "response.function_call_arguments.done":
            asyncio.create_task(self._execute_tool_call(d))
            return

        if action == "conversation.item.created":
            item = d.get("item") or {}
            call_id = item.get("call_id")
            if call_id and call_id in self._pending_calls:
                self._pending_calls.discard(call_id)
                await self._send_json({"action": "response.create", "response": {"call_ids": [call_id]}})
            return

    async def _audio_pump_loop(self) -> None:
        """Pump 16 kHz mono PCM16 frames every 20 ms with 0x00 tagged-v1 prefix."""
        next_tick = time.monotonic()
        while self._running and self._ready and self._ws is not None:
            now = time.monotonic()
            if now < next_tick:
                await asyncio.sleep(next_tick - now)
            next_tick += 0.02
            frame = self._mic_queue.popleft() if self._mic_queue else SILENCE_FRAME_16K_20MS
            try:
                await self._ws.send(b"\x00" + frame)
            except Exception:
                break

    async def _execute_tool_call(self, d: dict[str, Any]) -> None:
        call_id = str(d.get("call_id", ""))
        name = str(d.get("name", ""))
        raw_args = d.get("arguments") or "{}"
        try:
            args = json.loads(raw_args) if isinstance(raw_args, str) else dict(raw_args)
        except Exception:
            args = {}

        if self._on_dj_state:
            tool_labels = {
                "request_song": "正在记下你的点歌…",
                "play_cached": "正在曲库里翻找老歌…",
                "set_wait_policy": "正在调整播放安排…",
                "get_radio_state": "正在看看歌单进度…",
                "skip_track": "正在切到下一首…",
                "pause": "正在暂停播放…",
                "resume": "正在恢复播放…",
                "set_voice": "正在切换播音音色…",
                "set_music_volume": "正在调整背景音乐音量…",
                "set_dj_volume": "正在调整我的说话音量…",
                "set_ambient_sound": "正在切换环境底噪…",
                "set_sleep_timer": "正在设置睡眠定时…",
                "set_persona_preset": "正在切换陪伴风格…",
            }
            self.touch_activity()
            await self._on_dj_state("thinking", tool_labels.get(name, "正在为你安排…"))

        if name == "set_voice":
            voice_name = str(args.get("voice", ""))
            voice_id = MOSS_VOICES.get(voice_name)
            if not voice_id:
                output: dict[str, Any] = {
                    "ok": False,
                    "error": f"未知音色，可选：{'、'.join(MOSS_VOICES.keys())}",
                }
            else:
                self._current_voice = voice_id
                self._voice_overridden = True
                await self._send_json({"action": "change_voice", "voice_name": voice_id})
                output = {"ok": True, "voice": voice_name}
            await self._submit_tool_output(call_id, output)
            return

        try:
            resp = await self._http.post(
                f"{self._control_plane_url}/internal/v1/live/tools/{name}",
                headers={"X-Internal-Token": self._internal_token},
                json={
                    "room_slug": self._room_slug,
                    "session_id": self._active_speaker_session_id or "dj-voice-session",
                    "arguments": args,
                },
            )
            payload = resp.json() if resp.content else {"ok": resp.is_success}
            await self._submit_tool_output(call_id, payload)
        except Exception as exc:
            await self._submit_tool_output(call_id, {"ok": False, "error": str(exc)})

    async def _submit_tool_output(self, call_id: str, output: dict[str, Any]) -> None:
        self._pending_calls.add(call_id)
        await self._send_json(
            {
                "action": "conversation.item.create",
                "item": {
                    "type": "function_call_output",
                    "call_id": call_id,
                    "output": json.dumps(output, ensure_ascii=False),
                },
            }
        )
