# fw1: the company's firewall and router. eth1 and eth5 face the Internet (bridged as br0), eth2 the DMZ
# with srv1, eth4 the SOC LAN, and eth3 copies the DMZ's traffic to the IDS. At the start it filters
# nothing between the zones: no egress filtering, which is one of the gaps the incident shows.
# Packets that a rule sends to NFLOG group 1 are written by ulogd as JSON lines, which rsyslog ships to siem.
for i in 1 2 3 4 5; do ip link set eth$i mtu 1500; done
ip link add br0 type bridge 2>/dev/null
ip link set eth1 master br0; ip link set eth5 master br0
ip link set eth1 up; ip link set eth5 up; ip link set br0 up
ip addr add 203.0.113.1/24 dev br0 2>/dev/null
ip addr add 192.168.20.1/24 dev eth2 2>/dev/null
ip addr add 192.168.40.1/24 dev eth4 2>/dev/null
ip link set eth3 up
sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv6.conf.all.disable_ipv6=1

# the IDS's copy of everything on the DMZ link, both directions
tc qdisc replace dev eth2 clsact
tc filter replace dev eth2 ingress pref 1 matchall action mirred egress mirror dev eth3
tc filter replace dev eth2 egress pref 1 matchall action mirred egress mirror dev eth3

# the firewall's rules: one table, one forward chain that accepts everything
mkdir -p /etc/nftables.d
cat > /etc/nftables.d/fw1.nft <<'NFT'
table inet fw {
  chain forward {
    type filter hook forward priority 0; policy accept;
  }
}
NFT
nft list table inet fw >/dev/null 2>&1 || nft -f /etc/nftables.d/fw1.nft

# ulogd: NFLOG group 1 -> one JSON line per logged packet in /var/log/ulogd/firewall.json
mkdir -p /var/log/ulogd
cat > /etc/ulogd.conf <<'CONF'
[global]
logfile="/var/log/ulogd/ulogd.log"
loglevel=5
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_output_JSON.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,json1:JSON
[log1]
group=1
[json1]
sync=1
file="/var/log/ulogd/firewall.json"
CONF
touch /var/log/ulogd/firewall.json
pgrep -x ulogd >/dev/null || ulogd -d

# rsyslog: ship the firewall log to siem over TCP 514
mkdir -p /etc/rsyslog.d /var/spool/rsyslog
cat > /etc/rsyslog.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/ulogd/firewall.json" Tag="firewall" Facility="local6" Severity="info")
*.* action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
           queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
pgrep -x rsyslogd >/dev/null || { rm -f /var/run/rsyslogd.pid; rsyslogd; }
true
