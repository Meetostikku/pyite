# r1's telemetry agents, already running, on the collector LAN only:
#   node_exporter :9100  Linux interface counters (the kernel's view of eth1, eth2, ...)
#   frr_exporter  :9342  FRR's protocol state (BGP peers and prefixes), read through vtysh
ip route del default dev eth0 2>/dev/null
# wait until zebra has put 192.168.1.1 on eth1, or the exporters can't bind to it
for i in $(seq 30); do ip -4 addr show dev eth1 | grep -q 192.168.1.1 && break; sleep 1; done
node_exporter --web.listen-address=192.168.1.1:9100 --collector.disable-defaults \
  --collector.netdev --collector.netclass >/var/log/node_exporter.log 2>&1 &
frr_exporter --web.listen-address=192.168.1.1:9342 >/var/log/frr_exporter.log 2>&1 &
