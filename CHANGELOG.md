# CHANGELOG

- 2026-12-24: 启动 v1 最小闭环，新增 `handler.py`（UTF-8 `--stdin` / CLI 追加写入 `data/inbox.md`）、`jot.ahk`（AutoHotkey v2 `Alt+Space` 多行弹窗、草稿保留与无焦点 Toast）并更新 `README.md` 状态行。
- 2026-12-24: 将 `Alt+Space` 改为显隐切换（`ToggleJot()`），再按一次即可隐藏并保留草稿。
- 2026-12-24: 对 `jot.ahk` 做 Win11 原生轻量美化（圆角、细边框、柔和阴影、无滚动条统一深色卡片、底部极简提示栏及自适应胶囊 Toast）。
- 2026-12-24: 将提交/换行改为 `Enter` 提交（兼容中文输入法组字回车）与 `Shift+Enter` 换行；修复 200% DPI 下 `GetPos` 逻辑像素导致 Toast 被裁出屏幕的 Bug，改用 `GetWindowRect` 物理像素并将提交回执移到卡片原位居中展示。
- 2026-12-24: 清空测试期 `data/inbox.md`，并在 Windows 启动目录创建 `jot.ahk` 开机自启快捷方式。
- 2026-12-24: 新增 `HandleVerticalArrow()`，首行按 `Up` 跳开头、末行按 `Down` 跳末尾（单行同样生效，兼容自动换行与中文输入法候选框）。
- 2026-12-25: 拆出可插拔 `router/`（按后续动作分 `remind` / `pending` / `note`）与 `sinks/`（先写全量 `data/inbox.md`，再镜像可行动项至 `data/actions.md`），`handler.py` 输出分类回执并在路由异常时兜底保稿。
- 2026-12-25: 新增零依赖 `router/llm.py`（适配 DeepSeek `deepseek-flash` 非思考模式 `thinking.type="disabled"`）与 `config.example.toml`；支持本地 `config.toml` 切换后端、显式标签（如 `#记`）本地直通不外发、以及超时/异常自动回退本地规则。
- 2026-12-25: 在 `handler.py` 中新增隐私安全的 `data/router.log`，记录每次分类实际调用的后端（`llm`/`rules`/`tag`/`fallback->rules`/`error`）、耗时、结果与原因（不记正文与密钥）。
- 2026-12-25: 将 `jot.ahk` 提交流程改为非阻塞轮询，新增 120ms 延迟触发的柔和蓝边框与流动点动效（`正在归类 ● ○ ○`），快操作零闪烁、慢请求不显假死。
- 2026-12-25: 新增独立只读回顾小窗 `viewer.ahk`（`Alt+Space` 后按 `Tab` 或点底栏 `回顾` 切换）；支持按天倒序看日记（可切 `↓ 最新在前` / `↑ 天内正序`）与查看 `data/actions.md` 待办。
- 2026-12-25: 移除 `viewer.ahk` 顶部多余的全局赋值语句，消除 `#Include` 置于 `return` 后触发的 AHK `#Warn` 不可达代码警告。
- 2026-12-25: 调整 `viewer.ahk` 的「日记」页自动排除 `data/actions.md` 中已归类的提醒与待办（`13` 条纯日记 + `12` 条待办/提醒 = `25` 条完整无重）；并用 DeepSeek Flash 将历史 25 条中的 12 条可行动项补写入 `data/actions.md`（不改 `inbox.md`）。
- 2026-12-25: 优化回顾交互：`Alt+Space` → `Tab` 默认先开「提醒」页；在回顾窗口按 `Alt+Space` 同样可直接隐藏；支持 `Tab` 循环切页（输入 → 提醒 → 日记 → 输入）及 `←`/`→` 左右直切。
- 2026-12-25: 升级「提醒」页与短标题体系：`router/llm.py` 同次请求提炼 4~12 字短标题并写入 `data/actions.md` 第 5 列（已补齐现有 12 条）；`viewer.ahk` 提醒页改为深色 `ListBox`，按到期时间升序（含 `已过`/`今天`/`N天后` 标签），支持 `Enter`/`Space`/双击消除及 `Ctrl+Z` 连续撤销。
- 2026-12-25: 初始化本地 Git 仓库并发布 `v0.0.2` 标签；将 `docs/devlog.md` 加入 `.gitignore`，更新 `README.md` 状态行。
