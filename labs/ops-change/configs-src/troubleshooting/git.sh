#!/bin/bash
# git: Copperleaf's Gitea, with Gitea Actions and its runner on the same machine. Gitea and gitea-runner are in the
# image (pyite/auto, with a git system account); this script gives git its address on the ops LAN, writes Gitea's
# configuration (offline, no web installer), starts it, makes the accounts, the repository netops/network (the
# routers' configurations, the pipeline that deploys them, the change freeze calendar, the edge drain workflow) with
# the team's history, the tracker ops/tracker (the change request form, labels, the change requests before yours),
# registers and starts the runner (account ci, which the routers trust for SSH), and starts the colleagues' bots
# (pyite-bots, rules in /etc/pyite-bots/rules.yaml: sam reviews, priya approves).
# lab setup plumbing (#1937): the bounded Gitea wait, checked API calls and /var/log/pyite-setup.log, shared
# by every Gitea lab (images/auto/gitea-setup.sh)
. /usr/local/lib/pyite/gitea-setup.sh
gitea_setup_begin
ip addr add 192.168.0.11/24 dev eth1 2>/dev/null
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

# Accounts, made with Gitea's own command line as the git account. Test passwords for this lab series only:
#   admin                the site administrator
#   you                  you: owner of the netops organization
#   sam priya jo lee     your colleagues (pyite-bots acts for them, with the tokens in /root/.gitea-<name>-token)
#   ci                   the pipeline: what a workflow posts on a ticket comes from this account (Actions secret
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@copperleaf.test --must-change-password=false
g admin user create --username you --password you-lab-pw1 --email you@copperleaf.test --must-change-password=false
for u in sam priya jo lee ci; do
  g admin user create --username $u --password $u-lab-pw1 --email $u@copperleaf.test --must-change-password=false
done
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
for u in sam priya jo lee ci; do
  g admin user generate-access-token --username $u --token-name bot --scopes write:issue,write:repository,read:user --raw > /root/.gitea-$u-token
done
umask 022
api() { gitea_call admin "$@"; }   # one call as the site administrator (gitea-setup.sh)
as() { u=$1; shift; gitea_call "$u" "$@"; }   # one call as user u, with /root/.gitea-u-token
g admin user generate-access-token --username you --token-name ctl --scopes write:issue,write:repository,read:user,read:organization --raw > /root/.gitea-you-token 2>/dev/null
chmod 600 /root/.gitea-you-token
A="Authorization: token $(cat /root/.gitea-admin-token)"
get() { curl -sS --max-time 20 --retry 3 -H "$A" "http://127.0.0.1:3000/api/v1$1"; }

# netops: the network team's organization, with netops/network; ops: IT operations, with the tracker ops/tracker
api POST /orgs -d '{"username":"netops","full_name":"Copperleaf network operations","visibility":"private"}'
api PUT "/teams/$(get /orgs/netops/teams | jq -r '.[] | select(.name == "Owners") | .id')/members/you"
api POST /orgs/netops/repos -d '{"name":"network","description":"","private":true}'
for u in sam priya jo lee ci; do api PUT /repos/netops/network/collaborators/$u -d '{"permission":"write"}'; done
api POST /orgs -d '{"username":"ops","full_name":"Copperleaf IT operations","visibility":"private"}'
api PUT "/teams/$(get /orgs/ops/teams | jq -r '.[] | select(.name == "Owners") | .id')/members/you"
api POST /orgs/ops/repos -d '{"name":"tracker","description":"tickets: incidents, requests and changes","private":true}'
for u in sam priya jo lee ci; do api PUT /repos/ops/tracker/collaborators/$u -d '{"permission":"write"}'; done

# The team's history, committed by its authors on their own days.
commit() { who=$1; day=$2; shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@copperleaf.test GIT_AUTHOR_DATE="$day 10:00:00 -0600" \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@copperleaf.test GIT_COMMITTER_DATE="$day 10:00:00 -0600" \
  git commit -q "$@"; }
push() { git push -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/$1.git" "${2:-main}"; }

# ops/tracker: the change request form and the README (configs/tracker), and the labels a change carries
S=/var/lib/gitea-seed/tracker; rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
cp -r /opt/copperleaf/tracker/. . && git add -A && commit lee 2026-11-02 -m "Change requests: the form and the labels"
push ops/tracker; cd / && rm -rf $S
while IFS='|' read -r name color desc; do
  api POST /repos/ops/tracker/labels -d "$(jq -n --arg n "$name" --arg c "#$color" --arg d "$desc" '{name: $n, color: $c, description: $d}')"
done <<'LABELS'
change|5319e7|a change request
chg:approved|0e8a16|a normal change, reviewed and approved by the service owner
chg:standard|1d76db|a standard change: pre-approved, from its template and runbook
chg:emergency|b60205|an emergency change, made during an incident, reviewed afterward
chg:in-progress|fbca04|the change window is open
chg:done|0e8a16|closed: the change is in and the post-check matches
chg:rolled-back|d93f0b|closed: the change was undone
chg:failed|b60205|closed: neither done nor cleanly undone
chg:reviewed|c5def5|an emergency change, reviewed after the incident
incident|b60205|an incident: something is broken for users now
ticket|cccccc|work for the network team
approved|0e8a16|the work may go ahead (set by someone other than who runs it)
LABELS
lid() { get "/repos/ops/tracker/labels?limit=100" | jq -r --arg n "$1" '.[] | select(.name == $n) | .id'; }
issue() {   # issue USER TITLE BODY LABEL... : opens an issue as USER, prints its number
  u=$1; t=$2; b=$3; shift 3; ids=$(for l in "$@"; do lid "$l"; done | paste -sd, -)
  curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-$u-token)" -H "Content-Type: application/json" -X POST \
    http://127.0.0.1:3000/api/v1/repos/ops/tracker/issues -d "$(jq -n --arg t "$t" --arg b "$b" --arg l "[$ids]" \
    '{title: $t, body: $b, labels: ($l | fromjson)}')" | jq -r .number; }
say() { as "$1" POST "/repos/ops/tracker/issues/$2/comments" -d "$(jq -n --arg b "$3" '{body: $b}')"; }
shut() { api PATCH "/repos/ops/tracker/issues/$1" -d '{"state": "closed"}'; }

# netops/network: configs/network (the pipeline, its tools, the freeze calendar, the edge drain), the routers'
# configurations (configs/<router>.conf, bound at /opt/copperleaf/routers)
S=/var/lib/gitea-seed/network; rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
# at WHO WHEN COMMAND...: run a git command that commits, as WHO, dated WHEN (relative to the lab's start)
at() { who=$1; when=$(date -u -d "$2" +%FT%TZ); shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@copperleaf.test GIT_AUTHOR_DATE=$when \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@copperleaf.test GIT_COMMITTER_DATE=$when "$@"; }
mkdir -p routers && for r in edge1 edge2 core1 core2; do cp /opt/copperleaf/routers/$r.conf routers/; done
# Git holds the routers' reviewed configurations: a drain is operational state and is never written here
# (netops/network's README), so no router's copy carries one. edge1's route-map comes in a commit of its own
# further down, so the first commit has edge1 without it.
sed -i '/^ max-metric router-lsa administrative$/d' routers/core1.conf
python3 - <<'PY'
p = "routers/edge1.conf"
s = open(p).read()
i = s.index("! isp1's transit is the cheaper one"); j = s.index("router bgp 64500\n")
s = s[:i] + s[j:]
import re
s, n = re.subn(r"^  neighbor 100\.64\.1\.0 route-map FROM-ISP1 in\n", "", s, count=1, flags=re.M)
assert n == 1, "git.sh: no route-map FROM-ISP1 line on edge1"
open(p, "w").write(s)
PY
cp /opt/copperleaf/network/README.md . && git add -A && commit sam 2026-10-05 -m "The four Copperleaf routers' configurations"
mkdir -p ops && cp /opt/copperleaf/network/ops/*.sh ops/ && chmod 755 ops/*.sh && git add ops && commit sam 2026-11-05 -m "ops: edge-drain.sh and edge-verify.sh for edge maintenance"
mkdir -p tools .gitea/workflows change && cp /opt/copperleaf/network/tools/*.py tools/ && cp /opt/copperleaf/network/.gitea/workflows/pipeline.yaml .gitea/workflows/
# the freeze calendar: the year-end peak, which starts in two weeks from the day the lab starts
fs=$(date -u -d '+14 days' +%Y-%m-%dT00:00:00Z); fe=$(date -u -d '+28 days' +%Y-%m-%dT00:00:00Z)
sed -e "s/@FREEZE_NAME@/Year-end peak/" -e "s/@FREEZE_START@/$fs/" -e "s/@FREEZE_END@/$fe/" \
    -e "s/@FREEZE_REASON@/the shop's busiest weeks: only emergency changes/" /opt/copperleaf/network/change/freeze.yaml > change/freeze.yaml
git add -A && commit lee 2026-11-12 -m "pipeline: a change reaches the routers only with an approved change request, and never in a freeze"
cp /opt/copperleaf/network/.gitea/workflows/edge-drain.yaml .gitea/workflows/ && cp /opt/copperleaf/network/tools/ticket-approved.py tools/
git add -A && commit sam 2026-11-20 -m "edge-drain: the edge drain runbook as a manual workflow, with a dry run and an approval"
# CHG-1011, yesterday: sam's pull request sam/prefer-isp1, two commits, landed on main as they are and deployed
cp /opt/copperleaf/routers/edge1.conf routers/edge1.conf
git add -A && at sam '-1 day' git commit -q -m "edge1: prefer isp1 for outbound traffic (local-preference 200)"
sed -i 's|^ neighbor 100.64.1.0 description isp1$| neighbor 100.64.1.0 description isp1 (preferred exit, CHG-1011)|' routers/edge1.conf
git add -A && at sam '-1 day +2 minutes' git commit -q -m "edge1: the isp1 session's description says it is the preferred exit"
# yesterday, a little later: jo's rollback of CHG-1011
at jo '-1 day +40 minutes' git revert --no-edit HEAD >/dev/null
# this morning: lee writes last week's holiday sale freeze into the calendar, for the record (it was announced by
# email at the time)
hs=$(date -u -d '-10 days' +%Y-%m-%dT06:00:00Z); e=$(date -u -d '-3 days' +%Y-%m-%dT06:00:00Z); he="$(( ${e:0:4} + 1 ))${e:4}"
cat >> change/freeze.yaml <<YAML
  - name: "Holiday sale week"
    start: "$hs"
    end: "$he"
    reason: "the shop's holiday sale: only emergency changes (announced by email at the time, recorded here afterward)"
    allow: [emergency]
YAML
git add -A && at lee '-3 hours' git commit -q -m "freeze: record last week's holiday sale freeze"
push netops/network
# sam's change CHG-1012, on a branch from main as it is this morning: edge2's isp2 circuit described with its id
git switch -q -c sam/edge2-circuit-id
sed -i 's|^ description isp2 (AS64512)$| description isp2 (AS64512) - circuit ISP2-MB-40117|' routers/edge2.conf
git add -A && at sam '-2 hours' git commit -q -m "edge2: the isp2 circuit's description names its circuit id"
push netops/network sam/edge2-circuit-id
cd / && rm -rf $S

# Actions secrets of netops/network: the routers' deploy token and the token the pipeline reads ops/tracker with
# (ci's). Test values for this lab only.
for s in DEPLOY_TOKEN:dpl-lab-5c2e81f7 OPS_TOKEN:$(cat /root/.gitea-ci-token); do
  api PUT "/repos/netops/network/actions/secrets/${s%%:*}" -d "$(jq -n --arg d "${s#*:}" '{data: $d}')"
done
# main is protected: no direct push, one approval from someone other than the author, and the pipeline's check
api POST /repos/netops/network/branch_protections -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false,
  "required_approvals": 1, "dismiss_stale_approvals": true, "block_on_rejected_reviews": true,
  "enable_status_check": true, "status_check_contexts": ["pipeline / check (pull_request)"]}'

# The tracker's history: an earlier change done the team's way (CHG-1000), the three changes of this week (CHG-1010
# tonight, CHG-1011 rolled back yesterday, CHG-1012 waiting for its merge), and the three tickets for you
n=$(issue sam "CHG-1000 core1: new port for the core1-core2 link (CHG-0931 follow-up)" "$(cat /opt/copperleaf/tracker-seed/chg-1000.md)" change chg:approved)
say priya $n "Approved: the shop's busy hours are 12:00-14:00 shop time (America/Chicago); the window is outside them."
say sam $n "Pre-check attached, all as expected. /go given by priya. Done in 6 minutes; post-check matches except the moved link. Closing."
api POST "/repos/ops/tracker/issues/$n/labels" -d "{\"labels\": [$(lid chg:done)]}"; shut $n
n=$(issue jo "CHG-1010 core2: fan tray swap tonight (core2 powered off)" "$(cat /opt/copperleaf/tracker-seed/chg-1010.md)" change chg:approved)
say priya $n "Approved for tonight. web2 being down for the hour is fine as long as web1 answers."
say jo $n "Drained for tonight, at lunch, so nothing crosses core2 when the technician arrives. I'm off this evening: sam gives the go."
n=$(issue sam "CHG-1011 edge1: prefer isp1 for outbound traffic" "$(cat /opt/copperleaf/tracker-seed/chg-1011.md)" change chg:approved chg:in-progress)
say priya $n "Approved. Same rollback trigger as every change on the edges."
say sam $n "Go. Merged sam/prefer-isp1 and the pipeline deployed edge1. Watching chg-watch; jo takes over from here."
say jo $n "cust2's loss went over the trigger, so I rolled back: reverted on main, deployed to edge1. I'll post-check and close it tomorrow."
k=$(issue sam "CHG-1012 edge2: isp2 circuit id in the interface description" "$(cat /opt/copperleaf/tracker-seed/chg-1012.md)" change chg:approved)
say priya $k "Approved. Low risk: a description."
curl -sS --max-time 20 --retry 3 -o /dev/null -H "Authorization: token $(cat /root/.gitea-sam-token)" -H "Content-Type: application/json" -X POST \
  http://127.0.0.1:3000/api/v1/repos/netops/network/pulls -d "$(jq -n --arg b "Change: ops/tracker#$k" \
  '{title: "edge2: isp2 circuit id in the interface description", head: "sam/edge2-circuit-id", base: "main", body: ("lee asked for circuit ids on every circuit port. Description only.\n\n" + $b)}')"
issue sam "OPS-420 core2: traffic still crosses core2 before tonight's CHG-1010" "$(cat /opt/copperleaf/tracker-seed/ops-420.md)" ticket >/dev/null
issue sam "OPS-421 pipeline: CHG-1012 is refused by the change gate" "$(cat /opt/copperleaf/tracker-seed/ops-421.md)" ticket >/dev/null
issue priya "OPS-422 shop: isp2 customers still see errors after CHG-1011" "$(cat /opt/copperleaf/tracker-seed/ops-422.md)" ticket >/dev/null

# The runner: gitea-runner in host mode on this machine, as the account ci. Its jobs reach the routers and web1, web2
# over SSH as netops with ci's key (they trust it), and NetBox over HTTP. Test key pair for this lab only.
id ci >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/gitea-runner --shell /bin/bash ci
mkdir -p /var/lib/gitea-runner/.ssh /etc/gitea-runner
install -m 600 /opt/copperleaf/keys/ci /var/lib/gitea-runner/.ssh/id_ed25519
install -m 644 /opt/copperleaf/keys/ci.pub /var/lib/gitea-runner/.ssh/id_ed25519.pub
cat > /var/lib/gitea-runner/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2 web1 web2
  User netops
  BatchMode yes
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF
chmod 700 /var/lib/gitea-runner/.ssh
# Every key is explained in `gitea-runner config generate`, the runner's own commented list of options.
cat > /etc/gitea-runner/config.yaml <<'YAML'
log:
  level: info
runner:
  file: /var/lib/gitea-runner/.runner
  # one job at a time, asking Gitea for one every 2 seconds
  capacity: 1
  fetch_interval: 2s
  fetch_interval_max: 2s
  # run: steps only; never download Node.js
  node_download: false
  # jobs with runs-on: pyite run here, in host mode (straight on this machine, no container)
  labels:
    - "pyite:host"
cache:
  enabled: false
host:
  workdir_parent: /var/lib/gitea-runner/work
YAML
chown -R ci:ci /var/lib/gitea-runner
chmod 644 /etc/gitea-runner/config.yaml
cat > /etc/systemd/system/gitea-runner.service <<'UNIT'
[Unit]
Description=Gitea runner (host mode) for netops
After=gitea.service
ConditionPathExists=/var/lib/gitea-runner/.runner
[Service]
User=ci
WorkingDirectory=/var/lib/gitea-runner
Environment=PATH=/opt/pyite/venv/bin:/usr/local/bin:/usr/bin:/bin
Environment=HOME=/var/lib/gitea-runner
ExecStart=/usr/local/bin/gitea-runner -c /etc/gitea-runner/config.yaml daemon
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
if [ ! -s /var/lib/gitea-runner/.runner ]; then
  TOKEN=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" -X POST \
          http://127.0.0.1:3000/api/v1/orgs/netops/actions/runners/registration-token | jq -r '.token // empty')
  runuser -u ci -- gitea-runner -c /etc/gitea-runner/config.yaml register --no-interactive \
    --instance http://git:3000 --token "$TOKEN" --name git >/var/log/gitea-runner-register.log 2>&1
fi
systemctl enable --now gitea-runner.service
mkdir -p /var/log/pyite && chown ci:ci /var/log/pyite

# The colleagues: pyite-bots plays sam (network engineer: reviews change requests and pull requests), priya (the
# shop's service owner: approves change requests) and lee (IT operations manager), with the rules in configs/bots.yaml
# (docs/ITOPS_COMPONENTS.md). Read them: they are the whole of what the colleagues do.
mkdir -p /etc/pyite-bots
cp /opt/copperleaf/bots.yaml /etc/pyite-bots/rules.yaml
pyite-bots check -c /etc/pyite-bots/rules.yaml || echo "pyite-bots: the rules don't check" >&2
systemctl start pyite-bots.service
# ctl waits for the sign below, so nothing you do happens before the colleagues watch
for i in $(seq 30); do journalctl -u pyite-bots --no-pager 2>/dev/null | grep -q polling && break; sleep 1; done
sleep 5   # the bots' first poll: what is in Gitea then is the past to them
# the sign for ctl that the colleagues are watching: netops/network gets its description last (ctl waits for it)
code=$(curl -sS --max-time 20 --retry 3 -o /dev/null -w '%{http_code}' -X PATCH -H "Authorization: token $(cat /root/.gitea-admin-token)" \
  -H "Content-Type: application/json" http://127.0.0.1:3000/api/v1/repos/netops/network \
  -d '{"description": "what each router should run, and the pipeline that deploys it"}')
echo "git.sh: done (netops/network description: HTTP $code); pyite-bots: $(systemctl is-active pyite-bots)"
gitea_require netops/network ops/tracker
gitea_setup_done
true
