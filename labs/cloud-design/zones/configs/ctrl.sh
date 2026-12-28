#!/bin/bash
# ctrl: the provider's control network (10.250.0.0/24), a plain Linux bridge. It joins your OpenTofu controller
# (ctl) to the cloud's API (api), and the API to the cloud's own nodes it programs: the VPC routers, gateways, load
# balancer, transit gateway, and the zone hosts' NAT gateway agents, the VMs' host agents (which, like a cloud's DHCP and metadata service, give a VM
# the addresses its network interface has in the API). No customer traffic crosses it.
ip link add br0 type bridge mcast_snooping 0
for i in $(seq 1 15); do
  ip link set "eth$i" mtu 1500
  ip link set "eth$i" master br0
  ip link set "eth$i" up
done
ip link set br0 mtu 1500 up
