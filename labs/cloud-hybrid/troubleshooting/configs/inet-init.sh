#!/bin/sh
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
