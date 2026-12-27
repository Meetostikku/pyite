# Task 2: decrypt TLS with the company's inspection CA, on the explicit port and on the intercepted one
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
