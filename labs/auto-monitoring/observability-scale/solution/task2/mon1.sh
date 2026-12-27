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
promctl apply
