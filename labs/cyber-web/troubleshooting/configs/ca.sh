# ca: the lab's certificate authority, ca.pyite.lab. It stands in for a public CA: a root CA that signs one
# intermediate CA, and the intermediate signs the servers' certificates. Both are made with openssl at every
# lab start (EC P-256), and nothing here ever leaves the lab. Like a public CA, it publishes its certificates
# on its web site and signs the certificate requests sent to it (ca-sign, ours, below):
#   http://ca.pyite.lab/root.crt           the root, which browsers trust
#   http://ca.pyite.lab/intermediate.crt   the intermediate, which every server must send with its certificate
#   POST http://ca.pyite.lab/sign          a certificate request (PEM) in, a 90-day certificate (PEM) out
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 203.0.113.5/24 dev eth1
grep -q 'shop.pyite.lab' /etc/hosts || printf '203.0.113.80 shop.pyite.lab\n203.0.113.5 ca.pyite.lab\n' >> /etc/hosts

d=/root/ca
mkdir -p $d/pub && chmod 700 $d
cd $d || exit 1
if [ ! -f root.key ]; then
  openssl ecparam -name prime256v1 -genkey -noout -out root.key
  openssl req -x509 -new -key root.key -sha256 -days 3650 -subj "/O=PYITE Lab/CN=PYITE Lab Root CA" \
    -addext "basicConstraints=critical,CA:true" -addext "keyUsage=critical,keyCertSign,cRLSign" -out root.crt
  openssl ecparam -name prime256v1 -genkey -noout -out intermediate.key
  openssl req -new -key intermediate.key -subj "/O=PYITE Lab/CN=PYITE Lab Intermediate CA" -out intermediate.csr
  printf 'basicConstraints=critical,CA:true,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n' > intermediate.ext
  openssl x509 -req -in intermediate.csr -CA root.crt -CAkey root.key -CAcreateserial -sha256 -days 1825 \
    -extfile intermediate.ext -out intermediate.crt
  chmod 600 root.key intermediate.key
fi
cp root.crt intermediate.crt pub/

cat > /usr/local/bin/ca-sign.py <<'PY'
"""ca.pyite.lab's web site (ours): publish the CA certificates, and sign certificate requests for *.pyite.lab."""
import http.server, os, re, subprocess, tempfile

D = "/root/ca"


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "ca.pyite.lab"

    def reply(self, code, body, ctype="text/plain"):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        name = self.path.lstrip("/")
        if name in ("root.crt", "intermediate.crt"):
            return self.reply(200, open(f"{D}/pub/{name}", "rb").read(), "application/x-pem-file")
        self.reply(404, b"ca.pyite.lab: /root.crt, /intermediate.crt, POST /sign\n")

    def do_POST(self):
        if self.path != "/sign":
            return self.reply(404, b"not here\n")
        csr = self.rfile.read(min(int(self.headers.get("Content-Length") or 0), 65536))
        with tempfile.TemporaryDirectory() as t:
            open(f"{t}/req.csr", "wb").write(csr)
            subj = subprocess.run(["openssl", "req", "-in", f"{t}/req.csr", "-noout", "-subject", "-nameopt", "multiline"],
                                  capture_output=True, text=True).stdout
            m = re.search(r"commonName\s*=\s*([a-z0-9.-]+\.pyite\.lab)\s*$", subj, re.M)
            if not m:
                return self.reply(400, b"ca.pyite.lab signs names under pyite.lab only\n")
            cn = m.group(1)
            open(f"{t}/leaf.ext", "w").write(
                f"basicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\n"
                f"extendedKeyUsage=serverAuth\nsubjectAltName=DNS:{cn}\n")
            r = subprocess.run(["openssl", "x509", "-req", "-in", f"{t}/req.csr", "-CA", f"{D}/intermediate.crt",
                                "-CAkey", f"{D}/intermediate.key", "-CAserial", f"{D}/intermediate.srl", "-CAcreateserial",
                                "-sha256", "-days", "90", "-extfile", f"{t}/leaf.ext"], capture_output=True)
        if r.returncode:
            return self.reply(400, b"could not sign that request\n")
        with open("/var/log/ca-sign.log", "a") as f:
            f.write(f"signed {cn} for {self.client_address[0]}\n")
        self.reply(200, r.stdout, "application/x-pem-file")

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("203.0.113.5", 80), Handler).serve_forever()
PY
setsid python3 /usr/local/bin/ca-sign.py </dev/null >/dev/null 2>&1 &
