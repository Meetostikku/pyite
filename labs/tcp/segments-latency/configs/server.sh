ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# a file to download (the web server serves /srv on port 80)
head -c 300000 /dev/urandom > /srv/report.bin
# rpcd: a tiny request/response service on TCP 7100 (the Nagle lab)
cat > /usr/local/bin/rpcd <<'PY'
#!/usr/bin/env python3
"""rpcd: answer each 200-byte request (a 100-byte header, then a 100-byte body) with 100 bytes."""
import socket, threading
def serve(c):
    with c:
        while True:
            req = b""
            while len(req) < 200:
                part = c.recv(200 - len(req))
                if not part:
                    return
                req += part
            c.sendall(b"r" * 100)
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("0.0.0.0", 7100)); srv.listen(16)
while True:
    threading.Thread(target=serve, args=(srv.accept()[0],), daemon=True).start()
PY
chmod +x /usr/local/bin/rpcd
setsid nohup rpcd >/dev/null 2>&1 </dev/null &
# a sink for uploads on TCP 9000 (the offloads lab): read everything, keep nothing
setsid nohup socat -u TCP4-LISTEN:9000,reuseaddr,fork CREATE:/dev/null >/dev/null 2>&1 </dev/null &
