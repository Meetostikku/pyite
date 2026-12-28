#!/bin/bash
# ctl: your workstation. Git, Python, curl, jq and OpenSSH are in the image (pyite/auto); this script gives ctl its
# address on the ops LAN, your SSH key for the routers, sshd for the colleagues' bots, sam's account, your Git
# identity and Gitea login, the helpers `pr` (pull requests and pipeline runs) and `inc` (the incident ticket), the
# commands sam's bot runs here (inc-status, inc-lastchange, inc-drain, inc-revert), and once Gitea is up a clone of
# netops/network in /root/network (and sam's in /home/sam/network).
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

# SSH to the routers: `ssh edge2 'show bgp summary'` logs in as netops, whose login shell is FRR's vtysh.
# A test key pair for this lab only: the routers have the public half.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACDhvPN/meN9utfrdbQsayEvYa2A4r8npCVLG2+Tv59nAgAAAKD80chd/NHI
XQAAAAtzc2gtZWQyNTUxOQAAACDhvPN/meN9utfrdbQsayEvYa2A4r8npCVLG2+Tv59nAg
AAAECV01ogL/z5jgwpShsKdllz0SxT34DKDX2dFLfR6WoMkOG883+Z43261+t1tCxrIS9h
rYDivyekJUsbb5O/n2cCAAAAFnlvdUBjdGwgKGxhYiB0ZXN0IGtleSkBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG883+Z43261+t1tCxrIS9hrYDivyekJUsbb5O/n2cC you@ctl (lab test key)' > /root/.ssh/id_ed25519.pub
cat > /root/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2
  User netops
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF

# sshd on the ops LAN address, for one caller: the colleagues' bots on git (pyite-bots, as root with git's root
# key) run sam's commands here (inc-status and the others below). Key logins only. A test key pair for this lab only: git holds the private half.
mkdir -p /etc/ssh/sshd_config.d
printf 'ListenAddress 192.168.0.10\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin prohibit-password\n' > /etc/ssh/sshd_config.d/pyite.conf
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAbHYcyCzroLxkvHt/L14xa1cHXVzdvJDrlntG6eUQzf root@git (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start ssh.service

# sam: your colleague's account on ctl. When you ask him to drain an edge or roll a change back, his bot runs the
# command here as him, with his own key for the routers and his own clone of netops/network in /home/sam/network.
id sam >/dev/null 2>&1 || useradd -m -s /bin/bash sam
mkdir -p /home/sam/.ssh
cat > /home/sam/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACDOC4jqQs5k78E6+v3Q+ZoXtkznIsignYqx5Z/mOmNO0wAAAKCmhzEepocx
HgAAAAtzc2gtZWQyNTUxOQAAACDOC4jqQs5k78E6+v3Q+ZoXtkznIsignYqx5Z/mOmNO0w
AAAEBr5KmrKIPRI4WXGBECRrX/HLbKukAIpRhDVF0cn1JtzM4LiOpCzmTvwTr6/dD5mhe2
TOciyKCdirHln+Y6Y07TAAAAFnNhbUBjdGwgKGxhYiB0ZXN0IGtleSkBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
KEY
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM4LiOpCzmTvwTr6/dD5mhe2TOciyKCdirHln+Y6Y07T sam@ctl (lab test key)' > /home/sam/.ssh/id_ed25519.pub
cp /root/.ssh/config /home/sam/.ssh/config
chown -R sam:sam /home/sam/.ssh; chmod 700 /home/sam/.ssh; chmod 600 /home/sam/.ssh/id_ed25519
runuser -u sam -- git config --global user.name sam
runuser -u sam -- git config --global user.email sam@copperleaf.test
runuser -u sam -- git config --global credential.helper store
printf 'http://sam:sam-lab-pw1@git:3000\n' > /home/sam/.git-credentials
chown sam:sam /home/sam/.git-credentials; chmod 600 /home/sam/.git-credentials
git config --global user.name you
git config --global user.email you@copperleaf.test
git config --global init.defaultBranch main
# Test credentials for this lab only.
printf 'user: you\npassword: you-lab-pw1\n' > /root/gitea-login.txt
chmod 600 /root/gitea-login.txt

# pr: pull requests and pipeline runs of netops/network from the command line, through Gitea's API (read it:
# cat /usr/local/bin/pr)
cat > /usr/local/bin/pr <<'SH'
#!/bin/bash
# pr: pull requests and pipeline runs of netops/network, through Gitea's API (lab inc-escalate)
#   pr open [TITLE]       push the current branch and open a pull request into main
#   pr list               the open pull requests
#   pr checks N           the checks (commit statuses) and reviews on pull request N
#   pr comment N TEXT     comment on pull request N (or on any issue N of netops/network)
#   pr comments N         the comments on pull request N
#   pr merge N            merge N, waiting up to 4 minutes for its approval
#   pr runs [COUNT]       the last pipeline runs, each with its jobs and their state
#   pr log JOB            the log of one job (its number from pr runs)
REPO=netops/network
API=http://git:3000/api/v1/repos/$REPO
T=$(cat ~/.config/gitea/token)
api() { m=$1; p=$2; shift 2; curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$API$p" "$@"; }
show() { jq -r '"#\(.number) \(.title) (\(.head.label) -> \(.base.ref)) \(.html_url // "")"'; }
case $1 in
  open)
    b=$(git rev-parse --abbrev-ref HEAD)
    git push -q -u origin "$b" || exit 1
    title=${2:-$(git log -1 --format=%s)}
    api POST /pulls -d "$(jq -n --arg t "$title" --arg h "$b" '{title: $t, head: $h, base: "main"}')" | show ;;
  list)
    api GET "/pulls?state=open" | jq -r '.[] | "#\(.number) \(.user.login): \(.title) (\(.head.label) -> \(.base.ref))"' ;;
  checks)
    sha=$(api GET "/pulls/$2" | jq -r .head.sha)
    echo "pull request #$2, head ${sha:0:10}:"
    api GET "/commits/$sha/statuses?limit=50" | jq -r 'sort_by(-.id) | unique_by(.context) | .[] | "  check  \(.context): \(.status) (\(.description))"'
    api GET "/pulls/$2/reviews" | jq -r '.[] | "  review \(.user.login): \(.state) on \(.commit_id[0:10])"' ;;
  comment)
    n=$2; shift 2
    api POST "/issues/$n/comments" -d "$(jq -n --arg b "$*" '{body: $b}')" | jq -r '"comment \(.id) on #'"$n"'"' ;;
  comments)
    api GET "/issues/$2/comments" | jq -r '.[] | "--- \(.user.login), \(.created_at):\n\(.body)\n"' ;;
  merge)
    for i in $(seq 48); do
      out=$(api POST "/pulls/$2/merge" -d '{"Do": "merge"}' -w '\n%{http_code}')
      code=$(tail -n1 <<<"$out")
      case $code in
        200) echo "merged #$2"; exit 0 ;;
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

# inc: the incident ticket from the command line, through Gitea's API (you can do all of it in Gitea's web pages
# too). Read it: cat /usr/local/bin/inc
cat > /usr/local/bin/inc <<'SH'
#!/bin/bash
# inc: incident tickets in ops/tracker, through Gitea's API (lab inc-escalate)
#   inc declare --sev SEV-n --impact TEXT --started TIME --commander WHO [--ops-lead WHO] [--comms-lead WHO]
#               [--scribe WHO] TITLE          open an incident, as the Incident form would (label incident)
#   inc show [N]          the incident (the newest open one, or N) and its comments
#   inc say TEXT          a comment on the incident (questions for sam, /status, updates, /handover)
#   inc tl [--at TIME] TEXT   a timeline entry: the time in UTC (now, or TIME), then TEXT
#   inc sev SEV-n         set the incident's Severity field (the description's ### Severity section)
#   inc page WHO TEXT     page WHO through the pager on mon, by name (outside the rotation), with TEXT as the summary
#   inc ack               acknowledge, as you, every open page the pager sent you
#   inc close [N]         close the incident
#   inc list              the incidents, open and closed
# Every command takes -n N to work on incident N instead of the newest open one.
REPO=ops/tracker
API=http://git:3000/api/v1/repos/$REPO
set -o pipefail
[ -s /root/.config/gitea/token ] || { echo "inc: no Gitea token in /root/.config/gitea/token yet (ctl makes it once Gitea is up)" >&2; exit 1; }
T=$(cat /root/.config/gitea/token)
api() {   # a Gitea API call; on no answer or an HTTP error: the reply on stderr, and inc exits 1
  local m=$1 p=$2 out code; shift 2
  out=$(curl -sS --max-time 20 --retry 3 -w '\n%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" \
        -X "$m" "$API$p" "$@") || { echo "inc: no answer from Gitea ($m $p)" >&2; exit 1; }
  code=${out##*$'\n'}; out=${out%$'\n'*}
  [ "${code:-0}" -lt 400 ] || { echo "inc: Gitea refused $m $p (HTTP $code): $out" >&2; exit 1; }
  printf '%s\n' "$out"
}
utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
n=
if [ "${2:-}" = -n ]; then n=$3; set -- "$1" "${@:4}"; fi
current() { [ -n "$n" ] && { echo "$n"; return; }
  api GET "/issues?state=open&type=issues&labels=incident&limit=1" | jq -r '.[0].number // empty'; }
need() { [ -n "$1" ] || { echo "inc: no open incident (inc list shows them all)"; exit 1; }; }
cmd=${1:-}; shift
case $cmd in
  declare)
    sev= impact= started= ic= ops= comms= scribe=
    while [ $# -gt 1 ]; do
      case $1 in
        --sev) sev=$2 ;; --impact) impact=$2 ;; --started) started=$2 ;; --commander) ic=$2 ;;
        --ops-lead) ops=$2 ;; --comms-lead) comms=$2 ;; --scribe) scribe=$2 ;;
        *) break ;;
      esac; shift 2
    done
    title=$1
    [[ $sev =~ ^SEV-[1-4]$ ]] || { echo "inc declare: --sev SEV-1 … SEV-4 (the table in ops/tracker's README)"; exit 2; }
    [ -n "$impact" ] && [ -n "$started" ] && [ -n "$ic" ] && [ -n "$title" ] || { sed -n '3,4p' "$0"; exit 2; }
    [[ $started =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { echo "inc declare: --started as 2026-12-24T18:02:10Z (UTC)"; exit 2; }
    lab=$(api GET /labels | jq '[.[] | select(.name == "incident") | .id]') || exit 1
    [ "$lab" != "[]" ] || { echo "inc declare: ops/tracker has no label incident" >&2; exit 1; }
    body=$(printf '### Severity\n\n%s\n\n### Customer impact\n\n%s\n\n### Started (UTC)\n\n%s\n\n### Incident commander\n\n%s\n\n### Operations lead\n\n%s\n\n### Communications lead\n\n%s\n\n### Scribe\n\n%s\n' \
      "$sev" "$impact" "$started" "$ic" "${ops:-_No response_}" "${comms:-_No response_}" "${scribe:-_No response_}")
    case $title in INC:*) ;; *) title="INC: $title" ;; esac
    api POST /issues -d "$(jq -n --arg t "$title" --arg b "$body" --argjson l "$lab" '{title: $t, body: $b, labels: $l}')" |
      jq -er '"incident #\(.number) open: \(.title)\n\(.html_url)"' ;;
  show)
    i=${1:-$(current)}; need "$i"
    api GET "/issues/$i" | jq -r '"#\(.number) [\(.state)] \(.title)  labels: \([.labels[].name] | join(","))\n\(.body)\n"'
    api GET "/issues/$i/comments" | jq -r '.[] | "--- \(.user.login), \(.created_at):\n\(.body)\n"' ;;
  say)
    i=$(current); need "$i"
    api POST "/issues/$i/comments" -d "$(jq -n --arg b "$*" '{body: $b}')" | jq -r '"comment on #'"$i"' at \(.created_at)"' ;;
  tl)
    at=$(utc)
    if [ "${1:-}" = --at ]; then at=$2; shift 2
      [[ $at =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { echo "inc tl: --at as 2026-12-24T18:02:10Z (UTC)"; exit 2; }
    fi
    i=$(current); need "$i"
    api POST "/issues/$i/comments" -d "$(jq -n --arg b "$at $*" '{body: $b}')" | jq -r '"timeline on #'"$i"': '"$at"'"' ;;
  sev)
    [[ ${1:-} =~ ^SEV-[1-4]$ ]] || { echo "inc sev: SEV-1 … SEV-4 (the table in ops/tracker's README)"; exit 2; }
    i=$(current); need "$i"
    body=$(api GET "/issues/$i" | jq -r .body) || exit 1
    grep -q '^### Severity' <<<"$body" || { echo "inc sev: #$i has no ### Severity section"; exit 1; }
    new=$(jq -rn --arg b "$body" --arg s "$1" '$b | sub("### Severity\\s+(SEV-[1-4]|_No response_)"; "### Severity\n\n" + $s)')
    api PATCH "/issues/$i" -d "$(jq -n --arg b "$new" '{body: $b}')" | jq -r '"#\(.number) Severity: '"$1"'"' ;;
  page)
    who=${1:-}; shift; text="$*"
    [ -n "$who" ] && [ -n "$text" ] || { echo "usage: inc page WHO TEXT"; exit 2; }
    i=$(current)
    now=$(utc)
    # an Alertmanager webhook (version 4) with one firing alert, sent to the pager with ?to=WHO: the pager makes a
    # page for WHO and sends it to WHO's ntfy topic, escalating like any page if WHO doesn't acknowledge it
    out=$(curl -sS --max-time 20 --retry 3 -H 'Content-Type: application/json' -X POST "http://mon:9095/alertmanager?to=$who&source=you" \
      -d "$(jq -n --arg t "$text" --arg now "$now" --arg inc "${i:+#$i}" '{version: "4", status: "firing", receiver: "inc page",
            groupKey: ("inc-page " + $now), alerts: [{status: "firing", startsAt: $now,
            labels: {alertname: "IncidentPage", severity: "critical", service: "shop", incident: $inc, sent: $now},
            annotations: {summary: $t}}]}')") || { echo "inc page: no answer from the pager on mon" >&2; exit 1; }
    jq -er '"paged '"$who"': " + (.pages | join(", "))' <<<"$out" || { echo "inc page: the pager refused: $out" >&2; exit 1; } ;;
  ack)
    ids=$(curl -sS --max-time 20 --retry 3 http://mon:9095/api/pages | jq -r '.[] | select(.open and (.to | index("you"))) | .id') ||
      { echo "inc ack: no answer from the pager on mon" >&2; exit 1; }
    [ -n "$ids" ] || { echo "inc ack: no open page for you"; exit 0; }
    for id in $ids; do
      curl -sS --max-time 20 --retry 3 -X POST -H 'Content-Type: application/json' -d '{"by": "you", "note": "acknowledged with inc ack"}' \
        "http://mon:9095/api/pages/$id/ack" | jq -r '"acknowledged \(.id) (\(.alert))"'
    done ;;
  close)
    i=${1:-$(current)}; need "$i"
    api PATCH "/issues/$i" -d '{"state": "closed"}' | jq -r '"#\(.number) \(.state)"' ;;
  list)
    api GET "/issues?state=all&type=issues&labels=incident&limit=20" | jq -r '.[] | "#\(.number) [\(.state)] \(.title)"' ;;
  *)
    sed -n '3,14p' "$0"; exit 1 ;;
esac
SH
chmod 755 /usr/local/bin/inc

# What sam's bot runs here (configs/git.sh, rules sam-*): each prints what sam then posts in the ticket.
# inc-status: the BGP sessions on both edges, how each edge reaches the two ISPs' customers (BGP's best path and the
# route the router really forwards on), and what the customer probes measured over the last minute (Prometheus on mon)
cat > /usr/local/bin/inc-status <<'SH'
#!/bin/bash
for e in edge1 edge2; do
  ssh "$e" 'show bgp summary json' 2>/dev/null | jq -r --arg e "$e" '.ipv4Unicast.peers // {} | to_entries[] |
    "\($e): BGP to \(.value.desc // .key) (\(.key)): \(.value.state), \(.value.pfxRcd // 0) prefixes received"'
done
for e in edge1 edge2; do
  for d in 203.0.113.10 192.0.2.10; do
    p=$(ssh "$e" "show ip route $d json" 2>/dev/null | jq -r 'to_entries[0] | .key as $k | .value[] | select(.selected == true) |
      "\($k) \(.protocol) via \(.nexthops[0] | if .blackhole or .unreachable then "blackhole (dropped)" else (.ip // .interfaceName // "?") end)"' | head -n1)
    echo "$e: forwards to $d by ${p:-no route}"
  done
done
for c in cust1 cust2; do
  v=$(curl -s --max-time 20 --retry 3 --get --data-urlencode "query=avg_over_time(ops_probe_success{target=\"shop\",customer=\"$c\"}[1m])" \
      http://mon:9090/api/v1/query | jq -r '.data.result[0].value[1] // empty')
  if [ -n "$v" ]; then echo "$c: the shop answered $(awk -v v="$v" 'BEGIN{printf "%d", v*100+0.5}') % of probes in the last minute"
  else echo "$c: no probe data"; fi
done
SH
# inc-lastchange: the last changes to the routers on main of netops/network (times in UTC) and the last deploys
cat > /usr/local/bin/inc-lastchange <<'SH'
#!/bin/bash
git -C /root/network fetch -q origin 2>/dev/null
echo "Changes to routers/ on main, last 3 days (UTC):"
TZ=UTC git -C /root/network log origin/main --first-parent --since="3 days ago" --date=format-local:'%Y-%m-%dT%H:%M:%SZ' \
  --format='  %h %ad %an: %s' -- routers/
echo "Deploys (the deploy workflow's runs, newest first):"
curl -sS --max-time 20 --retry 3 -H "Authorization: token $(cat /root/.config/gitea/token)" "http://git:3000/api/v1/repos/netops/network/actions/runs?limit=5" |
  jq -r '.workflow_runs[]? | select(.path | test("deploy")) | "  run \(.id) \(.event): started \(.started_at // .created_at), \(.status) \(.conclusion // ""), commit \(.head_sha[0:7])"'
SH
# inc-drain EDGE drain|restore: sam runs ops/edge-drain.sh from his clone, then ops/edge-verify.sh
cat > /usr/local/bin/inc-drain <<'SH'
#!/bin/bash
e=${1:?}; a=${2:?}
case $a in drain) want=drained ;; restore) want=restored ;; *) exit 2 ;; esac
exec runuser -u sam -- bash -c 'cd ~/network && git pull -q --ff-only 2>/dev/null; export OPS_LOG=/var/log/pyite/sam-commands.jsonl OPS_BY=sam
  ops/edge-drain.sh "$0" "$1" && ops/edge-verify.sh "$0" "$2"' "$e" "$a" "$want"
SH
# inc-revert CHG-n: sam reverts the change's merge on a branch, opens a pull request, waits for jo's approval, merges,
# and waits for the deploy that the merge starts. Already reverted: says so and changes nothing.
cat > /usr/local/bin/inc-revert <<'SH'
#!/bin/bash
# inc-revert CHG-n [ISSUE]: revert the change's merge through the pipeline (pull request, jo's review, merge, deploy).
# With ISSUE (sam's bot): start it in the background and return at once, so the bots stay free for jo's review;
# the result goes to the incident ticket ISSUE as sam ("Rolled back: …" or "The rollback did not finish: …").
set -u
chg=${1:?usage: inc-revert CHG-n [ISSUE]}
n=${2:-}
A="sam:sam-lab-pw1"     # sam's test password (lab only)
if [ -n "$n" ] && [ -z "${INC_REVERT_BG:-}" ]; then
  INC_REVERT_BG=1 setsid sh -c "exec /usr/local/bin/inc-revert '$chg' '$n'" </dev/null >>/var/log/pyite/inc-revert.log 2>&1 &
  echo "Rolling back $chg through the pipeline: a revert pull request in netops/network, jo's review, the merge and the deploy. I'll report here when it's done."
  exit 0
fi
if [ -n "$n" ]; then
  out=$(INC_REVERT_BG= /usr/local/bin/inc-revert "$chg" 2>&1); rc=$?
  echo "$out"
  [ $rc = 0 ] && head="Rolled back" || head="The rollback did not finish"
  body=$(printf '%s: %s, %s.\n\n```text\n%s\n```\n' "$head" "$chg" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$out")
  curl -sS --max-time 20 --retry 3 -o /dev/null -u "$A" -H "Content-Type: application/json" -X POST \
    "http://git:3000/api/v1/repos/ops/tracker/issues/$n/comments" -d "$(jq -n --arg b "$body" '{body: $b}')"
  exit $rc
fi
API=http://git:3000/api/v1/repos/netops/network
api() { m=$1; p=$2; shift 2; curl -sS --max-time 20 --retry 3 -u "$A" -H "Content-Type: application/json" -X "$m" "$API$p" "$@"; }
cd /home/sam/network || exit 1
runuser -u sam -- git fetch -q origin
merge=$(runuser -u sam -- git log origin/main --merges --format=%H --grep="$chg" -n1)
[ -n "$merge" ] || { echo "no merge for $chg on main"; exit 1; }
if runuser -u sam -- git log origin/main --format=%s | grep -q "^Revert \"Merge pull request '$chg"; then
  echo "$chg is already reverted on main: nothing to do"; exit 0; fi
b=revert-$(tr 'A-Z' 'a-z' <<<"$chg")
runuser -u sam -- bash -c "git checkout -q -B $b origin/main && git revert --no-edit -m 1 $merge >/dev/null && git push -q -f origin $b" || exit 1
echo "revert of $chg ($(runuser -u sam -- git rev-parse --short $merge)) pushed to $b"
lab=$(api GET /labels | jq '[.[] | select(.name == "rollback") | .id]')   # the label that asks jo for her review
num=$(api POST /pulls -d "$(jq -n --arg t "Revert $chg (incident)" --arg h "$b" --argjson l "$lab" '{title: $t, head: $h, base: "main", body: "Rollback during the incident.", labels: $l}')" | jq -r '.number // empty')
[ -n "$num" ] || num=$(api GET "/pulls?state=open" | jq -r --arg h "$b" '.[] | select(.head.ref == $h) | .number' | head -n1)
api POST "/issues/$num/labels" -d "{\"labels\": $lab}" -o /dev/null
echo "pull request #$num opened; waiting for jo's approval"
for i in $(seq 60); do
  out=$(api POST "/pulls/$num/merge" -d '{"Do": "merge"}' -w '\n%{http_code}')
  [ "$(tail -n1 <<<"$out")" = 200 ] && break; sleep 3
done
[ "$(tail -n1 <<<"$out")" = 200 ] || { echo "not merged after 3 minutes: $(head -n -1 <<<"$out")"; exit 1; }
sha=$(api GET "/pulls/$num" | jq -r '.merge_commit_sha')
echo "merged #$num as ${sha:0:7}; waiting for the deploy"
for i in $(seq 90); do
  st=$(api GET "/actions/runs?limit=10" | jq -r --arg s "$sha" '[.workflow_runs[]? | select(.head_sha == $s)][0] | "\(.status) \(.conclusion // "")"')
  case $st in completed*) break ;; esac; sleep 2
done
echo "deploy: ${st:-not started}"
runuser -u sam -- git checkout -q main 2>/dev/null; runuser -u sam -- git pull -q --ff-only 2>/dev/null
[[ $st == "completed success" ]]
SH
chmod 755 /usr/local/bin/inc-status /usr/local/bin/inc-lastchange /usr/local/bin/inc-drain /usr/local/bin/inc-revert
# sol-lib: helpers for the reference solutions (source it): a progress line per step, bounded waits that fail
# with a message, and a check that the colleagues' bots run before waiting on one of them.
cat > /usr/local/lib/sol-lib.sh <<'SH'
# labctl stops a solution script after 120 s (#1673): every wait here shares one budget of 100 s per script
SOL_END=$((SECONDS + 100))
step() { echo "solution: $*"; }
left() { echo $((SOL_END - SECONDS)); }
waitfor() {   # waitfor "what" SECONDS COMMAND...: run COMMAND every 3 s until it succeeds; give up after SECONDS (or the budget)
  local what=$1 secs=$2; shift 2
  [ "$secs" -gt "$(left)" ] && secs=$(left)
  local end=$((SECONDS + secs))
  until "$@" >/dev/null 2>&1; do
    [ $SECONDS -ge $end ] && { echo "solution: gave up after ${secs} s waiting for $what"; exit 1; }
    sleep 3
  done
  echo "solution: $what: after $((secs - end + SECONDS)) s"
}
softwait() {  # softwait "what" SECONDS COMMAND...: as waitfor, but out of time it says so and returns 1 (the next task waits on)
  local what=$1 secs=$2; shift 2
  [ "$secs" -gt "$(left)" ] && secs=$(left)
  local end=$((SECONDS + secs))
  until "$@" >/dev/null 2>&1; do
    [ $SECONDS -ge $end ] && { echo "solution: $what still running after ${secs} s: the next task waits for it"; return 1; }
    sleep 3
  done
  echo "solution: $what: after $((secs - end + SECONDS)) s"
}
gitea() {     # you's Gitea token works: GET /api/v1/user answers 200; waits up to 30 s for ctl's setup, then stops
  local c end=$((SECONDS + 30))
  while :; do
    c=$(curl -s --max-time 10 --retry 2 -o /dev/null -w '%{http_code}' -H "Authorization: token $(cat /root/.config/gitea/token 2>/dev/null)" http://git:3000/api/v1/user)
    [ "$c" = 200 ] && return 0
    [ $SECONDS -ge $end ] && { echo "solution: you's Gitea token doesn't work (GET /api/v1/user: HTTP $c); see /var/log/ctl-setup.log"; exit 1; }
    sleep 3
  done
}
bots() {      # the bots on git are active (ssh's own notices kept out of the answer). On a slow machine git's sshd or
  # pyite-bots may still be starting when a solution runs (#1904): ask every 3 s, for up to 90 s of the script's budget
  local out secs=90 end; [ "$secs" -gt "$(left)" ] && secs=$(left); end=$((SECONDS + secs))
  until out=$(timeout 15 ssh -n -T -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR root@git 2>/dev/null)
        echo "$out" | grep -qx active; do
    [ $SECONDS -ge $end ] && { echo "solution: pyite-bots is not running on git after ${secs} s: ${out:-no answer} (journalctl -u pyite-bots there)"; exit 1; }
    sleep 3
  done
}
SH
mkdir -p /var/log/pyite && touch /var/log/pyite/sam-commands.jsonl && chown sam:sam /var/log/pyite/sam-commands.jsonl

# inc-replay: the incident's first minutes, played once when the lab starts, as you would have run them (the drill,
# inc-drill, teaches each step). It waits for today's deploy window to break the shop for isp1's customers, declares
# the incident SEV-2 from what the probes measured, acknowledges the page, asks sam to drain edge1, records the
# mitigation and tells the status page and priya. Every comment is a real one, at the time it happened. When it is
# done it writes /var/lib/pyite/replay.json (its time and its last comment's id): your work starts after that.
# Its log: /var/log/pyite/replay.log.
cat > /usr/local/sbin/inc-replay <<'SH'
#!/bin/bash
R=/var/lib/pyite/replay.json
[ -s $R ] && exit 0
mkdir -p /var/lib/pyite
say() { echo "$(date -u +%H:%M:%S) replay: $*"; }
until_ok() {   # until_ok SECONDS COMMAND...: every 3 s until it succeeds; 1 when SECONDS run out
  local end=$((SECONDS + $1)); shift
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $end ] && return 1; sleep 3; done
}
tokok() { [ "$(curl -s --max-time 10 -o /dev/null -w '%{http_code}' -H "Authorization: token $(cat /root/.config/gitea/token 2>/dev/null)" http://git:3000/api/v1/user)" = 200 ]; }
botsok() { timeout 15 ssh -n -T -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new -o LogLevel=ERROR root@git 2>/dev/null | grep -qx active; }
first_fail() {
  local end; end=$(date +%s)
  curl -s --max-time 20 --retry 3 --get --data-urlencode 'query=ops_probe_success{target="shop",customer="cust1"}' --data-urlencode "start=$((end-3600))" \
    --data-urlencode "end=$end" --data-urlencode step=5 http://mon:9090/api/v1/query_range |
    jq -r '.data.result[0].values as $v | [range(1; $v | length) | select($v[.][1] == "0" and ([$v[:.][] | .[1]] | index("1")) != null) | $v[.][0]][0] // empty'
}
ff() { [ -n "$(first_fail)" ]; }
ackall() { for id in $(curl -s --max-time 20 --retry 3 http://mon:9095/api/pages | jq -r '.[] | select(.acked_at == null and .resolved_at == null) | .id'); do
  curl -s --max-time 20 --retry 3 -X POST -H 'Content-Type: application/json' -d '{"by": "you", "note": "on it: declaring an incident"}' http://mon:9095/api/pages/$id/ack >/dev/null; done; }
say "waiting for Gitea, the bots and the deploy window"
until_ok 900 tokok || { say "FAILED: no Gitea token"; exit 1; }
until_ok 300 botsok || { say "FAILED: the bots don't run"; exit 1; }
until_ok 900 ff || { say "FAILED: cust1's probe never failed"; exit 1; }
first=$(first_fail); started=$(date -u -d "@${first%.*}" +%Y-%m-%dT%H:%M:%SZ)
say "cust1 first failed at $started: declaring"
inc list | grep -q '\[open\]' || inc declare --sev SEV-2 --started "$started" --commander you --ops-lead sam --comms-lead you --scribe you \
  --impact "Customers behind isp1 can't load the shop: cust1's probe gets no answer from web1 or web2 since $started. Customers behind isp2 are fine (cust2's probe answers)." \
  "the shop doesn't load for isp1's customers" || exit 1
inc tl --at "$started" "cust1's probe gets no answer from the shop (first failed probe, Prometheus)"
sleep 15; ackall
inc tl "incident declared SEV-2 (one customer probe fails), you commander, sam operations lead; page acknowledged"
until_ok 60 sh -c "inc show | grep -q 'operations lead on this one'"
inc say '/sam drain edge1'
until_ok 240 sh -c "inc show | grep -qE '^(Done|That did not work): drain edge1'" || { say "FAILED: no answer from sam to the drain"; exit 1; }
n=$(inc list | awk '/\[open\]/{print substr($1,2); exit}')
T=$(cat /root/.config/gitea/token); API=http://git:3000/api/v1/repos/ops/tracker
at=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" "$API/issues/$n/comments?limit=200" |
  jq -r '[.[] | select(.user.login == "sam" and (.body | test("^Done: drain")))][0].created_at' | sed 's/+00:00/Z/')
inc tl --at "$at" "mitigated: sam drained edge1, all traffic through edge2; cust1's probe answers again. Cause not known yet."
until_ok 60 sh -c "inc show | grep -q '^/status investigating: The shop is down'"
inc say "/status investigating: Correction: the shop is not down for everyone. Some customers, depending on their Internet provider, cannot load it; others can. We are working on it. Next update in 30 minutes."
sleep 4
inc say "/status monitoring: The shop loads again for every customer. We are watching it closely while we find the cause. Next update in 30 minutes."
inc say "$(printf 'Update for @priya\nImpact: customers whose Internet provider is isp1 could not load the shop from %s until the mitigation; customers on isp2 were not affected.\nDoing: all traffic now goes through our second Internet connection, and every customer loads the shop again. We are still looking for the cause.\nNext update: in 30 minutes, or sooner if anything changes.' "$started")"
for i in 1 2 3 4 5 6 7 8 9 10; do ackall; sleep 3; done
last=$(curl -s --max-time 20 --retry 3 -H "Authorization: token $T" "$API/issues/$n/comments?limit=200" | jq '[.[].id] | max')
echo "{\"done\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\", \"incident\": $n, \"last\": $last}" > $R.tmp && mv $R.tmp $R
say "done: the incident is yours (#$n, comments after $last)"
SH
chmod 755 /usr/local/sbin/inc-replay

# Once Gitea is up: a token for ctl in Git's credential store, then the clone.
(
  for i in $(seq 240); do curl -sf --max-time 20 --retry 3 http://git:3000/api/healthz >/dev/null && break; sleep 1; done
  mkdir -p /root/.config/gitea && chmod 700 /root/.config/gitea
  # you's token, once git.sh has made the account (up to 10 minutes on a slow machine). Each try has its own token
  # name, so a try whose answer was lost doesn't block the next; the token counts only when GET /user accepts it.
  : > /root/.config/gitea/token
  for i in $(seq 200); do
    tok=$(curl -sS --max-time 20 --retry 3 -u you:you-lab-pw1 -H "Content-Type: application/json" -X POST \
      http://git:3000/api/v1/users/you/tokens -d '{"name": "ctl-'"$i"'", "scopes": ["write:repository", "write:issue", "read:user", "read:organization"]}' \
      | jq -r '.sha1 // empty' 2>/dev/null)
    if [ -n "$tok" ] && [ "$(curl -s --max-time 20 --retry 3 -o /dev/null -w '%{http_code}' -H "Authorization: token $tok" http://git:3000/api/v1/user)" = 200 ]; then
      echo "$tok" > /root/.config/gitea/token; echo "ctl-setup: Gitea token for you works (try $i)"; break
    fi
    sleep 3
  done
  [ -s /root/.config/gitea/token ] || echo "ctl-setup: FAILED: no working Gitea token for you after 10 minutes"
  chmod 600 /root/.config/gitea/token
  git config --global credential.helper store
  printf 'http://you:%s@git:3000\n' "$(cat /root/.config/gitea/token)" > /root/.git-credentials
  chmod 600 /root/.git-credentials
  for i in $(seq 90); do   # until git.sh has pushed the team's history
    [ -n "$(git ls-remote http://git:3000/netops/network.git refs/heads/main 2>/dev/null)" ] && break; sleep 2
  done
  git clone -q http://git:3000/netops/network.git /root/network
  runuser -u sam -- git clone -q http://git:3000/netops/network.git /home/sam/network
  setsid sh -c 'exec /usr/local/sbin/inc-replay >>/var/log/pyite/replay.log 2>&1' </dev/null >/dev/null 2>&1 &
) >/var/log/ctl-setup.log 2>&1 &
