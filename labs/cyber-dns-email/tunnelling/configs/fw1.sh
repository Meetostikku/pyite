# fw1: the office's edge firewall. eth1 faces the office LAN, eth2 the uplink to the internet (r1).
# It routes for the LAN and filters what leaves. At the start it is a common, loose policy: the LAN
# may send DNS out, but nothing else, so a laptop has "no way out" except name resolution. Suricata
# watches the uplink and records every DNS query it sees (eve.json dns events).
set -e
ip link add br-lan type bridge stp_state 0
ip link set eth1 master br-lan
ip link set eth3 master br-lan
ip link set eth1 up; ip link set eth3 up; ip link set br-lan up
ip addr add 192.168.50.1/24 dev br-lan
ip addr add 10.10.0.1/30 dev eth2
ip route del default 2>/dev/null || true
ip route add default via 10.10.0.2
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null || true

# Egress policy. The LAN (192.168.50.0/24) may send DNS (port 53) to the internet and nothing else;
# replies come back on established connections. Part 4 narrows the DNS rule to the resolver only.
nft -f - <<'NFT'
table inet eg
delete table inet eg
table inet eg {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    oifname != "eth2" accept
    ip saddr 192.168.50.0/24 udp dport 53 accept
    ip saddr 192.168.50.0/24 tcp dport 53 accept
    ip saddr 192.168.50.0/24 counter drop comment "no general internet from the office LAN"
  }
}
NFT

# Suricata on the uplink, in IDS mode, writing dns events to eve.json.
mkdir -p /var/log/suricata
ip link set eth2 promisc on
pkill -x Suricata-Main 2>/dev/null || true
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid
suricata -c /etc/suricata/suricata.yaml --af-packet=eth2 --runmode=single -D
echo fw1 ready
