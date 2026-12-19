# shop: the application server behind waf. In this series it runs a stand-in backend (ours, below): it
# answers every request with one line naming the method, the path and who connected, and logs each request,
# so you can see exactly what reached the application. It has no flaws to exploit and runs no commands.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 192.168.30.10/24 dev eth1
ip route add default via 192.168.30.1
mkdir -p /opt/shop /var/log/shop
cat > /opt/shop/backend.py <<'PY'
"""shop's stand-in backend: answer every request with what arrived, and log it (one line per request)."""
import http.server, time

LOG = "/var/log/shop/access.log"


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "shop"

    def answer(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(min(n, 1 << 20))
        peer = self.client_address[0]
        xff = self.headers.get("X-Forwarded-For", "-")
        body = f"shop: {self.command} {self.path} reached the application, from {peer}, for {xff}\n".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)
        with open(LOG, "a") as f:
            f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} peer={peer} xff={xff} {self.command} {self.path}\n")

    do_GET = do_POST = do_PUT = do_DELETE = do_HEAD = answer

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("192.168.30.10", 80), Handler).serve_forever()
PY
touch /var/log/shop/access.log
setsid python3 /opt/shop/backend.py </dev/null >/dev/null 2>&1 &
