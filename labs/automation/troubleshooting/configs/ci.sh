#!/usr/bin/env bash
# ci, the automation runner for r1: the team's scripts as they are on Thursday morning, Dec 24.
set -e
ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1

mkdir -p /opt/netops/intent /opt/netops/reports

# CHG-311 (Mon): lo0 keeps one address; the hotfix address is retired.
cat > /opt/netops/intent/r1-lo0.json <<'JSON'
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
JSON

# CHG-314 (Tue): "more detail in the drift report"
cat > /opt/netops/diff.sh <<'SH'
#!/usr/bin/env bash
set -e
INTENT="/opt/netops/intent/r1-lo0.json"
LIVE=$(gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  get --encoding json_ietf --type state --path /interface[name=lo0] --format json \
  | jq -S '.[0].updates[0].values | to_entries[0].value | (if type == "array" then .[0] else . end) | del(.name)')
WANT=$(jq -S '.' "$INTENT")
if diff -u <(printf '%s\n' "$LIVE") <(printf '%s\n' "$WANT"); then
  echo "NO_DRIFT"
else
  echo "DRIFT_DETECTED"
  exit 1
fi
SH
chmod +x /opt/netops/diff.sh

# CHG-319 (Wed): validate.sh tidied after r2's maintenance window
cat > /opt/netops/validate.sh <<'SH'
#!/usr/bin/env bash
set -e
LO0_STATE=$(gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  get --encoding json_ietf --type state --path /interface[name=lo0]/subinterface[index=0]/oper-state --format json \
  | jq -r '.[0].updates[0].values | to_entries[0].value')
/opt/netops/diff.sh >/dev/null
if [ "$LO0_STATE" = "up" ]; then
  echo "VALIDATION_PASS: lo0.0=$LO0_STATE drift=none"
else
  echo "VALIDATION_FAIL: lo0.0=$LO0_STATE"
  exit 1
fi
SH
chmod +x /opt/netops/validate.sh

# CHG-302 (Dec 14): the nightly deploy, run at 02:00 by the team's scheduler
cat > /opt/netops/deploy.sh <<'SH'
#!/usr/bin/env bash
set -e
INTENT="/opt/netops/intent/r1-lo0.json"
echo "[1/3] Pushing declarative intent to r1..."
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=lo0] --update-file "$INTENT" >/dev/null
echo "[2/3] Running post-change validation..."
/opt/netops/validate.sh
echo "[3/3] Recording validation report..."
echo "DEPLOY_VALIDATED $(date -u +%Y-%m-%dT%H:%M:%SZ)" > /tmp/deploy-report.txt
cat /tmp/deploy-report.txt
SH
chmod +x /opt/netops/deploy.sh

# The change log and the nightly runs' last lines, written when the lab started.
cat > /opt/netops/reports/changes.log <<'LOG'
2026-12-14 CHG-302 deploy.sh: the nightly deploy of r1's lo0 intent, 02:00 (sam)
2026-12-21 CHG-311 intent: r1 lo0 keeps 10.255.10.1/32 only; 10.255.99.1/32 retired (alex)
2026-12-22 CHG-314 diff.sh: more detail in the drift report (sam)
2026-12-23 CHG-318 r2 maintenance window, the r1-r2 link (r2 team, with ci team)
2026-12-23 CHG-319 validate.sh tidied after the maintenance window (sam)
LOG
cat > /opt/netops/reports/nightly.log <<'LOG'
2026-12-21T02:00:04Z deploy.sh: DEPLOY_VALIDATED
2026-12-22T02:00:05Z deploy.sh: [2/3] validation failed (exit 1)
2026-12-23T02:00:04Z deploy.sh: [2/3] validation failed (exit 1)
2026-12-24T02:00:05Z deploy.sh: [2/3] validation failed (exit 1)
LOG
