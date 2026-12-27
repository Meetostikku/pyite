ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# one TCP segment per packet in captures (tcp-segments-latency explains offloads)
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# rpc: the client of rpcd. It writes each request in two pieces, header then body, the way many
# real protocols do. /etc/rpc.conf says whether it turns Nagle's algorithm off (TCP_NODELAY).
echo "NODELAY=0" > /etc/rpc.conf
cat > /usr/local/bin/rpc <<'PY'
#!/usr/bin/env python3
"""rpc <server> [count]: send count requests (header, then body) on one connection; print each
round trip and the median of the second half. Reads NODELAY from /etc/rpc.conf."""
import socket, statistics, sys, time
host = sys.argv[1]; n = int(sys.argv[2]) if len(sys.argv) > 2 else 20
conf = dict(l.strip().split("=", 1) for l in open("/etc/rpc.conf") if "=" in l)
nodelay = conf.get("NODELAY", "0") == "1"
s = socket.create_connection((host, 7100))
s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1 if nodelay else 0)
times = []
for i in range(n):
    t = time.monotonic()
    s.sendall(b"h" * 100); s.sendall(b"b" * 100)
    got = 0
    while got < 100:
        got += len(s.recv(100 - got))
    times.append((time.monotonic() - t) * 1000)
    time.sleep(0.1)
print("NODELAY=%d  round trips (ms): %s" % (nodelay, " ".join("%.0f" % x for x in times)))
print("median of the last %d: %.0f ms" % (n - n // 2, statistics.median(times[n // 2:])))
PY
chmod +x /usr/local/bin/rpc
