# Task 1: drain edge2 by hand and restore it, the way runbooks/edge-drain.md says, typed in an interactive bash on
# ctl so the command log (/var/log/pyite/commands.jsonl) records each command as it would yours
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
# best_is IP: edge1's best path to isp2's customers (192.0.2.0/24) has next hop IP (what the typed loops wait for)
best_is() { ssh -n -o ConnectTimeout=5 edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' | jq -e --arg h "$1" '[.paths[]? | select(.bestpath.overall) | .nexthops[0].ip][0] == $h' >/dev/null 2>&1; }
echo "solution: step 1/3, waiting for ctl's Gitea token and the clone in /root/network"
wait_for 180 1 "ctl's Gitea token and the clone in /root/network" '[ -s /root/.config/gitea/token ] && [ -d /root/network/.git ]' || exit 1
# typed: run the commands on stdin in an interactive bash (its prompt hook logs each one), as root in /root
# (its exit code is the last typed command's: the solution's own checks after it decide)
# the session's rcfile (not typed, not logged) makes each ssh leave stdin alone: without -n it would read the typed lines after it
typed() { (cd /root && HOME=/root bash --rcfile <(printf '%s\n' '. /etc/bash.bashrc' '[ -f ~/.bashrc ] && . ~/.bashrc' 'alias ssh="ssh -n"') -i >/dev/null 2>&1) || true; }
echo "solution: step 2/3, the drain of edge2, typed"
typed <<'TYPED'
ssh edge2 'show bgp summary'
ssh edge2 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' | jq -e '.paths[] | select(.bestpath.overall) | .nexthops[0].ip == "100.64.1.0"' >/dev/null && break; sleep 2; done
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'
ssh edge2 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
sleep 5
ssh core2 'show ip route 0.0.0.0/0'
TYPED
wait_for 30 2 "edge1's best path to 192.0.2.0/24 through isp1 (100.64.1.0)" 'best_is 100.64.1.0' || exit 1
sleep 10   # the maintenance window
echo "solution: step 3/3, the restore of edge2, typed"
typed <<'TYPED'
ssh edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
sleep 5
ssh core2 'show ip route 0.0.0.0/0'
ssh edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
for i in $(seq 30); do ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' | jq -e '.paths[] | select(.bestpath.overall) | .nexthops[0].ip == "10.255.0.2"' >/dev/null && break; sleep 2; done
ssh edge1 'show bgp ipv4 unicast 192.0.2.0/24'
TYPED
wait_for 30 2 "edge1's best path to 192.0.2.0/24 through edge2 (10.255.0.2)" 'best_is 10.255.0.2' || exit 1
} </dev/null
