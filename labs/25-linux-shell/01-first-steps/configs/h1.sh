ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# the second link to r1 stays down and unaddressed until lab 4
ip link set eth2 mtu 1500
ip link set eth2 down
# a background job that pings h2 every 5 seconds and logs each reply (labs 2 and 3 use it)
cd / && setsid nohup ping -D -i 5 192.168.2.10 > /var/log/pinger.log 2>&1 < /dev/null &
