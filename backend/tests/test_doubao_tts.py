"""Unit tests for Volcengine (Doubao) TTS engine parsing and config handling."""

from __future__ import annotations

import base64
import json
from pathlib import Path

import pytest

from backend.tts.doubao_engine import (
    DoubaoTTSEngine,
    parse_v1_json_audio,
    parse_v3_ndjson_audio,
)


def test_parse_v3_ndjson_audio_assembles_chunks() -> None:
    chunk1 = b"ID3" + b"\x00" * 180
    chunk2 = b"\xff\xfb" + b"\x11" * 180
    lines = [
        json.dumps({"code": 0, "message": "", "data": base64.b64encode(chunk1).decode()}),
        "",
        "data: " + json.dumps({"code": 0, "message": "", "data": base64.b64encode(chunk2).decode()}),
        json.dumps({"code": 20000000, "message": "OK", "data": None}),
    ]
    out = parse_v3_ndjson_audio(lines)
    assert out == chunk1 + chunk2


def test_parse_v3_ndjson_error_raises() -> None:
    lines = [json.dumps({"code": 40100001, "message": "unauthorized"})]
    with pytest.raises(RuntimeError, match="40100001"):
        parse_v3_ndjson_audio(lines)


def test_parse_v1_json_audio_success_and_error() -> None:
    raw = b"ID3" + b"\x22" * 300
    out = parse_v1_json_audio({
        "code": 3000,
        "message": "Success",
        "data": base64.b64encode(raw).decode(),
    })
    assert out == raw

    with pytest.raises(RuntimeError, match="3001"):
        parse_v1_json_audio({"code": 3001, "message": "bad voice"})


def test_doubao_engine_unconfigured_by_default(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    for key in (
        "DOUBAO_API_KEY",
        "VOLC_API_KEY",
        "VOLCENGINE_API_KEY",
        "DOUBAO_APP_ID",
        "VOLC_APP_ID",
        "DOUBAO_ACCESS_TOKEN",
        "VOLC_ACCESS_TOKEN",
    ):
        monkeypatch.delenv(key, raising=False)
    import backend.tts.doubao_engine as mod

    monkeypatch.setattr(mod, "_CONFIG_CANDIDATES", (tmp_path / "missing.json",))
    engine = DoubaoTTSEngine()
    assert engine.is_configured() is False
    assert engine.active_mode() is None
    assert engine.list_voices() == []
    assert engine.is_doubao_voice("zh_female_shuangkuai_emo_v2_mars_bigtts") is True
    assert engine.is_doubao_voice("zh-CN-XiaoxiaoNeural") is False


def test_doubao_engine_reads_v3_config_file(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    for key in ("DOUBAO_API_KEY", "VOLC_API_KEY", "VOLCENGINE_API_KEY", "DOUBAO_APP_ID", "DOUBAO_ACCESS_TOKEN"):
        monkeypatch.delenv(key, raising=False)
    cfg_file = tmp_path / "tts_config.json"
    cfg_file.write_text(
        json.dumps({
            "doubao": {
                "api_key": "fake-key-for-unit-test",
                "resource_id": "seed-tts-2.0",
                "default_voice": "zh_female_test_voice",
            }
        }),
        encoding="utf-8",
    )
    import backend.tts.doubao_engine as mod

    monkeypatch.setattr(mod, "_CONFIG_CANDIDATES", (cfg_file,))
    engine = DoubaoTTSEngine()
    assert engine.is_configured() is True
    assert engine.active_mode() == "v3"
    voices = engine.list_voices()
    assert any(v["id"] == "zh_female_test_voice" for v in voices)
    assert engine.is_doubao_voice("zh_female_test_voice") is True
