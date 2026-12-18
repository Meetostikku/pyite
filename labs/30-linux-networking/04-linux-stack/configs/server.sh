ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
# Start with GRO off (enabled in Part 4) and a tight tcp_rmem ceiling (tuned in Part 1)
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
sysctl -qw net.ipv4.tcp_rmem="4096 65536 131072"

# slowreader: accepts TCP connections and stops calling recv() so rb fills and advertises win 0
cat > /usr/local/bin/slowreader <<'PY'
#!/usr/bin/env python3
"""slowreader <port>: accept TCP connections and never read from them."""
import socket, sys
port = int(sys.argv[1]) if len(sys.argv) > 1 else 7000
srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", port))
srv.listen(5)
conns = []
while True:
    c, _ = srv.accept()
    conns.append(c)
PY
chmod +x /usr/local/bin/slowreader

# udp-tiny-sink: binds UDP 9999 with a minimal receive buffer and never drains it (Part 5 drop target)
cat > /usr/local/bin/udp-tiny-sink <<'PY'
#!/usr/bin/env python3
"""udp-tiny-sink <port>: bind UDP with minimal SO_RCVBUF and never read."""
import socket, sys, time
port = int(sys.argv[1]) if len(sys.argv) > 1 else 9999
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
s.bind(("0.0.0.0", port))
while True:
    time.sleep(3600)
PY
chmod +x /usr/local/bin/udp-tiny-sink
setsid nohup /usr/local/bin/udp-tiny-sink 9999 >/dev/null 2>&1 </dev/null &
