"""Conservative local rule-based router (zero network, zero dependencies).

Design intent:
    This is a fast, privacy-safe baseline router that classifies by *future action*
    rather than topic buckets:
        - remind:  should proactively come back to the user
        - pending: keep visible in actions.md so it does not sink into inbox.md
        - note:    quietly stay in inbox.md only

    Rules can always be overridden explicitly with a leading tag:
        #提醒 / #待办 / #记
"""

from __future__ import annotations

from datetime import datetime, timedelta
import re

from . import RouteResult

_EXPLICIT_TAGS: tuple[tuple[str, str], ...] = (
    ("#提醒", "remind"),
    ("/提醒", "remind"),
    ("#待办", "pending"),
    ("/待办", "pending"),
    ("#todo", "pending"),
    ("#记", "note"),
    ("/记", "note"),
    ("#碎念", "note"),
)

# Explicit calendar dates: 2026-12-31, 2026.12.31, 12月31日/号, 12.31
_FULL_DATE_RE = re.compile(r"(?<!\d)(20\d{2})[-./年](\d{1,2})[-./月](\d{1,2})[日号]?(?!\d)")
_CN_DATE_RE = re.compile(r"(?<!\d)(\d{1,2})月(\d{1,2})[日号]")
_DOT_DATE_RE = re.compile(r"(?<![\d.])(\d{1,2})\.(\d{1,2})(?![\d.])")

_PART_OF_DAY_RE = re.compile(r"(早上|上午|中午|下午|晚上|晚点|今晚)")

# Words indicating something needs future attention / reminder
_REMIND_CUES = (
    "提醒",
    "别忘",
    "不要忘",
    "记得",
    "生日",
    "要到",
    "要交",
    "截止",
    "ddl",
    "DDL",
    "要完成",
    "要赶紧",
)

_RELATIVE_DAY_OFFSETS: tuple[tuple[str, int], ...] = (
    ("大后天", 3),
    ("后天", 2),
    ("明天", 1),
    ("今晚", 0),
    ("今天晚点", 0),
    ("今天等会", 0),
)

# Actionable items without an urgent timestamp
_PENDING_CUES = (
    "要买",
    "快喝完",
    "快用完",
    "补货",
    "还没弄好",
    "还没写好",
    "还没搞好",
    "快满了",
    "摔碎",
    "要讨论",
    "讨论好",
    "要搞",
    "要整理",
    "计划",
)


def _valid_date(year: int, month: int, day: int) -> datetime | None:
    try:
        return datetime(year, month, day)
    except ValueError:
        return None


def _extract_due(text: str, now: datetime) -> tuple[str | None, str]:
    """Extract an optional due string (ISO date + optional period) and match reason."""
    m = _FULL_DATE_RE.search(text)
    if m:
        dt = _valid_date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
        if dt is not None:
            return dt.strftime("%Y-%m-%d"), "date"

    for pattern in (_CN_DATE_RE, _DOT_DATE_RE):
        m = pattern.search(text)
        if m:
            month, day = int(m.group(1)), int(m.group(2))
            dt = _valid_date(now.year, month, day)
            if dt is not None:
                # If the month/day is already more than 1 day in the past, assume next year.
                if dt.date() < (now.date() - timedelta(days=1)):
                    dt = _valid_date(now.year + 1, month, day)
                if dt is not None:
                    return dt.strftime("%Y-%m-%d"), "date"

    for token, offset in _RELATIVE_DAY_OFFSETS:
        if token in text:
            target = (now + timedelta(days=offset)).strftime("%Y-%m-%d")
            # Avoid extracting bare "今天" / vague relative phrases unless paired with a reminder cue.
            if any(cue in text for cue in _REMIND_CUES):
                period_match = _PART_OF_DAY_RE.search(text)
                if period_match and period_match.group(1) not in ("晚点",):
                    period = "晚上" if period_match.group(1) == "今晚" else period_match.group(1)
                    return f"{target} {period}", "relative_date"
                return target, "relative_date"

    return None, ""


def _parse_explicit_tag(text: str) -> tuple[str | None, str]:
    stripped = text.strip()
    lower = stripped.lower()
    for tag, kind in _EXPLICIT_TAGS:
        tag_lower = tag.lower()
        if lower == tag_lower:
            return kind, stripped
        if lower.startswith(tag_lower) and (
            len(stripped) == len(tag) or stripped[len(tag)].isspace()
        ):
            return kind, stripped[len(tag) :].strip()
    return None, stripped


def route_explicit_tag(text: str, now: datetime | None = None) -> RouteResult | None:
    """Return a RouteResult immediately if text starts with an explicit tag, else None."""
    ref = now or datetime.now()
    tag_kind, body = _parse_explicit_tag(text)
    if tag_kind is None:
        return None
    due, _ = _extract_due(body, ref) if tag_kind == "remind" else (None, "")
    return RouteResult(kind=tag_kind, text=body, due=due, reason="explicit_tag")


def classify(text: str, now: datetime | None = None) -> RouteResult:
    """Classify one note into remind / pending / note."""
    ref = now or datetime.now()
    tagged = route_explicit_tag(text, now=ref)
    if tagged is not None:
        return tagged

    body = text.strip()
    due, due_reason = _extract_due(body, ref)
    if due is not None:
        return RouteResult(kind="remind", text=body, due=due, reason=due_reason)

    if "提醒" in body or "别忘" in body or "不要忘" in body:
        return RouteResult(kind="remind", text=body, due=None, reason="remind_cue")

    if any(cue in body for cue in _PENDING_CUES):
        return RouteResult(kind="pending", text=body, due=None, reason="pending_cue")

    return RouteResult(kind="note", text=body, due=None, reason="default")
