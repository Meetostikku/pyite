#!/bin/sh
# Ticket 3: packets-as-label turns a counter's value into a label, so every new value is a new series
sed -i 's/event-processors: \[packets-as-label, short-names\]/event-processors: [short-names]/' /etc/gnmic/noc.yaml
gnmic-ctl restart noc
sleep 35
