# Task 3: the never-decrypt list: sites whose TLS the PoP passes through unopened (spliced)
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
