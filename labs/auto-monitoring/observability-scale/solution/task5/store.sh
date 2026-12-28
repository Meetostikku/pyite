# Task 5: a second Prometheus on store, the site view, federates only the per-router aggregates from mon1
mkdir -p /var/lib/prometheus-site
cat > /etc/prometheus/site.yml <<'YML'
global:
  scrape_interval: 15s
scrape_configs:
  - job_name: federate
    honor_labels: true
    metrics_path: /federate
    params:
      'match[]': ['{__name__=~"router:.*"}']
    static_configs:
      - targets: ['192.168.1.10:9090']
YML
cat > /etc/default/prometheus-site <<'SH'
# the site view's command-line flags; promctl restart site applies a change
PORT=9091
FLAGS="--config.file=/etc/prometheus/site.yml --storage.tsdb.path=/var/lib/prometheus-site --web.listen-address=0.0.0.0:9091"
SH
promtool check config /etc/prometheus/site.yml
promctl apply site
sleep 35
