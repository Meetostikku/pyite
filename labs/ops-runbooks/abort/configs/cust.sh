#!/bin/bash
# cust1 and cust2: a customer of each ISP (cust1 behind isp1, cust2 behind isp2). Each runs ops-probe, which asks
# both web servers' /healthz every second, as a shopper's browser would, and keeps every answer in
# /var/log/ops-probe.jsonl (one JSON line per target and second). The target shop is up in a second when web1 or web2 answered.
# eth1 on the ops LAN is only for reading the probe's metrics (port 9115): the customer's traffic leaves by eth2.
n=$(hostname | tr -dc 0-9)                 # cust1 -> 1
case $n in 1) addr=203.0.113.10; gw=203.0.113.1 ;; *) addr=192.0.2.10; gw=192.0.2.1 ;; esac
ip addr add 192.168.0.4$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip addr add $addr/24 dev eth2 2>/dev/null
ip link set eth2 up
ip route replace default via $gw dev eth2
cat > /etc/ops-probe.yaml <<YAML
interval: 1
timeout: 0.8
listen: 0.0.0.0:9115
log: /var/log/ops-probe.jsonl
labels: {customer: $(hostname)}
targets: {web1: "http://198.51.100.10/healthz", web2: "http://198.51.100.74/healthz"}
any: {shop: [web1, web2]}
YAML
setsid sh -c 'exec ops-probe --config /etc/ops-probe.yaml >>/var/log/ops-probe.out 2>&1' </dev/null >/dev/null 2>&1 &   # busybox setsid: no -f
