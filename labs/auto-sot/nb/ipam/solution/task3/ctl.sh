# Task 3: OpenTofu reserves the next free /31 for r3's planned second uplink; a second plan shows no changes
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
mkdir -p /root/sot/ipam/tofu && cd /root/sot/ipam/tofu
cat > main.tf <<'TF'
terraform {
  required_providers {
    netbox = {
      source  = "e-breuninger/netbox"
      version = "6.0.1"
    }
  }
}

# server_url and api_token come from NETBOX_SERVER_URL and NETBOX_API_TOKEN (/root/sot/netbox.env)
provider "netbox" {}

# the container the link /31s are taken from
data "netbox_prefix" "links" {
  prefix = "10.0.0.0/24"
}

# the next free /31 in it, reserved for r3's second uplink (planned, not cabled yet)
resource "netbox_available_prefix" "r3_uplink2" {
  parent_prefix_id = data.netbox_prefix.links.id
  prefix_length    = 31
  status           = "reserved"
  description      = "reserved: r3 second uplink"
}

output "r3_uplink2" {
  value = netbox_available_prefix.r3_uplink2.prefix
}
TF
tofu init -input=false -no-color >/dev/null
tofu apply -auto-approve -input=false -no-color
tofu plan -input=false -no-color -detailed-exitcode
