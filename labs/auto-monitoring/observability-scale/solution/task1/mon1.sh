# Task 1: keep 30 days or 2 GB of blocks, whichever limit comes first, and turn on the admin API for snapshots
cat > /etc/default/prometheus <<'SH'
# Prometheus's command-line flags on mon1; promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s --storage.tsdb.retention.time=30d --storage.tsdb.retention.size=2GB --web.enable-admin-api"
SH
promctl restart
curl -s http://127.0.0.1:9090/api/v1/status/flags | jq -r '.data | "retention.time \(."storage.tsdb.retention.time"), retention.size \(."storage.tsdb.retention.size")"'
# a snapshot writes everything Prometheus holds, the in-memory head too, as compressed blocks on disk
curl -s -X POST http://127.0.0.1:9090/api/v1/admin/tsdb/snapshot
ls /var/lib/prometheus/snapshots
