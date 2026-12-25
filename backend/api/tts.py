"""TTS synthesis and voice list endpoints with disk cache, Doubao support, and graceful failover."""

from __future__ import annotations

import asyncio
import hashlib
import logging

from fastapi import APIRouter, HTTPException

from backend.config import AUDIO_CACHE_DIR, BUILTIN_VOICES
from backend.models import TTSRequest, TTSResponse
from backend.tts.cosyvoice_engine import CosyVoiceTTSEngine
from backend.tts.doubao_engine import DoubaoTTSEngine
from backend.tts.edge_engine import EdgeTTSEngine
from backend.tts.macos_say_engine import MacOSSayEngine

logger = logging.getLogger("readflow.tts")
router = APIRouter(prefix="/api/tts", tags=["tts"])

_cosyvoice_engine = CosyVoiceTTSEngine()
_doubao_engine = DoubaoTTSEngine()
_edge_engine = EdgeTTSEngine()
_macos_engine = MacOSSayEngine()
_locks: dict[str, asyncio.Lock] = {}
_edge_semaphore = asyncio.Semaphore(2)


def _get_lock(key: str) -> asyncio.Lock:
    lock = _locks.get(key)
    if lock is None:
        lock = asyncio.Lock()
        _locks[key] = lock
    return lock


def _cache_key(engine: str, voice: str, text: str) -> str:
    return hashlib.md5(f"{engine}::{voice}::{text}".encode("utf-8")).hexdigest()


@router.get("/voices")
async def get_voices() -> list[dict[str, str]]:
    voices: list[dict[str, str]] = []
    # Put configured cloud大模型 voices first (Aliyun Bailian + Volcengine Doubao).
    voices.extend(_cosyvoice_engine.list_voices())
    voices.extend(_doubao_engine.list_voices())
    voices.extend(BUILTIN_VOICES)
    return voices


@router.get("/status")
async def get_tts_status() -> dict[str, object]:
    """Return engine availability (never exposes API keys or tokens)."""
    return {
        "aliyun_configured": _cosyvoice_engine.is_configured(),
        "doubao_configured": _doubao_engine.is_configured(),
        "doubao_mode": _doubao_engine.active_mode(),
        "edge_available": True,
        "macos_say_available": True,
    }


@router.post("/synthesize", response_model=TTSResponse)
async def synthesize_speech(req: TTSRequest) -> TTSResponse:
    text = req.text.strip()
    if not text:
        raise HTTPException(status_code=400, detail="Text must not be empty")

    voice = req.voice.strip() or "zh-CN-XiaoxiaoNeural"
    AUDIO_CACHE_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Explicit macOS offline voice
    if voice == "macos-say":
        digest = _cache_key("macos-say", voice, text)
        async with _get_lock(digest):
            out_path = AUDIO_CACHE_DIR / f"{digest}_say.m4a"
            if out_path.exists() and out_path.stat().st_size > 256:
                return TTSResponse(
                    audio_path=str(out_path.resolve()),
                    cached=True,
                    engine_used="macos-say",
                )
            await _macos_engine.synthesize(text, voice, out_path)
            return TTSResponse(
                audio_path=str(out_path.resolve()),
                cached=False,
                engine_used="macos-say",
            )

    # 2a. Alibaba Cloud Bailian CosyVoice (with automatic failover to Edge -> macOS say)
    if _cosyvoice_engine.is_aliyun_voice(voice):
        digest = _cache_key("aliyun", voice, text)
        async with _get_lock(digest):
            mp3_path = AUDIO_CACHE_DIR / f"{digest}_aliyun.mp3"
            if mp3_path.exists() and mp3_path.stat().st_size > 256:
                return TTSResponse(
                    audio_path=str(mp3_path.resolve()),
                    cached=True,
                    engine_used="aliyun-cosyvoice",
                )
            try:
                await _cosyvoice_engine.synthesize(text, voice, mp3_path)
                return TTSResponse(
                    audio_path=str(mp3_path.resolve()),
                    cached=False,
                    engine_used="aliyun-cosyvoice",
                )
            except Exception as exc:
                logger.warning("aliyun-cosyvoice failed (%s), falling back to edge-tts", exc)
                voice = "zh-CN-XiaoxiaoNeural"

    # 2b. Volcengine Doubao voice (with automatic failover to Edge -> macOS say)
    if _doubao_engine.is_doubao_voice(voice):
        digest = _cache_key("doubao", voice, text)
        async with _get_lock(digest):
            mp3_path = AUDIO_CACHE_DIR / f"{digest}_doubao.mp3"
            if mp3_path.exists() and mp3_path.stat().st_size > 256:
                return TTSResponse(
                    audio_path=str(mp3_path.resolve()),
                    cached=True,
                    engine_used="doubao",
                )
            try:
                await _doubao_engine.synthesize(text, voice, mp3_path)
                return TTSResponse(
                    audio_path=str(mp3_path.resolve()),
                    cached=False,
                    engine_used="doubao",
                )
            except Exception as exc:
                logger.warning("doubao-tts failed (%s), falling back to edge-tts", exc)
                voice = "zh-CN-XiaoxiaoNeural"

    # 3. Default Microsoft Edge Neural TTS (with automatic failover to macOS say)
    digest = _cache_key("edge", voice, text)
    async with _get_lock(digest):
        mp3_path = AUDIO_CACHE_DIR / f"{digest}.mp3"
        if mp3_path.exists() and mp3_path.stat().st_size > 256:
            return TTSResponse(
                audio_path=str(mp3_path.resolve()),
                cached=True,
                engine_used="edge",
            )

        try:
            async with _edge_semaphore:
                await _edge_engine.synthesize(text, voice, mp3_path)
            return TTSResponse(
                audio_path=str(mp3_path.resolve()),
                cached=False,
                engine_used="edge",
            )
        except Exception as exc:
            logger.warning("edge-tts failed (%s), falling back to macOS say", exc)
            say_path = AUDIO_CACHE_DIR / f"{digest}_say.m4a"
            if say_path.exists() and say_path.stat().st_size > 256:
                return TTSResponse(
                    audio_path=str(say_path.resolve()),
                    cached=True,
                    engine_used="macos-say",
                )
            await _macos_engine.synthesize(text, "macos-say", say_path)
            return TTSResponse(
                audio_path=str(say_path.resolve()),
                cached=False,
                engine_used="macos-say",
            )
