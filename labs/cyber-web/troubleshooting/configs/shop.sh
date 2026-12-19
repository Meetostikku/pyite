# shop: the application server, on its own network behind waf. As in the waf series it runs a stand-in backend
# (ours, below): it answers every request with one line naming the method, the path, who connected and what
# the proxy said about the customer, and it logs each request. It has no flaws to exploit and runs no commands.
# One setting matters here, in /etc/shop/shop.conf: the pages that need HTTPS (logins, the account). The shop
# only sees waf's plain HTTP connection, so it trusts waf's X-Forwarded-Proto header to tell it how the
# customer connected, and sends anyone who came over plain HTTP to the https:// address of the same page.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 192.168.30.10/24 dev eth1
ip route add default via 192.168.30.1
mkdir -p /opt/shop /var/log/shop /etc/shop
cat > /etc/shop/shop.conf <<'CONF'
# The shop's settings (read at every request).
# require_https: pages that must be opened over HTTPS. A request for one of them that did not arrive over
# HTTPS is redirected (301) to the same page at https://. Behind a proxy the shop can't see the customer's
# connection, so it believes X-Forwarded-Proto, but only from the proxies listed in trusted_proxies.
require_https = /login /account
trusted_proxies = 192.168.30.1
CONF
cat > /opt/shop/backend.py <<'PY'
"""shop's stand-in backend: answer every request with what arrived, and log it (one line per request)."""
import http.server, time

LOG = "/var/log/shop/access.log"


def settings():
    s = {}
    for line in open("/etc/shop/shop.conf"):
        if "=" in line and not line.lstrip().startswith("#"):
            k, v = line.split("=", 1)
            s[k.strip()] = v.split()
    return s


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "shop"

    def answer(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(min(n, 1 << 20))
        s = settings()
        peer = self.client_address[0]
        xff = self.headers.get("X-Forwarded-For", "-")
        proto = self.headers.get("X-Forwarded-Proto", "-") if peer in s.get("trusted_proxies", []) else "-"
        page = self.path.split("?", 1)[0]
        if proto != "https" and any(page == p or page.startswith(p + "/") for p in s.get("require_https", [])):
            code, body = 301, b""
            self.send_response(301)
            self.send_header("Location", f"https://{self.headers.get('Host', 'shop.pyite.lab')}{self.path}")
        else:
            code = 200
            body = (f"shop: {self.command} {self.path} reached the application, from {peer}, "
                    f"for {xff}, proto {proto}\n").encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)
        with open(LOG, "a") as f:
            f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} peer={peer} xff={xff} proto={proto} "
                    f"{self.command} {self.path} {code}\n")

    do_GET = do_POST = do_PUT = do_DELETE = do_HEAD = answer

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("192.168.30.10", 80), Handler).serve_forever()
PY
touch /var/log/shop/access.log
setsid python3 /opt/shop/backend.py </dev/null >/dev/null 2>&1 &
