#!/bin/bash
# git: Copperleaf's Gitea, with Gitea Actions and its runner on the same machine (lab rb-troubleshooting: the
# team's state after lab series rb-run, and the week after it). Gitea and gitea-runner are in the image
# (pyite/auto, with a git system account); this script gives git its address on the ops LAN, writes Gitea's
# configuration (offline, no web installer), starts it, makes the accounts, the organization netops with its two
# repositories and the team's history (netops/network: runbooks, the scripts they call and the edge-drain
# workflow; netops/docs: the published network documentation), the ticket tracker ops/tracker, registers and
# starts the runner (account ci, which the routers trust for SSH) and the colleagues' bots (pyite-bots, rules in
# /etc/pyite-bots/rules.yaml, written below), and at the end replays the night of isp2's maintenance with real
# workflow runs, protects main and files this lab's three tickets.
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
#                        CI_TOKEN of netops/network), not a bot, so the bots answer it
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
api POST /orgs -d '{"username":"netops","full_name":"Copperleaf network operations","visibility":"private"}'
owners=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/netops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/you"
api POST /orgs/netops/repos -d '{"name":"network","description":"runbooks and the scripts they call","private":true}'
api POST /orgs/netops/repos -d '{"name":"docs","description":"the network documentation, published from NetBox","private":true}'
for r in network docs; do
  for u in sam priya jo lee; do api PUT /repos/netops/$r/collaborators/$u -d '{"permission":"write"}'; done
done
# the ticket tracker of the whole of IT operations: organization ops, repository tracker
api POST /orgs -d '{"username":"ops","full_name":"Copperleaf IT operations","visibility":"private"}'
owners=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/orgs/ops/teams \
         | jq -r '.[] | select(.name == "Owners") | .id')
api PUT "/teams/$owners/members/you"
api POST /orgs/ops/repos -d '{"name":"tracker","description":"tickets: incidents, requests and changes","private":true,"auto_init":true,"readme":"Default"}'
for u in sam priya jo lee ci; do api PUT /repos/ops/tracker/collaborators/$u -d '{"permission":"write"}'; done
# the pipeline's token for the tracker, as an Actions secret of netops/network (a workflow reads ${{ secrets.CI_TOKEN }})
api PUT /repos/netops/network/actions/secrets/CI_TOKEN -d "$(jq -n --arg d "$(cat /root/.gitea-ci-token)" '{data: $d}')"

# The team's history: each repository as it was before this lab, committed by its authors on their own days.
commit() { who=$1; day=$2; shift 2
  GIT_AUTHOR_NAME=$who GIT_AUTHOR_EMAIL=$who@copperleaf.test GIT_AUTHOR_DATE="$day 10:00:00 -0800" \
  GIT_COMMITTER_NAME=$who GIT_COMMITTER_EMAIL=$who@copperleaf.test GIT_COMMITTER_DATE="$day 10:00:00 -0800" \
  git commit -q "$@"; }
# put FILE: write FILE (from the here-document that follows) into the work tree and stage it
put() { mkdir -p "$(dirname "$1")"; cat > "$1"; git add "$1"; }
push() { git push -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/netops/$repo.git" main; }

repo=network; S=/var/lib/gitea-seed/$repo
rm -rf $S && mkdir -p $S && cd $S && git init -q -b main
put README.md <<'EOF_SEED'
# netops/network

The network team's runbooks and the scripts they call.

- `runbooks/`: one Markdown file per task, written so that anyone on the team can follow it at 3 a.m.
  How a runbook is laid out: `runbooks/README.md`. `tools/rb-lint.py` checks the layout, on every pull request
  that touches `runbooks/` (`.gitea/workflows/runbook-lint.yaml`).
- `ops/`: scripts for the routers (edge1, edge2, core1, core2), over SSH as `netops`, as the runbooks do by hand.
  `ops/lib.sh` logs each command they run.
- `tools/`: the team's own tools: `rb-lint.py` (the layout check) and `rb-follow.py` (follows a runbook literally,
  step by step, as someone new to it would: comment `/follow runbooks/<file>.md` on a pull request and sam does).

main is protected: every change is a pull request with one approval.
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
# the core behind each edge, and the next hops of that core's default route: through its edge, or the other core
core_of()    { case $1 in edge1) echo core1 ;; edge2) echo core2 ;; esac; }
edge_addr_from_core() { case $1 in edge1) echo 10.0.0.0 ;; edge2) echo 10.0.0.2 ;; esac; }
other_core_addr()     { case $1 in edge1) echo 10.0.0.5 ;; edge2) echo 10.0.0.4 ;; esac; }

# default_hop CORE: the next hop of CORE's default route
default_hop() {
  ssh "$1" "show ip route 0.0.0.0/0 json" 2>/dev/null |
    jq -r '[."0.0.0.0/0"[]? | select(.selected == true) | .nexthops[] | select(.active == true) | .ip][0] // empty' 2>/dev/null
}

# best_hop EDGE PREFIX: the next hop of EDGE's best BGP path to PREFIX (empty when it has none)
best_hop() {
  ssh "$1" "show bgp ipv4 unicast $2 json" 2>/dev/null |
    jq -r '[.paths[]? | select(.bestpath.overall == true) | .nexthops[0].ip][0] // empty' 2>/dev/null
}
EOF_SEED
chmod 755 ops/lib.sh; git add ops/lib.sh
commit sam 2026-09-08 -m "netops/network: runbooks and the scripts they call"
put runbooks/isp-prefix-missing.md <<'EOF_SEED'
# An ISP doesn't see our prefix

## Purpose

Find out why one of our ISPs doesn't have our prefix 198.51.100.0/24 from us, and fix it.

## When to use

An ISP's NOC, or a ticket, says they don't receive 198.51.100.0/24 from our edge router on their circuit, or
receive it only through the other ISP. isp1 peers with edge1, isp2 with edge2. The commands below are for isp2
and edge2; for isp1, use edge1 and isp1's address 100.64.1.0.

## Preconditions

- You can reach edge2 from ctl: `ssh edge2 'show version'` answers.
- The ticket says which ISP.

## Steps

### 1. Is the BGP session to the ISP up?

```sh
ssh edge2 'show bgp summary'
```

Expected output (the line for isp2, 100.64.2.0: a number of prefixes received under State/PfxRcd, not a state
like Active or Idle; PfxSnt is how many we send it, 1 when all is well):

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
100.64.2.0      4      64512 ... 2        1 isp2
```

### 2. What do we send to the ISP?

```sh
ssh edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'
```

Expected output (our /24, as the best path; when it is missing, step 3 shows why):

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  198.51.100.0/24  0.0.0.0                  0         32768 i
...
Total number of prefixes 1
```

### 3. Does the outbound prefix list permit our prefix?

```sh
ssh edge2 'show ip prefix-list TO-ISP2'
```

Expected output:

```text
ZEBRA: ip prefix-list TO-ISP2: 1 entries
   seq 10 permit 198.51.100.0/24
OSPF: ip prefix-list TO-ISP2: 1 entries
   seq 10 permit 198.51.100.0/24
BGP: ip prefix-list TO-ISP2: 1 entries
   seq 10 permit 198.51.100.0/24
```

### 4. Correct the prefix list

```sh
ssh edge2 'configure terminal
ip prefix-list TO-ISP2 seq 10 permit 198.51.100.0/24'
```

Expected output (nothing: FRR prints nothing when it takes a command):

```text
```

### 5. Send our routes to the ISP again

```sh
ssh edge2 'clear bgp ipv4 unicast 100.64.2.0 soft out'
```

Expected output (nothing: the routes go out again at once):

```text
```

## Verify

Step 2 again: 198.51.100.0/24 is in what edge2 sends. From cust2 (a customer of isp2), the shop answers:
`curl -s http://198.51.100.74/healthz` prints `ok`.

## Rollback

Nothing to roll back: the steps put the prefix list back the way the network design says it is.

## Owner

Owner: priya
Last tested: 2026-10-14
EOF_SEED
commit priya 2026-10-14 -m "runbooks: isp-prefix-missing, from Monday's isp2 incident"
put ops/edge-drain.sh <<'EOF_SEED'
#!/bin/bash
# edge-drain.sh EDGE drain|restore [--dry-run]: take an edge router's traffic away before work on it or its ISP
# circuit (drain), or give it back (restore). EDGE is edge1 or edge2.
#   drain:   1. BGP graceful shutdown (RFC 8326): the routes it sends carry GRACEFUL_SHUTDOWN, so its ISP and the
#               other edge prefer other paths
#            2. wait until the other edge reaches the ISP's customers through its own ISP
#            3. OSPF: max-metric (RFC 6987), so no path runs through it, and its default route offered at
#               metric 1000 instead of 1, so the cores leave by the other edge (max-metric alone doesn't move
#               them: the default starts at the edge itself, and a core's cost to reach it is the core's own link)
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
 max-metric router-lsa administrative
 default-information originate always metric 1000'
ospf_off='configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'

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
#   drained:  EDGE's running configuration has bgp graceful-shutdown and max-metric router-lsa administrative, the
#             other edge reaches EDGE's ISP's customers through its own ISP, and EDGE's core leaves by the other
#             core (its default route's next hop)
#   restored: neither line, the other edge reaches them through EDGE again (next hop EDGE's loopback), and EDGE's
#             core leaves by EDGE
# It waits up to 2 minutes for BGP to settle. Exit 0 when the state is right, 1 when it isn't.
set -u
. "$(dirname "$0")/lib.sh"
usage() { echo "usage: $0 edge1|edge2 drained|restored" >&2; exit 2; }
edge=${1:-}; want=${2:-}
case $edge in edge1|edge2) ;; *) usage ;; esac
case $want in drained|restored) ;; *) usage ;; esac
o=$(other_edge "$edge"); p=$(isp_prefix "$edge")
c=$(core_of "$edge")
if [ "$want" = drained ]; then hop=$(isp_addr "$o"); exit_hop=$(other_core_addr "$edge"); else hop=$(loopback "$edge"); exit_hop=$(edge_addr_from_core "$edge"); fi

for i in $(seq 60); do
  conf=$(ssh -n "$edge" 'show running-config')
  g=$(grep -c '^ bgp graceful-shutdown$' <<<"$conf"); m=$(grep -c '^ max-metric router-lsa administrative$' <<<"$conf")
  best=$(best_hop "$o" "$p"); out=$(default_hop "$c")
  if [ "$want" = drained ]; then [ "$g" = 1 ] && [ "$m" = 1 ] && [ "$best" = "$hop" ] && [ "$out" = "$exit_hop" ] && ok=1 || ok=
  else [ "$g" = 0 ] && [ "$m" = 0 ] && [ "$best" = "$hop" ] && [ "$out" = "$exit_hop" ] && ok=1 || ok=; fi
  [ -n "$ok" ] && break
  sleep 2
done
echo "$edge: bgp graceful-shutdown $([ "$g" = 1 ] && echo on || echo off), ospf max-metric $([ "$m" = 1 ] && echo on || echo off)"
echo "$o: best path to $p via ${best:-nothing}"
echo "$c: default route via ${out:-nothing}"
if [ -n "$ok" ]; then echo "verify: $edge is $want"; exit 0; fi
echo "verify: $edge is NOT $want (wanted $o via $hop and $c via $exit_hop)"; exit 1
EOF_SEED
chmod 755 ops/edge-verify.sh; git add ops/edge-verify.sh
commit sam 2026-11-05 -m "ops: edge-drain.sh and edge-verify.sh for edge maintenance"
put tools/rb-lint.py <<'EOF_SEED'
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

    if "Owner" in sections and sections["Owner"][1]:
        start = sections["Owner"][0]
        end = min([v[0] for v in sections.values() if v[0] > start] + [last + 1])
        body = lines[start:end - 1]
        owner = [ln for ln in body if re.match(r"^\s*(\*\*)?Owner:?(\*\*)?:?\s*\S", ln)]
        if not owner:
            bad(start, "Owner has no line 'Owner: <name>'")
        tested = [re.search(r"Last tested:?\**:?\s*(.*?)\s*$", ln) for ln in body]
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
EOF_SEED
chmod 755 tools/rb-lint.py; git add tools/rb-lint.py
put runbooks/README.md <<'EOF_SEED'
# How we write runbooks

A runbook is a task written down so that someone who has never done it can do it, in order, and know at each
step whether it worked. `tools/rb-lint.py` checks the layout below (`rb-lint runbooks/` on ctl); it can't check
that the commands are right: only following the runbook shows that.

Every runbook has these sections (`## ` headings), in this order:

| Section | What goes in it |
|---|---|
| Purpose | what the runbook is for, in a sentence or two |
| When to use | the ticket, alarm or plan that sends you here |
| Preconditions | what must be true before step 1 (access, a change ticket, who to tell) |
| Steps | `### 1. title`, `### 2. title`, ...: each with the command in a ```sh block, then a line "Expected output" and what the command prints when all is well in a ```text block |
| Verify | how you know the task is done |
| Rollback | how to undo it |
| Escalation | who to call when a step doesn't give its expected output, and what to tell them |
| Owner | `Owner: <name>` and `Last tested: YYYY-MM-DD` |

Decision points: a line in a step that starts with **If** says what to do when the output is not the expected one
(go to step N, stop and escalate, ...). Every runbook has at least one.

Expected output is the lines that matter, copied from a real run; `...` stands for lines or values that change
from run to run (timers, counters).

Commands run from ctl: `ssh edge2 '<command>'` runs one command in edge2's FRR. Several lines in one quoted
command are run one after the other, as if typed (configuration).
EOF_SEED
put .gitea/workflows/runbook-lint.yaml <<'EOF_SEED'
# runbook-lint: every pull request that changes a runbook gets its layout checked (tools/rb-lint.py).
# Only run: steps, so nothing is fetched from outside the lab.
name: runbook-lint
on:
  pull_request:
    paths:
      - "runbooks/**"
      - "tools/rb-lint.py"
permissions:
  contents: read
jobs:
  lint:
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
          git log --oneline -1
      - name: Every runbook has the team's layout
        run: python3 tools/rb-lint.py runbooks/
EOF_SEED
commit sam 2026-11-20 -m "runbook-lint: every runbook gets the same sections, checked on each pull request"
put tools/rb-follow.py <<'EOF_SEED'
#!/usr/bin/env python3
"""rb-follow: follow a runbook literally, step by step, as someone who has never seen it (sam on ctl).

  rb-follow [--ref COMMIT] [--user sam] [--repo /home/sam/network] RUNBOOK.md

It reads RUNBOOK.md from the team's repository at COMMIT (default: the file as it is on disk), and for each step
of its Steps section in order runs every ```sh block exactly as written, as the user (default sam) in a fresh
login shell (runuser -l), then compares what the commands printed with the step's expected output (the ```text
block after the line "Expected output"). It stops at the first step whose command fails or whose output lacks
the expected text, and prints one line per step:

  step 1. Is the session up?: ok
  step 2. Drain: STUCK: the command exited with 1
  ...
  REACHED VERIFY: yes|no

How output is compared: each expected line must appear in the output, in order (other lines may come between);
runs of spaces count as one space; `...` inside a line stands for any text, and a line that is only `...` for any
lines. An empty expected block asks for nothing. The commands are not explained or fixed: they run as they are
written, which is the point. Exit code 0 when Verify was reached, 1 when a step got stuck, 2 when the runbook
can't be read.
"""
import argparse
import os
import pathlib
import re
import subprocess
import sys

FENCE = re.compile(r"^```\s*([A-Za-z0-9_+-]*)\s*$")
STEP = re.compile(r"^###\s+(\d+)\.\s+(.*\S)")


def parse(text):
    """The steps of the Steps section: [{n, title, cmds: [str], expected: [[line]]}]."""
    steps, step, section, expect_next = [], None, None, False
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i].rstrip()
        m = FENCE.match(line)
        if m:
            body = []
            i += 1
            while i < len(lines) and lines[i].rstrip() != "```":
                body.append(lines[i].rstrip("\n"))
                i += 1
            lang = m.group(1).lower()
            if section == "steps" and step is not None:
                if lang in ("sh", "bash", "shell"):
                    step["cmds"].append("\n".join(body))
                elif lang == "text" and expect_next:
                    step["expected"].append(body)
                    expect_next = False
            i += 1
            continue
        if line.startswith("## "):
            section = line[3:].strip().lower()
            step = None
        elif section == "steps" and line.startswith("### "):
            m = STEP.match(line)
            step = {"n": int(m.group(1)), "title": m.group(2)} if m else {"n": len(steps) + 1, "title": line[4:]}
            step.update(cmds=[], expected=[])
            steps.append(step)
            expect_next = False
        elif step is not None and re.search(r"expected output", line, re.I):
            expect_next = True
        i += 1
    return steps


def norm(s):
    return " ".join(s.split())


def line_matches(want, got):
    parts = [re.escape(norm(p)) for p in want.split("...")]
    return re.search(r".*".join(parts), norm(got)) is not None


def compare(expected, output):
    """None when every expected line appears in order, else the first expected line that is missing."""
    out = output.splitlines()
    pos = 0
    for want in expected:
        if not want.strip() or want.strip() == "...":
            continue
        while pos < len(out) and not line_matches(want, out[pos]):
            pos += 1
        if pos == len(out):
            return want
        pos += 1
    return None


def tail(text, n=8):
    lines = text.rstrip().splitlines()
    return lines[-n:] if lines else ["(no output)"]


def newest_follow():
    """The newest `/follow PATH` comment on an open pull request of netops/network: (head commit, PATH), or None.
    Used when the bot's rule passes its {{ ... }} fields unfilled (a pyite-bots without #1593)."""
    import base64, json, urllib.request
    auth = "Basic " + base64.b64encode(b"sam:sam-lab-pw1").decode()

    def get(path):
        req = urllib.request.Request("http://git:3000/api/v1/repos/netops/network" + path, headers={"Authorization": auth})
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.loads(r.read())
    best = None
    for pr in get("/pulls?state=open&limit=50"):
        for c in get(f"/issues/{pr['number']}/comments?limit=50"):
            m = re.match(r"^/follow\s+([A-Za-z0-9._/-]+\.md)\s*$", (c.get("body") or "").strip())
            if m and (best is None or c["created_at"] > best[0]):
                best = (c["created_at"], pr["head"]["sha"], m.group(1))
    return best[1:] if best else None


def main(argv):
    if any("{" in a for a in argv):   # the rule's template wasn't filled: find the request in Gitea instead
        found = newest_follow()
        if not found:
            print("rb-follow: no /follow request found on an open pull request")
            print("REACHED VERIFY: no")
            return 2
        argv = ["--ref", found[0], found[1]]
    p = argparse.ArgumentParser(prog="rb-follow", description=__doc__.split("\n")[0])
    p.add_argument("runbook")
    p.add_argument("--ref", help="read the runbook at this commit of the repository (after a fetch)")
    p.add_argument("--user", default="sam")
    p.add_argument("--repo", help="the repository clone (default: /home/USER/network)")
    p.add_argument("--timeout", type=int, default=180, help="seconds per command block (default 180)")
    a = p.parse_args(argv)
    repo = a.repo or f"/home/{a.user}/network"
    as_user = ["runuser", "-u", a.user, "--"] if os.geteuid() == 0 else []
    if a.ref:
        if not re.fullmatch(r"[0-9A-Za-z._/-]+", a.ref) or not re.fullmatch(r"[0-9A-Za-z._/-]+", a.runbook):
            print("rb-follow: --ref and the runbook path are plain names")
            return 2
        subprocess.run(as_user + ["git", "-C", repo, "fetch", "-q", "origin", "+refs/heads/*:refs/remotes/origin/*",
                                  "+refs/pull/*/head:refs/remotes/origin/pr/*"], capture_output=True, timeout=60)
        r = subprocess.run(as_user + ["git", "-C", repo, "show", f"{a.ref}:{a.runbook}"], capture_output=True, text=True,
                           timeout=30)
        if r.returncode:
            print(f"rb-follow: can't read {a.runbook} at {a.ref}: {r.stderr.strip()}")
            print("REACHED VERIFY: no")
            return 2
        text, where = r.stdout, f"{a.runbook} at {a.ref[:10]}"
    else:
        try:
            text, where = pathlib.Path(a.runbook).read_text(encoding="utf-8"), a.runbook
        except OSError as e:
            print(f"rb-follow: can't read {a.runbook}: {e}")
            print("REACHED VERIFY: no")
            return 2
    steps = parse(text)
    print(f"rb-follow: {where}, {len(steps)} steps, as {a.user} in a fresh login shell")
    if not steps:
        print("STUCK: the runbook has no numbered steps under ## Steps")
        print("REACHED VERIFY: no")
        return 1
    shell = ["runuser", "-l", a.user, "-c"] if os.geteuid() == 0 else ["bash", "-lc"]
    for st in steps:
        label = f"step {st['n']}. {st['title']}"
        if not st["cmds"]:
            print(f"{label}: STUCK: no ```sh block to run")
            print("REACHED VERIFY: no")
            return 1
        output = ""
        for cmd in st["cmds"]:
            try:
                r = subprocess.run(shell + [cmd], capture_output=True, text=True, timeout=a.timeout)
                output += r.stdout + r.stderr
                rc = r.returncode
            except subprocess.TimeoutExpired:
                output, rc = output + f"(no answer after {a.timeout} s)\n", 124
            if rc:
                print(f"{label}: STUCK: the command exited with {rc}; it printed:")
                for ln in tail(output):
                    print("    " + ln)
                print("REACHED VERIFY: no")
                return 1
        for exp in st["expected"]:
            missing = compare(exp, output)
            if missing is not None:
                print(f"{label}: STUCK: the output lacks the expected line: {missing.strip()}")
                print("  it printed:")
                for ln in tail(output):
                    print("    " + ln)
                print("REACHED VERIFY: no")
                return 1
        print(f"{label}: ok")
    print("REACHED VERIFY: yes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
EOF_SEED
chmod 755 tools/rb-follow.py; git add tools/rb-follow.py
commit sam 2026-12-02 -m "rb-follow: follow a runbook literally, as someone new to it"
# What the team did after that, in rb-run (follow, fix, write, automate): you fixed priya's runbook, wrote the
# edge-drain runbook and turned it into the edge-drain workflow. Then the colleagues' own changes of the week.
put runbooks/isp-prefix-missing.md <<'EOF_SEED'
# An ISP doesn't see our prefix

## Purpose

Find out why one of our ISPs doesn't have our prefix 198.51.100.0/24 from us, and fix it.

## When to use

An ISP's NOC, or a ticket, says they don't receive 198.51.100.0/24 from our edge router on their circuit, or
receive it only through the other ISP. isp1 peers with edge1, isp2 with edge2. The commands below are for isp2
and edge2; for isp1, use edge1 and isp1's address 100.64.1.0.

## Preconditions

- You can reach edge2 from ctl: `ssh edge2 'show version'` answers.
- The ticket says which ISP.

## Steps

### 1. Is the BGP session to the ISP up?

```sh
ssh edge2 'show bgp summary'
```

Expected output (the line for isp2, 100.64.2.0: a number of prefixes received under State/PfxRcd, not a state
like Active or Idle; PfxSnt is how many we send it, 1 when all is well):

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
100.64.2.0      4      64512 ... 2        1 isp2
```

**If** the line shows Active, Idle or Connect instead of a number, the session is down: this runbook doesn't
cover that. Stop and escalate (below), with the line.

### 2. What do we send to the ISP?

```sh
ssh edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'
```

Expected output (our /24, as the best path; when it is missing, step 3 shows why):

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  198.51.100.0/24  0.0.0.0                  0         32768 i
...
Total number of prefixes 1
```

### 3. Does the outbound prefix list permit our prefix?

```sh
ssh edge2 'show ip prefix-list ISP-OUT'
```

Expected output:

```text
ZEBRA: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
OSPF: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
BGP: ip prefix-list ISP-OUT: 1 entries
   seq 10 permit 198.51.100.0/24
```

### 4. Correct the prefix list

```sh
ssh edge2 'configure terminal
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24'
```

Expected output (nothing: FRR prints nothing when it takes a command):

```text
```

### 5. Send our routes to the ISP again

```sh
ssh edge2 'clear bgp ipv4 unicast 100.64.2.0 soft out'
```

Expected output (nothing: the routes go out again at once):

```text
```

## Verify

Step 2 again: 198.51.100.0/24 is in what edge2 sends. From cust2 (a customer of isp2), the shop answers:
`curl -s http://198.51.100.74/healthz` prints `ok`.

## Rollback

Nothing to roll back: the steps put the prefix list back the way the network design says it is.

## Escalation

The network on-call (jo this week, contacts.md in netops/docs), with the ticket number and the output of the
step that didn't match. isp2's NOC: their number is in contacts.md.

## Owner

Owner: priya
Last tested: 2026-12-14
EOF_SEED
commit you 2026-12-14 -m "isp-prefix-missing: ISP-OUT, a decision point and an escalation"
put runbooks/edge-drain.md <<'EOF_SEED'
# Drain edge2 before work on the isp2 circuit, and put it back

## Purpose

Move the shop's traffic off edge2 and its isp2 circuit before isp2 (or we) work on it, without dropping a
connection, and bring it back afterward. edge2 keeps running and keeps its sessions; only the paths move.

## When to use

isp2 announces maintenance on the edge2–isp2 circuit, or we work on edge2 itself. For edge1 and its isp1
circuit, the same steps with edge1, isp1's customers 203.0.113.0/24 and core1.

## Preconditions

- A change ticket in ops/tracker for the work, with the label approved.
- You can reach the routers from ctl: `ssh edge2 'show version'` answers.
- edge1 and its isp1 circuit are up: the shop leaves by edge1 while edge2 is drained.

## Steps

### 1. Where does edge1 reach isp2's customers now?

```sh
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'
```

Expected output (the best path goes through edge2's loopback, 10.255.0.2: edge2 is in service):

```text
    10.255.0.2 (metric 10) from 10.255.0.2 (10.255.0.2)
      Origin IGP, metric 0, localpref 100, valid, internal, best ...
```

**If** the best path is through 100.64.1.0 already, edge2 is drained: stop, and ask in the ticket who drained it.

### 2. BGP graceful shutdown on edge2 (RFC 8326)

```sh
ssh edge2 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
```

Expected output (nothing: FRR prints nothing when it takes a command):

```text
```

### 3. Wait until edge1 reaches isp2's customers through isp1

```sh
sleep 10
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'
```

Expected output (one path, through isp1):

```text
    100.64.1.0 from 100.64.1.0 (10.255.1.1)
      Origin IGP, valid, external, best ...
```

**If** the best path is still through 10.255.0.2 after a minute, undo step 2 (Rollback) and escalate.

### 4. OSPF: no transit through edge2, and its default route at metric 1000 (RFC 6987)

```sh
ssh edge2 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
```

Expected output (nothing):

```text
```

### 5. core2 leaves by core1

```sh
sleep 5
ssh core2 'show ip route 0.0.0.0/0'
```

Expected output (the next hop is core1, 10.0.0.4):

```text
  Known via "ospf", distance 110, metric 1, best
  * 10.0.0.4, via eth3, weight 1
```

edge2 is drained: write in the ticket that the circuit is free. When isp2 gives the all-clear (or straight away,
when you practice), go on with step 6.

### 6. Give edge2 its OSPF paths back

```sh
ssh edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
```

Expected output (nothing):

```text
```

### 7. End the graceful shutdown

```sh
ssh edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
```

Expected output (nothing):

```text
```

### 8. edge1 reaches isp2's customers through edge2 again

```sh
sleep 10
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'
```

Expected output:

```text
    10.255.0.2 (metric 10) from 10.255.0.2 (10.255.0.2)
      Origin IGP, metric 0, localpref 100, valid, internal, best ...
```

## Verify

core2 leaves by edge2 again, and edge2's running configuration has neither drain line:

```sh
ssh core2 'show ip route 0.0.0.0/0'
ssh edge2 'show running-config' | grep -E 'graceful-shutdown|max-metric'
```

The first prints `* 10.0.0.2, via eth2, weight 1`; the second prints nothing.

## Rollback

A step from 2 to 5 went wrong: steps 6 and 7, in that order, put edge2 back in service.

## Escalation

The network on-call (contacts.md in netops/docs) with the ticket number and the step that didn't match; isp2's
NOC (contacts.md) when their side doesn't move.

## Owner

Owner: you
Last tested: 2026-12-16
EOF_SEED
commit you 2026-12-16 -m "runbooks: edge-drain, drain edge2 and put it back"
put .gitea/workflows/edge-drain.yaml <<'EOF_SEED'
# edge-drain: drain an edge router before work on it or its ISP circuit, or put it back afterwards, from the
# Actions tab (Run workflow) with four inputs: the edge, the action, dry run (on unless you turn it off) and the
# change ticket in ops/tracker. The same steps as runbooks/edge-drain.md, by ops/edge-drain.sh and
# ops/edge-verify.sh. Jobs, each after the one before:
#   inputs    refuse anything but edge1|edge2, drain|restore, true|false and a ticket that exists
#   plan      print the commands (ops/edge-drain.sh --dry-run) and post them on the ticket
#   approval  real runs: the ticket carries the label approved, set by someone other than who started the run
#   run       real runs: ops/edge-drain.sh
#   verify    every run: ops/edge-verify.sh, so a run is green only when the router ends in the state the
#             action asks for (a dry run is green only when there was nothing to change)
# Only run: steps, so nothing is fetched from outside the lab.
name: edge-drain
on:
  workflow_dispatch:
    inputs:
      edge:
        description: "Edge router"
        type: choice
        options: [edge1, edge2]
        default: edge1
      action:
        description: "drain (before the work) or restore (after it)"
        type: choice
        options: [drain, restore]
        default: drain
      dry_run:
        description: "Dry run: plan only, change nothing"
        type: boolean
        default: true
      ticket:
        description: "Change ticket (its number in ops/tracker)"
        type: string
        required: true
permissions:
  contents: read
env:
  EDGE: ${{ gitea.event.inputs.edge }}
  ACTION: ${{ gitea.event.inputs.action }}
  DRY: ${{ gitea.event.inputs.dry_run }}
  TICKET: ${{ gitea.event.inputs.ticket }}
  ACTOR: ${{ gitea.actor }}
  CI_TOKEN: ${{ secrets.CI_TOKEN }}
  API: http://git:3000/api/v1
jobs:
  inputs:
    runs-on: pyite
    steps:
      - name: The inputs are ones this workflow knows
        run: |
          echo "edge=$EDGE action=$ACTION dry_run=$DRY ticket=$TICKET, started by $ACTOR (${{ gitea.event_name }})"
          case "$EDGE" in edge1|edge2) ;; *) echo "refused: edge '$EDGE' is not edge1 or edge2"; exit 1 ;; esac
          case "$ACTION" in drain|restore) ;; *) echo "refused: action '$ACTION' is not drain or restore"; exit 1 ;; esac
          case "$DRY" in true|false) ;; *) echo "refused: dry_run '$DRY' is not true or false"; exit 1 ;; esac
          [[ "$TICKET" =~ ^[0-9]+$ ]] || { echo "refused: ticket '$TICKET' is not a number"; exit 1; }
          code=$(curl -sS -o /dev/null -w '%{http_code}' -H "Authorization: token $CI_TOKEN" "$API/repos/ops/tracker/issues/$TICKET")
          [ "$code" = 200 ] || { echo "refused: ops/tracker has no ticket #$TICKET"; exit 1; }
          echo "inputs ok"
  plan:
    needs: inputs
    runs-on: pyite
    steps:
      - name: Check out the commit
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.sha }}"
          git checkout -q --detach FETCH_HEAD
          git log --oneline -1
      - name: The plan, posted on the ticket
        run: |
          set -o pipefail
          ops/edge-drain.sh "$EDGE" "$ACTION" --dry-run | tee plan.txt
          body=$(jq -rn --arg p "$(cat plan.txt)" --arg h "Plan for $ACTION $EDGE (ticket #$TICKET, dry run: $DRY), run ${{ gitea.run_number }} started by $ACTOR:" \
                 '$h + "\n\n```text\n" + $p + "\n```"')
          curl -sS -o /dev/null -w 'ticket comment: HTTP %{http_code}\n' -H "Authorization: token $CI_TOKEN" -H "Content-Type: application/json" \
            -X POST "$API/repos/ops/tracker/issues/$TICKET/comments" -d "$(jq -n --arg b "$body" '{body: $b}')"
  approval:
    needs: plan
    runs-on: pyite
    steps:
      - name: The ticket is approved, by someone other than who started the run
        run: |
          [ "$DRY" = true ] && { echo "dry run: no approval needed"; exit 0; }
          for i in $(seq 40); do
            has=$(curl -sS -H "Authorization: token $CI_TOKEN" "$API/repos/ops/tracker/issues/$TICKET/labels" | jq -r 'any(.[]; .name == "approved")')
            by=$(curl -sS -H "Authorization: token $CI_TOKEN" "$API/repos/ops/tracker/issues/$TICKET/timeline?limit=100" |
                 jq -r '[.[] | select(.type == "label" and .label.name == "approved")] | last | .user.login // empty')
            if [ "$has" = true ] && [ -n "$by" ] && [ "$by" != "$ACTOR" ]; then
              echo "ticket #$TICKET: label approved, set by $by"; exit 0
            fi
            sleep 3
          done
          echo "ticket #$TICKET has no label approved set by someone other than $ACTOR after 2 minutes"; exit 1
  run:
    needs: approval
    runs-on: pyite
    steps:
      - name: Check out the commit
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.sha }}"
          git checkout -q --detach FETCH_HEAD
      - name: Drain or restore
        run: |
          [ "$DRY" = true ] && { echo "dry run: nothing is changed"; exit 0; }
          ops/edge-drain.sh "$EDGE" "$ACTION"
  verify:
    needs: run
    runs-on: pyite
    steps:
      - name: Check out the commit
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.sha }}"
          git checkout -q --detach FETCH_HEAD
      - name: The router is where the action takes it
        run: |
          if [ "$ACTION" = drain ]; then want=drained; else want=restored; fi
          ops/edge-verify.sh "$EDGE" "$want"
EOF_SEED
commit you 2026-12-17 -m "edge-drain: the runbook as a workflow, with inputs, a dry run, an approval and a verify"
put ops/bgp-best.sh <<'EOF_SEED'
#!/bin/bash
# bgp-best.sh ROUTER PREFIX: ROUTER's best BGP path to PREFIX in one line: its next hop and AS path, e.g.
#   edge1: best path to 192.0.2.0/24 via 10.255.0.2 (AS path 64512)
# Over SSH as the runbooks do (ssh edge1 '...'); exit 1 when the router has no best path to PREFIX.
set -u
r=${1:-}; p=${2:-}
[ -n "$r" ] && [ -n "$p" ] || { echo "usage: $0 ROUTER PREFIX" >&2; exit 2; }
j=$(ssh -n "$r" "show bgp ipv4 unicast $p json") || { echo "$r: no answer"; exit 1; }
best=$(jq -r '[.paths[]? | select(.bestpath.overall == true)][0] // empty | "\(.nexthops[0].ip) (AS path \(.aspath.string // "" | if . == "" then "none" else . end))"' <<<"$j")
[ -n "$best" ] || { echo "$r: no best path to $p"; exit 1; }
echo "$r: best path to $p via $best"
EOF_SEED
chmod 755 ops/bgp-best.sh; git add ops/bgp-best.sh
commit sam 2026-12-18 -m "ops: bgp-best.sh, a router's best path to a prefix in one line (from my laptop)"
# sam's change to the runbook: the path checks of steps 1, 3 and 8 in one line each, with his helper
# the expected lines below are ops/bgp-best.sh's real format: a capture on the Mac (Dec 24) printed
# "edge1: best path to 192.0.2.0/24 via 100.64.1.0 (AS path 64511 64512)" with edge2 drained, from FRR's .aspath.string
python3 - runbooks/edge-drain.md <<'EOF_PY'
import re, sys
f = sys.argv[1]
t = open(f, encoding="utf-8").read()
t = t.replace("ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'", "/home/sam/bin/bgp-best edge1 192.0.2.0/24")
t = t.replace("""```text
    10.255.0.2 (metric 10) from 10.255.0.2 (10.255.0.2)
      Origin IGP, metric 0, localpref 100, valid, internal, best ...
```""", """```text
edge1: best path to 192.0.2.0/24 via 10.255.0.2 (AS path 64512)
```""")
t = t.replace("""```text
    100.64.1.0 from 100.64.1.0 (10.255.1.1)
      Origin IGP, valid, external, best ...
```""", """```text
edge1: best path to 192.0.2.0/24 via 100.64.1.0 (AS path 64511 64512)
```""")
t = t.replace("Expected output (one path, through isp1):", "Expected output (through isp1):")
t = t.replace("Last tested: 2026-12-16", "Last tested: 2026-12-18")
open(f, "w", encoding="utf-8").write(t)
EOF_PY
git add runbooks/edge-drain.md
commit sam 2026-12-18 -m "edge-drain: the path checks in one line each"
# jo's change to the lint workflow: its on: pull_request filter
python3 - .gitea/workflows/runbook-lint.yaml <<'EOF_PY'
import sys
f = sys.argv[1]
t = open(f, encoding="utf-8").read()
t = t.replace("""    paths:
      - "runbooks/**"
      - "tools/rb-lint.py"
""", """    paths-ignore:
      - "**.md"
      - "docs/**"
""")
open(f, "w", encoding="utf-8").write(t)
EOF_PY
git add .gitea/workflows/runbook-lint.yaml
commit jo 2026-12-19 -m "runbook-lint: skip Markdown-only changes, they are only docs"
push

repo=docs; S=/var/lib/gitea-seed/$repo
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
| jo | network engineer; changes | Gitea @jo |
| lee | network engineer; on call this week | Gitea @lee |
| isp1 NOC | AS 64511, circuit 100.64.1.0/31 | noc@isp1.example, +1 555 0101 |
| isp2 NOC | AS 64512, circuit 100.64.2.0/31 | noc@isp2.example, +1 555 0102 |

Escalation for the network: lee (on call), then sam.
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

# main of netops/network gets its protection (no direct push, one approval from someone other than the author,
# stale approvals dismissed, a review that requests changes blocks the merge) at the end of the week's history,
# below: the history pushes one more commit of lee's once the night's runs are done.
protect() {
  api POST /repos/netops/network/branch_protections -d '{"rule_name": "main", "enable_push": false, "enable_force_push": false,
    "required_approvals": 1, "dismiss_stale_approvals": true, "block_on_rejected_reviews": true}'
}
# netops/network #1: the team's change log (an issue, so the pull requests start at #2)
as sam POST /repos/netops/network/issues -d '{"title": "Change log: what we change on the network", "body": "One comment per change to the network (what, when, which ticket), so the team sees them all in one place.\n\n— sam"}'

# The ticket tracker ops/tracker: labels, and the ticket rb-run-follow starts with (from priya).
api POST /repos/ops/tracker/labels -d '{"name":"ticket","color":"#1d76db","description":"work for the network team"}'
api POST /repos/ops/tracker/labels -d '{"name":"approved","color":"#0e8a16","description":"the change may go ahead (set by someone other than who runs it)"}'
tl=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.gitea-admin-token)" http://127.0.0.1:3000/api/v1/repos/ops/tracker/labels \
     | jq '[.[] | select(.name == "ticket") | .id]')
as priya POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tl" '{title: "isp2 doesn'"'"'t see our prefix 198.51.100.0/24", labels: $l,
  body: "isp2'"'"'s NOC called: since this morning they get our 198.51.100.0/24 only through isp1, not from us directly on the edge2 circuit. Customers on isp2 still reach the shop (through isp1), so nothing is down, but we have one way in instead of two.\n\nPlease follow runbooks/isp-prefix-missing.md in netops/network and fix it. Note in this ticket what you found.\n\n— priya (shop owner)"}')"
# what happened in rb-run: you followed the runbook and fixed it; then priya's change ticket for isp2's maintenance
curl -sS --max-time 20 --retry 3 -o /dev/null -H "Authorization: token $(cat /root/.gitea-admin-token)" -H "Content-Type: application/json" -H "Sudo: you" \
  -X POST http://127.0.0.1:3000/api/v1/repos/ops/tracker/issues/1/comments \
  -d '{"body": "Followed runbooks/isp-prefix-missing.md. edge2'"'"'s ISP-OUT permitted 198.51.100.0/25 instead of our /24; fixed it and sent the routes again. isp2 has our /24 direct from edge2. The runbook named the old list TO-ISP2 at step 3: fixed in netops/network."}'
curl -sS --max-time 20 --retry 3 -o /dev/null -H "Authorization: token $(cat /root/.gitea-admin-token)" -H "Content-Type: application/json" -H "Sudo: you" \
  -X PATCH http://127.0.0.1:3000/api/v1/repos/ops/tracker/issues/1 -d '{"state": "closed"}'
as priya POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tl" '{title: "Change: isp2 maintenance on the edge2 circuit", labels: $l,
  body: "isp2 works on our circuit (edge2–isp2) tonight. Please drain edge2 before they start and put it back when they give the all-clear, with the edge-drain workflow (ticket 2).\n\nRisk: low; the shop leaves by edge1 and isp1 meanwhile.\n\n— priya (shop owner)"}')"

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

# The colleagues: pyite-bots plays sam, priya, jo and lee by the rules in /etc/pyite-bots/rules.yaml (below). Some rules run a command on ctl over SSH as root, with this key (ctl trusts it). A test key
# pair for this lab series only.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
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
# ctl's host key is accepted on first use without a notice, so no ssh warning lands in a bot's review or comment (Gitea #1693)
cat > /root/.ssh/config <<'CONF'
Host ctl
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF
chmod 600 /root/.ssh/config
mkdir -p /etc/pyite-bots
cat > /etc/pyite-bots/rules.yaml <<'EOF_RULES'
# The colleagues in lab series rb-run: pyite-bots (image pyite/auto, docs/ITOPS_COMPONENTS.md §5) reads this file as
# /etc/pyite-bots/rules.yaml on git (bound read-only), started by configs/git.sh once Gitea, the users and their
# tokens exist. Commands in run: go over SSH as root to ctl (git's root key; ctl trusts it), where they act as sam.
gitea: http://127.0.0.1:3000
reader_token_file: /root/.gitea-admin-token
poll_seconds: 3
existing: skip               # priya's ticket is there before the bots start: it fires nothing
bots:
  sam:   {token_file: /root/.gitea-sam-token}
  priya: {token_file: /root/.gitea-priya-token}
  jo:    {token_file: /root/.gitea-jo-token}
  lee:   {token_file: /root/.gitea-lee-token}
repos: [netops/network, ops/tracker]
ssh:
  user: root
  key: /root/.ssh/id_ed25519
  timeout: 600               # following a drain runbook waits for BGP: minutes, not seconds
  max_lines: 60
rules:
  # (a) /follow <path> on a pull request: sam follows that runbook literally, from the pull request's head, in his
  # own fresh login shell on ctl (rb-follow), and says how far he got.
  - id: sam-follows
    on: comment
    repo: netops/network
    kind: pr
    match: '^/follow\s+(?P<path>[A-Za-z0-9._/-]+\.md)\s*$'
    as: sam
    run:
      follow: {node: ctl, cmd: "rb-follow --ref {{ event.pr.sha }} {{ event.m.path }}"}
    do:
      - comment: |
          I followed `{{ event.m.path }}` at {{ event.pr.sha[:10] }}, every step as written, from my own account on ctl:

          ```text
          {{ run.follow.out }}
          ```

  # (b) a pull request opened or updated in netops/network: sam reads the runbooks it changes with the team's lint
  # (rb-review on ctl: rb-lint on each runbook the pull request changes, at its head). Clean (or no runbook changed): he approves. Not: he asks for changes, with
  # what the lint said.
  - id: sam-reviews-opened
    on: pr_opened
    repo: netops/network
    base: main
    as: sam
    run: &lint
      lint: {node: ctl, cmd: "rb-review {{ event.pr.sha }}"}
    do: &review
      - approve: "Read it; {{ 'no runbook changes' if 'no runbook changed' in run.lint.out else 'the runbooks pass rb-lint' }} at {{ event.pr.sha[:10] }}. Approved."
        if: "run.lint.rc == 0"
      - request_changes: |
          rb-lint doesn't pass at {{ event.pr.sha[:10] }}:

          ```text
          {{ run.lint.out }}
          ```
        if: "run.lint.rc != 0"
  - id: sam-reviews-updated
    on: pr_updated
    repo: netops/network
    base: main
    as: sam
    run: *lint
    do: *review

  # (c) the pipeline's plan on a change ticket: once the workflow (account ci, not a bot) comments a plan on an
  # ops/tracker ticket, sam reads it and approves the change with the label approved.
  - id: sam-approves-plan
    on: comment
    repo: ops/tracker
    kind: issue
    user: ci
    match: 'Plan for'
    as: sam
    do:
      - label_add: [approved]
      - comment: "Plan read: approved, go ahead."
EOF_RULES
systemctl start pyite-bots.service

# The night of isp2's maintenance (ticket 2), as it happened, once the runner, the bots and BGP are up: jo drains
# edge2 with edge-drain; lee changes ops/edge-verify.sh; after the all-clear lee runs edge-drain to restore edge2.
# Then lee opens a runbook pull request, main gets its protection and the three tickets of this lab arrive. In the background: about 2 minutes.
(
  A="Authorization: token $(cat /root/.gitea-admin-token)"; U=http://127.0.0.1:3000/api/v1
  # wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
  wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; sleep "$2"; done; echo "git setup: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
  runner_online() { curl -sS --max-time 20 --retry 3 -H "$A" $U/orgs/netops/actions/runners | jq -e '.runners[]? | select(.status == "online")' >/dev/null 2>&1; }
  wait_for 120 2 "a runner of netops online" runner_online || exit 1
  echo "git setup: runner online: yes"
  # edge2 starts in the state jo's run leaves it in (configs/edge2.conf: drained), so the lab's start doesn't wait on
  # this replay; jo's run applies the same lines again. Wait until edge1 has a best path to isp2's customers.
  best_isp1() {
    h=$(runuser -u ci -- ssh -o ConnectTimeout=3 edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' 2>/dev/null |
        jq -r '[.paths[]? | select(.bestpath.overall == true) | .nexthops[0].ip][0] // empty' 2>/dev/null)
    [ "$h" = 100.64.1.0 ]
  }
  wait_for 120 2 "edge1's best path to 192.0.2.0/24 through isp1 (100.64.1.0)" best_isp1 || exit 1
  dispatch() { curl -sS --max-time 20 --retry 3 -o /dev/null -w "dispatch by $1: HTTP %{http_code}\n" -H "Authorization: token $(cat /root/.gitea-$1-token)" \
                 -H "Content-Type: application/json" -X POST $U/repos/netops/network/actions/workflows/edge-drain.yaml/dispatches \
                 -d "{\"ref\": \"main\", \"inputs\": $2}"; }
  idle() {   # until there are at least $1 runs and none is waiting or running
    for i in $(seq 200); do
      j=$(curl -sS --max-time 20 --retry 3 -H "$A" "$U/repos/netops/network/actions/runs?limit=50")
      [ "$(jq '.workflow_runs | length' <<<"$j")" -ge "$1" ] && [ "$(jq '[.workflow_runs[] | select(.status != "completed")] | length' <<<"$j")" = 0 ] && return 0
      sleep 3
    done
    echo "git setup: timed out after ~600s waiting for $1 runs of netops/network, all ended" >&2; return 1
  }
  dispatch jo '{"edge": "edge2", "action": "drain", "dry_run": "false", "ticket": "2"}'
  idle 1 || exit 1
  # lee's change to the verify script, pushed before main was protected
  S=/var/lib/gitea-seed/network; rm -rf $S
  git clone -q "http://admin:$(cat /root/.gitea-admin-token)@127.0.0.1:3000/netops/network.git" $S && cd $S
  python3 - ops/edge-verify.sh <<'EOF_PY'
import sys
f = sys.argv[1]
t = open(f, encoding="utf-8").read()
t = t.replace("edge=${1:-}; want=${2:-}\n",
              "edge=${VERIFY_EDGE:-edge1}; want=${2:-}   # VERIFY_EDGE=edge2 to try it on the other edge by hand\n")
t = t.replace('echo "$c: default route via ${out:-nothing}"\n',
              'echo "$c: default route via ${out:-nothing}"\necho "checked at $(date -u +%H:%M:%SZ)"\n')
open(f, "w", encoding="utf-8").write(t)
EOF_PY
  git add ops/edge-verify.sh
  GIT_AUTHOR_NAME=lee GIT_AUTHOR_EMAIL=lee@copperleaf.test GIT_COMMITTER_NAME=lee GIT_COMMITTER_EMAIL=lee@copperleaf.test \
    git commit -q -m "edge-verify: say when it checked, and a way to try it by hand"
  git push -q origin main
  cd / && rm -rf $S
  dispatch lee '{"edge": "edge2", "action": "restore", "dry_run": "true", "ticket": "2"}'
  idle 2 || exit 1
  # lee's pull request the next morning: a runbook-only change (isp2's NOC number in the escalation), pushed and
  # opened as lee; sam's bot reviews it as usual (rb-review); it stays open
  S=/var/lib/gitea-seed/network; rm -rf $S
  git clone -q "http://lee:$(cat /root/.gitea-lee-token)@127.0.0.1:3000/netops/network.git" $S && cd $S
  git switch -q -c edge-drain-isp2-noc
  python3 - runbooks/edge-drain.md <<'EOF_PY'
import sys
f = sys.argv[1]
t = open(f, encoding="utf-8").read()
t = t.replace("isp2's\nNOC (contacts.md) when their side doesn't move.\n",
              "isp2's\nNOC (noc@isp2.example, +1 555 0102, from contacts.md) when their side doesn't move.\n")
open(f, "w", encoding="utf-8").write(t)
EOF_PY
  git add runbooks/edge-drain.md
  GIT_AUTHOR_NAME=lee GIT_AUTHOR_EMAIL=lee@copperleaf.test GIT_COMMITTER_NAME=lee GIT_COMMITTER_EMAIL=lee@copperleaf.test \
    git commit -q -m "edge-drain: isp2's NOC number in the escalation"
  git push -q origin edge-drain-isp2-noc
  cd / && rm -rf $S
  as lee POST /repos/netops/network/pulls -d '{"title": "edge-drain: isp2'"'"'s NOC number in the escalation", "head": "edge-drain-isp2-noc", "base": "main",
    "body": "Last night I had to look up isp2'"'"'s NOC in netops/docs in the middle of the night. This puts their number in the runbook itself.\n\n— lee"}'
  lee_reviewed() {
    n=$(curl -sS --max-time 20 --retry 3 -H "$A" "$U/repos/netops/network/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.ref == "edge-drain-isp2-noc")][0].number // empty')
    [ -n "$n" ] && curl -sS --max-time 20 --retry 3 -H "$A" "$U/repos/netops/network/pulls/$n/reviews" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null 2>&1
  }
  wait_for 60 3 "sam's review of lee's pull request" lee_reviewed && echo "git setup: lee's pull request #$n reviewed by sam"
  protect
  # this lab files three tickets (the planned third ticket was replaced, Gitea #1670)
  tl=$(curl -sS --max-time 20 --retry 3 -H "$A" $U/repos/ops/tracker/labels | jq '[.[] | select(.name == "ticket") | .id]')
  as priya POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tl" '{title: "edge2 still drained after isp2'"'"'s maintenance?", labels: $l,
    body: "isp2'"'"'s NOC called again: they still get our 198.51.100.0/24 from edge2 marked graceful-shutdown, so every isp2 customer comes in through isp1, as during the maintenance. lee says he put edge2 back with the edge-drain workflow after their all-clear, and his run is green, every job. Which is right, the run or isp2? Please put edge2 back in service, and make a green run mean what it says.\n\n— priya (shop owner)"}')"
  as sam POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tl" '{title: "runbooks/edge-drain.md stops at step 1 on ctl", labels: $l,
    body: "jo wanted to practice runbooks/edge-drain.md on ctl before the next maintenance, and it stops at step 1 with \"No such file or directory\". I don'"'"'t get it: I run that runbook on my laptop every time and it works for me, every step. Can you make it work on ctl, for anyone on the team? I'"'"'m out until Monday.\n\n— sam"}')"
  as lee POST /repos/ops/tracker/issues -d "$(jq -n --argjson l "$tl" '{title: "No runbook-lint check on my runbook pull request", labels: $l,
    body: "My pull request to runbooks/edge-drain.md (isp2'"'"'s NOC number) has sam'"'"'s approval, but it shows no runbook-lint check at all, not even a failed one. Our rule is that every runbook change is linted before it is merged, so I haven'"'"'t merged it. Can you make the lint run on every runbook change again?\n\n— lee (on call)"}')"
  touch /var/lib/gitea/rb-history.done
) >/var/log/rb-history.log 2>&1 &
gitea_require netops/docs netops/network ops/tracker
gitea_setup_done
