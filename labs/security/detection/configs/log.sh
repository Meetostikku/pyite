# log: the central log server. rsyslog is installed but not configured as a collector.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.40.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.40.1
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so the central-logging step's rsyslogd keeps the container's set
mkdir -p /etc/rsyslog.d
printf '%s\n' 'global(libcapng.enable="off")' > /etc/rsyslog.d/00-capabilities.conf
