# Task 2: live/ calls the module for the portal; moved blocks keep the three objects, so nothing is recreated
. /root/infra/secrets/dns.env
cd /root/infra/live
cat > main.tf <<'TF'
# Kestrel Water's production services: one module call each.
module "portal" {
  source    = "../modules/service"
  name      = "portal"
  addresses = ["10.20.0.10"]
  aliases   = ["www"]
}

# The portal's three objects were top-level resources before the module existed; these blocks tell OpenTofu
# they are the same objects at their new addresses, so it moves them in the state instead of recreating them.
moved {
  from = dns_a_record_set.portal
  to   = module.portal.dns_a_record_set.this
}

moved {
  from = dns_cname_record.portal_www
  to   = module.portal.dns_cname_record.alias["www"]
}

moved {
  from = local_file.portal_inventory
  to   = module.portal.local_file.inventory
}
TF
tofu init -input=false -no-color >/dev/null
tofu apply -auto-approve -input=false -no-color
