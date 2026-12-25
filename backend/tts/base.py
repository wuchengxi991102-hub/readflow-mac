"""Abstract TTS engine interface for pluggable providers (Edge, MiniMax, Doubao, Kokoro)."""

from abc import ABC, abstractmethod
from pathlib import Path


class BaseTTSEngine(ABC):
    """Implement this 2-method interface to plug in MiniMax, Doubao/Volcengine, or Kokoro.

    Example (MiniMax / Doubao in ~30 lines):
        class MiniMaxTTSEngine(BaseTTSEngine):
            name = "minimax"

            async def synthesize(self, text: str, voice: str, out_path: Path) -> None:
                # POST to MiniMax /v1/t2a_v2, stream/write returned MP3 bytes to out_path
                ...

            def list_voices(self) -> list[dict[str, str]]:
                return [{"id": "male-qn-qingse", "label": "MiniMax·青涩男声", "engine": "minimax"}]
    """

    name: str = "base"

    @abstractmethod
    async def synthesize(self, text: str, voice: str, out_path: Path) -> None:
        """Synthesize `text` with `voice` and write playable audio file to `out_path`."""

    @abstractmethod
    def list_voices(self) -> list[dict[str, str]]:
        """Return available voices as dicts with keys: id, label, engine."""
