# fw-core: the internal segmentation firewall. It starts as a plain router: every path is open.
# eth1 transit (sw-tr), eth2 staff, eth3 guest, eth4 app, eth5 db, eth6 admin1, eth7 log1, eth8 int-assessor.
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
n=0
for spec in eth1:10.0.0.4/24:2001:db8:1::4/64 eth2:10.1.10.1/24:2001:db8:1:110::1/64 \
            eth3:10.1.20.1/24:2001:db8:1:120::1/64 eth4:10.2.10.1/24:2001:db8:1:210::1/64 \
            eth5:10.2.20.1/24:2001:db8:1:220::1/64 eth6:10.9.10.1/24:2001:db8:1:910::1/64 \
            eth7:10.9.20.1/24:2001:db8:1:920::1/64 eth8:10.9.30.1/24:2001:db8:1:930::1/64; do
  i=${spec%%:*}; rest=${spec#*:}; a4=${rest%%:*}; a6=${rest#*:}
  sysctl -qw net.ipv6.conf.$i.accept_ra=0
  ip link set $i up
  ip addr add $a4 dev $i
  ip -6 addr add $a6 dev $i nodad
done
ip route add default via 10.0.0.1
ip -6 route add default via 2001:db8:1::1
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so the evidence step's rsyslogd keeps the container's set
mkdir -p /etc/rsyslog.d
printf '%s\n' 'global(libcapng.enable="off")' > /etc/rsyslog.d/00-capabilities.conf
