#!/bin/bash
# git: Copperleaf's Gitea, with Gitea Actions and its runner on the same machine. Gitea and gitea-runner are in the
# image (pyite/auto, with a git system account); this script gives git its address on the ops LAN, writes Gitea's
# configuration (offline, no web installer), starts it, makes the accounts, the organization netops with its two
# repositories and the team's history (netops/network: the routers' configurations, the deploy pipeline and the
# drain scripts, with last night's change CHG-1014 merged; netops/docs: the published network documentation), the
# ticket tracker ops/tracker (the severity table, the incident form, the change ticket CHG-1014), protects main,
# registers and starts the runner (account ci, which the routers trust for their deploy), arms the deploy window
# (90 seconds later) and starts the colleagues' bots (pyite-bots, rules in /etc/pyite-bots/rules.yaml, below).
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
#   statuspage           the status page's link to the incident ticket (status-sync on mon)
#   ci                   the pipeline: what a workflow posts on a ticket comes from this account (Actions secret
#                        CI_TOKEN of netops/network), not a bot, so the bots answer it
g admin user create --admin --username admin --password Admin-lab-pw1 --email admin@copperleaf.test --must-change-password=false
g admin user create --username you --password you-lab-pw1 --email you@copperleaf.test --must-change-password=false
for u in sam priya jo lee ci statuspage; do
  g admin user create --username $u --password $u-lab-pw1 --email $u@copperleaf.test --must-change-password=false
done
umask 077
g admin user generate-access-token --username admin --token-name lab-setup --scopes all --raw > /root/.gitea-admin-token
for u in you sam priya jo lee ci statuspage; do
  g admin user generate-access-token --username $u --token-name bot --scopes write:issue,write:repository,read:user --raw > /root/.gitea-$u-token
done
umask 022
api() { gitea_call admin "$@"; }   # one call as the site administrator (gitea-setup.sh)
as() { u=$1; shift; gitea_call "$u" "$@"; }   # one call as user u, with /root/.gitea-u-token
api POST /orgs -d '{"username":"netops","full_name":"Copperleaf network operations","visibility":"private"}'
owners=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/netops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/you"
api POST /orgs/netops/repos -d '{"name":"network","description":"router configurations, the pipeline that deploys them, and the scripts the team runs","private":true}'
api POST /orgs/netops/repos -d '{"name":"docs","description":"the network documentation, published from NetBox","private":true}'
# the label of a revert pull request during an incident: jo's bot reviews pull requests that carry it (a pull
# request opened by a bot account starts no other bot's rule; a label does)
api POST /repos/netops/network/labels -d '{"name":"rollback","color":"#e03131","description":"reverts a change during an incident"}'
for r in network docs; do
  for u in sam priya jo lee; do api PUT /repos/netops/$r/collaborators/$u -d '{"permission":"write"}'; done
done
# the ticket tracker of the whole of IT operations: organization ops, repository tracker
api POST /orgs -d '{"username":"ops","full_name":"Copperleaf IT operations","visibility":"private"}'
owners=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/ops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/you"
api POST /orgs/ops/repos -d '{"name":"tracker","description":"tickets: incidents, requests and changes","private":true,"auto_init":true,"readme":"Default"}'
for u in sam priya jo lee ci statuspage; do api PUT /repos/ops/tracker/collaborators/$u -d '{"permission":"write"}'; done
# the pipeline's token for the tracker, as an Actions secret of netops/network (a workflow reads ${{ secrets.CI_TOKEN }})
api PUT /repos/netops/network/actions/secrets/CI_TOKEN -d "$(jq -n --arg d "$(cat /root/.gitea-ci-token)" '{data: $d}')"


# The team's history: each repository as it was before this lab, committed by its authors on their own days.
commit() { who=$1; day=$2; shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@copperleaf.test GIT_AUTHOR_DATE="$day 10:00:00 -0800" \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@copperleaf.test GIT_COMMITTER_DATE="$day 10:00:00 -0800" \
  git commit -q "$@"; }
# put FILE: write FILE (from the here-document that follows) into the work tree and stage it
put() { mkdir -p "$(dirname "$1")"; cat > "$1"; git add "$1"; }
push() { git push -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/$org/$repo.git" "${1:-main}"; }

org=netops; repo=network; S=/var/lib/gitea-seed/$repo
rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
put README.md <<'EOF_SEED'
# netops/network

The configuration of Copperleaf's four routers, the pipeline that deploys it, and the scripts the team runs.

- `routers/<router>.conf`: each router's whole FRR configuration (edge1, edge2, core1, core2). What is on main is
  what the routers should run.
- `.gitea/workflows/deploy.yaml`: the deploy. It runs on every push to main that changes `routers/`, and in the
  deploy window (started by the scheduler with the input `reason: window`). `tools/deploy.sh` sends each router
  its file; the router's `frr-apply` applies only the lines that differ and logs them.
- `ops/`: scripts for the routers over SSH as `netops`: `edge-drain.sh` and `edge-verify.sh` take an edge router's
  traffic away (drain) and give it back (restore), as the runbook does by hand.

main is protected: every change is a pull request with one approval, and every change has a ticket (CHG-…) in
ops/tracker. Changes merged after 18:00 go out in the next deploy window.
EOF_SEED
# routers/: each router's configuration as the lab starts it (the same text as configs/<router>.conf in the lab's
# folder; change both together)
mkdir -p routers
put routers/edge1.conf <<'EOF_SEED'
frr defaults traditional
hostname edge1
service integrated-vtysh-config
!
! the shop's /24, held here as one route: the cores' two /26s are inside it (OSPF), the rest is dropped
ip route 198.51.100.0/24 blackhole
!
interface lo
 ip address 10.255.0.1/32
 ip ospf area 0
!
interface eth2
 description isp1 (AS64511)
 ip address 100.64.1.1/31
!
interface eth3
 description core1
 ip address 10.0.0.0/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description edge2
 ip address 10.0.0.6/31
 ip ospf network point-to-point
 ip ospf area 0
!
! what we announce to an ISP: our /24 only
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24
!
! what we take from an ISP: anything but our own space, nothing longer than a /24
ip prefix-list ISP-IN seq 10 deny 198.51.100.0/24 le 32
ip prefix-list ISP-IN seq 20 permit 0.0.0.0/0 le 24
!
router bgp 64500
 bgp router-id 10.255.0.1
 bgp log-neighbor-changes
 neighbor 100.64.1.0 remote-as 64511
 neighbor 100.64.1.0 description isp1
 neighbor 10.255.0.2 remote-as 64500
 neighbor 10.255.0.2 description edge2
 neighbor 10.255.0.2 update-source lo
 !
 address-family ipv4 unicast
  network 198.51.100.0/24
  neighbor 100.64.1.0 prefix-list ISP-IN in
  neighbor 100.64.1.0 prefix-list ISP-OUT out
  neighbor 10.255.0.2 next-hop-self
 exit-address-family
!
router ospf
 ospf router-id 10.255.0.1
 passive-interface lo
 ! the cores follow a default route to the nearest edge
 default-information originate always
!
EOF_SEED
put routers/edge2.conf <<'EOF_SEED'
frr defaults traditional
hostname edge2
service integrated-vtysh-config
!
! the shop's /24, held here as one route: the cores' two /26s are inside it (OSPF), the rest is dropped
ip route 198.51.100.0/24 blackhole
!
interface lo
 ip address 10.255.0.2/32
 ip ospf area 0
!
interface eth2
 description isp2 (AS64512)
 ip address 100.64.2.1/31
!
interface eth3
 description core2
 ip address 10.0.0.2/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description edge1
 ip address 10.0.0.7/31
 ip ospf network point-to-point
 ip ospf area 0
!
! what we announce to an ISP: our /24 only
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24
!
! what we take from an ISP: anything but our own space, nothing longer than a /24
ip prefix-list ISP-IN seq 10 deny 198.51.100.0/24 le 32
ip prefix-list ISP-IN seq 20 permit 0.0.0.0/0 le 24
!
router bgp 64500
 bgp router-id 10.255.0.2
 bgp log-neighbor-changes
 neighbor 100.64.2.0 remote-as 64512
 neighbor 100.64.2.0 description isp2
 neighbor 10.255.0.1 remote-as 64500
 neighbor 10.255.0.1 description edge1
 neighbor 10.255.0.1 update-source lo
 !
 address-family ipv4 unicast
  network 198.51.100.0/24
  neighbor 100.64.2.0 prefix-list ISP-IN in
  neighbor 100.64.2.0 prefix-list ISP-OUT out
  neighbor 10.255.0.1 next-hop-self
 exit-address-family
!
router ospf
 ospf router-id 10.255.0.2
 passive-interface lo
 ! the cores follow a default route to the nearest edge
 default-information originate always
!
EOF_SEED
put routers/core1.conf <<'EOF_SEED'
frr defaults traditional
hostname core1
service integrated-vtysh-config
!
interface lo
 ip address 10.255.0.3/32
 ip ospf area 0
!
interface eth2
 description edge1
 ip address 10.0.0.1/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth3
 description core2
 ip address 10.0.0.4/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description shop LAN (web1)
 ip address 198.51.100.1/26
 ip ospf area 0
!
router ospf
 ospf router-id 10.255.0.3
 passive-interface lo
 passive-interface eth4
!
EOF_SEED
put routers/core2.conf <<'EOF_SEED'
frr defaults traditional
hostname core2
service integrated-vtysh-config
!
interface lo
 ip address 10.255.0.4/32
 ip ospf area 0
!
interface eth2
 description edge2
 ip address 10.0.0.3/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth3
 description core1
 ip address 10.0.0.5/31
 ip ospf network point-to-point
 ip ospf area 0
!
interface eth4
 description shop LAN (web2)
 ip address 198.51.100.65/26
 ip ospf area 0
!
router ospf
 ospf router-id 10.255.0.4
 passive-interface lo
 passive-interface eth4
!
EOF_SEED
put tools/deploy.sh <<'EOF_SEED'
#!/bin/bash
# tools/deploy.sh COMMIT: make each router run its file in routers/. Over SSH as root with the runner's key, which
# each router accepts for one command only, frr-apply: it reads the file on standard input, dry-runs it, applies only
# the lines that differ and logs them in the router's /var/log/frr-apply.log. One line per router goes to the
# deploy log, /var/log/pyite/deploy.log on git, with the time in UTC.
set -u
c=${1:?usage: tools/deploy.sh COMMIT}
rc=0
for r in edge1 edge2 core1 core2; do
  echo "== $r"
  out=$(ssh -o BatchMode=yes "root@$r" "apply $c" < "routers/$r.conf" 2>&1); r_rc=$?
  echo "$out"
  [ $r_rc = 0 ] || rc=1
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) deploy commit=$c $r: $(head -n1 <<<"$out")" >> /var/log/pyite/deploy.log 2>/dev/null
done
exit $rc
EOF_SEED
chmod 755 tools/deploy.sh; git add tools/deploy.sh
put .gitea/workflows/deploy.yaml <<'EOF_SEED'
# deploy: main -> the routers. On every push to main that changes routers/, and in the deploy window (the scheduler
# starts it with reason: window). Only run: steps, so nothing is fetched from outside the lab.
name: deploy
on:
  push:
    branches: [main]
    paths: ["routers/**"]
  workflow_dispatch:
    inputs:
      reason:
        description: why this deploy runs (window, or a change ticket)
        required: true
        default: window
permissions:
  contents: read
jobs:
  deploy:
    runs-on: pyite
    steps:
      - name: Check out main
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" refs/heads/main
          git checkout -q --detach FETCH_HEAD
          git log --oneline -3
      - name: Apply each router's configuration
        run: tools/deploy.sh "$(git rev-parse --short=10 HEAD)"
EOF_SEED
put ops/lib.sh <<'EOF_SEED'
# ops/lib.sh: sourced by the scripts in ops/. `run CMD ARGS...` prints the command, runs it, and appends one JSON
# line to the command log: {"t": <seconds since 1970>, "cmd": "...", "rc": <exit code>, "by": "<who>"}.
# The pipeline's runner (account ci on git) logs to /var/log/pyite/workflow-commands.jsonl as "workflow";
# set OPS_LOG and OPS_BY to log elsewhere or as someone else. A log that can't be written is skipped, never fatal.
OPS_LOG=${OPS_LOG:-/var/log/pyite/workflow-commands.jsonl}
OPS_BY=${OPS_BY:-workflow}

run() {
  printf '+ %s\n' "$*"
  "$@"
  local rc=$?
  jq -cn --argjson t "$(date +%s.%3N)" --arg cmd "$*" --argjson rc "$rc" --arg by "$OPS_BY" \
    '{t: $t, cmd: $cmd, rc: $rc, by: $by}' >> "$OPS_LOG" 2>/dev/null || true
  return $rc
}

# the edge router on the other side, its ISP's customer prefix, and the ISP's address on each edge
other_edge() { case $1 in edge1) echo edge2 ;; edge2) echo edge1 ;; esac; }
isp_prefix() { case $1 in edge1) echo 203.0.113.0/24 ;; edge2) echo 192.0.2.0/24 ;; esac; }
isp_addr()   { case $1 in edge1) echo 100.64.1.0 ;; edge2) echo 100.64.2.0 ;; esac; }
loopback()   { case $1 in edge1) echo 10.255.0.1 ;; edge2) echo 10.255.0.2 ;; esac; }

# best_hop EDGE PREFIX: the next hop of EDGE's best BGP path to PREFIX (empty when it has none)
best_hop() {
  ssh "$1" "show bgp ipv4 unicast $2 json" 2>/dev/null |
    jq -r '[.paths[]? | select(.bestpath.overall == true) | .nexthops[0].ip][0] // empty' 2>/dev/null
}
EOF_SEED
chmod 755 ops/lib.sh; git add ops/lib.sh
commit sam 2026-09-08 -m "netops/network: the routers' configurations and the deploy pipeline"
put ops/edge-drain.sh <<'EOF_SEED'
#!/bin/bash
# edge-drain.sh EDGE drain|restore [--dry-run]: take an edge router's traffic away before work on it or its ISP
# circuit (drain), or give it back (restore). EDGE is edge1 or edge2.
#   drain:   1. BGP graceful shutdown (RFC 8326): the routes it sends carry GRACEFUL_SHUTDOWN, so its ISP and the
#               other edge prefer other paths
#            2. wait until the other edge reaches the ISP's customers through its own ISP
#            3. OSPF max-metric (RFC 6987): the cores route around it
#   restore: the same in reverse: OSPF first, then BGP.
# --dry-run prints the commands without running them. Every command run is logged (ops/lib.sh).
set -u
. "$(dirname "$0")/lib.sh"
usage() { echo "usage: $0 edge1|edge2 drain|restore [--dry-run]" >&2; exit 2; }
edge=${1:-}; action=${2:-}; dry=${3:-}
case $edge in edge1|edge2) ;; *) usage ;; esac
case $action in drain|restore) ;; *) usage ;; esac
case $dry in ""|--dry-run) ;; *) usage ;; esac

bgp_on='configure terminal
router bgp 64500
 bgp graceful-shutdown'
bgp_off='configure terminal
router bgp 64500
 no bgp graceful-shutdown'
ospf_on='configure terminal
router ospf
 max-metric router-lsa administrative'
ospf_off='configure terminal
router ospf
 no max-metric router-lsa administrative'

if [ "$action" = drain ]; then cmds=("$bgp_on" "$ospf_on"); else cmds=("$ospf_off" "$bgp_off"); fi
if [ -n "$dry" ]; then
  echo "Plan for $action $edge (dry run: nothing is changed):"
  for c in "${cmds[@]}"; do printf "ssh %s '%s'\n" "$edge" "$c"; done
  exit 0
fi

run ssh "$edge" "${cmds[0]}" || exit 1
if [ "$action" = drain ]; then
  o=$(other_edge "$edge"); p=$(isp_prefix "$edge"); want=$(isp_addr "$o")
  echo "waiting until $o reaches $p through its own ISP ($want)"
  for i in $(seq 60); do [ "$(best_hop "$o" "$p")" = "$want" ] && break; sleep 2; done
  [ "$(best_hop "$o" "$p")" = "$want" ] || { echo "$o still doesn't use $want for $p after 2 minutes"; exit 1; }
fi
run ssh "$edge" "${cmds[1]}" || exit 1
echo "$action $edge: done"
EOF_SEED
chmod 755 ops/edge-drain.sh; git add ops/edge-drain.sh
put ops/edge-verify.sh <<'EOF_SEED'
#!/bin/bash
# edge-verify.sh EDGE drained|restored: check that an edge router is in the state edge-drain.sh left it in.
#   drained:  EDGE's running configuration has both bgp graceful-shutdown and max-metric router-lsa administrative,
#             and the other edge reaches EDGE's ISP's customers through its own ISP
#   restored: neither line, and the other edge reaches them through EDGE again (next hop EDGE's loopback)
# It waits up to 2 minutes for BGP to settle. Exit 0 when the state is right, 1 when it isn't.
set -u
. "$(dirname "$0")/lib.sh"
usage() { echo "usage: $0 edge1|edge2 drained|restored" >&2; exit 2; }
edge=${1:-}; want=${2:-}
case $edge in edge1|edge2) ;; *) usage ;; esac
case $want in drained|restored) ;; *) usage ;; esac
o=$(other_edge "$edge"); p=$(isp_prefix "$edge")
if [ "$want" = drained ]; then hop=$(isp_addr "$o"); else hop=$(loopback "$edge"); fi

for i in $(seq 60); do
  conf=$(ssh "$edge" 'show running-config')
  g=$(grep -c '^ bgp graceful-shutdown$' <<<"$conf"); m=$(grep -c '^ max-metric router-lsa administrative$' <<<"$conf")
  best=$(best_hop "$o" "$p")
  if [ "$want" = drained ]; then [ "$g" = 1 ] && [ "$m" = 1 ] && [ "$best" = "$hop" ] && ok=1 || ok=
  else [ "$g" = 0 ] && [ "$m" = 0 ] && [ "$best" = "$hop" ] && ok=1 || ok=; fi
  [ -n "$ok" ] && break
  sleep 2
done
echo "$edge: bgp graceful-shutdown $([ "$g" = 1 ] && echo on || echo off), ospf max-metric $([ "$m" = 1 ] && echo on || echo off)"
echo "$o: best path to $p via ${best:-nothing}"
if [ -n "$ok" ]; then echo "verify: $edge is $want"; exit 0; fi
echo "verify: $edge is NOT $want (wanted the best path via $hop)"; exit 1
EOF_SEED
chmod 755 ops/edge-verify.sh; git add ops/edge-verify.sh
commit sam 2026-11-05 -m "ops: edge-drain.sh and edge-verify.sh for edge maintenance"

# Last night's change, CHG-1014, as it was merged: sam's commit on a branch, reviewed by jo, merged by sam at 21:40
# Copperleaf time (US Pacific). It waits on main for the next deploy window, like every change merged after 18:00.
y=$(TZ=America/Los_Angeles date -d yesterday +%F)
git checkout -q -b chg-1014
python3 - routers/edge1.conf <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
add = ("! CHG-1014: drop the replies to the scanner that hammers the shop's login page (203.0.113.66)\n"
       "ip route 203.0.113.0/24 blackhole\n!\n")
s = s.replace("interface lo\n", add + "interface lo\n", 1)
open(p, "w").write(s)
PY
git add routers/edge1.conf
GIT_AUTHOR_NAME=sam GIT_AUTHOR_EMAIL=sam@copperleaf.test GIT_AUTHOR_DATE="$y 21:31:00 -0800" \
GIT_COMMITTER_NAME=sam GIT_COMMITTER_EMAIL=sam@copperleaf.test GIT_COMMITTER_DATE="$y 21:31:00 -0800" \
  git commit -q -m "edge1: null-route the scanner hitting the shop's login (CHG-1014)" \
  -m "The scanner at 203.0.113.66 has been trying passwords on the shop's login page since Monday. A blackhole route on edge1 drops our replies to it, so its sessions never complete."
git checkout -q main
GIT_AUTHOR_NAME=sam GIT_AUTHOR_EMAIL=sam@copperleaf.test GIT_AUTHOR_DATE="$y 21:40:00 -0800" \
GIT_COMMITTER_NAME=sam GIT_COMMITTER_EMAIL=sam@copperleaf.test GIT_COMMITTER_DATE="$y 21:40:00 -0800" \
  git merge -q --no-ff chg-1014 -m "Merge pull request 'CHG-1014: null-route the scanner' (#3) from chg-1014 into main" \
  -m "Reviewed-by: jo"
git branch -q -D chg-1014
# ... and last night's rollback during INC #2: sam's revert of the merge, approved by jo, at 22:11
m=$(git rev-parse HEAD)
git checkout -q -b revert-chg-1014
GIT_AUTHOR_NAME=sam GIT_AUTHOR_EMAIL=sam@copperleaf.test GIT_AUTHOR_DATE="$y 22:09:00 -0800" \
GIT_COMMITTER_NAME=sam GIT_COMMITTER_EMAIL=sam@copperleaf.test GIT_COMMITTER_DATE="$y 22:09:00 -0800" \
  git revert -q --no-edit -m 1 $m >/dev/null
git checkout -q main
GIT_AUTHOR_NAME=sam GIT_AUTHOR_EMAIL=sam@copperleaf.test GIT_AUTHOR_DATE="$y 22:11:00 -0800" \
GIT_COMMITTER_NAME=sam GIT_COMMITTER_EMAIL=sam@copperleaf.test GIT_COMMITTER_DATE="$y 22:11:00 -0800" \
  git merge -q --no-ff revert-chg-1014 -m "Merge pull request 'Revert CHG-1014 (incident)' (#4) from revert-chg-1014 into main" -m "Reviewed-by: jo"
git branch -q -D revert-chg-1014
push

org=netops; repo=docs; S=/var/lib/gitea-seed/$repo
rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
put index.md <<'EOF_SEED'
# Copperleaf Outfitters: network documentation

Published from the source of truth by the docs job; don't edit here (changes go to NetBox, then the job
publishes them again).

- [IP plan](ip-plan.md): every prefix and address
- [Devices](devices.md): routers and servers, their roles and how to reach them
- [Services](services.md): what the business runs on the network, and what each depends on
- [Contacts](contacts.md): who owns what, and the ISPs' NOCs
- [Diagram](diagram.svg)

The network: one autonomous system, AS 64500, with two edge routers, each to its own ISP (edge1 to isp1,
AS 64511; edge2 to isp2, AS 64512), and two core routers, each with one of the shop's web servers behind it.
We announce one prefix to both ISPs: 198.51.100.0/24.
EOF_SEED
put ip-plan.md <<'EOF_SEED'
# IP plan

| Prefix | Use | Where |
|---|---|---|
| 198.51.100.0/24 | the shop's public space, announced to both ISPs | edge1, edge2 (aggregate) |
| 198.51.100.0/26 | shop LAN A | core1 198.51.100.1, web1 198.51.100.10 |
| 198.51.100.64/26 | shop LAN B | core2 198.51.100.65, web2 198.51.100.74 |
| 10.255.0.0/24 | router loopbacks and router IDs | edge1 .1, edge2 .2, core1 .3, core2 .4 |
| 10.0.0.0/31 | edge1–core1 | edge1 .0, core1 .1 |
| 10.0.0.2/31 | edge2–core2 | edge2 .2, core2 .3 |
| 10.0.0.4/31 | core1–core2 | core1 .4, core2 .5 |
| 10.0.0.6/31 | edge1–edge2 | edge1 .6, edge2 .7 |
| 100.64.1.0/31 | circuit to isp1 (isp1's address space) | isp1 .0, edge1 .1 |
| 100.64.2.0/31 | circuit to isp2 (isp2's address space) | isp2 .0, edge2 .1 |
| 192.168.0.0/24 | ops LAN (management only, not routed) | see [Devices](devices.md) |
EOF_SEED
put devices.md <<'EOF_SEED'
# Devices

| Device | Role | Ops LAN | Loopback | Notes |
|---|---|---|---|---|
| edge1 | edge router, eBGP to isp1 (AS 64511) | 192.168.0.1 | 10.255.0.1 | FRR; outbound prefix list ISP-OUT |
| edge2 | edge router, eBGP to isp2 (AS 64512) | 192.168.0.2 | 10.255.0.2 | FRR; outbound prefix list ISP-OUT |
| core1 | core router, shop LAN A | 192.168.0.3 | 10.255.0.3 | FRR |
| core2 | core router, shop LAN B | 192.168.0.4 | 10.255.0.4 | FRR |
| web1 | shop web server | 192.168.0.31 | — | nginx, 198.51.100.10 |
| web2 | shop web server | 192.168.0.32 | — | nginx, 198.51.100.74 |
| ctl | ops workstation | 192.168.0.10 | — | where runbooks are run from |
| git | Gitea and its Actions runner | 192.168.0.11 | — | http://git:3000 |

Routing: OSPF area 0 between the four routers (loopbacks, the router links, the shop LANs passive); each edge
originates a default route into OSPF. iBGP between edge1 and edge2 on their loopbacks (next-hop-self).

Access: `ssh <router>` from ctl logs in as `netops`, straight into FRR's vtysh; `ssh <router> '<command>'` runs
one command. Key logins only.

Change history:
- 2026-11-18 (CHG-0412, jo): edges' outbound prefix lists renamed to one name on both, ISP-OUT (were TO-ISP1 on
  edge1, TO-ISP2 on edge2).
EOF_SEED
put services.md <<'EOF_SEED'
# Services

## shop: the Copperleaf Outfitters web shop

| | |
|---|---|
| Owner | priya |
| Served by | web1 (198.51.100.10), web2 (198.51.100.74); either one is enough |
| Health check | `http://<address>/healthz` answers `ok` |
| Depends on | core1 (web1), core2 (web2), edge1 and edge2, isp1 and isp2 |
| Customers reach it | through either ISP: 198.51.100.0/24 is announced to both |

Customer probes: cust1 (a customer of isp1) and cust2 (a customer of isp2) ask both health checks every second.
EOF_SEED
put contacts.md <<'EOF_SEED'
# Contacts

| Who | What | How |
|---|---|---|
| sam | network lead; edge routers, BGP | Gitea @sam |
| priya | owner of the shop service | Gitea @priya |
| jo | network engineer; on-call partner | Gitea @jo |
| lee | manager, IT operations | Gitea @lee |
| isp1 NOC | AS 64511, circuit 100.64.1.0/31 | noc@isp1.example, +1 555 0101 |
| isp2 NOC | AS 64512, circuit 100.64.2.0/31 | noc@isp2.example, +1 555 0102 |

Escalation for the network: the pager (you, then jo, then lee).
EOF_SEED
put diagram.svg <<'EOF_SEED'
<svg xmlns="http://www.w3.org/2000/svg" width="720" height="460" viewBox="0 0 720 460" font-family="sans-serif" font-size="13">
  <title>Copperleaf Outfitters network</title>
  <rect x="0" y="0" width="720" height="460" fill="#ffffff"/>
  <g stroke="#555" stroke-width="2">
    <line x1="180" y1="70" x2="180" y2="170"/>
    <line x1="540" y1="70" x2="540" y2="170"/>
    <line x1="200" y1="50" x2="520" y2="50"/>
    <line x1="200" y1="190" x2="520" y2="190"/>
    <line x1="180" y1="210" x2="180" y2="300"/>
    <line x1="540" y1="210" x2="540" y2="300"/>
    <line x1="200" y1="320" x2="520" y2="320"/>
    <line x1="180" y1="340" x2="180" y2="400"/>
    <line x1="540" y1="340" x2="540" y2="400"/>
  </g>
  <g fill="#e8eef7" stroke="#2b4c7e" stroke-width="2">
    <rect x="120" y="30" width="120" height="40" rx="6"/>
    <rect x="480" y="30" width="120" height="40" rx="6"/>
  </g>
  <g fill="#fdf1dc" stroke="#9a6b16" stroke-width="2">
    <rect x="120" y="170" width="120" height="40" rx="6"/>
    <rect x="480" y="170" width="120" height="40" rx="6"/>
    <rect x="120" y="300" width="120" height="40" rx="6"/>
    <rect x="480" y="300" width="120" height="40" rx="6"/>
  </g>
  <g fill="#e6f4ea" stroke="#2e7d32" stroke-width="2">
    <rect x="120" y="400" width="120" height="40" rx="6"/>
    <rect x="480" y="400" width="120" height="40" rx="6"/>
  </g>
  <g text-anchor="middle">
    <text x="180" y="55">isp1 AS 64511</text>
    <text x="540" y="55">isp2 AS 64512</text>
    <text x="180" y="195">edge1</text>
    <text x="540" y="195">edge2</text>
    <text x="180" y="325">core1</text>
    <text x="540" y="325">core2</text>
    <text x="180" y="425">web1 .10</text>
    <text x="540" y="425">web2 .74</text>
    <text x="360" y="44">100.64.0.0/31</text>
    <text x="360" y="184">10.0.0.6/31 iBGP</text>
    <text x="360" y="314">10.0.0.4/31</text>
  </g>
  <g font-size="11" fill="#444">
    <text x="188" y="125">100.64.1.0/31 eBGP</text>
    <text x="548" y="125">100.64.2.0/31 eBGP</text>
    <text x="188" y="260">10.0.0.0/31</text>
    <text x="548" y="260">10.0.0.2/31</text>
    <text x="188" y="375">198.51.100.0/26</text>
    <text x="548" y="375">198.51.100.64/26</text>
    <text x="250" y="240">AS 64500, OSPF area 0</text>
    <text x="250" y="256">announces 198.51.100.0/24 to both ISPs</text>
  </g>
</svg>
EOF_SEED
commit jo 2026-12-01 -m "Publish the network documentation (from NetBox)"
push
cd / && rm -rf /var/lib/gitea-seed

# main of netops/network is protected: no direct push, one approval from someone other than the author, stale
# approvals dismissed, a review that requests changes blocks the merge.
api POST /repos/netops/network/branch_protections -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false,
  "required_approvals": 1, "dismiss_stale_approvals": true, "block_on_rejected_reviews": true}'

# The ticket tracker ops/tracker: its README (the severity table), the incident form, labels, and last night's
# change ticket CHG-1014.
org=ops; repo=tracker; S=/var/lib/gitea-seed/$repo
rm -rf $S && git clone -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/ops/tracker.git" $S && cd $S
put README.md <<'EOF_SEED'
# ops/tracker: Copperleaf IT operations tickets

Every piece of operations work has a ticket here: requests, changes (CHG-…), incidents and postmortems.

## Incidents

Declare an incident with the **Incident** form (New issue → Incident) as soon as customers or the business are
affected, or you think they may be. Declaring early costs little; it can be closed again. The form labels the issue
`incident`: the status page and the colleagues' bots follow issues with that label.

### Severity: the first row that is true

| Severity | When (what customers see now) | Updates to the service owner and the status page |
|---|---|---|
| SEV-1 | The shop doesn't load for any customer (both customer probes fail), or orders are lost | every 15 minutes |
| SEV-2 | The shop doesn't load for some customers (one customer probe fails), or checkout fails for everyone | every 30 minutes |
| SEV-3 | The shop loads but is degraded for some customers (slow pages, some errors); no customer probe fails | every hour, to the service owner |
| SEV-4 | No customer impact yet (one web server down while the other serves; a risk to watch) | none required |

The customer probes are cust1 (a customer of isp1) and cust2 (a customer of isp2): they ask the shop every second
from outside, as a shopper's browser would. Unsure between two rows? Take the higher severity; it can be lowered.

### Roles

| Role | Does | Doesn't |
|---|---|---|
| Incident commander | runs the response: decides, delegates, keeps the roles filled, hands over | change the network |
| Operations lead | the only one who changes the network, on the commander's word; reports back | talk to customers |
| Communications lead | updates the service owner (priya) and the status page on the cadence above | change the network |
| Scribe | keeps the timeline in the ticket: what happened and when, in UTC | decide |

One person may hold several roles; the commander holds every role nobody else has.

### The timeline

One comment per event, starting with the time in UTC: `2026-12-24T18:02:10Z cust1 probe starts failing`.

### Updates and the status page

- To priya: a comment starting `Update for @priya` with three lines: `Impact:`, `Doing:`, `Next update:`.
- To the status page: a comment `/status <state>: <message for customers>`, state one of investigating,
  identified, monitoring, resolved. No internal names, no guesses, no blame on the status page.

### Closing

Close when customers have been unaffected long enough that you're sure (the commander decides), with a
`resolved` timeline entry, a final status update, and a link to the postmortem issue (label `postmortem`).
EOF_SEED
put .gitea/ISSUE_TEMPLATE/incident.yaml <<'EOF_SEED'
name: Incident
about: Customers or the business are affected now (or may be). Declare early.
title: "INC: "
labels: ["incident"]
body:
  - type: markdown
    attributes:
      value: |
        Declare as soon as customers may be affected. The severity is the first row of the table in README.md that
        is true for what customers see now; unsure, take the higher one.
  - type: dropdown
    id: severity
    attributes:
      label: Severity
      options: ["SEV-1", "SEV-2", "SEV-3", "SEV-4"]
    validations:
      required: true
  - type: textarea
    id: impact
    attributes:
      label: Customer impact
      description: Who can't do what, and how you know (which probe or report, since when)
    validations:
      required: true
  - type: input
    id: started
    attributes:
      label: Started (UTC)
      description: When customers were first affected, as 2026-12-24T18:02:10Z
    validations:
      required: true
  - type: input
    id: commander
    attributes:
      label: Incident commander
    validations:
      required: true
  - type: input
    id: ops-lead
    attributes:
      label: Operations lead
  - type: input
    id: comms-lead
    attributes:
      label: Communications lead
  - type: input
    id: scribe
    attributes:
      label: Scribe
EOF_SEED
commit lee 2026-11-30 -m "Incident form and severity table"
python3 - .gitea/ISSUE_TEMPLATE/incident.yaml <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
open(p, "w").write(s.replace('labels: ["incident"]', 'labels: []   # triage sets the labels'))
PY
git add .gitea/ISSUE_TEMPLATE/incident.yaml
GIT_AUTHOR_NAME=jo GIT_AUTHOR_EMAIL=jo@copperleaf.test GIT_AUTHOR_DATE="$(TZ=America/Los_Angeles date -d yesterday +%F) 23:52:00 -0800" \
GIT_COMMITTER_NAME=jo GIT_COMMITTER_EMAIL=jo@copperleaf.test GIT_COMMITTER_DATE="$(TZ=America/Los_Angeles date -d yesterday +%F) 23:52:00 -0800" \
  git commit -q -m "Incident form: no default labels; triage sets them"
push

for l in 'incident:#d93f0b:an incident: customers or the business affected' \
         'change:#1d76db:a change request (CHG-…)' \
         'approved:#0e8a16:the change may go ahead (set by someone other than who runs it)' \
         'deployed:#5319e7:the change is on the routers' \
         'postmortem:#fbca04:a postmortem (blameless review) of an incident' \
         'ticket:#c5def5:work for the network team'; do
  IFS=: read -r n c d <<<"$l"
  api POST /repos/ops/tracker/labels -d "$(jq -n --arg n "$n" --arg c "$c" --arg d "$d" '{name: $n, color: $c, description: $d}')"
done
lid() { curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/repos/ops/tracker/labels \
        | jq -c "[.[] | select(.name == \"$1\" or .name == \"${2:-}\") | .id]"; }
# CHG-1014: sam's change ticket, approved by jo; it went into main last night and waits for the deploy window
cat > /tmp/chg-1014.md <<'MD'
**Why:** a scanner at 203.0.113.66 has been trying passwords on the shop's login page since Monday (about 40 a
minute; priya's report). Dropping our replies to it on edge1 makes its sessions fail.

**Change:** edge1, one line: a blackhole route for the scanner. Merged on main of netops/network (branch chg-1014).

**Risk:** low. One route on one router; nothing else changes.

**Blast radius:** traffic to the scanner only.

**Pre-check:** the shop answers from cust2.

**Rollback trigger:** cust2's probe loses more than 5 % for 30 s.

**Rollback plan:** revert the merge through the pipeline.

**When:** the next deploy window (merged after 18:00).

**Comms:** none needed (no customer impact expected).
MD
body=$(cat /tmp/chg-1014.md)
as sam POST /repos/ops/tracker/issues -d "$(jq -n --arg b "$body" --argjson l "$(lid change approved)" \
  '{title: "CHG-1014: edge1: null-route the scanner hitting the shop'"'"'s login", body: $b, labels: $l}')"
as jo POST /repos/ops/tracker/issues/1/comments -d '{"body": "Read the diff on branch chg-1014: one blackhole route on edge1, and the pre-check from cust2 is fine. Approved."}'
as sam POST /repos/ops/tracker/issues/1/comments -d '{"body": "Merged into main. Goes out in the next deploy window."}'
# Gitea's API has no "created at" for issues and comments: set the ticket's times in its database, to last night
# (21:05, 21:38 and 21:41 Copperleaf time), where the change's history puts them.
python3 - "$(TZ=America/Los_Angeles date -d 'yesterday 21:05' +%s)" "$(TZ=America/Los_Angeles date -d 'yesterday 21:38' +%s)" \
  "$(TZ=America/Los_Angeles date -d 'yesterday 21:41' +%s)" <<'PY'
import sqlite3, sys
t0, t1, t2 = map(int, sys.argv[1:])
db = sqlite3.connect("/var/lib/gitea/data/gitea.db", timeout=10)
iid = db.execute("SELECT i.id FROM issue i JOIN repository r ON r.id = i.repo_id WHERE r.lower_name='tracker' AND i.`index`=1").fetchone()[0]
db.execute("UPDATE issue SET created_unix=?, updated_unix=? WHERE id=?", (t0, t2, iid))
cids = [r[0] for r in db.execute("SELECT id FROM comment WHERE issue_id=? ORDER BY id", (iid,))]
for i, cid in enumerate(cids):
    t = t0 if i < len(cids) - 2 else (t1 if i == len(cids) - 2 else t2)
    db.execute("UPDATE comment SET created_unix=?, updated_unix=? WHERE id=?", (t, t, cid))
db.commit()
PY
# Last night, as the tracker recorded it: CHG-1014 deployed and rolled back, the incident INC #2 (closed), its
# postmortem (#3, open), an incident jo opened this morning (#4), and three tickets for you (#5 to #7). The times are
# set in the database afterwards, as for CHG-1014 (Gitea's API has no "created at").
y=$(TZ=America/Los_Angeles date -d yesterday +%F)
L() { TZ=America/Los_Angeles date -d "$y $1" +%s; }                 # a Copperleaf time last night, as seconds
U() { date -u -d "@$(L $1)" +%Y-%m-%dT%H:%M:%SZ; }                # the same instant in UTC, as inc writes it
stamp=/tmp/stamps; : > $stamp                                      # issue comment-index unix-time, one per line
cmt() { who=$1 n=$2 at=$3; shift 3
  as $who POST /repos/ops/tracker/issues/$n/comments -d "$(jq -n --arg b "$*" '{body: $b}')"; echo "$n $at" >> $stamp; }
as ci POST /repos/ops/tracker/issues/1/comments -d '{"body": "Deploy window: the deploy of netops/network main is running; this change is in it."}'; echo "1 $(L 21:45:31)" >> $stamp
inc_body=$(printf '### Severity\n\nSEV-2\n\n### Customer impact\n\nCustomers behind isp1 cannot load the shop: cust1 gets no answer from web1 or web2. cust2 is fine.\n\n### Started (UTC)\n\n%s\n\n### Incident commander\n\nyou\n\n### Operations lead\n\nsam\n\n### Communications lead\n\nyou\n\n### Scribe\n\nyou\n' "$(U 21:46:02)")
as you POST /repos/ops/tracker/issues -d "$(jq -n --arg b "$inc_body" --argjson l "$(lid incident)" '{title: "INC: the shop does not load for isp1'"'"'s customers", body: $b, labels: $l}')"
cmt you 2 $(L 21:49:20) "$(U 21:46:02) cust1's probe gets no answer from the shop (first failed probe)"
cmt you 2 $(L 21:49:30) "$(U 21:48:00) page acknowledged (you)"
cmt you 2 $(L 21:49:35) "$(U 21:49:10) incident declared SEV-2, you commander, sam operations lead"
cmt sam 2 $(L 21:49:40) "sam here: I'm operations lead on this one."
cmt you 2 $(L 21:50:20) "/status investigating: Some customers cannot load the shop. We are looking into it. Next update within 30 minutes."
cmt statuspage 2 $(L 21:50:23) "Status page updated ($(U 21:50:20), shown as \"outage\"): Investigating: Some customers cannot load the shop. We are looking into it. Next update within 30 minutes."
cmt you 2 $(L 21:53:05) "/sam drain edge1"
cmt sam 2 $(L 21:55:40) "Done: drain edge1."
cmt you 2 $(L 21:56:10) "$(U 21:55:40) mitigated: sam drained edge1; cust1's probe answers again"
cmt you 2 $(L 21:57:00) "/status monitoring: The shop loads again for all customers. We are watching it closely. Next update within 30 minutes."
cmt statuspage 2 $(L 21:57:03) "Status page updated ($(U 21:57:00), shown as \"warning\"): Monitoring: The shop loads again for all customers. We are watching it closely. Next update within 30 minutes."
cmt you 2 $(L 22:08:00) "/sam roll back CHG-1014"
cmt sam 2 $(L 22:12:30) "Rolled back: CHG-1014 (revert merged, deployed)."
cmt you 2 $(L 22:12:50) "$(U 22:12:30) CHG-1014 rolled back through the pipeline; edge1 back in service"
cmt you 2 $(L 22:19:40) "/status resolved: The shop works normally for all customers again. Thank you for your patience."
cmt you 2 $(L 22:20:00) "$(U 22:20:00) resolved: customers unaffected since the mitigation; cause rolled back. Postmortem: #3"
as you POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$(lid postmortem)" '{title: "Postmortem: INC #2", body: "Blameless review of INC #2. Timeline first: from the ticket, the pager, the probes and Git.", labels: $l}')"
as you PATCH /repos/ops/tracker/issues/2 -d '{"state": "closed"}'
as sam PATCH /repos/ops/tracker/issues/1 -d '{"state": "closed"}'
# this morning: jo opens an incident with the form and asks sam twice
as jo POST /repos/ops/tracker/issues -d "$(jq -n --arg b "$(printf '### Severity\n\nSEV-4\n\n### Customer impact\n\nNone yet: web2'"'"'s disk is 91 %% full; web1 serves.\n\n### Started (UTC)\n\n%s\n\n### Incident commander\n\njo\n\n### Operations lead\n\nsam\n\n### Communications lead\n\njo\n\n### Scribe\n\njo\n' "$(date -u -d '-40 min' +%Y-%m-%dT%H:%M:%SZ)")" '{title: "INC: web2 disk filling", body: $b}')"
as jo POST /repos/ops/tracker/issues/4/comments -d '{"body": "/ask sam status"}'
as jo POST /repos/ops/tracker/issues/4/comments -d '{"body": "sam? You usually answer in seconds."}'
# the times, into Gitea's database: issues #2 (21:49:10) and #3 (22:20:30), closed at 22:21, the comments as listed
python3 - "$stamp" "$(L 21:49:10)" "$(L 22:20:30)" "$(L 22:21:00)" "$(L 22:13:00)" <<'PY'
import sqlite3, sys
stamps = [l.split() for l in open(sys.argv[1]) if l.strip()]
t_inc, t_pm, t_close, t_chg = map(int, sys.argv[2:])
db = sqlite3.connect("/var/lib/gitea/data/gitea.db", timeout=10)
rid = db.execute("SELECT id FROM repository WHERE lower_name='tracker'").fetchone()[0]
iid = lambda n: db.execute("SELECT id FROM issue WHERE repo_id=? AND `index`=?", (rid, n)).fetchone()[0]
db.execute("UPDATE issue SET created_unix=?, updated_unix=?, closed_unix=? WHERE id=?", (t_inc, t_close, t_close, iid(2)))
db.execute("UPDATE issue SET created_unix=?, updated_unix=? WHERE id=?", (t_pm, t_pm, iid(3)))
db.execute("UPDATE issue SET updated_unix=?, closed_unix=? WHERE id=?", (t_chg, t_chg, iid(1)))
for n in (1, 2):
    want = [int(t) for k, t in stamps if int(k) == n]
    rows = [r[0] for r in db.execute("SELECT id FROM comment WHERE issue_id=? AND type=0 ORDER BY id", (iid(n),))]
    for cid, t in zip(rows[-len(want):] if want else [], want):
        db.execute("UPDATE comment SET created_unix=?, updated_unix=? WHERE id=?", (t, t, cid))
    db.execute("UPDATE comment SET created_unix=?, updated_unix=? WHERE issue_id=? AND type<>0", (t_close, t_close, iid(n)))
db.commit()
PY
# this morning's tickets for you, last: mon waits for #7 before it links the status page to the tracker
tk=$(lid ticket)
as priya POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tk" '{labels: $l, title: "Status page said all systems operational during last night'"'"'s outage",
  body: "Two customers sent screenshots: during last night'"'"'s outage (INC #2) our status page showed the shop green the whole time, while they could not load it. Customers checked the page because the shop was down, and it told them it wasn'"'"'t. Please make the page show what customers get.\n\n— priya"}')"
as lee POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tk" '{labels: $l, title: "INC #2 is closed, but the status page still says we are monitoring",
  body: "Preparing the postmortem (#3), I put the status page next to INC #2. INC #2 has its final update and was closed last night, yet this morning the page still tells customers we are watching a fix. Please get the page to match the record, and make sure the next incident'"'"'s updates all reach it.\n\n— lee"}')"
as jo POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tk" '{labels: $l, title: "The bots stopped answering",
  body: "In INC #4 I asked sam for the status twice this morning and got nothing. They worked fine last night in INC #2. Nothing changed on the bots, as far as I know.\n\n— jo"}')"
cd / && rm -rf /var/lib/gitea-seed

# The runner: gitea-runner in host mode on this machine, as the account ci. Its jobs reach the routers over SSH as
# netops with ci's key (the routers trust it: configs/router-init.sh). Test key pair for this lab series only.
id ci >/dev/null 2>&1 || useradd --system --create-home --home-dir /var/lib/gitea-runner --shell /bin/bash ci
mkdir -p /var/lib/gitea-runner/.ssh /etc/gitea-runner /var/log/pyite
cat > /var/lib/gitea-runner/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACCRWFF49XWBjCpZaM+F73b7w1p2UruMB4B866wtaG4DmwAAAJj/GX7B/xl+
wQAAAAtzc2gtZWQyNTUxOQAAACCRWFF49XWBjCpZaM+F73b7w1p2UruMB4B866wtaG4Dmw
AAAEDZu+6MC1TyggvPTFBgPDzI/lQgitit6Zey4kFdqcO8i5FYUXj1dYGMKlloz4XvdvvD
WnZSu4wHgHzrrC1obgObAAAAFWNpQGdpdCAobGFiIHRlc3Qga2V5KQ==
-----END OPENSSH PRIVATE KEY-----
KEY
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJFYUXj1dYGMKlloz4XvdvvDWnZSu4wHgHzrrC1obgOb ci@git (lab test key)' > /var/lib/gitea-runner/.ssh/id_ed25519.pub
cat > /var/lib/gitea-runner/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2
  User netops
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF
chmod 700 /var/lib/gitea-runner/.ssh && chmod 600 /var/lib/gitea-runner/.ssh/id_ed25519
# the workflow's command log (ops/lib.sh)
touch /var/log/pyite/workflow-commands.jsonl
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
chown -R ci:ci /var/lib/gitea-runner /var/log/pyite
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

touch /var/log/pyite/deploy.log && chown ci:ci /var/log/pyite/deploy.log

# The colleagues: pyite-bots plays sam, priya, jo and lee by the rules in /etc/pyite-bots/rules.yaml (below). Some rules run a command on ctl over SSH as root, with this key (ctl trusts it). A test key
# pair for this lab series only.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
printf 'Host *\n  LogLevel ERROR\n' > /root/.ssh/config && chmod 600 /root/.ssh/config   # no ssh notices in the bots' answers
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACAGx2HMgs66C8ZLx7fy9eMWtXB11c3byQ65Z7RunlEM3wAAAKDCtq8awrav
GgAAAAtzc2gtZWQyNTUxOQAAACAGx2HMgs66C8ZLx7fy9eMWtXB11c3byQ65Z7RunlEM3w
AAAEBDV2IMsL5My/VJ+60e2E8V8DFuHhaQuuBqyumv+bfuEgbHYcyCzroLxkvHt/L14xa1
cHXVzdvJDrlntG6eUQzfAAAAF3Jvb3RAZ2l0IChsYWIgdGVzdCBrZXkpAQIDBAUG
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAbHYcyCzroLxkvHt/L14xa1cHXVzdvJDrlntG6eUQzf root@git (lab test key)' > /root/.ssh/id_ed25519.pub
# inc-check: the lab's checks (lab.yaml runs them here, on git). Each prints "correct" or "not yet: <what is missing>".
# They read the records: the incident ticket and its comments in ops/tracker, the customer probes through
# Prometheus on mon, the pager's pages, edge1's configuration (through ctl) and netops/network.
cat > /usr/local/sbin/inc-check <<'PY'
#!/usr/bin/env python3
"""inc-check WHAT: the checks of lab series inc-drill (labs/ops-incident/drill/*/lab.yaml)."""
import datetime as dt, json, re, subprocess, sys, urllib.parse, urllib.request

GITEA = "http://127.0.0.1:3000/api/v1"
TOKEN = open("/root/.gitea-admin-token").read().strip()
PROM = "http://192.168.0.12:9090/api/v1"
PAGER = "http://192.168.0.12:9095/api"
TS = re.compile(r"\b(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ)\b")
ORDER = ["investigating", "identified", "monitoring", "resolved"]


def get(url, auth=True):
    h = {"Authorization": "token " + TOKEN} if auth else {}
    return json.load(urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=10))


def t(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def incident(state="all"):
    items = get(GITEA + "/repos/ops/tracker/issues?type=issues&labels=incident&state=%s&limit=50" % state)
    items = [i for i in items if i["title"].upper().startswith("INC")]
    return max(items, key=lambda i: i["number"]) if items else None


def comments(n):
    return get(GITEA + "/repos/ops/tracker/issues/%d/comments?limit=200" % n)


def field(body, name):
    m = re.search(r"^###\s+%s\s*\n+(.*?)(?=\n###|\Z)" % re.escape(name), body or "", re.S | re.M | re.I)
    return m.group(1).strip() if m else ""


def prom(q):
    r = get(PROM + "/query?" + urllib.parse.urlencode({"query": q}), auth=False)["data"]["result"]
    return {x["metric"].get("customer"): float(x["value"][1]) for x in r}


def first_fail(customer):
    """when the shop first stopped answering this customer after it had answered (Prometheus, last 2 hours, 5 s
    steps): the outage's start; failures while the lab itself started, before any success, don't count"""
    end = dt.datetime.now(dt.timezone.utc).timestamp()
    q = urllib.parse.urlencode({"query": 'ops_probe_success{target="shop",customer="%s"}' % customer,
                                "start": end - 7200, "end": end, "step": "5"})
    r = get(PROM + "/query_range?" + q, auth=False)["data"]["result"]
    seen_ok = False
    for ts, v in (r[0]["values"] if r else []):
        if float(v) == 1:
            seen_ok = True
        elif seen_ok:
            return float(ts)
    return None


def mine(cs):
    return [c for c in cs if c["user"]["login"] == "you"]


def ctl(cmd):
    return subprocess.run(["ssh", "-n", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new", "-o", "LogLevel=ERROR", "root@ctl", cmd],
                          capture_output=True, text=True, timeout=30).stdout


def say(ok, why):
    print("correct" if ok else "not yet: " + why)


def need_inc(state="all"):
    i = incident(state)
    if not i:
        say(False, "no incident ticket (an ops/tracker issue titled INC: … with the label incident)")
        sys.exit(0)
    return i


what = sys.argv[1] if len(sys.argv) > 1 else ""

if what == "severity":
    i = need_inc()
    sev = field(i["body"], "Severity")
    up = prom('avg_over_time(ops_probe_success{target="shop"}[30s])')
    down = sorted(c for c, v in up.items() if v < 0.5)
    want = {0: None, 1: "SEV-2", 2: "SEV-1"}[min(len(down), 2)]
    if want is None and first_fail("cust1"):
        want = "SEV-2"   # mitigated already: the measured impact was one customer's side
    if want is None:
        say(False, "no customer probe has failed yet: wait for the page")
    elif not field(i["body"], "Customer impact") or not TS.search(field(i["body"], "Started (UTC)")):
        say(False, "the ticket needs its Customer impact and Started (UTC) fields")
    else:
        say(sev == want, "Severity is %r; the table's first true row for what the probes measure (%s failing) is %s"
            % (sev or "empty", ", ".join(down) or "cust1", want))

elif what == "roles":
    i = need_inc()
    ic, ops = field(i["body"], "Incident commander").lstrip("@"), field(i["body"], "Operations lead").lstrip("@")
    joined = any(c["user"]["login"] == "sam" and "operations lead" in c["body"] for c in comments(i["number"]))
    say(ic.lower() == "you" and ops.lower() == "sam" and joined,
        "commander %r, operations lead %r%s" % (ic, ops, "" if joined else ", and sam hasn't joined the ticket"))

elif what == "timeline":
    i = need_inc()
    cs = [c for c in mine(comments(i["number"])) if TS.match(c["body"].strip())]
    ff = first_fail("cust1")
    st = TS.search(field(i["body"], "Started (UTC)"))
    acked = [p for p in get(PAGER + "/pages", auth=False) if p.get("acked_by") == "you"]
    if len(cs) < 2:
        say(False, "%d timeline entries (comments by you starting with a UTC time); at least 2" % len(cs))
    elif not st or not ff or abs(t(st.group(1)) - ff) > 60:
        say(False, "Started (UTC) should be when cust1's probe first failed, within a minute (Prometheus: %s)"
            % (dt.datetime.fromtimestamp(ff, dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ") if ff else "no failure yet"))
    elif not acked:
        say(False, "the page is not acknowledged by you (pyite-pager pages on mon, or the Acknowledge button)")
    else:
        say(True, "")

elif what == "asked":
    i = need_inc()
    cs = comments(i["number"])
    asked = [c for c in mine(cs) if re.match(r"^/ask sam status\s*$", c["body"].strip(), re.M)]
    answered = asked and any(c["user"]["login"] == "sam" and "network right now" in c["body"]
                             and c["id"] > asked[0]["id"] for c in cs)
    say(bool(answered), "ask sam for the network's state in the ticket (/ask sam status), and wait for his answer")

elif what == "restored":
    if not first_fail("cust1"):
        say(False, "the outage hasn't started yet: wait for the page")
        sys.exit(0)
    up = prom('min_over_time(ops_probe_success{target="shop"}[30s])')
    say(up.get("cust1") == 1 and up.get("cust2") == 1,
        "over the last 30 seconds the shop answered every probe from: %s"
        % (", ".join(c for c, v in sorted(up.items()) if v == 1) or "nobody"))

elif what == "mitigation":
    i = need_inc()
    cs = comments(i["number"])
    done = [c for c in cs if c["user"]["login"] == "sam" and re.match(r"^(Done: drain|Rolled back)", c["body"])]
    if not done:
        say(False, "no mitigation yet: sam reports 'Done: drain …' or 'Rolled back …' when he has done one")
        sys.exit(0)
    when = t(done[0]["created_at"])
    ok = False
    for c in mine(cs):
        m = TS.match(c["body"].strip())
        if m and re.search(r"drain|roll|revert|fail", c["body"], re.I) and abs(t(m.group(1)) - when) <= 180:
            ok = True
    say(ok, "a timeline entry for the mitigation (drain or rollback) with its time, within 3 minutes of sam's report")

elif what in ("status", "correction"):
    i = need_inc()
    cs = comments(i["number"])
    posted = []
    for c in cs:
        m = re.match(r"^/status\s+(investigating|identified|monitoring|resolved)\s*:\s*(.+)", c["body"].strip(), re.I | re.S)
        if m:
            posted.append((c["user"]["login"], m.group(1).lower(), " ".join(m.group(2).split())))
    shown = sum(1 for c in cs if c["user"]["login"] == "statuspage")
    ours = [p for p in posted if p[0] == "you"]
    if what == "correction":
        fixed = [p for p in ours if re.search(r"\bcorrect", p[2], re.I)]
        say(bool(fixed) and any(p[0] == "priya" for p in posted),
            "one of your status updates must correct the earlier one (say it's a correction, and what was wrong)")
        sys.exit(0)
    states = [p[1] for p in ours]
    inorder = all(ORDER.index(a) <= ORDER.index(b) for a, b in zip(states, states[1:]))
    nxt = all(re.search(r"next update", p[2], re.I) for p in ours if p[1] != "resolved")
    if len(ours) < 2 or "monitoring" not in states:
        say(False, "your status updates: %s; at least two, through to monitoring" % (", ".join(states) or "none"))
    elif not inorder:
        say(False, "the states go backwards: %s (investigating, identified, monitoring, resolved)" % ", ".join(states))
    elif not nxt:
        say(False, "every status update but resolved says when the next one comes ('Next update …')")
    elif shown < len(posted):
        say(False, "the status page hasn't shown every update yet (statuspage confirms each in the ticket)")
    else:
        say(True, "")

elif what == "updates":
    i = need_inc()
    ups = [c for c in mine(comments(i["number"])) if re.match(r"^Update for @?priya", c["body"].strip(), re.I)]
    bad = [c for c in ups if not all(k in c["body"].lower() for k in ("impact:", "doing:", "next update:"))]
    say(len(ups) >= 2 and not bad, "%d updates for priya, %d missing Impact:, Doing: or Next update:; at least 2, all complete"
        % (len(ups), len(bad)))

elif what == "handover":
    i = need_inc()
    cs = comments(i["number"])
    ok = any(c["user"]["login"] == "jo" and "I'm now the incident commander" in c["body"] for c in cs)
    say(ok, "hand command to jo (/handover @jo with State:, Open questions: and Roles:) until jo confirms")

elif what == "fixed":
    conf = ctl("ssh edge1 'show running-config'")
    main = get(GITEA + "/repos/netops/network/contents/routers/edge1.conf?ref=main")
    import base64
    text = base64.b64decode(main["content"]).decode()
    up = prom('min_over_time(ops_probe_success{target="shop"}[30s])')
    if "203.0.113.0/24 blackhole" in text:
        say(False, "main of netops/network still has CHG-1014's route in routers/edge1.conf")
    elif not conf.strip():
        say(False, "can't read edge1's configuration")
    elif "203.0.113.0/24 blackhole" in conf:
        say(False, "edge1 still runs the blackhole route (the deploy of the revert hasn't reached it)")
    elif "bgp graceful-shutdown" in conf or "max-metric router-lsa" in conf:
        say(False, "edge1 is still drained: restore it")
    else:
        say(up.get("cust1") == 1 and up.get("cust2") == 1, "a customer still loses probes")

elif what == "closed":
    i = need_inc()
    cs = comments(i["number"])
    pm = [x for x in get(GITEA + "/repos/ops/tracker/issues?type=issues&labels=postmortem&state=all&limit=50")]
    refs = set(int(n) for n in re.findall(r"#(\d+)", (i["body"] or "") + "\n".join(c["body"] for c in mine(cs))))
    resolved = [c for c in mine(cs) if TS.match(c["body"].strip()) and re.search(r"resolved", c["body"], re.I)]
    final = [c for c in mine(cs) if re.match(r"^/status\s+resolved\s*:", c["body"].strip(), re.I)]
    if i["state"] != "closed":
        say(False, "the incident ticket is still open")
    elif not resolved:
        say(False, "no 'resolved' timeline entry with its UTC time")
    elif not final:
        say(False, "no final status update (/status resolved: …)")
    elif not any(p["number"] in refs for p in pm):
        say(False, "the incident doesn't link a postmortem issue (#N of an issue labeled postmortem)")
    else:
        say(True, "")
else:
    print(__doc__)
    sys.exit(2)
PY
chmod 700 /usr/local/sbin/inc-check

mkdir -p /etc/pyite-bots
cat > /etc/pyite-bots/rules.yaml <<'EOF_RULES'
# The colleagues in lab series inc-drill: pyite-bots (image pyite/auto, docs/ITOPS_COMPONENTS.md §5) reads this file
# as /etc/pyite-bots/rules.yaml on git. They follow tickets in ops/tracker that carry the label incident (and
# pull requests in netops/network for a rollback). Commands in run: go over SSH as root to ctl, where they act as sam.
gitea: http://127.0.0.1:3000
reader_token_file: /root/.gitea-admin-token
poll_seconds: 3
existing: skip               # CHG-1014 and its comments are there before the bots start: they fire nothing
bots:
  sam:   {token_file: /root/.gitea-sam-token}
  priya: {token_file: /root/.gitea-priya-token}
  jo:    {token_file: /root/.gitea-jo-token}
  lee:   {token_file: /root/.gitea-lee-token}
repos: [ops/tracker, netops/network]
ssh:
  user: root
  key: /root/.ssh/id_ed25519
  timeout: 420               # a drain waits for BGP, a rollback for the pipeline: minutes, not seconds
  max_lines: 40
rules:
  # sam joins when the incident names him as operations lead
  - id: sam-joins
    on: issue_opened
    repo: ops/tracker
    labels: [incident]
    body_match: '### Operations lead\s+@?sam\b'
    as: sam
    delay: 5
    do:
      - comment: |
          sam here: I'm operations lead on this one. I change the network only when the commander says so, and I
          report back here. Ask me `/ask sam status` (what the network looks like right now) or `/ask sam rollback?`
          (what changed lately, and how to undo it). Tell me `/sam drain edge1|edge2`, `/sam restore edge1|edge2` or
          `/sam roll back CHG-<number>`.

  # priya, the shop's owner, hears from customers and posts to the status page herself before anyone has the role
  - id: priya-calls
    on: issue_opened
    repo: ops/tracker
    labels: [incident]
    as: priya
    delay: 20
    do:
      - comment: |
          /status investigating: The shop is down. We are looking into it.
      - comment: |
          priya: customers are calling, the shop won't open for them, so I put a first note on the status page.
          Who is communications lead? Send me updates here (`Update for @priya`: impact, what you're doing, when I
          hear next).

  - id: sam-status
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^/ask sam status\s*$'
    as: sam
    run:
      s: {node: ctl, cmd: "inc-status"}
    do:
      - comment: |
          Here's the network right now ({{ now }}):

          ```text
          {{ run.s.out }}
          ```

  - id: sam-rollback-question
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^/ask sam roll ?back\??\s*$'
    as: sam
    run:
      c: {node: ctl, cmd: "inc-lastchange"}
    do:
      - comment: |
          What changed lately, from netops/network and the deploys:

          ```text
          {{ run.c.out }}
          ```

          I can't tell you yet whether it's the cause. Undoing a change is one decision, yours: `/sam roll back
          CHG-<number>` reverts it through the pipeline (a pull request, jo's approval, the deploy). If you'd rather
          get customers back first without touching the change, `/sam drain edge1` moves the traffic to edge2.

  - id: sam-drain
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^/sam (?P<act>drain|restore) (?P<edge>edge1|edge2)\s*$'
    as: sam
    run:
      d: {node: ctl, cmd: "inc-drain {{ event.m.edge }} {{ event.m.act }}"}
    do:
      - comment: |
          {{ 'Done' if run.d.rc == 0 else 'That did not work' }}: {{ event.m.act }} {{ event.m.edge }}, finished {{ now }}.

          ```text
          {{ run.d.out }}
          ```

  - id: sam-rollback
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^/sam roll ?back (?P<chg>CHG-\d+)\s*$'
    as: sam
    run:
      r: {node: ctl, cmd: "inc-revert {{ event.m.chg }} {{ event.number }}"}
    do:
      - comment: "{{ run.r.out }}"
        if: "run.r.rc == 0"
      - comment: |
          The rollback did not finish: {{ event.m.chg }}, {{ now }}.

          ```text
          {{ run.r.out }}
          ```
        if: "run.r.rc != 0"

  - id: sam-menu
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^/(ask )?sam\b(?!\s+(status|roll ?back|drain|restore)\b)'
    as: sam
    do:
      - comment: "I know these: `/ask sam status`, `/ask sam rollback?`, `/sam drain edge1|edge2`, `/sam restore edge1|edge2`, `/sam roll back CHG-<number>`."

  # jo reviews a rollback pull request sam opens during an incident
  - id: jo-approves-revert
    on: label_added
    label: rollback
    repo: netops/network
    as: jo
    delay: 3
    do:
      - approve: "Revert read: it undoes exactly the change's commit. Approved for the incident."

  # priya reads each update for her: impact, what you're doing, when she hears next
  - id: priya-update
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^Update for @?priya'
    as: priya
    delay: 3
    do:
      - comment: "Thanks, that's what I need; I'll pass it to the shop team and wait for the next one."
        if: "'impact:' in event.comment|lower and 'doing:' in event.comment|lower and 'next update:' in event.comment|lower"
      - comment: |
          Thanks. I'm missing {{ [('impact' if 'impact:' not in event.comment|lower else ''), ('what you are doing' if 'doing:' not in event.comment|lower else ''), ('when I hear next' if 'next update:' not in event.comment|lower else '')] | select | join(', ') }}: the shop team will ask me.
        if: "not ('impact:' in event.comment|lower and 'doing:' in event.comment|lower and 'next update:' in event.comment|lower)"

  # jo takes command when it is handed over, and only with the state, the open questions and the roles
  - id: jo-takes-command
    on: comment
    repo: ops/tracker
    labels: [incident]
    match: '^/handover @?jo\b'
    as: jo
    delay: 3
    do:
      - comment: |
          jo: I'm now the incident commander, from {{ now }}. I have the state, the open questions and the roles
          from your handover; you stay on as scribe and communications lead. My first call: we find out whether
          the change is the cause, and once customers are fine without the drain, we resolve.
        if: "'state:' in event.comment|lower and 'open questions:' in event.comment|lower and 'roles:' in event.comment|lower"
      - comment: |
          jo: before I take command I need {{ [('the state' if 'state:' not in event.comment|lower else ''), ('the open questions' if 'open questions:' not in event.comment|lower else ''), ('who holds which role' if 'roles:' not in event.comment|lower else '')] | select | join(', ') }}. Until then you're still commander.
        if: "not ('state:' in event.comment|lower and 'open questions:' in event.comment|lower and 'roles:' in event.comment|lower)"

  # lee, the manager, when an incident closes
  - id: lee-closed
    on: issue_closed
    repo: ops/tracker
    labels: [incident]
    as: lee
    delay: 5
    do:
      - comment: "lee: thanks, everyone. The postmortem is blameless: we look at how the system let this happen, not at who."
EOF_RULES
systemctl start pyite-bots.service

# bots-status: ctl (your workstation, and the reference solutions) may ask git one thing over SSH: whether the
# colleagues' bots run, and their last action. ctl's key (lab test key) gets only this forced command.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
grep -q 'you@ctl (lab test key)' /root/.ssh/authorized_keys 2>/dev/null || echo 'command="systemctl is-active pyite-bots; tail -n 1 /var/log/pyite-bots.jsonl 2>/dev/null",restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG883+Z43261+t1tCxrIS9hrYDivyekJUsbb5O/n2cC you@ctl (lab test key)' >> /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
grep -q '^PermitRootLogin' /etc/ssh/sshd_config || echo 'PermitRootLogin prohibit-password' >> /etc/ssh/sshd_config
systemctl enable --now ssh.service >/dev/null 2>&1
gitea_require netops/docs netops/network ops/tracker
gitea_setup_done
