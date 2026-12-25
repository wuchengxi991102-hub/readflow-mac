# ReadFlow for macOS

**专为专注阅读打造的 macOS 原生屏幕叠层跟读器（法式马卡龙菜单栏应用）。**

无需把 PDF 或网页导入额外阅读器——照常使用 **Notability / Microsoft Edge / Obsidian / 任意浏览器与笔记软件**，ReadFlow 直接在原文上方叠加极浅暖黄荧光标记（鼠标完全穿透），配合大模型语音倍速连读、触控板 120Hz 跟屏与左 `Option` 专属快捷键。

---

## 核心特性

- **100% 保留原版排版**：通过 ScreenCaptureKit + macOS 本地 Apple Vision 神经网络引擎离线识字，零额外 OCR 费用。
- **学术排版与符号清洗**：自动处理双栏论文排序、跨行拼接、行内公式/代码碎片粘连，并将常见数学/机器学习符号（如 `5÷2`、`x^2`、希腊字母）转成自然中文朗读。
- **多语音引擎（内置配置面板 + 自动兜底）**：
  - **阿里云百炼**：默认 `qwen-audio-3.1-tts-flash`（支持自由切换模型或手填模型名）
  - **火山引擎豆包**：`seed-tts-2.0` / `seed-tts-1.0`
  - **免费内置**：微软 Edge 神经语音（晓晓、云希等）与 macOS 系统离线语音
- **零卡顿音频队列 & 不抢占录音**：滑动预加载 + 前端原生变速（0.75×–2.5×）；采用非独占 `AVPlayer`，与语音输入法（如闪电说）完全共存。
- **轻量与自动清理**：总占用约 78 MB；每次启动静默清理超过 24 小时或超 30 MB 的音频缓存，无后台定时器。

---

## 快捷键（仅限左 `Option`，不冲突右 `Option` 语音输入）

| 快捷键 | 功能 |
| :--- | :--- |
| **左 `⌥` + 空格** | 播放 / 暂停 |
| **左 `⌥` + `↑` / `↓`** | 加速 / 减速（±0.1×） |
| **左 `⌥` + `←` / `→`** | 上一句 / 下一句 |
| **左 `⌥` + `R`** | 重新框选阅读区 |
| **左 `⌥` + 单击** | 指哪读哪（跨分屏自动切换） |

---

## 一键安装与启动（macOS 14+ / Apple Silicon）

依赖：Xcode Command Line Tools (`swiftc`) + Python 3.12（推荐配合 `uv`）。

```bash
git clone https://github.com/<your-username>/readflow-mac.git
cd readflow-mac
./start.sh
```

运行后会自动完成：
1. 在 `~/Library/Application Support/ReadFlow/` 初始化独立 Python 3.12 运行环境；
2. 编译安装 `/Applications/ReadFlow.app` 并在桌面创建快捷入口；
3. 自动启动菜单栏应用（全程无需保留终端窗口）。

> **首次使用**：在「系统设置 → 隐私与安全性 → 录屏与系统录音」中勾选 `ReadFlow` 并重启一次即可。不需要「辅助功能」权限。

---

## 配置云端语音 API

点击顶部菜单栏 **ReadFlow → ⚙ 偏好设置 → 语音 API**：
- 选择 **阿里百炼** 或 **火山豆包**；
- 粘贴 API Key、选择或输入模型名，点击 **「保存」** 并点 **「试听」** 立即生效；
- 密钥仅保存在本机 `~/Library/Application Support/ReadFlow/tts_config.json`，不会写入源码目录。
