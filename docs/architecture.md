# jot · 架构与设计归档

> 本文档面向开发者或想了解 `jot` 设计思路的人。日常安装与使用请直接看 [README.md](../README.md)。

## 设计原则

- **产品优先，不为了 AI/SLM 而 AI**：先跑通“2 秒记下来、不打断、不丢”，解析层可随时在本地规则、本地小模型与云端 API 之间切换。
- **三层解耦**：`Source → Router → Sink` 协议解耦，后续替换入口、分流器或出口不动核心链路。
- **按后续动作分流，而非按主题分文件夹**：只回答“这条记录以后要不要再来找我”——`remind`（到点提醒）/ `pending`（挂着别沉底）/ `note`（安静留作日记底稿）。
- **零废话**：砍掉多轮反问状态机与说教式提醒，只给极短回执（`✓ 提醒 12-31` / `✓ 待办` / `✓ 已记`）。
- **简洁优雅，克制留白**：避免粗重原生滚动条与“盒中盒”，默认正常字重，靠留白、柔和色阶与清晰锚点（如纯文本里的 `── 日期 ──`）做层次；交互尽量贴近当前视线，不为了炫技引入重框架。
- **隐私本地优先**：私人数据落 `data/` 且不进 Git；显式标签 `#记` 在调用任何网络接口前本地直通返回。

## 三层架构（当前已落地 vs 远期可选）

```text
[Source 入口]  ──stdin/CLI──▶  [handler.py]  ──先落盘 data/inbox.md──▶  [Router 分流]  ──▶  [Sink 落地]
```

| 层级 | 当前已落地（Windows 桌面端） | 远期可选扩展 |
|---|---|---|
| **Source 入口** | `AutoHotkey v2` 全局热键小窗（`jot.ahk`）+ 只读回顾小窗（`viewer.ahk`） | Android `HTTP Shortcuts`（或 `Markor + Syncthing`）；远期可选智能手表 |
| **接入协议** | Win32 UTF-8 `stdin` 管道调用 `handler.py`（保留 CLI 位置参数便于测试），原文先追加 `data/inbox.md` | 跨设备时兼容 `POST /inbox {"text", "source", "ts"}` |
| **Router 分流** | `router/rules.py`（离线零依赖规则 + 显式标签直通）<br>`router/llm.py`（可选 DeepSeek Flash 非思考模式，同次提炼短标题，失败/超时自动回退规则） | 客观事实 Schema 解耦（模型只抽 `is_actionable` / `time_scope` / `due`，代码定分类）+ 回归样例集；或接入本地 `0.6B` 模型 / `fst-time-nlu` / `JioNLP` |
| **输出契约** | `RouteResult(kind, text, due, reason, title)`，`kind` 为 `remind` / `pending` / `note` | 保持同一契约向后兼容 |
| **Sink 出口** | `sinks/markdown.py`（全量原文 `data/inbox.md`）<br>`sinks/action_queue.py`（可行动项镜像 `data/actions.md`，支持可选第 5 列短标题） | 接入 `Super Productivity`（Local MCP）、`ntfy` 推 Android 定时提醒、`ActivityWatch` 时间审计 |

## 当前真实文件结构

```text
jot/
├── README.md            # 面向使用者的快速上手与操作手册
├── CHANGELOG.md         # 变更索引（每轮有效修改 1 行）
├── config.example.toml  # 配置模板（复制为 config.toml，已被 .gitignore 忽略）
├── .gitignore           # 忽略 data/、config.toml、docs/devlog.md 等本地文件
├── jot.ahk              # [Source] Alt+Space 捕获小窗（4→8 行自动长高、3px 细进度条、无焦点 Toast）
├── viewer.ahk           # [View] 回顾小窗（提醒按到期排序/勾选/Ctrl+Z 撤销 + 纯日记时间轴）
├── handler.py           # [Pipeline] 先写 inbox.md，再跑 router -> sinks，写隐私安全 router.log
├── router/
│   ├── __init__.py      # RouteResult 契约、显式标签前置直通与后端调度
│   ├── rules.py         # 离线保守规则 + 显式标签解析（#提醒 / #待办 / #记）
│   └── llm.py           # 零依赖 OpenAI 兼容接口（默认适配 deepseek-flash 非思考模式）
├── sinks/
│   ├── __init__.py      # 统一 sink 分发
│   ├── markdown.py      # 全量写入 data/inbox.md
│   └── action_queue.py  # remind / pending 写入 data/actions.md（Markdown 复选框）
├── docs/
│   └── architecture.md  # 本文件：设计思路、三层架构与远期生态备选
└── data/                # 运行时私人数据（不进 Git）
    ├── inbox.md         # 唯一原始落点（YYYY-MM-DD HH:MM | source | 文本）
    ├── actions.md       # 可行动项清单（- [ ] kind | due:... | ts | 原文 | 短标题）
    └── router.log       # 隐私安全诊断日志（仅记录后端、耗时、结果、原因）
```

## 复用生态备选（不重复造轮子）

- **Windows 热键小窗**：`AutoHotkey v2`（开源、纯文本、零账号依赖）
- **外部待办 Sink**：`Super Productivity`（官方 Local MCP：`Settings → Misc → Enable assistant access`，默认 `http://127.0.0.1:3876/mcp`；支持 Short Syntax `#tag` `+project` `25m` `@tomorrow`）
- **中文时间解析（免 LLM）**：`OPPO-Mente-Lab/fst-time-nlu`、`dongrixinyu/JioNLP`、`shinyke/Time-NLP`
- **跨端提醒 / 同步**：`ntfy` (`ntfy.sh`)、`Markor` + `Syncthing`、`HTTP Shortcuts`
- **参考项目**：`Notryag/dayboard`、`ActivityWatch`（时间审计，只采窗口标题与空闲，绝不截屏）
