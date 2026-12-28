#!/usr/bin/env bash
set -e
ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1

mkdir -p /opt/netops/intent

cat > /opt/netops/intent/r1-lo0.json <<'EOF'
{
  "admin-state": "enable",
  "description": "prod-loopback",
  "subinterface": [
    {
      "index": 0,
      "ipv4": {
        "admin-state": "enable",
        "address": [
          {
            "ip-prefix": "10.255.10.1/32"
          }
        ]
      }
    }
  ]
}
EOF

cat > /opt/netops/diff.sh <<'EOF'
#!/usr/bin/env bash
set -e
INTENT="/opt/netops/intent/r1-lo0.json"
LIVE=$(gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  get --encoding json_ietf --type config --path /interface[name=lo0] --format json \
  | jq -S '.[0].updates[0].values | to_entries[0].value | (if type == "array" then .[0] else . end) | del(.name)')
WANT=$(jq -S '.' "$INTENT")
if diff -u <(printf '%s\n' "$LIVE") <(printf '%s\n' "$WANT"); then
  echo "NO_DRIFT"
else
  echo "DRIFT_DETECTED"
  exit 1
fi
EOF
chmod +x /opt/netops/diff.sh

cat > /opt/netops/validate.sh <<'EOF'
#!/usr/bin/env bash
set -e
LO0_STATE=$(gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  get --encoding json_ietf --type state --path /interface[name=lo0]/subinterface[index=0]/oper-state --format json \
  | jq -r '.[0].updates[0].values | to_entries[0].value')
E12_STATE=$(gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  get --encoding json_ietf --type state --path /interface[name=ethernet-1/2]/oper-state --format json \
  | jq -r '.[0].updates[0].values | to_entries[0].value')
/opt/netops/diff.sh >/dev/null
if [ "$LO0_STATE" = "up" ] && [ "$E12_STATE" = "up" ]; then
  echo "VALIDATION_PASS: lo0.0=$LO0_STATE ethernet-1/2=$E12_STATE drift=none"
else
  echo "VALIDATION_FAIL: lo0.0=$LO0_STATE ethernet-1/2=$E12_STATE"
  exit 1
fi
EOF
chmod +x /opt/netops/validate.sh

cat > /opt/netops/deploy.sh <<'EOF'
#!/usr/bin/env bash
set -e
INTENT="/opt/netops/intent/r1-lo0.json"
echo "[1/3] Pushing declarative intent to r1..."
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --replace-path /interface[name=lo0] --replace-file "$INTENT" >/dev/null
echo "[2/3] Running post-change validation..."
/opt/netops/validate.sh
echo "[3/3] Recording validation report..."
echo "DEPLOY_VALIDATED $(date -u +%Y-%m-%dT%H:%M:%SZ)" > /tmp/deploy-report.txt
cat /tmp/deploy-report.txt
EOF
chmod +x /opt/netops/deploy.sh
