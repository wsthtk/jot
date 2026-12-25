"""Primary raw inbox sink: always append every capture to data/inbox.md."""

from __future__ import annotations

from datetime import datetime
from pathlib import Path


def format_inbox_line(
    normalized_text: str,
    source: str,
    now: datetime | None = None,
) -> str:
    """Format one inbox log line in README contract format."""
    ts = (now or datetime.now()).strftime("%Y-%m-%d %H:%M")
    clean_source = source.strip().replace("\r", " ").replace("\n", " ") or "unknown"
    return f"{ts} | {clean_source} | {normalized_text}\n"


def append_inbox_line(
    normalized_text: str,
    source: str,
    inbox_path: Path,
    now: datetime | None = None,
) -> None:
    """Append one UTF-8 LF line to inbox_path."""
    line = format_inbox_line(normalized_text, source, now=now)
    inbox_path.parent.mkdir(parents=True, exist_ok=True)
    with inbox_path.open("a", encoding="utf-8", newline="\n") as f:
        f.write(line)
        f.flush()
