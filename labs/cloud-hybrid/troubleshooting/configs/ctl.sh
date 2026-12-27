#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and Kestrel Water's cloud code as it is today:
# /root/cloud, one VPC with a VM, a transit gateway the VPC is attached to, the site-to-site VPN and the changes
# made since, applied once.
ip addr replace 10.250.0.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

mkdir -p /root/cloud
cat > /root/cloud/providers.tf <<'TF'
# The AWS provider, talking to the lab's own API (moto on api, port 5000) instead of AWS. The keys are
# placeholders moto accepts; the skip_ settings stop the provider from asking AWS who you are.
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
  endpoints {
    ec2 = "http://api:5000"
    sts = "http://api:5000"
  }
}
TF
cat > /root/cloud/network.tf <<'TF'
# One VPC with one subnet and one VM's network interface (app1, 10.20.1.10). The tag pyite:node names the lab
# node that plays the VM.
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
    description = "ping and the web service from the data center"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["192.168.0.0/16"]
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

# The subnet's route table: the data center's ranges go to the transit gateway.
resource "aws_route_table" "app" {
  vpc_id = aws_vpc.app.id
  tags   = { Name = "rt-app" }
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
# The transit gateway (AS 64512, its default) with one route table of our own, tgw-rt, instead of the default
# one. The VPC is attached, associated with tgw-rt (its traffic is looked up there) and propagates its range
# into it.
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

cat > /root/cloud/vpn.tf <<'TF'
# The data center's VPN router, as the cloud knows it: its public address and its AS
resource "aws_customer_gateway" "dc" {
  bgp_asn    = 65010
  ip_address = "198.51.100.10"
  type       = "ipsec.1"
  tags       = { Name = "dc" }
}

# A site-to-site VPN connection on the transit gateway: two tunnels, dynamic routing (BGP)
resource "aws_vpn_connection" "dc" {
  customer_gateway_id = aws_customer_gateway.dc.id
  transit_gateway_id  = aws_ec2_transit_gateway.tgw.id
  type                = "ipsec.1"
  tags                = { Name = "vpn-dc" }
}

resource "aws_ec2_transit_gateway_route_table_association" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF
cat > /root/cloud/meters.tf <<'TF'
# CHG-2431, Dec 14: the meter-data platform moves into vpc-app, in a range of its own (10.21.0.0/16), with its
# first server, meter1 (10.21.1.10). The billing application in the data center reads from it.
resource "aws_vpc_ipv4_cidr_block_association" "meters" {
  vpc_id     = aws_vpc.app.id
  cidr_block = "10.21.0.0/16"
}

resource "aws_subnet" "meters" {
  vpc_id     = aws_vpc_ipv4_cidr_block_association.meters.vpc_id
  cidr_block = "10.21.1.0/24"
  tags       = { Name = "meters" }
}

resource "aws_security_group" "meters" {
  name   = "meters"
  vpc_id = aws_vpc.app.id
  ingress {
    description = "ping and the web service from the data center"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["192.168.0.0/16"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "meter1" {
  subnet_id       = aws_subnet.meters.id
  private_ips     = ["10.21.1.10"]
  security_groups = [aws_security_group.meters.id]
  tags            = { Name = "meter1", "pyite:node" = "meter1" }
}

resource "aws_route_table_association" "meters" {
  subnet_id      = aws_subnet.meters.id
  route_table_id = aws_route_table.app.id
}
TF
cat > /root/cloud/routes.tf <<'TF'
# CHG-2417, Nov 18 (circuit outage at both locations, P2): the data center's LAN through the VPN, so the billing
# application keeps reaching the meter-reading database. Applied by the on-call engineer.
resource "aws_ec2_transit_gateway_route" "dc_lan" {
  destination_cidr_block         = "192.168.10.0/24"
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

# The Direct Connect side, which moto has no API for: what the cloud's console shows for each transit virtual
# interface (VIF) once the circuit is ordered and the cross-connect is in, as a file you would download.
mkdir -p /root/cloud/dx
for n in 1 2; do cat > /root/cloud/dx/vif-dc-$n.txt <<TXT
# transit virtual interface vif-dc-$n at Direct Connect location $n, on the cross-connect to onprem2 (port eth$n)
# (the cloud's side is built by the lab: there is no Direct Connect API in this lab's cloud)
VLAN                      10$n
your router's address     169.254.10$n.2/30
the cloud's address       169.254.10$n.1
your AS                   65010
the cloud's AS            64513   (the Direct Connect gateway's)
BGP MD5 key               dx-lab-key-10$n
BFD                       enabled on the cloud's side (300 ms, multiplier 3)
prefixes the cloud sends  the Direct Connect gateway's allowed prefixes (dx-gateway on ctl)
TXT
done

# dx-gateway: the Direct Connect gateway's association with the transit gateway, the part of the console moto has no
# API for. Its allowed prefixes are what the cloud announces to you over the transit VIFs (AWS: the association's
# allowed prefixes, `aws directconnect update-direct-connect-gateway-association`, or `allowed_prefixes` of
# aws_dx_gateway_association in OpenTofu). The list is served on the control network to hub, which applies it.
mkdir -p /srv/dxgw
[ -s /srv/dxgw/allowed-prefixes ] || echo 10.20.0.0/16 > /srv/dxgw/allowed-prefixes
cat > /usr/local/bin/dx-gateway <<'SH'
#!/opt/pyite/venv/bin/python3
"""dx-gateway [show] | allow <cidr> | remove <cidr>: the Direct Connect gateway dxgw-kestrel (AS 64513) and the allowed
prefixes of its association with the transit gateway tgw."""
import ipaddress, sys
F = "/srv/dxgw/allowed-prefixes"
cur = [l.strip() for l in open(F) if l.strip()]
args = sys.argv[1:] or ["show"]
if args[0] in ("allow", "remove") and len(args) == 2:
    try:
        net = str(ipaddress.ip_network(args[1], strict=True))
    except ValueError as e:
        sys.exit(f"dx-gateway: {args[1]}: not a prefix ({e})")
    if net.startswith("0.") or ipaddress.ip_network(net).version != 4:
        sys.exit("dx-gateway: this lab's gateway takes IPv4 prefixes only")
    if args[0] == "allow" and net not in cur:
        cur.append(net)
    if args[0] == "remove":
        cur = [c for c in cur if c != net]
    open(F + ".new", "w").write("".join(c + "\n" for c in cur))
    import os; os.replace(F + ".new", F)
    print("association updating: hub applies the list within a few seconds")
elif args[0] != "show":
    sys.exit(__doc__)
print("Direct Connect gateway dxgw-kestrel, AS 64513, associated with transit gateway tgw")
print("allowed prefixes (announced to you over every transit VIF):")
for c in cur:
    print("  " + c)
SH
chmod 755 /usr/local/bin/dx-gateway
setsid nohup /opt/pyite/venv/bin/python3 -m http.server 8079 --bind 10.250.0.10 --directory /srv/dxgw \
  >/var/log/dxgw-http.log 2>&1 < /dev/null &

# cloud-show: what the cloud's API holds, in a few lines (the lab's stand-in for the AWS CLI's describe- calls)
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show vpn | tgw | routes: what the lab's cloud API (moto on api) holds for VPN connections, the transit
gateway's attachments, or the static routes in each transit gateway route table."""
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

# the lab's start: the code above, applied once (api answers within a few seconds of starting)
for i in $(seq 1 90); do curl -s -o /dev/null http://api:5000/ 2>/dev/null && break; sleep 1; done
cd /root/cloud && tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  && tofu apply -auto-approve -input=false -no-color >>/var/log/cloud-init.log 2>&1
touch /root/cloud/.ready
