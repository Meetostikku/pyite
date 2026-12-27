# pc1 is the monitoring server: its health checks of /admin/health are expected
cat > /etc/suricata/threshold.config <<'CONF'
suppress gen_id 1, sig_id 1000001, track by_src, ip 192.168.10.10
CONF
kill -USR2 $(cat /var/run/suricata.pid)
