# Local AI Copilot

[中文](#中文) | [English](#english)

<a name="中文"></a>
## 中文

在 Apple Silicon Mac 上 DIY 一个默认本地推理的系统级 AI 助手。

选中文字后按快捷键，可以翻译、润色、扩写或解释。截图翻译使用 macOS 的文字识别功能。模型默认在本机运行。联网查词会向外部服务发送查询词，请勿选择隐私信息。

### 功能

| 快捷键 | 功能 | 说明 |
|---|---|---|
| `Ctrl+Opt+Z` | 译为中文 | 中英混排自动统一为中文 |
| `Ctrl+Opt+Y` | 译为英文 | |
| `Ctrl+Opt+P` | 通用润色 | 邮件/论文/商务自适应 |
| `Ctrl+Opt+E` | 扩写 | 语言跟随原文 |
| `Ctrl+Opt+S` | 名词解释 | 按键后先弹出确认框：默认仅本地解释（explain.md，不联网）；可选「联网检索一次」——仅本次向 Wikipedia / DuckDuckGo / PubMed 发送所选词语；可取消 |
| `Ctrl+Opt+O` | 截图翻译 | macOS Vision OCR → Qwen 校对识别错误 → 中文 |

- 结果浮窗跟随鼠标位置，一键复制并关闭
- 思考型模型默认关闭思考（工具任务秒级响应），可手动开启且有 token 预算上限
- launchd 托管：开机自启、崩溃自愈
- 终端 CLI `ai`：菜单、管道、文件批处理全支持
- 16 个场景化 Prompt 库（医学科研向），防注入守卫内置

### 安装

```bash
git clone https://github.com/Potato-AI0815/local-ai-copilot.git
cd local-ai-copilot
./install.sh --model /path/to/model.gguf
```

依赖：Xcode CLT、llama.cpp 的 `llama-server`、任意 GGUF 模型（16GB 内存建议 ≤9B Q6）。
安装后需在系统设置中人工授权「辅助功能」与「屏幕录制」两项权限（TCC 设计如此，无法脚本化）。

详细说明见 [SKILL.md](SKILL.md) 或安装后的 `~/LocalAI/README.md`。

### 架构

```
快捷键 / Raycast / 终端
        │
   ~/LocalAI/bin/copilot (Swift, 浮窗+热键)     ~/LocalAI/bin/ai (CLI)
        │                    │
        └──────┬─────────────┘
         llama-server :8000 (OpenAI 兼容)
               Qwen3.5-9B-Q6_K ~7GB RAM
        │
   macOS Vision OCR ── 截图文字提取
   SOCKS代理(可选) ── Wikipedia/DDG；PubMed 永远直连
```

### 网络与端点（如实说明）

- **推理默认端点**：文本 `http://127.0.0.1:8000`、视觉 `http://127.0.0.1:8001`（本机 llama-server，OpenAI 兼容协议）。可在 `~/LocalAI/config.json` 中修改 `text_url` / `vision_url` / `text_model` / `vision_model`。
- **以下两个操作会启动网页检索**：
  1. CLI `ai explain-web <名词>`——只接受命令行显式给出的单行短词；拒绝本地文件路径，绝不回退读取管道或剪贴板。
  2. Swift 浮窗 `Ctrl+Opt+S`——按键后先弹确认框，只有点按「联网检索一次」才联网，且仅本次有效。
- Wikipedia 和 DuckDuckGo 默认经 SOCKS5 代理访问，PubMed 直接访问。清空 proxy_socks5 只会关闭该代理。联网查词限制为单行、最多 50 个字符。若将模型端点改到远程，推理输入也会发送到该端点。
- **迁移**：更换推理服务＝修改 config.json 中的 endpoint 与模型键即可（任何 OpenAI 兼容后端均可）；整机迁移＝拷贝整个 `~/LocalAI` 目录（bin、prompts、config.json）到新机器，重新运行 `rebuild.sh` 编译签名，并在新机器上重新人工授权「辅助功能」与「屏幕录制」——TCC 授权与代码签名绑定，无法通过拷贝迁移。Prompt 库位于 `~/LocalAI/prompts/`，可整目录替换。

### 为什么不用云端 API？

- 论文未发表数据、患者信息不能出本机
- 无订阅费、无限流、断网可用
- 延迟稳定（局域网内 <50ms）

<a name="english"></a>
## English

A local-first system-level AI assistant for Apple Silicon Macs.

Select text and use a hotkey to translate, polish, expand or explain it. Screenshot translation uses macOS OCR. Model inference defaults to localhost. Explicit web lookup sends your query to external services. Keep sensitive information out of web queries.

```bash
git clone https://github.com/Potato-AI0815/local-ai-copilot.git && cd local-ai-copilot
./install.sh --model /path/to/model.gguf
```

Hotkeys: `Z` translate→zh · `Y` translate→en · `P` polish · `E` expand · `S` explain term (confirmation panel first: local `explain.md` by default; optional one-time web lookup, cancellable) · `O` screenshot OCR. Results appear in a floating panel near your cursor.

### Network & endpoints

- **Default inference endpoints**: text `http://127.0.0.1:8000`, vision `http://127.0.0.1:8001` (local llama-server, OpenAI-compatible). Override via `text_url` / `vision_url` / `text_model` / `vision_model` in `~/LocalAI/config.json`.
- **Two actions enable web search**: (1) CLI `ai explain-web <term>` — accepts only an explicitly passed single-line short term; refuses local file paths and never falls back to pipe/clipboard input; (2) the Swift `Ctrl+Opt+S` panel — only after you click the web-lookup button in the confirmation panel, and only for that one lookup.
- Web queries are limited to a single line of up to 50 characters. Wikipedia and DuckDuckGo use the configured SOCKS5 proxy by default. PubMed is direct. Clearing proxy_socks5 disables the proxy only. A remote inference endpoint receives the input to every task routed to it.
- **Migration**: to change the inference backend, edit the endpoint/model keys in `config.json` (any OpenAI-compatible server works); to move to another Mac, copy the whole `~/LocalAI` directory (bin, prompts, config.json), re-run `rebuild.sh` to recompile and re-sign, and re-grant Accessibility & Screen Recording manually — TCC grants are bound to the code signature and cannot be copied. Prompts live in `~/LocalAI/prompts/` and can be replaced wholesale.

Requires: Xcode CLT, llama.cpp `llama-server`, any GGUF model. See [SKILL.md](SKILL.md) for details.

## License

MIT
