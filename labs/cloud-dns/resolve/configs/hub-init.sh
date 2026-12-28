#!/bin/sh
# hub: the transit gateway's Linux side. Ports: eth1 vpc-app's attachment, eth2 the VPN's outside port toward the
# Internet (cloudsync puts both tunnel endpoints there, 203.0.113.11 and 203.0.113.13), eth3 the provider control network.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.23/24 dev eth3
ip link set eth3 mtu 1500 up
for p in eth1 eth2; do ip link set "$p" mtu 1500 up; done
# The tunnels' packets leave through the Internet (inet, 203.0.113.9): the Internet's route back to the customer
# gateway, which no cloud API holds.
ip route replace default via 203.0.113.9 dev eth2 onlink table 211
ip rule add pref 50 from 203.0.113.11 lookup 211 2>/dev/null
ip rule add pref 51 from 203.0.113.13 lookup 211 2>/dev/null
setsid nohup pyite-cloudsync-agent --server http://10.250.0.5:5001 --node hub >/dev/null 2>&1 < /dev/null &
# Built by hand, not from the API (moto mocks AWS only): the cloud side reaches Google Cloud's forwarding source
# range, 35.199.192.0/19, through vpc-app's attachment (cloud-dns-resolve-inbound-endpoint Part 4). The route sits in
# a table of its own (240), used for what arrives from the VPN's tunnels: a policy rule, not a route in tgw-rt, so
# hub's BGP doesn't announce it, the way Cloud Router doesn't announce the range until you add it.
for d in vpn0t1 vpn0t2; do ip rule add pref 40 iif "$d" to 35.199.192.0/19 lookup 240 2>/dev/null; done
setsid nohup sh -c 'while :; do ip route replace 35.199.192.0/19 via 10.255.1.0 dev eth1 onlink table 240 2>/dev/null; sleep 5; done' \
  >/dev/null 2>&1 < /dev/null &
