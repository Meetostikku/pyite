#!/bin/sh
# Reference solution, ticket 1: the impact starts at cust1's first failed probe (Prometheus), not at the page. Fixes
# the impact-start row and its source, and the duration in Summary and Impact, in postmortems/CHG-1014.md on netops/ops
# main, as you. Safe to run twice: the second run writes the same text.
echo "solution: pm-troubleshooting, task 1/3 (mon.sh on mon)"
set -eu
python3 - <<'PY'
import base64, datetime as dt, json, re, urllib.parse, urllib.request
G = "http://192.168.0.11:3000/api/v1/repos/netops/ops"
AUTH = "Basic " + base64.b64encode(b"you:you-lab-pw1").decode()   # the lab's test account for you


import pathlib, socket, time, urllib.error
END = time.time() + 1200   # every wait and retry here, inside labctl's limit for a host step (#2006)


def req(method, path, body=None, tries=4):
    """One Gitea API call: up to 60 s a try, up to `tries` tries while time is left; then stop, naming the call. On a
    slow Windows machine one call took over 15 s and the old single try ended the script with a traceback (#2006)."""
    for n in range(1, tries + 1):
        r = urllib.request.Request(G + path, method=method, data=json.dumps(body).encode() if body else None,
                                   headers={"Authorization": AUTH, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(r, timeout=60) as f:
                return json.loads(f.read().decode() or "null")
        except urllib.error.HTTPError:
            raise
        except (urllib.error.URLError, socket.timeout, TimeoutError, ConnectionError) as e:
            print(f"solution: {method} {G + path}: try {n} of {tries}: {e}", flush=True)
            if n == tries or time.time() > END:
                raise SystemExit(f"solution: gave up: Gitea did not answer {method} {G + path} ({e})")
            time.sleep(5)


while True:   # the review (pm-tshoot-seed) and the replay's second incident come first
    try:
        if pathlib.Path("/var/lib/pm-tshoot/done").exists() and any(
                i["title"] == "Shop down for customers behind isp1, again"
                for i in req("GET", "/issues?type=issues&state=closed&labels=incident&limit=50", tries=1)):
            break
    except SystemExit as e:   # a slow answer while waiting is "not yet"
        print(e, flush=True)
    if time.time() > END:
        raise SystemExit("solution: gave up waiting for the lab (the replay or the seed) after 1200 s; see its log")
    time.sleep(2)
f = req("GET", "/contents/postmortems/CHG-1014.md")
text = base64.b64decode(f["content"]).decode()
# what cust1 saw: its shop probe in Prometheus, one sample a second, from just before the timeline's deploy
UTC = dt.timezone.utc
dep = dt.datetime.strptime(re.search(r"^\| deployed \| ([\d-]+ [\d:]+) \|", text, re.M).group(1),
                           "%Y-%m-%d %H:%M:%S").replace(tzinfo=UTC)
q = urllib.parse.urlencode({"query": 'ops_probe_success{target="shop",customer="cust1"}', "step": 1,
                            "start": dep.timestamp() - 5, "end": dt.datetime.now(UTC).timestamp()})
with urllib.request.urlopen("http://127.0.0.1:9090/api/v1/query_range?" + q, timeout=15) as r:
    vals = json.loads(r.read().decode())["data"]["result"][0]["values"]
down = next(float(a) for a, v in vals if v == "0")
up = next(float(a) for a, v in vals if v == "1" and float(a) > down + 5)
t = {"impact-start": dt.datetime.fromtimestamp(down, UTC), "impact-end": dt.datetime.fromtimestamp(up, UTC)}
start = t["impact-start"].strftime("%Y-%m-%d %H:%M:%S")
text = re.sub(r"^\| impact-start \|[^|]*\|([^|]*)\|[^|]*\|",
              lambda m: f"| impact-start | {start} |{m.group(1)}| Prometheus: cust1's shop probe, first 0 |", text, flags=re.M)
dur = round((t["impact-end"] - t["impact-start"]).total_seconds() / 60, 1)
text = re.sub(r"For [\d.]+ minutes", f"For {dur} minutes", text)
text = re.sub(r"from \d\d:\d\d:\d\d to (\d\d:\d\d:\d\d) UTC, [\d.]+ minutes",
              lambda m: f"from {start[11:]} to {m.group(1)} UTC, {dur} minutes", text)
try:
    req("PUT", "/contents/postmortems/CHG-1014.md", {"content": base64.b64encode(text.encode()).decode(), "branch": "main",
        "sha": f["sha"], "message": "postmortems/CHG-1014: impact from cust1's first failed probe, not from the page"},
        tries=1)
except (SystemExit, urllib.error.HTTPError) as e:   # a slow PUT may still have landed: read the file back
    print(f"solution: the PUT did not answer cleanly ({e}); reading postmortems/CHG-1014.md back", flush=True)
    if base64.b64decode(req("GET", "/contents/postmortems/CHG-1014.md")["content"]).decode() != text:
        raise SystemExit("solution: gave up: postmortems/CHG-1014.md on main is not the fixed text")
print(f"impact: {start[11:]} to {t['impact-end']:%H:%M:%S} UTC, {dur} minutes")
PY
