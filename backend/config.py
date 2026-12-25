"""ReadFlow-Mac backend configuration."""

from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent
CACHE_DIR = PROJECT_ROOT / ".cache"
AUDIO_CACHE_DIR = CACHE_DIR / "audio"

CACHE_DIR.mkdir(parents=True, exist_ok=True)
AUDIO_CACHE_DIR.mkdir(parents=True, exist_ok=True)

HOST = "127.0.0.1"
PORT = 18765

DEFAULT_VOICE = "zh-CN-XiaoxiaoNeural"

BUILTIN_VOICES: list[dict[str, str]] = [
    {
        "id": "zh-CN-XiaoxiaoNeural",
        "label": "晓晓·自然女声 (推荐)",
        "engine": "edge",
    },
    {
        "id": "zh-CN-YunxiNeural",
        "label": "云希·清爽男声",
        "engine": "edge",
    },
    {
        "id": "zh-CN-XiaoyiNeural",
        "label": "晓伊·柔和女声",
        "engine": "edge",
    },
    {
        "id": "zh-CN-YunjianNeural",
        "label": "云健·沉稳男声",
        "engine": "edge",
    },
    {
        "id": "en-US-AvaMultilingualNeural",
        "label": "Ava·英文多语种",
        "engine": "edge",
    },
    {
        "id": "macos-say",
        "label": "系统离线语音 (断网可用)",
        "engine": "macos",
    },
]
