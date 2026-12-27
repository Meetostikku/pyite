# zconn: the ZTNA connector at head office (10.0.3.10/24, its router is hq). It dials out to the overlay and
# hosts services for it; nothing dials in. The ztna lab enrolls it and starts `ziti tunnel host`.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 10.0.3.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.3.1
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf
