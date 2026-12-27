#!/bin/bash
# ctl: your controller for the AWS side. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline
# mirror), pointed at the AWS side's API on api (moto). This script gives ctl its address and the code as the series
# cloud-multicloud-net leaves it after cloud-to-cloud and mtu-path, plus the meter database the data team added
# since: /root/cloud with vpc-app (subnets app and data, app1 and db1), the transit gateway, the data center's VPN
# and Azure's VPN, applied once. The Azure side has no API here: it is built by hand on azgw and azdns.
ip addr replace 10.250.0.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

mkdir -p /root/cloud /root/answers
cat > /root/cloud/providers.tf <<'TF'
# The AWS provider, talking to the lab's own API (moto on api, port 5000) instead of AWS. The keys are
# placeholders moto accepts; the skip_ settings stop the provider from asking AWS who you are; max_retries = 1
# makes a call moto can't answer fail fast instead of retrying.
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "pyite"
  secret_key                  = "pyite"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  max_retries                 = 1
  s3_use_path_style           = true
  endpoints {
    ec2 = "http://api:5000"
    s3  = "http://api:5000"
    sts = "http://api:5000"
  }
}
TF
cat > /root/cloud/network.tf <<'TF'
# vpc-app: subnet app with app1 (10.20.1.10), subnet data with db1 (10.20.2.20, the meter database). The tag
# pyite:node names the lab node that plays each VM.
resource "aws_vpc" "app" {
  cidr_block = "10.20.0.0/16"
  tags       = { Name = "vpc-app" }
}

resource "aws_subnet" "app" {
  vpc_id     = aws_vpc.app.id
  cidr_block = "10.20.1.0/24"
  tags       = { Name = "app" }
}

resource "aws_security_group" "app" {
  name   = "app"
  vpc_id = aws_vpc.app.id
  ingress {
    description = "ping from the data center"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  ingress {
    description = "the web service from the data center"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  ingress {
    description = "ping from Azure vnet-hub"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  ingress {
    description = "the web service from Azure vnet-hub"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "app1" {
  subnet_id       = aws_subnet.app.id
  private_ips     = ["10.20.1.10"]
  security_groups = [aws_security_group.app.id]
  tags            = { Name = "app1", "pyite:node" = "app1" }
}

# The subnet's route table: the data center's ranges and Azure's vnet-hub go to the transit gateway.
resource "aws_route_table" "app" {
  vpc_id = aws_vpc.app.id
  tags   = { Name = "rt-app" }
  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
  route {
    cidr_block         = "192.168.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "app" {
  subnet_id      = aws_subnet.app.id
  route_table_id = aws_route_table.app.id
}
TF
cat > /root/cloud/transit.tf <<'TF'
# The transit gateway (AS 64512) with one route table of our own, tgw-rt, instead of the default one. The VPC is
# attached, associated with tgw-rt (its traffic is looked up there) and propagates its range into it.
resource "aws_ec2_transit_gateway" "tgw" {
  amazon_side_asn                 = 64512
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
}

resource "aws_ec2_transit_gateway_route_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "app" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.app.id
  subnet_ids         = [aws_subnet.app.id]
  tags               = { Name = "vpc-app" }
}

resource "aws_ec2_transit_gateway_route_table_association" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cat > /root/cloud/data.tf <<'TF'
# CHG-2502 (data team, Dec 18): the meter database's own subnet, data, with its own route table and security group.
# The meter-analytics service in Azure (vnet-hub) and the data center's servers and monitoring use the database.
resource "aws_subnet" "data" {
  vpc_id     = aws_vpc.app.id
  cidr_block = "10.20.2.0/24"
  tags       = { Name = "data" }
}

resource "aws_route_table" "data" {
  vpc_id = aws_vpc.app.id
  tags   = { Name = "rt-data" }
  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
  route {
    cidr_block         = "192.168.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_security_group" "db" {
  name   = "db"
  vpc_id = aws_vpc.app.id
  ingress {
    description = "ping from the data center (monitoring)"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  ingress {
    description = "ping from Azure vnet-hub"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  ingress {
    description = "the database from the app subnet"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = ["10.20.1.0/24"]
  }
  ingress {
    description = "the database from the data center"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  ingress {
    description = "the database from the meter-analytics service in Azure"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    cidr_blocks = ["10.30.0.0/24"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "db1" {
  subnet_id       = aws_subnet.data.id
  private_ips     = ["10.20.2.20"]
  security_groups = [aws_security_group.db.id]
  tags            = { Name = "db1", "pyite:node" = "db1" }
}
TF
cat > /root/cloud/vpn-azure.tf <<'TF'
# Azure's VPN gateway, instance 0, as the AWS side knows it (cloud-multicloud-net-cloud-to-cloud): its public
# address and Azure's AS, a VPN connection on the transit gateway with two tunnels and BGP, and its attachment
# associated with tgw-rt and propagating to it
resource "aws_customer_gateway" "azure" {
  bgp_asn    = 65515
  ip_address = "192.0.2.10"
  type       = "ipsec.1"
  tags       = { Name = "azure" }
}

resource "aws_vpn_connection" "azure" {
  customer_gateway_id = aws_customer_gateway.azure.id
  transit_gateway_id  = aws_ec2_transit_gateway.tgw.id
  type                = "ipsec.1"
  tags                = { Name = "vpn-azure" }
}

resource "aws_ec2_transit_gateway_route_table_association" "azure" {
  transit_gateway_attachment_id  = aws_vpn_connection.azure.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "azure" {
  transit_gateway_attachment_id  = aws_vpn_connection.azure.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cat > /root/cloud/vpn-dc.tf <<'TF'
# The data center's VPN (cloud-hybrid-dc-vpn-two-tunnels): its router as the cloud knows it, a VPN connection on the
# transit gateway with two tunnels and BGP, and its attachment associated with tgw-rt and propagating to it.
resource "aws_customer_gateway" "dc" {
  bgp_asn    = 65010
  ip_address = "198.51.100.10"
  type       = "ipsec.1"
  tags       = { Name = "dc" }
}

resource "aws_vpn_connection" "dc" {
  customer_gateway_id = aws_customer_gateway.dc.id
  transit_gateway_id  = aws_ec2_transit_gateway.tgw.id
  type                = "ipsec.1"
  tags                = { Name = "vpn-dc" }
}

resource "aws_ec2_transit_gateway_route_table_association" "dc" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "dc" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF

# vpn-config [VPN id]: the configuration file the cloud offers for a VPN connection ("Download configuration" in
# AWS's console), as cloudsync writes it. Without an id: every VPN connection the API has, and the file of each.
cat > /usr/local/bin/vpn-config <<'SH'
#!/bin/sh
ids=${1:-$(/opt/pyite/venv/bin/python3 -c '
import boto3
e = boto3.client("ec2", endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
                 aws_secret_access_key="pyite")
print(" ".join(v["VpnConnectionId"] for v in e.describe_vpn_connections()["VpnConnections"]
               if v["State"] != "deleted"))')}
[ -n "$ids" ] || { echo "no VPN connections yet"; exit 1; }
for id in $ids; do curl -fsS "http://api:5001/files/$id.txt" || echo "$id: no configuration yet (cloudsync makes it within 2 s)"; done
SH
chmod 755 /usr/local/bin/vpn-config

# cloud-show: what the AWS side's API holds, in a few lines (the lab's stand-in for the AWS CLI's describe- calls)
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show vpn | tgw | routes | rt | subnets | sg | allows <group> <tcp|udp|icmp> <port> <source address>: what the
lab's cloud API (moto on api) holds for VPN connections, the transit gateway's attachments, the static routes in each
transit gateway route table, the VPC route tables, the subnets with the route table each one uses, or the security
groups; allows answers whether a security group's inbound rules admit one connection, and by which rule."""
import ipaddress
import sys
import boto3
e = boto3.client("ec2", endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
                 aws_secret_access_key="pyite")
def name(o):
    return next((t["Value"] for t in o.get("Tags", []) if t["Key"] == "Name"), "")
what = sys.argv[1] if len(sys.argv) > 1 else "vpn"
if what == "rt":
    for t in e.describe_route_tables()["RouteTables"]:
        subs = [a.get("SubnetId") for a in t.get("Associations", []) if a.get("SubnetId")]
        main = " (the VPC's main route table)" if any(a.get("Main") for a in t.get("Associations", [])) else ""
        print(f"{t['RouteTableId']} {name(t) or '(no name)'}{main} on {t['VpcId']}, subnets: {', '.join(subs) or 'none'}")
        for r in t.get("Routes", []):
            tgt = r.get("TransitGatewayId") or r.get("GatewayId") or r.get("NatGatewayId") or \
                  r.get("VpcPeeringConnectionId") or r.get("NetworkInterfaceId") or "?"
            print(f"  {r.get('DestinationCidrBlock', r.get('DestinationPrefixListId', '?')):18} -> {tgt} ({r.get('State', '')})")
    sys.exit(0)
if what == "subnets":
    # as a console's subnet page shows it: the route table a subnet uses, explicit or the VPC's main one
    tables = e.describe_route_tables()["RouteTables"]
    for sn in e.describe_subnets()["Subnets"]:
        rt = next((t for t in tables for a in t.get("Associations", []) if a.get("SubnetId") == sn["SubnetId"]), None)
        rt = rt or next((t for t in tables if t["VpcId"] == sn["VpcId"]
                         and any(a.get("Main") for a in t.get("Associations", []))), {})
        print(f"{name(sn) or '(no name)'} {sn['SubnetId']} {sn['CidrBlock']} on {sn['VpcId']}: route table "
              f"{rt.get('RouteTableId', '?')} {name(rt) or '(no name)'}")
    sys.exit(0)
if what == "allows":
    # a small reachability question for one security group: does an inbound rule admit this connection?
    if len(sys.argv) != 6:
        sys.exit("usage: cloud-show allows <security group name> <tcp|udp|icmp> <port, or - for icmp> <source address>")
    gname, proto, port, src = sys.argv[2:]
    g = next((g for g in e.describe_security_groups()["SecurityGroups"] if g["GroupName"] == gname), None)
    if not g:
        sys.exit(f"no security group named {gname}")
    num = {"tcp": "6", "udp": "17", "icmp": "1"}.get(proto, proto)
    for p in g.get("IpPermissions", []):
        pp = str(p.get("IpProtocol"))
        if pp not in ("-1", proto, num):
            continue
        if pp != "-1" and proto != "icmp" and not (p.get("FromPort", 0) <= int(port) <= p.get("ToPort", 65535)):
            continue
        for r in p.get("IpRanges", []):
            if ipaddress.ip_address(src) in ipaddress.ip_network(r["CidrIp"]):
                print(f"allowed: {g['GroupId']} ({gname}) inbound {proto} {p.get('FromPort')}-{p.get('ToPort')} "
                      f"from {r['CidrIp']} ({r.get('Description', '')})")
                sys.exit(0)
    print(f"not allowed: no inbound rule of {g['GroupId']} ({gname}) admits {proto} {port} from {src}")
    sys.exit(1)
if what == "sg":
    for g in e.describe_security_groups()["SecurityGroups"]:
        if g["GroupName"] == "default":
            continue
        print(f"{g['GroupId']} {g['GroupName']} on {g.get('VpcId')}")
        for key, way in (("IpPermissions", "inbound "), ("IpPermissionsEgress", "outbound")):
            for p in g.get(key, []):
                proto = {"-1": "all", "6": "tcp", "17": "udp", "1": "icmp"}.get(str(p.get("IpProtocol")), p.get("IpProtocol"))
                ports = "" if proto in ("all",) else f" {p.get('FromPort')}-{p.get('ToPort')}"
                peers = [r["CidrIp"] for r in p.get("IpRanges", [])] + [x["GroupId"] for x in p.get("UserIdGroupPairs", [])]
                print(f"  {way} {proto}{ports} {'source' if way.startswith('in') else 'destination'} {', '.join(peers)}")
    sys.exit(0)
rts = {r["TransitGatewayRouteTableId"]: name(r) or r["TransitGatewayRouteTableId"]
       for r in e.describe_transit_gateway_route_tables()["TransitGatewayRouteTables"]}
atts = e.describe_transit_gateway_attachments()["TransitGatewayAttachments"]
def tables(aid, kind):
    out = []
    for rid, rn in rts.items():
        call = (e.get_transit_gateway_route_table_associations if kind == "assoc"
                else e.get_transit_gateway_route_table_propagations)
        key = "Associations" if kind == "assoc" else "TransitGatewayRouteTablePropagations"
        if any(x["TransitGatewayAttachmentId"] == aid for x in call(TransitGatewayRouteTableId=rid)[key]):
            out.append(rn)
    return ", ".join(out) or "none"
if what == "vpn":
    cgws = {c["CustomerGatewayId"]: c for c in e.describe_customer_gateways()["CustomerGateways"]}
    vpns = [v for v in e.describe_vpn_connections()["VpnConnections"] if v["State"] != "deleted"]
    if not vpns:
        print("no VPN connections")
    for v in vpns:
        c = cgws.get(v.get("CustomerGatewayId"), {})
        a = next((x for x in atts if x["ResourceType"] == "vpn" and x["ResourceId"] == v["VpnConnectionId"]), {})
        aid = a.get("TransitGatewayAttachmentId", "")
        print(f"{v['VpnConnectionId']} {v['State']}: customer gateway {name(c) or c.get('CustomerGatewayId')} "
              f"{c.get('IpAddress')} AS {c.get('BgpAsn')}, on {v.get('TransitGatewayId') or v.get('VpnGatewayId')}")
        if aid:
            print(f"  attachment {aid}: associated with {tables(aid, 'assoc')}; propagates to {tables(aid, 'prop')}")
elif what == "routes":
    # the API holds static routes only: what an attachment propagates is learned on the hub (show ip route vrf ...)
    kinds = {a["TransitGatewayAttachmentId"]: f"{a['ResourceType']} {a['ResourceId']}" for a in atts}
    for rid, rn in rts.items():
        rs = e.search_transit_gateway_routes(TransitGatewayRouteTableId=rid,
                                             Filters=[{"Name": "type", "Values": ["static"]}])["Routes"]
        if not rs:
            print(f"{rn}: no static routes")
        for r in rs:
            ta = r.get("TransitGatewayAttachments") or []
            ta = [ta] if isinstance(ta, dict) else ta
            aid = (ta[0] if ta else {}).get("TransitGatewayAttachmentId", "")
            print(f"{rn}: {r['DestinationCidrBlock']} static {r.get('State')} -> "
                  + (f"{aid} ({kinds.get(aid, '?')})" if aid else "blackhole"))
else:
    for a in atts:
        aid = a["TransitGatewayAttachmentId"]
        print(f"{aid} {a['ResourceType']} {a['ResourceId']}: associated with {tables(aid, 'assoc')}; "
              f"propagates to {tables(aid, 'prop')}")
SH
chmod 755 /usr/local/bin/cloud-show


# the series' start: the code above, applied once (api answers within a few seconds of starting)
echo "pyite-start: waiting for the cloud API on api:5000 (at most 90 s)"
end=$((SECONDS+90)); until curl -s -m 3 -o /dev/null http://api:5000/; do [ $SECONDS -ge $end ] && { echo "pyite-start: api did not answer in 90 s"; exit 1; }; sleep 1; done
cd /root/cloud || exit 1
echo "pyite-start: tofu init (at most 120 s)"
timeout -k 30 120 tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu init failed or took over 120 s (see /var/log/cloud-init.log)"; exit 1; }
echo "pyite-start: tofu apply of the start code (at most 300 s)"  # leak-ok: 300 (the start apply's time limit)
timeout -k 30 300 tofu apply -no-color -input=false -auto-approve >>/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu apply did not finish in 300 s (see /var/log/cloud-init.log)"; exit 1; }
touch /root/cloud/.ready
echo "pyite-start: ready"
