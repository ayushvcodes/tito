"""What each Claude Code call made by the helper used, one JSON line per call.

Every `claude -p` call ends with a result message that says what it used: tokens, cost and time.
Before this, the helper kept only the answer text, and it runs Claude Code with
--no-session-persistence, so nothing kept a record of usage (27 Nov). Now each result message
adds one line to ~/.tito/usage.jsonl.

"cost" is Claude Code's own figure (total_cost_usd), at the price "costBasis" names. "list"
means public API prices: on a Pro or Max plan nothing is billed, and the figure is how much of
the plan the call used, priced in dollars. Figures are stored exactly as reported, never rounded.

Totals: python3 usage.py               (today, the last 7 days, the last 30 days, all time)
        python3 usage.py --days 3      (the last 3 days and all time)
        python3 usage.py --since 2026-11-20
"""
import argparse
import datetime
import decimal
import json
import os
import threading

import prices

PATH = os.path.join(os.path.expanduser("~"), ".tito", "usage.jsonl")
_lock = threading.Lock()


def entry(result, purpose, model, **extra):
    """One log line from a result message, or None when the message isn't a result."""
    if not isinstance(result, dict) or result.get("type", "result") != "result":
        return None
    usage = result.get("usage") or {}
    models = result.get("modelUsage") or {}
    bases = {m.get("costBasis") for m in models.values() if isinstance(m, dict)} - {None}
    line = {
        "at": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "purpose": purpose,
        "model": model,
        "models": sorted(models),
        "ok": not result.get("is_error") and result.get("subtype") in (None, "success"),
        "cost": result.get("total_cost_usd"),
        "costBasis": bases.pop() if len(bases) == 1 else (sorted(bases) or None),
        "input": usage.get("input_tokens", 0),
        "output": usage.get("output_tokens", 0),
        "cacheWrite": usage.get("cache_creation_input_tokens", 0),
        "cacheRead": usage.get("cache_read_input_tokens", 0),
        "ms": result.get("duration_ms"),
        "turns": result.get("num_turns"),
    }
    line.update({k: v for k, v in extra.items() if v is not None})
    return line


def stopped_entry(requests, purpose, model, **extra):
    """A line for a call that ended without a result (Tito stopped it, or Claude Code died).
    Its tokens are the ones each request reported while streaming; its cost is estimated from
    prices.py and marked "estimated". cost is None when a model isn't in the price table, or
    when no request had started."""
    sums = {"input_tokens": 0, "output_tokens": 0, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0}
    cost, models = decimal.Decimal(0), set()
    for request in requests or []:
        used = request.get("usage") or {}
        for key in sums:
            sums[key] += int(used.get(key) or 0)
        if request.get("model"):
            models.add(request["model"])
        priced = prices.request_cost(request.get("model"), used)
        cost = None if priced is None or cost is None else cost + priced
    if not requests:
        cost = None
    line = {
        "at": datetime.datetime.now().astimezone().isoformat(timespec="seconds"),
        "purpose": purpose, "model": model, "models": sorted(models), "ok": False,
        "cost": float(cost) if cost is not None else None, "estimated": True, "costBasis": "list",
        "input": sums["input_tokens"], "output": sums["output_tokens"],
        "cacheWrite": sums["cache_creation_input_tokens"], "cacheRead": sums["cache_read_input_tokens"],
        "ms": None, "turns": len(requests or []),
    }
    line.update({k: v for k, v in extra.items() if v is not None})
    return line


def record(result, purpose, model, path=None, requests=None, **extra):
    """Appends one line for this call: from its result message when there is one, else an
    estimate from the requests seen while it streamed. Never raises: a failed write mustn't
    cost an answer."""
    line = entry(result, purpose, model, **extra)
    if line is None:
        line = stopped_entry(requests, purpose, model, **extra)
    if line is None:
        return None
    path = path or PATH
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with _lock, open(path, "a") as f:
            f.write(json.dumps(line) + "\n")
    except OSError:
        return None
    return line


def read(path=None):
    lines = []
    try:
        with open(path or PATH) as f:
            for raw in f:
                try:
                    lines.append(json.loads(raw))
                except ValueError:
                    continue
    except OSError:
        pass
    return lines


def totals(lines):
    """Sums for a set of lines, overall and by purpose (ask, index, overview)."""
    def add(into, line):
        into["calls"] += 1
        into["cost"] += decimal.Decimal(str(line.get("cost") or 0))
        if line.get("estimated"):
            into["estimatedCost"] += decimal.Decimal(str(line.get("cost") or 0))
        if line.get("cost") is None:
            into["unpriced"] += 1
        for key in ("input", "output", "cacheWrite", "cacheRead"):
            into[key] += line.get(key) or 0
        into["failed"] += 0 if line.get("ok", True) else 1

    blank = lambda: {"calls": 0, "failed": 0, "cost": decimal.Decimal(0), "estimatedCost": decimal.Decimal(0), "unpriced": 0, "input": 0, "output": 0, "cacheWrite": 0, "cacheRead": 0}
    total, by_purpose = blank(), {}
    for line in lines:
        add(total, line)
        add(by_purpose.setdefault(line.get("purpose") or "other", blank()), line)
    return total, by_purpose


def since(lines, start):
    """Lines at or after `start` (an aware datetime)."""
    kept = []
    for line in lines:
        try:
            if datetime.datetime.fromisoformat(line["at"]) >= start:
                kept.append(line)
        except (KeyError, ValueError, TypeError):
            continue
    return kept


def periods(now, days=None, start=None):
    """(label, start) pairs: the asked-for period, or today and the last 7 and 30 days."""
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    if start is not None:
        return [("Since {}".format(start.date().isoformat()), start)]
    if days is not None:
        return [("Last {} day{}".format(days, "" if days == 1 else "s"), now - datetime.timedelta(days=days))]
    return [("Today", midnight), ("Last 7 days", now - datetime.timedelta(days=7)),
            ("Last 30 days", now - datetime.timedelta(days=30))]


def money(value):
    # Exact: summed as decimals, so the total has the digits Claude Code reported, no float noise.
    return "$" + exact(value)


def report(lines, now=None, days=None, start=None, path=None):
    now = now or datetime.datetime.now().astimezone()
    out = []
    bases = sorted({str(l.get("costBasis")) for l in lines if l.get("costBasis")})
    for label, begin in periods(now, days, start) + [("All time", None)]:
        chosen = lines if begin is None else since(lines, begin)
        total, by_purpose = totals(chosen)
        out.append("{}: {} calls, {}{}{}{}".format(
            label, total["calls"], money(total["cost"]),
            ", {} failed".format(total["failed"]) if total["failed"] else "",
            ", of which {} estimated".format(money(total["estimatedCost"])) if total["estimatedCost"] else "",
            ", {} not priced".format(total["unpriced"]) if total["unpriced"] else ""))
        for purpose, t in sorted(by_purpose.items()):
            out.append("  {}: {} calls, {} ({} in, {} out, {} cache write, {} cache read tokens)".format(
                purpose, t["calls"], money(t["cost"]), t["input"], t["output"], t["cacheWrite"], t["cacheRead"]))
    if lines:
        out.append("Logged since {}. Cost basis: {}.".format(lines[0].get("at"), ", ".join(bases) or "not reported"))
    else:
        out.append("Nothing logged yet ({}).".format(path or PATH))
    return "\n".join(out)


def exact(value):
    """A decimal as plain text with every digit it has ("0.00118489"), for the app to format."""
    return format(value.normalize(), "f") if value else "0"


def summary(lines, now=None):
    """What the app's Usage tab shows: per period, answers and code refreshes, with what each
    was worth. The sandboxed app can't read ~/.tito, so the helper writes this into the folder
    it shares with the app. Costs are exact decimal text; the app picks how many digits to show."""
    now = now or datetime.datetime.now().astimezone()
    out = []
    for label, begin in periods(now) + [("All time", None)]:
        total, by = totals(lines if begin is None else since(lines, begin))
        blank = {"calls": 0, "failed": 0, "cost": decimal.Decimal(0)}
        asks = by.get("ask", blank)
        refresh = [by.get(k, blank) for k in by if k != "ask"]
        refresh_cost = sum((t["cost"] for t in refresh), decimal.Decimal(0))
        out.append({"label": label, "answers": asks["calls"], "refreshes": sum(t["calls"] for t in refresh),
                    "failed": asks["failed"] + sum(t["failed"] for t in refresh),
                    "answersCost": exact(asks["cost"]), "refreshesCost": exact(refresh_cost),
                    "cost": exact(asks["cost"] + refresh_cost),
                    # How much of "cost" is estimated (calls stopped before Claude reported one),
                    # and how many calls couldn't be priced at all.
                    "estimatedCost": exact(total["estimatedCost"]), "unpriced": total["unpriced"]})
    bases = sorted({str(l.get("costBasis")) for l in lines if l.get("costBasis")})
    return {"periods": out, "since": lines[0].get("at") if lines else None,
            "costBasis": ", ".join(bases) or None, "updatedAt": now.timestamp()}


def write_summary(target, path=None):
    """Writes summary() to `target` atomically. Never raises."""
    try:
        data = json.dumps(summary(read(path)))
        tmp = target + ".tmp"
        with open(tmp, "w") as f:
            f.write(data)
        os.replace(tmp, target)
    except OSError:
        pass


def main(argv=None):
    parser = argparse.ArgumentParser(description="Totals of Tito's Claude Code usage.")
    parser.add_argument("--days", type=int, help="the last N days, plus all time")
    parser.add_argument("--since", help="from this date (YYYY-MM-DD), plus all time")
    parser.add_argument("--file", default=PATH)
    args = parser.parse_args(argv)
    start = None
    if args.since:
        start = datetime.datetime.fromisoformat(args.since).astimezone()
    print(report(read(args.file), days=args.days, start=start, path=args.file))


if __name__ == "__main__":
    main()
