#!/bin/bash
# Task 1 (the same on fw1 and fw2): the appliance as a Network Firewall-style engine. First the stateful engine,
# Suricata in IPS mode, reading netfilter queue 0, with an empty stateful rule group for now. Then the stateless
# rule group: nftables rules in priority order for what arrives from the transit gateway, ending in the
# hand-off to queue 0. No bypass on the queue: with Suricata stopped, the inspected traffic stops (fail closed).
mkdir -p /etc/nfw /var/log/suricata
[ -f /etc/nfw/stateful.rules ] || : > /etc/nfw/stateful.rules
if ! pgrep -x Suricata-Main >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -c /etc/suricata/suricata.yaml -q 0 -S /etc/nfw/stateful.rules -l /var/log/suricata \
    --pidfile /var/run/suricata.pid -D
fi
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
cat > /etc/nfw/stateless.nft <<'NFT'
table inet nfw
delete table inet nfw
table inet nfw {
  chain forward {
    type filter hook forward priority filter - 10; policy accept;
    iifname "eth1" oifname "eth1" jump stateless comment "from the transit gateway and back to it: the inspection VPC's path"
  }
  chain stateless {
    meta l4proto icmp counter accept comment "priority 10, pass: ICMP, not sent to the stateful engine"
    ip saddr 10.40.0.0/16 ip daddr 10.30.0.0/16 tcp dport 80 counter drop comment "priority 20, drop: vpc-app to the web tier's port 80"
    counter queue num 0 comment "default action: forward to the stateful engine (Suricata, queue 0)"
  }
}
NFT
nft -f /etc/nfw/stateless.nft
