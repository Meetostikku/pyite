# Task 3: forward only bgpd's lines from r4; the relay's own copy (/var/log/senders/r4.log) keeps everything.
# The file sorts before logs.conf, so its stop comes before the forward.
cat > /etc/rsyslog.d/forward/00-r4-bgp.conf <<'CONF'
if $.host == "r4" and $programname != "bgpd" then stop
CONF
systemctl restart rsyslog
sleep 2
