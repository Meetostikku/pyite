#!/bin/bash
# A node the cloud runs for you: a VPC router (vrouter, rx, ry), a gateway (igw, eigw), a NAT gateway (natx, naty)
# or the load balancer (lb). You never log in to these in a real cloud; here each one's node agent applies what
# cloudsync derives from the API and logs every command to /var/log/cloudsync.log. This script only gives the node
# its address on the provider's control network (eth9; vrouter's is eth7) and starts the agent. On lb, port 80 is left to the
# load balancer (HAProxy, built by cloudsync): the topology gives lb an NF_LISTEN without it.
pkill lldpd 2>/dev/null
h=$(cat /etc/hostname)
case $h in
  vrouter) a=10.250.0.21 p=eth7 ;;
  igw) a=10.250.0.22 p=eth9 ;;
  eigw) a=10.250.0.29 p=eth9 ;;
  rx) a=10.250.0.24 p=eth9 ;;
  ry) a=10.250.0.25 p=eth9 ;;
  natx) a=10.250.0.26 p=eth9 ;;
  naty) a=10.250.0.27 p=eth9 ;;
  lb) a=10.250.0.28 p=eth9 ;;
esac
ip addr replace "$a/24" dev "$p"
ip link set "$p" mtu 1500 up
# nothing on the control network is routed: the cloud's data plane never reaches the API
sysctl -qw "net.ipv4.conf.$p.forwarding=0" 2>/dev/null
# the gateways' outside: their links to the Internet (inet), which no cloud API describes
case $h in
  igw) ip addr replace 192.0.2.1/31 dev eth2; ip -6 addr replace 2001:db8:ff00::1/64 dev eth2 nodad
       ip link set eth2 mtu 1500 up; ip route replace default via 192.0.2.0 dev eth2
       ip -6 route replace default via 2001:db8:ff00::2 dev eth2 ;;
  eigw) ip -6 addr replace 2001:db8:ff01::1/64 dev eth2 nodad; ip link set eth2 mtu 1500 up
        ip -6 route replace default via 2001:db8:ff01::2 dev eth2 ;;
esac
setsid nohup pyite-cloudsync-agent --node "$h" >/dev/null 2>&1 < /dev/null &
