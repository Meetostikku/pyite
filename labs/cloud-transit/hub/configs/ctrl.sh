#!/bin/bash
# ctrl: the provider's control network (10.250.0.0/24), a plain Linux bridge. It joins your OpenTofu
# controller (ctl) to the cloud's API (api) and the API to the cloud routers it programs: the VPC routers, the
# two hubs, the NAT gateway and the internet gateway. No VM and no customer router is on it.
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8 eth9 eth10 eth11; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up
