# ws1: a workstation in the new office wing, on its own network behind r1.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'ws1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tws1.lab.example ws1\n' > /etc/hosts
printf 'nameserver 192.168.2.10\nsearch lab.example\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 192.168.5.20/24 dev eth1
ip route replace default via 192.168.5.1
