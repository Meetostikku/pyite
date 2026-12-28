#!/bin/sh
# Ticket 1: srl2's uplink is sampled every 90 s, but gnmic's Prometheus output forgets a value after 60 s
# (expiration). Sample within the expiration: every 10 s, like the others.
sed -i '/^  srl2-uplink:/,/sample-interval/ s/sample-interval: 90s/sample-interval: 10s/' /etc/gnmic/noc.yaml
gnmic-ctl restart noc
sleep 150
