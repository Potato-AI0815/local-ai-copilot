#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title 医学翻译
# @raycast.mode inline
# @raycast.packageName Local AI Copilot
# @raycast.icon 🔬
# 复制英文 → 运行 → 中文译文回到剪贴板

TEXT=$(pbpaste)
[ -z "$TEXT" ] && { echo "剪贴板为空"; exit 1; }
RESULT=$(printf '%s' "$TEXT" | $HOME/LocalAI/bin/ai medtrans 2>/dev/null)
if [ -n "$RESULT" ]; then
  printf '%s' "$RESULT" | pbcopy
  echo "✓ 已翻译并复制"
else
  echo "✗ 调用失败"
fi
