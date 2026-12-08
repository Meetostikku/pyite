# Task 3: OpenTofu never touches what it doesn't manage. Import r2-temp, then delete it the OpenTofu way.
source /root/iac/secrets/dns-key.env
cd /root/iac/tofu
if [ -n "$(dig +short @192.168.0.53 r2-temp.lab.example)" ]; then
  cat > r2-temp.tf <<'TF'
resource "dns_a_record_set" "r2_temp" {
  zone      = "lab.example."
  name      = "r2-temp"
  addresses = ["10.255.0.2"]
  ttl       = 300
}
TF
  tofu state list | grep -q '^dns_a_record_set.r2_temp$' || tofu import -no-color -input=false dns_a_record_set.r2_temp r2-temp.lab.example.
fi
rm -f r2-temp.tf
tofu apply -no-color -input=false -auto-approve
