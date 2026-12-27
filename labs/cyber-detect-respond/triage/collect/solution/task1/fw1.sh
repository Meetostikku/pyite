# Task 1: fw1 logs what it drops from the internet, and new SSH connections it lets in, to NFLOG group 1;
# ulogd turns each logged packet into one JSON line; rsyslog sends those lines to siem.
nft -f - <<'NFT'
flush ruleset
table inet filter {
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 22 ct state new log group 1 prefix "SSH-NEW " accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 80 accept
    iifname "br-soc" oifname "eth2" accept
    iifname "eth2" oifname "br-soc" ip daddr 192.168.40.10 tcp dport 514 accept
    iifname "br-out" log group 1 prefix "DROP-IN " drop
  }
}
NFT
cat > /etc/ulogd.conf <<'CONF'
[global]
logfile="/var/log/ulogd/ulogd.log"
loglevel=3
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_output_JSON.so"
# read NFLOG group 1, decode the headers, name the interfaces, print addresses as text, write JSON
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,json1:JSON
[log1]
group=1
[json1]
file="/var/log/ulogd/firewall.json"
sync=1
CONF
pkill -x ulogd 2>/dev/null; for i in $(seq 50); do pgrep -x ulogd >/dev/null || break; sleep 0.2; done
ulogd -d
mkdir -p /etc/rsyslog.d /var/spool/rsyslog
cat > /etc/rsyslog.d/forward.conf <<'CONF'
# Read ulogd's JSON file line by line, tagged firewall, and send each line to siem over TCP.
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/ulogd/firewall.json" Tag="firewall" Facility="local6" Severity="info"
      ruleset="to-siem")
ruleset(name="to-siem") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
CONF
pkill -x rsyslogd 2>/dev/null; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid
rsyslogd
