# Task 2: Sam copies the code (not the state) from ctl and sees the same, shared state
. /root/infra/secrets/dns.env
mkdir -p /root/infra
rsync -a --exclude .terraform --exclude 'terraform.tfstate*' ctl:/root/infra/live ctl:/root/infra/modules /root/infra/
cd /root/infra/live
tofu init -input=false -no-color >/dev/null
tofu plan -input=false -no-color
