# ws1: the log server. rsyslog receives other hosts' messages on UDP port 514 and files them by host.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
mkdir -p /var/log/remote
cat > /etc/rsyslog.d/10-remote.conf <<'EOF'
# Receive other hosts' messages and file them by host name: /var/log/remote/HOST.log
module(load="imudp")
input(type="imudp" port="514" ruleset="remote")
template(name="remote-file" type="string" string="/var/log/remote/%HOSTNAME%.log")
template(name="remote-line" type="string" string="%timegenerated:::date-rfc3339% %HOSTNAME% %syslogtag%%msg%\n")
ruleset(name="remote") {
  action(type="omfile" dynaFile="remote-file" template="remote-line")
}
EOF
systemctl enable --now rsyslog.service >/dev/null 2>&1
true
