#!/bin/sh
# Ticket 2: srl1's uplink is ethernet-1/2; ethernet-1/20 doesn't exist, and a key that matches nothing returns nothing
sed -i 's#interface\[name=ethernet-1/20\]#interface[name=ethernet-1/2]#' /etc/gnmic/noc.yaml
gnmic-ctl restart noc
sleep 35
