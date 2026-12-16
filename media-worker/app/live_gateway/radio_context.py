from __future__ import annotations

import logging
import re
from dataclasses import dataclass
from typing import Any
from urllib.parse import quote

import httpx

logger = logging.getLogger("ai-radio.live-gateway.context")

_PERSONA_NAME_RE = re.compile(r"你是\s*([^\s，,。：:；;“”\"'（）()【】\[\]]{1,16})")

STATE_BRIEF_PREFIX = "【电台状态】"

STATE_RULE = (
    "6. 以【电台状态】开头的内容是电台系统下发的实时快照（在播、剩余、下一首、生成队列与 ETA），"
    "用于报幕、衔接和回答听众；直接自然地使用它，不要念字段名或原始 JSON。"
)


@dataclass(frozen=True)
class StationProfile:
    """Station identity from the control plane (`GET /api/v1/rooms/{slug}/state`)."""

    station_name: str = ""
    station_slug: str = ""
    dj_persona: str = ""
    dj_voice: str = ""
    room_name: str = ""
    room_slug: str = ""


@dataclass(frozen=True)
class RadioStateBrief:
    playback_state: str = "idle"
    current_track_title: str | None = None
    current_track_remaining_sec: int | None = None
    next_track_title: str | None = None
    generation_queue_length: int = 0
    next_eta_seconds: int | None = None
    play_queue_length: int = 0

    @property
    def is_playing(self) -> bool:
        return self.playback_state == "playing"

    def to_context(self) -> dict[str, Any]:
        """JSON-safe payload for MOSS `client_context.update`."""
        return {
            "playback_state": self.playback_state,
            "current_track_title": self.current_track_title,
            "current_track_remaining_sec": self.current_track_remaining_sec,
            "next_track_title": self.next_track_title,
            "generation_queue_length": self.generation_queue_length,
            "next_eta_seconds": self.next_eta_seconds,
            "play_queue_length": self.play_queue_length,
        }

    def to_brief(self) -> str:
        """Human readable Chinese snapshot prefixed with 【电台状态】."""
        parts: list[str] = []
        if self.current_track_title and self.playback_state == "playing":
            sentence = f"正在播放《{self.current_track_title}》"
            if self.current_track_remaining_sec is not None:
                sentence += f"，剩余约 {format_seconds(self.current_track_remaining_sec)}"
            parts.append(sentence)
        elif self.current_track_title and self.playback_state == "paused":
            parts.append(f"已暂停在《{self.current_track_title}》")
        else:
            parts.append("当前没有在播曲目")

        if self.next_track_title:
            parts.append(f"下一首《{self.next_track_title}》")
        else:
            parts.append("下一首尚未排定")

        if self.play_queue_length > 1:
            parts.append(f"播放队列还有 {self.play_queue_length} 首待播")

        if self.generation_queue_length > 0:
            queued = f"生成队列 {self.generation_queue_length} 首"
            if self.next_eta_seconds is not None:
                queued += f"，最近一首预计 {format_seconds(self.next_eta_seconds)}后完成"
            parts.append(queued)
        else:
            parts.append("生成队列为空")

        return STATE_BRIEF_PREFIX + "；".join(parts) + "。"


@dataclass(frozen=True)
class RoomContext:
    station: StationProfile
    brief: RadioStateBrief


def format_seconds(value: int | float | None) -> str:
    if value is None:
        return "未知"
    total = max(0, int(round(float(value))))
    if total < 60:
        return f"{total} 秒"
    minutes, seconds = divmod(total, 60)
    if seconds == 0:
        return f"{minutes} 分钟"
    return f"{minutes} 分 {seconds} 秒"


def extract_persona_name(persona_text: str) -> str | None:
    match = _PERSONA_NAME_RE.search(persona_text or "")
    return match.group(1).strip() if match else None


def build_persona(station: StationProfile, fallback: dict[str, Any]) -> dict[str, Any]:
    """Build the MOSS `persona` object from the real station persona.

    Falls back to the packaged default persona when the control plane has no
    usable text, so an offline control plane never blocks a Live session.
    """
    text = (station.dj_persona or "").strip()
    if not text:
        return dict(fallback)

    name = extract_persona_name(text) or str(fallback.get("name") or "DJ")
    prompt = text
    station_name = (station.station_name or "").strip()
    if station_name and station_name not in prompt:
        prompt = f"{prompt}\n你正在主持「{station_name}」，面向深夜收听的听众，每次只说一两句。"

    aliases: list[str] = []
    for alias in [name, "DJ", "主播", *list(fallback.get("aliases") or [])]:
        if alias and alias not in aliases:
            aliases.append(str(alias))
    return {"name": name, "aliases": aliases, "prompt": prompt}


def build_instructions(
    base_instructions: str,
    station: StationProfile,
    brief: RadioStateBrief | None,
) -> str:
    lines = [base_instructions.rstrip(), STATE_RULE]
    station_name = (station.station_name or "").strip()
    room_name = (station.room_name or "").strip()
    if station_name or room_name:
        lines.append(
            "7. 你正在主持"
            + (f"「{station_name}」" if station_name else "本电台")
            + (f"的「{room_name}」房间" if room_name else "")
            + "，以该电台的人设、语气和节目氛围说话。"
        )
    if brief is not None:
        lines.append(brief.to_brief())
    return "\n".join(lines)


def parse_room_context(payload: dict[str, Any], fallback_room_slug: str = "") -> RoomContext:
    station_raw = payload.get("station") or {}
    station = StationProfile(
        station_name=str(station_raw.get("name") or ""),
        station_slug=str(station_raw.get("slug") or ""),
        dj_persona=str(station_raw.get("dj_persona") or ""),
        dj_voice=str(station_raw.get("dj_voice") or ""),
        room_name=str(payload.get("name") or ""),
        room_slug=str(payload.get("slug") or fallback_room_slug),
    )

    current_track = payload.get("current_track") or {}
    next_track = payload.get("next_track") or {}
    generation_queue = payload.get("generation_queue") or []
    play_queue = payload.get("play_queue") or []
    playback_state = str(payload.get("playback_state") or "idle")

    remaining: int | None = None
    if current_track:
        duration = current_track.get("duration_sec")
        elapsed = payload.get("elapsed_seconds")
        if isinstance(duration, (int, float)) and isinstance(elapsed, (int, float)):
            remaining = max(0, int(round(float(duration) - float(elapsed))))

    next_eta: int | None = None
    if generation_queue:
        candidate = generation_queue[0].get("eta_seconds")
        if isinstance(candidate, (int, float)):
            next_eta = max(0, int(round(float(candidate))))

    brief = RadioStateBrief(
        playback_state=playback_state,
        current_track_title=(str(current_track.get("title")) if current_track.get("title") else None),
        current_track_remaining_sec=remaining if current_track else None,
        next_track_title=(str(next_track.get("title")) if next_track.get("title") else None),
        generation_queue_length=len(generation_queue),
        next_eta_seconds=next_eta,
        play_queue_length=len(play_queue),
    )
    return RoomContext(station=station, brief=brief)


class RadioContextClient:
    """Reads the station persona and radio state brief from the control plane.

    Every failure path returns `None` so the Live Gateway can keep working with
    the packaged default persona and voice.
    """

    def __init__(
        self,
        *,
        base_url: str,
        room_slug: str,
        internal_token: str = "",
        http: httpx.AsyncClient | None = None,
        timeout_s: float = 5.0,
    ) -> None:
        self._base_url = base_url.rstrip("/")
        self._room_slug = room_slug
        self._internal_token = internal_token
        self._timeout_s = timeout_s
        self._owns_http = http is None
        self._http = http or httpx.AsyncClient(timeout=timeout_s)

    @property
    def room_slug(self) -> str:
        return self._room_slug

    async def fetch(self) -> RoomContext | None:
        url = f"{self._base_url}/api/v1/rooms/{quote(self._room_slug)}/state"
        headers = {"X-Internal-Token": self._internal_token} if self._internal_token else {}
        try:
            resp = await self._http.get(url, headers=headers, timeout=self._timeout_s)
        except Exception as exc:
            logger.warning(
                "Control plane room state unavailable (%s); keeping default DJ persona/voice: %s",
                self._room_slug,
                exc,
            )
            return None
        if not resp.is_success:
            logger.warning(
                "Control plane room state returned HTTP %s for %s; keeping default DJ persona/voice",
                resp.status_code,
                self._room_slug,
            )
            return None
        try:
            payload = resp.json()
        except Exception as exc:
            logger.warning("Control plane room state was not JSON for %s: %s", self._room_slug, exc)
            return None
        if not isinstance(payload, dict):
            logger.warning("Control plane room state had unexpected shape for %s", self._room_slug)
            return None
        try:
            return parse_room_context(payload, self._room_slug)
        except Exception as exc:
            logger.warning("Failed to parse control plane room state for %s: %s", self._room_slug, exc)
            return None

    async def aclose(self) -> None:
        if self._owns_http:
            await self._http.aclose()
