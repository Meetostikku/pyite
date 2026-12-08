#!/bin/sh
# Run by containerlab after links are attached: enable forwarding, MPLS and SRv6 on every data interface.
# rp_filter is left alone: a new namespace starts at 0, and a lab's own sysctls (uRPF) must survive.
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1 net.ipv6.conf.all.seg6_enabled=1 \
  net.ipv6.conf.default.seg6_enabled=1 2>/dev/null
[ -e /proc/sys/net/mpls/platform_labels ] && sysctl -qw net.mpls.platform_labels=1048575
for d in /sys/class/net/*; do
  i=$(basename "$d")
  case "$i" in lo|eth0) continue;; esac
  [ -e "/proc/sys/net/mpls/conf/$i/input" ] && echo 1 > "/proc/sys/net/mpls/conf/$i/input"
  [ -e "/proc/sys/net/ipv6/conf/$i/seg6_enabled" ] && echo 1 > "/proc/sys/net/ipv6/conf/$i/seg6_enabled"
done
exit 0
