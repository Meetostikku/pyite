#!/bin/bash
# user: someone on the Internet, 203.0.113.10 and 2001:db8:ffff::10, behind the Internet router inet.
pkill lldpd 2>/dev/null
ip link set eth1 mtu 1500 up
ip addr replace 203.0.113.10/24 dev eth1
ip route replace default via 203.0.113.1 dev eth1
ip -6 addr replace 2001:db8:ffff::10/64 dev eth1 nodad
ip -6 route replace default via 2001:db8:ffff::1 dev eth1
# The page web1 and web2 fetch, on IPv4 and IPv6: the image's own port 80 listener is IPv4 only, so the topology
# leaves tcp:80 out of user's NF_LISTEN and this one server, bound to ::, answers both.
mkdir -p /srv && echo "hello from user" > /srv/index.html
cd /srv && setsid nohup python3 -m http.server 80 --bind :: >/dev/null 2>&1 < /dev/null &
