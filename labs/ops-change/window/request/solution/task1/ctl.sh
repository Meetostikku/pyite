# Task 1: open CHG-1001 from the change request form's fields, with the blast radius read from NetBox
set -euo pipefail
echo "solution: chg-window-request task1: Task 1: open CHG-1001 from the change request form's fields, with the blast radius read from NetBox"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
. /etc/copperleaf/env; echo "solution: waiting for NetBox's data (nb-wait, at most 300 s)"; nb-wait || echo "solution: NetBox has no data yet; the request below does not need it"
curl -sS --max-time 20 --retry 3 -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/services/?limit=50" | jq -r '.results[]
  | select([.custom_fields.depends_on[]?.name] | index("core2"))
  | "\(.name) on \(.parent.name): depends on \([.custom_fields.depends_on[].name] | join(", "))"' ||
  echo "solution: couldn't read NetBox's services; the request below does not need them"
D=/root/changes/CHG-1001; mkdir -p $D
[ -s $D/request.md ] || cat > $D/request.md <<'EOF'
### Why

The edge2-core2 optic (edge2 eth3, core2 eth2) has flapped twice; facilities pull it tomorrow. The spare pair edge2 eth5 - core2 eth5 is cabled. If we don't move the link first, core2 loses its direct uplink when the optic goes.

### What changes

core2: 10.0.0.3/31 and its OSPF settings move from eth2 to eth5. edge2: 10.0.0.2/31 and its OSPF settings move from eth3 to eth5. routers/core2.conf and routers/edge2.conf in netops/network, deployed by the pipeline.

### Risk

medium

### Blast radius

shop (web1 and web2, owner priya, operator sam): both services list core2 and edge2 in depends_on. web2 sits behind core2 alone; cust2's traffic to web1 crosses edge2 and core2.

### Window

today, one hour, outside the shop's busy hours (to agree with priya)

### Plan

1. chg-check pre CHG-1001; /go only if it is clean
2. Drain core2 (ssh core2: router ospf, max-metric router-lsa administrative); wait until edge2 reaches web1's LAN through edge1
3. Pull request: the two addresses and their OSPF lines to eth5; merge; the pipeline deploys edge2 and core2
4. Wait for core2's OSPF adjacency to edge2 on eth5 (Full)
5. Undrain core2 (no max-metric router-lsa administrative)
6. chg-check post CHG-1001; NetBox: the two addresses on eth5

### Pre-check

chg-check pre: every OSPF adjacency Full, every BGP session Established, probe loss 0 % from cust1 and cust2.

### Rollback trigger

Roll back if the shop looks unhealthy.

### Rollback plan

Revert the pull request's merge commit through the pipeline (the old optic is still in until facilities pull it), then undrain core2.

### Post-check

chg-check post: no difference from the pre-check except the edge2-core2 adjacency's interfaces (edge2 eth3 to eth5, core2 eth2 to eth5).

### Communication

priya before the window, at go and at the end; the shop team's channel if it rolls back.
EOF
n=$(num CHG-1001)
[ -n "$n" ] || chg open "CHG-1001 core2: uplink to edge2 on the new port" $D/request.md change
i=$(api GET "/issues?state=all&type=issues&limit=50" | jq -c '[.[] | select(.title | startswith("CHG-1001"))][0] // empty')
[ -n "$i" ] || { echo "solution: no CHG-1001 in ops/tracker"; exit 1; }
jq -e '.state == "open" and ([.labels[].name] | index("change") != null)
  and ((.body // "") | split("### Blast radius")[1] // "" | split("###")[0] | test("shop"; "i"))' <<<"$i" >/dev/null || {
  echo "solution: CHG-1001 isn't open with the label change and a blast radius that names the shop:"
  jq -r '"#\(.number) [\(.state)] {\([.labels[].name] | join(", "))}"' <<<"$i"; exit 1; }
