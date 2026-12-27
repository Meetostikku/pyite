# Task 4: the forward moves to TLS on 6514 (RFC 5425), checking logs' certificate against the lab CA and its
# name against "logs". First wait until Task 3's outage is over.
for i in $(seq 120); do nft list table inet outage >/dev/null 2>&1 || break; sleep 1; done
mkdir -p /etc/rsyslog.d/tls
curl -s -o /etc/rsyslog.d/tls/lab-ca.pem http://logs:8080/ca.pem
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="logs" port="6514" protocol="tcp" TCP_Framing="octet-counted"
       StreamDriver="gtls" StreamDriverMode="1" StreamDriverAuthMode="x509/name" StreamDriverPermittedPeers="logs"
       StreamDriver.CAFile="/etc/rsyslog.d/tls/lab-ca.pem"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" queue.filename="fwd-logs" queue.spoolDirectory="/var/spool/rsyslog"
       queue.maxDiskSpace="100m" queue.saveOnShutdown="on"
       action.resumeRetryCount="-1" action.resumeInterval="5")
CONF
systemctl restart rsyslog
