# Task 1: forward everything the relay receives to logs over TCP 514, RFC 5424 with octet counting, through
# an in-memory queue that keeps retrying while logs is away.
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="tcp" TCP_Framing="octet-counted"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl restart rsyslog
sleep 2
