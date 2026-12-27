# Task 1: adopt the record someone made by hand before OpenTofu, without recreating it
source /root/iac/secrets/dns-key.env
cd /root/iac/tofu
cat > imported.tf <<'TF'
# controller.lab.example existed before OpenTofu did; this block adopts it into the state.
import {
  to = dns_a_record_set.controller
  id = "controller.lab.example."
}

resource "dns_a_record_set" "controller" {
  zone      = "lab.example."
  name      = "controller"
  addresses = ["192.168.0.10"]
  ttl       = 300
}
TF
tofu apply -no-color -input=false -auto-approve
