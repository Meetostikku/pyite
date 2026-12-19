#!/bin/sh
# ap1: the staff access point. It bridges its Wi-Fi radio to the wired LAN (br-staff); it is not the
# gateway. gw routes and hands out DHCP. The radio appears after deploy, so hostapd runs in ap1-radios.sh.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null
ip link set eth1 up
ip link add br-staff type bridge 2>/dev/null || true
ip link set eth1 master br-staff
ip link set br-staff up
