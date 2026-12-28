#!/bin/bash
# ctl: the controller the nightly prod run uses. OpenTofu 1.13 with the dns and local providers (an offline mirror, pyite/auto) and the DNS
# tools. This script gives ctl its address, the secrets OpenTofu reads from the environment and from ~/.pgpass,
# and Kestrel Water's OpenTofu code as the team left it yesterday, applied once, with its state in PostgreSQL.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null

# --- secrets, outside the code. Test values for this lab series only.
mkdir -p /root/infra/secrets && chmod 700 /root/infra/secrets
cat > /root/infra/secrets/dns.env <<'ENV'
# TSIG key for dynamic DNS updates to ns1, read by OpenTofu's dns provider (DNS_UPDATE_KEY*).
export DNS_UPDATE_KEYNAME=tofu.
export DNS_UPDATE_KEYALGORITHM=hmac-sha256
export DNS_UPDATE_KEYSECRET=Lp3h9m0bJ8x2yQpZ1v6Gk4TnR7sWc5aEfD0uYiHoKqM=
ENV
# PostgreSQL passwords, one line per database: host:port:database:user:password (libpq's password file)
cat > /root/.pgpass <<'PGPASS'
pg:5432:tofu_prod:tofu_prod:prod-state-lab-pw
pg:5432:tofu_staging:tofu_staging:staging-state-lab-pw
PGPASS
chmod 600 /root/.pgpass /root/infra/secrets/dns.env
grep -q infra/secrets/dns.env /root/.bashrc 2>/dev/null || echo '. /root/infra/secrets/dns.env' >> /root/.bashrc

# --- SSH: ctl2 (your colleague Sam's controller) copies the code from here
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG65i7AMUixR/Q8/TE41pnDORVsHu72iC98z3STJ0fKA sam@ctl2' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start ssh 2>/dev/null || systemctl start sshd 2>/dev/null

# --- the code: modules/service, and live/ (prod), with its state in PostgreSQL (database tofu_prod on pg)
mkdir -p /root/infra/modules/service /root/infra/live /root/infra/out
cat > /root/infra/modules/service/variables.tf <<'TF'
variable "name" {
  description = "The service's host name in the zone, such as portal"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", var.name))
    error_message = "name must be one DNS label in lower case: letters, digits and inner dashes."
  }
}

variable "zone" {
  description = "The DNS zone, with its trailing dot"
  type        = string
  default     = "lab.example."
}

variable "addresses" {
  description = "The service's IPv4 addresses"
  type        = list(string)
}

variable "aliases" {
  description = "Other names in the zone that point at the service (CNAME records)"
  type        = list(string)
  default     = []
}

variable "ttl" {
  description = "Time to live of every record, in seconds"
  type        = number
  default     = 300

  validation {
    condition     = var.ttl >= 60 && var.ttl <= 86400
    error_message = "ttl must be between 60 seconds and one day (86400)."
  }
}

variable "inventory_dir" {
  description = "Where the inventory file for the monitoring system is written"
  type        = string
  default     = "/root/infra/out"
}
TF
cat > /root/infra/modules/service/main.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
  }
}

locals {
  fqdn = "${var.name}.${trimsuffix(var.zone, ".")}"
}

resource "dns_a_record_set" "this" {
  zone      = var.zone
  name      = var.name
  addresses = var.addresses
  ttl       = var.ttl
}

resource "dns_cname_record" "alias" {
  for_each = toset(var.aliases)
  zone     = var.zone
  name     = each.key
  cname    = "${local.fqdn}."
  ttl      = var.ttl
}

resource "local_file" "inventory" {
  filename = "${var.inventory_dir}/${var.name}.json"
  content = jsonencode({
    name      = var.name
    fqdn      = local.fqdn
    addresses = var.addresses
    generated = timestamp()
  })
}
TF
cat > /root/infra/modules/service/outputs.tf <<'TF'
output "fqdn" {
  description = "The service's fully qualified name"
  value       = local.fqdn
}

output "inventory_file" {
  description = "The inventory file written for the monitoring system"
  value       = local_file.inventory.filename
}
TF
cat > /root/infra/live/versions.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "~> 3.6"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
  }
}

# Where to send RFC 2136 updates. The TSIG key comes from DNS_UPDATE_KEY* in the environment.
provider "dns" {
  update {
    server = "192.168.0.53"
  }
}
TF
cat > /root/infra/live/backend.tf <<'TF'
# Keep the state in PostgreSQL on pg, database tofu_prod (OpenTofu's pg backend). The user name is in the
# connection string; the password comes from ~/.pgpass, never from this file.
terraform {
  backend "pg" {
    conn_str = "postgres://tofu_prod@pg/tofu_prod?sslmode=disable"
  }
}
TF
cat > /root/infra/live/main.tf <<'TF'
# Kestrel Water's production services: one module call each.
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
cat > /root/infra/live/outputs.tf <<'TF'
output "services" {
  description = "Each service's fully qualified name, from the module's output"
  value = {
    portal = module.portal.fqdn
    meters = module.meters.fqdn
  }
}
TF

# --- yesterday's apply, from the code as it was then
. /root/infra/secrets/dns.env
# dns and pg first, each up to 300 s: on a busy Windows laptop pg took longer than the 30 s this once allowed, tofu
# init then failed (connection refused) and the setup only broke later, on the missing lock file (#2007)
# on stdout: the lab tests' SETUP-FAIL excerpt shows only stdout, and a reason on stderr alone went unseen (#2007)
infra_fail() { echo "ctl setup: $*"; [ -f /var/log/infra-init.log ] && tail -n 15 /var/log/infra-init.log; exit 1; }
up() { local what=$1 t0=$SECONDS; shift
  until "$@" 2>/dev/null; do [ $((SECONDS - t0)) -ge 300 ] && infra_fail "$what did not answer in 300 s"; sleep 1; done
  echo "ctl setup: $what answers (after $((SECONDS - t0)) s)"; }
up "dns's SOA for lab.example (192.168.0.53)" sh -c 'dig +short +time=1 +tries=1 @192.168.0.53 lab.example SOA | grep -q ns1'
up "pg's port (192.168.0.30:5432)" bash -c 'exec 3<>/dev/tcp/192.168.0.30/5432'
cd /root/infra/live || infra_fail "no /root/infra/live"
# pg's port opens before pg takes logins ("the database system is starting up"): tofu init, whose backend is pg,
# is tried again every 5 s until it succeeds, for up to 300 s (#2007)
t0=$SECONDS; n=0; : > /var/log/infra-init.log
until n=$((n + 1)); echo "--- tofu init, try $n ($(date -u +%H:%M:%SZ))" >> /var/log/infra-init.log
      tofu init -input=false -no-color >>/var/log/infra-init.log 2>&1; do
  [ $((SECONDS - t0)) -ge 300 ] && infra_fail "tofu init failed for 300 s ($n tries; /var/log/infra-init.log)"
  sleep 5
done
echo "ctl setup: tofu init done (try $n, after $((SECONDS - t0)) s)"
tofu apply -auto-approve -input=false -no-color >>/var/log/infra-init.log 2>&1 || infra_fail "tofu apply failed (/var/log/infra-init.log)"
touch /root/infra/.ready

# --- this morning's checkout: the lock file as it came back from a colleague's laptop
rm -rf /root/infra/live/.terraform
python3 - <<'PY'
# the dns provider's entry, as tofu init wrote it on that laptop (version 3.6.1, its published zip checksums)
import re
from pathlib import Path
p = Path("/root/infra/live/.terraform.lock.hcl")
entry = """provider "registry.opentofu.org/hashicorp/dns" {
  version     = "3.6.1"
  constraints = "~> 3.6"
  hashes = [
    "zh:484fbcb8f3c6156137027bcdf59a92d820c0f1d29f4dab16d1e99092fe61307f",
    "zh:6503308a9d41ca50d3ab0dc4817dadbc4c9787ad8c4a1da2de940b0decc8d472",
  ]
}"""
p.write_text(re.sub(r'provider "registry\.opentofu\.org/hashicorp/dns" \{.*?\n\}', lambda m: entry, p.read_text(), flags=re.S))
PY
