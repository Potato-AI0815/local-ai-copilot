#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title AI改写
# @raycast.mode inline
# @raycast.packageName Local AI Copilot
# @raycast.icon ♻️

TEXT=$(pbpaste)
[ -z "$TEXT" ] && { echo "剪贴板为空"; exit 1; }
RESULT=$(printf '%s' "$TEXT" | $HOME/LocalAI/bin/ai rewrite 2>/dev/null)
if [ -n "$RESULT" ]; then
  printf '%s' "$RESULT" | pbcopy
  echo "✓ 已改写并复制"
else
  echo "✗ 调用失败"
fi
