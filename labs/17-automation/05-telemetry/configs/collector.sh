#!/usr/bin/env bash
set -e
ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
mkdir -p /etc/gnmic
