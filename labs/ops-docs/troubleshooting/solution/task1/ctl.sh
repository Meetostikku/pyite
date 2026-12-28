# Ticket 1 (after core2.sh): wait for LLDP on core2's links, then discovery
set -eu
# NetBox and Copperleaf's data in it first (nb-wait, up to 300 s): on a busy machine NetBox has taken minutes (#1962)
echo "solution: waiting for NetBox and Copperleaf's data in it (nb-wait, at most 300 s)"
nb-wait 300 || { echo "solution: NetBox has no Copperleaf data after 300 s"; exit 1; }
echo "solution: NetBox has Copperleaf's data"
echo "solution: Ticket 1, step 3/3, wait 35 s (lldpd sends every 30 s), then discovery"
sleep 35
mkdir -p /root/docs && cd /root/docs
docs-collect -o discovery.json >/dev/null || true    # it exits 1 when a source had errors; the links are what matter here
jq -e '[.links[] | select((.a[0] == "core2" or .b[0] == "core2") and (.seen_by | index("lldp")))] | length >= 2' discovery.json >/dev/null
