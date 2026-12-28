#!/bin/bash
# api: the cloud's API and its control plane. moto answers the AWS API (EC2, Elastic Load Balancing, CloudWatch
# Logs) on port 5000, from memory: no account, and nothing leaves the lab. cloudsync reads what moto holds every
# 2 seconds and turns it into each cloud node's settings, served on port 5001; the node agents fetch and apply them.
ip addr replace 10.250.0.5/24 dev eth1
ip link set eth1 mtu 1500 up
mkdir -p /etc/pyite
# The lab's map: which lab node plays which AWS object, matched by Name tag (images/auto/cloudsync/cloudsync/lab.py).
# Where moto stops, the map fills in: the links between the cloud's routers, which no API shows.
cat > /etc/pyite/cloudsync.yaml <<'MAP'
vpcs:
  vpc-web: {router: wrouter}
  vpc-app: {router: arouter}
  vpc-insp: {router: irouter}
nodes:
  web1: {router_port: eth1, port: eth1}
  sensor: {router_port: eth2, port: eth1}
  app1: {router_port: eth1, port: eth1}
  # fw1 has a network interface in each of two VPCs: vpc-insp (subnet fw-a) and vpc-web (subnet inspect-a)
  fw1: {router_port: eth1, port: eth1, vpcs: {vpc-web: {router_port: eth3, port: eth2}}}
  fw2: {router_port: eth2, port: eth1}
internet_gateways:
  igw-web: {node: igw, router_port: eth4, router_addr: 10.30.255.0, addr: 10.30.255.1, outside: eth2}
transit_gateways:
  tgw: {node: hub}
attachments:
  vpc-web: {router_port: eth5, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
  vpc-app: {router_port: eth2, router_addr: 10.255.2.0, hub_port: eth2, hub_addr: 10.255.2.1}
  # the inspection VPC's attachment has a subnet in each zone, so a link in each
  vpc-insp:
    zones:
      us-east-1a: {router_port: eth3, router_addr: 10.255.3.0, hub_port: eth3, hub_addr: 10.255.3.1}
      us-east-1b: {router_port: eth4, router_addr: 10.255.4.0, hub_port: eth4, hub_addr: 10.255.4.1}
load_balancers:
  gwlb-insp: {node: gwlb, port: eth1, router_port: eth5, addr: 10.50.5.10}
vpc_endpoints:
  vpce-web: {node: gwlb, port: eth2, router_port: eth6, addr: 10.30.8.20}
MAP
systemctl start moto cloudsync
for i in $(seq 1 60); do curl -fs http://127.0.0.1:5001/health >/dev/null && break; sleep 1; done
