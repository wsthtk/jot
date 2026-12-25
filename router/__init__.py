"""Pluggable router layer for jot.

Contract:
    Any router backend (local rules, local 0.6B model, or cloud API) returns a
    RouteResult describing what future action this capture needs:
        - "remind": has a date/time or explicit reminder, should come back to user
        - "pending": actionable later without an urgent timestamp
        - "note": pure journal / thought / log, stay quietly in data/inbox.md
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Literal
import tomllib

RouteKind = Literal["remind", "pending", "note"]
DEFAULT_CONFIG_PATH = Path(__file__).resolve().parent.parent / "config.toml"


@dataclass(frozen=True)
class RouteResult:
    kind: RouteKind
    text: str
    due: str | None = None
    reason: str = "default"
    title: str | None = None

    def receipt(self) -> str:
        """Short one-line receipt shown in jot Toast."""
        if self.kind == "remind":
            if self.due:
                short_due = self.due[5:] if len(self.due) >= 10 and self.due[4] == "-" else self.due
                return f"✓ 提醒 {short_due}"
            return "✓ 提醒"
        if self.kind == "pending":
            return "✓ 待办"
        return "✓ 已记"


def load_config(config_path: Path = DEFAULT_CONFIG_PATH) -> dict[str, Any]:
    """Load optional local config.toml. Returns empty dict if missing or invalid."""
    if not config_path.is_file():
        return {}
    try:
        with config_path.open("rb") as f:
            data = tomllib.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def route(
    text: str,
    now: datetime | None = None,
    config_path: Path = DEFAULT_CONFIG_PATH,
) -> RouteResult:
    """Route one note using the configured backend (`rules` or `llm`).

    Explicit tags (#记 / #提醒 / #待办) always short-circuit locally before any
    network call, ensuring `#记` private entries never leave the machine.
    """
    from .rules import classify as rules_classify, route_explicit_tag

    ref = now or datetime.now()
    tagged = route_explicit_tag(text, now=ref)
    if tagged is not None:
        return tagged

    cfg = load_config(config_path)
    router_cfg = cfg.get("router") if isinstance(cfg.get("router"), dict) else {}
    backend = str(router_cfg.get("backend", "rules")).strip().lower()

    if backend == "llm":
        from .llm import classify as llm_classify

        llm_cfg = cfg.get("llm") if isinstance(cfg.get("llm"), dict) else {}
        return llm_classify(text, llm_cfg=llm_cfg, now=ref)

    return rules_classify(text, now=ref)
