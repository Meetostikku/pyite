# Task 2: correct the list the session really uses (ISP-OUT), drop any TO-ISP2 a stale step made, send the routes again
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/3, waiting for edge2's SSH"
wait_for 90 2 "edge2's SSH" "ssh -n -o ConnectTimeout=3 edge2 'show version' >/dev/null 2>&1" || exit 1
echo "solution: step 2/3, ISP-OUT seq 10 permits our /24, no TO-ISP2"
ssh -n edge2 'show running-config' | grep 'prefix-list' || true   # only shows the lists before the change
ssh -n edge2 'configure terminal
ip prefix-list ISP-OUT seq 10 permit 198.51.100.0/24'
if ssh -n edge2 'show running-config' | grep -q 'prefix-list TO-ISP2'; then
  ssh -n edge2 'configure terminal
no ip prefix-list TO-ISP2'
fi
echo "solution: step 3/3, sending the routes to isp2 again"
ssh -n edge2 'clear bgp ipv4 unicast 100.64.2.0 soft out'
ssh -n edge2 'show ip prefix-list ISP-OUT'
ssh -n edge2 'show bgp ipv4 unicast neighbors 100.64.2.0 advertised-routes'
} </dev/null
