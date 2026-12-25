# jot

随手记一下——面向个人日常的零废话碎片捕获与路由工具（Windows 桌面端先行，后续按需扩展 Android）。

> 状态：`v0.0.2` 本地可用（`jot.ahk` 捕获 + `router/` 可选 DeepSeek Flash 分类与短标题 + `viewer.ahk` 提醒/日记回顾与 `Ctrl+Z` 撤销）。

## 设计原则

- **产品优先，不为了 AI/SLM 而 AI**：先跑通“2 秒记下来、不打断、不丢”，解析层可随时切换规则 / 本地 0.6B / 云端 API。
- **三层解耦**：`Source → Router → Sink` 协议解耦，后续换入口或出口不动核心。
- **零废话**：砍掉多轮反问状态机与说教提醒；只给极短回执（`✓ SP` / `✓ 灵感` / `✓ 待定`），每日主动通知 ≤ 3 次。
- **隐私本地优先**：私人数据落 `data/` 且不进 Git；未来若接云端模型，不喂任何个人情绪字段。

## 目标架构

```text
[Source 入口]  ──统一输入/协议──▶  [Router 解析]  ──Action JSON──▶  [Sink 落地与提醒]
```

| 层级 | v1（电脑端先行） | v2（按需扩展） |
|---|---|---|
| **Source 入口** | `AutoHotkey v2` 全局热键小窗（`jot.ahk`） | Android `HTTP Shortcuts`（或 `Markor + Syncthing`）；远期可选智能手表 |
| **接入协议** | CLI 传参调 `handler.py`，原始文本追加 `data/inbox.md` | 跨设备时兼容 `POST /inbox {"text", "source", "ts"}` |
| **Router 解析** | 硬规则预筛 + `fst-time-nlu` / `JioNLP`（本地 ~4ms 时间解析）+ 本地 **0.6B** 量化模型（如 Qwen3-0.6B）做单句意图/槽位抽取 | 按实测准确率决定保留 0.6B 或切换其他后端 |
| **输出契约** | 单轮无状态 4 类：`todo_timed` / `todo_unscheduled` / `idea` / `habit` | 保持同一 Schema |
| **Sink 出口** | 重要时间点直写 **`Super Productivity`**（官方 Local MCP `127.0.0.1:3876/mcp`）；纯灵感/缺时间落 `data/inbox.md` | 可选 `ntfy` 推 Android 定时提醒（防电脑休眠丢提醒）、`ActivityWatch` 时间审计 |

## 规划文件结构

```text
jot/
├── README.md            # 本文件：定位、架构契约与路线图
├── config.example.toml  # 配置模板（热键、SP MCP 地址、模型开关）
├── .gitignore           # 忽略 data/、config.toml 与本地密钥
├── data/                # 运行时私人数据（不进 Git）
│   └── inbox.md         # 唯一原始落点（YYYY-MM-DD HH:MM | source | 文本）
├── jot.ahk              # [Source · v1] AutoHotkey v2 全局热键小窗 → 调 handler.py
├── handler.py           # [统一入口] 接收文本（v1 CLI；v2 兼容 POST /inbox）
├── router/              # [Router · 解析层，按需创建]
│   ├── rules.py         # 硬规则预筛（固定周期 / 直通命令）
│   └── parser.py        # fst-time-nlu / JioNLP 抓时间 + 本地 0.6B 分类 → Action JSON
├── sinks/               # [Sink · 出口层，按需插拔]
│   ├── markdown.py      # [v1] 静默落盘（灵感 / 待定）
│   ├── super_prod.py    # [v1/v2] 写 Super Productivity（Local MCP / REST）
│   └── ntfy.py          # [v2] 推定时提醒到 Android
└── tests/
    └── samples.md       # 真实口语真题集（含“大概/等会/顺便”）
```

> **反过度工程化**：真开工第一天只建 `jot.ahk`、`handler.py`、`data/inbox.md` 三个文件；`router/`、`sinks/`、`tests/` 等接解析器与 `Super Productivity` 时再拆。

## 复用生态（不重复造轮子）

- **Windows 热键小窗**：`AutoHotkey v2`（开源、纯文本、零账号依赖）
- **既有时间点 Sink**：`Super Productivity`（官方 Local MCP：`Settings → Misc → Enable assistant access`，默认 `http://127.0.0.1:3876/mcp`；支持 Short Syntax `#tag` `+project` `25m` `@tomorrow`）
- **中文时间解析（免 LLM）**：`OPPO-Mente-Lab/fst-time-nlu`、`dongrixinyu/JioNLP`、`shinyke/Time-NLP`
- **跨端提醒 / 同步**：`ntfy` (`ntfy.sh`)、`Markor` + `Syncthing`、`HTTP Shortcuts`
- **参考项目**：`Notryag/dayboard`、`ActivityWatch`（v2 时间审计，只采窗口标题与空闲，绝不截屏）

## 开工顺序

1. **前置验真**：零代码试用 7 天（系统便笺/原生语音），顺手攒 ~10 条真实口语碎念（带“大概/等会/顺便”）。
2. **v1 最小闭环**：`jot.ahk` → `handler.py` → `data/inbox.md`，先验盲打手感。
3. **v1.5 接入解析与出口**：接 `fst-time-nlu / JioNLP` + 独立拉取的本地 0.6B（`Ollama` / `llama.cpp`）+ `Super Productivity` MCP。
4. **v2 移动端（按需）**：Android 接 `HTTP Shortcuts` / `Markor + Syncthing` + `ntfy`；手表暂缓（未购买）。
