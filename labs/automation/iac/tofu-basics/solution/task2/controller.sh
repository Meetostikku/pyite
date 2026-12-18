# Task 2: one resource block for every router (for_each over a variable), a moved block, and outputs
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

variable "routers" {
  description = "Router name => loopback address"
  type        = map(string)
  default = {
    r1 = "10.255.0.1"
    r2 = "10.255.0.2"
    r3 = "10.255.0.3"
  }
}

resource "dns_a_record_set" "router" {
  for_each  = var.routers
  zone      = "lab.example."
  name      = each.key
  addresses = [each.value]
  ttl       = 300
}

# The record that Task 1 created as dns_a_record_set.r1 is now one instance of the for_each.
moved {
  from = dns_a_record_set.r1
  to   = dns_a_record_set.router["r1"]
}

output "router_names" {
  description = "Fully qualified name => loopback"
  value       = { for k, r in dns_a_record_set.router : "${k}.lab.example" => r.addresses }
}
TF
tofu apply -no-color -input=false -auto-approve
tofu output -no-color
