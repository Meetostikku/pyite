# Task 3: a second call of the same module, for the meter-reading service
. /root/infra/secrets/dns.env
cd /root/infra/live
grep -q 'module "meters"' main.tf || cat >> main.tf <<'TF'

module "meters" {
  source    = "../modules/service"
  name      = "meters"
  addresses = ["10.20.0.20", "10.20.0.21"]
  aliases   = ["readings"]
}
TF
cat > outputs.tf <<'TF'
output "services" {
  description = "Each service's fully qualified name, from the module's output"
  value = {
    portal = module.portal.fqdn
    meters = module.meters.fqdn
  }
}
TF
tofu init -input=false -no-color >/dev/null
tofu apply -auto-approve -input=false -no-color
