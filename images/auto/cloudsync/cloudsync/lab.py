"""The lab's map: which lab node plays which AWS object. A lab writes it to /etc/pyite/cloudsync.yaml on its api node.
AWS objects are matched by their Name tag (VPCs, gateways, peerings, attachments, VPN connections) or, for instances
and network interfaces, by the tag pyite:node naming the lab node they live on.
A tunnel's inside range and key are optional: the VPN connection's own tunnel options win (vpn.py), and without
either cloudsync derives both from the VPN connection's id.

    vpcs:                       # Name tag of the VPC -> the node that plays its router (the SDN)
      vpc-a: {router: vrouter}
    nodes:                      # lab VM nodes: their port on the VPC router, and their own interface
      web1: {router_port: eth1, port: eth1}
    internet_gateways:          # Name tag -> the gateway node and the link between it and the VPC router
      igw-a: {node: igw, router_port: eth6, router_addr: 10.20.255.0, addr: 10.20.255.1, outside: eth2}
    nat_gateways:               # Name tag -> the NAT gateway node, its port on the VPC router, and its address
      natgw-a: {node: natgw, router_port: eth2, addr: 10.20.1.20}   # (moto 5.2.7 picks one outside the subnet)
      # on a node that does other work (a zone host): in a VRF of its own, by VLAN ports (<parent>.<VLAN id>, id 100
      # or more) that cloudsync adds on the VPC router and the node (edge.py)
      natgw-z: {node: za, router_port: eth1.240, port: br0.240, vrf: natgw, addr: 10.20.240.20}
    peerings:                   # Name tag -> each side's port and address on the peering link
      pcx-ab: {vpc-a: {port: eth7, addr: 10.255.12.0}, vpc-b: {port: eth2, addr: 10.255.12.1}}
    transit_gateways:           # Name tag -> the hub node (pyite/frr: VPN tunnels use strongSwan and BGP)
      tgw: {node: hub}
    attachments:                # Name tag of the attachment or of the attached VPC -> the router-hub link
      vpc-b: {router_port: eth8, router_addr: 10.255.1.0, hub_port: eth1, hub_addr: 10.255.1.1}
    vpn_connections:            # Name tag of the VPN or its customer gateway -> the hub's outside port (or one per
                                # tunnel, `port` in the tunnel), two tunnels
      dc: {port: eth9, tunnels: [{addr: 203.0.113.11}, {addr: 203.0.113.12, inside: 169.254.20.4/30, psk: lab-key}]}
    # sync2:net
    regions: [us-east-1, us-west-2]   # every region cloudsync reads (default: CLOUDSYNC_REGION, us-east-1)
    tgw_peerings:               # Name tag of the TGW peering attachment (or none: found by its two TGWs' Name tags)
      east-west: {tgw: {port: eth5, addr: 10.255.200.0}, tgw-west: {port: eth5, addr: 10.255.200.1}}
    egress_only_internet_gateways:    # Name tag -> the gateway node and its link; IPv6 next hops are fe80::1 (the
      eigw-a: {node: eigw, router_port: eth9, port: eth1, outside: eth2}   # VPC router side) and fe80::2 (gateway)
"""
from __future__ import annotations

import os

import yaml

PATH = os.environ.get("CLOUDSYNC_MAP", "/etc/pyite/cloudsync.yaml")
SECTIONS = ("vpcs", "nodes", "internet_gateways", "nat_gateways", "peerings", "transit_gateways", "attachments",
            "vpn_connections")
SECTIONS += ("regions", "tgw_peerings", "egress_only_internet_gateways")      # sync2:net
SECTIONS += ("load_balancers", "gwlb_endpoints")      # sync2:inspect: lb.py documents both
SECTIONS += ("dns", "resolvers", "resolver_endpoints", "vpc_endpoints")      # sync2:dns: dns.py and endpoints.py document them


def load(path: str = PATH) -> dict:
    with open(path) as f:
        m = yaml.safe_load(f) or {}
    unknown = set(m) - set(SECTIONS)
    if unknown:
        raise ValueError(f"{path}: unknown sections {sorted(unknown)} (known: {', '.join(SECTIONS)})")
    return {k: m.get(k) or {} for k in SECTIONS}
