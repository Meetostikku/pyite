# Task 1: radius1 reads users from ldap1 (rlm_ldap over LDAPS) and checks each password with a bind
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
