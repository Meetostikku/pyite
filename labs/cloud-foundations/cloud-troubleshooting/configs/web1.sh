# web1: a virtual machine (VM) in the VPC: one NIC, an address from its subnet, the implicit router at .1
pkill lldpd 2>/dev/null                               # a cloud NIC sees no LLDP; keep the link quiet
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down
ip link set eth1 address 02:00:0a:14:01:0a
ip link set eth1 up
ip addr replace 10.20.1.10/24 dev eth1
ip route del default 2>/dev/null || true             # the management network is not the VPC
ip route replace default via 10.20.1.1 dev eth1
# the booking site's front end (a stand-in): a tiny web server on port 8080 that answers with what it saw, and logs it
cat > /usr/local/bin/whoami.py <<'PY'
import http.server, socket
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        line = f"server={socket.gethostname()} client={self.client_address[0]}:{self.client_address[1]}"
        body = (line + "\n").encode()
        self.send_response(200); self.send_header('Content-Length', str(len(body))); self.end_headers()
        self.wfile.write(body)
        with open('/var/log/whoami.log', 'a') as f: f.write(line + "\n")
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(('0.0.0.0', 8080), H).serve_forever()
PY
pgrep -f whoami.py >/dev/null || (nohup python3 /usr/local/bin/whoami.py >/dev/null 2>&1 &)
