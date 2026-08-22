#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title SCI润色
# @raycast.mode inline
# @raycast.packageName Local AI Copilot
# @raycast.icon 🇬🇧
# 复制文本 → 运行 → 润色结果自动回到剪贴板

TEXT=$(pbpaste)
[ -z "$TEXT" ] && { echo "剪贴板为空"; exit 1; }
RESULT=$(printf '%s' "$TEXT" | $HOME/LocalAI/bin/ai scipolish 2>/dev/null)
if [ -n "$RESULT" ]; then
  printf '%s' "$RESULT" | pbcopy
  echo "✓ 已润色并复制"
else
  echo "✗ 调用失败"
fi
