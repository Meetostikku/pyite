#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and the code the series starts from:
# /root/cloud, Pellmoor Freight's network as the team left it after last night's change: four VPCs on one transit
# gateway, prod and dev apart in rt-spokes, and the spokes' Internet traffic through vpc-egress's NAT gateway.
ip addr replace 10.250.0.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

mkdir -p /root/cloud
# lab-provider REGION [ALIAS]: prints the provider block every AWS provider in this lab uses, so a second Region's
# provider can't drift from the first. The keys are placeholders moto accepts; the skip_ settings stop the provider
# from asking AWS who you are; max_retries = 1 makes a call moto can't answer fail fast instead of retrying.
cat > /usr/local/bin/lab-provider <<'SH'
#!/bin/sh
alias_line=""
[ -n "$2" ] && alias_line="  alias                       = \"$2\"
"
cat <<PROVIDER
provider "aws" {
${alias_line}  region                      = "$1"
  access_key                  = "pyite"
  secret_key                  = "pyite"
  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  max_retries                 = 1
  endpoints {
    ec2 = "http://api:5000"
    sts = "http://api:5000"
  }
}
PROVIDER
SH
chmod +x /usr/local/bin/lab-provider
{ cat <<'TF'
# The AWS provider, talking to the lab's own API (moto on api, port 5000) instead of AWS (lab-provider prints it).
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }
}

TF
  lab-provider us-east-1; } > /root/cloud/providers.tf
cat > /root/cloud/network.tf <<'TF'
# Three spoke VPCs with one subnet and one VM's network interface each. The tag pyite:node names the lab node
# that plays the VM.
locals {
  spokes = {
    prod   = { cidr = "10.1.0.0/16", subnet = "10.1.1.0/24", vm = "prod1", ip = "10.1.1.10" }
    dev    = { cidr = "10.2.0.0/16", subnet = "10.2.1.0/24", vm = "dev1", ip = "10.2.1.10" }
    shared = { cidr = "10.3.0.0/16", subnet = "10.3.1.0/24", vm = "shared1", ip = "10.3.1.10" }
  }
}

resource "aws_vpc" "spoke" {
  for_each   = local.spokes
  cidr_block = each.value.cidr
  tags       = { Name = "vpc-${each.key}" }
}

resource "aws_subnet" "spoke" {
  for_each   = local.spokes
  vpc_id     = aws_vpc.spoke[each.key].id
  cidr_block = each.value.subnet
  tags       = { Name = each.key }
}

# ping and the web service from the company's own ranges (the VPCs and the data center); everything out
resource "aws_security_group" "spoke" {
  for_each = local.spokes
  name     = "vm-${each.key}"
  vpc_id   = aws_vpc.spoke[each.key].id
  ingress {
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["10.0.0.0/8", "192.168.0.0/16"]
  }
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8", "192.168.0.0/16"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "vm" {
  for_each        = local.spokes
  subnet_id       = aws_subnet.spoke[each.key].id
  private_ips     = [each.value.ip]
  security_groups = [aws_security_group.spoke[each.key].id]
  tags            = { Name = each.value.vm, "pyite:node" = each.value.vm }
}

# Each spoke subnet's route table: the company's other ranges go to the transit gateway.
resource "aws_route_table" "spoke" {
  for_each = local.spokes
  vpc_id   = aws_vpc.spoke[each.key].id
  tags     = { Name = "rt-${each.key}" }
  # the spokes' Internet traffic goes to the transit gateway, and on through vpc-egress
  dynamic "route" {
    for_each = contains(["prod"], each.key) ? ["0.0.0.0/0"] : []
    content {
      cidr_block         = route.value
      transit_gateway_id = aws_ec2_transit_gateway.tgw.id
    }
  }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
  route {
    cidr_block         = "192.168.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "spoke" {
  for_each       = local.spokes
  subnet_id      = aws_subnet.spoke[each.key].id
  route_table_id = aws_route_table.spoke[each.key].id
}

# The egress VPC: a small subnet for its transit gateway attachment, and a public subnet for a NAT gateway
# later. No VM.
resource "aws_vpc" "egress" {
  cidr_block = "10.4.0.0/16"
  tags       = { Name = "vpc-egress" }
}

resource "aws_subnet" "egress_tgw" {
  vpc_id     = aws_vpc.egress.id
  cidr_block = "10.4.0.0/28"
  tags       = { Name = "egress-tgw" }
}

resource "aws_subnet" "egress_public" {
  vpc_id     = aws_vpc.egress.id
  cidr_block = "10.4.1.0/24"
  tags       = { Name = "egress-public" }
}
TF
cat > /root/cloud/transit.tf <<'TF'
# The transit gateway (AS 64512) with two route tables of our own: rt-spokes looks up prod's and dev's packets,
# tgw-rt everyone else's. Every VPC propagates its range into tgw-rt; rt-spokes learns only shared's (segments.tf).
resource "aws_ec2_transit_gateway" "tgw" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  amazon_side_asn                 = 64512
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
}

resource "aws_ec2_transit_gateway_route_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt" }
}

locals {
  attached = merge(
    { for k, v in local.spokes : k => { vpc = aws_vpc.spoke[k].id, subnet = aws_subnet.spoke[k].id } },
    { egress = { vpc = aws_vpc.egress.id, subnet = aws_subnet.egress_tgw.id } },
  )
}

resource "aws_ec2_transit_gateway_vpc_attachment" "vpc" {
  for_each           = local.attached
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = each.value.vpc
  subnet_ids         = [each.value.subnet]
  tags               = { Name = "vpc-${each.key}" }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpc" {
  for_each                       = local.attached
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc[each.key].id
  transit_gateway_route_table_id = contains(["prod", "dev"], each.key) ? aws_ec2_transit_gateway_route_table.spokes.id : aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpc" {
  for_each                       = local.attached
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc[each.key].id
  transit_gateway_route_table_id = each.key == "dev" ? aws_ec2_transit_gateway_route_table.spokes.id : aws_ec2_transit_gateway_route_table.main.id
}
TF

cat > /root/cloud/segments.tf <<'TF'
# rt-spokes: the table prod's and dev's packets are looked up in. It learns shared's range only, so prod and dev
# have no route to each other; the default route sends their Internet traffic to vpc-egress, and the blackhole
# keeps that default route from carrying traffic between the spokes.
resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "rt-spokes" }
}

resource "aws_ec2_transit_gateway_route_table_propagation" "spokes_shared" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["shared"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.vpc["egress"].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route" "spokes_no_10" {
  destination_cidr_block         = "10.0.0.0/8"
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# the old services subnet in the data center, retired last night
resource "aws_ec2_transit_gateway_route" "spokes_old_services" {
  destination_cidr_block         = "10.3.1.0/24"
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}
TF
cat > /root/cloud/egress.tf <<'TF'
resource "aws_internet_gateway" "egress" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "igw-egress" }
}

# the public address the Internet will see for every spoke
resource "aws_eip" "natgw" {
  domain = "vpc"
  tags   = { Name = "eip-natgw-egress" }
}

resource "aws_nat_gateway" "egress" {
  timeouts {
    create = "3m"
    delete = "3m"
  }
  connectivity_type = "public"
  allocation_id     = aws_eip.natgw.id
  subnet_id         = aws_subnet.egress_public.id
  tags              = { Name = "natgw-egress" }
  depends_on        = [aws_internet_gateway.egress]
}

# where the transit gateway's traffic lands in vpc-egress: everything to the NAT gateway
resource "aws_route_table" "egress_tgw" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "rt-egress-tgw" }
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.egress.id
  }
}

resource "aws_route_table_association" "egress_tgw" {
  subnet_id      = aws_subnet.egress_tgw.id
  route_table_id = aws_route_table.egress_tgw.id
}

# the NAT gateway's subnet: the Internet through the internet gateway, the replies to the spokes back to the hub
resource "aws_route_table" "egress_public" {
  vpc_id = aws_vpc.egress.id
  tags   = { Name = "rt-egress-pub" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.egress.id
  }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "egress_public" {
  subnet_id      = aws_subnet.egress_public.id
  route_table_id = aws_route_table.egress_public.id
}

output "egress_public_ip" {
  value = aws_eip.natgw.public_ip
}
TF

# cloud-show: what the cloud's API holds, in a few lines (the lab's stand-in for the AWS CLI's describe- calls)
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show vpn | tgw | routes [table]: what the lab's cloud API (moto on api) holds for VPN connections, the transit
gateway's attachments, or its route tables' routes."""
import sys
import boto3
e = boto3.client("ec2", endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
                 aws_secret_access_key="pyite")
def name(o):
    return next((t["Value"] for t in o.get("Tags", []) if t["Key"] == "Name"), "")
what = sys.argv[1] if len(sys.argv) > 1 else "vpn"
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
    # cloud-show routes [table]: each transit gateway route table's routes as the API lists them (search-
    # transit-gateway-routes): destination, type (static or propagated), state (active or blackhole), attachment
    want = sys.argv[2] if len(sys.argv) > 2 else ""
    for rid, rn in rts.items():
        if want and want not in (rid, rn):
            continue
        print(f"{rn} ({rid}):")
        rs = e.search_transit_gateway_routes(TransitGatewayRouteTableId=rid,
                                             Filters=[{"Name": "state", "Values": ["active", "blackhole"]}])["Routes"]
        for r in sorted(rs, key=lambda x: x.get("DestinationCidrBlock", "")):
            ta = r.get("TransitGatewayAttachments") or []
            ta = [ta] if isinstance(ta, dict) else ta
            to = ", ".join(f"{x.get('TransitGatewayAttachmentId')} ({x.get('ResourceType')})" for x in ta) or "-"
            print(f"  {r.get('DestinationCidrBlock'):18} {r.get('Type', ''):10} {r.get('State', ''):9} {to}")
        if not rs:
            print("  (no routes)")
else:
    for a in atts:
        aid = a["TransitGatewayAttachmentId"]
        print(f"{aid} {a['ResourceType']} {a['ResourceId']}: associated with {tables(aid, 'assoc')}; "
              f"propagates to {tables(aid, 'prop')}")
SH
chmod 755 /usr/local/bin/cloud-show

# the start: the code above, applied once. Every step is bounded, so a start that can't finish says so in
# well under the 10 minutes a silent deploy is allowed (api answers within a few seconds of starting).
echo "pyite-start: waiting for the cloud API on api:5000 (at most 90 s)"
SECONDS=0
until curl -s -m 2 -o /dev/null http://api:5000/ 2>/dev/null; do
  [ "$SECONDS" -ge 90 ] && { echo "pyite-start: api did not answer in 90 s"; exit 1; }
  sleep 1
done
cd /root/cloud || exit 1
echo "pyite-start: tofu init (at most 120 s)"
timeout -k 30 120 tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu init failed or took over 120 s (see /var/log/cloud-init.log)"; exit 1; }
echo "pyite-start: tofu apply of the start code (at most 300 s)"  # leak-ok: 300 (the start apply's time limit)
timeout -k 30 300 tofu apply -no-color -input=false -auto-approve >>/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu apply did not finish in 300 s (see /var/log/cloud-init.log)"; exit 1; }
touch /root/cloud/.ready
echo "pyite-start: ready"
