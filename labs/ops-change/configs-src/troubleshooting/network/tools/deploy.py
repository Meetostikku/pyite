#!/usr/bin/env python3
"""deploy.py: send routers/<router>.conf to each router's deploy API (netapply, port 8080 on the ops LAN).

  python3 tools/deploy.py check     dry run on every router: FRR must accept it; prints what would change
  python3 tools/deploy.py apply     apply it on every router, tagged with the commit (GITEA_SHA)
  python3 tools/deploy.py status    the commit each router applied last, and whether it is drained

The token comes from DEPLOY_TOKEN (an Actions secret). netapply applies only the difference, and leaves a drain as
it finds it."""
import json
import os
import pathlib
import sys
import urllib.error
import urllib.request

ROUTERS = {"edge1": "192.168.0.1", "edge2": "192.168.0.2", "core1": "192.168.0.3", "core2": "192.168.0.4"}
root = pathlib.Path(__file__).resolve().parent.parent
token = os.environ.get("DEPLOY_TOKEN", "")
commit = os.environ.get("GITEA_SHA", "unknown")


def call(addr, method, path, body=None):
    req = urllib.request.Request(f"http://{addr}:8080{path}", method=method, data=body.encode() if body else None,
                                 headers={"Authorization": "Bearer " + token, "Content-Type": "text/plain"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except OSError as e:
        return 0, f"can't reach {addr}: {e}"


action = sys.argv[1] if len(sys.argv) > 1 else "status"
failed = False
for name, addr in ROUTERS.items():
    if action == "status":
        code, text = call(addr, "GET", "/status")
        print(f"== {name}: {text if code == 200 else code}")
        continue
    conf = (root / "routers" / f"{name}.conf").read_text()
    code, text = call(addr, "POST", "/check" if action == "check" else f"/apply?commit={commit}", conf)
    print(f"== {name}: {action} -> {code}\n{text}")
    failed |= code != 200
sys.exit(1 if failed else 0)
