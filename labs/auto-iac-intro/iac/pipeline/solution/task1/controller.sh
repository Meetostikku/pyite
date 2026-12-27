# Task 1: OpenTofu reads the same source of truth as Ansible: fabric.yml, not its own variable
source /root/iac/secrets/dns-key.env
cd /root/iac/tofu
cat > main.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
  }
}

# Where to send RFC 2136 updates. The TSIG key comes from DNS_UPDATE_KEY* in the environment.
provider "dns" {
  update {
    server = "192.168.0.53"
  }
}

# One source of truth for both tools: the file Ansible's frr role reads.
locals {
  fabric = yamldecode(file("${path.module}/../fabric.yml")).fabric
}

resource "dns_a_record_set" "router" {
  for_each  = local.fabric.routers
  zone      = "${local.fabric.domain}."
  name      = each.key
  addresses = [each.value.loopback]
  ttl       = 300
}

output "router_names" {
  description = "Fully qualified name => loopback"
  value       = { for k, r in dns_a_record_set.router : "${k}.${local.fabric.domain}" => r.addresses }
}
TF
tofu plan -no-color -input=false -detailed-exitcode
