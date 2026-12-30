# log1: the log server. rsyslog takes syslog on UDP 514 and writes what waf sends to /var/log/remote/waf.log.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 192.168.40.10/24 dev eth1
ip route add default via 192.168.40.1
mkdir -p /var/log/remote /etc/rsyslog.d
cat > /etc/rsyslog.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imudp")
input(type="imudp" port="514")
template(name="line" type="string" string="%timegenerated:::date-rfc3339% %fromhost-ip% %syslogtag%%msg%\n")
if $fromhost-ip == "192.168.20.10" then {
  action(type="omfile" file="/var/log/remote/waf.log" template="line")
  stop
}
action(type="omfile" file="/var/log/remote/other.log" template="line")
CONF
touch /var/log/remote/waf.log
rm -f /var/run/rsyslogd.pid; rsyslogd
