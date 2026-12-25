"""jot capture handler (pluggable router -> sinks pipeline).

Always appends a UTF-8 line to data/inbox.md FIRST (never loses raw notes):
    YYYY-MM-DD HH:MM | source | text (newlines escaped as \\n)

Then runs the active router (currently local conservative rules in router/rules.py)
and secondary sinks (currently data/actions.md for remind / pending items),
returning a short one-line receipt:
    - ✓ 提醒 12-31  (remind with date)
    - ✓ 提醒        (remind without explicit date)
    - ✓ 待办        (pending, actionable later)
    - ✓ 已记        (note / pure diary, or fallback if routing fails)

Usage:
    python handler.py "测试一下" --source cli
    echo "多行内容" | python handler.py --stdin --source win_ahk
"""

from __future__ import annotations

import argparse
from datetime import datetime
from pathlib import Path
import sys
import time

from router import RouteResult, route
from sinks import append_inbox_line, apply_sinks, format_inbox_line

BASE_DIR = Path(__file__).resolve().parent
DEFAULT_INBOX_PATH = BASE_DIR / "data" / "inbox.md"
RECEIPT_SAVED = "✓ 已记"


def configure_stdio() -> None:
    """Ensure UTF-8 LF output on Windows pipes regardless of system codepage."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            reconfigure(encoding="utf-8", errors="replace", newline="\n")


def normalize_text(raw: str) -> str:
    """Strip outer whitespace and escape line breaks as literal \\n."""
    stripped = raw.strip()
    if not stripped:
        return ""
    return stripped.replace("\r\n", "\n").replace("\r", "\n").replace("\n", r"\n")


def format_entry(
    normalized_text: str,
    source: str,
    now: datetime | None = None,
) -> str:
    """Format one inbox log line in README contract format."""
    return format_inbox_line(normalized_text, source, now=now)


def append_entry(
    raw_text: str,
    source: str,
    inbox_path: Path = DEFAULT_INBOX_PATH,
    now: datetime | None = None,
) -> bool:
    """Append raw entry to inbox_path only. Returns True if written, False if empty."""
    normalized = normalize_text(raw_text)
    if not normalized:
        return False
    append_inbox_line(normalized, source=source, inbox_path=inbox_path, now=now)
    return True


def _backend_label(reason: str) -> str:
    if reason == "explicit_tag":
        return "tag"
    if reason.startswith("llm"):
        return "llm"
    if reason.startswith("fallback_"):
        return "fallback->rules"
    return "rules"


def _append_router_log(
    log_path: Path,
    ts: datetime,
    backend: str,
    elapsed_ms: int,
    kind: str,
    due: str | None,
    reason: str,
) -> None:
    """Append a privacy-safe diagnostic line (no note text, no API key)."""
    clean_reason = " ".join(reason.split())
    line = (
        f"{ts.strftime('%Y-%m-%d %H:%M:%S')} | {backend} | {elapsed_ms}ms | "
        f"{kind} | due:{due or '-'} | reason={clean_reason}\n"
    )
    try:
        log_path.parent.mkdir(parents=True, exist_ok=True)
        with log_path.open("a", encoding="utf-8", newline="\n") as f:
            f.write(line)
            f.flush()
    except OSError:
        pass


def capture_entry(
    raw_text: str,
    source: str,
    inbox_path: Path = DEFAULT_INBOX_PATH,
    actions_path: Path | None = None,
    now: datetime | None = None,
) -> tuple[bool, str]:
    """Save to inbox.md first, then route to secondary sinks.

    Returns (written, receipt). Routing failures never drop the raw note.
    """
    raw_stripped = raw_text.strip()
    normalized = normalize_text(raw_text)
    if not normalized:
        return False, ""

    ts = now or datetime.now()
    # Step 1: always persist raw text first.
    append_inbox_line(normalized, source=source, inbox_path=inbox_path, now=ts)

    # Step 2: classify and fan out to secondary sinks safely.
    target_actions = actions_path if actions_path is not None else (inbox_path.parent / "actions.md")
    router_log = inbox_path.parent / "router.log"
    t0 = time.perf_counter()
    try:
        result: RouteResult = route(raw_stripped, now=ts)
        elapsed_ms = int((time.perf_counter() - t0) * 1000)
        apply_sinks(result, source=source, actions_path=target_actions, now=ts)
        _append_router_log(
            router_log,
            ts=ts,
            backend=_backend_label(result.reason),
            elapsed_ms=elapsed_ms,
            kind=result.kind,
            due=result.due,
            reason=result.reason,
        )
        return True, result.receipt()
    except Exception as exc:
        elapsed_ms = int((time.perf_counter() - t0) * 1000)
        _append_router_log(
            router_log,
            ts=ts,
            backend="error",
            elapsed_ms=elapsed_ms,
            kind="note",
            due=None,
            reason=f"exception:{type(exc).__name__}",
        )
        # Raw note is already safely stored in inbox.md; fall back gracefully.
        return True, RECEIPT_SAVED


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Capture a jot note into inbox.md and route it.")
    parser.add_argument(
        "text",
        nargs="?",
        help="Note text (for quick CLI testing; prefer --stdin for multiline text).",
    )
    parser.add_argument(
        "--stdin",
        action="store_true",
        help="Read note text from UTF-8 standard input.",
    )
    parser.add_argument(
        "--source",
        default="cli",
        help="Source label written into the log line (default: cli).",
    )
    parser.add_argument(
        "--inbox",
        type=Path,
        default=DEFAULT_INBOX_PATH,
        help="Override inbox file path (default: data/inbox.md).",
    )
    parser.add_argument(
        "--actions",
        type=Path,
        default=None,
        help="Override actions file path (default: <inbox_dir>/actions.md).",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    configure_stdio()
    args = build_parser().parse_args(argv)

    if args.stdin:
        try:
            raw_text = sys.stdin.buffer.read().decode("utf-8")
        except UnicodeDecodeError as exc:
            sys.stderr.write(f"输入编码错误：{exc}\n")
            return 1
    elif args.text is not None:
        raw_text = args.text
    else:
        sys.stderr.write("缺少输入内容：请传入位置参数或使用 --stdin\n")
        return 2

    try:
        written, receipt = capture_entry(
            raw_text,
            source=args.source,
            inbox_path=args.inbox,
            actions_path=args.actions,
        )
    except OSError as exc:
        sys.stderr.write(f"写入失败：{exc}\n")
        return 1
    except Exception as exc:  # pragma: no cover - defensive fallback
        sys.stderr.write(f"未知错误：{exc}\n")
        return 1

    if written:
        sys.stdout.write(f"{receipt}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
