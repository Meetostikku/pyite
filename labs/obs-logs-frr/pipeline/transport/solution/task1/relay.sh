# Task 1: forward over UDP instead, and lose 5% of the packets on the relay's link to logs.
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="udp" template="pyite-5424")
CONF
systemctl restart rsyslog
tc qdisc replace dev eth5 root netem loss 5%
sleep 1
