# the tunnel must fit inside the smallest link on the way: 1400 - 24 bytes of GRE and outer IP
ip link set gre1 mtu 1376
