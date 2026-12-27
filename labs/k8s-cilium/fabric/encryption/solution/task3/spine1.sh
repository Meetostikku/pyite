#!/bin/sh
# Task 3: keep WireGuard or ICMP between the racks: with encryption on, the pods' pings only as WireGuard.
# Cilium's health checks between the nodes stay plain ICMP; twelve packets leave room for some.
timeout 60 tcpdump -ni eth1 -c 12 -w /root/wg.pcap 'udp port 51871 or icmp' >/dev/null 2>&1 || true
