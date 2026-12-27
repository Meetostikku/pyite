#!/usr/bin/env bash
# Task 5: Traefik on a-w sends to the shop pod on a-cp inside VXLAN: outer 192.168.2.12 to 192.168.1.10, UDP 8472, to the
# VXLAN device flannel.1 on a-cp, whose MAC address a-w's forwarding database maps to 192.168.1.10.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 10 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
mkdir -p /root/answers
ans() { touch /root/answers/walk; sed -i "/^$1=/d" /root/answers/walk; echo "$1=$2" >>/root/answers/walk; }
ans vtep_mac "$(cat /sys/class/net/flannel.1/address)"
