# Local AI Copilot

[中文](#中文) | [English](#english)

<a name="中文"></a>
## 中文

在 Apple Silicon Mac 上 DIY 一个完全本地运行的系统级 AI 助手。

**按快捷键，选中即用**：翻译 · 润色 · 扩写 · 联网名词解释 · 截图OCR。AI 推理全部发生在 `localhost`，论文草稿与临床数据永不离开你的电脑。

### 功能

| 快捷键 | 功能 | 说明 |
|---|---|---|
| `Ctrl+Opt+Z` | 译为中文 | 中英混排自动统一为中文 |
| `Ctrl+Opt+Y` | 译为英文 | |
| `Ctrl+Opt+P` | 通用润色 | 邮件/论文/商务自适应 |
| `Ctrl+Opt+E` | 扩写 | 语言跟随原文 |
| `Ctrl+Opt+S` | 名词解释 | Wikipedia + DuckDuckGo + PubMed 三源并行检索，本地模型综合解释；无网络时防幻觉模式（不确定就承认） |
| `Ctrl+Opt+O` | 截图翻译 | macOS Vision OCR → Qwen 校对识别错误 → 中文 |

- 结果浮窗跟随鼠标位置，一键复制并关闭
- 思考型模型默认关闭思考（工具任务秒级响应），可手动开启且有 token 预算上限
- launchd 托管：开机自启、崩溃自愈
- 终端 CLI `ai`：菜单、管道、文件批处理全支持
- 16 个场景化 Prompt 库（医学科研向），防注入守卫内置

### 安装

```bash
git clone https://github.com/OWNER/local-ai-copilot.git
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

### 为什么不用云端 API？

- 论文未发表数据、患者信息不能出本机
- 无订阅费、无限流、断网可用
- 延迟稳定（局域网内 <50ms）

<a name="english"></a>
## English

A fully local system-level AI assistant for Apple Silicon Macs.

**Select text, press hotkey**: translate · polish · expand · web-grounded term lookup · screenshot OCR. All inference runs on `localhost` — your drafts and clinical data never leave the machine.

```bash
git clone https://github.com/OWNER/local-ai-copilot.git && cd local-ai-copilot
./install.sh --model /path/to/model.gguf
```

Hotkeys: `Z` translate→zh · `Y` translate→en · `P` polish · `E` expand · `S` explain term (Wikipedia/DDG/PubMed parallel search, anti-hallucination fallback) · `O` screenshot OCR. Results appear in a floating panel near your cursor.

Requires: Xcode CLT, llama.cpp `llama-server`, any GGUF model. See [SKILL.md](SKILL.md) for details.

## License

MIT
