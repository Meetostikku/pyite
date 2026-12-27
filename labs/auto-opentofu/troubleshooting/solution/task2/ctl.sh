# Ticket 2: the lock file pins hashicorp/dns 3.6.1, which this site's provider mirror doesn't have; the code allows
# ~> 3.6. Let tofu init pick again within the constraint (3.6.2) and record it in the lock file.
. /root/infra/secrets/dns.env
cd /root/infra/live
tofu init -upgrade -input=false -no-color
grep -A2 'hashicorp/dns' .terraform.lock.hcl
