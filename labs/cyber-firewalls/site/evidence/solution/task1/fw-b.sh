# Task 1: log every packet the rule set drops, and send the lines to log1 over TCP (the same on fw-a and fw-b)
# ulogd reads the firewall's log group 1 and writes each packet as one syslog line (facility local1)
cat > /etc/fw/ulogd.conf <<'U'
[global]
logfile="/var/log/ulogd.log"
loglevel=5
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_filter_PRINTPKT.so"
plugin="/usr/lib/ulogd/ulogd_output_SYSLOG.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,print1:PRINTPKT,sys1:SYSLOG
[log1]
group=1
[sys1]
facility=LOG_LOCAL1
level=LOG_NOTICE
U
# rsyslog sends those lines to log1 over TCP, and queues them in memory while log1 can't be reached
mkdir -p /etc/rsyslog.d
cat > /etc/rsyslog.d/to-log1.conf <<'R'
local1.* action(type="omfwd" target="10.9.20.10" port="514" protocol="tcp"
                queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
R
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
pgrep -x ulogd >/dev/null || ulogd -d -c /etc/fw/ulogd.conf
# The last rule of input and forward: whatever reaches it is about to be dropped by the policy
cat > /etc/fw/site.d/50-log.nft <<'NFT'
table inet site {
  chain input {
    limit rate 20/second burst 40 packets log prefix "DROP input " group 1
  }
  chain forward {
    limit rate 20/second burst 40 packets log prefix "DROP forward " group 1
  }
}
NFT
nft -f /etc/fw/site.nft
