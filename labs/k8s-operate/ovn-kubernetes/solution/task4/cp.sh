#!/usr/bin/env bash
# Task 4: capture a ping from a to b on cp's eth1, where it leaves in Geneve, into /root/geneve.pcap.
set -euo pipefail
b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
timeout 20 tcpdump -ni eth1 -c 4 -w /root/geneve.pcap udp port 6081 2>/dev/null &
sleep 2
kubectl exec a -- ping -c 2 -W 2 "$b" >/dev/null
wait || true
