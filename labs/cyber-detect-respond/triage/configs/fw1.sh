# fw1: the site's firewall, between the internet (eth1 mallory, eth5 scan1), the DMZ (eth2, srv1) and the
# security operations (SOC) LAN (eth4 siem, eth6 ids, eth7 mon1). eth3 is the sensor port: a copy of every
# frame on eth2 goes to ids. The firewall keeps the site's local time (America/Chicago), as many small sites do.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.ip_forward=1
# Frames crossing fw1's own bridges stay out of the firewall rules (they are one LAN segment)
sysctl -qw net.bridge.bridge-nf-call-iptables=0 2>/dev/null
ln -sf /usr/share/zoneinfo/America/Chicago /etc/localtime
echo America/Chicago > /etc/timezone
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7; do ip link set $i mtu 1500; ip link set $i up; done
# the outside segment: one bridge for the two internet hosts
ip link add br-out type bridge stp_state 0 2>/dev/null
ip link set eth1 master br-out; ip link set eth5 master br-out; ip link set br-out up
ip addr add 203.0.113.1/24 dev br-out 2>/dev/null
# the SOC LAN: one bridge for siem, ids's management port and mon1
ip link add br-soc type bridge stp_state 0 2>/dev/null
for i in eth4 eth6 eth7; do ip link set $i master br-soc; done; ip link set br-soc up
ip addr add 192.168.40.1/24 dev br-soc 2>/dev/null
ip addr add 192.168.20.1/24 dev eth2 2>/dev/null
ip route del default dev eth0 2>/dev/null || true

# The mirror to the IDS (taught in security-detection-mirroring): both directions of eth2 copied to eth3.
tc qdisc replace dev eth2 clsact
tc filter replace dev eth2 ingress pref 1 matchall action mirred egress mirror dev eth3
tc filter replace dev eth2 egress pref 1 matchall action mirred egress mirror dev eth3

# The rule set. From the internet only SSH and HTTP to srv1 get through; everything else is dropped,
# and nothing is logged yet. The SOC LAN may reach the DMZ; srv1 may send syslog to siem.
nft -f - <<'NFT'
flush ruleset
table inet filter {
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 22 accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 80 accept
    iifname "br-soc" oifname "eth2" accept
    iifname "eth2" oifname "br-soc" ip daddr 192.168.40.10 tcp dport 514 accept
    iifname "br-out" drop
  }
}
NFT

# ulogd is installed but not configured or started; its plugins are in /usr/lib/ulogd.
mkdir -p /var/log/ulogd /var/spool/rsyslog /etc/rsyslog.d
cat > /etc/rsyslog.d/00-capabilities.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
CONF
true
