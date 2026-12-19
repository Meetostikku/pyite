# clients: alice's computer at pyite.lab. She sends mail through mta1 with curl's SMTP client.
ip link set eth1 mtu 1500
ip addr add 192.168.5.10/24 dev eth1
ip route add default via 192.168.5.1
printf 'nameserver 192.168.2.10\n' > /etc/resolv.conf
