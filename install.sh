#!/bin/bash
# Local AI Copilot 一键安装器
# 用法: ./install.sh --model /path/to/model.gguf [--llama-server /path/to/llama-server] [--port 8000]
set -e
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
DEST="$HOME/LocalAI"
MODEL=""; SERVER=""; PORT=8000

while [[ $# -gt 0 ]]; do
  case "$1" in
    --model) MODEL="$2"; shift 2 ;;
    --llama-server) SERVER="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    *) echo "未知参数: $1"; exit 1 ;;
  esac
done

# 自动探测 llama-server
if [ -z "$SERVER" ]; then
  SERVER="$(find "$HOME/.local" /opt/homebrew/bin /usr/local/bin -name 'llama-server' -type f 2>/dev/null | head -1)"
fi
[ -x "$SERVER" ] || { echo "✗ 未找到 llama-server，请用 --llama-server 指定"; exit 1; }
[ -n "$MODEL" ] || { echo "✗ 请指定模型: --model /path/to/model.gguf"; exit 1; }
[ -f "$MODEL" ] || { echo "✗ 模型文件不存在: $MODEL"; exit 1; }

echo "==> 1/6 目录结构"
mkdir -p "$DEST"/{bin,prompts,raycast,logs,test_images}
cp -f "$REPO_DIR/bin/ai" "$REPO_DIR/bin/copilot.swift" "$REPO_DIR/bin/ocr.swift" "$REPO_DIR/bin/rebuild.sh" "$DEST/bin/"
cp -f "$REPO_DIR/prompts/"*.md "$DEST/prompts/"
cp -f "$REPO_DIR/raycast/"*.sh "$DEST/raycast/" 2>/dev/null || true
chmod +x "$DEST/bin/ai" "$DEST/bin/rebuild.sh"

echo "==> 2/6 配置文件"
if [ ! -f "$DEST/config.json" ]; then
  sed "s/--port 8000/--port $PORT/" "$REPO_DIR/config.example.json" > /dev/null # 占位
  cp "$REPO_DIR/config.example.json" "$DEST/config.json"
else
  echo "   保留已有 config.json"
fi

echo "==> 3/6 编译 OCR 与浮窗程序 (需要 Xcode Command Line Tools)"
swiftc -O -o "$DEST/bin/ocr" "$DEST/bin/ocr.swift"
swiftc -O -o "$DEST/bin/copilot" "$DEST/bin/copilot.swift"

echo "==> 4/6 代码签名 (可选, 失败不影响功能)"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "copilot-local"; then
  codesign --force --sign copilot-local "$DEST/bin/copilot" && echo "   ✓ 已签名(授权跨重编译有效)"
else
  echo "   跳过。提示: 在钥匙串中创建自签名证书 'copilot-local' 可免重复授权"
fi

echo "==> 5/6 命令行链接"
mkdir -p "$HOME/.local/bin"
ln -sf "$DEST/bin/ai" "$HOME/.local/bin/ai"
ln -sf "$DEST/bin/ocr" "$HOME/.local/bin/ocr"

echo "==> 6/6 LaunchAgents (开机自启+崩溃自愈)"
mkdir -p "$HOME/Library/LaunchAgents"
sed -e "s|__HOME__|$HOME|g" -e "s|__SERVER__|$SERVER|g" \
    -e "s|__MODEL__|$MODEL|g" -e "s|__PORT__|$PORT|g" \
    "$REPO_DIR/launchagents/com.localai.llamaserver.plist.in" > "$HOME/Library/LaunchAgents/com.localai.llamaserver.plist"
sed -e "s|__HOME__|$HOME|g" \
    "$REPO_DIR/launchagents/com.localai.copilot.plist.in" > "$HOME/Library/LaunchAgents/com.localai.copilot.plist"
launchctl unload "$HOME/Library/LaunchAgents/com.localai.llamaserver.plist" 2>/dev/null || true
pkill -f "llama-server.*--port $PORT" 2>/dev/null || true
sleep 1
launchctl load "$HOME/Library/LaunchAgents/com.localai.llamaserver.plist"
sleep 8
launchctl load "$HOME/Library/LaunchAgents/com.localai.copilot.plist"

cat << 'EOF'

==============================
安装完成！最后两步人工授权：
  1. 系统设置 → 隐私与安全性 → 辅助功能 → 添加 ~/LocalAI/bin/copilot
  2. 系统设置 → 隐私与安全性 → 屏幕录制 → 添加 ~/LocalAI/bin/copilot (截图翻译需要)

快捷键:
  Ctrl+Opt+Z 译中文 | Y 译英文 | P 润色 | E 扩写 | S 名词解释 | O 截图翻译
终端: ai menu | ai medtrans | ai explain <词> | ai shot
详细文档见 README.md
==============================
EOF
