#!/bin/bash
# ctl: your controller. OpenTofu with the AWS provider (hashicorp/aws, from pyite/auto's offline mirror), pointed at
# the cloud's API on api (moto). This script gives ctl its address and the code the series starts from:
# /root/cloud with the provider block and the two VPCs Halden Outfitters inherited (legacy.tf), applied once.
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
    sts   = "http://api:5000"
  }
}
TF
cat > /root/cloud/legacy.tf <<'TF'
# Two VPCs that came with the two web shops Halden Outfitters bought last year. Both teams picked 10.0.0.0/16, the
# first range in the console's examples, and both put their order service at 10.0.1.10. They work on their own;
# they can't be joined to anything that also uses 10.0.0.0/16.
locals {
  legacy = { x = "vpc-x", y = "vpc-y" }
}

resource "aws_vpc" "legacy" {
  for_each   = local.legacy
  cidr_block = "10.0.0.0/16"
  tags       = { Name = each.value }
}

resource "aws_subnet" "legacy" {
  for_each          = local.legacy
  vpc_id            = aws_vpc.legacy[each.key].id
  cidr_block        = "10.0.1.0/24"
  availability_zone = "us-east-1a"
  tags              = { Name = "${each.value}-app" }
}

resource "aws_security_group" "legacy" {
  for_each = local.legacy
  name     = "${each.value}-app"
  vpc_id   = aws_vpc.legacy[each.key].id
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_interface" "legacy" {
  for_each        = local.legacy
  subnet_id       = aws_subnet.legacy[each.key].id
  private_ips     = ["10.0.1.10"]
  security_groups = [aws_security_group.legacy[each.key].id]
  tags            = { Name = "vm${each.key}", "pyite:node" = "vm${each.key}" }
}
TF

# cloud-show: what the cloud's API holds, in a few lines (the lab's stand-in for the AWS CLI's describe- calls)
cat > /usr/local/bin/cloud-show <<'SH'
#!/opt/pyite/venv/bin/python3
"""cloud-show vpcs | nat | tgw | routes: what the lab's cloud API (moto on api) holds."""
import sys
import boto3
kw = dict(endpoint_url="http://api:5000", region_name="us-east-1", aws_access_key_id="pyite",
          aws_secret_access_key="pyite")
e = boto3.client("ec2", **kw)
def name(o):
    return next((t["Value"] for t in (o.get("Tags") or o.get("TagSet") or []) if t["Key"] == "Name"), "")
what = sys.argv[1] if len(sys.argv) > 1 else "vpcs"
if what == "vpcs":
    subnets = e.describe_subnets()["Subnets"]
    enis = e.describe_network_interfaces()["NetworkInterfaces"]
    for v in sorted(e.describe_vpcs()["Vpcs"], key=name):
        cidrs = [a["CidrBlock"] for a in v.get("CidrBlockAssociationSet", [])
                 if a.get("CidrBlockState", {}).get("State") == "associated"]
        v6 = [a["Ipv6CidrBlock"] for a in v.get("Ipv6CidrBlockAssociationSet", [])
              if a.get("Ipv6CidrBlockState", {}).get("State") == "associated"]
        print(f"{name(v) or '(no name)'} {v['VpcId']}: {' '.join(cidrs + v6)}")
        for s in sorted((s for s in subnets if s["VpcId"] == v["VpcId"]), key=lambda s: s["CidrBlock"]):
            s6 = [a["Ipv6CidrBlock"] for a in s.get("Ipv6CidrBlockAssociationSet", [])]
            print(f"  subnet {name(s) or s['SubnetId']} {s['CidrBlock']}{' ' + ' '.join(s6) if s6 else ''} "
                  f"in {s['AvailabilityZone']}, {s['AvailableIpAddressCount']} addresses free")
            for n in (n for n in enis if n["SubnetId"] == s["SubnetId"]):
                ips = [a["PrivateIpAddress"] for a in n.get("PrivateIpAddresses", [])]
                ips += [a["Ipv6Address"] for a in n.get("Ipv6Addresses", [])]
                print(f"    interface {name(n) or n['NetworkInterfaceId']} {' '.join(ips)}")
elif what == "nat":
    for n in e.describe_nat_gateways()["NatGateways"]:
        if n.get("State") in ("deleted", "deleting"):
            continue
        ads = ", ".join(a.get("PrivateIp", "") + (f" (public {a['PublicIp']})" if a.get("PublicIp") else "")
                        for a in n.get("NatGatewayAddresses", []))
        print(f"{name(n) or n['NatGatewayId']} {n['NatGatewayId']} {n.get('ConnectivityType', 'public')} "
              f"{n['State']} in {n['SubnetId']}: {ads}")
elif what in ("tgw", "routes"):
    rts = {r["TransitGatewayRouteTableId"]: name(r) or r["TransitGatewayRouteTableId"]
           for r in e.describe_transit_gateway_route_tables()["TransitGatewayRouteTables"] if r["State"] != "deleted"}
    atts = [a for a in e.describe_transit_gateway_attachments()["TransitGatewayAttachments"]
            if a["State"] not in ("deleted", "deleting")]
    vpcs = {v["VpcId"]: name(v) for v in e.describe_vpcs()["Vpcs"]}
    kinds = {a["TransitGatewayAttachmentId"]: vpcs.get(a["ResourceId"], a["ResourceId"]) for a in atts}
    if what == "tgw":
        for a in atts:
            aid = a["TransitGatewayAttachmentId"]
            assoc = [rn for rid, rn in rts.items() if any(x["TransitGatewayAttachmentId"] == aid for x in
                     e.get_transit_gateway_route_table_associations(TransitGatewayRouteTableId=rid)["Associations"])]
            prop = [rn for rid, rn in rts.items() if any(x["TransitGatewayAttachmentId"] == aid for x in
                    e.get_transit_gateway_route_table_propagations(TransitGatewayRouteTableId=rid)[
                        "TransitGatewayRouteTablePropagations"])]
            print(f"{aid} {a['ResourceType']} {kinds[aid]}: associated with {', '.join(assoc) or 'none'}; "
                  f"propagates to {', '.join(prop) or 'none'}")
    else:
        for rid, rn in rts.items():
            rs = e.search_transit_gateway_routes(TransitGatewayRouteTableId=rid,
                                                 Filters=[{"Name": "type", "Values": ["static"]}])["Routes"]
            if not rs:
                print(f"{rn}: no static routes")
            for r in rs:
                ta = r.get("TransitGatewayAttachments") or []
                ta = [ta] if isinstance(ta, dict) else ta
                aid = (ta[0] if ta else {}).get("TransitGatewayAttachmentId", "")
                print(f"{rn}: {r['DestinationCidrBlock']} static -> "
                      + (f"{aid} ({kinds.get(aid, '?')})" if aid else "blackhole"))
else:
    sys.exit("usage: cloud-show vpcs | nat | tgw | routes")
SH
chmod 755 /usr/local/bin/cloud-show

# the series' start: the code above, applied once (api answers within a few seconds of starting)
echo "pyite-start: waiting for the cloud API on api"
end=$((SECONDS + 90))
until curl -s -m 3 -o /dev/null http://api:5000/; do
  [ $SECONDS -ge $end ] && { echo "pyite-start: api did not answer in 90 s"; exit 1; }
  sleep 1
done
cd /root/cloud || exit 1
echo "pyite-start: tofu init"
timeout -k 30 120 tofu init -input=false -no-color >/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu init did not finish in 120 s"; exit 1; }
echo "pyite-start: tofu apply (the two inherited VPCs)"
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color >>/var/log/cloud-init.log 2>&1 \
  || { echo "pyite-start: tofu apply did not finish in 300 s"; exit 1; }
touch /root/cloud/.ready
echo "pyite-start: ready"
