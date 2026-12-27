#!/bin/bash
# api: the AWS side's API and its control plane. moto answers the AWS API (EC2, and S3 for OpenTofu's state in
# a later lab of the series) on port 5000, from memory: no account, and nothing leaves the lab. cloudsync reads
# what moto holds every 2 seconds and turns it into each cloud router's settings, served on port 5001; the node
# agents on vrouter and hub fetch and apply them. The Azure side has no API in this lab: it is built by hand.
ip addr replace 10.250.0.5/24 dev eth1
ip link set eth1 mtu 1500 up
mkdir -p /etc/pyite
# The lab's map: which lab node plays which AWS object, matched by Name tag (images/auto/cloudsync/cloudsync/lab.py).
# Where moto stops, the map fills in: the attachment's link, and each VPN tunnel's outside address, inside range and
# key. The Azure VPN's inside ranges are the ones Microsoft's AWS tutorial uses (Azure accepts BGP addresses only
# from 169.254.21.0 to 169.254.22.255).
cat > /etc/pyite/cloudsync.yaml <<'MAP'
vpcs:
  vpc-app: {router: vrouter}
nodes:
  app1: {router_port: eth1}
  db1: {router_port: eth4}       # subnet data, 10.20.2.0/24
transit_gateways:
  tgw: {node: hub}
attachments:
  vpc-app: {router_port: eth2, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
vpn_connections:
  # named by the customer gateway's Name tag; every tunnel endpoint sits on hub's eth2, the Internet side
  dc:
    port: eth2
    tunnels:
      - {addr: 203.0.113.11, prefix: 24, inside: 169.254.10.0/30, psk: kestrel-tunnel1-lab-only-9f2c}
      - {addr: 203.0.113.13, prefix: 24, inside: 169.254.10.4/30, psk: kestrel-tunnel2-lab-only-4d7e}
  azure:
    port: eth2
    tunnels:
      - {addr: 203.0.113.21, prefix: 24, inside: 169.254.21.0/30, psk: kestrel-azure1-lab-only-6c1a}
      - {addr: 203.0.113.23, prefix: 24, inside: 169.254.22.0/30, psk: kestrel-azure2-lab-only-2f9d}
MAP
systemctl start moto cloudsync
for i in $(seq 1 60); do curl -fs http://127.0.0.1:5001/health >/dev/null && break; sleep 1; done
