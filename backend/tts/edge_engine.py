"""Microsoft Edge Neural TTS engine implementation."""

from __future__ import annotations

import asyncio
from pathlib import Path

import edge_tts

from backend.config import BUILTIN_VOICES
from backend.tts.base import BaseTTSEngine


class EdgeTTSEngine(BaseTTSEngine):
    """Synthesizes natural mixed Chinese/English neural speech via edge-tts."""

    name = "edge"

    def __init__(self, timeout_seconds: float = 12.0, retries: int = 2) -> None:
        self.timeout_seconds = timeout_seconds
        self.retries = retries

    async def synthesize(self, text: str, voice: str, out_path: Path) -> None:
        tmp_path = out_path.with_suffix(".mp3.tmp")
        last_err: Exception | None = None

        for attempt in range(self.retries + 1):
            try:
                communicate = edge_tts.Communicate(text=text, voice=voice)
                await asyncio.wait_for(
                    communicate.save(str(tmp_path)),
                    timeout=self.timeout_seconds,
                )
                if not tmp_path.exists() or tmp_path.stat().st_size < 256:
                    raise RuntimeError("edge-tts produced empty or truncated audio file")
                tmp_path.replace(out_path)
                return
            except Exception as exc:
                last_err = exc
                if tmp_path.exists():
                    try:
                        tmp_path.unlink()
                    except OSError:
                        pass
                if attempt < self.retries:
                    await asyncio.sleep(0.35 * (attempt + 1))

        raise RuntimeError(f"edge-tts failed after {self.retries + 1} attempts: {last_err}")

    def list_voices(self) -> list[dict[str, str]]:
        return [v for v in BUILTIN_VOICES if v.get("engine") == "edge"]
