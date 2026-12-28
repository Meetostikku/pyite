#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and Fenwick Pay's cloud code as it is today:
# /root/cloud, the network the series cloud-inspection-path ends with and the changes made since, applied once.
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


# Fenwick Pay's cloud as the series left it, written before the one apply below
# --- flow-logs, task1 ---
# Task 1: a CloudWatch Logs group, flow-web, and a flow log on web1's network interface that records all its
# traffic, accepted and rejected, in the default (version 2) format
cat > /root/cloud/flowlogs.tf <<'TF'
# Where the records go: a CloudWatch Logs group
resource "aws_cloudwatch_log_group" "flow_web" {
  name = "flow-web"
}

# A flow log on web1's network interface. AWS writes to the group with an IAM role you allow it to use; the lab's
# cloud checks no permissions, so the role's ARN only has to look like one.
resource "aws_flow_log" "web1" {
  eni_id                   = aws_network_interface.web1.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_web.arn
  iam_role_arn             = "arn:aws:iam::123456789012:role/flow-logs"
  max_aggregation_interval = 60
  tags                     = { Name = "flow-web1" }
}
TF

# --- flow-logs, task3 ---
# Task 3: the network ACL the auditors asked for on subnet web-a, as the change request wrote it: web pages and ping
# in, answers to web clients and calls to vpc-app out. It has no outbound rule for ICMP.
cat > /root/cloud/nacl.tf <<'TF'
resource "aws_network_acl" "web" {
  vpc_id     = aws_vpc.web.id
  subnet_ids = [aws_subnet.web_a.id]
  tags       = { Name = "nacl-web" }

  # inbound: web pages from anywhere, ping from anywhere, answers to web1's own requests
  ingress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 80
    to_port    = 80
  }
  ingress {
    rule_no    = 110
    protocol   = "icmp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
    icmp_type  = -1
    icmp_code  = -1
  }
  ingress {
    rule_no    = 120
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }

  # outbound: answers to web clients (their ephemeral ports), and web1's calls to vpc-app
  egress {
    rule_no    = 100
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 1024
    to_port    = 65535
  }
  egress {
    rule_no    = 110
    protocol   = "tcp"
    action     = "allow"
    cidr_block = "10.40.0.0/16"
    from_port  = 80
    to_port    = 80
  }
}
TF

# --- flow-logs, task4 ---
# Task 4: the missing outbound rule: ICMP out of web-a, so the answers to ping leave the subnet. The rule goes inside
# resource "aws_network_acl" "web", before its closing brace (the last line of nacl.tf).
cd /root/cloud
if ! grep -q 'rule_no    = 120' <(sed -n '/egress {/,$p' nacl.tf); then
  sed -i '$d' nacl.tf
  cat >> nacl.tf <<'TF'
  egress {
    rule_no    = 120
    protocol   = "icmp"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
    icmp_type  = -1
    icmp_code  = -1
  }
}
TF
fi

# --- traffic-mirroring, task1 ---
# Task 1: a traffic mirror of web1's network interface to the sensor's: the target (the sensor's interface), a
# filter with one inbound rule (TCP to port 80), and the session that ties web1's interface, the filter and the
# target together, with session number 1 and VXLAN network identifier (VNI) 4242.
cat > /root/cloud/mirror.tf <<'TF'
# Traffic Mirroring: copies of web1's packets, wrapped in VXLAN, to the security team's sensor.
# Where copies go: the sensor's network interface (its security group already allows UDP 4789 from the VPC).
resource "aws_ec2_traffic_mirror_target" "sensor" {
  description          = "the security team's sensor"
  network_interface_id = aws_network_interface.sensor.id
  tags                 = { Name = "sensor" }
}

# What is copied: the filter's rules, lowest number first, the first match decides. No rule, no copy.
resource "aws_ec2_traffic_mirror_filter" "web" {
  description = "web1's web traffic"
  tags        = { Name = "web-http" }
}

resource "aws_ec2_traffic_mirror_filter_rule" "http_in" {
  description              = "requests arriving for port 80"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_direction        = "ingress"
  rule_number              = 100
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
  destination_port_range {
    from_port = 80
    to_port   = 80
  }
}

# From where: web1's network interface, as session 1, labeled VNI 4242
resource "aws_ec2_traffic_mirror_session" "web1" {
  description              = "web1 to the sensor"
  network_interface_id     = aws_network_interface.web1.id
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_mirror_target_id = aws_ec2_traffic_mirror_target.sensor.id
  session_number           = 1
  virtual_network_id       = 4242
  tags                     = { Name = "web1-to-sensor" }
}
TF

# --- traffic-mirroring, task2 ---
# Task 2: an outbound rule in the same filter, so web1's answers (TCP from port 80) are copied too. In a file of
# its own, mirror-out.tf, so running the script again rewrites it.
cat > /root/cloud/mirror-out.tf <<'TF'

resource "aws_ec2_traffic_mirror_filter_rule" "http_out" {
  description              = "web1's answers from port 80"
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.web.id
  traffic_direction        = "egress"
  rule_number              = 100
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
  source_port_range {
    from_port = 80
    to_port   = 80
  }
}
TF

# --- ingress-routing, task1 ---
# Task 1: the appliance's place in vpc-web. Subnet inspect-a (zone us-east-1a) with its own route table,
# rt-inspect, whose default route is the internet gateway; a security group that lets everything through (the
# appliance's own rules decide); and fw1's second network interface, 10.30.8.10, with source/destination
# checking off so it may forward traffic that isn't its own.
cat > /root/cloud/ingress.tf <<'TF'
# Ingress routing: fw1 inspects what the Internet sends to subnet web-a, before web1 gets it.
resource "aws_subnet" "inspect_a" {
  vpc_id            = aws_vpc.web.id
  cidr_block        = "10.30.8.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "inspect-a" }
}

# What fw1 sends on: to the Internet by the internet gateway, to the VPC by the local route
resource "aws_route_table" "inspect" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-inspect" }
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.web.id
  }
}

resource "aws_route_table_association" "inspect_a" {
  subnet_id      = aws_subnet.inspect_a.id
  route_table_id = aws_route_table.inspect.id
}

resource "aws_security_group" "appliance_web" {
  name   = "appliance-web"
  vpc_id = aws_vpc.web.id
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

# fw1's second network interface, in vpc-web (its first is in vpc-insp): eth2 on the fw1 node
resource "aws_network_interface" "fw1_web" {
  subnet_id         = aws_subnet.inspect_a.id
  private_ips       = ["10.30.8.10"]
  security_groups   = [aws_security_group.appliance_web.id]
  source_dest_check = false
  tags              = { Name = "fw1-web", "pyite:node" = "fw1" }
}
TF

# --- ingress-routing, task2 ---
# Task 2: a gateway route table, rt-edge, associated with the internet gateway itself (an edge association):
# what arrives from the Internet for web-a (10.30.1.0/24) goes to fw1's interface first. In a file of its own, edge.tf.
cat > /root/cloud/edge.tf <<'TF'

# The gateway route table: looked up for traffic entering the VPC through the internet gateway
resource "aws_route_table" "edge" {
  vpc_id = aws_vpc.web.id
  tags   = { Name = "rt-edge" }
  route {
    cidr_block           = "10.30.1.0/24"
    network_interface_id = aws_network_interface.fw1_web.id
  }
}

resource "aws_route_table_association" "edge" {
  gateway_id     = aws_internet_gateway.web.id
  route_table_id = aws_route_table.edge.id
}
TF

# --- ingress-routing, task3 ---
# Task 3: the way back through the same appliance. rt-web's default route (in web.tf) now targets fw1's
# interface instead of the internet gateway, so web1's answers to the Internet pass fw1 too.
sed -i 's|gateway_id = aws_internet_gateway\.web\.id|network_interface_id = aws_network_interface.fw1_web.id|' /root/cloud/web.tf

# --- gwlb-geneve, task1 ---
# Task 1: a gateway load balancer in front of fw1 and fw2, reached from vpc-web through a gateway load balancer
# endpoint; the gateway route table (rt-edge) and web-a's route table (rt-web) now send to the endpoint instead of
# fw1's vpc-web network interface
cat > /root/cloud/gwlb.tf <<'TF'
# The gateway load balancer's own subnet in the inspection VPC
resource "aws_subnet" "gwlb_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.5.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "gwlb-a" }
}

# The gateway load balancer: one next hop for a fleet of appliances. Its only node is in zone a and fw2 is in
# zone b, so cross-zone load balancing (off by default for a gateway load balancer) must be on.
resource "aws_lb" "gwlb" {
  name                             = "gwlb-insp"
  load_balancer_type               = "gateway"
  subnets                          = [aws_subnet.gwlb_a.id]
  enable_cross_zone_load_balancing = true
  tags                             = { Name = "gwlb-insp" }
}

# The appliances, by address, behind Geneve on UDP port 6081. The health check opens TCP port 80 on each
# (interval and thresholds are this lab's values).
resource "aws_lb_target_group" "fw" {
  name        = "fw-geneve"
  port        = 6081
  protocol    = "GENEVE"
  vpc_id      = aws_vpc.insp.id
  target_type = "ip"
  health_check {
    protocol            = "TCP"
    port                = "80"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "fw1" {
  target_group_arn = aws_lb_target_group.fw.arn
  target_id        = "10.50.1.10"
}

resource "aws_lb_target_group_attachment" "fw2" {
  target_group_arn = aws_lb_target_group.fw.arn
  target_id        = "10.50.2.10"
}

# A gateway load balancer's listener has no port and no protocol: it takes every IP packet
resource "aws_lb_listener" "gwlb" {
  load_balancer_arn = aws_lb.gwlb.arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.fw.arn
  }
}

# The security team offers the load balancer as an endpoint service; the web team's VPC connects to it
resource "aws_vpc_endpoint_service" "gwlb" {
  acceptance_required        = false
  gateway_load_balancer_arns = [aws_lb.gwlb.arn]
  tags                       = { Name = "gwlb-insp" }
}

# The gateway load balancer endpoint in vpc-web's subnet inspect-a: the target the route tables name
resource "aws_vpc_endpoint" "web" {
  vpc_id            = aws_vpc.web.id
  service_name      = aws_vpc_endpoint_service.gwlb.service_name
  vpc_endpoint_type = "GatewayLoadBalancer"
  subnet_ids        = [aws_subnet.inspect_a.id]
  tags              = { Name = "vpce-web" }
}
TF
# The two routes that named fw1's vpc-web network interface (rt-edge's 10.30.1.0/24, rt-web's 0.0.0.0/0) now name
# the endpoint
sed -i -E 's/network_interface_id *= *aws_network_interface\.fw1_web\.id/vpc_endpoint_id = aws_vpc_endpoint.web.id/' /root/cloud/*.tf

# --- inspection-hub, task1 ---
# Task 1: a central inspection VPC behind the transit gateway. vpc-insp is attached in both zones (subnets tgw-a
# and tgw-b, each sending everything to its zone's appliance), the appliances' subnets send the rest of 10/8 back
# to the transit gateway, and two transit gateway route tables replace tgw-rt: tgw-spokes (vpc-web and vpc-app,
# everything to vpc-insp) and tgw-insp (vpc-insp, with the spokes' ranges propagated). Appliance mode stays off.
cat > /root/cloud/hub.tf <<'TF'
# Appliance mode on the inspection VPC's attachment: "disable" (AWS's default) or "enable"
variable "appliance_mode" {
  type    = string
  default = "disable"
  validation {
    condition     = contains(["disable", "enable"], var.appliance_mode)
    error_message = "appliance_mode is disable or enable."
  }
}

# One small subnet per zone for the transit gateway's attachment, each routing everything to its zone's appliance
resource "aws_subnet" "tgw_a" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.11.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "tgw-a" }
}

resource "aws_subnet" "tgw_b" {
  vpc_id            = aws_vpc.insp.id
  cidr_block        = "10.50.12.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "tgw-b" }
}

resource "aws_route_table" "tgw_a" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-tgw-a" }
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_network_interface.fw1.id
  }
}

resource "aws_route_table" "tgw_b" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-tgw-b" }
  route {
    cidr_block           = "0.0.0.0/0"
    network_interface_id = aws_network_interface.fw2.id
  }
}

resource "aws_route_table_association" "tgw_a" {
  subnet_id      = aws_subnet.tgw_a.id
  route_table_id = aws_route_table.tgw_a.id
}

resource "aws_route_table_association" "tgw_b" {
  subnet_id      = aws_subnet.tgw_b.id
  route_table_id = aws_route_table.tgw_b.id
}

# The appliances' subnets: what an appliance passes on goes back to the transit gateway
resource "aws_route_table" "fw" {
  vpc_id = aws_vpc.insp.id
  tags   = { Name = "rt-fw" }
  route {
    cidr_block         = "10.0.0.0/8"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
  # the attachment first, then the route that sends to it
  depends_on = [aws_ec2_transit_gateway_vpc_attachment.insp]
}

resource "aws_route_table_association" "fw_a" {
  subnet_id      = aws_subnet.fw_a.id
  route_table_id = aws_route_table.fw.id
}

resource "aws_route_table_association" "fw_b" {
  subnet_id      = aws_subnet.fw_b.id
  route_table_id = aws_route_table.fw.id
}

# The inspection VPC's attachment, one subnet in each zone
resource "aws_ec2_transit_gateway_vpc_attachment" "insp" {
  transit_gateway_id     = aws_ec2_transit_gateway.tgw.id
  vpc_id                 = aws_vpc.insp.id
  subnet_ids             = [aws_subnet.tgw_a.id, aws_subnet.tgw_b.id]
  appliance_mode_support = var.appliance_mode
  tags                   = { Name = "vpc-insp" }
}

# tgw-spokes: the table the spoke VPCs' traffic is looked up in; everything goes to the inspection VPC
resource "aws_ec2_transit_gateway_route_table" "spokes" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-spokes" }
}

resource "aws_ec2_transit_gateway_route" "spokes_default" {
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.insp.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

# tgw-insp: the table inspected traffic is looked up in; it knows the spokes' ranges
resource "aws_ec2_transit_gateway_route_table" "insp" {
  transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  tags               = { Name = "tgw-insp" }
}

resource "aws_ec2_transit_gateway_route_table_association" "insp" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.insp.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}
TF
cat > /root/cloud/transit.tf <<'TF'
# The transit gateway (AS 64512, its default). vpc-web (zone a) and vpc-app (zone b) are associated with tgw-spokes,
# so their traffic goes to the inspection VPC (hub.tf), and propagate their ranges into tgw-insp, so inspected
# traffic finds its way back to them. tgw-rt, the table they shared before, is gone.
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
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "web" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.web.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}

resource "aws_ec2_transit_gateway_route_table_association" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "app" {
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.app.id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.insp.id
}
TF

# --- inspection-hub, task2 ---
# Task 2: appliance mode on, on the inspection VPC's attachment. terraform.tfvars is read by every tofu apply, so
# the setting stays.
echo 'appliance_mode = "enable"' > /root/cloud/terraform.tfvars

# --- the changes made since (the ticket table in README.md has their history; the code carries no marks) ---
cd /root/cloud
sed -i 's|vpc_endpoint_id = aws_vpc_endpoint.web.id|gateway_id = aws_internet_gateway.web.id|' web.tf
sed -i '/resource "aws_ec2_traffic_mirror_filter_rule" "http_in"/,/^}/ s|source_cidr_block        = "0.0.0.0/0"|source_cidr_block        = "10.0.0.0/8"|' mirror.tf
# the new status page on web1, port 8080, for the payments team's monitoring in vpc-app
/opt/pyite/venv/bin/python3 - <<'PYX'
s = open("web.tf").read()
anchor = 'resource "aws_security_group" "web" {\n  name   = "web"\n  vpc_id = aws_vpc.web.id\n'
rule = """  ingress {
    description = "CHG-3112: status page on web1, for the monitoring in vpc-app"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["10.40.0.0/16"]
  }
"""
assert anchor in s
open("web.tf", "w").write(s.replace(anchor, anchor + rule, 1))
PYX
# applied once (api answers within a few seconds of starting)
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
