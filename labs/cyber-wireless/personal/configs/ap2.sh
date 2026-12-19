#!/bin/sh
# ap2: the guest access point. It bridges the guest Wi-Fi radio to the guest wired segment (br-guest,
# to gw). A separate AP keeps the guest network on its own device and bridge.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null
ip link set eth1 up
ip link add br-guest type bridge 2>/dev/null || true
ip link set eth1 master br-guest
ip link set br-guest up
