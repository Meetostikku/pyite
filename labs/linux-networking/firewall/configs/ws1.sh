# ws1: the administrator's workstation on the office LAN.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'ws1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tws1\n192.168.10.10\tsrv1\n192.168.10.11\tel1\n192.168.10.1\tgw1\n203.0.113.10\text1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.10.20/24 dev eth1
ip route replace default via 192.168.10.1
