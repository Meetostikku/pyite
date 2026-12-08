# Task 3: one transaction, two daemons: lo1 (zebra) and a static route to r2's loopback (staticd)
cat > /root/intent/lo1.json <<'JSON'
{"frr-interface:interface": [{"name": "lo1", "description": "api-managed",
  "frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.20.1", "prefix-length": 32}], "enabled": true}}]}
JSON
cat > /root/intent/route.json <<'JSON'
{"frr-routing:routing": {"control-plane-protocols": {"control-plane-protocol": [
  {"type": "frr-staticd:staticd", "name": "staticd", "vrf": "default",
   "frr-staticd:staticd": {"route-list": [
     {"prefix": "10.255.0.2/32", "src-prefix": "::/0", "afi-safi": "frr-routing:ipv4-unicast",
      "path-list": [{"table-id": 0, "distance": 1, "frr-nexthops": {"nexthop": [
        {"nh-type": "ip4", "vrf": "default", "gateway": "10.0.1.1", "interface": "(null)"}]}}]}]}}]}}}
JSON
frr-api set merge '/frr-interface:lib/interface[name="lo1"]' @/root/intent/lo1.json \
            merge '/frr-routing:routing' @/root/intent/route.json
