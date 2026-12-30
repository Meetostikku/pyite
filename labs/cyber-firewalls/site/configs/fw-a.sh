# fw-a: the site's edge firewall (outside, DMZ, transit). It starts as a plain router: every path is open.
# eth1 outside (sw-out), eth2 DMZ (sw-dmz), eth3 transit to fw-core (sw-tr), eth9 the link to fw-b.
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
for i in eth1 eth2 eth3 eth9; do sysctl -qw net.ipv6.conf.$i.accept_ra=0; ip link set $i up; done
sysctl -qw net.ipv6.conf.eth9.disable_ipv6=1
ip addr add 203.0.113.2/24 dev eth1;   ip -6 addr add 2001:db8:ff::2/64 dev eth1 nodad
ip addr add 172.16.20.2/24 dev eth2;   ip -6 addr add 2001:db8:1:20::2/64 dev eth2 nodad
ip addr add 10.0.0.2/24 dev eth3;      ip -6 addr add 2001:db8:1::2/64 dev eth3 nodad
ip addr add 10.0.9.1/30 dev eth9
# The site's gateway addresses (the provider's next hop, the DMZ's and fw-core's gateway). For now fw-a
# simply owns them; the firewall-site-pair lab hands them to VRRP.
ip addr add 203.0.113.1/24 dev eth1;   ip -6 addr add 2001:db8:ff::1/64 dev eth1 nodad
ip addr add 172.16.20.1/24 dev eth2;   ip -6 addr add 2001:db8:1:20::1/64 dev eth2 nodad
ip addr add 10.0.0.1/24 dev eth3;      ip -6 addr add 2001:db8:1::1/64 dev eth3 nodad
ip route add default via 203.0.113.254
ip -6 route add default via 2001:db8:ff::fe
ip route add 10.0.0.0/8 via 10.0.0.4
for p in 2001:db8:1:100::/56 2001:db8:1:200::/56 2001:db8:1:900::/56; do ip -6 route add $p via 2001:db8:1::4; done
# The public block: nothing is published yet, so addresses in it go nowhere instead of back to inet.
ip route add blackhole 192.0.2.0/24
# A quick source NAT someone added so the inside could reach the Internet. No filtering at all.
nft -f - <<'NFT'
table ip quicknat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth1" masquerade
  }
}
NFT
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so the evidence step's rsyslogd keeps the container's set
mkdir -p /etc/rsyslog.d
printf '%s\n' 'global(libcapng.enable="off")' > /etc/rsyslog.d/00-capabilities.conf
