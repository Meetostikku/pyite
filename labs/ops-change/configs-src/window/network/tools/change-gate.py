#!/usr/bin/env python3
"""change-gate.py: may this commit reach the routers? The pipeline's first job asks it (lab module ops-change).

  python3 tools/change-gate.py pr      the pull request under test (its description from PR_BODY)
  python3 tools/change-gate.py push    the commit pushed to main (its pull request is looked up in Gitea)

It passes when:
  1. the pull request's description names a change request on a line of its own: Change: ops/tracker#N
  2. that change request is open and carries chg:approved (a reviewed normal change), chg:standard (from the
     standard change template) or chg:emergency
  3. no change freeze in change/freeze.yaml is on now, unless the change is an emergency one
  4. no other open change request has a window that overlaps this one's and touches a router this one touches
     (the routers named in What changes, or a standard change's Edge field). A window is compared only when it is
     written as the form asks, "YYYY-MM-DD HH:MM-HH:MM UTC"; an emergency change is not compared.
OPS_TOKEN (an Actions secret) reads ops/tracker; GITEA_SHA and GITEA_TOKEN are set by the runner."""
import datetime
import json
import os
import pathlib
import re
import sys
import urllib.request

import yaml

API = "http://git:3000/api/v1"
OK_LABELS = ("chg:approved", "chg:standard", "chg:emergency")


def get(path, token):
    req = urllib.request.Request(API + path, headers={"Authorization": "token " + token})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read())


ROUTER = re.compile(r"\b(edge1|edge2|core1|core2)\b")
WINDOW = re.compile(r"(\d{4}-\d{2}-\d{2})\s+(\d{2}):(\d{2})\s*-\s*(\d{2}):(\d{2})\s+UTC")


def field(body, name):
    """One field of an issue form's body: the text under its "### Name" heading."""
    m = re.search(rf"(?ms)^###\s+{re.escape(name)}\s*$(.*?)(?=^###\s|\Z)", body or "")
    return m.group(1).strip() if m else ""


def window(body):
    """The Window field as (start, end) in UTC, or None when it isn't "YYYY-MM-DD HH:MM-HH:MM UTC"."""
    m = WINDOW.search(field(body, "Window"))
    if not m:
        return None
    day = datetime.date.fromisoformat(m.group(1))
    at = lambda h, mi: datetime.datetime(day.year, day.month, day.day, int(h), int(mi), tzinfo=datetime.timezone.utc)
    start, end = at(m.group(2), m.group(3)), at(m.group(4), m.group(5))
    return start, end if end > start else end + datetime.timedelta(days=1)   # 23:00-01:00 ends the next day


def routers(body):
    return set(ROUTER.findall(field(body, "What changes") + "\n" + field(body, "Edge")))


def fail(msg):
    print("REFUSED: " + msg)
    sys.exit(1)


mode = sys.argv[1] if len(sys.argv) > 1 else "pr"
ops = os.environ.get("OPS_TOKEN", "")
if mode == "pr":
    body = os.environ.get("PR_BODY", "")
else:
    sha = os.environ.get("GITEA_SHA", "")
    try:
        body = get(f"/repos/netops/network/commits/{sha}/pull", os.environ.get("GITEA_TOKEN", "") or ops).get("body", "")
    except OSError:
        fail(f"commit {sha[:10]} came to main without a pull request: every change goes through one")
m = re.search(r"(?im)^\s*Change:\s*ops/tracker#(\d+)\s*$", body or "")
if not m:
    fail("the pull request's description names no change request (a line 'Change: ops/tracker#N')")
n = int(m.group(1))
try:
    issue = get(f"/repos/ops/tracker/issues/{n}", ops)
except OSError as e:
    fail(f"can't read ops/tracker#{n}: {e}")
labels = [l["name"] for l in issue.get("labels", [])]
print(f"change request ops/tracker#{n}: {issue['title']} [{issue['state']}] {', '.join(labels)}")
if issue["state"] != "open":
    fail(f"ops/tracker#{n} is closed: a closed change can't deploy anything more")
kind = next((l for l in OK_LABELS if l in labels), None)
if not kind:
    fail(f"ops/tracker#{n} is not approved (none of {', '.join(OK_LABELS)})")
now = datetime.datetime.now(datetime.timezone.utc)
cal = yaml.safe_load(pathlib.Path("change/freeze.yaml").read_text()) or {}
for f in cal.get("freezes") or []:
    start = datetime.datetime.fromisoformat(str(f["start"]).replace("Z", "+00:00"))
    end = datetime.datetime.fromisoformat(str(f["end"]).replace("Z", "+00:00"))
    if start <= now < end:
        allowed = [f"chg:{a}" for a in f.get("allow", [])]
        if kind in allowed:
            print(f"freeze '{f['name']}' is on until {f['end']}, and {kind} may deploy during it")
        else:
            fail(f"change freeze '{f['name']}' is on ({f['start']} to {f['end']}): {f.get('reason', '')}")
mine, touched = window(issue.get("body")), routers(issue.get("body"))
if kind == "chg:emergency":
    print("an emergency change: not compared with the change calendar")
elif not mine:
    print(f"ops/tracker#{n}'s window isn't written as YYYY-MM-DD HH:MM-HH:MM UTC: it can't be compared with other changes")
else:
    w = lambda x: f"{x[0]:%Y-%m-%d %H:%M}-{x[1]:%H:%M} UTC"
    print(f"window {w(mine)}, touches {', '.join(sorted(touched)) or 'no router'}")
    for o in get("/repos/ops/tracker/issues?state=open&type=issues&labels=change&limit=50", ops):
        theirs = window(o.get("body"))
        if o["number"] == n or not theirs:
            continue
        shared = touched & routers(o.get("body"))
        if shared and mine[0] < theirs[1] and theirs[0] < mine[1]:
            fail(f"ops/tracker#{n}'s window ({w(mine)}) overlaps ops/tracker#{o['number']} ({o['title']}, {w(theirs)}), "
                 f"open, which also touches {', '.join(sorted(shared))}: move one of the two windows")
print(f"OK: ops/tracker#{n} is {kind}, no freeze stops it, and no open change collides with it")
