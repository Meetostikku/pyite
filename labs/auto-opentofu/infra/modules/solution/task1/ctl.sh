# Task 1: the module modules/service: inputs, the three resources, outputs
mkdir -p /root/infra/modules/service && cd /root/infra/modules/service
cat > variables.tf <<'TF'
variable "name" {
  description = "The service's host name in the zone, such as portal"
  type        = string
}

variable "zone" {
  description = "The DNS zone, with its trailing dot"
  type        = string
  default     = "lab.example."
}

variable "addresses" {
  description = "The service's IPv4 addresses"
  type        = list(string)
}

variable "aliases" {
  description = "Other names in the zone that point at the service (CNAME records)"
  type        = list(string)
  default     = []
}

variable "ttl" {
  description = "Time to live of every record, in seconds"
  type        = number
  default     = 300
}

variable "inventory_dir" {
  description = "Where the inventory file for the monitoring system is written"
  type        = string
  default     = "/root/infra/out"
}
TF
cat > main.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
  }
}

locals {
  fqdn = "${var.name}.${trimsuffix(var.zone, ".")}"
}

resource "dns_a_record_set" "this" {
  zone      = var.zone
  name      = var.name
  addresses = var.addresses
  ttl       = var.ttl
}

resource "dns_cname_record" "alias" {
  for_each = toset(var.aliases)
  zone     = var.zone
  name     = each.key
  cname    = "${local.fqdn}."
  ttl      = var.ttl
}

resource "local_file" "inventory" {
  filename = "${var.inventory_dir}/${var.name}.json"
  content = jsonencode({
    name      = var.name
    fqdn      = local.fqdn
    addresses = var.addresses
  })
}
TF
cat > outputs.tf <<'TF'
output "fqdn" {
  description = "The service's fully qualified name"
  value       = local.fqdn
}

output "inventory_file" {
  description = "The inventory file written for the monitoring system"
  value       = local_file.inventory.filename
}
TF
tofu init -backend=false -input=false -no-color >/dev/null && tofu validate -no-color
