#!/bin/sh
# Task 3: three processors on the output: drop mgmt0, keep only octets and errors, short metric names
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
    event-processors: [drop-mgmt, keep-octets-and-errors, short-names]
processors:
  drop-mgmt:
    event-drop:
      condition: '.tags.interface_name == "mgmt0"'
  keep-octets-and-errors:
    event-delete:
      value-names:
        - "/statistics/(carrier-transitions|in-packets|out-packets|.*(broadcast|multicast|unicast|discarded|fcs-error|mirror).*)$"
  short-names:
    event-strings:
      value-names: [".*"]
      transforms:
        - path-base:
            apply-on: name
YML
gnmic-ctl restart pipeline
sleep 22
