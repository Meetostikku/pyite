cat > /usr/local/bin/disk-alert <<'SCRIPT'
#!/bin/bash
# disk-alert: the monitoring system runs "disk-alert 42" with the per cent of / in use.
used=$1
limit=80
if [[ $used -gt $limit ]]; then
  echo "ALERT: / is $used% full (limit $limit%)"
else
  echo "ok: / is $used% full (limit $limit%)"
fi
SCRIPT
chmod 755 /usr/local/bin/disk-alert
