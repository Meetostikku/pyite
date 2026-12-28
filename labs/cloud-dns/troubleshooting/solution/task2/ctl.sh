#!/bin/bash
# Ticket 2: a forwarding rule for api.cloud.corp.example to dcdns, more specific than the system rule for
# cloud.corp.example, sent that one name to the data center, whose forwarder sends cloud.corp.example back to the
# inbound endpoint: a loop. Remove the rule and its association from the code and apply.
cd /root/cloud || exit 1
python3 - <<'PY'
import re
p = "resolver.tf"
s = open(p).read()
s = re.sub(r'\n# api\.cloud\.corp\.example:[^\n]*\nresource "aws_route53_resolver_rule" "api" \{.*?\n\}\n', "\n", s, flags=re.S)
s = re.sub(r'\nresource "aws_route53_resolver_rule_association" "api_app" \{.*?\n\}\n', "\n", s, flags=re.S)
open(p, "w").write(s)
PY
grep -q '"api"' resolver.tf && { echo "the api rule is still in resolver.tf"; exit 1; }
timeout -k 30 300 tofu apply -auto-approve -input=false -no-color || { echo "tofu apply did not finish in 300 s"; exit 1; }
