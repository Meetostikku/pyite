#!/bin/bash
# api: the cloud's API and its control plane. moto answers the AWS API (EC2, Elastic Load Balancing) on port 5000,
# from memory: no account, and nothing leaves the lab. cloudsync reads what moto holds every 2 seconds and turns it
# into each cloud node's settings, served on port 5001; the node agents fetch and apply them.
ip addr replace 10.250.0.5/24 dev eth1
ip link set eth1 mtu 1500 up
mkdir -p /etc/pyite
# The lab's map: which lab node plays which AWS object, matched by Name tag (images/auto/cloudsync/cloudsync/lab.py).
# A VPC or gateway your code doesn't create builds nothing: the map only says where it would live.
cat > /etc/pyite/cloudsync.yaml <<'MAP'
vpcs:
  vpc-prod: {router: vrouter}
  vpc-x: {router: rx}
  vpc-y: {router: ry}
nodes:
  # a VM's port on its VPC router (through its zone host for web1 and web2) and its own interface
  web1: {router_port: eth1, port: eth1}
  web2: {router_port: eth2, port: eth1}
  vmx: {router_port: eth1, port: eth1}
  vmy: {router_port: eth1, port: eth1}
internet_gateways:
  igw-prod: {node: igw, router_port: eth5, router_addr: 10.255.10.0, port: eth1, addr: 10.255.10.1, outside: eth2}
egress_only_internet_gateways:
  eigw-prod: {node: eigw, router_port: eth8, port: eth1, outside: eth2}
load_balancers:
  # by the load balancer's name: one node with a port in each zone's public subnet; `public` is the address the
  # internet gateway maps to that port when the load balancer is internet-facing
  lb-web:
    node: lb
    ports:
      us-east-1a: {router_port: eth3, port: eth1, addr: 10.32.240.10, public: 198.51.100.80}
      us-east-1b: {router_port: eth4, port: eth2, addr: 10.32.241.10, public: 198.51.100.81}
nat_gateways:
  # a public NAT gateway per zone (cloud-design-zones-availability-zones, Part 5) lives on its zone host, in a VRF of
  # its own; it reaches the VPC router by VLAN 240 (zone a) or 241 (zone b) over the zone's link, so it goes down with
  # its zone
  natgw-a: {node: za, router_port: eth1.240, port: br0.240, vrf: natgw, addr: 10.32.240.20}
  natgw-b: {node: zb, router_port: eth2.241, port: br0.241, vrf: natgw, addr: 10.32.241.20}
  natx: {node: natx, router_port: eth2, port: eth1, addr: 10.39.1.10}
  naty: {node: naty, router_port: eth2, port: eth1, addr: 10.39.2.10}
transit_gateways:
  tgw: {node: hub}
attachments:
  vpc-prod: {router_port: eth6, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
  vpc-x: {router_port: eth3, router_addr: 10.255.2.0, hub_port: eth2, hub_addr: 10.255.2.1}
  vpc-y: {router_port: eth3, router_addr: 10.255.3.0, hub_port: eth3, hub_addr: 10.255.3.1}
MAP
systemctl start moto cloudsync
end=$((SECONDS + 60)); until curl -fs -m 3 http://127.0.0.1:5001/health >/dev/null; do [ $SECONDS -ge $end ] && { echo "pyite-start: cloudsync did not answer in 60 s"; exit 1; }; sleep 1; done
