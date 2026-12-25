"""Alibaba Cloud Bailian (DashScope) CosyVoice TTS engine.

Reads configuration dynamically per request from:
1. Environment variable: DASHSCOPE_API_KEY (optional ALIYUN_TTS_MODEL, default "cosyvoice-v3-flash")
2. Local JSON config file:
   - ~/Library/Application Support/ReadFlow/tts_config.json  ("aliyun" object)
   - <repo>/tts_config.json                                  ("aliyun" object)
"""

from __future__ import annotations

import asyncio
import json
import os
from pathlib import Path
from typing import Any

from backend.config import PROJECT_ROOT
from backend.tts.base import BaseTTSEngine

DEFAULT_ALIYUN_MODEL = "qwen-audio-3.1-tts-flash"

DEFAULT_ALIYUN_VOICES: list[dict[str, str]] = [
    {
        "id": "longxiaochun_v3.1",
        "label": "阿里·龙小淳 (免费1M·女声)",
        "engine": "aliyun",
    },
    {
        "id": "longanyang_v3.1",
        "label": "阿里·龙安洋 (免费1M·男声)",
        "engine": "aliyun",
    },
    {
        "id": "longxiaoxia_v3.1",
        "label": "阿里·龙小夏 (免费1M·沉稳)",
        "engine": "aliyun",
    },
    {
        "id": "longanhuan_v3.1",
        "label": "阿里·龙安欢 (免费1M·元气)",
        "engine": "aliyun",
    },
]

_CONFIG_CANDIDATES: tuple[Path, ...] = (
    Path.home() / "Library" / "Application Support/ReadFlow/tts_config.json",
    PROJECT_ROOT / "tts_config.json",
)


def _load_aliyun_config() -> dict[str, Any]:
    file_cfg: dict[str, Any] = {}
    for candidate in _CONFIG_CANDIDATES:
        if candidate.is_file():
            try:
                raw = json.loads(candidate.read_text(encoding="utf-8"))
                if isinstance(raw, dict):
                    sub = raw.get("aliyun", {})
                    if isinstance(sub, dict):
                        file_cfg = sub
                        break
            except Exception:
                continue

    api_key = (os.getenv("DASHSCOPE_API_KEY") or file_cfg.get("api_key") or "").strip()
    model = (os.getenv("ALIYUN_TTS_MODEL") or file_cfg.get("model") or DEFAULT_ALIYUN_MODEL).strip()
    default_voice = (
        os.getenv("ALIYUN_TTS_VOICE")
        or file_cfg.get("default_voice")
        or DEFAULT_ALIYUN_VOICES[0]["id"]
    ).strip()
    custom_voices = file_cfg.get("custom_voices")
    if not isinstance(custom_voices, list):
        custom_voices = []

    return {
        "api_key": api_key,
        "model": model or DEFAULT_ALIYUN_MODEL,
        "default_voice": default_voice or DEFAULT_ALIYUN_VOICES[0]["id"],
        "custom_voices": custom_voices,
    }


class CosyVoiceTTSEngine(BaseTTSEngine):
    """Alibaba Cloud Bailian CosyVoice TTS engine via official dashscope SDK."""

    name = "aliyun-cosyvoice"

    def is_configured(self) -> bool:
        return bool(_load_aliyun_config()["api_key"])

    def list_voices(self) -> list[dict[str, str]]:
        cfg = _load_aliyun_config()
        if not cfg["api_key"]:
            return []

        seen: set[str] = set()
        result: list[dict[str, str]] = []

        for item in cfg["custom_voices"]:
            if isinstance(item, dict) and item.get("id"):
                vid = str(item["id"]).strip()
                label = str(item.get("label") or f"阿里·{vid}").strip()
                if vid and vid not in seen:
                    seen.add(vid)
                    result.append({"id": vid, "label": label, "engine": "aliyun"})

        for v in DEFAULT_ALIYUN_VOICES:
            if v["id"] not in seen:
                seen.add(v["id"])
                result.append(dict(v))

        return result

    def is_aliyun_voice(self, voice: str) -> bool:
        v = voice.strip()
        if not v:
            return False
        if v.startswith("long"):
            return True
        return any(item["id"] == v for item in self.list_voices())

    async def synthesize(self, text: str, voice: str, output_path: Path) -> Path:
        cfg = _load_aliyun_config()
        api_key = cfg["api_key"]
        if not api_key:
            raise RuntimeError("Alibaba Bailian DASHSCOPE_API_KEY is not configured")

        model = cfg["model"]
        speaker = voice.strip() or cfg["default_voice"]

        def _call_sync() -> bytes:
            import dashscope
            from dashscope.audio.tts_v2 import SpeechSynthesizer

            dashscope.api_key = api_key
            synthesizer = SpeechSynthesizer(model=model, voice=speaker)
            audio = synthesizer.call(text)
            if not audio or not isinstance(audio, (bytes, bytearray)) or len(audio) < 128:
                raise RuntimeError("CosyVoice returned empty audio payload")
            return bytes(audio)

        audio_bytes = await asyncio.to_thread(_call_sync)
        output_path.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = output_path.with_suffix(".tmp")
        tmp_path.write_bytes(audio_bytes)
        tmp_path.replace(output_path)
        return output_path
