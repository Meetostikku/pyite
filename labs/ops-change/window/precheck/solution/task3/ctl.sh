# Task 3: the cause (a shutdown typed during OPS-311 that Git never had), its own ticket, the reviewed configuration restored
set -euo pipefail
echo "solution: chg-window-precheck task3: Task 3: the cause (a shutdown typed during OPS-311 that Git never had), its own ticket, the reviewed"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
said() { local r; r=$(api GET "/issues/$1/comments?limit=50") || exit 1; jq -e --arg re "$2" 'any(.[]; .user.login == "you" and (.body | test($re)))' <<<"$r" >/dev/null; }
n=$(num CHG-1001); [ -n "$n" ] || { echo "solution: no CHG-1001 in ops/tracker"; exit 1; }
cd /root/network && git pull -q
ssh -n edge2 'show running-config' | grep 100.64.2.0 || true
grep 100.64.2.0 routers/edge2.conf || true
t=$(num OPS-312)
if [ -z "$t" ]; then
  cat > /tmp/ops-312.md <<'EOF'
Found by CHG-1001's pre-check: edge2's BGP session to isp2 (100.64.2.0) is Idle (Admin). edge2's running configuration has "neighbor 100.64.2.0 shutdown", which routers/edge2.conf in netops/network does not. It was shut for isp2's optic swap (OPS-311) and not reopened when isp2 finished. Since then isp2 reaches the shop only through isp1, and cust2 loses probes.

Fix: restore the reviewed configuration on edge2 (no neighbor 100.64.2.0 shutdown), so it matches Git again. Check: chg-check show, edge2's session Established and cust2's loss at 0 %.
EOF
  t=$(chg open "OPS-312 edge2: BGP session to isp2 left shut after OPS-311" /tmp/ops-312.md ticket | sed -n 's/^#\([0-9]*\).*/\1/p')
fi
[ -n "$t" ] || { echo "solution: no OPS-312 ticket in ops/tracker"; exit 1; }
c=$(ssh -n edge2 'show running-config')
if grep -q '^ neighbor 100.64.2.0 shutdown$' <<<"$c"; then
  ssh -n edge2 'configure terminal
router bgp 64500
 no neighbor 100.64.2.0 shutdown
end'
fi
for i in $(seq 40); do
  [ "$(ssh -n edge2 'show bgp summary json' | jq -r '.ipv4Unicast.peers["100.64.2.0"].state')" = Established ] && break; sleep 2
done
s=$(ssh -n edge2 'show bgp summary json' | jq -r '.ipv4Unicast.peers["100.64.2.0"].state // empty')
[ "$s" = Established ] || { echo "solution: edge2's session to isp2 (100.64.2.0) is ${s:-missing}, not Established, after 80 s"; exit 1; }
ts=$(api GET /issues/$t | jq -r .state)
if [ "$ts" = open ]; then
  chg comment $t "Restored: no neighbor 100.64.2.0 shutdown on edge2. Session Established; edge2 matches routers/edge2.conf again."
  chg close $t
fi
r=$(api GET "/issues?state=all&type=issues&labels=ticket&limit=50")
jq -e 'any(.[]; .user.login == "you" and ((.title + " " + (.body // "")) | test("edge2")))' <<<"$r" >/dev/null ||
  { echo "solution: no ticket of yours about edge2 in ops/tracker"; exit 1; }
