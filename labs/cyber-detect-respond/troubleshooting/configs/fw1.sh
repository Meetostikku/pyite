# fw1: the site's firewall and router, in the site's local time (America/Chicago), as the soc-triage series
# left it, plus a server LAN and the incident team's block of the attacker's C2 server.
#   br-out  eth1 mallory, eth5 c2: the internet (203.0.113.0/24)
#   eth2    the DMZ with srv1; eth3 gets a copy of every frame on eth2, for ids
#   br-soc  eth4 siem, eth6 ids, eth7 scan1: the security team's LAN
#   br-srv  eth8 app1, eth9 app2: the server LAN
# Packets a rule sends to NFLOG group 1 are written by ulogd as JSON lines, which rsyslog ships to siem.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1 net.ipv4.ip_forward=1
sysctl -qw net.bridge.bridge-nf-call-iptables=0 2>/dev/null
ln -sf /usr/share/zoneinfo/America/Chicago /etc/localtime
echo America/Chicago > /etc/timezone
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 eth9; do ip link set $i mtu 1500; ip link set $i up; done
ip link add br-out type bridge stp_state 0 2>/dev/null
ip link set eth1 master br-out; ip link set eth5 master br-out; ip link set br-out up
ip addr add 203.0.113.1/24 dev br-out 2>/dev/null
ip link add br-soc type bridge stp_state 0 2>/dev/null
for i in eth4 eth6 eth7; do ip link set $i master br-soc; done; ip link set br-soc up
ip addr add 192.168.40.1/24 dev br-soc 2>/dev/null
ip link add br-srv type bridge stp_state 0 2>/dev/null
for i in eth8 eth9; do ip link set $i master br-srv; done; ip link set br-srv up
ip addr add 192.168.30.1/24 dev br-srv 2>/dev/null
ip addr add 192.168.20.1/24 dev eth2 2>/dev/null
ip route del default dev eth0 2>/dev/null || true

# the IDS's copy of the DMZ link, both directions
tc qdisc replace dev eth2 clsact
tc filter replace dev eth2 ingress pref 1 matchall action mirred egress mirror dev eth3
tc filter replace dev eth2 egress pref 1 matchall action mirred egress mirror dev eth3

# The rule set. From the internet only SSH and HTTP to srv1; the security team's LAN may reach the DMZ and
# the server LAN; srv1 sends syslog to siem and may reach the internet (its updates, and the site's
# partners' web services). The incident team's block (ticket IR-2) is the set c2 and its drop rule.
mkdir -p /etc/nftables.d
cat > /etc/nftables.d/fw1.nft <<'NFT'
flush ruleset
table inet fw {
  set c2 {
    type ipv4_addr
    comment "IR-2: attacker C2"
    elements = { 203.0.113.99 }
  }
  chain input {
    type filter hook input priority 0; policy accept;
    ip daddr @c2 counter log group 1 prefix "IR-2 c2 " drop
  }
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 22 ct state new log group 1 prefix "SSH-NEW " accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 80 accept
    iifname "br-soc" oifname { "eth2", "br-srv" } accept
    iifname "eth2" oifname "br-soc" ip daddr 192.168.40.10 tcp dport 514 accept
    iifname "eth2" oifname "br-out" accept
    iifname "br-out" log group 1 prefix "DROP-IN " drop
  }
}
NFT
nft list table inet fw >/dev/null 2>&1 || nft -f /etc/nftables.d/fw1.nft

# ulogd: NFLOG group 1 -> one JSON line per logged packet
mkdir -p /var/log/ulogd /var/spool/rsyslog /etc/rsyslog.d
cat > /etc/ulogd.conf <<'CONF'
[global]
logfile="/var/log/ulogd/ulogd.log"
loglevel=3
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_output_JSON.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,json1:JSON
[log1]
group=1
[json1]
file="/var/log/ulogd/firewall.json"
sync=1
CONF
touch /var/log/ulogd/firewall.json
pgrep -x ulogd >/dev/null || ulogd -d
# rsyslog: read ulogd's file, tagged firewall, and send each line to siem over TCP
cat > /etc/rsyslog.d/forward.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/ulogd/firewall.json" Tag="firewall" Facility="local6" Severity="info"
      ruleset="to-siem")
ruleset(name="to-siem") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
CONF
pgrep -x rsyslogd >/dev/null || { rm -f /var/run/rsyslogd.pid; rsyslogd; }
true
