#!/bin/sh
# Task 2: a second gnmic collector: srl1's link to r1 only, sampled every second, with srl1's own timestamps
cat > /etc/gnmic/fast.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
subscriptions:
  link:
    paths:
      - "/interface[name=ethernet-1/2]/statistics/out-octets"
      - "/interface[name=ethernet-1/2]/statistics/in-octets"
    stream-mode: sample
    sample-interval: 1s
outputs:
  prom:
    type: prometheus
    listen: 127.0.0.1:9805
    metric-prefix: gnmic
    export-timestamps: true
    event-processors: [short-names]
processors:
  short-names:
    event-strings:
      value-names: [".*"]
      transforms:
        - path-base:
            apply-on: name
YML
gnmic-ctl start fast
cat > /etc/prometheus/scrape.d/gnmic-fast.yml <<'YML'
scrape_configs:
  - job_name: gnmic-fast
    scrape_interval: 1s
    static_configs: [{targets: ["127.0.0.1:9805"]}]
YML
prom-reload
sleep 10
