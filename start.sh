#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"

cd "$(dirname "$0")"
ROOT_DIR="$(pwd)"
APP_SUPPORT="$HOME/Library/Application Support/ReadFlow"
mkdir -p .build "$APP_SUPPORT/.cache/audio"

BUILD_ONLY=0
FORCE_BUILD=0
for arg in "$@"; do
  case "$arg" in
    --build-only) BUILD_ONLY=1 ;;
    --force-build) FORCE_BUILD=1 ;;
  esac
done

echo "[ReadFlow] 同步运行时后端至 $APP_SUPPORT ..."
rsync -a --delete --exclude '__pycache__' --exclude 'tests' backend/ "$APP_SUPPORT/backend/"

# Migrate existing settings & cached audio once so user keeps their Reading Zone & voice.
if [ ! -f "$APP_SUPPORT/.cache/settings.json" ] && [ -f "$ROOT_DIR/.cache/settings.json" ]; then
  cp "$ROOT_DIR/.cache/settings.json" "$APP_SUPPORT/.cache/settings.json"
  python3 - "$APP_SUPPORT/.cache/settings.json" << 'EOF' || true
import json, sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as f:
    d = json.load(f)
d["autoScrollAtBottom"] = False
with open(p, "w", encoding="utf-8") as f:
    json.dump(d, f, ensure_ascii=False, indent=2)
EOF
fi
if [ -d "$ROOT_DIR/.cache/audio" ] && [ -z "$(ls -A "$APP_SUPPORT/.cache/audio" 2>/dev/null || true)" ]; then
  cp -a "$ROOT_DIR/.cache/audio/." "$APP_SUPPORT/.cache/audio/" 2>/dev/null || true
fi

echo "[ReadFlow] 检查运行时 Python 3.12 环境..."
if [ ! -x "$APP_SUPPORT/.venv/bin/python" ]; then
  if command -v uv >/dev/null 2>&1; then
    uv venv "$APP_SUPPORT/.venv" --python 3.12
  elif command -v python3.12 >/dev/null 2>&1; then
    python3.12 -m venv "$APP_SUPPORT/.venv"
  else
    echo "[ReadFlow] 错误：未找到 uv 或 python3.12。"
    exit 1
  fi
fi

REQ_HASH_FILE="$APP_SUPPORT/.cache/.requirements.sha256"
CUR_REQ_HASH="$(shasum -a 256 backend/requirements.txt | awk '{print $1}')"
OLD_REQ_HASH="$(cat "$REQ_HASH_FILE" 2>/dev/null || true)"
if [ "$CUR_REQ_HASH" != "$OLD_REQ_HASH" ]; then
  echo "[ReadFlow] 安装/更新运行时后端依赖..."
  if command -v uv >/dev/null 2>&1; then
    uv pip install --python "$APP_SUPPORT/.venv/bin/python" -r backend/requirements.txt
  else
    "$APP_SUPPORT/.venv/bin/pip" install -r backend/requirements.txt
  fi
  echo "$CUR_REQ_HASH" > "$REQ_HASH_FILE"
fi

APP_DIR="/Applications/ReadFlow.app"
APP_MACOS_DIR="$APP_DIR/Contents/MacOS"
APP_RES_DIR="$APP_DIR/Contents/Resources"
APP_BIN="$APP_MACOS_DIR/ReadFlow"
APP_PLIST="$APP_DIR/Contents/Info.plist"

NEED_BUILD="$FORCE_BUILD"
if [ ! -x "$APP_BIN" ] || [ ! -f "$APP_PLIST" ] || [ ! -f "$APP_RES_DIR/AppIcon.icns" ]; then
  NEED_BUILD=1
else
  if find macos-overlay -type f \( -name '*.swift' -o -name 'Info.plist' \) -newer "$APP_BIN" | grep -q .; then
    NEED_BUILD=1
  fi
fi

if [ "$NEED_BUILD" -eq 1 ]; then
  echo "[ReadFlow] 生成马卡龙专属应用图标..."
  swift macos-overlay/scripts/make_icon.swift .build/AppIcon.icns

  echo "[ReadFlow] 编译独立原生应用 $APP_DIR ..."
  rm -rf "$APP_DIR"
  mkdir -p "$APP_MACOS_DIR" "$APP_RES_DIR"
  cp macos-overlay/Info.plist "$APP_PLIST"
  cp .build/AppIcon.icns "$APP_RES_DIR/AppIcon.icns"

  swiftc -O -swift-version 5 -parse-as-library \
    macos-overlay/Sources/*.swift \
    -o "$APP_BIN" \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework Vision \
    -framework ScreenCaptureKit \
    -framework AVFoundation \
    -framework CoreMedia \
    -framework CoreGraphics \
    -framework ApplicationServices \
    -framework Carbon

  xattr -cr "$APP_DIR"
  SIGN_ID="-"
  if security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | grep -q "ReadFlow Local Signer"; then
    SIGN_ID="ReadFlow Local Signer"
    echo "[ReadFlow] 使用永久本地证书签名 ($SIGN_ID)，后续更新不再丢失权限..."
  fi
  codesign --force --deep --sign "$SIGN_ID" -i com.readflow.mac.app "$APP_DIR"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" || true
else
  echo "[ReadFlow] 代码未变更，跳过重编译以保留 macOS 权限签名。"
fi

echo "[ReadFlow] 创建桌面应用快捷入口 ($HOME/Desktop/ReadFlow.app)..."
rm -f "$HOME/Desktop/ReadFlow" "$HOME/Desktop/ReadFlow.app"
ln -sfn "$APP_DIR" "$HOME/Desktop/ReadFlow.app"
echo "Desktop symlink created: $HOME/Desktop/ReadFlow.app"

if [ "$BUILD_ONLY" -eq 1 ]; then
  echo "[ReadFlow] 编译与安装完成（--build-only）。"
  exit 0
fi

# Clean up any old ReadFlow v1/v2 processes (never touch unrelated services).
pkill -f "ReadFlowOverlay.app/Contents/MacOS/ReadFlowOverlay" 2>/dev/null || true
pkill -f "/Applications/ReadFlow.app/Contents/MacOS/ReadFlow" 2>/dev/null || true
pkill -f "$ROOT_DIR/.venv/bin/uvicorn" 2>/dev/null || true
pkill -f "Application Support/ReadFlow/.venv/bin/python -m uvicorn" 2>/dev/null || true
sleep 0.4

echo "[ReadFlow] 启动原生应用..."
open "$APP_DIR"
