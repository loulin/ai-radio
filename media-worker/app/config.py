from pathlib import Path
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    media_port: int = 3310
    control_plane_host: str = "127.0.0.1"
    control_plane_port: int = 3300
    internal_token: str = "ai-radio-local-internal-token"

    moss_api_key: str = ""
    moss_ws_host: str = "api.mosi.cn"
    moss_model: str = "moss-live-1.1"
    moss_default_voice: str = "84f41cc8-f60e-4f3b-9d83-e7c0a7823f27"  # 奈芙尔
    # none/direct: bypass OS proxy; auto: use websockets' system-proxy detection;
    # or a proxy URL such as http://127.0.0.1:7890.
    moss_ws_proxy: str = "none"
    idle_timeout_s: int = 60

    audio_storage_dir: str = "./data/audio"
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


settings = Settings()
