# Task 3: a change for staging only: every staging record's TTL down to 60 seconds; prod's plan stays empty
. /root/infra/secrets/dns.env
cd /root/infra/envs/staging
grep -q 'ttl           = 60' main.tf || sed -i 's|^  inventory_dir = "/root/infra/out/staging"|  inventory_dir = "/root/infra/out/staging"\n  ttl           = 60|' main.tf
tofu apply -auto-approve -input=false -no-color
cd /root/infra/live && tofu plan -input=false -no-color -detailed-exitcode >/dev/null; echo "prod plan exit $?"
