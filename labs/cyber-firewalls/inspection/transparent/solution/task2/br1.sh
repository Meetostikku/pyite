# Suricata inline on the wire itself (AF_PACKET, copy-mode ips): eth1 leaves the bridge, and Suricata copies
# every frame it accepts between eth1 and ips0, a veth whose other end (ips1) takes eth1's place in br0.
# The bridge filter from Task 1 still runs between ips1 and eth2.
if ! ip link show ips0 >/dev/null 2>&1; then
  ip link add ips0 type veth peer name ips1
  ip link set ips1 master br0
  ip link set eth1 nomaster
fi
for i in eth1 ips0 ips1; do ip link set $i up; done
for i in eth1 ips0; do ethtool -K $i gro off gso off tso off >/dev/null 2>&1; ip link set $i promisc on; done
mkdir -p /etc/suricata/rules /var/log/suricata
cat > /etc/suricata/rules/br1.rules <<'RULES'
drop http any any -> 192.168.30.10 80 (msg:"BR1 path traversal to srv1"; flow:established,to_server; http.uri.raw; content:"../"; classtype:web-application-attack; sid:1000201; rev:1;)
RULES
pkill -x Suricata-Main 2>/dev/null
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid; : > /var/log/suricata/suricata.log
suricata -c /etc/suricata/suricata.yaml --af-packet -S /etc/suricata/rules/br1.rules --runmode=workers -D \
  --set af-packet.0.interface=eth1 --set af-packet.0.copy-iface=ips0 --set af-packet.0.copy-mode=ips \
  --set af-packet.0.threads=1 --set af-packet.0.cluster-id=98 \
  --set af-packet.1.interface=ips0 --set af-packet.1.copy-iface=eth1 --set af-packet.1.copy-mode=ips \
  --set af-packet.1.threads=1 --set af-packet.1.cluster-id=97 >/dev/null 2>&1
for i in $(seq 1 60); do grep -q 'Engine started' /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
