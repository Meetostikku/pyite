# Task 1: one code base, two workspaces: the values come from a map keyed by terraform.workspace
. /root/infra/secrets/dns.env
cd /root/infra/live
if ! grep -q 'terraform.workspace' main.tf && ! [ -d /root/infra/envs/staging ]; then
cat > main.tf <<'TF'
# Kestrel Water's services. The values depend on the workspace: default is prod, staging is staging.
locals {
  envs = {
    default = {
      zone          = "lab.example."
      inventory_dir = "/root/infra/out"
      portal        = ["10.20.0.10"]
      meters        = ["10.20.0.20", "10.20.0.21"]
    }
    staging = {
      zone          = "stg.lab.example."
      inventory_dir = "/root/infra/out/staging"
      portal        = ["10.30.0.10"]
      meters        = ["10.30.0.20"]
    }
  }
  env = local.envs[terraform.workspace]
}

module "portal" {
  source        = "../modules/service"
  name          = "portal"
  zone          = local.env.zone
  addresses     = local.env.portal
  aliases       = ["www", "status"]
  inventory_dir = local.env.inventory_dir
}

module "meters" {
  source        = "../modules/service"
  name          = "meters"
  zone          = local.env.zone
  addresses     = local.env.meters
  aliases       = ["readings"]
  inventory_dir = local.env.inventory_dir
}
TF
fi
tofu workspace select default
tofu plan -input=false -no-color -detailed-exitcode >/dev/null; echo "prod plan exit $?"
if ! [ -d /root/infra/envs/staging ]; then
  tofu workspace select -or-create staging
  tofu apply -auto-approve -input=false -no-color
  tofu workspace select default
fi
