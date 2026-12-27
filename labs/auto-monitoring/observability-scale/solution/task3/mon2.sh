# Task 3: send every sample to store as well, by remote write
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
YML
promtool check config /etc/prometheus/prometheus.yml
promctl reload
sleep 15
