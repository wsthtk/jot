"""Secondary sink: append actionable items (remind / pending) to data/actions.md.

Format (Markdown checklist, one item per line; 5th column short title is optional):
    - [ ] remind | due:2026-12-31 | 2026-12-24 14:47 | 12.31 朋友生日 | 朋友生日
    - [ ] pending | due:- | 2026-12-24 14:50 | 纸巾快用完了，记得买 | 买纸巾
"""

from __future__ import annotations

from datetime import datetime
from pathlib import Path

from router import RouteResult


def format_action_line(
    result: RouteResult,
    source: str,
    now: datetime | None = None,
) -> str:
    ts = (now or datetime.now()).strftime("%Y-%m-%d %H:%M")
    due = result.due or "-"
    clean_text = result.text.strip().replace("\r\n", "\n").replace("\r", "\n").replace("\n", r"\n")
    if result.title:
        clean_title = " ".join(result.title.split()).replace("|", "｜")[:24]
        return f"- [ ] {result.kind} | due:{due} | {ts} | {clean_text} | {clean_title}\n"
    return f"- [ ] {result.kind} | due:{due} | {ts} | {clean_text}\n"


def write_action(
    result: RouteResult,
    source: str,
    actions_path: Path,
    now: datetime | None = None,
) -> bool:
    """Write remind / pending captures to actions_path. Skip pure notes."""
    if result.kind not in ("remind", "pending"):
        return False

    line = format_action_line(result, source=source, now=now)
    actions_path.parent.mkdir(parents=True, exist_ok=True)
    with actions_path.open("a", encoding="utf-8", newline="\n") as f:
        f.write(line)
        f.flush()
    return True
