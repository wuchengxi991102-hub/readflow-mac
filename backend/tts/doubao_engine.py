"""Volcengine (Doubao) TTS engine supporting both V3 unidirectional NDJSON and V1 HTTP APIs.

Configuration priority (zero restart required — read dynamically per request):
1. Environment variables:
   - V3 API Key (recommended): DOUBAO_API_KEY, optional DOUBAO_RESOURCE_ID (default "seed-tts-2.0")
   - Legacy AppID/Token: DOUBAO_APP_ID + DOUBAO_ACCESS_TOKEN,
     optional DOUBAO_CLUSTER (default "volcano_tts"), DOUBAO_API_VERSION ("v1" | "v3")
2. Local JSON config file (first existing file wins):
   - ~/Library/Application Support/ReadFlow/tts_config.json
   - <repo>/tts_config.json

Example tts_config.json (see tts_config.example.json):
{
  "doubao": {
    "api_key": "YOUR_VOLC_API_KEY",
    "resource_id": "seed-tts-2.0",
    "default_voice": "zh_male_m191_uranus_bigtts",
    "custom_voices": [
      {"id": "zh_female_shuangkuai_emo_v2_mars_bigtts", "label": "豆包·爽快女声"}
    ]
  }
}
"""

from __future__ import annotations

import base64
import json
import os
from pathlib import Path
from typing import Any
import uuid

import httpx

from backend.config import PROJECT_ROOT
from backend.tts.base import BaseTTSEngine

V3_URL = "https://openspeech.bytedance.com/api/v3/tts/unidirectional"
V1_URL = "https://openspeech.bytedance.com/api/v1/tts"

DEFAULT_DOUBAO_VOICES: list[dict[str, str]] = [
    {
        "id": "zh_female_shuangkuai_emo_v2_mars_bigtts",
        "label": "豆包·爽快女声",
        "engine": "doubao",
    },
    {
        "id": "zh_male_m191_uranus_bigtts",
        "label": "豆包·沉稳男声",
        "engine": "doubao",
    },
]

_CONFIG_CANDIDATES: tuple[Path, ...] = (
    Path.home() / "Library" / "Application Support" / "ReadFlow" / "tts_config.json",
    PROJECT_ROOT / "tts_config.json",
)


def _load_doubao_config() -> dict[str, Any]:
    file_cfg: dict[str, Any] = {}
    for candidate in _CONFIG_CANDIDATES:
        if candidate.is_file():
            try:
                raw = json.loads(candidate.read_text(encoding="utf-8"))
                section = raw.get("doubao", raw) if isinstance(raw, dict) else {}
                if isinstance(section, dict):
                    file_cfg = section
                    break
            except Exception:
                continue

    api_key = (
        os.environ.get("DOUBAO_API_KEY")
        or os.environ.get("VOLC_API_KEY")
        or os.environ.get("VOLCENGINE_API_KEY")
        or str(file_cfg.get("api_key", "")).strip()
    )
    app_id = (
        os.environ.get("DOUBAO_APP_ID")
        or os.environ.get("VOLC_APP_ID")
        or str(file_cfg.get("app_id", "")).strip()
    )
    access_token = (
        os.environ.get("DOUBAO_ACCESS_TOKEN")
        or os.environ.get("VOLC_ACCESS_TOKEN")
        or str(file_cfg.get("access_token", "")).strip()
    )
    resource_id = (
        os.environ.get("DOUBAO_RESOURCE_ID")
        or str(file_cfg.get("resource_id", "")).strip()
        or "seed-tts-2.0"
    )
    cluster = (
        os.environ.get("DOUBAO_CLUSTER")
        or str(file_cfg.get("cluster", "")).strip()
        or "volcano_tts"
    )
    api_version = (
        os.environ.get("DOUBAO_API_VERSION")
        or str(file_cfg.get("api_version", "")).strip()
    ).lower()
    default_voice = str(file_cfg.get("default_voice", "")).strip()
    custom_voices = file_cfg.get("custom_voices", [])
    if not isinstance(custom_voices, list):
        custom_voices = []

    return {
        "api_key": api_key,
        "app_id": app_id,
        "access_token": access_token,
        "resource_id": resource_id,
        "cluster": cluster,
        "api_version": api_version,
        "default_voice": default_voice,
        "custom_voices": custom_voices,
    }


def parse_v3_ndjson_audio(lines: list[str]) -> bytes:
    """Assemble base64 audio bytes from Volcengine V3 unidirectional NDJSON stream."""
    audio_bytes = bytearray()
    for raw_line in lines:
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("data:"):
            line = line[5:].strip()
            if not line or line == "[DONE]":
                continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue

        code = event.get("code")
        if code == 20000000:
            break
        if code not in (0, None):
            raise RuntimeError(f"Doubao V3 error code={code}: {event.get('message', '')}")

        b64 = event.get("data")
        if b64:
            audio_bytes.extend(base64.b64decode(b64))

    if len(audio_bytes) < 256:
        raise RuntimeError("Doubao V3 returned empty or truncated audio")
    return bytes(audio_bytes)


def parse_v1_json_audio(result: dict[str, Any]) -> bytes:
    """Decode base64 audio bytes from Volcengine V1 HTTP JSON response."""
    code = result.get("code")
    if code not in (3000, 0):
        raise RuntimeError(f"Doubao V1 error code={code}: {result.get('message', '')}")
    b64 = result.get("data")
    if not b64:
        raise RuntimeError("Doubao V1 returned empty data field")
    raw = base64.b64decode(b64)
    if len(raw) < 256:
        raise RuntimeError("Doubao V1 returned truncated audio")
    return raw


class DoubaoTTSEngine(BaseTTSEngine):
    """Volcengine Doubao TTS engine implementing BaseTTSEngine."""

    name = "doubao"

    def __init__(self, timeout_seconds: float = 20.0) -> None:
        self.timeout_seconds = timeout_seconds

    def is_configured(self) -> bool:
        cfg = _load_doubao_config()
        return bool(cfg["api_key"] or (cfg["app_id"] and cfg["access_token"]))

    def active_mode(self) -> str | None:
        cfg = _load_doubao_config()
        if cfg["api_key"]:
            return "v3"
        if cfg["app_id"] and cfg["access_token"]:
            return "v3" if cfg["api_version"] == "v3" else "v1"
        return None

    def list_voices(self) -> list[dict[str, str]]:
        if not self.is_configured():
            return []
        cfg = _load_doubao_config()
        seen: set[str] = set()
        voices: list[dict[str, str]] = []

        def _add(vid: str, label: str) -> None:
            v_clean = vid.strip()
            if not v_clean or v_clean in seen:
                return
            seen.add(v_clean)
            voices.append({"id": v_clean, "label": label.strip() or v_clean, "engine": "doubao"})

        if cfg["default_voice"]:
            _add(cfg["default_voice"], "豆包·默认音色")
        for item in cfg["custom_voices"]:
            if isinstance(item, dict) and item.get("id"):
                _add(str(item["id"]), str(item.get("label", item["id"])))
        for item in DEFAULT_DOUBAO_VOICES:
            _add(item["id"], item["label"])
        return voices

    @staticmethod
    def is_doubao_voice(voice_id: str) -> bool:
        v = voice_id.strip()
        if v.startswith("doubao:"):
            return True
        if v.startswith(("zh_female_", "zh_male_", "en_female_", "en_male_", "BV")):
            return True
        if any(item["id"] == v for item in DEFAULT_DOUBAO_VOICES):
            return True
        cfg = _load_doubao_config()
        if cfg["default_voice"] and v == cfg["default_voice"]:
            return True
        return any(isinstance(x, dict) and x.get("id") == v for x in cfg["custom_voices"])

    async def synthesize(self, text: str, voice: str, out_path: Path) -> None:
        cfg = _load_doubao_config()
        mode = self.active_mode()
        if mode is None:
            raise RuntimeError("Doubao TTS is not configured (missing api_key or app_id/access_token)")

        speaker = voice.strip()
        if speaker.startswith("doubao:"):
            speaker = speaker[len("doubao:"):].strip()
        if not speaker:
            speaker = cfg["default_voice"] or DEFAULT_DOUBAO_VOICES[0]["id"]

        if mode == "v3":
            audio_bytes = await self._synthesize_v3(text=text, speaker=speaker, cfg=cfg)
        else:
            audio_bytes = await self._synthesize_v1(text=text, speaker=speaker, cfg=cfg)

        tmp_path = out_path.with_suffix(".mp3.tmp")
        try:
            tmp_path.write_bytes(audio_bytes)
            tmp_path.replace(out_path)
        except Exception:
            tmp_path.unlink(missing_ok=True)
            raise

    async def _synthesize_v3(self, text: str, speaker: str, cfg: dict[str, Any]) -> bytes:
        headers: dict[str, str] = {
            "Content-Type": "application/json",
            "X-Api-Resource-Id": cfg["resource_id"],
            "X-Api-Request-Id": str(uuid.uuid4()),
        }
        if cfg["api_key"]:
            headers["X-Api-Key"] = cfg["api_key"]
        else:
            headers["X-Api-App-Key"] = cfg["app_id"]
            headers["X-Api-Access-Key"] = cfg["access_token"]

        payload = {
            "user": {"uid": "readflow-mac"},
            "req_params": {
                "text": text,
                "speaker": speaker,
                "audio_params": {
                    "format": "mp3",
                    "sample_rate": 24000,
                },
            },
        }

        async with httpx.AsyncClient(timeout=self.timeout_seconds) as client:
            async with client.stream("POST", V3_URL, headers=headers, json=payload) as resp:
                if resp.status_code != 200:
                    body = (await resp.aread()).decode("utf-8", errors="ignore")
                    raise RuntimeError(f"Doubao V3 HTTP {resp.status_code}: {body[:200]}")
                lines = [line async for line in resp.aiter_lines()]

        return parse_v3_ndjson_audio(lines)

    async def _synthesize_v1(self, text: str, speaker: str, cfg: dict[str, Any]) -> bytes:
        headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {cfg['access_token']}",
        }
        payload = {
            "app": {
                "appid": cfg["app_id"],
                "token": cfg["access_token"],
                "cluster": cfg["cluster"],
            },
            "user": {"uid": "readflow-mac"},
            "audio": {
                "voice_type": speaker,
                "encoding": "mp3",
                "speed_ratio": 1.0,
                "volume_ratio": 1.0,
                "pitch_ratio": 1.0,
            },
            "request": {
                "reqid": str(uuid.uuid4()),
                "text": text,
                "text_type": "plain",
                "operation": "query",
            },
        }

        async with httpx.AsyncClient(timeout=self.timeout_seconds) as client:
            resp = await client.post(V1_URL, headers=headers, json=payload)
            if resp.status_code != 200:
                raise RuntimeError(f"Doubao V1 HTTP {resp.status_code}: {resp.text[:200]}")
            return parse_v1_json_audio(resp.json())
