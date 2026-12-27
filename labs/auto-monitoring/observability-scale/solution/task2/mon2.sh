# Task 2: each replica names itself in an external label; the scrape jobs stay the same on both
cat > /etc/prometheus/prometheus.yml <<YML
global:
  scrape_interval: 5s
  evaluation_interval: 5s
  external_labels:
    replica: $(hostname)
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_config_files:
  - /etc/prometheus/scrape/*.yml
YML
promtool check config /etc/prometheus/prometheus.yml
cat > /etc/default/prometheus <<'SH'
# Prometheus's command-line flags on mon2; promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s --storage.tsdb.retention.time=30d --storage.tsdb.retention.size=2GB --web.enable-admin-api"
SH
promctl apply
