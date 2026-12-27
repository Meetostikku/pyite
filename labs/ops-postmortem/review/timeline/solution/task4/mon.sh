#!/bin/sh
# Reference solution, task 4: the '## Incident metrics' section of postmortems/CHG-1014.md, three intervals measured
# from impact-start in the timeline's own rows (time to detect: page, declare: declared, mitigate: mitigated),
# pushed to netops/ops main as you. Safe to run twice: the section is replaced, not added again.
echo "solution: pm-review-timeline, task 4/4 (mon.sh on mon)"
set -eu
python3 - <<'PY'
import base64, datetime as dt, json, re, sys, time, urllib.request
G = "http://192.168.0.11:3000/api/v1/repos/netops/ops"
AUTH = "Basic " + base64.b64encode(b"you:you-lab-pw1").decode()   # the lab's test account for you
WHAT = [("detect", "page"), ("declare", "declared"), ("mitigate", "mitigated")]


def req(method, path, body=None):
    r = urllib.request.Request(G + path, method=method, data=json.dumps(body).encode() if body else None,
                               headers={"Authorization": AUTH, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=15) as f:
            return json.loads(f.read().decode() or "null")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise


def rows(text):
    out = {}
    for l in text.splitlines():
        c = [x.strip() for x in l.strip().strip("|").split("|")]
        if len(c) >= 4 and c[1][:2] == "20":
            out[c[0]] = dt.datetime.strptime(c[1], "%Y-%m-%d %H:%M:%S")
    return out


for attempt in range(5):
    f = req("GET", "/contents/postmortems/CHG-1014.md")
    if not f:
        raise SystemExit("solution: no postmortems/CHG-1014.md yet (tasks 1 to 3 write it)")
    text = base64.b64decode(f["content"]).decode()
    r = rows(text)
    lines = [f"- time to {n}: {int((r[k] - r['impact-start']).total_seconds())} s (impact-start to {k})" for n, k in WHAT]
    sec = "## Incident metrics\n\n" + "\n".join(lines) + "\n"
    text = re.sub(r"\n*^## Incident metrics\s*\n.*?(?=^## |\Z)", "\n", text, flags=re.M | re.S).rstrip("\n")
    text += "\n\n" + sec
    try:
        req("PUT", "/contents/postmortems/CHG-1014.md", {"content": base64.b64encode(text.encode()).decode(),
            "branch": "main", "sha": f["sha"], "message": "postmortems/CHG-1014: incident metrics"})
    except urllib.error.HTTPError as e:
        print(f"solution: write refused (HTTP {e.code}), reading the file again", file=sys.stderr)
    time.sleep(1)
    back = req("GET", "/contents/postmortems/CHG-1014.md")
    if back and "## Incident metrics" in base64.b64decode(back["content"]).decode():
        break
else:
    raise SystemExit("solution: the metrics section did not stay in postmortems/CHG-1014.md after 5 writes")
print("\n".join(lines))
PY
