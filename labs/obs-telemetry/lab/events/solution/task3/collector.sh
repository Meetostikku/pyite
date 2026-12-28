#!/bin/sh
# Task 3: the FRR side: an alert rule on frr_exporter's BGP peer state, r1 scraped and the rule evaluated every 5 s
cat > /etc/prometheus/scrape.d/r1.yml <<'YML'
scrape_configs:
  - job_name: r1-node
    scrape_interval: 15s
    static_configs: [{targets: ["172.16.3.1:9100"], labels: {source: r1}}]
  - job_name: r1-frr
    scrape_interval: 5s
    static_configs: [{targets: ["172.16.3.1:9342"], labels: {source: r1}}]
YML
cat > /etc/prometheus/rules.d/frr.yml <<'YML'
groups:
  - name: frr
    interval: 5s
    rules:
      - alert: BgpPeerDownFRR
        expr: frr_bgp_peer_state{job="r1-frr"} == 0
        annotations:
          summary: "r1's BGP session with {{ $labels.peer }} is down"
YML
prom-reload
sleep 50
