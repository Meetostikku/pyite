# Task 1: drain edge2 by hand from ctl, watch the paths move, then restore it. The commands go through an
# interactive bash, as typed in ctl's terminal, so the command log (/var/log/pyite/commands.jsonl) records them.
# Safe to run twice: a second drain and restore end where the first did.
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
best() { ssh -n edge1 'show bgp ipv4 unicast 192.0.2.0/24 json' | jq -r '[.paths[]? | select(.bestpath.overall) | .nexthops[0].ip][0] // empty'; }
dflt() { ssh -n core2 'show ip route 0.0.0.0/0 json' | jq -r '[."0.0.0.0/0"[]? | select(.selected) | .nexthops[] | select(.active) | .ip][0] // empty'; }
waitfor() { for i in $(seq 60); do [ "$("$1")" = "$2" ] && return 0; sleep 2; done; echo "solution: timed out after ~120s waiting for $1 to be $2 (it is $("$1"))" >&2; return 1; }
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/5, waiting for edge2's SSH"
wait_for 120 2 "edge2's SSH" "ssh -o ConnectTimeout=3 edge2 'show version' >/dev/null 2>&1" || exit 1
# (its exit code is the last typed command's: the waits after it decide)
# the session's rcfile (not typed, not logged) makes each ssh leave stdin alone: without -n it would read the typed lines after it
type1() { bash --rcfile <(printf '%s\n' '. /etc/bash.bashrc' '[ -f ~/.bashrc ] && . ~/.bashrc' 'alias ssh="ssh -n"') -i >/dev/null 2>&1 || true; }
echo "solution: step 2/5, BGP graceful shutdown on edge2; waiting for edge1's best path through isp1"
type1 <<'TYPED'
ssh edge2 'configure terminal
router bgp 64500
 bgp graceful-shutdown'
TYPED
waitfor best 100.64.1.0 || exit 1
echo "solution: step 3/5, OSPF max-metric on edge2; waiting for core2's default through core1"
type1 <<'TYPED'
ssh edge2 'configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
TYPED
waitfor dflt 10.0.0.4 || exit 1
echo "solution: step 4/5, edge2 restored (no max-metric, no graceful shutdown)"
type1 <<'TYPED'
ssh edge2 'configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'
ssh edge2 'configure terminal
router bgp 64500
 no bgp graceful-shutdown'
TYPED
echo "solution: step 5/5, waiting for the paths back through edge2"
waitfor best 10.255.0.2 || exit 1
waitfor dflt 10.0.0.2 || exit 1
} </dev/null
