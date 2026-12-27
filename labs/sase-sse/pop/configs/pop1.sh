# pop1: the near point of presence (PoP) of the company's security service edge: a web gateway (Squid), a
# malware scanner (c-icap with ClamAV), a firewall for the branches' tunnels (nftables) and an OpenZiti edge
# router. Branch 2's tunnel ends here from the start; branch 1's side is ready for the fwaas lab.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
POP=pop1 ADDR=198.51.100.2 GW=198.51.100.1 WGKEY='gP5RmrRaBaof65MRFEmPhejLSti1CEGZEG1uJ9nyTk8='
# --- what every PoP shares (pop1.sh and pop2.sh carry the same block) ---
ip link set eth1 mtu 1500
ip addr add $ADDR/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via $GW
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf
sysctl -qw net.ipv4.ip_forward=1
mkdir -p /etc/wireguard && (umask 077; echo "$WGKEY" > /etc/wireguard/private.key)
# what the PoP sends to the Internet for a branch leaves with the PoP's own address
nft -f - <<'NFT'
table ip pop_nat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth1" ip saddr 10.0.0.0/8 masquerade
  }
}
NFT
# tunnel NAME ADDRESS PORT PEER-KEY BRANCH-LAN BRANCH-ADDRESS: one branch's tunnel. AllowedIPs: the branch's LAN and
# its end of the tunnel. The branch dials in, so no endpoint here.
tunnel() {
  ip link add $1 type wireguard 2>/dev/null
  wg set $1 private-key /etc/wireguard/private.key listen-port $3 peer $4 allowed-ips $5,$6/32
  ip addr replace $2 dev $1
  ip link set $1 mtu 1420 up
  ip route replace $5 dev $1
}
# the web gateway's files: the inspection CA (certificate and key, for Squid to sign with), the root that signed
# the sites' certificate (to check them), the category lists, and Squid's base configuration
mkdir -p /etc/squid/categories /etc/squid/tls
cat > /etc/squid/tls/pop-ca.pem <<'PEM'
-----BEGIN CERTIFICATE-----
MIIB7DCCAZKgAwIBAgIUZo3AJzA5y0EfEwIEIU2BtZN9FAIwCgYIKoZIzj0EAwIw
QjEdMBsGA1UECgwUSGFyYm9yIEZyZWlnaHQgTGluZXMxITAfBgNVBAMMGEhhcmJv
ciBQb1AgSW5zcGVjdGlvbiBDQTAeFw0yNjEyMjQwNzAzNDlaFw0zNjEyMjEwNzAz
NDlaMEIxHTAbBgNVBAoMFEhhcmJvciBGcmVpZ2h0IExpbmVzMSEwHwYDVQQDDBhI
YXJib3IgUG9QIEluc3BlY3Rpb24gQ0EwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNC
AAQmGxBU7kFSz4gB7Dlq26C5rkWYGBl7fI3Xztk4BRnR1aSUwRZ0DaeGPzidMV2E
vrSkNunjsTSmmS8808iq0dNoo2YwZDAdBgNVHQ4EFgQUKfph8P2i0R4C5GRVw7mP
BY5ZjvEwHwYDVR0jBBgwFoAUKfph8P2i0R4C5GRVw7mPBY5ZjvEwEgYDVR0TAQH/
BAgwBgEB/wIBADAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIgBp0U
kfzi2c75JjetOtaKE4Fb4uP4N/PKLFZ0/fzOjgcCIQChNHQnpdV9tqYwXEN1jvVu
oT0DR9w/Y+uBdbjxAbLcgw==
-----END CERTIFICATE-----
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg5ak+tdqM6/t7wgNx
lX3ro0im/a8Lw3z+3HTI+RDmHgWhRANCAAQmGxBU7kFSz4gB7Dlq26C5rkWYGBl7
fI3Xztk4BRnR1aSUwRZ0DaeGPzidMV2EvrSkNunjsTSmmS8808iq0dNo
-----END PRIVATE KEY-----
PEM
cat > /etc/squid/tls/web-roots.pem <<'PEM'
-----BEGIN CERTIFICATE-----
MIIB4zCCAYmgAwIBAgIULHlNhYacoNwkOpMkdcznT1NL8RMwCgYIKoZIzj0EAwIw
PzEfMB0GA1UECgwWRXhhbXBsZSBUcnVzdCBTZXJ2aWNlczEcMBoGA1UEAwwTRXhh
bXBsZSBXZWIgUm9vdCBDQTAeFw0yNjEyMjQwNzAzNDlaFw0zNjEyMjEwNzAzNDla
MD8xHzAdBgNVBAoMFkV4YW1wbGUgVHJ1c3QgU2VydmljZXMxHDAaBgNVBAMME0V4
YW1wbGUgV2ViIFJvb3QgQ0EwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQIAvq+
mfVNaRCt5/nNcyXqesH0wKi18DZgOOYAA6mrM0QRZTJKWxTwfPYaPF457RbAqKEf
bMlCtN/e9yAdEFIYo2MwYTAdBgNVHQ4EFgQUyTVIjS7zNDsqBq0+AhtRfWRD79Qw
HwYDVR0jBBgwFoAUyTVIjS7zNDsqBq0+AhtRfWRD79QwDwYDVR0TAQH/BAUwAwEB
/zAOBgNVHQ8BAf8EBAMCAQYwCgYIKoZIzj0EAwIDSAAwRQIhAODkT2LLmhsX/r02
gfYtuzSrifNrDOVVuqB/iC0pfsWKAiBJ9PygT+GXvYdRAk6HpwZ+Tbe+YkijIs34
MZEDkbD+Dg==
-----END CERTIFICATE-----
PEM
chown -R proxy:proxy /etc/squid/tls; chmod 600 /etc/squid/tls/pop-ca.pem
printf '.casino.example\n.betting.example\n' > /etc/squid/categories/gambling
printf '.news.example\n' > /etc/squid/categories/news
printf '.bank.example\n' > /etc/squid/categories/finance
printf '.health.example\n' > /etc/squid/categories/health
printf 'files.example\nsaas.example\n' > /etc/squid/categories/business
cat > /etc/squid/squid.conf <<SQ
# The PoP's web gateway (sse-pop). This file is the base; each lab adds its part in /etc/squid/conf.d/.
visible_hostname $POP
# who may use the proxy: the branches' LANs (through a tunnel) and branch 1's public address (explicit proxy)
acl branches src 10.1.0.0/24 10.2.0.0/24 203.0.113.2/32
acl SSL_ports port 443
acl Safe_ports port 80 443
acl CONNECT method CONNECT
http_access deny !Safe_ports
http_access deny CONNECT !SSL_ports
# one line per request: time, client, result/status, method, URL, the TLS server name, what was done with TLS
logformat pop %ts.%03tu %>a %Ss/%03>Hs %rm %ru sni=%ssl::>sni tls=%ssl::bump_mode
access_log daemon:/var/log/squid/access.log pop
cache deny all
include /etc/squid/conf.d/*.conf
http_access allow branches
http_access deny all
SQ
rm -f /etc/squid/conf.d/*
printf '# lab parts go here\n' > /etc/squid/conf.d/00-readme.conf
rm -rf /var/spool/squid/ssl_db
/usr/lib/squid/security_file_certgen -c -s /var/spool/squid/ssl_db -M 4MB >/dev/null
chown -R proxy:proxy /var/spool/squid
# --- this PoP ---
# the PoP's DNS resolver, pdns1, is a server of its own on a link behind pop1 (sse-pop-protective-dns starts it)
for _ in $(seq 120); do ip link show eth2 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth2 mtu 1500
ip addr add 10.255.53.1/30 dev eth2 2>/dev/null
ip link set eth2 up
tunnel wg-br1 10.250.0.2/31 51821 ImZ65Lx0sC0b51w5sMJKvjtMsqHmFOrD3tf5aYAwllg= 10.1.0.0/24 10.250.0.3
tunnel wg-br2 10.250.0.4/31 51822 t/0v7EceA+JEY4GfzXIy2wyk3b6AMeljIVV4Deen8W0= 10.2.0.0/24 10.250.0.5
# a web server for the proxy auto-configuration (PAC) file the web-gateway lab writes, and for the page the PoP's
# DNS resolver sends people to when it blocks a name (sse-pop-protective-dns)
mkdir -p /var/www/pop
printf 'server {\n  listen 80 default_server;\n  root /var/www/pop;\n  types { application/x-ns-proxy-autoconfig pac; text/plain txt; }\n  default_type text/plain;\n}\n' \
  > /etc/nginx/sites-enabled/default
echo "Blocked by Harbor Freight Lines' DNS policy: this name is on the security team's list. Questions: the IT service desk." \
  > /var/www/pop/index.html
systemctl restart nginx
# OpenZiti: once the controller (zctl) answers, this PoP joins the overlay as edge router pop1 (in the background)
mkdir -p /etc/pyite && cat > /etc/pyite/ziti-router-join.sh <<'JOIN'
# pop1 joins the OpenZiti overlay as an edge router: it waits for the controller, asks it for a one-time
# enrollment token (a JSON Web Token, JWT), enrolls with it (the router makes its key, the controller's CA signs its
# certificate) and runs. The admin password is a test value for this lab only.
cd /var/lib && mkdir -p ziti-router && cd ziti-router
# each try: log in, get a token (a router left from a failed try is deleted first), enroll; until it works
for _ in $(seq 60); do
  [ -f pop1.cert ] && break
  ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null 2>&1 || { sleep 5; continue; }
  ziti edge delete edge-router pop1 >/dev/null 2>&1
  ziti edge create edge-router pop1 --tunneler-enabled -o pop1.jwt >/dev/null 2>&1 || { sleep 5; continue; }
  ZITI_HOME=/var/lib/ziti-router ZITI_CTRL_ADVERTISED_ADDRESS=zctl ZITI_CTRL_ADVERTISED_PORT=1280 \
  ZITI_ROUTER_ADVERTISED_ADDRESS=pop1 ZITI_ROUTER_PORT=3022 \
    ziti create config router edge --routerName pop1 -o pop1.yaml >/dev/null 2>&1
  ziti router enroll pop1.yaml --jwt pop1.jwt >>/var/log/ziti-router-enroll.log 2>&1 && break
  sleep 5
done
systemd-run --unit=ziti-router --collect --working-directory=/var/lib/ziti-router ziti router run /var/lib/ziti-router/pop1.yaml >/dev/null 2>&1
JOIN
systemd-run --unit=pyite-ziti-router-join --collect sh /etc/pyite/ziti-router-join.sh >/dev/null 2>&1
# The identity-aware proxy (sse-pop-ztna-proxy): Pomerium is installed and stopped; that lab writes its configuration.
# Its certificate, made here at lab start and signed by the PoP's CA above, names the proxy's two PYITE web pages:
# the HR application's (port 443) and the sign-in page's (port 8443), and pop1 itself. A browser reaches both pages
# through PYITE's web proxy, which checks the certificate against this CA; the home laptop checks it the same way.
mkdir -p /etc/pomerium/tls && cd /etc/pomerium/tls
sed -n '/BEGIN CERTIFICATE/,/END CERTIFICATE/p' /etc/squid/tls/pop-ca.pem > ca.crt
sed -n '/BEGIN PRIVATE KEY/,/END PRIVATE KEY/p' /etc/squid/tls/pop-ca.pem > ca.key
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/O=Harbor Freight Lines/CN=pop1" \
  -keyout proxy.key -out proxy.csr 2>/dev/null
printf 'subjectAltName=DNS:sse-pop--pop1--443.localhost,DNS:sse-pop--pop1--8443.localhost,DNS:pop1\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > proxy.ext
openssl x509 -req -in proxy.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -extfile proxy.ext -out proxy.crt 2>/dev/null
rm -f ca.key proxy.csr proxy.ext ca.srl; chmod 600 proxy.key; cd /
# the sign-in page's port, 8443, is Pomerium's own 443: one listener answers both names
nft -f - <<'NFT'
table ip pop_proxy_ports {
  chain prerouting { type nat hook prerouting priority dstnat; policy accept; tcp dport 8443 redirect to :443; }
  chain output { type nat hook output priority -100; policy accept; ip daddr 127.0.0.1 tcp dport 8443 redirect to :443; }
}
NFT
# the identity provider's issuer name resolves to idp inside the lab, as the browser reaches it through PYITE
grep -q 'sse-pop--idp--8081.localhost' /etc/hosts || echo '198.51.100.18 sse-pop--idp--8081.localhost' >> /etc/hosts
