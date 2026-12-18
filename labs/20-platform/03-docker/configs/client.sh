#!/usr/bin/env bash
# client: another machine on the same LAN as dockerhost (192.168.50.0/24), plus VLAN 60 on eth1.60.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.50.100/24 dev eth1
ip link show eth1.60 >/dev/null 2>&1 || ip link add link eth1 name eth1.60 type vlan id 60
ip link set eth1.60 up
ip addr replace 192.168.60.100/24 dev eth1.60
