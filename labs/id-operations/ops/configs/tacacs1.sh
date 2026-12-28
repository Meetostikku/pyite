# tacacs1: the office's TACACS+ server, tac_plus-ng, as the id-aaa module left one but reading the domain: the
# MAVIS LDAP back end (ldapmavis-mt) binds to dc1 over LDAPS as svc-tacacs, checks each password with a bind as
# the person, and gives a profile from the person's groups (netadmins: change; staff: look). Every command typed
# on r1 is recorded (accounting). Keys and passwords are lab-only test values.
# lab plumbing: this node's own name files; names come from the DC's zone ad.harbor.test (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'tacacs1\n' > /etc/hostname; hostname tacacs1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.60.0.42\ttacacs1.ad.harbor.test tacacs1\n' > /etc/hosts
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.60.0.42/24 dev eth1
install -d -m 750 /etc/tac_plus-ng /var/log/tac_plus-ng
for i in $(seq 150); do curl -fs -o /etc/tac_plus-ng/dc1-ca.crt http://10.60.0.11/ca.crt && break; sleep 2; done
cat > /etc/tac_plus-ng/tac_plus-ng.cfg <<'CFG'
#!/usr/local/sbin/tac_plus-ng
id = spawnd {
	listen = { port = 49 }
	spawn = { instances min = 1 instances max = 4 }
	background = yes
}
id = tac_plus-ng {
	log access { destination = /var/log/tac_plus-ng/access.log }
	log authz { destination = /var/log/tac_plus-ng/authz.log }
	log acct { destination = /var/log/tac_plus-ng/acct.log }
	access log = access
	authorization log = authz
	accounting log = acct
	mavis module = external-mt {
		setenv LDAP_SERVER_TYPE = "microsoft"
		setenv LDAP_HOSTS = "ldaps://dc1.ad.harbor.test"
		setenv LDAP_BASE = "OU=Staff,DC=ad,DC=harbor,DC=test"
		setenv LDAP_USER = "CN=svc-tacacs,OU=Services,DC=ad,DC=harbor,DC=test"
		setenv LDAP_PASSWD = "Svc-Tacacs-2026"
		setenv LDAP_OPT_X_TLS_CACERTFILE = "/etc/tac_plus-ng/dc1-ca.crt"
		exec = /usr/local/sbin/ldapmavis-mt
	}
	login backend = mavis
	user backend = mavis
	pap backend = mavis
	device r1 {
		address = 10.60.0.1
		key = "r1-tacacs-secret"
	}
	profile netadmin {
		script {
			if (service == shell) {
				if (cmd == "") set priv-lvl = 15
				permit
			}
		}
	}
	profile netviewer {
		script {
			if (service == shell) {
				if (cmd == "") set priv-lvl = 1
				permit
			}
		}
	}
	ruleset {
		rule {
			script {
				if (memberof =~ /^[Cc][Nn]=netadmins,/) { profile = netadmin permit }
				if (memberof =~ /^[Cc][Nn]=staff,/) { profile = netviewer permit }
			}
		}
	}
}
CFG
chmod 640 /etc/tac_plus-ng/tac_plus-ng.cfg
/usr/local/sbin/tac_plus-ng -P /etc/tac_plus-ng/tac_plus-ng.cfg > /tmp/tac_plus-ng-check.log 2>&1
pkill -x tac_plus-ng 2>/dev/null; /usr/local/sbin/tac_plus-ng /etc/tac_plus-ng/tac_plus-ng.cfg
true
