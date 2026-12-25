# ReadFlow for macOS

> **不导入文件、不改原版排版、不遮挡屏幕的 macOS 原生跟读器。**
> 专为深度阅读、学术论文/技术教程跟读及防走神（ADHD 友好）场景设计。

照常使用 **Notability / Microsoft Edge / Safari / Obsidian / PDF 阅读器** 分屏看资料，ReadFlow 直接在原文上方叠加一层极浅暖黄荧光标记（鼠标完全穿透），配合大模型语音倍速连读、触控板 120Hz 跟屏与左 `Option` 专属快捷键，让视觉与听觉实时同步。

---

## 核心特性

- **100% 保留原版视觉**：不把 PDF 转成 Markdown，也不需要把文档导入第三方阅读器；直接识别屏幕画面并在原文字上方高亮。
- **本地离线 OCR（零识字费用）**：使用 Apple ScreenCaptureKit + Apple Vision 神经网络引擎（ANE）本地识字，不消耗任何云端 OCR 额度。
- **学术排版与公式清洗**：
  - 自动识别双栏论文阅读顺序，跳过页眉、页脚与参考文献编号；
  - 修复网页/PDF 跨行断句、行内代码与公式碎片粘连；
  - 将常见数学与机器学习符号（如 `5÷2`、`x^2`、`α/β/θ`、`!=`）转为自然中文朗读。
- **多语音引擎（App 内可视化配置 + 自动兜底）**：
  - **阿里云百炼（推荐）**：默认 `qwen-audio-3.1-tts-flash`（新用户实名通常享 100 万免费额度），支持 App 内一键切换 `3.1-next` / `cosyvoice-v3-flash` 或手填任意模型名；
  - **火山引擎豆包**：支持 `seed-tts-2.0` / `seed-tts-1.0`；
  - **内置免费方案**：微软 Edge 神经语音（晓晓、云希等）+ macOS 系统离线语音，云端异常或断网时自动回退不断流。
- **丝滑听读体验**：
  - 滑动预加载队列 + 前端原生变速（`0.75×` – `2.5×`，变速不重新请求 API）；
  - 非独占 `AVPlayer` 音频输出，暂停/停止立即释放音频通道，与语音输入法（如**闪电说**）完全共存；
  - 仅监听**物理左 `Option`** 快捷键，绝不干扰右 `Option`。
- **轻量与自动清理**：总磁盘占用约 78 MB；待机 CPU 几乎 0%；每次启动时静默清理超过 24 小时或超 30 MB 的本地音频缓存，无后台定时轮询。

---

## 一、安装与启动

### 环境要求
- macOS 14.0+（推荐 Apple Silicon）
- Xcode Command Line Tools（提供 `swiftc`）
- Python 3.12（推荐已安装 [`uv`](https://docs.astral.sh/uv/)）

### 一键构建与运行

```bash
git clone https://github.com/wuchengxi991102-hub/readflow-mac.git
cd readflow-mac
./start.sh
```

脚本会自动完成：
1. 在 `~/Library/Application Support/ReadFlow/` 创建独立 Python 3.12 运行环境并同步后端；
2. 生成法式马卡龙应用图标并编译安装 `/Applications/ReadFlow.app`；
3. 在桌面创建 `ReadFlow.app` 快捷入口并自动启动（**全程无需开着终端窗口**）。

> **日常打开方式**：以后直接双击桌面 `ReadFlow.app` 或通过 Spotlight 搜索 `ReadFlow` 启动即可。

### 首次权限设置（仅需 1 次）
1. 打开 **系统设置 → 隐私与安全性 → 录屏与系统录音**；
2. 勾选或点击 `+` 添加 `/Applications/ReadFlow.app`；
3. 退出并重新打开一次 ReadFlow。

> ReadFlow **不需要**「辅助功能」权限，也不会自动抢占鼠标翻页。

---

## 二、使用说明

### 1. 基础操作流程
1. **框选阅读区**：点击顶部菜单栏 ReadFlow 图标 → 点击 **「框选」**，在 Notability 或浏览器正文区域拖出一个框，松手立刻开始连续朗读。
2. **播停与切句**：点卡片里的 **播放 / 暂停 / 上一句 / 下一句**，或**右键点击顶部菜单栏图标** 1 秒快速播停。
3. **滚屏跟读**：
   - 触控板在当前句附近微调滚动不会打断朗读，黄色荧光条会实时跟随文字移动；
   - 读完本屏后手动翻到下一页，再点播放或 `左⌥ + 单击` 任意句子即可继续。
4. **随时微调**：点卡片右上角 **⚙ 滑块图标** 展开偏好设置，可调 **荧光浓度、朗读音色、仅读中文、短句高亮、微调选区**。

### 2. 全局快捷键（仅限物理左 `Option`）

| 快捷键 | 功能 | 说明 |
| :--- | :--- | :--- |
| **左 `⌥` + 空格** | 播放 / 暂停 | 随时暂停，释放录音通道 |
| **左 `⌥` + `↑` / `↓`** | 加速 / 减速 | 每次 ±0.1×（范围 0.75× – 2.5×） |
| **左 `⌥` + `←` / `→`** | 上一句 / 下一句 | 快速回听或跳过 |
| **左 `⌥` + `R`** | 重新框选阅读区 | 随时重划阅读范围 |
| **左 `⌥` + 单击** | 指哪读哪 | 点击屏幕任意句子起读；点在另一侧分屏会自动切换阅读区 |

> 物理右 `Option` 不会被拦截，可放心留给「闪电说」等语音输入工具。

---

## 三、配置云端语音 API（阿里云百炼 / 火山豆包）

点击顶部菜单栏 **ReadFlow → ⚙ 偏好设置 → 语音 API**（或浏览器访问本地配置页 `http://127.0.0.1:18765/settings`）：

### 阿里云百炼（推荐，性价比最高）
1. 前往 [阿里云百炼控制台](https://bailian.console.aliyun.com/) 完成实名认证并创建 `API-KEY`（以 `sk-` 开头）；
2. 在 ReadFlow 卡片选择 **「阿里百炼」** → 点 **「粘贴」** → 确认模型为 **`qwen-audio-3.1-tts-flash`**（或 `qwen-audio-3.1-tts-next`）→ 点 **「保存」** → 点 **「试听」** 验证；
3. **防扣费建议**：在百炼控制台「费用用量 → 免费额度」页面找到对应模型，打开右侧 **「用完即停」** 开关，免费额度用尽后会自动停止而不会产生额外费用（ReadFlow 会自动回退到免费微软语音）。

### 火山引擎豆包
1. 前往 [火山引擎豆包语音控制台](https://console.volcengine.com/speech/app) 开通语音合成 2.0 并获取 `API Key`；
2. 在 ReadFlow 卡片选择 **「火山豆包」** → 粘贴 Key → 确认 `seed-tts-2.0` → 点 **「保存」** 与 **「试听」**。

> **安全说明**：你的 API Key 仅保存在本机 `~/Library/Application Support/ReadFlow/tts_config.json`，不会写入源码目录或上传至任何第三方服务器。

---

## 四、目录结构与本地数据说明

| 路径 | 用途 | 约占空间 |
| :--- | :--- | :--- |
| `/Applications/ReadFlow.app` | 原生 macOS 应用本体 | ~2.4 MB |
| `~/Library/Application Support/ReadFlow/` | 运行时 Python 环境（`.venv`）、后端代码、配置文件（`tts_config.json`）、音频缓存（`.cache`） | ~75 MB |
| `./`（本仓库） | 完整前后端源码与构建脚本（`backend/` + `macos-overlay/` + `start.sh`） | ~400 KB |

> **清理软件提醒**：使用柠檬清理等工具时，请勿删除 `~/Library/Application Support/ReadFlow/`，否则会导致后端无法启动或配置丢失。音频缓存会自动限制在 30 MB / 24 小时以内，无需手动清理。

---

## 五、常见问题排查（FAQ）

<details>
<summary><b>1. 框选后一直提示「当前区域未发现文字」</b></summary>

macOS 在录屏权限未生效或过期时，会静默屏蔽应用窗口只返回纯桌面壁纸，导致 OCR 识别到 0 行字。
- **解决**：打开「系统设置 → 隐私与安全性 → 录屏与系统录音」，选中 `ReadFlow`，点左下角 **`-` 彻底删除旧记录**，再点 **`+` 重新添加 `/Applications/ReadFlow.app`**，退出并重开 App。
</details>

<details>
<summary><b>2. 为什么重新编译后不用反复重新授权？</b></summary>

`start.sh` 会优先查找你本机登录钥匙串中名为 `ReadFlow Local Signer` 的代码签名证书进行签名（锁定证书指纹而非每次变化的二进制哈希）。如果你希望在其他 Mac 上也享受“改代码不丢权限”，只需在钥匙串中创建一个同名的自签名代码签名证书即可。
</details>

<details>
<summary><b>3. 声音突然变回微软「晓晓」或系统离线语音</b></summary>

说明当前云端语音触发了自动兜底，常见原因：
- 阿里云/豆包免费额度已用完（开启了用完即停）→ 切换另一个免费模型或微软晓晓；
- 当前断网或代理拦截了云端接口 → 检查网络后点卡片「试听」验证。
</details>

<details>
<summary><b>4. 左 Option 快捷键没有反应</b></summary>

- 确认按下的是键盘**左侧** `Option`（右侧故意忽略）；
- 确认没有其他常驻软件占用了 `Option + 空格`。
</details>

<details>
<summary><b>5. 提示「服务异常 / 启动超时」</b></summary>

通常是 `~/Library/Application Support/ReadFlow/` 里的运行环境被误删。在仓库目录重新执行一次 `./start.sh` 即可自动重建环境并恢复。
</details>

---

## 开发与扩展

- **运行后端单元测试**：
  ```bash
  PYTHONPATH=. "$HOME/Library/Application Support/ReadFlow/.venv/bin/python" -m pytest backend/tests/ -v
  ```
- **扩展新 TTS 引擎**：继承 `backend/tts/base.py` 中的 `BaseTTSEngine` 并在 `backend/api/tts.py` 注册即可。
- **仅重新编译应用**：
  ```bash
  ./start.sh --build-only
  ```
