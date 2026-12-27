#!/bin/bash
# api: the cloud's API and its control plane. moto answers the AWS API (EC2, Route 53, Route 53 Resolver) on port
# 5000, from memory: no account, and nothing leaves the lab. cloudsync reads what moto holds every 2 seconds and turns
# it into each cloud router's settings, served on port 5001; the node agents on vra, vrb, rsa, rsb, svc and hub fetch
# and apply them.
ip addr replace 10.250.0.5/24 dev eth1
ip link set eth1 mtu 1500 up
mkdir -p /etc/pyite
# The lab's map: which lab node plays which AWS object, matched by Name tag (images/auto/cloudsync/cloudsync/lab.py).
# Where moto stops, the map fills in: the attachment's link, each VPN tunnel's outside address, the Internet's DNS
# the resolvers ask, and where each private endpoint's service lives.
cat > /etc/pyite/cloudsync.yaml <<'MAP'
vpcs:
  vpc-app: {router: vra}
  vpc-data: {router: vrb}
nodes:
  app1: {router_port: eth1}
  db1: {router_port: eth1}
transit_gateways:
  tgw: {node: hub}
attachments:
  vpc-app: {router_port: eth2, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
vpn_connections:
  dc:
    port: eth2
    tunnels:
      - {addr: 203.0.113.11, prefix: 29, inside: 169.254.10.0/30, psk: kestrel-dns-tunnel1-lab-only-3b8a}
      - {addr: 203.0.113.13, prefix: 29, inside: 169.254.10.4/30, psk: kestrel-dns-tunnel2-lab-only-7e1d}
# P-dns (cloudsync dns.py): each VPC's resolver node, the Internet's DNS it asks, where each VPC endpoint lives
resolvers:
  vpc-app: {node: rsa, router_port: eth6, port: eth1, public: [10.250.0.53]}
  vpc-data: {node: rsb, router_port: eth3, port: eth1, public: [10.250.0.53]}
vpc_endpoints:
  monitoring-if: {node: svc, router_port: eth4, port: eth1, service: 198.18.20.10}
  s3-gw: {router_port: eth5, addr: 10.255.9.1, prefixes: [198.18.10.0/24]}
MAP
systemctl start moto cloudsync
end=$((SECONDS+60)); while [ $SECONDS -lt $end ]; do curl -fs -m 3 http://127.0.0.1:5001/health >/dev/null && break; sleep 1; done
