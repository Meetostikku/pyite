# c2: the attacker's command and control (C2) server on the Internet (203.0.113.99). It answers the
# implant's poll on TCP 8080 and writes one line per poll to /var/log/c2/beacons.log. It holds each poll
# open for 15 seconds before it answers "nothing to do", as long-polling C2 servers do. Inside the lab only.
ip link set eth1 mtu 1500
ip addr add 203.0.113.99/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 203.0.113.1
ln -sf /opt/defense-tests/defense-test-soc /usr/local/bin/defense-test-soc   # the Tests panel's defense tests
mkdir -p /var/log/c2
cat > /usr/local/bin/c2-listen <<'PY'
#!/usr/bin/env python3
import http.server, socketserver, time
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open("/var/log/c2/beacons.log", "a") as f:
            f.write("%s beacon from %s %s %s\n" % (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                    self.client_address[0], self.path, self.headers.get("User-Agent", "-")))
        time.sleep(15)
        body = b'{"task": "sleep"}\n'
        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
S(("0.0.0.0", 8080), H).serve_forever()
PY
chmod 755 /usr/local/bin/c2-listen
pgrep -f /usr/local/bin/c2-listen >/dev/null || setsid nohup /usr/local/bin/c2-listen >/dev/null 2>&1 &
true
