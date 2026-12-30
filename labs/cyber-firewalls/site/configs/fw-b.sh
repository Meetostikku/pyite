# fw-b: the second edge firewall, racked and addressed but not in service yet. Until it joins fw-a as a pair
# (firewall-site-pair) it forwards nothing and accepts nothing from the outside.
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
for i in eth1 eth2 eth3 eth9; do sysctl -qw net.ipv6.conf.$i.accept_ra=0; ip link set $i up; done
sysctl -qw net.ipv6.conf.eth9.disable_ipv6=1
ip addr add 203.0.113.3/24 dev eth1;   ip -6 addr add 2001:db8:ff::3/64 dev eth1 nodad
ip addr add 172.16.20.3/24 dev eth2;   ip -6 addr add 2001:db8:1:20::3/64 dev eth2 nodad
ip addr add 10.0.0.3/24 dev eth3;      ip -6 addr add 2001:db8:1::3/64 dev eth3 nodad
ip addr add 10.0.9.2/30 dev eth9
ip route add default via 203.0.113.254
ip -6 route add default via 2001:db8:ff::fe
ip route add 10.0.0.0/8 via 10.0.0.4
for p in 2001:db8:1:100::/56 2001:db8:1:200::/56 2001:db8:1:900::/56; do ip -6 route add $p via 2001:db8:1::4; done
ip route add blackhole 192.0.2.0/24
nft -f - <<'NFT'
table inet staging {
  chain input {
    type filter hook input priority filter; policy accept;
    iifname "eth1" ct state != { established, related } drop
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
  }
}
NFT
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so the evidence step's rsyslogd keeps the container's set
mkdir -p /etc/rsyslog.d
printf '%s\n' 'global(libcapng.enable="off")' > /etc/rsyslog.d/00-capabilities.conf
