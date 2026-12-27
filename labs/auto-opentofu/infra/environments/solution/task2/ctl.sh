# Task 2: staging gets its own root module, its own database and its own credentials; its state moves there
. /root/infra/secrets/dns.env
mkdir -p /root/infra/envs/staging && cd /root/infra/live
if tofu workspace list -no-color | grep -qw staging; then
  tofu workspace select staging && tofu state pull > /root/infra/staging.tfstate && tofu workspace select default
fi
cd /root/infra/envs/staging
cp /root/infra/live/versions.tf versions.tf
[ -f /root/infra/live/outputs.tf ] && cp /root/infra/live/outputs.tf outputs.tf   # staging's state holds the services output too
cat > backend.tf <<'TF'
# Staging's state: database tofu_staging, as tofu_staging, a role that can't open tofu_prod.
terraform {
  backend "pg" {
    conn_str = "postgres://tofu_staging@pg/tofu_staging?sslmode=disable"
  }
}
TF
[ -f main.tf ] || cat > main.tf <<'TF'
# Kestrel Water's staging services: the same module as prod, staging's values.
module "portal" {
  source        = "../../modules/service"
  name          = "portal"
  zone          = "stg.lab.example."
  addresses     = ["10.30.0.10"]
  aliases       = ["www", "status"]
  inventory_dir = "/root/infra/out/staging"
}

module "meters" {
  source        = "../../modules/service"
  name          = "meters"
  zone          = "stg.lab.example."
  addresses     = ["10.30.0.20"]
  aliases       = ["readings"]
  inventory_dir = "/root/infra/out/staging"
}
TF
tofu init -input=false -no-color >/dev/null
[ -n "$(tofu state list 2>/dev/null)" ] || tofu state push /root/infra/staging.tfstate
tofu plan -input=false -no-color
# live/ is prod only from now on: its values written out, no workspace map
cd /root/infra/live
cat > main.tf <<'TF'
# Kestrel Water's production services: one module call each. Staging is its own root: ../envs/staging.
module "portal" {
  source    = "../modules/service"
  name      = "portal"
  addresses = ["10.20.0.10"]
  aliases   = ["www", "status"]
}

module "meters" {
  source    = "../modules/service"
  name      = "meters"
  addresses = ["10.20.0.20", "10.20.0.21"]
  aliases   = ["readings"]
}
TF
tofu workspace select default
! tofu workspace list -no-color | grep -qw staging || tofu workspace delete -force staging
tofu plan -input=false -no-color -detailed-exitcode >/dev/null; echo "prod plan exit $?"
