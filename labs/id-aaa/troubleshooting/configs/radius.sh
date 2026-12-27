# radius1 and radius2: the office's RADIUS servers, FreeRADIUS 3.2 (one script for both; the host name picks the
# address). As the lab starts they know their clients (r1 and sw1, each with its shared secret) and speak EAP-TTLS
# for 802.1X, but they read users and groups from ldap1 (rlm_ldap), require a Message-Authenticator and take RadSec
# from sw1, as the office runs them today. Shared secrets and passwords are lab-only test values.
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
systemctl enable freeradius >/dev/null 2>&1   # started once, at the end, with everything in place

# --- users and passwords from the directory (rlm_ldap over LDAPS)
R=/etc/freeradius/3.0
cat > $R/mods-available/ldap <<'CONF'
ldap {
	# ldap1 over TLS (LDAPS, port 636); the certificate must chain to the office CA
	server = 'ldaps://ldap1'
	identity = 'cn=radius,ou=services,dc=harbor,dc=test'
	password = 'Radius-2026'
	base_dn = 'dc=harbor,dc=test'
	user {
		base_dn = "ou=people,${..base_dn}"
		filter = "(uid=%{%{Stripped-User-Name}:-%{User-Name}})"
	}
	group {
		base_dn = "ou=groups,${..base_dn}"
		filter = '(objectClass=groupOfNames)'
		name_attribute = cn
		membership_filter = "(member=%{control:LDAP-UserDn})"
		cacheable_name = no
		cacheable_dn = no
	}
	options {
		chase_referrals = no
		res_timeout = 5
		srv_timelimit = 3
		net_timeout = 2
	}
	tls {
		ca_file = ${certdir}/lab/ca.crt
		require_cert = 'demand'
	}
	pool {
		start = 1
		min = 1
		max = ${thread[pool].max_servers}
		spare = 2
		uses = 0
		retry_delay = 5
		lifetime = 0
		idle_timeout = 60
	}
}
CONF
ln -sf ../mods-available/ldap $R/mods-enabled/ldap
# the password is checked by binding to ldap1 as the person: after the ldap lookup in authorize, Auth-Type LDAP
# (the directory never hands out the password itself), and the Auth-Type LDAP section in authenticate
for s in default inner-tunnel; do
  f=$R/sites-available/$s
  grep -q '^[[:space:]]*&Auth-Type := ldap' $f || sed -i -E 's/^(\s*)-ldap$/\1ldap\n\1if ((ok || updated) \&\& User-Password \&\& !control:Auth-Type) {\n\1\tupdate control {\n\1\t\t\&Auth-Type := ldap\n\1\t}\n\1}/' $f
  sed -i -E '/^\s*#\s*Auth-Type LDAP \{/,/^\s*#\s*\}/ s/^(\s*)#/\1/' $f
done

# --- what a login gets, from its directory groups
R=/etc/freeradius/3.0
cat > $R/policy.d/harbor <<'CONF'
# Device logins (a password straight from r1, no EAP): netadmins get privilege 15, netviewers privilege 1
# (Management-Privilege-Level, RFC 5607); anyone else is refused
harbor_device_role {
	if (LDAP-Group == "netadmins") {
		update reply {
			&Management-Privilege-Level := 15
		}
	}
	elsif (LDAP-Group == "netviewers") {
		update reply {
			&Management-Privilege-Level := 1
		}
	}
	else {
		reject
	}
}
# Desk ports (802.1X, inside the TTLS tunnel): the VLAN of the person's group (RFC 3580); no desk group, no port
harbor_desk_vlan {
	if (LDAP-Group == "contractor") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "30"
		}
	}
	elsif (LDAP-Group == "staff") {
		update outer.session-state {
			&Tunnel-Type := VLAN
			&Tunnel-Medium-Type := IEEE-802
			&Tunnel-Private-Group-Id := "10"
		}
	}
	else {
		reject
	}
}
CONF
grep -q harbor_device_role $R/sites-available/default || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tif (!\&EAP-Message) {\n\t\tharbor_device_role\n\t}/' $R/sites-available/default
grep -q harbor_desk_vlan $R/sites-available/inner-tunnel || \
  sed -i -E '0,/^post-auth \{/ s/^post-auth \{/post-auth {\n\tharbor_desk_vlan/' $R/sites-available/inner-tunnel

# --- every request from r1 and sw1 must carry a Message-Authenticator
R=/etc/freeradius/3.0
sed -i -E 's/^(\s*)require_message_authenticator = no$/\1require_message_authenticator = yes/' $R/clients.conf

# --- RadSec from sw1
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

# --- the host's packet filter (nftables): RADIUS and RadSec from the network devices, SSH and the rest as before
cat > /etc/nftables-harbor.nft <<'NFT'
table inet harbor
delete table inet harbor
table inet harbor {
	chain input {
		type filter hook input priority 0; policy accept;
		udp dport { 1812, 1813 } ip saddr { 127.0.0.1, 10.60.1.0/24 } accept
		udp dport { 1812, 1813 } drop
	}
}
NFT
nft -f /etc/nftables-harbor.nft
true
