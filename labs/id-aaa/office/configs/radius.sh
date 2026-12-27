# radius1 and radius2: the office's RADIUS servers, FreeRADIUS 3.2 (one script for both; the host name picks the
# address). As the lab starts they know their clients (r1 and sw1, each with its shared secret) and speak EAP-TTLS
# for 802.1X, but they have no users at all: no `users` file, and no directory yet. Every login is refused until
# the lab connects them to ldap1 (rlm_ldap). Shared secrets and passwords are lab-only test values.
h=$(hostname)
case "$h" in radius1) ip=10.60.0.11 ;; *) ip=10.60.0.12 ;; esac
ip link set eth1 mtu 1500
ip addr add $ip/24 dev eth1
ip route replace default via 10.60.0.1 dev eth1
R=/etc/freeradius/3.0

# lab plumbing: this server's TLS key and certificate, from the lab CA on ldap1 (see ldap1's init), and the CA
install -d -o freerad -g freerad -m 750 $R/certs/lab
for i in $(seq 120); do   # up to 4 minutes; a start that needs longer is a bug to see
  [ $((i % 15)) -eq 0 ] && echo "$h: waiting for its certificate from ldap1 ($((i * 2)) s)"
  curl -fs -o $R/certs/lab/ca.crt http://ldap1:8001/$h/ca.crt && \
  curl -fs -o $R/certs/lab/server.crt http://ldap1:8001/$h/$h.harbor.test.crt && \
  curl -fs -o $R/certs/lab/server.key http://ldap1:8001/$h/$h.harbor.test.key && break
  sleep 2
done
chown freerad:freerad $R/certs/lab/*; chmod 640 $R/certs/lab/server.key
cp $R/certs/lab/ca.crt /usr/local/share/ca-certificates/harbor-lab-ca.crt && update-ca-certificates >/dev/null 2>&1

# The clients: who may ask this server, from which address, with which shared secret
cat > $R/clients.conf <<'CONF'
# localhost: radtest on this server
client localhost {
	ipaddr = 127.0.0.1
	secret = testing123
}
# r1: SSH logins to the router (pam_radius)
client r1 {
	ipaddr = 10.60.0.1
	secret = r1-lab-secret
	shortname = r1
	# set to no years ago for a switch that couldn't sign its requests; nothing here needs it any more
	require_message_authenticator = no
}
# sw1: 802.1X on the desk ports (hostapd)
client sw1 {
	ipaddr = 10.60.1.2
	secret = sw1-lab-secret
	shortname = sw1
	require_message_authenticator = no
}
CONF

# EAP for the desk ports: TTLS only, with the lab certificate; inside the tunnel the password itself (PAP), so
# the server can check it with an LDAP bind (MSCHAPv2 would need the NT hash of the password, which the
# directory doesn't keep)
cat > $R/mods-available/eap <<'CONF'
eap {
	default_eap_type = ttls
	timer_expire = 60
	max_sessions = ${max_requests}
	tls-config tls-common {
		private_key_file = ${certdir}/lab/server.key
		certificate_file = ${certdir}/lab/server.crt
		ca_file = ${certdir}/lab/ca.crt
		cipher_list = "DEFAULT"
		tls_min_version = "1.2"
		tls_max_version = "1.3"
	}
	ttls {
		tls = tls-common
		default_eap_type = pap
		virtual_server = "inner-tunnel"
	}
}
CONF
# No users file: the `files` module is turned off (its examples stay in mods-config, unused)
rm -f $R/mods-enabled/files $R/mods-enabled/eap; ln -s ../mods-available/eap $R/mods-enabled/eap
sed -i -E 's/^(\s*)files$/\1#files/' $R/sites-available/default $R/sites-available/inner-tunnel
# Log every accept and reject, with the user name
sed -i -E 's/^(\s*)auth = no/\1auth = yes/' $R/radiusd.conf
systemctl enable --now freeradius >/dev/null 2>&1; systemctl restart freeradius
true
