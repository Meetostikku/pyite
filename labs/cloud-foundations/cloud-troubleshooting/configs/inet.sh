# inet: a server somewhere on the Internet. It only knows public addresses: 198.51.100.0/24 is the
# cloud provider's pool of public (elastic) addresses, reached through the internet gateway.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 up
ip addr replace 203.0.113.10/24 dev eth1
# two more Internet hosts on this one node, one address each: .20 the uptime monitor, .25 another host
ip addr replace 203.0.113.20/24 dev eth1
ip addr replace 203.0.113.25/24 dev eth1
ip route del default 2>/dev/null || true
ip route replace 198.51.100.0/24 via 203.0.113.1 dev eth1
cat > /usr/local/bin/whoami.py <<'PY'
import http.server, socket
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        xff = self.headers.get('X-Forwarded-For', '-')
        line = f"server={socket.gethostname()} client={self.client_address[0]}:{self.client_address[1]} xff={xff}"
        body = (line + "\n").encode()
        self.send_response(200); self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
        with open('/var/log/whoami.log', 'a') as f: f.write(line + "\n")
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(('0.0.0.0', 8080), H).serve_forever()
PY
pgrep -f whoami.py >/dev/null || (nohup python3 /usr/local/bin/whoami.py >/dev/null 2>&1 &)
