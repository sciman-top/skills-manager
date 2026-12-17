"""Summarize ZCode model-request failures (rate limits etc.) from a daily JSONL log.
Usage: glm429.py <zcode-YYYY-MM-DD.jsonl> [...]
Read-only; prints aggregates only (no prompts, no keys)."""
import collections
import json
import sys
from datetime import datetime, timedelta, timezone


def find_status(obj):
    """Return (statusCode, code, message) found anywhere in a log line's context."""
    stack = [obj]
    status = code = msg = None
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            for k, v in cur.items():
                if k in ("statusCode", "status") and isinstance(v, int):
                    status = status or v
                elif k in ("code", "bizCode", "errCode") and isinstance(v, (int, str)):
                    code = code if code is not None else v
                elif k == "message" and isinstance(v, str) and ("速率" in v or "limit" in v.lower()
                                                              or "frequency" in v.lower() or "1302" in v
                                                              or "1305" in v or "1301" in v or "繁忙" in v):
                    msg = msg or v
                stack.append(v)
        elif isinstance(cur, list):
            stack.extend(cur)
        elif isinstance(cur, str) and len(cur) < 400 and ("1302" in cur or "1305" in cur or "1301" in cur) and msg is None:
            msg = cur
    return status, code, msg


def main():
    tz = timezone(timedelta(hours=8))
    for path in sys.argv[1:]:
        hours = collections.Counter()
        attempts = collections.Counter()
        models = collections.Counter()
        codes = collections.Counter()
        kinds = collections.Counter()
        msgs = {}
        total = 0
        max_attempts = collections.Counter()
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                if '"model.request.failed"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                except Exception:  # noqa: BLE001
                    continue
                ctx = rec.get("context") or {}
                status, code, msg = find_status(rec)
                if status != 429:
                    continue
                total += 1
                ts = datetime.strptime(rec["timestamp"][:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).astimezone(tz)
                hours[ts.strftime("%H")] += 1
                attempts[ctx.get("attempt")] += 1
                models[ctx.get("modelId")] += 1
                max_attempts[ctx.get("maxAttempts")] += 1
                kinds["subagent" if "sess_subagent" in str(rec.get("sessionId")) else "main"] += 1
                key = str(code)
                codes[key] += 1
                if msg and key not in msgs:
                    msgs[key] = msg[:110]
        print("== %s: failed attempts with 429 = %d" % (path.replace("\\", "/").split("/")[-1], total))
        print("   by local hour: " + " ".join("%s:%d" % (h, c) for h, c in sorted(hours.items())))
        print("   main/subagent: %s   maxAttempts: %s" % (dict(kinds), dict(max_attempts)))
        print("   by attempt#: " + " ".join("#%s:%d" % (a, c) for a, c in sorted(attempts.items(), key=lambda x: (x[0] is None, x[0]))))
        print("   models: " + ", ".join("%s=%d" % (m, c) for m, c in models.most_common()))
        print("   codes: " + ", ".join("%s=%d" % (c, n) for c, n in codes.most_common()))
        for c, m in msgs.items():
            print("   msg[%s]: %s" % (c, m))


if __name__ == "__main__":
    main()
