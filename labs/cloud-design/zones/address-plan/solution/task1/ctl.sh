#!/bin/bash
# Task 1: the address plan as an OpenTofu module (no resources: only arithmetic on ranges), called from plan.tf
mkdir -p /root/cloud/modules/address-plan
cat > /root/cloud/modules/address-plan/variables.tf <<'TF'
variable "cloud_block" {
  description = "The one range for every cloud network, in no use anywhere else"
  type        = string
  validation {
    condition     = can(cidrnetmask(var.cloud_block)) && endswith(var.cloud_block, "/12")
    error_message = "cloud_block must be a /12: two regions of a /13, each eight /16 VPCs."
  }
}

variable "regions" {
  description = "Regions, in order: the first gets the lower /13"
  type        = list(string)
  validation {
    condition     = length(var.regions) >= 1 && length(var.regions) <= 2
    error_message = "This plan has room for one or two regions."
  }
}

variable "environments" {
  description = "Environments, in order: each gets a /16 in every region"
  type        = list(string)
  validation {
    condition     = length(var.environments) <= 8
    error_message = "A region's /13 holds eight /16s."
  }
}

variable "zones" {
  description = "Zone letters: each gets a /20 for private subnets and a /24 for public ones in every VPC"
  type        = list(string)
  default     = ["a", "b", "c"]
}

variable "reserved" {
  description = "Ranges outside the plan that nothing in it may overlap, such as the data center's"
  type        = map(string)
  default     = {}
}

variable "extra" {
  description = "Ranges given out by hand, outside the pattern, that must fit in with the rest"
  type        = map(string)
  default     = {}
}
TF
cat > /root/cloud/modules/address-plan/main.tf <<'TF'
locals {
  # region i gets the i-th /13 of the /12; environment j the j-th /16 of its region's /13
  region_blocks = { for i, r in var.regions : r => cidrsubnet(var.cloud_block, 1, i) }
  vpcs = merge([for r, block in local.region_blocks :
    { for j, env in var.environments : "${r}-${env}" => cidrsubnet(block, 3, j) }
  ]...)
  # in every VPC, zone z gets the z-th /20 (private) and the /24 number 240 + z (public)
  subnets = { for name, cidr in local.vpcs : name => {
    for z, zone in var.zones : zone => {
      private = cidrsubnet(cidr, 4, z)
      public  = cidrsubnet(cidr, 8, 240 + z)
    }
  } }
  # every pair of ranges that share an address: one range holds the other's first address
  all   = merge(local.vpcs, var.extra, var.reserved)
  names = keys(local.all)
  overlaps = flatten([for i, a in local.names : [
    for j, b in local.names : "${a} ${local.all[a]} overlaps ${b} ${local.all[b]}"
    if j > i && (cidrcontains(local.all[a], cidrhost(local.all[b], 0)) ||
    cidrcontains(local.all[b], cidrhost(local.all[a], 0)))
  ]])
}

# A check only warns: the plan is still valid, but a region has little room left for new teams
check "room_to_grow" {
  assert {
    condition     = length(var.environments) <= 5
    error_message = "${length(var.environments)} environments leave fewer than 3 spare /16s per region."
  }
}
TF
cat > /root/cloud/modules/address-plan/outputs.tf <<'TF'
output "vpcs" {
  description = "Every VPC range of the plan, and the ranges given out by hand"
  value       = merge(local.vpcs, var.extra)
  # a precondition refuses: no plan, no apply, while two ranges overlap
  precondition {
    condition     = length(local.overlaps) == 0
    error_message = "The address plan overlaps: ${join("; ", local.overlaps)}."
  }
}

output "subnets" {
  description = "Per VPC and zone, the private /20 and the public /24"
  value       = local.subnets
}

output "usable" {
  description = "Addresses a VM can have in each subnet size of the plan, after AWS's five reserved ones"
  value       = { private = pow(2, 32 - 20) - 5, public = pow(2, 32 - 24) - 5 }
}
TF
cat > /root/cloud/plan.tf <<'TF'
# Halden Outfitters' address plan: 10.32.0.0/12 for the cloud, the data center keeps 10.0.0.0/12
module "plan" {
  source       = "./modules/address-plan"
  cloud_block  = "10.32.0.0/12"
  regions      = ["us-east-1", "us-west-2"]
  environments = ["prod", "staging", "dev"]
  zones        = ["a", "b", "c"]
  reserved     = { datacenter = "10.0.0.0/12" }
}

output "address_plan" {
  value = module.plan.vpcs
}
TF
cd /root/cloud || exit 1
timeout -k 30 120 tofu init -input=false -no-color >/dev/null || { echo "tofu init did not finish in 120 s"; exit 1; }
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
