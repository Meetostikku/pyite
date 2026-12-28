#!/usr/bin/env python3
"""ticket-approved.py N ACTOR: may ACTOR run the real (not dry) edge-drain on ops/tracker#N?

Yes when the ticket is open and someone other than ACTOR added the label `approved` to it (its timeline says who).
OPS_TOKEN (an Actions secret) reads ops/tracker."""
import json
import os
import sys
import urllib.request

n, actor = sys.argv[1], sys.argv[2]
H = {"Authorization": "token " + os.environ.get("OPS_TOKEN", "")}


def get(path):
    with urllib.request.urlopen(urllib.request.Request("http://git:3000/api/v1/repos/ops/tracker" + path, headers=H),
                                timeout=15) as r:
        return json.loads(r.read())


issue = get(f"/issues/{n}")
labels = [l["name"] for l in issue.get("labels", [])]
print(f"ops/tracker#{n}: {issue['title']} [{issue['state']}] {', '.join(labels) or 'no labels'}")
if issue["state"] != "open":
    sys.exit(f"refused: ops/tracker#{n} is closed")
if "approved" not in labels:
    sys.exit(f"refused: ops/tracker#{n} has no label approved")
who = [e["user"]["login"] for e in get(f"/issues/{n}/timeline?limit=100")
       if e.get("type") == "label" and (e.get("label") or {}).get("name") == "approved" and e.get("body") == "1"]
if not who or who[-1] == actor:
    sys.exit(f"refused: approved was added by {who[-1] if who else 'nobody'}, the person running this ({actor}) can't approve their own work")
print(f"ok: approved by {who[-1]}, run by {actor}")
