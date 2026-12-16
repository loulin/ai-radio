from abc import ABC, abstractmethod
from pathlib import Path
import shutil


class AudioStore(ABC):
    @abstractmethod
    def put_file(self, storage_key: str, source_path: Path) -> int:
        """Persist source_path under logical storage_key and return size in bytes."""

    @abstractmethod
    def resolve_path(self, storage_key: str) -> Path:
        """Return local readable path for storage_key."""

    @abstractmethod
    def delete(self, storage_key: str) -> bool:
        """Delete asset for storage_key if present."""

    @abstractmethod
    def exists(self, storage_key: str) -> bool:
        """Check whether storage_key exists."""


class LocalDiskAudioStore(AudioStore):
    def __init__(self, root_dir: Path) -> None:
        self._root = root_dir.resolve()
        self._root.mkdir(parents=True, exist_ok=True)

    def _safe_path(self, storage_key: str) -> Path:
        cleaned = storage_key.lstrip("/").replace("\\", "/")
        if not cleaned or ".." in Path(cleaned).parts:
            raise ValueError(f"Invalid storage_key: {storage_key}")
        target = (self._root / cleaned).resolve()
        if self._root not in target.parents and target != self._root:
            raise ValueError(f"storage_key escapes root: {storage_key}")
        return target

    def put_file(self, storage_key: str, source_path: Path) -> int:
        dest = self._safe_path(storage_key)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source_path, dest)
        return dest.stat().st_size

    def resolve_path(self, storage_key: str) -> Path:
        return self._safe_path(storage_key)

    def delete(self, storage_key: str) -> bool:
        target = self._safe_path(storage_key)
        if target.exists() and target.is_file():
            target.unlink()
            return True
        return False

    def exists(self, storage_key: str) -> bool:
        return self._safe_path(storage_key).is_file()
