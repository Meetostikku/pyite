#!/bin/bash
# Task 3: a second environment, dev: a root of its own in /root/dev that calls the same module in another region
# (us-west-2), with its own state object in the same bucket, dev/aws-side.tfstate
mkdir -p /root/dev
sed 's/region                      = "us-east-1"/region                      = "us-west-2"/' /root/cloud/providers.tf > /root/dev/providers.tf
sed 's#prod/aws-side.tfstate#dev/aws-side.tfstate#' /root/cloud/backend.tf > /root/dev/backend.tf
cat > /root/dev/main.tf <<'TF'
# dev: the same spoke VPC as prod, from the same module, with its own ranges, in us-west-2. No transit gateway and
# no peers yet, so its route table has no routes and its security group lets nothing in.
module "app" {
  source      = "../cloud/modules/spoke-vpc"
  name        = "vpc-dev"
  cidr        = "10.21.0.0/16"
  subnet_name = "dev"
  subnet_cidr = "10.21.1.0/24"
  vm_node     = "dev1"
  vm_ip       = "10.21.1.10"
  peers       = {}
}
TF
cd /root/dev && timeout -k 30 120 tofu init -input=false -no-color >/dev/null && timeout -k 30 300 tofu apply -auto-approve -input=false -no-color
