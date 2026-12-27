#!/bin/bash
# git: the team's Gitea server, with Gitea Actions turned on, so a push or a pull request can start a pipeline.
# Gitea is a single binary in the image (pyite/auto, with a git system account); this script gives git its address on
# the management LAN, writes Gitea's configuration (offline, no web installer), starts it, makes the accounts, the
# organization and the repository netops/routers with the team's history, protects main, and starts alex-bot,
# which plays the colleague alex.
# lab setup plumbing (#1937): the bounded Gitea wait, checked API calls and /var/log/pyite-setup.log, shared
# by every Gitea lab (images/auto/gitea-setup.sh)
. /usr/local/lib/pyite/gitea-setup.sh
gitea_setup_begin
ip addr add 192.168.0.20/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

GITEA=$(command -v gitea || echo /usr/local/bin/gitea)
g() { runuser -u git -- "$GITEA" --config /etc/gitea/app.ini --work-path /var/lib/gitea "$@"; }   # Gitea refuses root
mkdir -p /etc/gitea /var/lib/gitea/custom /var/lib/gitea/data /var/lib/gitea/log
chown -R git:git /var/lib/gitea && chmod 750 /var/lib/gitea

# app.ini: written here, so Gitea's web installer never runs (INSTALL_LOCK). Each key is in Gitea's configuration
# cheat sheet (docs.gitea.com/administration/config-cheat-sheet).
cat > /etc/gitea/app.ini <<INI
APP_NAME = netops Gitea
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

# Accounts, made with Gitea's own command line as the git account. Test passwords for this lab only:
#   admin   the site administrator
#   sam     you: an owner of the netops organization
#   alex    your colleague (alex-bot below acts for him)
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@netops.test --must-change-password=false
g admin user create --username sam --password sam-lab-pw1 --email sam@netops.test --must-change-password=false
g admin user create --username alex --password alex-lab-pw1 --email alex@netops.test --must-change-password=false
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
g admin user generate-access-token --username alex --token-name alex-bot --scopes write:repository,write:issue,read:user --raw > /root/.gitea-alex-token
umask 022
api() { gitea_call admin "$@"; }   # one call as the site administrator (gitea-setup.sh)
api POST /orgs -d '{"username":"netops","full_name":"Network operations","visibility":"private"}'
owners=$(curl -sS -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/netops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/sam"
api POST /orgs/netops/repos -d '{"name":"routers","description":"staging and prod: one design, rendered and deployed by the pipeline","private":true}'
api PUT /repos/netops/routers/collaborators/alex -d '{"permission":"write"}'

# The team's history: the repository as it was before this lab, committed as alex and sam on their own days.
S=/var/lib/gitea-seed/routers
rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
commit() { who=$1; day=$2; shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@netops.test GIT_AUTHOR_DATE="$day 10:00:00 +0100" \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@netops.test GIT_COMMITTER_DATE="$day 10:00:00 +0100" \
  git commit -q "$@"; }
# alex, 2026-12-01: One design, two environments: staging and prod
cat > README.md <<'EOF_SEED'
# netops/routers

Two copies of one small network: **staging** (s1, s2) and **prod** (p1, p2). What both should be is in
`network.yaml`; each copy's names and addresses are in `envs/staging.yaml` and `envs/prod.yaml`.
`python3 tools/render.py staging prod` writes each router's FRR configuration into `build/` (not kept in Git).

Changes reach the routers through the pipeline, never by hand: `tools/deploy.py` talks to each router's deploy
API (netapply, port 8080) with that environment's deploy token.
EOF_SEED
cat > .gitignore <<'EOF_SEED'
build/
__pycache__/
EOF_SEED
cat > .yamllint <<'EOF_SEED'
# yamllint's own defaults, minus the rules that fight with this repository's style
extends: default
rules:
  document-start: disable
  line-length: {max: 120}
  truthy: {check-keys: false}
EOF_SEED
cat > network.yaml <<'EOF_SEED'
# What the network should be, the same in every environment. envs/<environment>.yaml adds each copy's own
# names and addresses; tools/render.py joins the two.
roles:
  r1:
    asn: 65001
    # prefixes this router routes to a blackhole and announces in BGP, besides its loopback
    originate: []
  r2:
    asn: 65002
    originate: []
EOF_SEED
mkdir -p envs
cat > envs/staging.yaml <<'EOF_SEED'
# staging: a small copy of prod on its own link and addresses. Every change reaches it first.
routers:
  r1:
    hostname: s1
    api: http://192.168.0.11:8080
    router_id: 10.255.1.1
    address: 10.0.1.0/31
    peer: 10.0.1.1
  r2:
    hostname: s2
    api: http://192.168.0.12:8080
    router_id: 10.255.1.2
    address: 10.0.1.1/31
    peer: 10.0.1.0
EOF_SEED
mkdir -p envs
cat > envs/prod.yaml <<'EOF_SEED'
# prod: the routers the business runs on.
routers:
  r1:
    hostname: p1
    api: http://192.168.0.1:8080
    router_id: 10.255.0.1
    address: 10.0.2.0/31
    peer: 10.0.2.1
  r2:
    hostname: p2
    api: http://192.168.0.2:8080
    router_id: 10.255.0.2
    address: 10.0.2.1/31
    peer: 10.0.2.0
EOF_SEED
mkdir -p templates
cat > templates/frr.conf.j2 <<'EOF_SEED'
frr defaults traditional
hostname {{ hostname }}
service integrated-vtysh-config
!
interface lo
 ip address {{ router_id }}/32
!
interface eth2
 description to {{ peer_hostname }}
 ip address {{ address }}
!
{% for p in originate %}
ip route {{ p }} blackhole
!
{% endfor %}
router bgp {{ asn }}
 bgp router-id {{ router_id }}
 no bgp ebgp-requires-policy
 neighbor {{ peer }} remote-as {{ peer_asn }}
 neighbor {{ peer }} description {{ peer_hostname }}
 !
 address-family ipv4 unicast
  network {{ router_id }}/32
{% for p in originate %}
  network {{ p }}
{% endfor %}
 exit-address-family
!
EOF_SEED
mkdir -p tools
cat > tools/render.py <<'EOF_SEED'
#!/usr/bin/env python3
"""render.py: write build/<environment>/<hostname>.conf for every router of each environment named.

  python3 tools/render.py staging prod

Each router's file comes from templates/frr.conf.j2, filled with its role in network.yaml (the same in every
environment) and its own entry in envs/<environment>.yaml (names and addresses). build/ is not kept in Git: the
pipeline renders it again from the commit it tests, so what it checks is what it deploys."""
import pathlib
import sys

import jinja2
import yaml

root = pathlib.Path(__file__).resolve().parent.parent
env = jinja2.Environment(loader=jinja2.FileSystemLoader(root / "templates"), undefined=jinja2.StrictUndefined,
                         trim_blocks=True, lstrip_blocks=True, keep_trailing_newline=True)
template = env.get_template("frr.conf.j2")
roles = yaml.safe_load((root / "network.yaml").read_text())["roles"]
if len(sys.argv) < 2:
    sys.exit("usage: render.py ENVIRONMENT...")
for name in sys.argv[1:]:
    routers = yaml.safe_load((root / "envs" / f"{name}.yaml").read_text())["routers"]
    out = root / "build" / name
    out.mkdir(parents=True, exist_ok=True)
    for role, me in routers.items():
        peer_role = next(r for r in routers if r != role)
        data = {**roles[role], **me, "peer_asn": roles[peer_role]["asn"],
                "peer_hostname": routers[peer_role]["hostname"]}
        target = out / f"{me['hostname']}.conf"
        target.write_text(template.render(**data))
        print("rendered", target.relative_to(root))
EOF_SEED
git add README.md .gitignore .yamllint network.yaml envs/staging.yaml envs/prod.yaml templates/frr.conf.j2 tools/render.py && commit alex 2026-12-01 -m "One design, two environments: staging and prod"
# sam, 2026-12-03: deploy.py: check, apply and verify through the routers' deploy API
mkdir -p tools
cat > tools/deploy.py <<'EOF_SEED'
#!/usr/bin/env python3
"""deploy.py: talk to the routers' deploy API (netapply, port 8080) for one environment.

  python3 tools/deploy.py ENV check          dry run of build/ENV/<host>.conf on each router; the diff of each
                                             goes to build/ENV/plan/<host>.diff
  python3 tools/deploy.py ENV apply          apply build/ENV/<host>.conf on each router, tagged with the commit
  python3 tools/deploy.py ENV verify [--ping]  post-checks: every BGP session Established and every prefix the
                                             peer originates received; --ping adds a ping between the loopbacks

The token comes from the environment variable DEPLOY_TOKEN, the commit from GITEA_SHA (both set by the pipeline).
The routers come from envs/ENV.yaml, the prefixes each router should announce from network.yaml."""
import json
import os
import pathlib
import sys
import time
import urllib.error
import urllib.request

import yaml

root = pathlib.Path(__file__).resolve().parent.parent
name, action = sys.argv[1], sys.argv[2]
routers = yaml.safe_load((root / "envs" / f"{name}.yaml").read_text())["routers"]
roles = yaml.safe_load((root / "network.yaml").read_text())["roles"]
token = os.environ.get("DEPLOY_TOKEN", "")
commit = os.environ.get("GITEA_SHA", "unknown")


def call(me, method, path, body=None):
    req = urllib.request.Request(me["api"] + path, method=method, data=body.encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + token, "Content-Type": "text/plain"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except OSError as e:
        return 0, f"can't reach {me['api']}: {e}"


failed = False
if action in ("check", "apply"):
    (root / "build" / name / "plan").mkdir(parents=True, exist_ok=True)
    for role, me in routers.items():
        conf = (root / "build" / name / f"{me['hostname']}.conf").read_text()
        path = "/check" if action == "check" else f"/apply?commit={commit}"
        code, text = call(me, "POST", path, conf)
        print(f"== {me['hostname']} ({me['api']}): {action} -> {code}")
        print(text)
        if action == "check" and code == 200:
            (root / "build" / name / "plan" / f"{me['hostname']}.diff").write_text(text + "\n")
        failed |= code != 200
elif action == "verify":
    ping = "--ping" in sys.argv[3:]
    for role, me in routers.items():
        peer_role = next(r for r in routers if r != role)
        peer = routers[peer_role]
        want = set(roles[peer_role]["originate"])
        for attempt in range(30):   # BGP needs a few seconds after a change: up to 60 s
            code, text = call(me, "GET", "/status")
            st = json.loads(text) if code == 200 else {}
            up = bool(st.get("peers")) and all(s == "Established" for s in st["peers"].values())
            missing = sorted(want - set(st.get("bgp_prefixes", [])))
            if code == 200 and up and not missing:
                break
            time.sleep(2)
        print(f"== {me['hostname']}: HTTP {code}, sessions {st.get('peers')}, missing from the peer: {missing or 'nothing'}")
        failed |= not (code == 200 and up and not missing)
        if ping:
            dst = peer["router_id"]
            code, text = call(me, "GET", f"/ping?dst={dst}")
            ok = code == 200 and json.loads(text).get("ok")
            print(f"== {me['hostname']}: ping from its loopback to {peer['hostname']}'s loopback {dst}: {'ok' if ok else 'NO REPLY'}")
            failed |= not ok
else:
    sys.exit(f"unknown action {action}: check, apply or verify")
sys.exit(1 if failed else 0)
EOF_SEED
git add tools/deploy.py && commit sam 2026-12-03 -m "deploy.py: check, apply and verify through the routers' deploy API"
# sam, 2026-12-04: upload-artifact.py: keep a job's files without fetching an action
mkdir -p tools
cat > tools/upload-artifact.py <<'EOF_SEED'
#!/usr/bin/env python3
"""upload-artifact.py: keep files from a job as an artifact of its run, from a plain run: step.

  python3 tools/upload-artifact.py NAME PATH...

It does what the actions/upload-artifact action does, without fetching that action: it zips the files and sends
them to Gitea's artifact service (version 4 of GitHub's artifact protocol, which Gitea implements). The job's
runtime token (ACTIONS_RUNTIME_TOKEN) says which run and job the artifact belongs to; ACTIONS_RESULTS_URL is where
to send it. Both are set by the runner for every step."""
import base64
import hashlib
import io
import json
import os
import pathlib
import sys
import urllib.request
import zipfile

name, paths = sys.argv[1], sys.argv[2:]
token = os.environ["ACTIONS_RUNTIME_TOKEN"]
base = os.environ["ACTIONS_RESULTS_URL"].rstrip("/") + "/twirp/github.actions.results.api.v1.ArtifactService/"
# the token is a JSON Web Token; its scope claim reads "Actions.Results:<run id>:<job id>"
claims = json.loads(base64.urlsafe_b64decode(token.split(".")[1] + "=="))
scope = next(s for s in claims["scp"].split() if s.startswith("Actions.Results:"))
run_id, job_id = scope.split(":")[1:3]
ids = {"workflowRunBackendId": run_id, "workflowJobRunBackendId": job_id, "name": name}


def rpc(method, body):
    req = urllib.request.Request(base + method, data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "Authorization": "Bearer " + token})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    for p in map(pathlib.Path, paths):
        for f in sorted(p.rglob("*")) if p.is_dir() else [p]:
            if f.is_file():
                z.write(f, f.relative_to(p) if p.is_dir() else f.name)
data = buf.getvalue()
url = rpc("CreateArtifact", {**ids, "version": 4})["signedUploadUrl"]
block = base64.b64encode(b"block-0").decode()
urllib.request.urlopen(urllib.request.Request(f"{url}&comp=block&blockid={block}", data=data, method="PUT"), timeout=30)
blocklist = f'<?xml version="1.0" encoding="utf-8"?><BlockList><Latest>{block}</Latest></BlockList>'
urllib.request.urlopen(urllib.request.Request(f"{url}&comp=blocklist", data=blocklist.encode(), method="PUT"), timeout=30)
r = rpc("FinalizeArtifact", {**ids, "size": str(len(data)), "hash": "sha256:" + hashlib.sha256(data).hexdigest()})
print(f"artifact {name}: {len(data)} bytes, id {r['artifactId']}")
EOF_SEED
git add tools/upload-artifact.py && commit sam 2026-12-04 -m "upload-artifact.py: keep a job's files without fetching an action"
git push -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/netops/routers.git" main
cd / && rm -rf /var/lib/gitea-seed

# main is protected, as the team has kept it since gitops-repo-push: no direct push, one approval from someone
# other than the author, stale approvals dismissed, a review that requests changes blocks the merge.
api POST /repos/netops/routers/branch_protections -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false,
  "required_approvals": 1, "dismiss_stale_approvals": true, "block_on_rejected_reviews": true}'

# alex-bot: plays alex (read it: /usr/local/bin/alex-bot). He approves sam's pull requests once their pipeline is
# green, and in cicd-pipe-rollback proposes a change of his own.
mkdir -p /var/lib/alex-bot
cat > /usr/local/bin/alex-bot <<'PY'
#!/opt/pyite/venv/bin/python3
"""alex-bot: the colleague alex, as a small program that polls Gitea's API every 5 seconds (lab series cicd-pipe).

alex reviews sam's pull requests by what the pipeline says about them. When every check Gitea shows on the pull
request's newest commit has passed, he approves; while one is still waiting or running, he waits; when one failed,
he says so once in a comment. A pull request into prod he approves only once the staging deploy of that commit
(the check "pipeline / staging (push)") has passed. Once the customer prefix 10.1.1.0/24 is in prod, he proposes a
change of his own; once prod's template sets a maximum-prefix limit (cicd-pipe-policy), another one."""
import base64
import pathlib
import time

import requests

API = "http://127.0.0.1:3000/api/v1"
REPO = "netops/routers"
H = {"Authorization": "token " + open("/root/.gitea-alex-token").read().strip()}
STATE = pathlib.Path("/var/lib/alex-bot")
BRANCH = "alex/r1-export"
STAGING = "pipeline / staging (push)"
LIMIT_BRANCH = "alex/s2-route-server-test"


def get(path):
    r = requests.get(API + path, headers=H, timeout=10)
    return r.json() if r.ok else None


def post(path, body):
    return requests.post(API + path, headers=H, json=body, timeout=10)


def checks(sha):
    """The newest state of each check (commit status) on a commit: {context: state}."""
    out = {}
    for s in sorted(get(f"/repos/{REPO}/commits/{sha}/statuses?limit=50") or [], key=lambda s: -s["id"]):
        out.setdefault(s["context"], s.get("status") or s.get("state"))
    return out


def review(pr):
    head = pr["head"]["sha"]
    done = STATE / f"pr{pr['number']}-{head}"
    if done.exists():
        return
    st = checks(head)
    if not st or any(v in ("pending", "running", "waiting", "queued", "blocked") for v in st.values()):
        return   # no pipeline yet, or still running: wait
    bad = sorted(c for c, v in st.items() if v in ("failure", "error", "cancelled"))
    if bad:
        post(f"/repos/{REPO}/issues/{pr['number']}/comments",
             {"body": f"The pipeline is red on {head[:10]} ({', '.join(bad)}). I'll review once it's green."})
    elif pr["base"]["ref"] == "prod" and st.get(STAGING) != "success":
        post(f"/repos/{REPO}/issues/{pr['number']}/comments",
             {"body": f"No green staging deploy for {head[:10]} yet ({STAGING}), so I can't approve it for prod."})
    else:
        post(f"/repos/{REPO}/pulls/{pr['number']}/reviews",
             {"event": "APPROVED", "body": f"Read the diff; the pipeline is green on {head[:10]}. Approved."})
    done.touch()


def file_text(path, ref):
    f = get(f"/repos/{REPO}/contents/{path}?ref={ref}")
    return base64.b64decode(f["content"]).decode() if f else ""


def propose_export_change():
    """alex's change: r1 should announce only customer space to its peer, with an outbound prefix list."""
    (STATE / "opened").touch()   # he proposes it once, whatever happens to it later
    main = get(f"/repos/{REPO}/branches/main")
    if not main:
        return
    net = file_text("network.yaml", "main")
    tpl = file_text("templates/frr.conf.j2", "main")
    if "export" in net or "prefix-list" in tpl:
        return
    net = net.replace("\n  r2:\n", "\n    # what r1 announces to r2: customer space only\n    export:\n      - 10.1.1.0/24\n  r2:\n", 1)
    tpl = tpl.replace("router bgp {{ asn }}\n",
                      "{% if export is defined %}\n{% for p in export %}\n"
                      "ip prefix-list to-peer seq {{ loop.index * 5 }} permit {{ p }}\n{% endfor %}\n!\n{% endif %}\n"
                      "router bgp {{ asn }}\n", 1)
    tpl = tpl.replace(" exit-address-family\n",
                      "{% if export is defined %}\n  neighbor {{ peer }} prefix-list to-peer out\n{% endif %}\n"
                      " exit-address-family\n", 1)
    files = []
    for path, text in (("network.yaml", net), ("templates/frr.conf.j2", tpl)):
        f = get(f"/repos/{REPO}/contents/{path}?ref=main")
        files.append({"operation": "update", "path": path, "sha": f["sha"],
                      "content": base64.b64encode(text.encode()).decode()})
    r = post(f"/repos/{REPO}/contents", {"branch": "main", "new_branch": BRANCH, "files": files,
                                          "message": "r1: announce only customer space to r2",
                                          "author": {"name": "alex", "email": "alex@netops.test"}})
    if r.ok:
        post(f"/repos/{REPO}/pulls", {"title": "r1: announce only customer space to r2", "head": BRANCH, "base": "main",
             "body": "Security review asked us to send our peer only the prefixes we sell. This adds an outbound "
                     "prefix list on r1 (`export:` in network.yaml) that permits 10.1.1.0/24. The pipeline's "
                     "post-checks pass on staging."})


def propose_limit_change():
    """alex's second change (cicd-pipe-policy): a higher prefix limit on s2 for a two-week test on staging."""
    (STATE / "opened-limit").touch()
    staging = file_text("envs/staging.yaml", "main")
    if not staging or "max_prefix" in staging:
        return
    staging = staging.rstrip("\n") + ("\n    # route-server feed test on staging, two weeks: about 3000 test prefixes from s1\n"
                                     "    max_prefix: 5000\n")
    f = get(f"/repos/{REPO}/contents/envs/staging.yaml?ref=main")
    r = post(f"/repos/{REPO}/contents", {"branch": "main", "new_branch": LIMIT_BRANCH, "message": "s2: prefix limit 5000 for the route-server test",
                                          "files": [{"operation": "update", "path": "envs/staging.yaml", "sha": f["sha"],
                                                     "content": base64.b64encode(staging.encode()).decode()}],
                                          "author": {"name": "alex", "email": "alex@netops.test"}})
    if r.ok:
        post(f"/repos/{REPO}/pulls", {"title": "s2: prefix limit 5000 for the route-server test", "head": LIMIT_BRANCH, "base": "main",
             "body": "For two weeks the routing team feeds s2 about 3000 test prefixes through s1, to try the route-server "
                     "setup before it reaches prod. With the limit of 100, FRR would tear the session down at the first "
                     "update. Staging only; I'll take it out when the test ends."})


STATE.mkdir(parents=True, exist_ok=True)
while True:
    try:
        for pr in get(f"/repos/{REPO}/pulls?state=open&limit=50") or []:
            if pr["user"]["login"] == "sam":
                review(pr)
        if not (STATE / "opened").exists() and "10.1.1.0/24" in file_text("network.yaml", "prod"):
            propose_export_change()
        if not (STATE / "opened-limit").exists() and "maximum-prefix" in file_text("templates/frr.conf.j2", "prod"):
            propose_limit_change()
    except (requests.RequestException, OSError, ValueError, KeyError, TypeError):
        pass
    time.sleep(5)
PY
chmod 755 /usr/local/bin/alex-bot
cat > /etc/systemd/system/alex-bot.service <<'UNIT'
[Unit]
Description=alex-bot: the colleague alex (lab series cicd-pipe)
After=gitea.service
[Service]
ExecStart=/usr/local/bin/alex-bot
Restart=always
RestartSec=5
UNIT
systemctl daemon-reload
systemctl start alex-bot.service
gitea_require netops/routers
gitea_setup_done
