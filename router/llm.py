"""OpenAI-compatible LLM router (designed for DeepSeek `deepseek-flash` non-thinking mode).

Uses Python standard library only (`urllib.request`, `json`, `tomllib`) — zero extra
dependencies and instant startup.

Safety guarantees:
    - Never throws out of classify(): any missing key, HTTP error, timeout, or
      malformed JSON falls back cleanly to local `router.rules.classify`.
    - Explicit tags (#记 / #提醒 / #待办) are handled in `router/__init__.py`
      *before* this module is called, so `#记` entries never leave the machine.
"""

from __future__ import annotations

from datetime import datetime
import json
import os
import re
from typing import Any
import urllib.error
import urllib.request

from . import RouteResult
from .rules import classify as rules_classify

_VALID_KINDS = ("remind", "pending", "note")
_CODE_FENCE_RE = re.compile(r"^\s*```(?:json)?\s*(.*?)\s*```\s*$", re.DOTALL | re.IGNORECASE)
_WEEKDAYS_ZH = ("周一", "周二", "周三", "周四", "周五", "周六", "周日")

_SYSTEM_PROMPT = """你是个人碎片记录工具 jot 的极简分流器。
你只判断一件事：这条记录后续“要不要再来找用户”，以及“什么时候找”。

只允许 3 种 kind（先判是不是行动，再只看时间锚点是否具体，不要按“是不是硬 DDL”判断）：
- "remind"：要去办/要关注的事，且含【近期具体时间锚点】——包括明确日期（如 12.31、明天）、当日/次日具体时段或事件节点（如今天下午、吃完晚饭、今晚、明天中午、下班后）、或短时词（如等会儿、一会儿、待会、马上）。无论是外部 DDL 还是个人日常小事（拿快递、理发、刷卷子、洗衣服、查资料），只要带上述锚点，一律判 "remind"。
- "pending"：要去办/别沉底的事，但【只有泛时间】（如寒假里、新年、有空、以后、最近）或【没有时间】（如买纸巾、整理桌面、写博客、清理电脑磁盘）。
- "note"：纯情绪、感想、吐槽、分数记录、日常流水、或只是在“讨论工具功能设想”（如“以后可以加某个提醒功能”“希望每天自动播报某信息”是在提需求想法，不是真的设提醒，必须判为 note）。

边界示例（假设当前为 2026-12-26 20:30）：
- “今天吃完晚饭去拿药” → {"kind": "remind", "due": "2026-12-26 晚上", "title": "晚饭后拿药", "reason": "今晚明确时段"}
- “等会儿看一下那家店评价值不值” → {"kind": "remind", "due": "2026-12-26 晚上", "title": "看店评价", "reason": "短时稍后提醒"}
- “寒假里顺便研究一下换个键盘” → {"kind": "pending", "due": "寒假", "title": "研究换键盘", "reason": "泛时间待办"}

due 字段规则：
- 若 kind 为 "remind" 且能推断日期，填 "YYYY-MM-DD" 或 "YYYY-MM-DD 早上/上午/中午/下午/晚上"（“吃完晚饭/饭后”对应晚上；“等会儿/一会儿/待会/马上”填今天对应当前时间的时段：05-09 早上、09-12 上午、12-14 中午、14-18 下午、18-24/00-05 晚上）；无法确定日期填 null；
- 若 kind 为 "pending" 且原文提到泛时间/前置节点（如“寒假”“新年”“期末考完”“买衣服前”），保留简短原文词（2~8 字，去掉“里/左右”等多余虚词，不编造具体日期）；未提任何时间填 null；
- 若 kind 为 "note"，填 null。

title 字段规则：
- 若 kind 为 "remind" 或 "pending"，提炼一个 4~12 字的简短行动标题（去掉日期/泛时间（已填入 due）、废话和吐槽，只留核心动作，如“提交项目报告”“买纸巾”“朋友生日”“取快递”“晚饭后拿药”）；
- 若 kind 为 "note"，填 null。

只输出严格 JSON，不要解释：
{"kind": "remind|pending|note", "due": null, "title": null, "reason": "10字以内"}"""


def _sanitize_title(raw: Any) -> str | None:
    if raw is None:
        return None
    s = str(raw).strip()
    if not s or s.lower() in ("null", "none", "-", "n/a"):
        return None
    s = " ".join(s.split()).replace("|", "｜")
    return s[:24]


def _sanitize_due(raw: Any) -> str | None:
    if raw is None:
        return None
    s = str(raw).strip()
    if not s or s.lower() in ("null", "none", "-", "n/a"):
        return None
    s = " ".join(s.split()).replace("|", "｜")
    return s[:24]


def _extract_json_object(content: str) -> dict[str, Any]:
    text = content.strip()
    m = _CODE_FENCE_RE.match(text)
    if m:
        text = m.group(1).strip()
    obj = json.loads(text)
    if not isinstance(obj, dict):
        raise ValueError("LLM response JSON is not an object")
    return obj


def _build_endpoint(base_url: str) -> str:
    base = base_url.strip().rstrip("/")
    if base.endswith("/chat/completions"):
        return base
    return f"{base}/chat/completions"


def _resolve_api_key(llm_cfg: dict[str, Any]) -> str:
    cfg_key = str(llm_cfg.get("api_key", "")).strip()
    if cfg_key:
        return cfg_key
    for env_name in ("DEEPSEEK_API_KEY", "JOT_LLM_API_KEY", "OPENAI_API_KEY"):
        val = os.environ.get(env_name, "").strip()
        if val:
            return val
    return ""


def _build_request_body(
    text: str,
    now: datetime,
    model: str,
    disable_thinking: bool,
) -> dict[str, Any]:
    weekday = _WEEKDAYS_ZH[now.weekday()]
    user_msg = (
        f"当前时间：{now.strftime('%Y-%m-%d %H:%M')}（{weekday}）\n"
        f"记录内容：{text}"
    )
    body: dict[str, Any] = {
        "model": model,
        "messages": [
            {"role": "system", "content": _SYSTEM_PROMPT},
            {"role": "user", "content": user_msg},
        ],
        "temperature": 0,
        "max_tokens": 160,
        "response_format": {"type": "json_object"},
    }
    if disable_thinking:
        body["thinking"] = {"type": "disabled"}
    return body


def parse_llm_response(payload: dict[str, Any], original_text: str) -> RouteResult:
    """Validate an OpenAI-compatible chat completion payload into RouteResult."""
    choices = payload.get("choices")
    if not isinstance(choices, list) or not choices:
        raise ValueError("missing choices")
    message = choices[0].get("message") or {}
    content = message.get("content")
    if not isinstance(content, str) or not content.strip():
        raise ValueError("empty content")

    parsed = _extract_json_object(content)
    kind = str(parsed.get("kind", "")).strip().lower()
    if kind not in _VALID_KINDS:
        raise ValueError(f"invalid kind: {kind!r}")

    due = _sanitize_due(parsed.get("due")) if kind in ("remind", "pending") else None
    title = _sanitize_title(parsed.get("title")) if kind in ("remind", "pending") else None
    short_reason = str(parsed.get("reason", "")).strip()[:20]
    reason = f"llm:{short_reason}" if short_reason else "llm"
    return RouteResult(kind=kind, text=original_text, due=due, reason=reason, title=title)


def classify(
    text: str,
    llm_cfg: dict[str, Any],
    now: datetime | None = None,
) -> RouteResult:
    """Classify one note via LLM API, falling back to local rules on any issue."""
    ref = now or datetime.now()
    api_key = _resolve_api_key(llm_cfg)
    if not api_key:
        res = rules_classify(text, now=ref)
        return RouteResult(res.kind, res.text, res.due, f"fallback_no_key:{res.reason}")

    base_url = str(llm_cfg.get("base_url", "https://api.deepseek.com"))
    model = str(llm_cfg.get("model", "deepseek-flash")).strip() or "deepseek-flash"
    disable_thinking = bool(llm_cfg.get("disable_thinking", True))
    try:
        timeout = float(llm_cfg.get("timeout_seconds", 3.0))
    except (TypeError, ValueError):
        timeout = 3.0
    # Clamp timeout safely so jot.ahk (5s hard timeout) never kills handler.py mid-write.
    timeout = max(0.5, min(timeout, 4.0))

    endpoint = _build_endpoint(base_url)
    body = _build_request_body(text, ref, model=model, disable_thinking=disable_thinking)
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
        return parse_llm_response(payload, original_text=text)
    except urllib.error.HTTPError as exc:
        err_tag = f"http_{exc.code}"
    except (urllib.error.URLError, TimeoutError):
        err_tag = "network_or_timeout"
    except Exception:
        err_tag = "parse_error"

    res = rules_classify(text, now=ref)
    return RouteResult(res.kind, res.text, res.due, f"fallback_{err_tag}:{res.reason}")
