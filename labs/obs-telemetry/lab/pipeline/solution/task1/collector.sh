#!/bin/sh
# Task 1: one gnmic collector for both SR Linux routers, every interface's statistics every 10 s,
# kept for Prometheus to scrape on 127.0.0.1:9804
cat > /etc/gnmic/pipeline.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
  srl2: {address: "172.16.2.1:57400"}
subscriptions:
  if-stats:
    paths:
      - "/interface[name=*]/statistics"
    stream-mode: sample
    sample-interval: 10s
outputs:
  prom:
    type: prometheus
    listen: 127.0.0.1:9804
    metric-prefix: gnmic
YML
gnmic-ctl start pipeline
sleep 12
