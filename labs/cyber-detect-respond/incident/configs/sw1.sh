# sw1: the SOC LAN switch (a Linux bridge): fw1, siem, ids and mon1.
ip link add br0 type bridge 2>/dev/null
for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
true
