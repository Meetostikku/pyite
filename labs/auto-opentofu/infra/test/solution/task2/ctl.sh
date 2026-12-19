# Task 2: tofu test for the module: two plan-only runs against mock providers
mkdir -p /root/infra/modules/service/tests && cd /root/infra/modules/service
cat > tests/service.tftest.hcl <<'TF'
# Tests for modules/service. The mock providers stand in for dns and local, so no test touches ns1 or the disk.
mock_provider "dns" {}
mock_provider "local" {}

variables {
  name      = "portal"
  addresses = ["10.20.0.10"]
  aliases   = ["www"]
}

run "names_in_the_default_zone" {
  command = plan

  assert {
    condition     = output.fqdn == "portal.lab.example"
    error_message = "The fully qualified name should be the name plus the zone, without the trailing dot."
  }

  assert {
    condition     = dns_cname_record.alias["www"].cname == "portal.lab.example."
    error_message = "An alias must point at the service's own name, with the trailing dot."
  }

  assert {
    condition     = dns_a_record_set.this.ttl == 300
    error_message = "The default TTL should be 300 seconds."
  }
}

run "names_in_the_staging_zone" {
  command = plan

  variables {
    zone          = "stg.lab.example."
    inventory_dir = "/root/infra/out/staging"
  }

  assert {
    condition     = output.fqdn == "portal.stg.lab.example"
    error_message = "In staging the name should end in stg.lab.example."
  }

  assert {
    condition     = output.inventory_file == "/root/infra/out/staging/portal.json"
    error_message = "Staging's inventory file should be written under out/staging."
  }
}
TF
tofu init -backend=false -input=false -no-color >/dev/null
tofu test -no-color
