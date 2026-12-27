# Task 1: radius2 reads the same directory with the same policy as radius1 (the radius-directory lab's Tasks 1-2)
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
systemctl restart freeradius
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
	if (LDAP-Group == "contractors") {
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
systemctl restart freeradius
