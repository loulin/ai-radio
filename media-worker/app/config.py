from ipaddress import ip_address
from pathlib import Path
from urllib.parse import urlsplit

from pydantic import Field, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


def _is_loopback_host(host: str) -> bool:
    normalized = host.strip().lower().rstrip(".")
    if normalized == "localhost":
        return True
    try:
        return ip_address(normalized).is_loopback
    except ValueError:
        return False


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    # The lean-launch media worker is a read-only CDN file server. Voice,
    # private rooms, mixers, ACE generation and text-copy models are legacy
    # runtimes that must be enabled explicitly outside production development.
    legacy_runtime_enabled: bool = False
    environment: str = "development"
    media_port: int = 3310
    control_plane_host: str = "127.0.0.1"
    control_plane_port: int = 3300
    internal_token: str = ""

    moss_api_key: str = ""
    moss_ws_host: str = "api.mosi.cn"
    moss_model: str = "moss-live-1.1"
    moss_default_voice: str = "6c3152b1-1d4f-4e49-ade3-09f447712fec"  # 暖暖
    # none/direct: bypass OS proxy; auto: use websockets' system-proxy detection;
    # or a proxy URL such as http://127.0.0.1:7890.
    moss_ws_proxy: str = "none"
    idle_timeout_s: int = 60

    audio_storage_dir: str = "./data/audio"
    # Local static CDN root for the internal /media/v1/cdn/{path} route (AAC
    # m4a tracks, manifests). Served read-only to the control plane proxy.
    media_cdn_dir: str = "./data/cdn"
    # Silence between a naturally finished track and the next one (0 = gapless).
    track_gap_ms: int = Field(default=2000, ge=0, le=30000)
    ace_backend: str = "mock"  # "mock" | "http"
    ace_api_host: str = "127.0.0.1"
    ace_api_port: int = 23765  # official ACE Music desktop/CLI service
    # Service-to-service HTTP (control plane, local ACE Music) must bypass the
    # desktop system proxy: httpx does not honor the macOS proxy exception list, so
    # a localhost call can be routed to the proxy and fail with 502. Only enable
    # this when a remote deployment really needs an outbound HTTP proxy.
    http_trust_env: bool = False
    # Keep the host ACE Music library in sync with our own storage: after a song is
    # downloaded (or its generation failed) POST /api/library delete_song.
    ace_delete_after_fetch: bool = True
    worker_id: str = "ace-worker-local-1"
    default_room_slug: str = "main"

    # Experimental Private Room (1v1 on-demand Live & independent soundstage).
    # Effective only when LEGACY_RUNTIME_ENABLED=true.
    private_room_enabled: bool = True
    max_private_rooms: int = 5
    max_concurrent_live_sessions: int = 2
    private_live_idle_timeout_s: int = 150

    # Optional OpenAI-compatible text model for short track titles & optional lyrics.
    # Disabled by default; enabling it is an explicit opt-in.
    text_model_enabled: bool = False
    text_model_base_url: str = "http://127.0.0.1:8000/v1"
    text_model_name: str = ""
    text_model_api_key: str = ""
    text_model_timeout_s: float = 8.0
    text_model_total_budget_s: float = 8.0
    text_model_disable_thinking: bool = True
    # off | requested_random | requested_only (autofill always stays pure/instrumental).
    # "off" is the launch-safe default (no implicit lyrics side effect): audition
    # generated lyrics before opting into requested_random / requested_only.
    text_model_lyrics_mode: str = "off"
    text_model_lyrics_probability: float = 0.35
    title_hard_width: int = 40

    @model_validator(mode="after")
    def _validate_runtime_environment(self) -> "Settings":
        environment = self.environment.strip().lower()
        if environment in {"production", "prod"}:
            token = self.internal_token.strip()
            if not token:
                raise ValueError("INTERNAL_TOKEN is required when ENVIRONMENT=production")
            if len(token) < 32 or token in {
                "ai-radio-local-internal-token",
                "change-me-local-internal-token",
            }:
                raise ValueError(
                    "INTERNAL_TOKEN must be a non-default secret of at least 32 characters "
                    "when ENVIRONMENT=production"
                )
        elif not self.internal_token.strip():
            # Local development and the existing unit suite import Settings
            # without a .env. Production never receives this fallback.
            self.internal_token = "ai-radio-local-internal-token"
        if self.legacy_runtime_enabled and environment in {"production", "prod"}:
            raise ValueError("LEGACY_RUNTIME_ENABLED cannot be enabled in production")
        return self

    def validate_text_model_transport(self) -> None:
        if not self.text_model_enabled:
            return
        parsed = urlsplit(self.text_model_base_url.strip())
        host = parsed.hostname or ""
        scheme = parsed.scheme.lower()
        if scheme not in ("http", "https") or not host:
            raise ValueError(
                "TEXT_MODEL_BASE_URL must be an absolute http:// or https:// URL "
                "when TEXT_MODEL_ENABLED=true"
            )
        if scheme == "http" and not _is_loopback_host(host):
            raise ValueError(
                "TEXT_MODEL_BASE_URL plain HTTP is only allowed on loopback hosts "
                "(localhost, 127.0.0.1, ::1); use HTTPS for remote text model endpoints"
            )

    @model_validator(mode="after")
    def _validate_text_model_transport_on_load(self) -> "Settings":
        self.validate_text_model_transport()
        return self

    @property
    def control_plane_base_url(self) -> str:
        return f"http://{self.control_plane_host}:{self.control_plane_port}"

    @property
    def moss_ws_url(self) -> str:
        return f"wss://{self.moss_ws_host}/v1/realtime?model={self.moss_model}"

    @property
    def ace_api_base_url(self) -> str:
        return f"http://{self.ace_api_host}:{self.ace_api_port}"

    @property
    def storage_root(self) -> Path:
        return Path(self.audio_storage_dir).resolve()

    @property
    def cdn_root(self) -> Path:
        return Path(self.media_cdn_dir).resolve()


settings = Settings()
