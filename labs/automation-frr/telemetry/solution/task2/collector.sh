# Task 2: a BMP collector listening for r1 on TCP 1790, logging every message as JSON
cat > /etc/pmacct/pmbmpd.conf <<'CONF'
bmp_daemon_ip: 192.168.1.10
bmp_daemon_port: 1790
bmp_daemon_msglog_file: /tmp/bmp-events.json
bmp_daemon_msglog_output: json
CONF
pkill -x pmbmpd; for i in $(seq 50); do pgrep -x pmbmpd >/dev/null || break; sleep 0.2; done; rm -f /tmp/bmp-events.json
pmbmpd -f /etc/pmacct/pmbmpd.conf >/var/log/pmbmpd.log 2>&1 &
sleep 1
