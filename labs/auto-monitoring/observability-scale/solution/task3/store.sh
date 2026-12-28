# Task 3: store's Prometheus accepts remote write, keeps 90 days, and scrapes the three Prometheus servers
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['192.168.1.10:9090']
        labels: {monitor: mon1}
      - targets: ['192.168.2.10:9090']
        labels: {monitor: mon2}
      - targets: ['127.0.0.1:9090']
        labels: {monitor: store}
YML
cat > /etc/default/prometheus <<'SH'
# Prometheus's command-line flags on store; promctl restart applies a change
FLAGS="--config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --rules.alert.resend-delay=10s --storage.tsdb.retention.time=90d --web.enable-remote-write-receiver"
SH
promtool check config /etc/prometheus/prometheus.yml
promctl apply
# as a learner does, look before moving on: wait (up to 30 s) until store has scraped itself and holds both
# replicas' samples, so Task 4's restart has a first start time on record to change from
for i in $(seq 30); do
  [ "$(prom 'count(up{monitor="store"} == 1) + count(count by (replica) (up{job="routers"}))' | awk '{print $NF}')" = 3 ] && break
  sleep 1
done
prom 'count by (replica) (up{job="routers"})'
