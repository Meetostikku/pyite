# Task 6: an Alertmanager on each replica, clustered with the other; both Prometheus servers send to both,
# without the replica label, so the two copies of an alert are the same alert
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs:
      - url: http://192.168.3.10:9099/
        send_resolved: true
YML
amtool check-config /etc/alertmanager/alertmanager.yml
case $(hostname) in
  mon1) me=192.168.1.10; peer=192.168.2.10 ;;
  mon2) me=192.168.2.10; peer=192.168.1.10 ;;
esac
cat > /etc/default/alertmanager <<SH
# Alertmanager's command-line flags on $(hostname); amctl restart applies a change
FLAGS="--config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager --web.listen-address=0.0.0.0:9093 --cluster.listen-address=$me:9094 --cluster.advertise-address=$me:9094 --cluster.peer=$peer:9094"
SH
amctl restart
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
remote_write:
  - url: http://192.168.3.10:9090/api/v1/write
alerting:
  alert_relabel_configs:
    - action: labeldrop
      regex: replica
  alertmanagers:
    - static_configs:
        - targets: ['192.168.1.10:9093', '192.168.2.10:9093']
YML
promtool check config /etc/prometheus/prometheus.yml
promctl reload
sleep 5
