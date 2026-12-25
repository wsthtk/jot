"""Pluggable sink layer for jot.

inbox.md is always written first as the immutable raw capture log (and diary base).
Additional sinks receive the RouteResult and decide whether to mirror/notify/export.
"""

from __future__ import annotations

from datetime import datetime
from pathlib import Path

from router import RouteResult
from .action_queue import write_action
from .markdown import append_inbox_line, format_inbox_line


def apply_sinks(
    result: RouteResult,
    source: str,
    actions_path: Path,
    now: datetime | None = None,
) -> None:
    """Run secondary sinks for one routed note.

    Add future plugins (e.g. Super Productivity MCP, ntfy push) here.
    """
    write_action(result, source=source, actions_path=actions_path, now=now)


__all__ = [
    "append_inbox_line",
    "apply_sinks",
    "format_inbox_line",
    "write_action",
]
