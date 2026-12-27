#!/bin/sh
# cust1 and cust2: "the customers". cust1 sits on isp1's customer LAN, cust2 on isp2's. Each runs ops-probe, which
# asks both shop servers for /healthz every second, as a customer's browser would, logs one JSON line per probe
# (/var/log/ops-probe.jsonl) and serves the results to mon's Prometheus on the ops LAN (port 9115).
h=$(hostname)
case $h in
  cust1) m=41; a=203.0.113.10/24; gw=203.0.113.1 ;;
  *)     m=42; a=192.0.2.10/24;   gw=192.0.2.1 ;;
esac
ip addr add 192.168.0.$m/24 dev eth1 2>/dev/null    # ops LAN: Prometheus scrapes it; no route through it
ip link set eth1 mtu 1500 up
ip addr add $a dev eth2 2>/dev/null
ip link set eth2 up
ip route replace default via $gw dev eth2
mkdir -p /etc/ops-probe
cat > /etc/ops-probe/probe.yaml <<YML
interval: 1
timeout: 0.8
listen: 0.0.0.0:9115
log: /var/log/ops-probe.jsonl
labels: {customer: $h}
targets: {web1: "http://198.51.100.10/healthz", web2: "http://198.51.100.74/healthz"}
any: {shop: [web1, web2]}
YML
pgrep -f 'ops-probe --config' >/dev/null || setsid sh -c 'exec ops-probe --config /etc/ops-probe/probe.yaml >>/var/log/ops-probe.log 2>&1' &
true
