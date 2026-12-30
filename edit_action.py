"""Natural-language action editor for jot (reuses config.toml & router/llm.py).

Reads two UTF-8 parts from stdin (or CLI args for testing):
    Line 1: exact target suffix in data/actions.md (everything after "- [ ] ")
    Line 2+: natural-language edit instruction (e.g. "改到明天下午" / "改成待办，寒假再弄")

Updates ONLY columns 1 (kind), 2 (due), and 5 (short title) in-place inside
data/actions.md. Columns 3 (timestamp) and 4 (original text) and data/inbox.md
are NEVER modified, keeping original history and diary deduplication intact.

Outputs 3 LF-separated UTF-8 lines on stdout on success:
    Line 1: new_suffix
    Line 2: updated_title
    Line 3: short_receipt (e.g. "已改：12-31 下午 · 老妈生日")
"""

from __future__ import annotations

import argparse
from datetime import datetime
import json
from pathlib import Path
import sys
import time
from typing import Any
import urllib.error
import urllib.request

from router import DEFAULT_CONFIG_PATH, load_config
from router.llm import (
    _WEEKDAYS_ZH,
    _build_endpoint,
    _extract_json_object,
    _resolve_api_key,
    _sanitize_due,
    _sanitize_title,
)

BASE_DIR = Path(__file__).resolve().parent
DEFAULT_ACTIONS_PATH = BASE_DIR / "data" / "actions.md"
_VALID_EDIT_KINDS = ("remind", "pending")
_CHECKBOX_OPEN = "- [ ] "

_EDIT_SYSTEM_PROMPT = """你是个人碎片记录工具 jot 的待办原地修改器。
你会收到一条现有待办/提醒的当前字段（kind / due / title / 原文）以及用户的自然语言修改指令。
你的任务：只根据用户的指令更新 kind、due、title，未要求修改的字段尽量保持不变。

规则：
1. kind 只允许 "remind" 或 "pending"（不允许输出 note）：
   - "remind"：有近期具体日期/时段锚点，或用户明确要求改为提醒/加具体时间。
   - "pending"：用户明确要求改为待办，或把时间改成泛时间/去掉时间（除非用户说保持提醒）。
2. due 字段格式：
   - 若 kind 为 "remind" 且有具体日期，填 "YYYY-MM-DD" 或 "YYYY-MM-DD 早上/上午/中午/下午/晚上"（"吃完晚饭/饭后/今晚/等会儿"对应合理时段；无法确定具体日期或用户明确去掉时间填 null）。
   - 若 kind 为 "pending"，可填 null 或 2~8 字泛时间词（如 "寒假"、"新年"、"期末考完"、"买衣服前"），不要编造具体日期。
   - 支持相对调整（如“推迟两天”“往后挪一周”“改到明天下午”“下周一”），以当前时间为基准，若指令说“推迟/提前 N 天”且原 due 有具体日期，则在原 due 日期上加减（若无则以今天为准）。
3. title 字段：
   - 简洁的 4~12 字核心行动标题（去掉已填入 due 的日期/泛时间）。
   - 如果用户没提改内容，保持原 title 不变（除非原 title 包含已被改掉的旧时间词，则顺手更新或去掉该时间词）。
4. 只输出严格 JSON，不要解释：
{"kind": "remind|pending", "due": null, "title": "短标题", "reason": "10字以内"}"""


def configure_stdio() -> None:
    """Ensure UTF-8 LF output on Windows pipes regardless of system codepage."""
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if callable(reconfigure):
            reconfigure(encoding="utf-8", errors="replace", newline="\n")


def _append_edit_log(
    log_path: Path,
    ts: datetime,
    status: str,
    elapsed_ms: int,
    kind: str,
    due: str | None,
    reason: str,
) -> None:
    """Append a privacy-safe diagnostic line (no note text, instruction, or API key)."""
    clean_reason = " ".join(reason.split())
    line = (
        f"{ts.strftime('%Y-%m-%d %H:%M:%S')} | {status} | {elapsed_ms}ms | "
        f"{kind} | due:{due or '-'} | reason={clean_reason}\n"
    )
    try:
        log_path.parent.mkdir(parents=True, exist_ok=True)
        with log_path.open("a", encoding="utf-8", newline="\n") as f:
            f.write(line)
            f.flush()
    except OSError:
        pass


def parse_action_suffix(suffix: str) -> dict[str, str]:
    """Parse a 4- or 5-column action line suffix into fields."""
    parts = suffix.split(" | ", 4)
    if len(parts) < 4:
        raise ValueError("目标条目格式无效")
    kind = parts[0].strip()
    due_raw = parts[1].strip()
    due = due_raw[4:] if due_raw.startswith("due:") else due_raw
    ts = parts[2].strip()
    raw_body = parts[3].strip()
    title = parts[4].strip() if len(parts) >= 5 else ""
    if not title:
        flat = " ".join(raw_body.replace(r"\n", " ").split())
        title = (flat[:17] + "…") if len(flat) > 18 else flat
    return {
        "kind": kind if kind in _VALID_EDIT_KINDS else "pending",
        "due": due if due != "-" else "",
        "ts": ts,
        "raw_body": raw_body,
        "title": title,
    }


def format_action_suffix(kind: str, due: str | None, ts: str, raw_body: str, title: str) -> str:
    """Format an updated 5-column action suffix while preserving ts and raw_body."""
    clean_due = due or "-"
    clean_title = " ".join(title.split()).replace("|", "｜")[:24]
    return f"{kind} | due:{clean_due} | {ts} | {raw_body} | {clean_title}"


def format_edit_receipt(kind: str, due: str | None, title: str) -> str:
    """Short one-line status receipt for viewer.ahk bottom bar."""
    if due:
        short_due = due[5:] if len(due) >= 10 and due[4] == "-" else due
        return f"已改：{short_due} · {title}"
    tag = "提醒" if kind == "remind" else "待办"
    return f"已改：{tag} · {title}"


def _build_edit_request_body(
    item: dict[str, str],
    instruction: str,
    now: datetime,
    model: str,
    disable_thinking: bool,
) -> dict[str, Any]:
    weekday = _WEEKDAYS_ZH[now.weekday()]
    user_msg = (
        f"当前时间：{now.strftime('%Y-%m-%d %H:%M')}（{weekday}）\n"
        f"当前条目：\n"
        f"- kind: {item['kind']}\n"
        f"- due: {item['due'] or 'null'}\n"
        f"- title: {item['title']}\n"
        f"- 原文: {item['raw_body']}\n"
        f"修改指令：{instruction}"
    )
    body: dict[str, Any] = {
        "model": model,
        "messages": [
            {"role": "system", "content": _EDIT_SYSTEM_PROMPT},
            {"role": "user", "content": user_msg},
        ],
        "temperature": 0,
        "max_tokens": 160,
        "response_format": {"type": "json_object"},
    }
    if disable_thinking:
        body["thinking"] = {"type": "disabled"}
    return body


def parse_edit_response(payload: dict[str, Any], old_item: dict[str, str]) -> tuple[str, str | None, str, str]:
    """Validate LLM edit completion payload -> (kind, due, title, reason)."""
    choices = payload.get("choices")
    if not isinstance(choices, list) or not choices:
        raise ValueError("模型响应缺少 choices")
    message = choices[0].get("message") or {}
    content = message.get("content")
    if not isinstance(content, str) or not content.strip():
        raise ValueError("模型响应为空")

    parsed = _extract_json_object(content)
    kind = str(parsed.get("kind", "")).strip().lower()
    if kind not in _VALID_EDIT_KINDS:
        raise ValueError(f"不支持的类型：{kind or '空'}")

    due = _sanitize_due(parsed.get("due"))
    title = _sanitize_title(parsed.get("title")) or old_item["title"]
    short_reason = str(parsed.get("reason", "")).strip()[:20]
    reason = f"llm_edit:{short_reason}" if short_reason else "llm_edit"
    return kind, due, title, reason


def call_edit_llm(
    item: dict[str, str],
    instruction: str,
    llm_cfg: dict[str, Any],
    now: datetime,
) -> tuple[str, str | None, str, str]:
    """Invoke OpenAI-compatible LLM to compute updated (kind, due, title)."""
    api_key = _resolve_api_key(llm_cfg)
    if not api_key:
        raise RuntimeError("未配置 LLM API Key（请检查 config.toml）")

    base_url = str(llm_cfg.get("base_url", "https://api.deepseek.com"))
    model = str(llm_cfg.get("model", "deepseek-flash")).strip() or "deepseek-flash"
    disable_thinking = bool(llm_cfg.get("disable_thinking", True))
    try:
        timeout = float(llm_cfg.get("timeout_seconds", 3.0))
    except (TypeError, ValueError):
        timeout = 3.0
    # Clamp safely so viewer.ahk's process timeout never kills Python mid-write.
    timeout = max(0.5, min(timeout, 4.0))

    endpoint = _build_endpoint(base_url)
    body = _build_edit_request_body(
        item=item,
        instruction=instruction,
        now=now,
        model=model,
        disable_thinking=disable_thinking,
    )
    req = urllib.request.Request(
        endpoint,
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
        method="POST",
    )

    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw_bytes = resp.read()
        payload = json.loads(raw_bytes.decode("utf-8"))
        return parse_edit_response(payload, old_item=item)
    except urllib.error.HTTPError as exc:
        raise RuntimeError(f"模型请求失败（HTTP {exc.code}）") from exc
    except (urllib.error.URLError, TimeoutError) as exc:
        raise RuntimeError("模型请求超时或网络异常") from exc
    except ValueError as exc:
        raise RuntimeError(f"模型输出无效：{exc}") from exc


def replace_action_suffix(actions_path: Path, old_suffix: str, new_suffix: str) -> bool:
    """Atomically replace the first unchecked line matching old_suffix in actions.md."""
    if not actions_path.is_file():
        return False
    raw = actions_path.read_text(encoding="utf-8")
    lines = raw.splitlines()
    changed = False
    out_lines: list[str] = []

    for line in lines:
        if not line.strip():
            continue
        if not changed and line.startswith(_CHECKBOX_OPEN):
            suffix = line[len(_CHECKBOX_OPEN) :]
            if suffix == old_suffix:
                out_lines.append(_CHECKBOX_OPEN + new_suffix)
                changed = True
                continue
        out_lines.append(line)

    if not changed:
        return False

    tmp_path = actions_path.with_suffix(actions_path.suffix + ".tmp")
    content = "\n".join(out_lines) + "\n"
    tmp_path.write_text(content, encoding="utf-8", newline="\n")
    tmp_path.replace(actions_path)
    return True


def edit_action(
    target_suffix: str,
    instruction: str,
    actions_path: Path = DEFAULT_ACTIONS_PATH,
    config_path: Path = DEFAULT_CONFIG_PATH,
    now: datetime | None = None,
) -> tuple[str, str, str]:
    """Edit one unchecked action in-place via LLM. Returns (new_suffix, title, receipt)."""
    clean_target = target_suffix.strip()
    clean_instr = " ".join(instruction.split()).strip()
    if not clean_target:
        raise ValueError("缺少目标条目")
    if not clean_instr:
        raise ValueError("请输入修改指令")

    old_item = parse_action_suffix(clean_target)
    if not actions_path.is_file():
        raise FileNotFoundError("找不到 actions.md")
    existing_lines = actions_path.read_text(encoding="utf-8").splitlines()
    if (_CHECKBOX_OPEN + clean_target) not in existing_lines:
        raise ValueError("未找到对应的未完成条目（可能已被修改或消除）")

    cfg = load_config(config_path)
    llm_cfg = cfg.get("llm") if isinstance(cfg.get("llm"), dict) else {}
    ref = now or datetime.now()
    log_path = actions_path.parent / "router.log"
    t0 = time.perf_counter()

    try:
        kind, due, title, reason = call_edit_llm(old_item, clean_instr, llm_cfg=llm_cfg, now=ref)
        elapsed_ms = int((time.perf_counter() - t0) * 1000)
    except Exception as exc:
        elapsed_ms = int((time.perf_counter() - t0) * 1000)
        _append_edit_log(log_path, ref, "edit_error", elapsed_ms, old_item["kind"], old_item["due"] or None, type(exc).__name__)
        raise

    new_suffix = format_action_suffix(
        kind=kind,
        due=due,
        ts=old_item["ts"],
        raw_body=old_item["raw_body"],
        title=title,
    )

    if new_suffix != clean_target:
        if not replace_action_suffix(actions_path, clean_target, new_suffix):
            raise RuntimeError("写回 actions.md 失败（目标条目已变化）")

    receipt = format_edit_receipt(kind, due, title) if new_suffix != clean_target else f"未变更：{title}"
    _append_edit_log(log_path, ref, "llm_edit", elapsed_ms, kind, due, reason)
    return new_suffix, title, receipt


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Edit one jot action in-place via natural language.")
    parser.add_argument("--stdin", action="store_true", help="Read target_suffix + newline + instruction from stdin.")
    parser.add_argument("--suffix", default=None, help="Exact action line suffix (without '- [ ] ').")
    parser.add_argument("--instruction", default=None, help="Natural-language edit instruction.")
    parser.add_argument("--actions", type=Path, default=DEFAULT_ACTIONS_PATH, help="Override actions.md path.")
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG_PATH, help="Override config.toml path.")
    parser.add_argument("--now", default=None, help="Optional ISO timestamp override for testing.")
    return parser


def main(argv: list[str] | None = None) -> int:
    configure_stdio()
    args = build_parser().parse_args(argv)

    if args.stdin:
        try:
            raw = sys.stdin.buffer.read().decode("utf-8")
        except UnicodeDecodeError as exc:
            sys.stderr.write(f"输入编码错误：{exc}\n")
            return 1
        parts = raw.replace("\r\n", "\n").replace("\r", "\n").split("\n", 1)
        if len(parts) < 2:
            sys.stderr.write("输入格式错误：需要两行（目标条目 + 修改指令）\n")
            return 2
        target_suffix, instruction = parts[0], parts[1]
    elif args.suffix is not None and args.instruction is not None:
        target_suffix, instruction = args.suffix, args.instruction
    else:
        sys.stderr.write("缺少参数：请使用 --stdin 或同时传入 --suffix 与 --instruction\n")
        return 2

    ref_now = datetime.fromisoformat(args.now) if args.now else None
    try:
        new_suffix, title, receipt = edit_action(
            target_suffix=target_suffix,
            instruction=instruction,
            actions_path=args.actions,
            config_path=args.config,
            now=ref_now,
        )
    except Exception as exc:
        sys.stderr.write(f"{exc}\n")
        return 1

    sys.stdout.write(f"{new_suffix}\n{title}\n{receipt}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
