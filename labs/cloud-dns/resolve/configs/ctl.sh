#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and the code the series starts from, in
# /root/cloud: two VPCs with a VM each, a transit gateway with vpc-app attached, and the site-to-site VPN to the data
# center, applied once. Your DNS code goes in dns.tf, resolver.tf and endpoints.tf.
ip addr replace 10.250.0.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

mkdir -p /root/cloud
cat > /root/cloud/providers.tf <<'TF'
# The AWS provider, talking to the lab's own API (moto on api, 10.250.0.5 port 5000; by address, as this series
# leaves every name to its own DNS servers) instead of AWS. The keys are placeholders moto accepts; the skip_ settings stop the provider from asking AWS who you are.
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
    ec2             = "http://10.250.0.5:5000"
    sts             = "http://10.250.0.5:5000"
    route53         = "http://10.250.0.5:5000"
    route53resolver = "http://10.250.0.5:5000"
  }
}
TF
cat > /root/cloud/network.tf <<'TF'
# vpc-app: the billing application. Subnet app holds app1 (10.20.1.10); res-a and res-b, one per availability zone,
# are for the resolver endpoints; endpoints is for the private endpoints of the last lab.
resource "aws_vpc" "app" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "vpc-app" }
}

resource "aws_subnet" "app" {
  vpc_id            = aws_vpc.app.id
  cidr_block        = "10.20.1.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "app" }
}

resource "aws_subnet" "res_a" {
  vpc_id            = aws_vpc.app.id
  cidr_block        = "10.20.2.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "res-a" }
}

resource "aws_subnet" "res_b" {
  vpc_id            = aws_vpc.app.id
  cidr_block        = "10.20.3.0/24"
  availability_zone = "us-east-1b"
  tags              = { Name = "res-b" }
}

resource "aws_subnet" "endpoints" {
  vpc_id            = aws_vpc.app.id
  cidr_block        = "10.20.4.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "endpoints" }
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

# vpc-app's subnets send the data center's ranges to the transit gateway.
resource "aws_route_table" "app" {
  vpc_id = aws_vpc.app.id
  tags   = { Name = "rt-app" }
  route {
    cidr_block         = "192.168.0.0/16"
    transit_gateway_id = aws_ec2_transit_gateway.tgw.id
  }
}

resource "aws_route_table_association" "app" {
  for_each = {
    app = aws_subnet.app.id, res_a = aws_subnet.res_a.id, res_b = aws_subnet.res_b.id,
    endpoints = aws_subnet.endpoints.id
  }
  subnet_id      = each.value
  route_table_id = aws_route_table.app.id
}

# vpc-data: the analytics team's VPC, with db1 (10.30.1.10). Made as any new VPC is: DNS support on, DNS
# hostnames off (AWS's defaults for a VPC you create). It has no attachment and never talks to the data center.
resource "aws_vpc" "data" {
  cidr_block           = "10.30.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = false
  tags                 = { Name = "vpc-data" }
}

resource "aws_subnet" "data" {
  vpc_id            = aws_vpc.data.id
  cidr_block        = "10.30.1.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "data" }
}

resource "aws_network_interface" "db1" {
  subnet_id   = aws_subnet.data.id
  private_ips = ["10.30.1.10"]
  tags        = { Name = "db1", "pyite:node" = "db1" }
}
TF
cat > /root/cloud/transit.tf <<'TF'
# The transit gateway (AS 64512) with one route table, tgw-rt. vpc-app is attached, associated with tgw-rt and
# propagates its range into it.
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
# The site-to-site VPN to the data center (built step by step in cloud-hybrid): the customer gateway onprem1
# (198.51.100.10, AS 65010) and a VPN connection on the transit gateway, its attachment in tgw-rt.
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

resource "aws_ec2_transit_gateway_route_table_association" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}

resource "aws_ec2_transit_gateway_route_table_propagation" "vpn" {
  transit_gateway_attachment_id  = aws_vpn_connection.dc.transit_gateway_attachment_id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.main.id
}
TF

# cloud-show dns | vpc: what the lab's cloud API (moto on api) holds, in a few lines (the lab's stand-in for the AWS
# CLI's list- and describe- calls). It only reads the API; it changes nothing.
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show dns | vpc: private zones and their VPCs and records, resolver endpoints, rules and their VPCs, VPC
endpoints (dns); each VPC's DNS attributes (vpc)."""
import sys
import boto3
kw = dict(endpoint_url="http://10.250.0.5:5000", region_name="us-east-1", aws_access_key_id="pyite",
          aws_secret_access_key="pyite")
e, r53, rr = boto3.client("ec2", **kw), boto3.client("route53", **kw), boto3.client("route53resolver", **kw)
def name(o):
    return next((t["Value"] for t in o.get("Tags", []) if t["Key"] == "Name"), "")
vpcs = {v["VpcId"]: name(v) or v["VpcId"] for v in e.describe_vpcs()["Vpcs"]}
what = sys.argv[1] if len(sys.argv) > 1 else "dns"
if what == "vpc":
    for vid, vn in sorted(vpcs.items(), key=lambda x: x[1]):
        s = e.describe_vpc_attribute(VpcId=vid, Attribute="enableDnsSupport")["EnableDnsSupport"]["Value"]
        h = e.describe_vpc_attribute(VpcId=vid, Attribute="enableDnsHostnames")["EnableDnsHostnames"]["Value"]
        print(f"{vn} {vid}: enableDnsSupport {str(s).lower()}, enableDnsHostnames {str(h).lower()}")
    sys.exit(0)
for z in r53.list_hosted_zones()["HostedZones"]:
    zid = z["Id"].split("/")[-1]
    priv = z.get("Config", {}).get("PrivateZone", False)
    assoc = []
    if priv:
        assoc = [vpcs.get(v["VPCId"], v["VPCId"]) for v in r53.get_hosted_zone(Id=zid).get("VPCs", [])]
    print(f"zone {z['Name']} {zid} {'private' if priv else 'public'}"
          + (f", associated with {', '.join(sorted(assoc)) or 'none'}" if priv else ""))
    for rec in r53.list_resource_record_sets(HostedZoneId=zid)["ResourceRecordSets"]:
        if rec["Type"] in ("SOA", "NS"):
            continue
        vals = " ".join(x["Value"] for x in rec.get("ResourceRecords", []))
        print(f"  {rec['Name']} {rec['Type']} {vals}")
for ep in rr.list_resolver_endpoints()["ResolverEndpoints"]:
    ips = [i["Ip"] for i in rr.list_resolver_endpoint_ip_addresses(ResolverEndpointId=ep["Id"])["IpAddresses"]]
    print(f"endpoint {ep.get('Name') or ep['Id']} {ep['Id']} {ep['Direction'].lower()} in "
          f"{vpcs.get(ep.get('HostVPCId'), ep.get('HostVPCId'))}: {', '.join(sorted(ips))}")
assocs = rr.list_resolver_rule_associations()["ResolverRuleAssociations"]
for rule in rr.list_resolver_rules()["ResolverRules"]:
    if rule.get("OwnerId") == "Route 53 Resolver" or rule["Id"].startswith("rslvr-autodefined"):
        continue
    tgt = ", ".join(f"{t['Ip']}" for t in rule.get("TargetIps", []) or [])
    on = sorted(vpcs.get(a["VPCId"], a["VPCId"]) for a in assocs if a["ResolverRuleId"] == rule["Id"])
    print(f"rule {rule.get('Name') or rule['Id']} {rule['RuleType'].lower()} {rule['DomainName']}"
          + (f" -> {tgt}" if tgt else "") + f", associated with {', '.join(on) or 'none'}")
for ve in e.describe_vpc_endpoints()["VpcEndpoints"]:
    print(f"vpc endpoint {ve['VpcEndpointId']} {ve['VpcEndpointType'].lower()} {ve['ServiceName']} in "
          f"{vpcs.get(ve['VpcId'], ve['VpcId'])}, private DNS {str(ve.get('PrivateDnsEnabled', False)).lower()}")
SH
chmod 755 /usr/local/bin/cloud-show

# query-logs GROUP: the Resolver query log records in a CloudWatch Logs group, oldest first, one JSON record per line
# (the lab's stand-in for `aws logs filter-log-events --log-group-name GROUP`). It only reads the API.
cat > /usr/local/bin/query-logs <<'SH'
#!/opt/pyite/venv/bin/python3
"""query-logs GROUP: every record in the CloudWatch Logs group GROUP, oldest first, one per line."""
import sys
import boto3
if len(sys.argv) != 2:
    sys.exit("usage: query-logs GROUP")
logs = boto3.client("logs", endpoint_url="http://10.250.0.5:5000", region_name="us-east-1",
                    aws_access_key_id="pyite", aws_secret_access_key="pyite")
try:
    ev, kw = [], {"logGroupName": sys.argv[1]}
    while True:
        r = logs.filter_log_events(**kw)
        ev += r.get("events", [])
        if not r.get("nextToken"):
            break
        kw["nextToken"] = r["nextToken"]
except logs.exceptions.ResourceNotFoundException:
    sys.exit(f"no log group {sys.argv[1]}")
for e in sorted(ev, key=lambda x: (x["timestamp"], x.get("ingestionTime", 0))):
    print(e["message"])
SH
chmod 755 /usr/local/bin/query-logs

# the series' start: the code above, applied once (api answers within a few seconds of starting)
echo "pyite-start: waiting for the cloud API on api (up to 90 s)"
up=0
end=$((SECONDS+90))
while [ $SECONDS -lt $end ]; do curl -s -m 3 -o /dev/null http://10.250.0.5:5000/ 2>/dev/null && { up=1; break; }; sleep 1; done
[ "$up" = 1 ] || { echo "pyite-start: api did not answer in 90 s"; exit 1; }
cd /root/cloud || exit 1
echo "pyite-start: tofu init"
timeout -k 30 120 tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu init did not finish in 120 s (see /var/log/cloud-init.log)"; exit 1; }
echo "pyite-start: tofu apply"
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color >>/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu apply did not finish in 300 s (see /var/log/cloud-init.log)"; exit 1; }
echo "pyite-start: ready"
touch /root/cloud/.ready
