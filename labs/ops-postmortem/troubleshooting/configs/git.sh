#!/bin/bash
# git: Copperleaf's Gitea (192.168.0.11:3000), as the team left it the morning after CHG-1014's incident.
#   netops/network  the routers' configurations, the change checks (checks/change-checks.yaml), runbooks and their
#                   lint; its history holds CHG-1014 (sam's change, reviewed by jo, merged last night)
#   netops/ops      the team's tracker (change requests, incidents, postmortems, actions, problems), the
#                   postmortem template and its blameless-language lint (tools/pm-lint.py)
# Then it starts the colleagues (pyite-bots: sam, priya, jo, lee) and pm-replay, which runs CHG-1014's deploy and
# the incident on the live network, so every record the postmortem reads is real (about 4 minutes; /var/log/pm-replay.log).
# lab setup plumbing (#1937): the bounded Gitea wait, checked API calls and /var/log/pyite-setup.log, shared
# by every Gitea lab (images/auto/gitea-setup.sh)
. /usr/local/lib/pyite/gitea-setup.sh
gitea_setup_begin
ip addr add 192.168.0.11/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

GITEA=$(command -v gitea || echo /usr/local/bin/gitea)
g() { runuser -u git -- "$GITEA" --config /etc/gitea/app.ini --work-path /var/lib/gitea "$@"; }   # Gitea refuses root
mkdir -p /etc/gitea /var/lib/gitea/custom /var/lib/gitea/data /var/lib/gitea/log
chown -R git:git /var/lib/gitea && chmod 750 /var/lib/gitea

# app.ini: written here, so Gitea's web installer never runs (INSTALL_LOCK). Each key is in Gitea's configuration
# cheat sheet (docs.gitea.com/administration/config-cheat-sheet).
cat > /etc/gitea/app.ini <<INI
APP_NAME = Copperleaf Gitea
RUN_USER = git
RUN_MODE = prod
WORK_PATH = /var/lib/gitea

[server]
HTTP_ADDR = 0.0.0.0
HTTP_PORT = 3000
; the address clones, links and the runner use; the lab names this node git
ROOT_URL = http://git:3000/
; no CDN for the web pages' files and no Gravatar for avatars: nothing is fetched from the internet
OFFLINE_MODE = true
; Git over HTTP only, with access tokens; no SSH server
DISABLE_SSH = true
LFS_START_SERVER = false

[database]
DB_TYPE = sqlite3
PATH = /var/lib/gitea/data/gitea.db

[security]
; the configuration is final: the web installer is never offered
INSTALL_LOCK = true
SECRET_KEY = $(runuser -u git -- "$GITEA" generate secret SECRET_KEY)
INTERNAL_TOKEN = $(runuser -u git -- "$GITEA" generate secret INTERNAL_TOKEN)

[service]
; accounts are made by the administrator, never by visitors
DISABLE_REGISTRATION = true

[repository]
DEFAULT_BRANCH = main
DEFAULT_PRIVATE = private
DISABLE_MIGRATIONS = true

; no check for a newer Gitea release (it would ask dl.gitea.com)
[cron.update_checker]
ENABLED = false

[oauth2]
; Gitea as a sign-in provider for other applications: not used here
ENABLED = false
JWT_SECRET = $(runuser -u git -- "$GITEA" generate secret JWT_SECRET)

[mailer]
ENABLED = false

[packages]
ENABLED = false

; Gitea Actions: workflows in .gitea/workflows run on registered runners. An action named in a uses: line without
; a host would be fetched from this Gitea (self), never from github.com; this lab's workflows use none.
[actions]
ENABLED = true
DEFAULT_ACTIONS_URL = self

[log]
MODE = console
LEVEL = Warn
INI
chown root:git /etc/gitea /etc/gitea/app.ini && chmod 750 /etc/gitea && chmod 640 /etc/gitea/app.ini

# Gitea as a systemd service: the image's gitea.service (left disabled there) runs
# /usr/local/bin/gitea web --config /etc/gitea/app.ini as the git account, in /var/lib/gitea.
systemctl start gitea.service
gitea_wait

# Accounts, made with Gitea's own command line as the git account. Test passwords for this lab only.
#   you    the learner: on call, the incident commander of CHG-1014's incident, now the postmortem's owner
#   sam    network engineer; wrote CHG-1014       priya  the shop's service owner
#   jo     on-call partner; reviewed CHG-1014     lee    the team's manager
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@copperleaf.test --must-change-password=false
for u in you sam priya jo lee; do
  g admin user create --username $u --password $u-lab-pw1 --email $u@copperleaf.test --must-change-password=false
done
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
for u in you sam priya jo lee; do
  g admin user generate-access-token --username $u --token-name lab --scopes write:repository,write:issue,read:user,read:organization --raw > /root/.gitea-$u-token
done
umask 022


# The lab's files: the seed program, the deploy tool, the replay, the colleagues' rules, the earlier issues, and
# the documents the repositories start with. Each is written here, then used below.
mkdir -p /pyite-files
cat > /pyite-files/seed.py <<'EOF_SEED_PY'
#!/usr/bin/env python3
"""seed.py: Copperleaf's Gitea as the team left it the evening before CHG-1014 was deployed (ops-postmortem).

Runs once on git from git.sh, after Gitea is up and the accounts and tokens exist. It makes:
  netops/network  the routers' configurations (each router's start configuration, read from its deploy API), the
                  change checks, the runbook lint and one runbook, with the team's history; then CHG-1014: sam's
                  commit on a branch, a pull request, jo's approval, and the merge, dated last night
  netops/ops      the tracker: labels, the postmortem template and its lint, three earlier incidents (closed) and
                  the change request CHG-1014
Dates in the history are set relative to today, in the shop's time zone (US Central), and the earlier issues'
dates are written into Gitea's database afterwards (Gitea's API always stamps "now").
"""
import base64
import datetime
import json
import os
import pathlib
import sqlite3
import subprocess
import time

import requests

API = "http://127.0.0.1:3000/api/v1"
TOK = {u: pathlib.Path(f"/root/.gitea-{u}-token").read_text().strip() for u in ("admin", "you", "sam", "priya", "jo", "lee")}
CENTRAL = datetime.timezone(datetime.timedelta(hours=-6), "CST")   # December: US Central standard time, UTC-6
NOW = datetime.datetime.now(CENTRAL)
TODAY = NOW.date()


def day(days_ago, hhmm):
    h, m = map(int, hhmm.split(":"))
    return datetime.datetime.combine(TODAY - datetime.timedelta(days=days_ago), datetime.time(h, m), CENTRAL)


def api(method, path, user="admin", **kw):
    r = requests.request(method, API + path, headers={"Authorization": "token " + TOK[user]}, timeout=30, **kw)
    if not r.ok:
        print(f"{method} {path} as {user}: {r.status_code} {r.text[:300]}")
    return r.json() if r.content and r.headers.get("content-type", "").startswith("application/json") else None


def sh(*cmd, cwd=None, env=None):
    e = dict(os.environ)
    e.update(env or {})
    subprocess.run(cmd, cwd=cwd, env=e, check=True, capture_output=True, text=True)


def commit(repo_dir, who, when, msg, *extra):
    stamp = when.isoformat()
    env = {"GIT_AUTHOR_NAME": who, "GIT_AUTHOR_EMAIL": f"{who}@copperleaf.test", "GIT_AUTHOR_DATE": stamp,
           "GIT_COMMITTER_NAME": who, "GIT_COMMITTER_EMAIL": f"{who}@copperleaf.test", "GIT_COMMITTER_DATE": stamp}
    sh("git", "add", "-A", cwd=repo_dir)
    sh("git", "commit", "-q", "-m", msg, *extra, cwd=repo_dir, env=env)


def write(base, rel, text):
    p = base / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)


# ---------------------------------------------------------------- organization, repositories, labels
api("POST", "/orgs", json={"username": "netops", "full_name": "Copperleaf network operations", "visibility": "private"})
owners = [t for t in api("GET", "/orgs/netops/teams") if t["name"] == "Owners"][0]["id"]
for u in ("you", "sam", "jo", "lee"):
    api("PUT", f"/teams/{owners}/members/{u}")
api("POST", "/orgs/netops/teams", json={"name": "service-owners", "permission": "write", "includes_all_repositories": True,
                                         "units": ["repo.code", "repo.issues", "repo.pulls"]})
so = [t for t in api("GET", "/orgs/netops/teams") if t["name"] == "service-owners"][0]["id"]
api("PUT", f"/teams/{so}/members/priya")
api("POST", "/orgs/netops/repos", json={"name": "network", "private": True,
                                        "description": "Copperleaf's routers: configurations, change checks, runbooks"})
api("POST", "/orgs/netops/repos", json={"name": "ops", "private": True,
                                        "description": "The team's tracker: changes, incidents, postmortems, actions, problems"})
# a pull request whose commits reach main by a push is shown as merged (CHG-1014's merge is pushed, dated last night)
api("PATCH", "/repos/netops/network", json={"autodetect_manual_merge": True, "default_merge_style": "merge"})

LABELS = [
    ("change", "1d76db", "a change request (CHG-...)"),
    ("incident", "b60205", "an incident: something users notice is broken now"),
    ("sev1", "b60205", "severity 1: the shop is down for everyone"),
    ("sev2", "d93f0b", "severity 2: the shop is down for some customers, or badly degraded"),
    ("sev3", "fbca04", "severity 3: a part of the shop is degraded, a workaround exists"),
    ("postmortem", "5319e7", "the review of an incident"),
    ("action", "0e8a16", "an action from a postmortem: an owner, a due date, an end you can check"),
    ("action-item", "bfdadc", "retired: the old name of action (the template says action since a month ago)"),
    ("kind:mitigate", "c2e0c6", "action: makes the next incident smaller or shorter"),
    ("kind:prevent", "c2e0c6", "action: stops the cause from happening again"),
    ("kind:detect", "c2e0c6", "action: we notice sooner"),
    ("kind:process", "c2e0c6", "action: a change to how we work (reviews, windows, on-call)"),
    ("problem", "006b75", "the unknown or known cause of one or more incidents"),
    ("known-error", "006b75", "a problem whose cause is known, with a documented workaround"),
]
for name, color, desc in LABELS:
    api("POST", "/repos/netops/ops/labels", json={"name": name, "color": "#" + color, "description": desc})
LID = {l["name"]: l["id"] for l in api("GET", "/repos/netops/ops/labels?limit=50")}

# ---------------------------------------------------------------- netops/network and its history
NET = pathlib.Path("/var/lib/pm-seed/network")
subprocess.run(["rm", "-rf", str(NET)])
NET.mkdir(parents=True)
sh("git", "init", "-q", "-b", "main", cwd=NET)
write(NET, "README.md", """# netops/network

Copperleaf Outfitters' routers: edge1 and edge2 (the Internet edges, eBGP to isp1 and isp2), core1 and core2 (the
site cores, with the shop's web1 and web2). `routers/<name>.conf` is each router's whole FRR configuration.

A change is a pull request that names its change request (CHG-... in netops/ops). After the merge, the deploy
window applies `main` to the router (`netops-deploy <router>` on git), then runs the change's post-check and
watches its rollback trigger, both from `checks/change-checks.yaml`.
""")
ADDR = {"edge1": "192.168.0.1", "edge2": "192.168.0.2", "core1": "192.168.0.3", "core2": "192.168.0.4"}
for r, a in ADDR.items():   # each router's start configuration, from its deploy API
    for _ in range(120):
        try:
            c = requests.get(f"http://{a}:8080/config", headers={"Authorization": "Bearer copperleaf-deploy-lab-5e2a"}, timeout=5)
            if c.ok:
                break
        except requests.RequestException:
            pass
        time.sleep(2)
    else:
        raise SystemExit("git: gave up waiting for the lab (the replay or the seed) after the loop's limit; see its log")
    write(NET, f"routers/{r}.conf", c.text)
commit(NET, "lee", day(52, "10:00"), "Copperleaf network: two edges, two cores, the shop LANs")

write(NET, "checks/change-checks.yaml", """# What every change on the routers is checked against (netops-deploy reads it after each deploy).
# A probe is a customer node of the monitoring (ops-probe, on mon's Prometheus): `shop` up from that customer.
precheck:
  probes: [cust2]          # before the change: the shop answers from these customers
postcheck:
  probes: [cust2]          # after the change: it still does
rollback_trigger:
  probes: [cust2]          # watched for `watch` seconds after the deploy
  loss_over: 0.2           # roll back when more than this share of the probes fail over `window`
  window: 10
  watch: 60
""")
commit(NET, "sam", day(34, "15:20"), "checks: pre-check, post-check and rollback trigger for every change\n\n"
       "The shop probe from cust2 (behind isp2) is the one monitoring has today.")

write(NET, "tools/rb-lint.py", pathlib.Path("/pyite-files/rb-lint.py").read_text())
write(NET, "tools/netops-deploy.py", pathlib.Path("/pyite-files/netops-deploy.py").read_text())
write(NET, "runbooks/README.md", """# Runbooks

One Markdown file per routine task. `python3 tools/rb-lint.py runbooks/<file>.md` checks its structure: the
sections Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation and Owner; every step a
numbered `### N. title` with its command and its expected output.
""")
write(NET, "runbooks/web-health.md", pathlib.Path("/pyite-files/runbook-web-health.md").read_text())
commit(NET, "jo", day(22, "11:05"), "runbooks: the structure lint and the web health runbook; tools: netops-deploy")

# CHG-1014: sam's change on a branch, a pull request, jo's approval, the merge (all dated last night)
sh("git", "checkout", "-q", "-b", "sam/chg-1014", cwd=NET)
conf = (NET / "routers/edge1.conf").read_text()
conf = conf.replace("! what we announce to the ISPs", "! CHG-1014: drop replies to the scanner 203.0.113.66\n"
                    "ip route 203.0.113.0/24 blackhole\n!\n! what we announce to the ISPs", 1)
(NET / "routers/edge1.conf").write_text(conf)
commit(NET, "sam", day(1, "21:32"), "edge1: null-route the scanner hitting the shop's login (CHG-1014)\n\n"
       "203.0.113.66 has been hammering /login since this afternoon (netops/ops#4).")
remote = f"http://admin:{'Admin-lab-pw1'}@127.0.0.1:3000/netops/network.git"
sh("git", "push", "-q", remote, "main", cwd=NET)
sh("git", "push", "-q", remote, "sam/chg-1014", cwd=NET)
pr = api("POST", "/repos/netops/network/pulls", "sam", json={
    "title": "CHG-1014: edge1: null-route the scanner hitting the shop's login", "head": "sam/chg-1014", "base": "main",
    "body": "Change request: netops/ops#4.\n\nOne static route on edge1 that drops our replies to the scanner, so its "
            "login attempts get nothing back. Pre-check and post-check: the shop answers from cust2."})
api("POST", f"/repos/netops/network/pulls/{pr['number']}/reviews", "jo",
    json={"event": "APPROVED", "body": "One line, a discard route like the aggregate's. Looks fine to me."})
sh("git", "checkout", "-q", "main", cwd=NET)
stamp = day(1, "21:40").isoformat()
sh("git", "merge", "-q", "--no-ff", "sam/chg-1014", "-m",
   f"Merge pull request 'CHG-1014: edge1: null-route the scanner hitting the shop's login' (#{pr['number']}) from sam/chg-1014 into main",
   cwd=NET, env={"GIT_AUTHOR_NAME": "jo", "GIT_AUTHOR_EMAIL": "jo@copperleaf.test", "GIT_AUTHOR_DATE": stamp,
                 "GIT_COMMITTER_NAME": "jo", "GIT_COMMITTER_EMAIL": "jo@copperleaf.test", "GIT_COMMITTER_DATE": stamp})
sh("git", "push", "-q", remote, "main", cwd=NET)
# main is protected from here on: changes by pull request (the learner may push to netops/ops directly)
api("POST", "/repos/netops/network/branch_protections", json={"rule_name": "main", "enable_push": False,
                                                              "required_approvals": 0})

# ---------------------------------------------------------------- netops/ops: template, lint, tracker
OPS = pathlib.Path("/var/lib/pm-seed/ops")
subprocess.run(["rm", "-rf", str(OPS)])
OPS.mkdir(parents=True)
sh("git", "init", "-q", "-b", "main", cwd=OPS)
write(OPS, "README.md", """# netops/ops

The team's tracker (issues) and the documents that go with it:

- `postmortems/TEMPLATE.md`: copy it to `postmortems/<CHG or incident id>.md` for each review
- `tools/pm-lint.py`: `python3 tools/pm-lint.py postmortems/<file>.md` checks the sections and blaming language

Labels: `change`, `incident` (with `sev1`..`sev3`), `postmortem`, `action-item` (with one `kind:` label), `problem`,
`known-error`.
""")
commit(OPS, "lee", day(60, "09:30"), "tracker: README, labels described")
write(OPS, "tracker.yaml", """# The action tracker: tools/action-tracker.py lists the open issues that carry any of these labels.
# Monday's ops meeting walks this list.
gitea: http://git:3000
repo: netops/ops
labels: [action-item]
""")
write(OPS, "tools/action-tracker.py", pathlib.Path("/pyite-files/action-tracker.py").read_text())
(OPS / "tools/action-tracker.py").chmod(0o755)
commit(OPS, "lee", day(45, "14:00"), "tracker: list the open postmortem actions for the Monday meeting")
r = (OPS / "README.md").read_text().replace("`action-item` (with one", "`action` (with one")
(OPS / "README.md").write_text(r)
commit(OPS, "jo", day(30, "10:15"), "labels: action-item is now action, as the postmortem template says\n\n"
       "Shorter, and the same word the template and the review use. action-item stays, described as retired.")
write(OPS, "postmortems/TEMPLATE.md", pathlib.Path("/pyite-files/pm-template.md").read_text())
write(OPS, "tools/pm-lint.py", pathlib.Path("/pyite-files/pm-lint.py").read_text())
commit(OPS, "lee", day(14, "16:10"), "postmortems: the template and its lint")
sh("git", "push", "-q", f"http://admin:Admin-lab-pw1@127.0.0.1:3000/netops/ops.git", "main", cwd=OPS)

issues = json.loads(pathlib.Path("/pyite-files/earlier-incidents.json").read_text())
backdate = []   # (table, id, created, closed)
for it in issues:
    i = api("POST", "/repos/netops/ops/issues", it["by"], json={"title": it["title"], "body": it["body"],
                                                                 "labels": [LID[l] for l in it["labels"]]})
    created = day(it["days_ago"], it["at"])
    backdate.append(("issue", i["id"], created, created + datetime.timedelta(minutes=it.get("open_minutes", 0))))
    for n, c in enumerate(it.get("comments", []), 1):
        cm = api("POST", f"/repos/netops/ops/issues/{i['number']}/comments", c["by"], json={"body": c["body"]})
        backdate.append(("comment", cm["id"], created + datetime.timedelta(minutes=c["after_minutes"]), None))
    if it.get("closed"):
        api("PATCH", f"/repos/netops/ops/issues/{i['number']}", it["by"], json={"state": "closed"})
    print(f"issue #{i['number']}: {it['title']}")

# Gitea's API stamps every issue and comment "now": write the real dates into its database (the git account owns it)
db = sqlite3.connect("/var/lib/gitea/data/gitea.db", timeout=30)
for kind, oid, created, closed in backdate:
    c = int(created.timestamp())
    if kind == "issue":
        db.execute("UPDATE issue SET created_unix=?, updated_unix=?, closed_unix=CASE WHEN is_closed THEN ? ELSE closed_unix END "
                   "WHERE id=?", (c, int(closed.timestamp()), int(closed.timestamp()), oid))
    else:
        db.execute("UPDATE comment SET created_unix=?, updated_unix=? WHERE id=?", (c, c, oid))
db.commit()
db.close()
pathlib.Path("/var/lib/pm-seed/done").write_text(NOW.isoformat() + "\n")
print("seeded")
EOF_SEED_PY
cat > /pyite-files/netops-deploy.py <<'EOF_DEPLOY_PY'
#!/usr/bin/env python3
"""netops-deploy: apply a router's configuration from netops/network to the router, then check it (ops-postmortem).

  netops-deploy ROUTER [--ref REF] [--ticket CHG-....] [--rehearse]

1. Read checks/change-checks.yaml and routers/ROUTER.conf at REF (default main) from Gitea.
2. Pre-check: the shop must answer from every probe the file lists (Prometheus on mon, ops_probe_success{target="shop"}).
3. Apply the file through the router's deploy API (netapply, port 8080).
4. Post-check: the same, for the post-check's probes, 5 seconds after the apply.
5. Rollback trigger: for `watch` seconds, the share of failed probes over `window` seconds for each probe the trigger
   lists; over `loss_over`, it applies the configuration main had before REF (REF's first parent) and says so.
With --rehearse (pm-review-actions), REF is applied, checked and watched as above, and the router always gets main's
configuration back at the end: a rehearsal proves whether the checks would have caught a change.

Every step is logged, one JSON line each, to /var/log/deploy.log (time in UTC), and printed.
"""
import argparse
import base64
import datetime
import json
import sys
import time
import urllib.parse

import requests
import yaml

GITEA = "http://git:3000/api/v1/repos/netops/network"
PROM = "http://mon:9090/api/v1/query"
ADDR = {"edge1": "192.168.0.1", "edge2": "192.168.0.2", "core1": "192.168.0.3", "core2": "192.168.0.4"}
TOKEN = "copperleaf-deploy-lab-5e2a"   # the routers' deploy token: a lab-only test value
LOG = "/var/log/deploy.log"


def utc():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def log(event, **kw):
    rec = {"ts": utc(), "event": event, **kw}
    with open(LOG, "a") as f:
        f.write(json.dumps(rec) + "\n")
    print(f"{rec['ts']}  {event}  " + "  ".join(f"{k}={v}" for k, v in kw.items()), flush=True)


def gitea_headers():
    for path in ("/root/.gitea-admin-token", "/root/.config/gitea/token"):
        try:
            return {"Authorization": "token " + open(path).read().strip()}
        except OSError:
            pass
    return {}


def file_at(path, ref):
    r = requests.get(f"{GITEA}/contents/{path}", params={"ref": ref}, headers=gitea_headers(), timeout=10)
    r.raise_for_status()
    return base64.b64decode(r.json()["content"]).decode()


def commit_info(ref):
    r = requests.get(f"{GITEA}/commits", params={"sha": ref, "limit": 1, "stat": "false", "files": "false"},
                     headers=gitea_headers(), timeout=10)
    r.raise_for_status()
    c = r.json()[0]
    return c["sha"], [p["sha"] for p in c.get("parents", [])]


def shop_up(customer):
    q = f'ops_probe_success{{target="shop",customer="{customer}"}}'
    r = requests.get(PROM, params={"query": q}, timeout=5).json()
    res = r.get("data", {}).get("result", [])
    return bool(res) and res[0]["value"][1] == "1"


def loss(customer, window):
    q = f'1 - avg_over_time(ops_probe_success{{target="shop",customer="{customer}"}}[{int(window)}s])'
    res = requests.get(PROM, params={"query": q}, timeout=5).json().get("data", {}).get("result", [])
    return float(res[0]["value"][1]) if res else 1.0


def apply(router, text, sha):
    r = requests.post(f"http://{ADDR[router]}:8080/apply", params={"commit": sha}, data=text.encode(),
                      headers={"Authorization": "Bearer " + TOKEN}, timeout=180)
    return r.status_code, r.json()


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("router", choices=sorted(ADDR))
    ap.add_argument("--ref", default="main")
    ap.add_argument("--ticket", default="")
    ap.add_argument("--rehearse", action="store_true")
    a = ap.parse_args()
    sha, parents = commit_info(a.ref)
    checks = yaml.safe_load(file_at("checks/change-checks.yaml", "main" if a.rehearse else sha))
    text = file_at(f"routers/{a.router}.conf", sha)
    mode = "rehearsal" if a.rehearse else "deploy"
    log("start", mode=mode, router=a.router, commit=sha[:10], ticket=a.ticket)
    pre = checks.get("precheck", {}).get("probes", [])
    down = [p for p in pre if not shop_up(p)]
    log("precheck", probes=",".join(pre), result="fail" if down else "pass", down=",".join(down))
    if down:
        log("stop", reason="precheck failed: nothing applied")
        return 2
    code, out = apply(a.router, text, sha)
    if code != 200:
        log("apply", router=a.router, commit=sha[:10], result=f"failed HTTP {code}")
        return 1
    log("apply", router=a.router, commit=sha[:10], result="applied", changes=len(out.get("changes", [])))
    time.sleep(5)
    post = checks.get("postcheck", {}).get("probes", [])
    down = [p for p in post if not shop_up(p)]
    log("postcheck", probes=",".join(post), result="fail" if down else "pass", down=",".join(down))
    trig = checks.get("rollback_trigger", {})
    fired = None
    if down:
        fired = f"postcheck failed from {','.join(down)}"
    else:
        end = time.time() + float(trig.get("watch", 60))
        while time.time() < end and not fired:
            for p in trig.get("probes", []):
                lv = loss(p, trig.get("window", 10))
                if lv > float(trig.get("loss_over", 0.2)):
                    fired = f"loss {lv:.0%} from {p} over {trig.get('window', 10)} s"
                    break
            time.sleep(1)
    log("trigger", probes=",".join(trig.get("probes", [])), result="fired" if fired else "quiet", why=fired or "")
    if fired or a.rehearse:
        back = "main" if a.rehearse else (parents[0] if parents else "main")
        bsha, _ = commit_info(back)
        code, _ = apply(a.router, file_at(f"routers/{a.router}.conf", bsha), bsha)
        log("rollback" if fired else "restore", router=a.router, to=bsha[:10], result="applied" if code == 200 else f"HTTP {code}")
    log("end", mode=mode, router=a.router, commit=sha[:10], result="rolled back" if fired else "ok")
    return 3 if fired else 0


if __name__ == "__main__":
    sys.exit(main())
EOF_DEPLOY_PY
cat > /pyite-files/pm-replay.py <<'EOF_REPLAY_PY'
#!/usr/bin/env python3
"""pm-replay: CHG-1014's deploy and the incident it caused, run once on the live lab (ops-postmortem).

The pm-review series starts the morning after the incident the ops-incident drill ran. So that every record the
postmortem reads is real, with real times, this program runs that day again on this lab, in about four minutes:

  1. the deploy window applies main (with CHG-1014) to edge1: `netops-deploy edge1 --ticket CHG-1014`
     (its pre-check, post-check and rollback trigger watch cust2 only, so all of them pass)
  2. edge1 now drops every reply to isp1's customers; cust1's probes fail, Prometheus fires ShopDownFromCustomer,
     Alertmanager notifies the pager, the pager pages you
  3. you acknowledge the page and declare the incident (an issue in netops/ops), sam takes operations lead
  4. sam finds the route and reverts CHG-1014 (a pull request, merged); the deploy applies the revert
  5. cust1's probes succeed again; you resolve and close the incident and open the postmortem issue
Each step waits for what really happened before it (a page, a recovery), never for a fixed clock time.

  pm-replay run       run it (git.sh starts it once, as the unit pm-replay.service)
  pm-replay status    how far it got (/var/lib/pm-replay/state.json)
"""
import base64
import datetime
import json
import pathlib
import subprocess
import sys
import time

import requests

API = "http://127.0.0.1:3000/api/v1"
PAGER = "http://mon:9095"
PROM = "http://mon:9090/api/v1/query"
STATE = pathlib.Path("/var/lib/pm-replay")
TOK = {u: pathlib.Path(f"/root/.gitea-{u}-token").read_text().strip() for u in ("admin", "you", "sam", "jo", "lee", "priya")}
st = {}


def say(msg):
    print(datetime.datetime.now(datetime.timezone.utc).strftime("%H:%M:%SZ"), msg, flush=True)


def save(**kw):
    st.update(kw)
    (STATE / "state.json").write_text(json.dumps(st, indent=1) + "\n")


def api(method, path, user="admin", **kw):
    r = requests.request(method, API + path, headers={"Authorization": "token " + TOK[user]}, timeout=30, **kw)
    r.raise_for_status()
    return r.json() if r.content else None


def utc_hms():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%H:%M:%S UTC")


def shop(customer):
    try:
        res = requests.get(PROM, params={"query": f'ops_probe_success{{target="shop",customer="{customer}"}}'},
                           timeout=5).json()["data"]["result"]
        return res[0]["value"][1] == "1" if res else None
    except (requests.RequestException, KeyError, ValueError, IndexError):
        return None


def wait(what, test, timeout, every=1):
    end = time.time() + timeout
    while time.time() < end:
        try:
            v = test()
        except requests.RequestException:
            v = None
        if v:
            return v
        time.sleep(every)
    raise SystemExit(f"gave up waiting for {what} after {timeout} s")


def comment(number, user, body):
    return api("POST", f"/repos/netops/ops/issues/{number}/comments", user, json={"body": body})


def labels(*names):
    by = {l["name"]: l["id"] for l in api("GET", "/repos/netops/ops/labels?limit=50")}
    return [by[n] for n in names]


def run():
    STATE.mkdir(parents=True, exist_ok=True)
    say("waiting for the lab: the shop up from both customers, the pager and every router's deploy API")
    wait("the seed", lambda: pathlib.Path("/var/lib/pm-seed/done").exists(), 300)
    wait("the pager", lambda: requests.get(PAGER + "/healthz", timeout=3).ok, 300)
    for a in ("192.168.0.1", "192.168.0.2"):
        wait(f"netapply on {a}", lambda a=a: requests.get(f"http://{a}:8080/status", timeout=3).status_code == 401, 300)
    wait("the shop from cust1 and cust2", lambda: shop("cust1") and shop("cust2"), 400)
    time.sleep(15)   # a quiet stretch before the change, so the probes' history shows the shop up
    chg = 4          # netops/ops#4, the change request (seed.py)

    # 1. the deploy window
    say("deploy window: netops-deploy edge1 --ticket CHG-1014")
    out = subprocess.run(["/opt/pyite/venv/bin/python3", "/usr/local/bin/netops-deploy", "edge1", "--ticket", "CHG-1014"],
                         capture_output=True, text=True)
    say(out.stdout.strip())
    save(deployed=True)
    comment(chg, "sam", "Deployed to edge1 in today's deploy window with `netops-deploy edge1`. Pre-check, post-check "
                        "and the rollback trigger (cust2) all passed:\n```\n" + out.stdout.strip() + "\n```")

    # 2. the outage reaches the pager
    page = wait("the page", lambda: next((p for p in requests.get(PAGER + "/api/pages", timeout=5).json()
                                         if p["alert"] == "ShopDownFromCustomer"), None), 240)
    say(f"page {page['id']} sent to {page['primary']}")
    time.sleep(12)   # you read the page and look at the shop from cust1
    requests.post(f"{PAGER}/api/pages/{page['id']}/ack", json={"by": "you", "note": "looking"}, timeout=5)
    say("you acknowledged the page")
    time.sleep(15)

    # 3. you declare the incident
    inc = api("POST", "/repos/netops/ops/issues", "you", json={
        "title": "Shop down for customers behind isp1",
        "labels": labels("incident", "sev2"),
        "body": f"**Declared** {utc_hms()} by you. **Severity 2:** the shop doesn't load for customers behind isp1 "
                f"(cust1's probes all fail); customers behind isp2 (cust2) are fine.\n\n"
                f"**Roles.** Incident commander: you. Operations lead: sam. Communications: you.\n\n"
                f"Page {page['id']} (ShopDownFromCustomer, cust1)."})
    n = inc["number"]
    save(incident=n, page=page["id"])
    say(f"incident declared: netops/ops#{n}")
    time.sleep(6)
    comment(n, "you", f"{utc_hms()} sam, you're operations lead. What changed in the last day? Look at edge1 first: "
                      f"cust1 is behind isp1.")
    time.sleep(20)
    comment(n, "sam", f"{utc_hms()} edge1 has a static route `203.0.113.0/24 blackhole`, from CHG-1014, deployed today. "
                      f"203.0.113.0/24 is isp1's customer range, cust1 included: edge1 drops every reply to them. "
                      f"It was meant to be the scanner's /32.")
    time.sleep(8)
    comment(n, "you", f"{utc_hms()} Decision: revert CHG-1014 now, through the normal path. Cause comes later.")

    # 4. the revert
    sha = api("GET", "/repos/netops/network/branches/main", "sam")["commit"]["id"]
    f = api("GET", "/repos/netops/network/contents/routers/edge1.conf?ref=main", "sam")
    conf = base64.b64decode(f["content"]).decode()
    fixed = conf.replace("! CHG-1014: drop replies to the scanner 203.0.113.66\nip route 203.0.113.0/24 blackhole\n!\n", "")
    api("POST", "/repos/netops/network/contents", "sam", json={
        "branch": "main", "new_branch": "sam/revert-chg-1014",
        "message": f"Revert CHG-1014 on edge1: the /24 drops isp1's customers (netops/ops#{n})",
        "files": [{"operation": "update", "path": "routers/edge1.conf", "sha": f["sha"],
                   "content": base64.b64encode(fixed.encode()).decode()}]})
    pr = api("POST", "/repos/netops/network/pulls", "sam", json={
        "title": "Revert CHG-1014 on edge1", "head": "sam/revert-chg-1014", "base": "main",
        "body": f"Emergency change for netops/ops#{n}: removes CHG-1014's route from edge1."})
    api("POST", f"/repos/netops/network/pulls/{pr['number']}/reviews", "jo", json={"event": "APPROVED", "body": "Approved."})
    api("POST", f"/repos/netops/network/pulls/{pr['number']}/merge", "sam", json={"Do": "merge"})
    say(f"revert merged (netops/network#{pr['number']}); deploying")
    out = subprocess.run(["/opt/pyite/venv/bin/python3", "/usr/local/bin/netops-deploy", "edge1", "--ticket", f"INC #{n}"],
                         capture_output=True, text=True)
    say(out.stdout.strip())
    comment(n, "sam", f"{utc_hms()} Revert deployed to edge1 (netops/network#{pr['number']}).")
    save(reverted=pr["number"])

    # 5. recovery, resolution, the postmortem issue
    wait("cust1's probes back", lambda: shop("cust1"), 120)
    time.sleep(30)
    comment(n, "you", f"{utc_hms()} cust1 loads the shop again, steadily for 30 s. Resolved.")
    api("PATCH", f"/repos/netops/ops/issues/{n}", "you", json={"state": "closed"})
    api("PATCH", f"/repos/netops/ops/issues/{chg}", "sam", json={"state": "closed"})
    pm = api("POST", "/repos/netops/ops/issues", "you", json={
        "title": "Postmortem: shop down for customers behind isp1 (CHG-1014)",
        "labels": labels("postmortem"), "assignees": ["you"],
        "body": f"The review of netops/ops#{n}. Owner: you. Draft in `postmortems/CHG-1014.md` from "
                f"`postmortems/TEMPLATE.md`; review meeting with sam, jo, priya and lee."})
    save(postmortem=pm["number"])
    say(f"incident #{n} closed, postmortem #{pm['number']} opened; waiting for the review (pm-tshoot-seed on mon)")

    # 6. the review is held (mon writes the postmortem and its actions), then the same kind of outage again
    wait("the review", lambda: any("Review held" in c["body"] for c in
                                   api("GET", f"/repos/netops/ops/issues/{pm['number']}/comments")), 600, every=3)
    second(n, page["id"])
    save(done=True)
    (STATE / "done").write_text(json.dumps(st) + "\n")
    say("done")


def second(first_incident, first_page):
    """CHG-1019, lee's change a few hours after the review: the same pattern, the same customers, the same checks."""
    cr = api("POST", "/repos/netops/ops/issues", "lee", json={
        "title": "CHG-1019: edge1: null-route the scanners in 203.0.113.64/26", "labels": labels("change"),
        "body": "isp1 reports a block of scanners in 203.0.113.64/26 probing our login page since today. One "
                "static route on edge1 drops our replies to them. Standard change, checks from "
                "`checks/change-checks.yaml`, rollback: revert the commit."})
    f = api("GET", "/repos/netops/network/contents/routers/edge1.conf?ref=main", "lee")
    conf = base64.b64decode(f["content"]).decode()
    conf = conf.replace("ip route 198.51.100.0/24 blackhole\n",
                        "ip route 198.51.100.0/24 blackhole\n! CHG-1019: drop replies to isp1's scanners 203.0.113.64/26\n"
                        "ip route 203.0.113.0/26 blackhole\n", 1)
    api("POST", "/repos/netops/network/contents", "lee", json={
        "branch": "main", "new_branch": "lee/chg-1019",
        "message": f"edge1: null-route the scanners in 203.0.113.64/26 (CHG-1019, netops/ops#{cr['number']})",
        "files": [{"operation": "update", "path": "routers/edge1.conf", "sha": f["sha"],
                   "content": base64.b64encode(conf.encode()).decode()}]})
    pr = api("POST", "/repos/netops/network/pulls", "lee", json={
        "title": "CHG-1019: edge1: null-route the scanners in 203.0.113.64/26", "head": "lee/chg-1019", "base": "main",
        "body": f"Change request: netops/ops#{cr['number']}."})
    api("POST", f"/repos/netops/network/pulls/{pr['number']}/reviews", "sam", json={"event": "APPROVED", "body": "Approved."})
    api("POST", f"/repos/netops/network/pulls/{pr['number']}/merge", "lee", json={"Do": "merge"})
    say(f"CHG-1019 merged (netops/network#{pr['number']}); deploying")
    out = subprocess.run(["/opt/pyite/venv/bin/python3", "/usr/local/bin/netops-deploy", "edge1", "--ticket", "CHG-1019"],
                         capture_output=True, text=True)
    say(out.stdout.strip())
    comment(cr["number"], "lee", "Deployed to edge1 with `netops-deploy edge1`; every check passed:\n```\n"
                                 + out.stdout.strip() + "\n```")
    page = wait("the second page", lambda: next((p for p in requests.get(PAGER + "/api/pages", timeout=5).json()
                                                if p["alert"] == "ShopDownFromCustomer" and p["id"] != first_page), None), 240)
    time.sleep(8)
    requests.post(f"{PAGER}/api/pages/{page['id']}/ack", json={"by": "you", "note": "again?"}, timeout=5)
    time.sleep(10)
    inc = api("POST", "/repos/netops/ops/issues", "you", json={
        "title": "Shop down for customers behind isp1, again", "labels": labels("incident", "sev2"),
        "body": f"**Declared** {utc_hms()} by you. **Severity 2:** cust1's probes all fail again, cust2 is fine, as in "
                f"netops/ops#{first_incident}. Operations lead: sam. Page {page['id']}."})
    n = inc["number"]
    time.sleep(15)
    comment(n, "sam", f"{utc_hms()} CHG-1019 put `203.0.113.0/26 blackhole` on edge1: .0/26 instead of .64/26, and "
                      f"cust1 is 203.0.113.10. Same as CHG-1014, and again every check passed. Reverting.")
    sha = api("GET", "/repos/netops/network/branches/main", "sam")["commit"]["id"]
    f = api("GET", "/repos/netops/network/contents/routers/edge1.conf?ref=main", "sam")
    fixed = base64.b64decode(f["content"]).decode().replace(
        "! CHG-1019: drop replies to isp1's scanners 203.0.113.64/26\nip route 203.0.113.0/26 blackhole\n", "")
    api("POST", "/repos/netops/network/contents", "sam", json={
        "branch": "main", "new_branch": "sam/revert-chg-1019",
        "message": f"Revert CHG-1019 on edge1: the /26 drops isp1's customers (netops/ops#{n})",
        "files": [{"operation": "update", "path": "routers/edge1.conf", "sha": f["sha"],
                   "content": base64.b64encode(fixed.encode()).decode()}]})
    rv = api("POST", "/repos/netops/network/pulls", "sam", json={
        "title": "Revert CHG-1019 on edge1", "head": "sam/revert-chg-1019", "base": "main",
        "body": f"Emergency change for netops/ops#{n}."})
    api("POST", f"/repos/netops/network/pulls/{rv['number']}/reviews", "jo", json={"event": "APPROVED", "body": "Approved."})
    api("POST", f"/repos/netops/network/pulls/{rv['number']}/merge", "sam", json={"Do": "merge"})
    out = subprocess.run(["/opt/pyite/venv/bin/python3", "/usr/local/bin/netops-deploy", "edge1", "--ticket", f"INC #{n}"],
                         capture_output=True, text=True)
    say(out.stdout.strip())
    wait("cust1's probes back", lambda: shop("cust1"), 120)
    time.sleep(20)
    comment(n, "you", f"{utc_hms()} cust1 is back. We had an action for exactly this after CHG-1014: why didn't the "
                      f"checks catch it? Opening a ticket on the postmortem's actions.")
    api("PATCH", f"/repos/netops/ops/issues/{n}", "you", json={"state": "closed"})
    api("PATCH", f"/repos/netops/ops/issues/{cr['number']}", "lee", json={"state": "closed"})
    say(f"second incident netops/ops#{n} closed")


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "status":
        p = STATE / "state.json"
        print(p.read_text() if p.exists() else "not started yet")
        print("done" if (STATE / "done").exists() else "still running (tail -f /var/log/pm-replay.log)")
    elif len(sys.argv) > 1 and sys.argv[1] == "run":
        run()
    else:
        print(__doc__)
EOF_REPLAY_PY
cat > /pyite-files/action-tracker.py <<'EOF_TRACKER_PY'
#!/opt/pyite/venv/bin/python3
"""action-tracker: the open postmortem actions, for the Monday ops meeting.

Run it from a clone of netops/ops: tools/action-tracker.py
It lists the open issues that carry any of the labels in tracker.yaml, with their due date and owner. It reads
your Gitea token from ~/.config/gitea/token.
"""
import pathlib
import sys

import requests
import yaml

conf = yaml.safe_load((pathlib.Path(__file__).resolve().parent.parent / "tracker.yaml").read_text())
tok = (pathlib.Path.home() / ".config/gitea/token").read_text().strip()
found = {}
for label in conf["labels"]:
    r = requests.get(f"{conf['gitea']}/api/v1/repos/{conf['repo']}/issues", timeout=10,
                     params={"type": "issues", "state": "open", "labels": label, "limit": 50},
                     headers={"Authorization": "token " + tok})
    r.raise_for_status()
    for i in r.json():
        found[i["number"]] = i
print(f"open actions (labels: {', '.join(conf['labels'])}): {len(found)}")
for n, i in sorted(found.items()):
    owner = (i.get("assignees") or [{"login": "-"}])[0]["login"]
    print(f"  #{n:<3} due {(i.get('due_date') or '-')[:10]:10}  {owner:6} {i['title']}")
sys.exit(0)
EOF_TRACKER_PY
cat > /pyite-files/bots.yaml <<'EOF_BOTS_YAML'
# pyite-bots rules for pm-troubleshooting (itops-components.md §5): the colleagues sam, priya, jo and lee.
gitea: http://127.0.0.1:3000
reader_token_file: /root/.gitea-admin-token
poll_seconds: 3
existing: skip
bots:
  sam:   {token_file: /root/.gitea-sam-token}
  priya: {token_file: /root/.gitea-priya-token}
  jo:    {token_file: /root/.gitea-jo-token}
  lee:   {token_file: /root/.gitea-lee-token}
repos: [netops/ops, netops/network]
rules:
  # priya, the shop's owner, asks what the outage cost when the postmortem issue is opened
  - id: priya-impact
    on: issue_opened
    repo: netops/ops
    labels: [postmortem]
    as: priya
    delay: 40
    do:
      - comment: |
          For the impact section: please give me how long customers behind isp1 couldn't reach the shop, from the
          first failed probe to the first good one, not from the page. That's what I report upward.
EOF_BOTS_YAML
cat > /pyite-files/earlier-incidents.json <<'EOF_ISSUES_JSON'
[
 {
  "by": "jo",
  "days_ago": 77,
  "at": "12:20",
  "open_minutes": 95,
  "closed": true,
  "labels": [
   "incident",
   "sev3"
  ],
  "title": "Checkout hangs for some customers",
  "body": "Severity 3. Commander: jo.\n\n**Impact.** Some customers report that the checkout page spins after they press *Pay*; the shop's front page and product lists load fine. Every report so far comes from customers of isp2. cust1 (isp1) checks out fine.\n\n**Timeline (UTC)**\n- 18:20 priya forwards three customer emails; declared, jo commander\n- 18:41 sam: web2's nginx access log shows the POST arriving and a 200 sent; the customer never gets it\n- 19:05 sam: a capture on edge2's link to isp2 shows web2 resending the same full-size segments (1500-byte packets) again and again; small packets get through\n- 19:55 the reports stop; we don't know why\n\n**Mitigation.** None that we chose: it went away by itself.\n**Follow-up.** None opened: we couldn't reproduce it.",
  "comments": [
   {
    "by": "sam",
    "after_minutes": 50,
    "body": "Captured on edge2 eth2 for two minutes. Full-size segments from web2 to the customer are retransmitted until the browser gives up; every packet under about 1400 bytes is fine. Nothing like it on edge1."
   },
   {
    "by": "jo",
    "after_minutes": 95,
    "body": "No new reports for 30 minutes, closing. If it comes back we'll look at the path through isp2 again."
   }
  ]
 },
 {
  "by": "sam",
  "days_ago": 51,
  "at": "03:05",
  "open_minutes": 70,
  "closed": true,
  "labels": [
   "incident",
   "sev2"
  ],
  "title": "edge2's BGP session to isp2 flaps every few minutes",
  "body": "Severity 2 (all traffic through isp2 moves to isp1 at each flap; customers of isp2 see a few seconds of loss each time). Commander: sam.\n\n**Timeline (UTC)**\n- 09:05 page: BGP session edge2\u2013isp2 down; it comes back after about a minute, then drops again\n- 09:20 edge2 logs `hold time expired` each time, always while isp2 is sending us a large routing update; keepalives (small) arrive fine\n- 09:50 isp2's NOC: they are still working on the access tunnel they moved our circuit onto six weeks ago, maintenance ticket ISP2-88213\n- 10:15 isp2 sends smaller updates after their maintenance ends; the session stays up\n\n**Mitigation.** isp2 ended their maintenance.\n**Follow-up.** Asked isp2 what changed on the tunnel; no answer yet.",
  "comments": [
   {
    "by": "sam",
    "after_minutes": 40,
    "body": "isp2 says their side of our circuit now runs through a GRE tunnel; they quoted an interface MTU of 1400 on their side. Ours is 1500. Not sure it matters for BGP, sessions usually survive that."
   },
   {
    "by": "lee",
    "after_minutes": 70,
    "body": "Stable for an hour, closing. sam, chase isp2 for the tunnel details when you can."
   }
  ]
 },
 {
  "by": "jo",
  "days_ago": 21,
  "at": "13:40",
  "open_minutes": 40,
  "closed": true,
  "labels": [
   "incident",
   "sev3"
  ],
  "title": "Product images missing for some customers",
  "body": "Severity 3. Commander: jo.\n\n**Impact.** Product pages load their text but most images stay blank, for some customers; small icons show. priya's test account behind isp2 sees it; cust1 (isp1) doesn't.\n\n**Timeline (UTC)**\n- 19:40 priya reports blank images, declared\n- 19:52 jo: from edge2, `ping -M do -s 1472 192.0.2.10` (a 1500-byte packet that must not be fragmented) gets no answer; `ping -M do -s 1372` works. From edge1 both work\n- 20:20 the images load again after web2's cache is cleared (we think)\n\n**Mitigation.** Cleared web2's image cache.\n**Follow-up.** None.",
  "comments": [
   {
    "by": "jo",
    "after_minutes": 40,
    "body": "Images back after the cache clear. Closing; the ping result is odd, but the cache was the fix."
   }
  ]
 },
 {
  "by": "sam",
  "days_ago": 1,
  "at": "18:10",
  "closed": false,
  "labels": [
   "change"
  ],
  "title": "CHG-1014: edge1: null-route the scanner hitting the shop's login",
  "body": "**Change type:** normal  **Requested by:** sam  **Reviewer:** jo\n\n**Why.** Since this afternoon 203.0.113.66 has sent thousands of login attempts to the shop (web1 and web2 access logs). A discard route on edge1 drops our replies to it, so the attempts get no answers.\n\n**Plan.** Add one static route to `routers/edge1.conf`: a route to the scanner with next hop `blackhole`. Pull request netops/network#1. Deployed in tomorrow's deploy window by `netops-deploy edge1`.\n\n**Risk.** Low: one route on one router, removed by a revert.\n\n**Pre-check / post-check.** The shop answers from cust2 (`checks/change-checks.yaml`).\n\n**Rollback trigger.** More than 20 % of cust2's probes fail over 10 s in the first 60 s after the deploy: revert and deploy again.\n\n**Communication.** None needed (no customer impact expected).",
  "comments": [
   {
    "by": "jo",
    "after_minutes": 75,
    "body": "Reviewed the pull request, approved. Fine to go in the window tomorrow."
   }
  ]
 }
]
EOF_ISSUES_JSON
cat > /pyite-files/pm-template.md <<'EOF_TEMPLATE_MD'
# Postmortem: <what users saw> (<CHG or incident id>)

<!-- Copy this file to postmortems/<id>.md. Write what happened and why the system let it happen, not who did it:
     people acted on what they knew at the time. python3 tools/pm-lint.py postmortems/<id>.md checks the sections,
     the timeline and blaming language. Delete these comments as you fill the sections in. -->

**Incident:** netops/ops#<n>  **Postmortem issue:** netops/ops#<n>  **Owner:** <name>  **Status:** draft

## Summary

<!-- Two or three sentences: what broke, for whom, for how long, and what brought it back. -->

## Impact

<!-- Who noticed what, for how long, measured (probes, requests, customers), not guessed. -->

## Timeline

<!-- One row per key event, the time in UTC (YYYY-MM-DD HH:MM:SS), each from the record that holds it.
     Keep the Key column as it is: pm-lint and the review read it. Add rows without a key below if you like. -->

| Key | Time (UTC) | What happened | Source |
|---|---|---|---|
| merged | | the change is merged into main | |
| deployed | | the change reaches the router | |
| impact-start | | the first failed probe from a customer | |
| alert | | Alertmanager sends the alert's notification | |
| page | | the pager sends the page | |
| ack | | the page is acknowledged | |
| declared | | the incident is declared | |
| mitigated | | the mitigation reaches the router | |
| impact-end | | the first successful probe again | |
| resolved | | the incident is resolved and closed | |

## Trigger

<!-- The event that started it (a change, a failure, a load), apart from the conditions that let it hurt. -->

## Contributing factors

<!-- One bullet each: a condition of the system or the process that let the trigger become an outage, or made it
     longer. End each with the timeline key it shows in: (timeline: <key>). At least three. -->

## Detection

<!-- How we found out, and how long after the impact began. -->

## Resolution

<!-- What brought the service back, and why we chose it. -->

## What went well

## What went wrong

## Where we got lucky

## Action items

<!-- One per line: kind (mitigate, prevent, detect, process), what, owner, due date, its issue: netops/ops#<n>. -->
EOF_TEMPLATE_MD
cat > /pyite-files/pm-lint.py <<'EOF_PMLINT_PY'
#!/usr/bin/env python3
"""pm-lint: check a postmortem's structure and its language (netops/ops, postmortems/TEMPLATE.md).

  pm-lint FILE.md...

What it checks, for each file:
  - the sections (## headings) of the template, each present and filled in (HTML comments don't count):
    Summary, Impact, Timeline, Trigger, Contributing factors, Detection, Resolution, What went well,
    What went wrong, Where we got lucky, Action items
  - Timeline: a row for every key of the template, each with a time written YYYY-MM-DD HH:MM:SS and a source
  - Contributing factors: at least three bullets, each ending with "(timeline: <key>)" for a key of the timeline
  - blaming language, anywhere outside ``` blocks and > quotes:
      "should have" / "should've"            hindsight: what someone ought to have known
      "human error", "operator error"         a label, not a cause: it ends the search for one
      a person as the cause                   a name or a role, then "caused", "broke", "forgot", "failed to",
                                              "didn't", "neglected", "ignored", "missed", "pushed ... without"
      "careless", "negligent", "sloppy", "fault", "blame"

It prints one line per problem, FILE:LINE: what is wrong, and exits 0 when every file passes, 1 when one has a
problem, 2 when a file can't be read. It can't tell a good postmortem from a bad one: it catches the patterns a
review tends to slip into, so the review can talk about the system.
"""
import pathlib
import re
import sys

SECTIONS = ["Summary", "Impact", "Timeline", "Trigger", "Contributing factors", "Detection", "Resolution",
            "What went well", "What went wrong", "Where we got lucky", "Action items"]
KEYS = ["merged", "deployed", "impact-start", "alert", "page", "ack", "declared", "mitigated", "impact-end", "resolved"]
WHO = r"(?:sam|jo|priya|lee|you|the (?:engineer|reviewer|operator|on-call|author|admin\w*)|someone|somebody)"
DID = (r"(?:caused|broke|forgot|failed to|didn't|did not|neglected|ignored|missed|messed up|screwed up|"
       r"pushed [^.]{0,40}without|merged [^.]{0,40}without|approved [^.]{0,40}without)")
BLAME = [
    (re.compile(r"\bshould(?: have|'ve)\b", re.I), "'should have' judges with hindsight: say what the system let happen"),
    (re.compile(r"\b(?:human|operator|user) error\b", re.I), "'human error' is a label, not a cause: what made the slip easy?"),
    (re.compile(rf"\b{WHO}\b[^.;:]{{0,40}}?\b{DID}", re.I), "a person as the cause: describe the condition, not who"),
    (re.compile(r"\bcaused by (?:sam|jo|priya|lee|you|the (?:engineer|reviewer|operator))\b", re.I),
     "a person as the cause: describe the condition, not who"),
    (re.compile(r"\b(?:careless\w*|negligen\w*|sloppy|at fault|fault of|blam\w*)\b", re.I),
     "a word that assigns blame: describe what happened"),
]
TIME = re.compile(r"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$")


def lint(path):
    text = path.read_text(encoding="utf-8")
    text_nc = re.sub(r"<!--.*?-->", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    lines = text_nc.splitlines()
    probs = []

    def bad(n, msg):
        probs.append(f"{path}:{n}: {msg}")

    sec, cur, fence = {}, None, False
    for i, line in enumerate(lines, 1):
        if line.strip().startswith("```"):
            fence = not fence
            continue
        if fence:
            if cur:
                sec[cur][1].append((i, line))
            continue
        if line.startswith("## "):
            name = line[3:].strip()
            cur = next((s for s in SECTIONS if s.lower() == name.lower()), None)
            if cur:
                sec[cur] = [i, []]
            continue
        if cur and line.strip():
            sec[cur][1].append((i, line))
        if not line.lstrip().startswith(">"):
            for rx, why in BLAME:
                m = rx.search(line)
                if m:
                    bad(i, f"'{m.group(0)}': {why}")
    last = len(lines) or 1
    for s in SECTIONS:
        if s not in sec:
            bad(last, f"missing section '## {s}'")
        elif not sec[s][1]:
            bad(sec[s][0], f"section '## {s}' is empty")
    if "Timeline" in sec:
        rows = {}
        for i, line in sec["Timeline"][1]:
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if len(cells) >= 4 and cells[0] in KEYS:
                rows[cells[0]] = (i, cells)
        for k in KEYS:
            if k not in rows:
                bad(sec["Timeline"][0], f"timeline: no row for key '{k}'")
                continue
            i, cells = rows[k]
            if not TIME.match(cells[1]):
                bad(i, f"timeline '{k}': time '{cells[1]}' is not YYYY-MM-DD HH:MM:SS (UTC)")
            if not cells[3]:
                bad(i, f"timeline '{k}': no source")
    if "Contributing factors" in sec:
        items = [(i, l) for i, l in sec["Contributing factors"][1] if re.match(r"^\s*[-*] ", l)]
        if len(items) < 3:
            bad(sec["Contributing factors"][0], f"contributing factors: {len(items)} bullets, at least 3")
        for i, l in items:
            m = re.search(r"\(timeline: ([a-z-]+)\)\s*\.?\s*$", l)
            if not m:
                bad(i, "a contributing factor ends with (timeline: <key>)")
            elif m.group(1) not in KEYS:
                bad(i, f"timeline key '{m.group(1)}' is not one of {', '.join(KEYS)}")
    return probs


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if argv else 2
    rc = 0
    for a in argv:
        p = pathlib.Path(a)
        try:
            probs = lint(p)
        except (OSError, UnicodeDecodeError) as e:
            print(f"{p}: can't read it: {e}")
            rc = 2
            continue
        for x in probs:
            print(x)
        print(f"{p}: {'ok' if not probs else str(len(probs)) + ' problem' + ('s' if len(probs) > 1 else '')}")
        if probs and rc == 0:
            rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
EOF_PMLINT_PY
cat > /pyite-files/rb-lint.py <<'EOF_RBLINT_PY'
#!/usr/bin/env python3
"""rb-lint: check that a runbook has the team's structure (netops/network, runbooks/README.md).

  rb-lint FILE.md...        check these runbooks
  rb-lint DIR               check every DIR/*.md except README.md

What it checks, for each file:
  - the sections (## headings): Purpose, When to use, Preconditions, Steps, Verify, Rollback, Escalation, Owner,
    each present once and not empty
  - Steps: numbered ### headings, "### 1. title", "### 2. title", ... in order, from 1
  - every step: a ```sh block (the command to run) and, after a line that says "Expected output", a ```text block
    (what the command prints when all is well)
  - at least one decision point in Steps: a line that starts with **If** (what to do when the output differs)
  - Owner: a line "Owner: <name>" and a line "Last tested: YYYY-MM-DD"
  - every ``` block is closed

It prints one line per problem, FILE:LINE: what is wrong, and exits with 0 when every file passes, 1 when one
has a problem, 2 when a file can't be read. It checks the structure only: whether the commands are right is
what following the runbook shows.
"""
import datetime
import pathlib
import re
import sys

SECTIONS = ["Purpose", "When to use", "Preconditions", "Steps", "Verify", "Rollback", "Escalation", "Owner"]
STEP = re.compile(r"^###\s+(\d+)\.\s+\S")
FENCE = re.compile(r"^```\s*([A-Za-z0-9_+-]*)\s*$")


def lint(path: pathlib.Path) -> list[str]:
    lines = path.read_text(encoding="utf-8").splitlines()
    problems = []

    def bad(n, msg):
        problems.append(f"{path}:{n}: {msg}")

    # one pass: headings, fenced blocks, what is in which section and step
    sections = {}          # name -> (line, number of non-blank lines in it)
    current = None
    steps = []             # dicts: n, line, title, sh, text, expected_seen
    step = None
    decisions = 0
    fence_open = None      # (line, language) while inside a ``` block
    for i, raw in enumerate(lines, 1):
        line = raw.rstrip()
        m = FENCE.match(line)
        if fence_open:
            if line.strip() == "```":
                fence_open = None
            elif current:
                sections[current][1] += 1
            continue
        if m:
            fence_open = (i, m.group(1).lower())
            if current:
                sections[current][1] += 1
            if current == "Steps" and step is not None:
                lang = m.group(1).lower()
                if lang in ("sh", "bash", "shell"):
                    step["sh"] += 1
                elif lang == "text":
                    if step["expected_seen"]:
                        step["text"] += 1
                        step["expected_seen"] = False
            continue
        if line.startswith("## "):
            name = line[3:].strip()
            canon = next((s for s in SECTIONS if s.lower() == name.lower()), None)
            if canon is None:
                current = None
                continue
            if canon in sections:
                bad(i, f"section '## {canon}' appears twice (first on line {sections[canon][0]})")
            sections[canon] = [i, 0]
            current = canon
            step = None
            continue
        if line.startswith("# "):
            current, step = None, None
            continue
        if current is None:
            continue
        if line.strip():
            sections[current][1] += 1
        if current == "Steps":
            if line.startswith("### "):
                m = STEP.match(line)
                if not m:
                    bad(i, f"a step's heading is '### N. title' (a number, a dot, a title): '{line}'")
                    step = None
                    continue
                step = {"n": int(m.group(1)), "line": i, "title": line, "sh": 0, "text": 0, "expected_seen": False}
                steps.append(step)
            elif step is not None:
                if re.search(r"expected output", line, re.I):
                    step["expected_seen"] = True
                if line.lstrip().startswith("**If**"):
                    decisions += 1
            elif line.lstrip().startswith("**If**"):
                decisions += 1
    if fence_open:
        bad(fence_open[0], "a ``` block opened here is never closed")

    last = len(lines) or 1
    for s in SECTIONS:
        if s not in sections:
            bad(last, f"missing section '## {s}' (every runbook has: {', '.join(SECTIONS)})")
        elif sections[s][1] == 0:
            bad(sections[s][0], f"section '## {s}' is empty")

    if "Steps" in sections:
        if not steps:
            bad(sections["Steps"][0], "Steps has no numbered steps ('### 1. title')")
        for want, st in enumerate(steps, 1):
            if st["n"] != want:
                bad(st["line"], f"step numbered {st['n']}, expected {want} (steps count 1, 2, 3, ... in order)")
            if not st["sh"]:
                bad(st["line"], f"step {st['n']} has no ```sh block with the command to run")
            if not st["text"]:
                bad(st["line"], f"step {st['n']} has no expected output (a line 'Expected output', then a ```text block)")
        if not decisions:
            bad(sections["Steps"][0], "Steps has no decision point: a line that starts with **If** and says what to "
                                      "do when a step's output is not the expected one")

    if "Owner" in sections:
        start = sections["Owner"][0]
        end = min([v[0] for v in sections.values() if v[0] > start] + [last + 1])
        body = lines[start:end - 1]
        owner = [ln for ln in body if re.match(r"^\s*(\*\*)?Owner:?(\*\*)?:?\s*\S", ln)]
        if not owner:
            bad(start, "Owner has no line 'Owner: <name>'")
        tested = [re.search(r"Last tested:?\**:?\s*(\S+)", ln) for ln in body]
        tested = [t.group(1) for t in tested if t]
        if not tested:
            bad(start, "Owner has no line 'Last tested: YYYY-MM-DD'")
        else:
            try:
                datetime.date.fromisoformat(tested[0])
            except ValueError:
                bad(start, f"Last tested '{tested[0]}' is not a date written YYYY-MM-DD")
    return problems


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 2 if not argv else 0
    files = []
    for a in argv:
        p = pathlib.Path(a)
        if p.is_dir():
            files += sorted(f for f in p.glob("*.md") if f.name != "README.md")
        else:
            files.append(p)
    rc = 0
    for f in files:
        try:
            problems = lint(f)
        except (OSError, UnicodeDecodeError) as e:
            print(f"{f}: can't read it: {e}")
            rc = 2
            continue
        for p in problems:
            print(p)
        print(f"{f}: {'ok' if not problems else f'{len(problems)} problem' + ('s' if len(problems) > 1 else '')}")
        if problems and rc == 0:
            rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
EOF_RBLINT_PY
cat > /pyite-files/runbook-web-health.md <<'EOF_RUNBOOK_MD'
# Runbook: is the shop answering?

## Purpose

Find out, in two minutes, whether web1 and web2 answer customers, and from which side of the Internet.

## When to use

A page ShopDownFromCustomer, or a report that the shop doesn't load.

## Preconditions

You are on ctl, and mon (192.168.0.12) answers on port 9090.

## Steps

### 1. Ask Prometheus what each customer sees

```sh
curl -s 'http://mon:9090/api/v1/query?query=ops_probe_success{target="shop"}' | jq -r '.data.result[] | "\(.metric.customer) \(.value[1])"'
```

Expected output

```text
cust1 1
cust2 1
```

**If** a customer shows 0, the shop doesn't answer from behind that customer's ISP: go to step 2.

### 2. Ask which server fails from that customer

```sh
curl -s 'http://mon:9090/api/v1/query?query=ops_probe_success{customer="cust1"}' | jq -r '.data.result[] | "\(.metric.target) \(.value[1])"'
```

Expected output

```text
shop 1
web1 1
web2 1
```

**If** both web1 and web2 show 0 for one customer only, the path to that customer is broken, not the servers: escalate to the network on-call.

## Verify

Step 1 prints 1 for every customer.

## Rollback

Nothing to roll back: this runbook only reads.

## Escalation

Network on-call (the pager's rotation), then lee.

## Owner

Owner: jo
Last tested: 2026-12-01
EOF_RUNBOOK_MD

# The repositories, their history, labels and the tracker's earlier issues (seed.py, read it for the details)
/opt/pyite/venv/bin/python3 /pyite-files/seed.py > /var/log/pm-seed.log 2>&1

# The deploy tool (as the pipeline's deploy step runs it) and the replay of CHG-1014's day
install -m 755 /pyite-files/netops-deploy.py /usr/local/bin/netops-deploy
install -m 755 /pyite-files/pm-replay.py /usr/local/bin/pm-replay

# The colleagues: pyite-bots with this lab's rules (itops-components.md §5); sam posts his postmortem draft
mkdir -p /etc/pyite-bots
cp /pyite-files/bots.yaml /etc/pyite-bots/rules.yaml
systemctl start pyite-bots.service
echo "git: pyite-bots is $(systemctl is-active pyite-bots.service) (its rules: /etc/pyite-bots/rules.yaml)"

cat > /etc/systemd/system/pm-replay.service <<'UNIT'
[Unit]
Description=pm-replay: CHG-1014's deploy and the incident, run once on the live lab (ops-postmortem)
After=gitea.service pyite-bots.service
ConditionPathExists=!/var/lib/pm-replay/done
[Service]
Type=oneshot
ExecStart=/opt/pyite/venv/bin/python3 /usr/local/bin/pm-replay run
StandardOutput=append:/var/log/pm-replay.log
StandardError=append:/var/log/pm-replay.log
UNIT
systemctl daemon-reload
systemctl start --no-block pm-replay.service
gitea_require netops/network netops/ops
gitea_setup_done
true
