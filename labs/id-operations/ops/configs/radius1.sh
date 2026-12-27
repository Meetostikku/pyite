# radius1: the office's RADIUS server, FreeRADIUS 3.2, as the id-aaa module left one but reading the domain:
# rlm_ldap over LDAPS to dc1, bound as the service account svc-radius, and every password checked by an LDAP
# bind as the person. Its one client here is the office Wi-Fi controller (ws1 plays it with radclient).
# Shared secrets and passwords are lab-only test values.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'radius1\n' > /etc/hostname; hostname radius1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.41\tradius1.ad.harbor.test radius1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.41/24 dev eth1
R=/etc/freeradius/3.0
# dc1's CA certificate, so rlm_ldap can check dc1's name on LDAPS
install -d -o freerad -g freerad -m 750 $R/certs/lab
for i in $(seq 150); do curl -fs -o $R/certs/lab/dc1-ca.crt http://10.60.0.11/ca.crt && break; sleep 2; done
cat > $R/clients.conf <<'CONF'
# localhost: radtest on this server
client localhost {
	ipaddr = 127.0.0.1
	secret = testing123
}
# the office Wi-Fi controller (WPA2-Enterprise, as in cyber-wireless); ws1 asks as it would, with radclient
client wifi {
	ipaddr = 10.60.0.31
	secret = wifi-lab-secret
	shortname = wifi
	require_message_authenticator = yes
}
CONF
# no EAP here (the Wi-Fi's EAP is lab cyber-wireless's subject) and no users file: the directory decides
rm -f $R/mods-enabled/eap $R/mods-enabled/files $R/sites-enabled/inner-tunnel
cat > $R/mods-available/ldap <<'CONF'
ldap {
	# dc1 over TLS (LDAPS, port 636); its certificate must chain to dc1's CA
	server = 'ldaps://dc1.ad.harbor.test'
	identity = 'CN=svc-radius,OU=Services,DC=ad,DC=harbor,DC=test'
	password = 'Svc-Radius-2026'
	base_dn = 'DC=ad,DC=harbor,DC=test'
	user {
		base_dn = "OU=Staff,${..base_dn}"
		filter = "(&(objectClass=user)(sAMAccountName=%{%{Stripped-User-Name}:-%{User-Name}}))"
	}
	group {
		base_dn = "OU=Staff,${..base_dn}"
		filter = '(objectClass=group)'
		name_attribute = cn
		membership_attribute = 'memberOf'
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
		ca_file = ${certdir}/lab/dc1-ca.crt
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
# the office's one virtual server: find the person in the domain, then check the password with a bind as them
# (Auth-Type LDAP: AD never hands out a password), and answer the Wi-Fi's accounting records
cat > $R/sites-available/default <<'CONF'
server default {
	listen {
		type = auth
		ipaddr = *
		port = 0
	}
	listen {
		type = acct
		ipaddr = *
		port = 0
	}
	authorize {
		preprocess
		ldap
		if ((ok || updated) && User-Password && !control:Auth-Type) {
			update control {
				&Auth-Type := ldap
			}
		}
	}
	authenticate {
		Auth-Type LDAP {
			ldap
		}
	}
	preacct {
		preprocess
		acct_unique
	}
	# accounting records (Start, Stop) are answered, and not kept anywhere yet
	accounting {
		ok
	}
	post-auth {
		Post-Auth-Type REJECT {
			attr_filter.access_reject
		}
	}
}
CONF
# log every accept and reject, with the user name
sed -i -E 's/^(\s*)auth = no/\1auth = yes/' $R/radiusd.conf
freeradius -C >/tmp/freeradius-check.log 2>&1 || freeradius -XC > /tmp/freeradius-check.log 2>&1
systemctl enable freeradius >/dev/null 2>&1; systemctl restart freeradius
true
