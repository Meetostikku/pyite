#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and the code the series starts from:
# /root/cloud, Fenwick Pay's three VPCs (web, app, inspection) with their VMs and appliances, and a transit gateway
# the web and app VPCs are attached to, applied once.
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
  max_retries                 = 1
  endpoints {
    ec2   = "http://api:5000"
    elbv2 = "http://api:5000"
    logs  = "http://api:5000"
    iam   = "http://api:5000"
    sts   = "http://api:5000"
  }
}
TF
cat > /root/cloud/web.tf <<'TF'
# vpc-web: the public web tier. web1 serves the payment pages from subnet web-a; its elastic IP address,
# 198.51.100.10, is how the Internet reaches it. The sensor (subnet tools-a) belongs to the security team.
resource "aws_vpc" "web" {
  cidr_block = "10.30.0.0/16"
  tags       = { Name = "vpc-web" }
}

resource "aws_subnet" "web_a" {
  vpc_id            = aws_vpc.web.id
  cidr_block        = "10.30.1.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "web-a" }
}

resource "aws_subnet" "tools_a" {
  vpc_id            = aws_vpc.web.id
  cidr_block        = "10.30.9.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "tools-a" }
}

resource "aws_internet_gateway" "web" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "igw-web" }
}

resource "aws_security_group" "web" {
  name   = "web"
  vpc_id = aws_vpc.web.id
  ingress {
    description = "the web pages, from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "ping, from anywhere"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# The tag pyite:node names the lab node that plays the VM behind this network interface.
resource "aws_network_interface" "web1" {
  subnet_id       = aws_subnet.web_a.id
  private_ips     = ["10.30.1.10"]
  security_groups = [aws_security_group.web.id]
  tags            = { Name = "web1", "pyite:node" = "web1" }
}

# The elastic IP address. In AWS, `address` is only for a range you bring to AWS yourself (BYOIP); the lab names
# the address so its tests and notes can use it.
resource "aws_eip" "web1" {
  domain            = "vpc"
  address           = "198.51.100.10"
  network_interface = aws_network_interface.web1.id
  tags              = { Name = "web1" }
}

resource "aws_route_table" "web" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-web" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.web.id
  }
  route {
    cidr_block         = "10.40.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "web_a" {
  subnet_id      = aws_subnet.web_a.id
  route_table_id = aws_route_table.web.id
}

resource "aws_security_group" "sensor" {
  name   = "sensor"
  vpc_id = aws_vpc.web.id
  ingress {
    description = "mirrored packets (VXLAN) from the VPC"
    from_port   = 4789
    to_port     = 4789
    protocol    = "udp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "sensor" {
  subnet_id       = aws_subnet.tools_a.id
  private_ips     = ["10.30.9.10"]
  security_groups = [aws_security_group.sensor.id]
  tags            = { Name = "sensor", "pyite:node" = "sensor" }
}
TF
cat > /root/cloud/app.tf <<'TF'
# vpc-app: the payments application. app1 (subnet app-b, zone us-east-1b) answers web1 on port 80.
resource "aws_vpc" "app" {
  cidr_block = "10.40.0.0/16"
  tags       = { Name = "vpc-app" }
}

resource "aws_subnet" "app_b" {
  vpc_id            = aws_vpc.app.id
  cidr_block        = "10.40.2.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "app-b" }
}

resource "aws_security_group" "app" {
  name   = "app"
  vpc_id = aws_vpc.app.id
  ingress {
    description = "the application, from the web tier"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.30.0.0/16"]
  }
  ingress {
    description = "ping, from the web tier"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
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
  subnet_id       = aws_subnet.app_b.id
  private_ips     = ["10.40.2.10"]
  security_groups = [aws_security_group.app.id]
  tags            = { Name = "app1", "pyite:node" = "app1" }
}

resource "aws_route_table" "app" {
  vpc_id = aws_vpc.app.id
  tags   = { Name = "rt-app" }
  route {
    cidr_block         = "10.30.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "app_b" {
  subnet_id      = aws_subnet.app_b.id
  route_table_id = aws_route_table.app.id
}
TF
cat > /root/cloud/inspection.tf <<'TF'
# vpc-insp: the security team's inspection VPC, with one firewall appliance in each zone (fw1 in fw-a, fw2 in
# fw-b). Nothing sends traffic to them yet: that takes routes, which the labs add.
resource "aws_vpc" "insp" {
  cidr_block = "10.50.0.0/16"
  tags       = { Name = "vpc-insp" }
}

resource "aws_subnet" "fw_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.1.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "fw-a" }
}

resource "aws_subnet" "fw_b" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.2.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "fw-b" }
}

# An appliance forwards traffic that isn't its own, so its security group lets everything in: the appliance's
# own rules decide.
resource "aws_security_group" "appliance" {
  name   = "appliance"
  vpc_id = aws_vpc.insp.id
  ingress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# source_dest_check = false: the VPC delivers to these interfaces packets addressed to others, and lets them send
# packets from addresses that aren't theirs. Without it, an appliance can't forward.
resource "aws_network_interface" "fw1" {
  subnet_id         = aws_subnet.fw_a.id
  private_ips       = ["10.50.1.10"]
  security_groups   = [aws_security_group.appliance.id]
  source_dest_check = false
  tags              = { Name = "fw1", "pyite:node" = "fw1" }
}

resource "aws_network_interface" "fw2" {
  subnet_id         = aws_subnet.fw_b.id
  private_ips       = ["10.50.2.10"]
  security_groups   = [aws_security_group.appliance.id]
  source_dest_check = false
  tags              = { Name = "fw2", "pyite:node" = "fw2" }
}
TF
cat > /root/cloud/transit.tf <<'TF'
# The transit gateway (AS 64512, its default) with one route table of our own, tgw-rt. vpc-web (zone a) and
# vpc-app (zone b) are attached, associated with tgw-rt and propagate their ranges into it: web1 reaches app1
# directly, with nothing in between.
resource "aws_ec2_transit_gateway" "tgw" {
  amazon_side_asn                 = 64512
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "tgw" }
  timeouts {
    create = "3m"
    delete = "3m"
  }
}

resource "aws_ec2_transit_gateway_route_table" "main" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-rt" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "web" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.web.id
  subnet_ids         = [aws_subnet.web_a.id]
  tags               = { Name = "vpc-web" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "app" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  vpc_id             = aws_vpc.app.id
  subnet_ids         = [aws_subnet.app_b.id]
  tags               = { Name = "vpc-app" }
}

resource "aws_ec2_transit_gateway_route_table_association" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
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

# cloud-show: what the cloud's API holds, in a few lines (the lab's stand-in for the AWS CLI's describe- calls)
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show routes | tgw | eni: what the lab's cloud API (moto on api) holds.
  routes  every VPC route table: its associations (subnets, or a gateway: an edge association) and its routes
  tgw     every transit gateway attachment: appliance mode, zones, the route table it is associated with and
          those it propagates to; then each transit gateway route table's static routes
  eni     every network interface: Name, VPC, subnet and zone, address, source/destination check"""
import sys
import boto3
e = boto3.client("ec2", endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
                 aws_secret_access_key="pyite")
def name(o):
    return next((t["Value"] for t in (o.get("Tags") or o.get("TagSet") or []) if t["Key"] == "Name"), "")
what = sys.argv[1] if len(sys.argv) > 1 else "routes"
vpcs = {v["VpcId"]: name(v) or v["VpcId"] for v in e.describe_vpcs()["Vpcs"]}
subs = {s["SubnetId"]: s for s in e.describe_subnets()["Subnets"]}
enis = {n["NetworkInterfaceId"]: n for n in e.describe_network_interfaces()["NetworkInterfaces"]}
def sname(sid):
    return name(subs[sid]) if sid in subs else sid
if what == "routes":
    for rt in e.describe_route_tables()["RouteTables"]:
        assoc = []
        for a in rt.get("Associations", []):
            if a.get("Main"):
                assoc.append("main")
            elif a.get("SubnetId"):
                assoc.append("subnet " + sname(a["SubnetId"]))
            elif a.get("GatewayId"):
                assoc.append("gateway " + a["GatewayId"] + " (edge association)")
        print(f"{name(rt) or rt['RouteTableId']} ({rt['RouteTableId']}, {vpcs.get(rt['VpcId'], rt['VpcId'])}): "
              + (", ".join(assoc) or "no associations"))
        for r in rt.get("Routes", []):
            dst = r.get("DestinationCidrBlock") or r.get("DestinationPrefixListId") or "?"
            tgt = next((r[k] for k in ("GatewayId", "NatGatewayId", "TransitGatewayId", "VpcPeeringConnectionId",
                                       "NetworkInterfaceId", "VpcEndpointId", "InstanceId") if r.get(k)), "?")
            if tgt in enis:
                tgt += f" ({name(enis[tgt])})"
            print(f"  {dst:18} -> {tgt}  {r.get('State', '')}")
elif what == "tgw":
    # A transit gateway made with default_route_table_association = "disable" has no default route table in AWS.
    # moto 5.2.7 makes one anyway and associates every new attachment with it (Gitea #1638), so it is left out here.
    nodefault = {t["TransitGatewayId"] for t in e.describe_transit_gateways()["TransitGateways"]
                 if (t.get("Options") or {}).get("DefaultRouteTableAssociation") == "disable"}
    rts = {r["TransitGatewayRouteTableId"]: name(r) or r["TransitGatewayRouteTableId"]
           for r in e.describe_transit_gateway_route_tables()["TransitGatewayRouteTables"] if r["State"] != "deleted"
           and not (r.get("DefaultAssociationRouteTable") and r["TransitGatewayId"] in nodefault)}
    assoc, prop = {}, {}
    for rid, rn in rts.items():
        for x in e.get_transit_gateway_route_table_associations(TransitGatewayRouteTableId=rid)["Associations"]:
            assoc.setdefault(x["TransitGatewayAttachmentId"], []).append(rn)
        for x in e.get_transit_gateway_route_table_propagations(TransitGatewayRouteTableId=rid)[
                "TransitGatewayRouteTablePropagations"]:
            prop.setdefault(x["TransitGatewayAttachmentId"], []).append(rn)
    vatt = {a["TransitGatewayAttachmentId"]: a for a in e.describe_transit_gateway_vpc_attachments()[
        "TransitGatewayVpcAttachments"] if a["State"] not in ("deleted", "deleting")}
    for aid, a in vatt.items():
        zones = sorted({subs[s]["AvailabilityZone"] for s in a.get("SubnetIds", []) if s in subs})
        mode = (a.get("Options") or {}).get("ApplianceModeSupport", "disable")
        print(f"{aid} {vpcs.get(a['VpcId'], a['VpcId'])}: zones {', '.join(zones) or '?'}; appliance mode {mode}; "
              f"associated with {', '.join(assoc.get(aid, [])) or 'none'}; propagates to "
              f"{', '.join(prop.get(aid, [])) or 'none'}")
    for rid, rn in rts.items():
        for r in e.search_transit_gateway_routes(TransitGatewayRouteTableId=rid, Filters=[
                {"Name": "type", "Values": ["static"]}])["Routes"]:
            ta = r.get("TransitGatewayAttachments") or []
            ta = [ta] if isinstance(ta, dict) else ta
            to = ", ".join(x.get("TransitGatewayAttachmentId", "") for x in ta) or r.get("State", "")
            print(f"{rn}: static {r['DestinationCidrBlock']} -> {to}")
elif what == "eni":
    for n in enis.values():
        s = subs.get(n.get("SubnetId"), {})
        print(f"{n['NetworkInterfaceId']} {name(n) or '-':10} {vpcs.get(n.get('VpcId'), n.get('VpcId'))} "
              f"{name(s) or n.get('SubnetId')} {s.get('AvailabilityZone', '')} {n.get('PrivateIpAddress')} "
              f"source/destination check {'on' if n.get('SourceDestCheck', True) else 'off'}")
else:
    sys.exit(__doc__)
SH
chmod 755 /usr/local/bin/cloud-show

# flow-logs [log group | flow log id | Name]: the VPC flow log records the cloud has delivered, oldest first (the
# lab's stand-in for reading a CloudWatch Logs group). Without an argument: every flow log and its record count.
cat > /usr/local/bin/flow-logs <<'SH'
#!/bin/sh
curl -fsS "http://api:5001/flowlogs/$1" || echo "no flow log records for ${1:-any flow log} yet (records come about every 10 s while traffic flows)"
SH
chmod 755 /usr/local/bin/flow-logs

# the series' start: the code above, applied once (api answers within a few seconds of starting)
echo "pyite-start: waiting for the cloud API on api:5000"
up=0
end=$(( $(date +%s) + 90 ))   # 90 s by the clock: each try has its own 3 s limit
while [ "$(date +%s)" -lt "$end" ]; do curl -s -m 3 -o /dev/null http://api:5000/ 2>/dev/null && { up=1; break; }; sleep 1; done
[ "$up" = 1 ] || { echo "pyite-start: api did not answer on port 5000 in 90 s"; exit 1; }
echo "pyite-start: api answers; tofu init"
cd /root/cloud
timeout -k 30 120 tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu init did not finish in 120 s (see /var/log/cloud-init.log)"; exit 1; }
echo "pyite-start: tofu apply (the lab's start state)"
start=$(date +%s)
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color >>/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu apply did not finish in 300 s (see /var/log/cloud-init.log)"; exit 1; }
echo "pyite-start: tofu apply done in $(( $(date +%s) - start )) s"
touch /root/cloud/.ready
