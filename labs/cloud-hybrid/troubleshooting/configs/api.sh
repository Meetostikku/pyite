#!/bin/bash
# api: the cloud's API and its control plane. moto answers the AWS API (EC2) on port 5000, from memory: no
# account, and nothing leaves the lab. cloudsync reads what moto holds every 2 seconds and turns it into each
# cloud router's settings, served on port 5001; the node agents on vrouter and hub fetch and apply them.
ip addr replace 10.250.0.5/24 dev eth1
ip link set eth1 mtu 1500 up
mkdir -p /etc/pyite
# The lab's map: which lab node plays which AWS object, matched by Name tag (images/auto/cloudsync/cloudsync/lab.py).
# Where moto stops, the map fills in: the attachment's link, and each VPN tunnel's outside address and port.
cat > /etc/pyite/cloudsync.yaml <<'MAP'
vpcs:
  vpc-app: {router: vrouter}
nodes:
  app1: {router_port: eth1}
  meter1: {router_port: eth4}
transit_gateways:
  tgw: {node: hub}
attachments:
  vpc-app: {router_port: eth2, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
vpn_connections:
  # named by the customer gateway's Name tag; the cloud picks each tunnel's inside range and key (vpn-config shows them)
  dc:
    tunnels:
      - {addr: 203.0.113.11, port: eth2, prefix: 31, inside: 169.254.10.0/30, psk: kestrel-tunnel1-lab-only-9f2c}
      - {addr: 203.0.113.13, port: eth3, prefix: 31, inside: 169.254.10.4/30, psk: kestrel-tunnel2-lab-only-4d7e}
MAP
systemctl start moto cloudsync
for i in $(seq 1 60); do curl -fs http://127.0.0.1:5001/health >/dev/null && break; sleep 1; done
