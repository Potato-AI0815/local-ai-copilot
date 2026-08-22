#!/bin/bash
# 重新编译并签名 copilot（稳定签名 = 授权永久有效）
set -e
cd "$(dirname "$0")"
swiftc -O -o $HOME/LocalAI/bin/copilot copilot.swift
codesign --force --sign copilot-local $HOME/LocalAI/bin/copilot
launchctl kickstart -k gui/$UID/com.localai.copilot
echo "✓ 已重新编译、签名并重启"
