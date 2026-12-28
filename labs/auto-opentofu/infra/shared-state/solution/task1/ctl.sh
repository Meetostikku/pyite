# Task 1: move the state from the local file into PostgreSQL (the pg backend), keeping every resource
. /root/infra/secrets/dns.env
cd /root/infra/live
cat > backend.tf <<'TF'
# Keep the state in PostgreSQL on pg, database tofu_prod (OpenTofu's pg backend). The user name is in the
# connection string; the password comes from ~/.pgpass, never from this file.
terraform {
  backend "pg" {
    conn_str = "postgres://tofu_prod@pg/tofu_prod?sslmode=disable"
  }
}
TF
tofu init -migrate-state -force-copy -input=false -no-color
tofu state list
