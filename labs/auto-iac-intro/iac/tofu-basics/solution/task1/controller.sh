# Task 1: the provider, one resource, then init, plan and apply
source /root/iac/secrets/dns-key.env
cd /root/iac/tofu
if ! grep -q 'dns_a_record_set" "router"' main.tf 2>/dev/null; then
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

resource "dns_a_record_set" "r1" {
  zone      = "lab.example."
  name      = "r1"
  addresses = ["10.255.0.1"]
  ttl       = 300
}
TF
fi
tofu init -no-color -input=false
tofu apply -no-color -input=false -auto-approve
