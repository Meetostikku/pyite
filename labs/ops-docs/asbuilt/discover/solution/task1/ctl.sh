# Task 1: core1's LLDP neighbors, as lldpd reports them, saved as JSON
set -eu
echo "solution: Task 1, core1's lldpcli JSON"
mkdir -p /root/docs
ssh -n core1 lldpcli -f json show neighbors > /root/docs/core1-lldp.json
jq -e '.lldp.interface' /root/docs/core1-lldp.json >/dev/null
