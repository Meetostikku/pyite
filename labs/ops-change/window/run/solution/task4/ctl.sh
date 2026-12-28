# Task 4: the two addresses on eth5 in NetBox, then CHG-1001 closed as done, with priya told
set -euo pipefail
echo "solution: chg-window-run task4: Task 4: the two addresses on eth5 in NetBox, then CHG-1001 closed as done, with priya told"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
has() { local r; r=$(api GET "/issues/$1") || exit 1; jq -e --arg l "$2" '[.labels[].name] | index($l) != null' <<<"$r" >/dev/null; }
said() { local r; r=$(api GET "/issues/$1/comments?limit=50") || exit 1; jq -e --arg re "$2" 'any(.[]; .user.login == "you" and (.body | test($re)))' <<<"$r" >/dev/null; }
drained() { local c; c=$(ssh -n core2 "show running-config") || exit 1; grep -q "^ max-metric router-lsa administrative$" <<<"$c"; }
# hop: edge2's next-hop interface for web1's LAN
hop() { ssh -n edge2 "show ip route 198.51.100.0/26 json" | jq -r '[."198.51.100.0/26"[]? | select(.selected) | .nexthops[] | select(.active) | .interfaceName] | join(",")'; }
n=$(num CHG-1001); D=/root/changes/CHG-1001; mkdir -p $D
[ -n "$n" ] || { echo "solution: no CHG-1001 in ops/tracker"; exit 1; }
st=$(api GET /issues/$n | jq -r .state)
. /etc/copperleaf/env; echo "solution: waiting for NetBox's data (nb-wait, at most 300 s)"; nb-wait || { echo "solution: NetBox has no data after 300 s"; exit 1; }; H="Authorization: Bearer $NETBOX_TOKEN"
# nb METHOD PATH [CURL-ARGS]: NetBox's reply; when NetBox refuses (HTTP 400 or more), the reply on stderr and return 1
nb() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "$H" -H "Content-Type: application/json" -X "$m" "$NETBOX_URL$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: NetBox $m $p: HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
for m in core2:10.0.0.3/31 edge2:10.0.0.2/31; do
  d=${m%%:*}; a=${m#*:}
  ip=$(nb GET "/api/ipam/ip-addresses/?address=$a" | jq -r '.results[0].id // empty')
  if=$(nb GET "/api/dcim/interfaces/?device=$d&name=eth5" | jq -r '.results[0].id // empty')
  [ -n "$ip" ] && [ -n "$if" ] || { echo "solution: NetBox has no address $a or no interface eth5 on $d"; exit 1; }
  nb PATCH "/api/ipam/ip-addresses/$ip/" \
    -d "{\"assigned_object_type\": \"dcim.interface\", \"assigned_object_id\": $if}" \
    | jq -r '"\(.address) on \(.assigned_object.device.name) \(.assigned_object.name)"'
done
if [ "$st" = open ]; then
  said $n '^Done\.' || chg comment $n "Done. The edge2-core2 link runs on eth5 at both ends; core2 drained for the move and restored; the post-check differs from the pre-check only by the link's interfaces and the routes over it (post.json attached). Probe loss stayed under the trigger. NetBox updated. Follow-up for facilities: pull the optic in edge2 eth3 / core2 eth2, then remove that cable in NetBox. priya: the window is closed."
  has $n chg:in-progress && chg label $n rm chg:in-progress
  has $n chg:done || chg label $n add chg:done
  chg close $n
fi
for m in core2:10.0.0.3/31 edge2:10.0.0.2/31; do
  nb GET "/api/ipam/ip-addresses/?address=${m#*:}" | jq -e --arg d "${m%%:*}" '.results[0].assigned_object | .device.name == $d and .name == "eth5"' >/dev/null ||
    { echo "solution: NetBox doesn't have ${m#*:} on ${m%%:*} eth5"; exit 1; }
done
api GET /issues/$n | jq -e '.state == "closed" and ([.labels[].name] | index("chg:done") != null and index("chg:in-progress") == null)' >/dev/null ||
  { echo "solution: CHG-1001 (#$n) isn't closed with chg:done and without chg:in-progress"; exit 1; }
