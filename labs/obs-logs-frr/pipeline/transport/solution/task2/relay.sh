# Task 2: back to TCP, octet counting and an in-memory queue, with the loss still on the link.
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="tcp" TCP_Framing="octet-counted"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl restart rsyslog
sleep 1
