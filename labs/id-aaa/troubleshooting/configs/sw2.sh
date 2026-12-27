# sw2: the server room switch, a Linux bridge: r1, the directory, the AAA servers, noc1 and dev1
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link add br0 type bridge stp_state 0 2>/dev/null; ip link set br0 up
for i in 1 2 3 4 5 6 7; do ip link set eth$i mtu 1500; ip link set eth$i master br0; ip link set eth$i up; done
