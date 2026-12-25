"""Macaron-styled local web UI for configuring Aliyun Bailian CosyVoice & Doubao TTS API keys."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from fastapi import APIRouter, HTTPException
from fastapi.responses import FileResponse, HTMLResponse
from pydantic import BaseModel, Field

from backend.api.tts import synthesize_speech
from backend.models import TTSRequest
from backend.tts.cosyvoice_engine import (
    DEFAULT_ALIYUN_MODEL,
    DEFAULT_ALIYUN_VOICES,
    CosyVoiceTTSEngine,
    _load_aliyun_config,
)
from backend.tts.doubao_engine import DEFAULT_DOUBAO_VOICES, DoubaoTTSEngine, _load_doubao_config

router = APIRouter(tags=["settings"])

_APP_SUPPORT_CONFIG = (
    Path.home() / "Library" / "Application Support" / "ReadFlow" / "tts_config.json"
)
_doubao = DoubaoTTSEngine()
_aliyun = CosyVoiceTTSEngine()


def _mask_secret(secret: str) -> str:
    s = secret.strip()
    if not s:
        return ""
    if len(s) <= 8:
        return "*" * len(s)
    return f"{s[:4]}••••{s[-4:]}"


def _read_raw_config_file() -> dict[str, Any]:
    if _APP_SUPPORT_CONFIG.is_file():
        try:
            raw = json.loads(_APP_SUPPORT_CONFIG.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                return raw
        except Exception:
            pass
    return {}


class VoiceEntry(BaseModel):
    id: str
    label: str


class TTSConfigUpdate(BaseModel):
    provider: str = "doubao"  # "aliyun" | "doubao"
    mode: str = "v3"  # Doubao: "v3" | "v1"
    api_key: str = ""
    app_id: str = ""
    access_token: str = ""
    resource_id: str = "seed-tts-2.0"
    cluster: str = "volcano_tts"
    default_voice: str = "zh_female_shuangkuai_emo_v2_mars_bigtts"
    custom_voices: list[VoiceEntry] = Field(default_factory=list)
    # Aliyun Bailian fields
    aliyun_api_key: str = ""
    aliyun_model: str = DEFAULT_ALIYUN_MODEL
    aliyun_default_voice: str = DEFAULT_ALIYUN_VOICES[0]["id"]
    clear_keys: bool = False


@router.get("/api/tts/config")
async def get_tts_config() -> dict[str, Any]:
    d_cfg = _load_doubao_config()
    a_cfg = _load_aliyun_config()
    return {
        "configured": _doubao.is_configured(),
        "aliyun_configured": _aliyun.is_configured(),
        "active_mode": _doubao.active_mode() or "v3",
        "has_api_key": bool(d_cfg["api_key"]),
        "api_key_masked": _mask_secret(d_cfg["api_key"]),
        "app_id": d_cfg["app_id"],
        "has_access_token": bool(d_cfg["access_token"]),
        "access_token_masked": _mask_secret(d_cfg["access_token"]),
        "resource_id": d_cfg["resource_id"],
        "cluster": d_cfg["cluster"],
        "default_voice": d_cfg["default_voice"] or DEFAULT_DOUBAO_VOICES[0]["id"],
        "custom_voices": d_cfg["custom_voices"] or [
            {"id": v["id"], "label": v["label"]} for v in DEFAULT_DOUBAO_VOICES
        ],
        "has_aliyun_api_key": bool(a_cfg["api_key"]),
        "aliyun_api_key_masked": _mask_secret(a_cfg["api_key"]),
        "aliyun_model": a_cfg["model"],
        "aliyun_default_voice": a_cfg["default_voice"],
        "config_path": str(_APP_SUPPORT_CONFIG),
    }


@router.post("/api/tts/config")
async def save_tts_config(body: TTSConfigUpdate) -> dict[str, Any]:
    raw = _read_raw_config_file()

    if body.provider == "aliyun":
        existing_a = _load_aliyun_config()
        if body.clear_keys:
            new_key = ""
        else:
            incoming = (body.aliyun_api_key or body.api_key).strip()
            new_key = incoming if incoming else existing_a["api_key"]
        raw["aliyun"] = {
            "api_key": new_key,
            "model": body.aliyun_model.strip() or existing_a["model"] or DEFAULT_ALIYUN_MODEL,
            "default_voice": body.aliyun_default_voice.strip() or existing_a["default_voice"],
        }
    else:
        existing_d = _load_doubao_config()
        if body.clear_keys:
            new_api_key = ""
            new_app_id = ""
            new_token = ""
        else:
            new_api_key = body.api_key.strip() if body.api_key.strip() else existing_d["api_key"]
            new_app_id = body.app_id.strip() if body.app_id.strip() else existing_d["app_id"]
            new_token = (
                body.access_token.strip()
                if body.access_token.strip()
                else existing_d["access_token"]
            )
            if body.mode == "v1" and new_app_id and new_token and not body.api_key.strip():
                new_api_key = ""

        custom_list = [
            {"id": v.id.strip(), "label": v.label.strip() or v.id.strip()}
            for v in body.custom_voices
            if v.id.strip()
        ]
        if not custom_list:
            custom_list = [{"id": v["id"], "label": v["label"]} for v in DEFAULT_DOUBAO_VOICES]

        raw["doubao"] = {
            "api_version": body.mode if body.mode in ("v1", "v3") else "v3",
            "api_key": new_api_key,
            "app_id": new_app_id,
            "access_token": new_token,
            "resource_id": body.resource_id.strip() or "seed-tts-2.0",
            "cluster": body.cluster.strip() or "volcano_tts",
            "default_voice": body.default_voice.strip() or custom_list[0]["id"],
            "custom_voices": custom_list,
        }

    _APP_SUPPORT_CONFIG.parent.mkdir(parents=True, exist_ok=True)
    _APP_SUPPORT_CONFIG.write_text(
        json.dumps(raw, ensure_ascii=False, indent=2),
        encoding="utf-8",
    )

    return {
        "ok": True,
        "provider": body.provider,
        "configured": _doubao.is_configured(),
        "aliyun_configured": _aliyun.is_configured(),
        "active_mode": _doubao.active_mode(),
        "voices": _aliyun.list_voices() + _doubao.list_voices(),
    }


@router.post("/api/tts/preview")
async def preview_tts(req: TTSRequest) -> FileResponse:
    res = await synthesize_speech(req)
    p = Path(res.audio_path)
    if not p.is_file():
        raise HTTPException(status_code=500, detail="Generated audio file missing")
    media_type = "audio/mpeg" if p.suffix.lower() == ".mp3" else "audio/mp4"
    return FileResponse(
        path=str(p),
        media_type=media_type,
        headers={"X-ReadFlow-Engine": res.engine_used, "X-ReadFlow-Cached": str(res.cached)},
    )


_SETTINGS_HTML = """<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>ReadFlow · 语音 API 配置</title>
<style>
  :root {
    --bg: #F4F1F8;
    --card: #FDFBF8;
    --rim: rgba(210, 194, 218, 0.55);
    --track: #F3F0F7;
    --ink: #36323F;
    --muted: #797386;
    --sakura-1: #FCD5DF;
    --sakura-2: #F7BAC9;
    --sakura-ink: #692438;
    --mint-1: #D2F4E6;
    --mint-2: #B7E9D5;
    --mint-ink: #1B5743;
    --taro: #E2D8FC;
    --taro-ink: #452E78;
    --sky-1: #DCEFFD;
    --sky-ink: #244B73;
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    min-height: 100vh;
    background: radial-gradient(circle at top right, #FCE9F1 0%, var(--bg) 52%, #EAF4FC 100%);
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
    color: var(--ink);
    display: flex;
    justify-content: center;
    padding: 36px 16px;
  }
  .card {
    width: 100%;
    max-width: 560px;
    background: var(--card);
    border: 1px solid var(--rim);
    border-radius: 20px;
    padding: 24px 26px 26px;
    box-shadow: 0 18px 48px rgba(72, 52, 92, 0.10);
  }
  .header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    margin-bottom: 14px;
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 10px;
    font-size: 19px;
    font-weight: 700;
  }
  .dot {
    width: 10px;
    height: 10px;
    border-radius: 50%;
    background: #F18BA7;
  }
  .pill {
    font-size: 12px;
    font-weight: 600;
    padding: 4px 10px;
    border-radius: 999px;
    background: var(--track);
    color: var(--muted);
  }
  .pill.ok { background: var(--mint-1); color: var(--mint-ink); }
  .subtitle {
    font-size: 13px;
    color: var(--muted);
    line-height: 1.55;
    margin: 0 0 16px;
  }
  .seg {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 4px;
    background: var(--track);
    padding: 4px;
    border-radius: 12px;
    margin-bottom: 16px;
  }
  .seg button {
    border: none;
    background: transparent;
    padding: 9px 10px;
    border-radius: 9px;
    font-size: 13px;
    font-weight: 600;
    color: var(--muted);
    cursor: pointer;
    transition: all 0.15s ease;
  }
  .seg button.active {
    background: var(--taro);
    color: var(--taro-ink);
  }
  .field { margin-bottom: 13px; }
  .field label {
    display: flex;
    justify-content: space-between;
    font-size: 12.5px;
    font-weight: 600;
    color: var(--muted);
    margin-bottom: 6px;
  }
  .field label span.hint { font-weight: 400; font-size: 11.5px; }
  input[type="text"], input[type="password"], select {
    width: 100%;
    padding: 10px 12px;
    border-radius: 11px;
    border: 1px solid rgba(185, 173, 202, 0.55);
    background: #FFFFFF;
    color: var(--ink);
    font-size: 13.5px;
    outline: none;
  }
  input:focus, select:focus {
    border-color: #B49CEB;
    box-shadow: 0 0 0 3px rgba(226, 216, 252, 0.55);
  }
  .actions {
    display: flex;
    gap: 10px;
    margin-top: 16px;
    flex-wrap: wrap;
  }
  .btn {
    border: none;
    border-radius: 12px;
    padding: 10px 16px;
    font-size: 13.5px;
    font-weight: 700;
    cursor: pointer;
    transition: transform 0.08s ease;
  }
  .btn:active { transform: scale(0.98); }
  .btn-primary {
    flex: 1;
    background: linear-gradient(180deg, var(--sakura-1), var(--sakura-2));
    color: var(--sakura-ink);
  }
  .btn-test {
    background: linear-gradient(180deg, var(--mint-1), var(--mint-2));
    color: var(--mint-ink);
  }
  .btn-ghost {
    background: var(--track);
    color: var(--muted);
  }
  .msg {
    margin-top: 14px;
    padding: 10px 12px;
    border-radius: 11px;
    font-size: 13px;
    line-height: 1.5;
    display: none;
  }
  .msg.ok { display: block; background: var(--mint-1); color: var(--mint-ink); }
  .msg.err { display: block; background: #FFE6EC; color: var(--sakura-ink); }
  audio {
    width: 100%;
    margin-top: 12px;
    display: none;
  }
  .hidden { display: none; }
</style>
</head>
<body>
  <div class="card">
    <div class="header">
      <div class="brand"><span class="dot"></span>ReadFlow 语音 API 配置</div>
      <span id="statusPill" class="pill">检查中...</span>
    </div>
    <p class="subtitle">
      支持 <b>阿里云百炼 CosyVoice</b>（¥1/万字符，性价比最高）与 <b>火山引擎豆包语音</b>，保存后立即生效，无需重启 App。
    </p>

    <div class="seg">
      <button id="tabAliyun" class="active" type="button">阿里云百炼 CosyVoice（推荐）</button>
      <button id="tabDoubao" type="button">火山引擎 豆包语音</button>
    </div>

    <div id="aliyunPanel">
      <div class="field">
        <label><span>DashScope API Key</span><span id="aliyunMask" class="hint">以 sk- 开头</span></label>
        <input id="aliyunKey" type="password" placeholder="粘贴阿里云百炼 API Key (sk-...)" autocomplete="off" />
      </div>
      <div class="field">
        <label><span>模型版本</span><span class="hint">3.1 系列享 100 万免费额度</span></label>
        <select id="aliyunModel">
          <option value="qwen-audio-3.1-tts-flash">qwen-audio-3.1-tts-flash（100 万免费额度，推荐）</option>
          <option value="qwen-audio-3.1-tts-next">qwen-audio-3.1-tts-next（100 万免费额度）</option>
          <option value="cosyvoice-v3-flash">cosyvoice-v3-flash（按量付费 ¥1/万字符）</option>
        </select>
      </div>
      <div class="field">
        <label><span>默认音色</span></label>
        <select id="aliyunVoice">
          <option value="longxiaochun_v3.1">阿里·龙小淳 3.1（知性女声）</option>
          <option value="longanyang_v3.1">阿里·龙安洋 3.1（阳光男声）</option>
          <option value="longxiaoxia_v3.1">阿里·龙小夏 3.1（沉稳女声）</option>
          <option value="longanhuan_v3.1">阿里·龙安欢 3.1（元气女声）</option>
        </select>
      </div>
    </div>

    <div id="doubaoPanel" class="hidden">
      <div class="field">
        <label><span>豆包 V3 API Key（X-Api-Key）</span><span id="doubaoMask" class="hint"></span></label>
        <input id="doubaoKey" type="password" placeholder="粘贴火山引擎 X-Api-Key" autocomplete="off" />
      </div>
      <div class="field">
        <label><span>默认音色 ID</span></label>
        <input id="doubaoVoice" type="text" value="zh_female_shuangkuai_emo_v2_mars_bigtts" />
      </div>
    </div>

    <div class="actions">
      <button id="saveBtn" class="btn btn-primary" type="button">保存配置</button>
      <button id="testBtn" class="btn btn-test" type="button">试听测试</button>
      <button id="clearBtn" class="btn btn-ghost" type="button">清空当前密钥</button>
    </div>

    <div id="msgBox" class="msg"></div>
    <audio id="player" controls></audio>
  </div>

<script>
let provider = "aliyun";

const tabAliyun = document.getElementById("tabAliyun");
const tabDoubao = document.getElementById("tabDoubao");
const aliyunPanel = document.getElementById("aliyunPanel");
const doubaoPanel = document.getElementById("doubaoPanel");
const statusPill = document.getElementById("statusPill");
const msgBox = document.getElementById("msgBox");
const player = document.getElementById("player");

function setProvider(p) {
  provider = p;
  tabAliyun.classList.toggle("active", p === "aliyun");
  tabDoubao.classList.toggle("active", p === "doubao");
  aliyunPanel.classList.toggle("hidden", p !== "aliyun");
  doubaoPanel.classList.toggle("hidden", p !== "doubao");
}
tabAliyun.onclick = () => setProvider("aliyun");
tabDoubao.onclick = () => setProvider("doubao");

function showMsg(text, isErr = false) {
  msgBox.textContent = text;
  msgBox.className = "msg " + (isErr ? "err" : "ok");
}

async function loadConfig() {
  try {
    const res = await fetch("/api/tts/config");
    const d = await res.json();
    const tags = [];
    if (d.aliyun_configured) tags.push("阿里百炼已配置");
    if (d.configured) tags.push("豆包已配置");
    if (tags.length) {
      statusPill.textContent = tags.join(" · ");
      statusPill.className = "pill ok";
    } else {
      statusPill.textContent = "未配置（默认微软）";
      statusPill.className = "pill";
    }
    if (d.has_aliyun_api_key) {
      document.getElementById("aliyunMask").textContent = "已保存：" + d.aliyun_api_key_masked;
      document.getElementById("aliyunKey").placeholder = "留空保持现有 Key，或粘贴新 Key 覆盖";
    }
    if (d.aliyun_model) document.getElementById("aliyunModel").value = d.aliyun_model;
    if (d.aliyun_default_voice) document.getElementById("aliyunVoice").value = d.aliyun_default_voice;
    if (d.has_api_key) {
      document.getElementById("doubaoMask").textContent = "已保存：" + d.api_key_masked;
      document.getElementById("doubaoKey").placeholder = "留空保持现有 Key，或粘贴新 Key 覆盖";
    }
    if (d.default_voice) document.getElementById("doubaoVoice").value = d.default_voice;
  } catch (e) {
    showMsg("无法读取本地配置：" + e, true);
  }
}

document.getElementById("saveBtn").onclick = async () => {
  const payload = provider === "aliyun"
    ? {
        provider: "aliyun",
        aliyun_api_key: document.getElementById("aliyunKey").value.trim(),
        aliyun_model: document.getElementById("aliyunModel").value,
        aliyun_default_voice: document.getElementById("aliyunVoice").value,
      }
    : {
        provider: "doubao",
        mode: "v3",
        api_key: document.getElementById("doubaoKey").value.trim(),
        default_voice: document.getElementById("doubaoVoice").value.trim(),
      };
  try {
    const res = await fetch("/api/tts/config", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify(payload),
    });
    const d = await res.json();
    if (!res.ok) throw new Error(d.detail || "保存失败");
    document.getElementById("aliyunKey").value = "";
    document.getElementById("doubaoKey").value = "";
    await loadConfig();
    showMsg("保存成功！点一下菜单栏 ReadFlow 卡片即可在音色下拉框中选用。");
  } catch (e) {
    showMsg("保存失败：" + e.message, true);
  }
};

document.getElementById("clearBtn").onclick = async () => {
  try {
    await fetch("/api/tts/config", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({ provider, clear_keys: true }),
    });
    await loadConfig();
    showMsg("已清空当前平台密钥。");
  } catch (e) {
    showMsg("清空失败：" + e.message, true);
  }
};

document.getElementById("testBtn").onclick = async () => {
  const voice = provider === "aliyun"
    ? document.getElementById("aliyunVoice").value
    : document.getElementById("doubaoVoice").value.trim();
  showMsg("正在合成试听音频...");
  try {
    const res = await fetch("/api/tts/preview", {
      method: "POST",
      headers: {"Content-Type": "application/json"},
      body: JSON.stringify({
        text: "你好，这是 ReadFlow 语音测试。5 除以 2 等于 2.5，中英混排和数学符号都能流畅朗读。",
        voice,
      }),
    });
    if (!res.ok) throw new Error("HTTP " + res.status);
    const engine = res.headers.get("X-ReadFlow-Engine") || "unknown";
    const blob = await res.blob();
    player.src = URL.createObjectURL(blob);
    player.style.display = "block";
    player.play().catch(() => {});
    if (engine === "aliyun-cosyvoice") {
      showMsg("试听成功！当前引擎：阿里云百炼 CosyVoice ✓");
    } else if (engine === "doubao") {
      showMsg("试听成功！当前引擎：火山引擎豆包语音 ✓");
    } else {
      showMsg("当前已自动回退到 " + engine + "（请检查 API Key 是否有效及百炼是否已开通服务）", true);
    }
  } catch (e) {
    showMsg("试听失败：" + e.message, true);
  }
};

loadConfig();
</script>
</body>
</html>
"""


@router.get("/settings", response_class=HTMLResponse)
async def settings_page() -> HTMLResponse:
    return HTMLResponse(content=_SETTINGS_HTML)
