# r1's pull side, already running, on the telemetry LAN only (172.16.3.1):
#   node_exporter :9100  the kernel's interface counters (eth1 to srl1, eth2 to srl2)
#   frr_exporter  :9342  FRR's protocol state (BGP peers), read from each daemon's socket at every scrape
#   snmpd         udp 161, community "lab-ro" for the collector only, read-only: IF-MIB from the same kernel counters
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
for i in $(seq 30); do ip -4 addr show dev eth3 | grep -q 172.16.3.1 && break; sleep 1; done
node_exporter --web.listen-address=172.16.3.1:9100 --collector.disable-defaults \
  --collector.netdev --collector.netclass >/var/log/node_exporter.log 2>&1 &
frr_exporter --web.listen-address=172.16.3.1:9342 --no-collector.ospf --no-collector.bfd >/var/log/frr_exporter.log 2>&1 &
mkdir -p /etc/snmp
cat > /etc/snmp/snmpd.conf <<'CONF'
agentAddress udp:161
rocommunity lab-ro 172.16.3.10
sysName r1
CONF
snmpd -Lf /var/log/snmpd.log -C -c /etc/snmp/snmpd.conf
true
