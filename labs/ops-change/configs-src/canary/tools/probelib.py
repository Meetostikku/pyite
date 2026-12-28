"""Loss from probe-history's record (/var/log/probe-history.jsonl): shared by chg-watch and chg-check."""
import json

LOG = "/var/log/probe-history.jsonl"


def rows(since=0.0, until=None):
    out = []
    try:
        with open(LOG) as f:
            for line in f:
                r = json.loads(line)
                if r.get("target") and r["t"] >= since and (until is None or r["t"] <= until):
                    out.append(r)
    except FileNotFoundError:
        pass
    return out


def loss(rs, customer, target="shop"):
    """(failed probes, probes, loss in %) between the first and the last line of one customer and target."""
    mine = [r for r in rs if r["customer"] == customer and r["target"] == target]
    if len(mine) < 2:
        return 0, 0, 0.0
    probes = mine[-1]["probes"] - mine[0]["probes"]
    failed = mine[-1]["failures"] - mine[0]["failures"]
    if probes <= 0:          # ops-probe restarted: its counters began again
        return 0, 0, 0.0
    return failed, probes, round(100.0 * failed / probes, 1)


def worst_window(rs, customer, target="shop", seconds=30):
    """The highest loss over any window of `seconds` in rs, and when that window ended."""
    mine = [r for r in rs if r["customer"] == customer and r["target"] == target]
    best, at, j = 0.0, None, 0
    for i, r in enumerate(mine):
        while mine[j]["t"] < r["t"] - seconds:
            j += 1
        p = r["probes"] - mine[j]["probes"]
        if p >= seconds * 0.8:
            pct = 100.0 * (r["failures"] - mine[j]["failures"]) / p
            if pct > best:
                best, at = pct, r["ts"]
    return round(best, 1), at
