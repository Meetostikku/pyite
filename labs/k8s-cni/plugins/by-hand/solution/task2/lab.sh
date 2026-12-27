#!/usr/bin/env bash
# Task 2: the whole life of an attachment in namespace green: ADD, CHECK, then DEL, with the ADD result
# and CHECK's exit code saved for the check. Safe to run twice: DEL leaves green empty, so ADD works again.
set -euo pipefail
[ -e /var/run/netns/green ] || ip netns add green
export CNI_PATH=/opt/cni/bin
cnitool add labnet /var/run/netns/green >/root/green-add.json
cnitool check labnet /var/run/netns/green; echo "CHECK exit $?" >/root/green-check.txt
cnitool del labnet /var/run/netns/green
