---
name: local-ai-copilot
description: |
  在 Apple Silicon Mac 上部署默认本地推理的 AI Copilot：Qwen 浮窗快捷键（翻译/润色/扩写/
  名词解释（默认本地、可选单次联网）/截图OCR）、终端 ai 命令、Prompt 库、launchd 服务托管。
  默认由 localhost 提供模型推理。当用户想要搭建本地 AI 助手、快捷键调用本地大模型、
  或提到 local-ai-copilot / LocalAI / 本地copilot 时使用本 skill。
---

# Local AI Copilot

基于 llama.cpp (OpenAI 兼容 API) 的 macOS 本地优先 AI 工作流。本 skill 指导完成从零部署。

## 前置条件

- Apple Silicon Mac（16GB RAM 可跑 7~9B Q6 模型）
- Xcode Command Line Tools（`xcode-select --install`）
- 一个 GGUF 模型文件（如 Qwen3.5-9B-Q6_K.gguf）与 llama-server 二进制
  （未装则 `brew install llama.cpp`，模型从 HuggingFace/ModelScope 下载）

## 安装流程

```bash
git clone https://github.com/Potato-AI0815/local-ai-copilot.git
cd local-ai-copilot
./install.sh --model /path/to/model.gguf [--llama-server /path/to/llama-server] [--port 8000]
```

install.sh 自动完成：目录创建 → 文件分发 → swiftc 编译 OCR 与浮窗程序 → 签名（如有证书）→
命令行链接 → launchd 注册（开机自启+崩溃自愈）。

## 安装后必须人工授权（TCC 无法脚本化）

1. 系统设置 → 隐私与安全性 → **辅助功能** → 添加 `~/LocalAI/bin/copilot`
   （用于模拟 Cmd+C 抓取选中文本）
2. 系统设置 → 隐私与安全性 → **屏幕录制** → 同样添加
   （仅截图翻译 Ctrl+Opt+O 需要）

授权后 `launchctl kickstart -k gui/$UID/com.localai.copilot` 重启生效。

## 快捷键一览（选中文字后按）

| 键 | 功能 | 数据源 |
|---|---|---|
| Ctrl+Opt+Z | 译为中文 | 本地 |
| Ctrl+Opt+Y | 译为英文 | 本地 |
| Ctrl+Opt+P | 通用润色 | 本地 |
| Ctrl+Opt+E | 扩写 | 本地 |
| Ctrl+Opt+S | 名词解释 | 默认本地 explain.md；确认框可选单次联网（Wikipedia/DDG(代理) ∥ PubMed(直连)） |
| Ctrl+Opt+O | 截图翻译 | macOS Vision OCR + Qwen 校对 |

浮窗即时反馈工作状态；结果点「📋 复制并关闭」进剪贴板。

## 终端 CLI

```bash
ai menu                  # 交互菜单
echo "text" | ai medtrans
ai explain <文本>        # 本地解释（explain.md，不联网；支持文件/管道/剪贴板输入）
ai explain-web <名词>    # 显式联网查词（仅单行短词；拒绝文件路径，绝不读取管道/剪贴板）
ai shot [图片]           # 截图OCR翻译
ai ask "问题" --think    # 深度思考模式(有token预算)
```

## 配置 ~/LocalAI/config.json

| 键 | 说明 |
|---|---|
| text_url / text_model | llama-server 地址与模型别名 |
| api_key | llama-server 的 api-key |
| proxy_socks5 | SOCKS5 代理地址，置空 "" 关闭 SOCKS5 代理，仍可直连 |
| max_tokens / think_max_tokens | 输出预算（防失控双保险之一） |
| timeout_sec | 墙钟超时 |
| frequency_penalty | 防复读 |

## 维护要点

- 改 copilot.swift 后运行 `~/LocalAI/bin/rebuild.sh`（编译+签名+重启一条龙）
- 建议自建自签名证书 `copilot-local`（钥匙串→证书助理），使 TCC 授权跨重编译有效；
  若签名报 errSecInternalComponent，需解锁钥匙串分区列表（见 README）
- 日志：`~/LocalAI/logs/copilot.log`（仅记录任务名、长度与模式，不记录选中文本预览与报错原文）、`llamaserver.err`
- 权限失效排查顺序：辅助功能 → 屏幕录制 → 重启服务

## 网络、推理端点与迁移 / Network, endpoints & migration

默认模型端点为 http://127.0.0.1:8000 和 http://127.0.0.1:8001。只在明确选择联网查词时向 Wikipedia、DuckDuckGo 和 PubMed 发送单行短词，最多 50 个字符。远程模型端点会接收推理内容。迁移时核对 config.json，重新编译签名并授予所需权限。

Inference defaults to localhost. Remote endpoints receive model inputs. Explicit web lookup sends a single short term to Wikipedia, DuckDuckGo and PubMed. Migration requires reviewing config.json, rebuilding the app and granting permissions again.

## 设计原则

默认本地推理；模块化（任何 OpenAI 兼容后端可替换）；低资源（16GB 适配）；
不要在联网查词中输入敏感信息。涉及隐私时须先确认模型端点位于本机。
