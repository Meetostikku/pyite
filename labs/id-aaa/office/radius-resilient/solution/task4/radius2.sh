# Task 4: a RadSec listener (RADIUS over TLS, RFC 6614) on TCP 2083 for sw1, which must show a client
# certificate from the office CA
R=/etc/freeradius/3.0
cat > $R/sites-available/radsec <<'CONF'
listen {
	ipaddr = *
	port = 2083
	type = auth
	proto = tcp
	virtual_server = default
	clients = radsec
	limit {
		max_connections = 16
		lifetime = 0
		idle_timeout = 600
	}
	tls {
		private_key_file = ${certdir}/lab/server.key
		certificate_file = ${certdir}/lab/server.crt
		ca_file = ${certdir}/lab/ca.crt
		tls_min_version = "1.2"
		tls_max_version = "1.3"
		require_client_cert = yes
		# room for a whole RADIUS packet (up to 4096 bytes) in each TLS read
		fragment_size = 4096
	}
}
clients radsec {
	client sw1 {
		ipaddr = 10.60.1.2
		proto = tls
		# RadSec's shared secret is fixed by RFC 6614; TLS does the protecting
		secret = radsec
		shortname = sw1-radsec
	}
}
CONF
ln -sf ../sites-available/radsec $R/sites-enabled/radsec
systemctl restart freeradius
