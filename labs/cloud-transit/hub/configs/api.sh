#!/bin/bash
# api: the cloud's API and its control plane. moto answers the AWS API (EC2) on port 5000, from memory: no
# account, and nothing leaves the lab. cloudsync reads what moto holds every 2 seconds and turns it into each
# cloud router's settings, served on port 5001; the node agents on the VPC routers, the hub, the NAT gateway
# and the internet gateway fetch and apply them.
ip addr replace 10.250.0.5/24 dev eth1
ip link set eth1 mtu 1500 up
mkdir -p /etc/pyite
# The lab's map: which lab node plays which AWS object, matched by Name tag (images/auto/cloudsync/cloudsync/lab.py).
# Where moto stops, the map fills in: each attachment's link, the NAT gateway's address, the internet gateway's
# link, and each VPN tunnel's outside address, inside range and key.
cat > /etc/pyite/cloudsync.yaml <<'MAP'
vpcs:
  vpc-prod: {router: r-prod}
  vpc-dev: {router: r-dev}
  vpc-shared: {router: r-shared}
  vpc-egress: {router: r-egress}
  vpc-west: {router: r-west}          # us-west-2 (cloud-transit-hub-inter-region-peering)
nodes:
  prod1: {router_port: eth1}
  dev1: {router_port: eth1}
  shared1: {router_port: eth1}
  west1: {router_port: eth1}
internet_gateways:
  igw-egress: {node: igw, router_port: eth4, router_addr: 10.4.255.0, addr: 10.4.255.1, outside: eth2}
nat_gateways:
  natgw-egress: {node: natgw, router_port: eth1, addr: 10.4.1.20}
transit_gateways:
  tgw: {node: hub}
  tgw-west: {node: hub2}              # us-west-2
attachments:   # by the attached VPC's Name tag (moto drops an attachment's own tags)
  vpc-prod: {router_port: eth2, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
  vpc-dev: {router_port: eth2, router_addr: 10.255.2.0, hub_port: eth2, hub_addr: 10.255.2.1}
  vpc-shared: {router_port: eth2, router_addr: 10.255.3.0, hub_port: eth3, hub_addr: 10.255.3.1}
  vpc-egress: {router_port: eth2, router_addr: 10.255.4.0, hub_port: eth4, hub_addr: 10.255.4.1}
  vpc-west: {router_port: eth2, router_addr: 10.255.5.0, hub_port: eth1, hub_addr: 10.255.5.1}   # on hub2
vpn_connections:
  # named by the customer gateway's Name tag; both tunnel endpoints sit on hub's outside port, eth5
  dc:
    port: eth5
    tunnels:
      - {addr: 203.0.113.2, prefix: 29, inside: 169.254.10.0/30, psk: pellmoor-tunnel1-lab-only-61b0}
      - {addr: 203.0.113.3, prefix: 29, inside: 169.254.10.4/30, psk: pellmoor-tunnel2-lab-only-c37e}
# cloud-transit-hub-inter-region-peering: a second Region, and the peering link between the two hubs (a /31; the
# delay on it is the lab's, netem, not a cloud figure). Inner keys are the two transit gateways' Name tags.
regions: [us-east-1, us-west-2]
tgw_peerings:
  tgw-east-west: {tgw: {port: eth7, addr: 10.255.100.0}, tgw-west: {port: eth2, addr: 10.255.100.1}}
MAP
systemctl start moto cloudsync
echo "pyite-start: waiting for cloudsync on :5001 (at most 60 s)"
SECONDS=0
until curl -fs -m 2 http://127.0.0.1:5001/health >/dev/null; do
  [ "$SECONDS" -ge 60 ] && { echo "pyite-start: cloudsync did not answer in 60 s"; break; }
  sleep 1
done
