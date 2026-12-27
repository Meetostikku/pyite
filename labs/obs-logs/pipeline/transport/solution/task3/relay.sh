# Task 3: a disk-assisted queue, an outage of the link to logs while r2 logs, a restart of the relay during
# the outage, then the link back. The solution times these itself (in the workbook you do them by hand).
tc qdisc del dev eth5 root 2>/dev/null
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="tcp" TCP_Framing="octet-counted"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" queue.filename="fwd-logs" queue.spoolDirectory="/var/spool/rsyslog"
       queue.maxDiskSpace="100m" queue.saveOnShutdown="on"
       action.resumeRetryCount="-1" action.resumeInterval="5")
CONF
systemctl restart rsyslog
nft -f - <<'NFT'
table inet outage {
  chain out {
    type filter hook output priority 0;
    oifname "eth5" tcp dport 514 reject with tcp reset
  }
}
NFT
( sleep 50; systemctl restart rsyslog; sleep 15; nft delete table inet outage ) >/dev/null 2>&1 &
