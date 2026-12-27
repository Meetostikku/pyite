# ws1: a workstation that also collects the office's logs: rsyslog listens on UDP port 514.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
cat > /etc/rsyslog.d/10-receive.conf <<'EOF'
# Receive syslog messages from the network (UDP 514). Made for the lab.
module(load="imudp")
input(type="imudp" port="514")
EOF
systemctl enable --now rsyslog.service >/dev/null 2>&1
true
