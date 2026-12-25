"""Offline macOS `say` fallback TTS engine."""

from __future__ import annotations

import asyncio
from pathlib import Path
import shutil
import subprocess

from backend.tts.base import BaseTTSEngine

_PREFERRED_ZH_VOICES = ("Tingting", "Ting-Ting", "Meijia", "Mei-Jia", "Sinji", "Yu-shu", "Lili")


def _detect_chinese_voice() -> str | None:
    say_bin = shutil.which("say")
    if not say_bin:
        return None
    try:
        proc = subprocess.run(
            [say_bin, "-v", "?"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        available_lines = proc.stdout.splitlines()
        for preferred in _PREFERRED_ZH_VOICES:
            for line in available_lines:
                if line.startswith(preferred + " ") or line.startswith(preferred + "\t"):
                    return preferred
        for line in available_lines:
            if "zh_CN" in line or "zh-CN" in line or "zh_TW" in line:
                return line.split()[0]
    except Exception:
        pass
    return None


class MacOSSayEngine(BaseTTSEngine):
    """Uses built-in `/usr/bin/say` outputting AAC `.m4a` readable by AVAudioFile."""

    name = "macos-say"

    def __init__(self) -> None:
        self._zh_voice = _detect_chinese_voice()

    async def synthesize(self, text: str, voice: str, out_path: Path) -> None:
        say_bin = shutil.which("say")
        if not say_bin:
            raise RuntimeError("macOS `say` binary not found")

        tmp_path = out_path.with_suffix(".tmp.m4a")
        cmd = [say_bin]
        if self._zh_voice:
            cmd.extend(["-v", self._zh_voice])
        cmd.extend(["-o", str(tmp_path), "--data-format=aac", text])

        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            _, stderr = await asyncio.wait_for(proc.communicate(), timeout=15.0)
        except asyncio.TimeoutError as exc:
            proc.kill()
            raise RuntimeError("macOS `say` timed out") from exc

        if proc.returncode != 0 or not tmp_path.exists() or tmp_path.stat().st_size < 256:
            # Fallback to AIFF if AAC container encoding fails on unusual voice config.
            if tmp_path.exists():
                tmp_path.unlink(missing_ok=True)
            aiff_tmp = out_path.with_suffix(".tmp.aiff")
            fallback_cmd = [say_bin]
            if self._zh_voice:
                fallback_cmd.extend(["-v", self._zh_voice])
            fallback_cmd.extend(["-o", str(aiff_tmp), text])
            proc2 = await asyncio.create_subprocess_exec(
                *fallback_cmd,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE,
            )
            _, stderr2 = await asyncio.wait_for(proc2.communicate(), timeout=15.0)
            if proc2.returncode != 0 or not aiff_tmp.exists() or aiff_tmp.stat().st_size < 256:
                raise RuntimeError(
                    f"macOS say failed: {stderr.decode(errors='ignore')} / {stderr2.decode(errors='ignore')}"
                )
            aiff_tmp.replace(out_path)
            return

        tmp_path.replace(out_path)

    def list_voices(self) -> list[dict[str, str]]:
        return [{"id": "macos-say", "label": "系统离线语音 (断网可用)", "engine": "macos"}]
