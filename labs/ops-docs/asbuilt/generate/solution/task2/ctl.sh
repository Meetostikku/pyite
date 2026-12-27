# Task 2: the IP plan, written again from NetBox now, and compared with each router's own addresses
set -eu
echo "solution: Task 2, the IP plan against the routers"
cd /root/docs && docs-generate -o site >/dev/null
rows=$(for r in edge1 edge2 core1 core2; do
  ssh -n $r ip -j addr show | jq -r --arg r $r '.[] | select(.ifname != "eth0") | .ifname as $i | .addr_info[] | select(.family == "inet" and (.local | startswith("127.") | not)) | "| \(.local)/\(.prefixlen) | \($r) | \($i) |"'
done)
missing=$(echo "$rows" | while read -r row; do grep -qF "$row" site/ip-plan.md || echo "$row"; done)
[ -z "$missing" ] || { echo "solution: not in site/ip-plan.md: $missing" >&2; exit 1; }
