#!/usr/bin/env bash
# Ticket 3, on ci: validate.sh no longer read ethernet-1/2, the link the change depends on, so it passed
# with the link down. Put the check back.
set -e
cat > /opt/netops/validate.sh <<'SH'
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
SH
chmod +x /opt/netops/validate.sh
