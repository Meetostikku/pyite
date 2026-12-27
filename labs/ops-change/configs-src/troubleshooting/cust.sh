#!/bin/sh
# cust1, cust2: "the customers". cust1 sits behind isp1, cust2 behind isp2. Each runs ops-probe: every second an HTTP
# GET of /healthz on web1 and web2, and "shop" = either answered in that round. ops-probe serves the results as
# Prometheus metrics on :9115 (on the ops LAN, eth1, which is only for reading them: no route goes that way) and
# writes one JSON line per probe to /var/log/ops-probe.jsonl. The change window's trigger reads them.
h=$(hostname)
case $h in
  cust1) m=41; a=203.0.113.10/24; gw=203.0.113.1 ;;
  *)     m=42; a=192.0.2.10/24; gw=192.0.2.1 ;;
esac
ip addr add 192.168.0.$m/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip addr add $a dev eth2 2>/dev/null
ip link set eth2 up
while ip route del default 2>/dev/null; do :; done
ip route add default via $gw
mkdir -p /etc/ops-probe
cat > /etc/ops-probe/probe.yaml <<YAML
interval: 1
timeout: 0.8
listen: 0.0.0.0:9115
log: /var/log/ops-probe.jsonl
labels: {customer: $h}
targets:
  web1: "http://198.51.100.10/healthz"
  web2: "http://198.51.100.74/healthz"
any:
  shop: [web1, web2]
YAML
ops-probe --config /etc/ops-probe/probe.yaml --check >/dev/null 2>&1 || echo "ops-probe: the config does not check" >&2
nohup ops-probe --config /etc/ops-probe/probe.yaml >>/var/log/ops-probe.log 2>&1 &
true
