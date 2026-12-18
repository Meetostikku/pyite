#!/bin/sh
# onprem: the customer gateway, the router in your own data center that the VPN connects
ip route del default dev eth0 2>/dev/null || true
