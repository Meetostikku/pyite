# ids: the intrusion detection system. eth1 receives fw1's copy of the DMZ link (no address: it only
# listens); eth2 is on the SOC LAN. Suricata writes eve.json, which rsyslog ships to siem.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 mtu 1500; ip link set eth2 mtu 1500
ip link set eth1 up promisc on
ip addr add 192.168.40.20/24 dev eth2 2>/dev/null
ip route replace default via 192.168.40.1
mkdir -p /etc/suricata/rules /var/log/suricata
cat > /etc/suricata/rules/local.rules <<'RULES'
alert http $HOME_NET any -> $EXTERNAL_NET any (msg:"LAB possible C2 poll, URI /api/v1/poll"; flow:established,to_server; http.uri; content:"/api/v1/poll"; startswith; classtype:trojan-activity; sid:1000101; rev:1;)
RULES
if ! pgrep -x Suricata-Main >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single -S /etc/suricata/rules/local.rules -D
fi
mkdir -p /var/spool/rsyslog
touch /var/log/suricata/eve.json
cat > /etc/rsyslog.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/suricata/eve.json" Tag="suricata" Facility="local5" Severity="info")
*.* action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
           queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
pgrep -x rsyslogd >/dev/null || { rm -f /var/run/rsyslogd.pid; rsyslogd; }
true
