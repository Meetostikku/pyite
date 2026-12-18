# gw1: the office's Debian gateway between the LAN (eth2) and the Internet (eth1). It doesn't forward yet.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'gw1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tgw1\n192.168.10.10\tsrv1\n192.168.10.11\tel1\n192.168.10.20\tws1\n203.0.113.10\text1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip addr add 203.0.113.1/24 dev eth1
ip addr add 192.168.10.1/24 dev eth2
sysctl -qw net.ipv4.ip_forward=0
