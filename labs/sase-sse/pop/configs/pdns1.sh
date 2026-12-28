# pdns1: pop1's DNS resolver, a server of its own inside the point of presence (10.255.53.2/30, its router is pop1).
# Unbound is installed and stopped; sse-pop-protective-dns writes its configuration and starts it. Its own
# questions go to the lab's DNS server on web, the in-lab Internet's stand-in for the DNS beyond the PoP.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 10.255.53.2/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.255.53.1
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf
mkdir -p /etc/unbound/unbound.conf.d /etc/unbound/rpz
