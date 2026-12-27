# Task 3: note on priya's ticket (ops/tracker #1) what was found and done (once)
# (the script arrives on standard input: braces make bash read all of it before any command can read stdin)
set -eu
{
# wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; [ "$SECONDS" -lt 400 ] || { echo "solution: stopped after ${SECONDS}s (the solution's time budget; labctl allows 600 s) waiting for $3" >&2; return 1; }; sleep "$2"; done; echo "solution: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
echo "solution: step 1/2, waiting for ctl's Gitea token"
wait_for 120 1 "ctl's Gitea token (/root/.config/gitea/token)" '[ -s /root/.config/gitea/token ]' || exit 1
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker/issues/1/comments
echo "solution: step 2/2, the note on ops/tracker #1"
if ! curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" "$U" | jq -e '[.[] | select(.user.login == "you")] | length >= 1' >/dev/null 2>&1; then
  r=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$U" -w '\n%{http_code}' -d "$(jq -n --arg b \
'Followed runbooks/isp-prefix-missing.md. Cause: edge2'"'"'s outbound prefix list ISP-OUT permitted 198.51.100.0/25 instead of our /24, so edge2 sent isp2 nothing. Fixed: ISP-OUT seq 10 permit 198.51.100.0/24, then clear bgp ipv4 unicast 100.64.2.0 soft out. isp2'"'"'s best path is direct from edge2 (100.64.2.1) again; cust2 reaches web2 through edge2.

The runbook is stale at step 3: it names TO-ISP2, renamed ISP-OUT in CHG-0412; step 4 as written would create an unused list. Fixing the runbook next.' '{body: $b}')")
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "solution: POST $U refused (HTTP $code): $r" >&2; exit 1; }
  jq -r '"comment \(.id) on ops/tracker #1"' <<<"$r"
fi
} </dev/null
