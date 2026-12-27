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
tunnel wg-br1 10.250.0.2/31 51821 ImZ65Lx0sC0b51w5sMJKvjtMsqHmFOrD3tf5aYAwllg= 10.1.0.0/24 10.250.0.3
tunnel wg-br2 10.250.0.4/31 51822 t/0v7EceA+JEY4GfzXIy2wyk3b6AMeljIVV4Deen8W0= 10.2.0.0/24 10.250.0.5
# a web server for the proxy auto-configuration (PAC) file the web-gateway lab writes
mkdir -p /var/www/pop
printf 'server {\n  listen 80 default_server;\n  root /var/www/pop;\n  types { application/x-ns-proxy-autoconfig pac; text/plain txt; }\n}\n' \
  > /etc/nginx/sites-enabled/default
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

# --- sse-pop web-gateway task1 ---
cat > /etc/squid/conf.d/10-explicit.conf <<'CONF'
# the explicit proxy: clients that are told about the proxy send it every request
http_port 3128
CONF
systemctl restart squid

# --- sse-pop web-gateway task2 ---
cat > /var/www/pop/proxy.pac <<'PAC'
function FindProxyForURL(url, host) {
  // the company's own networks and plain host names: straight there, never through the PoP
  if (isPlainHostName(host) || isInNet(dnsResolve(host), "10.0.0.0", "255.0.0.0"))
    return "DIRECT";
  // everything else through the near PoP; if it doesn't answer, through the far one
  return "PROXY pop1:3128; PROXY pop2:3128";
}
PAC

# --- sse-pop web-gateway task3 ---
cat > /etc/squid/conf.d/20-intercept.conf <<'CONF'
# intercepted traffic: clients that don't know about the proxy; nftables redirects it here
http_port 3129 intercept
CONF
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "wg-br2" tcp dport 80 redirect to :3129
  }
}
NFT
systemctl restart squid

# --- sse-pop categories-tls task1 ---
cat > /etc/squid/conf.d/30-categories.conf <<'CONF'
# URL categories are lists of domains (/etc/squid/categories/); a leading dot means the domain and every name under it
acl cat_gambling dstdomain "/etc/squid/categories/gambling"
http_access deny cat_gambling
CONF
systemctl restart squid

# --- sse-pop categories-tls task2 ---
cat > /etc/squid/conf.d/10-explicit.conf <<'CONF'
# the explicit proxy; ssl-bump: for a CONNECT, Squid may open the TLS itself with a certificate it makes and signs
http_port 3128 ssl-bump tls-cert=/etc/squid/tls/pop-ca.pem generate-host-certificates=on dynamic_cert_mem_cache_size=4MB
CONF
cat > /etc/squid/conf.d/20-intercept.conf <<'CONF'
# intercepted traffic: plain HTTP on 3129, TLS on 3130 (nftables redirects both here)
http_port 3129 intercept
https_port 3130 intercept ssl-bump tls-cert=/etc/squid/tls/pop-ca.pem generate-host-certificates=on dynamic_cert_mem_cache_size=4MB
CONF
cat > /etc/squid/conf.d/40-tls.conf <<'CONF'
# the helper that makes and caches the certificates Squid presents, and the roots it checks the real sites against
sslcrtd_program /usr/lib/squid/security_file_certgen -s /var/spool/squid/ssl_db -M 4MB
tls_outgoing_options cafile=/etc/squid/tls/web-roots.pem
# step 1: read the client's hello (the server name), then decrypt everything
acl step1 at_step SslBump1
ssl_bump peek step1
ssl_bump bump all
CONF
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "wg-br2" tcp dport 80 redirect to :3129
    iifname "wg-br2" tcp dport 443 redirect to :3130
  }
}
NFT
systemctl restart squid

# --- sse-pop categories-tls task3 ---
cat > /etc/squid/never-decrypt <<'LIST'
# the PoP never decrypts people's banking or health: spliced by the TLS server name
.bank.example
.health.example
LIST
cat > /etc/squid/conf.d/40-tls.conf <<'CONF'
# the helper that makes and caches the certificates Squid presents, and the roots it checks the real sites against
sslcrtd_program /usr/lib/squid/security_file_certgen -s /var/spool/squid/ssl_db -M 4MB
tls_outgoing_options cafile=/etc/squid/tls/web-roots.pem
# step 1: read the client's hello (the server name); splice the never-decrypt list; decrypt the rest
acl step1 at_step SslBump1
acl never_decrypt ssl::server_name "/etc/squid/never-decrypt"
ssl_bump peek step1
ssl_bump splice never_decrypt
ssl_bump bump all
CONF
systemctl restart squid

# --- sse-pop malware-scan task1 ---
grep -q '^Include clamav_mod.conf' /etc/c-icap/c-icap.conf || echo 'Include clamav_mod.conf' >> /etc/c-icap/c-icap.conf
grep -q '^Include virus_scan.conf' /etc/c-icap/c-icap.conf || echo 'Include virus_scan.conf' >> /etc/c-icap/c-icap.conf
systemctl restart c-icap

# --- sse-pop malware-scan task2 ---
cat > /etc/squid/conf.d/50-icap.conf <<'CONF'
icap_enable on
# bypass=off: if the scanner can't be reached, Squid refuses the response instead of passing it unscanned
icap_service av_resp respmod_precache icap://127.0.0.1:1344/avscan bypass=off
adaptation_access av_resp allow all
CONF
systemctl restart squid

# --- sse-pop fwaas task2 ---
nft -f - <<'NFT'
table inet fwaas
delete table inet fwaas
table inet fwaas {
  counter br1_allowed { }
  counter br1_denied { }
  counter br2_allowed { }
  counter br2_denied { }
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state established,related accept
    iifname "wg-br1" jump site_br1
    iifname "wg-br2" jump site_br2
  }
  # branch 1, the office: DNS, the web, and ping
  chain site_br1 {
    ip daddr 192.0.2.53 udp dport 53 counter name br1_allowed accept
    tcp dport { 80, 443 } counter name br1_allowed accept
    icmp type echo-request counter name br1_allowed accept
    counter name br1_denied drop
  }
  # branch 2, the shop: DNS and the web only
  chain site_br2 {
    ip daddr 192.0.2.53 udp dport 53 counter name br2_allowed accept
    tcp dport { 80, 443 } counter name br2_allowed accept
    counter name br2_denied drop
  }
}
NFT

# --- sse-pop fwaas task3 ---
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname { "wg-br1", "wg-br2" } tcp dport 80 redirect to :3129
    iifname { "wg-br1", "wg-br2" } tcp dport 443 redirect to :3130
  }
}
NFT
