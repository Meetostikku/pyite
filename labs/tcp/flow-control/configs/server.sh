ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# a server image tuned in 2005: no window scaling, small receive buffers
sysctl -qw net.ipv4.tcp_window_scaling=0
sysctl -qw net.ipv4.tcp_rmem="4096 65536 131072"
# slowreader: a program that accepts connections and then never reads (stuck, say, on a database)
cat > /usr/local/bin/slowreader <<'PY'
#!/usr/bin/env python3
"""slowreader <port>: accept connections and never read from them. Stop it with Ctrl-C or pkill."""
import socket, sys, threading, time
port = int(sys.argv[1]) if len(sys.argv) > 1 else 7000
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", port)); srv.listen(5)
print(f"slowreader: listening on {port}, reading nothing", flush=True)
conns = []
while True:
    c, peer = srv.accept(); conns.append(c)
    print(f"slowreader: {peer[0]}:{peer[1]} connected; not reading", flush=True)
PY
chmod +x /usr/local/bin/slowreader
