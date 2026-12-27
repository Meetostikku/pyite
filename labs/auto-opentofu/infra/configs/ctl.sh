#!/bin/bash
# ctl: your controller. OpenTofu 1.13 with the dns and local providers (an offline mirror, pyite/auto) and the DNS
# tools. This script gives ctl its address, the secrets OpenTofu reads from the environment and from ~/.pgpass,
# and the code the series starts from: /root/infra/live, applied once with its state in a local file.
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

# --- SSH: ctl2 (your colleague Sam's controller) may copy the code from here (shared-state lab)
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG65i7AMUixR/Q8/TE41pnDORVsHu72iC98z3STJ0fKA sam@ctl2' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start ssh 2>/dev/null || systemctl start sshd 2>/dev/null

# --- the code: one root module, live/, for Kestrel Water's production DNS names and inventory files
mkdir -p /root/infra/live /root/infra/out
cat > /root/infra/live/versions.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source = "hashicorp/dns"
      version     = "3.6.2"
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
cat > /root/infra/live/main.tf <<'TF'
# The customer portal: its address, the www alias, and the inventory file the monitoring system reads.
resource "dns_a_record_set" "portal" {
  zone      = "lab.example."
  name      = "portal"
  addresses = ["10.20.0.10"]
  ttl       = 300
}

resource "dns_cname_record" "portal_www" {
  zone  = "lab.example."
  name  = "www"
  cname = "portal.lab.example."
  ttl   = 300
}

resource "local_file" "portal_inventory" {
  filename = "/root/infra/out/portal.json"
  content = jsonencode({
    name      = "portal"
    fqdn      = "portal.lab.example"
    addresses = ["10.20.0.10"]
  })
}
TF

# --- apply it once, as the team did before this series: state in /root/infra/live/terraform.tfstate
. /root/infra/secrets/dns.env
for i in $(seq 1 60); do dig +short +time=1 +tries=1 @192.168.0.53 lab.example SOA | grep -q ns1 && break; sleep 1; done
cd /root/infra/live && tofu init -input=false -no-color >/var/log/infra-init.log 2>&1 \
  && tofu apply -auto-approve -input=false -no-color >>/var/log/infra-init.log 2>&1
