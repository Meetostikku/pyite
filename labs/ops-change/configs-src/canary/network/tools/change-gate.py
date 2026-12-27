#!/usr/bin/env python3
"""change-gate.py: may this commit reach the routers? The pipeline's first job asks it (lab module ops-change).

  python3 tools/change-gate.py pr      the pull request under test (its description from PR_BODY)
  python3 tools/change-gate.py push    the commit pushed to main (its pull request is looked up in Gitea)

It passes when:
  1. the pull request's description names a change request on a line of its own: Change: ops/tracker#N
  2. that change request is open and carries chg:approved (a reviewed normal change), chg:standard (from the
     standard change template) or chg:emergency
  3. no change freeze in change/freeze.yaml is on now, unless the change is an emergency one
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
print(f"OK: ops/tracker#{n} is {kind}, and no freeze stops it")
