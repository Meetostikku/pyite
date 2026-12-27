#!/bin/bash
# ctl: your workstation on the ops LAN (192.168.0.10). Git, Python, curl and jq are in the image (pyite/auto). This
# script sets your Git identity and Gitea login (user you), clones netops/ops and netops/network into /root once
# Gitea is up, and installs netops-deploy from it, the deploy tool the deploy window runs (pm-review-actions
# rehearses a change with it), check-rehearsal, which one of pm-review-actions' checks runs, and pm-rehearsed, which
# one of pm-troubleshooting's checks runs.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

git config --global user.name you
git config --global user.email you@copperleaf.test
git config --global init.defaultBranch main
git config --global pull.rebase false
printf 'user: you\npassword: you-lab-pw1\n' > /root/gitea-login.txt   # a test credential for this lab only
chmod 600 /root/gitea-login.txt
cat > /usr/local/bin/check-rehearsal <<'EOF_REHEARSAL'
#!/usr/bin/env python3
"""check-rehearsal: did a rehearsal of CHG-1014's merge, with cust1 in its checks, fire and put main back? (pm-review-actions)"""
import json
import subprocess

m = subprocess.run("cd /root/network && git fetch -q && git log origin/main --format='%H %s'", shell=True,
                   capture_output=True, text=True).stdout
sha = next((l.split()[0][:10] for l in m.splitlines() if "Merge pull request 'CHG-1014" in l), None)
runs, cur = [], None
try:
    for line in open("/var/log/deploy.log"):
        e = json.loads(line)
        if e["event"] == "start":
            cur = {"start": e, "events": []}
            runs.append(cur)
        elif cur:
            cur["events"].append(e)
except FileNotFoundError:
    pass
ok = False
for r in runs:
    s = r["start"]
    if s.get("mode") != "rehearsal" or s.get("commit") != sha:
        continue
    ev = {e["event"]: e for e in r["events"]}
    caught = ("cust1" in ev.get("postcheck", {}).get("down", "")) or (
        ev.get("trigger", {}).get("result") == "fired" and "cust1" in ev["trigger"].get("why", ""))
    if caught and ev.get("end", {}).get("result") == "rolled back" and ev.get("rollback", {}).get("result") == "applied":
        ok = True
print("correct: the rehearsal caught CHG-1014 from cust1 and put main back" if ok
      else f"not yet: no rehearsal of CHG-1014's merge ({sha}) that caught it from cust1 and rolled back")
EOF_REHEARSAL
chmod 755 /usr/local/bin/check-rehearsal
cat > /usr/local/bin/pm-rehearsed <<'EOF_REHEARSED'
#!/usr/bin/env python3
"""pm-rehearsed: since the change checks last changed on main, did a rehearsal of CHG-1019's merge, judged by main's
checks, catch it from cust1 and put main back? Reads /var/log/deploy.log on ctl (netops-deploy). (pm-troubleshooting)"""
import datetime as dt
import json
import subprocess


def at(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00"))


def git(cmd):
    return subprocess.run(f"cd /root/network && {cmd}", shell=True, capture_output=True, text=True).stdout


git("git fetch -q")
sha = next((l.split()[0][:10] for l in git("git log origin/main --format='%H %s'").splitlines()
            if "Merge pull request 'CHG-1019" in l), None)
last = git("git log -1 --first-parent --format=%cI origin/main -- checks/change-checks.yaml").strip()
runs, cur = [], None
try:
    for line in open("/var/log/deploy.log"):
        e = json.loads(line)
        if e["event"] == "start":
            cur = {"start": e, "events": []}
            runs.append(cur)
        elif cur:
            cur["events"].append(e)
except FileNotFoundError:
    pass
ok = False
for r in runs:
    s = r["start"]
    if s.get("mode") != "rehearsal" or s.get("commit") != sha or not last or at(s["ts"]) < at(last):
        continue
    ev = {e["event"]: e for e in r["events"]}
    caught = ("cust1" in ev.get("postcheck", {}).get("down", "")) or (
        ev.get("trigger", {}).get("result") == "fired" and "cust1" in ev["trigger"].get("why", ""))
    if caught and ev.get("end", {}).get("result") == "rolled back" and ev.get("rollback", {}).get("result") == "applied":
        ok = True
print("correct: a rehearsal of CHG-1019 against main's checks was stopped and rolled back" if ok
      else f"not yet: no rehearsal on ctl of CHG-1019's merge ({sha}), since the checks last changed on main, that the "
           "checks stopped and rolled back")
EOF_REHEARSED
chmod 755 /usr/local/bin/pm-rehearsed

(
  # wait until git's seed has pushed both repositories (the deploy tool is in netops/network's third commit)
  for i in $(seq 1200); do curl -sf --max-time 20 --retry 3 -u you:you-lab-pw1 http://git:3000/api/v1/repos/netops/network/contents/tools/netops-deploy.py \
      >/dev/null 2>&1 && curl -sf --max-time 20 --retry 3 -u you:you-lab-pw1 http://git:3000/api/v1/repos/netops/ops/contents/postmortems/TEMPLATE.md \
      >/dev/null 2>&1 && break; [ $i = 1200 ] && { echo "ctl: gave up after 20 min waiting for git's seed (netops/network and netops/ops)" >&2; exit 1; }; sleep 1; done
  echo "ctl: step 1/3, git's seed is done"
  mkdir -p /root/.config/gitea && umask 077
  [ -s /root/.config/gitea/token ] || curl -sf --max-time 20 --retry 3 -u you:you-lab-pw1 -H 'Content-Type: application/json' \
    -X POST http://git:3000/api/v1/users/you/tokens -d '{"name":"ctl","scopes":["write:repository","write:issue","read:user","read:organization"]}' \
    | jq -r .sha1 > /root/.config/gitea/token
  umask 022
  # Git over HTTP with the token, so pushes need no password prompt
  printf 'http://you:%s@git:3000\n' "$(cat /root/.config/gitea/token)" > /root/.git-credentials && chmod 600 /root/.git-credentials
  git config --global credential.helper store
  for r in ops network; do
    for i in $(seq 120); do [ -d /root/$r/.git ] && break; git clone -q http://git:3000/netops/$r.git /root/$r 2>/dev/null || sleep 2; done
    [ -d /root/$r/.git ] || { echo "ctl: gave up cloning netops/$r after 4 min" >&2; exit 1; }
  done
  echo "ctl: step 2/3, netops/ops and netops/network cloned into /root"
  # the deploy tool, from the repository (tools/netops-deploy.py), as the deploy window runs it
  install -m 755 /root/network/tools/netops-deploy.py /usr/local/bin/netops-deploy
  echo "ctl: step 3/3, netops-deploy installed"
) >/var/log/ctl-init.log 2>&1 &
true
