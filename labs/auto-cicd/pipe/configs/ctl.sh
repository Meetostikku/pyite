#!/bin/bash
# ctl: your workstation. Git, Python, curl and jq are in the image (pyite/auto); this script gives ctl its address on
# the management LAN, your Git identity and Gitea login, the deploy tokens you look after, the helper `pr`, and a
# clone of netops/routers in /root/routers once Gitea is up.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

git config --global user.name sam
git config --global user.email sam@netops.test
git config --global init.defaultBranch main
# Test credentials for this lab series only.
printf 'user: sam\npassword: sam-lab-pw1\n' > /root/gitea-login.txt
cat > /root/deploy-tokens.txt <<'EOF'
# The routers' deploy tokens (netapply, port 8080). One per environment: a staging token can't change prod.
# They belong in the pipeline's secrets, never in the repository.
staging: stg-lab-6f1c2e9a
prod: prd-lab-0b7d4a33
EOF
chmod 600 /root/gitea-login.txt /root/deploy-tokens.txt

# pr: pull requests and pipeline runs of netops/routers from the command line, through Gitea's API (read it:
# cat /usr/local/bin/pr). gitops-repo-push and gitops-repo-review taught the same calls with curl.
cat > /usr/local/bin/pr <<'SH'
#!/bin/bash
# pr: pull requests and pipeline runs of netops/routers, through Gitea's API (lab series cicd-pipe)
#   pr open [TITLE]       push the current branch and open a pull request into main
#   pr promote            open a pull request from main into prod
#   pr list               the open pull requests
#   pr checks N           the checks (commit statuses) and reviews on pull request N
#   pr merge N [STYLE]    merge N, waiting up to 4 minutes for its approval and checks. STYLE: merge (a merge
#                         commit, the default), squash, or fast-forward-only (the branch simply moves forward)
#   pr runs [COUNT]       the last pipeline runs, each with its jobs and their state
#   pr log JOB            the log of one job (its number from pr runs)
REPO=netops/routers
API=http://git:3000/api/v1/repos/$REPO
T=$(cat ~/.config/gitea/token)
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$API$p" "$@"; }
show() { jq -r '"#\(.number) \(.title) (\(.head.label) -> \(.base.ref)) \(.html_url // "")"'; }
case $1 in
  open)
    b=$(git rev-parse --abbrev-ref HEAD)
    git push -q -u origin "$b" || exit 1
    title=${2:-$(git log -1 --format=%s)}
    api POST /pulls -d "$(jq -n --arg t "$title" --arg h "$b" '{title: $t, head: $h, base: "main"}')" | show ;;
  promote)
    api POST /pulls -d '{"title": "Promote main to prod", "head": "main", "base": "prod",
      "body": "Everything on main that prod does not have yet."}' | show ;;
  list)
    api GET "/pulls?state=open" | jq -r '.[] | "#\(.number) \(.user.login): \(.title) (\(.head.label) -> \(.base.ref))"' ;;
  checks)
    sha=$(api GET "/pulls/$2" | jq -r .head.sha)
    echo "pull request #$2, head ${sha:0:10}:"
    api GET "/commits/$sha/statuses?limit=50" | jq -r 'sort_by(-.id) | unique_by(.context) | .[] | "  check  \(.context): \(.status) (\(.description))"'
    api GET "/pulls/$2/reviews" | jq -r '.[] | "  review \(.user.login): \(.state) on \(.commit_id[0:10])"' ;;
  merge)
    style=${3:-merge}
    for i in $(seq 48); do
      out=$(api POST "/pulls/$2/merge" -d "{\"Do\": \"$style\"}" -w '\n%{http_code}')
      code=$(tail -n1 <<<"$out")
      case $code in
        200) echo "merged #$2 ($style)"; exit 0 ;;
        *) msg=$(head -n -1 <<<"$out" | jq -r '.message // empty' 2>/dev/null)
           [ "$msg" != "$last" ] && echo "not yet: ${msg:-HTTP $code}" && last=$msg ;;
      esac
      sleep 5
    done
    echo "gave up after 4 minutes: pr checks $2 shows what is missing"; exit 1 ;;
  runs)
    api GET "/actions/runs?limit=${2:-5}" | jq -r '.workflow_runs[] | "\(.id)\t\(.status) \(.conclusion // "")\t\(.event) \(.head_branch // "")\t\(.head_sha[0:10]) \(.display_title)"' |
    while IFS=$'\t' read -r id state where what; do
      echo "run $id: $where, $what: $state"
      api GET "/actions/runs/$id/jobs" | jq -r '.jobs[] | "    job \(.id) \(.name): \(.status) \(.conclusion // "")"'
    done ;;
  log)
    api GET "/actions/jobs/$2/logs" | sed -E 's/^[0-9T:.-]+Z //' ;;
  *)
    sed -n '3,11p' "$0"; exit 1 ;;
esac
SH
chmod 755 /usr/local/bin/pr

# Once Gitea is up: a token for ctl in Git's credential store (as in gitops-repo-push), then the clone.
(
  for i in $(seq 240); do curl -sf http://git:3000/api/healthz >/dev/null && break; sleep 1; done
  mkdir -p /root/.config/gitea && chmod 700 /root/.config/gitea
  for i in $(seq 60); do
    curl -sS -u sam:sam-lab-pw1 -H "Content-Type: application/json" -X POST http://git:3000/api/v1/users/sam/tokens \
      -d '{"name": "ctl", "scopes": ["write:repository", "write:issue", "read:user", "read:organization"]}' \
      | jq -r '.sha1 // empty' > /root/.config/gitea/token
    [ -s /root/.config/gitea/token ] && break; sleep 2
  done
  chmod 600 /root/.config/gitea/token
  git config --global credential.helper store
  printf 'http://sam:%s@git:3000\n' "$(cat /root/.config/gitea/token)" > /root/.git-credentials
  chmod 600 /root/.git-credentials
  for i in $(seq 90); do   # until git.sh has pushed the team's history
    [ -n "$(git ls-remote http://git:3000/netops/routers.git refs/heads/main 2>/dev/null)" ] && break; sleep 2
  done
  git clone -q http://git:3000/netops/routers.git /root/routers
) >/var/log/ctl-setup.log 2>&1 &

# The security team's policy kit (cicd-pipe-policy): a checker, its rules and an empty waiver list, for the team to
# put into netops/routers and run as a pipeline stage. Nothing in the earlier labs uses it.
mkdir -p /root/policy-kit
cat > /root/policy-kit/README.txt <<'EOF'
The security team's policy kit for netops/routers (Dec 19):

  policy.py     the checker: reads build/<environment>/*.conf, applies rules.yml, honors waivers.yml
  rules.yml     what every rendered router configuration must satisfy, each rule with its source
  waivers.yml   approved exceptions: rule, router, owner, reason, expiry; empty to start with

Put them in the repository as tools/policy.py, policy/rules.yml and policy/waivers.yml, and run
  python3 tools/render.py staging prod && python3 tools/policy.py staging prod
It exits with 0 when nothing fails, 1 when a rule fails, 2 when its own files are wrong.
EOF
cat > /root/policy-kit/rules.yml <<'EOF'
# netops policy for router configurations: what every rendered configuration must satisfy before it is deployed.
# Each rule names where it comes from. tools/policy.py knows how to test each id; changing a rule's settings here
# is a pull request like any other, reviewed by the security team.
max_waiver_days: 30          # a waiver may last at most this many days from the day it is checked
rules:
  - id: ebgp-requires-policy
    title: "FRR's RFC 8212 safeguard stays on: no 'no bgp ebgp-requires-policy'"
    source: "RFC 8212 section 3; FRR docs, Require policy on EBGP"
    waivable: false
  - id: ebgp-import-export
    title: "Every eBGP neighbor has an inbound and an outbound policy (route-map or prefix-list)"
    source: "RFC 8212 section 3"
    waivable: false
  - id: max-prefix
    title: "Every eBGP neighbor has a maximum-prefix limit, at most 1000"
    source: "RFC 7454 section 8"
    max: 1000
    waivable: true
EOF
cat > /root/policy-kit/waivers.yml <<'EOF'
# Approved exceptions to policy/rules.yml. Each needs: rule (a waivable rule's id), router (a hostname), owner
# (who answers for it), reason, and expires (YYYY-MM-DD, at most max_waiver_days ahead). An expired waiver no
# longer counts: the finding fails again.
waivers: []
EOF
cat > /root/policy-kit/policy.py <<'EOF'
#!/usr/bin/env python3
"""policy.py: check rendered router configurations against policy/rules.yml (lab series cicd-pipe).

  python3 tools/policy.py ENVIRONMENT...

Reads build/<environment>/*.conf (written by tools/render.py), tests each rule of policy/rules.yml on every
router, and prints one line per finding: FAIL, or WAIVED when policy/waivers.yml holds a valid waiver for it.
Exit code: 0 nothing fails, 1 a rule fails, 2 the rules or waivers file itself is wrong.
POLICY_TODAY=YYYY-MM-DD sets the day waivers are judged on (default: today), to see what will expire."""
import datetime
import os
import pathlib
import re
import sys

import yaml

root = pathlib.Path(__file__).resolve().parent.parent
rules = yaml.safe_load((root / "policy" / "rules.yml").read_text())
waivers_file = root / "policy" / "waivers.yml"
waivers = (yaml.safe_load(waivers_file.read_text()) or {}).get("waivers") or [] if waivers_file.exists() else []
today = datetime.date.fromisoformat(os.environ.get("POLICY_TODAY") or datetime.date.today().isoformat())
by_id = {r["id"]: r for r in rules["rules"]}


def die(msg):
    print("policy: " + msg, file=sys.stderr)
    sys.exit(2)


def bgp(conf):
    """The router's ASN and, for each eBGP neighbor, its ASN and the policy lines that name it."""
    asn = int(re.search(r"^router bgp (\d+)", conf, re.M).group(1))
    peers = {}
    for addr, remote in re.findall(r"^ neighbor (\S+) remote-as (\d+)", conf, re.M):
        if int(remote) != asn:
            peers[addr] = {"asn": int(remote), "in": False, "out": False, "max": None}
    for addr, kind, direction in re.findall(r"^\s+neighbor (\S+) (route-map|prefix-list) \S+ (in|out)$", conf, re.M):
        if addr in peers:
            peers[addr][direction] = True
    for addr, n in re.findall(r"^\s+neighbor (\S+) maximum-prefix (\d+)", conf, re.M):
        if addr in peers:
            peers[addr]["max"] = int(n)
    return asn, peers


def check(rule, conf):
    """Each finding of one rule on one configuration, as a sentence."""
    asn, peers = bgp(conf)
    if rule["id"] == "ebgp-requires-policy":
        return ["'no bgp ebgp-requires-policy' turns off RFC 8212's default (no routes without a policy)"] \
            if re.search(r"^ no bgp ebgp-requires-policy$", conf, re.M) else []
    if rule["id"] == "ebgp-import-export":
        return [f"neighbor {a} (AS{p['asn']}) has no " + " and no ".join(d for d, k in (("inbound", "in"), ("outbound", "out"))
                if not p[k]) + " policy" for a, p in peers.items() if not (p["in"] and p["out"])]
    if rule["id"] == "max-prefix":
        return [f"neighbor {a} (AS{p['asn']}) has " + ("no maximum-prefix" if p["max"] is None else
                f"maximum-prefix {p['max']}, more than {rule['max']}")
                for a, p in peers.items() if p["max"] is None or p["max"] > rule["max"]]
    die(f"rules.yml names {rule['id']}, which policy.py doesn't know")


def waiver_for(rule, host):
    """The waiver that covers this rule on this router, or why there is none."""
    for w in waivers:
        if w.get("rule") != rule["id"] or w.get("router") != host:
            continue
        missing = [k for k in ("owner", "reason", "expires") if not w.get(k)]
        if missing:
            return None, f"waiver without {', '.join(missing)}"
        if not rule.get("waivable"):
            return None, f"rule {rule['id']} can't be waived"
        expires = datetime.date.fromisoformat(str(w["expires"]))
        if expires < today:
            return None, f"waiver expired on {expires}"
        if (expires - today).days > rules["max_waiver_days"]:
            return None, f"waiver runs to {expires}, more than {rules['max_waiver_days']} days ahead"
        return w, None
    return None, None


for w in waivers:
    if w.get("rule") not in by_id:
        die(f"waivers.yml names rule {w.get('rule')!r}, which rules.yml doesn't have")
if len(sys.argv) < 2:
    die("usage: policy.py ENVIRONMENT...")
failed = waived = 0
confs = [c for name in sys.argv[1:] for c in sorted((root / "build" / name).glob("*.conf"))]
print(f"policy: {len(confs)} routers, {len(by_id)} rules from policy/rules.yml, judged on {today}")
for path in confs:
    host, conf = path.stem, path.read_text()
    for rule in rules["rules"]:
        for finding in check(rule, conf):
            w, why = waiver_for(rule, host)
            if w:
                waived += 1
                print(f"WAIVED {host} {rule['id']}: {finding} (owner {w['owner']}, until {w['expires']}: {w['reason']})")
            else:
                failed += 1
                print(f"FAIL   {host} {rule['id']}: {finding}" + (f" ({why})" if why else ""))
print(f"policy: {failed} failed, {waived} waived: {'FAILED' if failed else 'passed'}")
sys.exit(1 if failed else 0)
EOF
chmod 755 /root/policy-kit/policy.py
