# Ticket 1: the shop's group on the status page shows what customers get. Move the two checks that start on mon
# (inside the network) to a group of their own (Gatus needs at least one endpoint it checks itself), and declare
# the customers' view, which status-feed already pushes from cust1's and cust2's probes. Safe to run twice.
echo "solution: ticket 1: start"
f=/etc/gatus/config.yaml
sed -i 's/name: web1, group: shop,/name: web1, group: servers,/; s/name: web2, group: shop,/name: web2, group: servers,/' $f
grep -q '^external-endpoints:' $f || cat >> $f <<'YML'
external-endpoints:
  - {name: "customers on isp1", group: shop, token: "lab-only-status-feed-1"}
  - {name: "customers on isp2", group: shop, token: "lab-only-status-feed-2"}
YML
sleep 25
echo "solution: ticket 1: done"
