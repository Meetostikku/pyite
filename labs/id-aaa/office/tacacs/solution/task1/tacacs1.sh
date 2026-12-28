# Task 1: tac_plus-ng with the directory as its user back end, a profile per group, every command logged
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
		setenv LDAP_HOSTS = "ldaps://ldap1"
		setenv LDAP_BASE = "ou=people,dc=harbor,dc=test"
		setenv LDAP_BASE_GROUP = "ou=groups,dc=harbor,dc=test"
		setenv LDAP_USER = "cn=tacacs,ou=services,dc=harbor,dc=test"
		setenv LDAP_PASSWD = "Tacacs-2026"
		setenv LDAP_OPT_X_TLS_CACERTFILE = "/etc/tac_plus-ng/harbor-ca.crt"
		exec = /usr/local/sbin/ldapmavis-mt
	}
	login backend = mavis
	user backend = mavis
	pap backend = mavis
	device dev1 {
		address = 10.60.0.30
		key = "dev1-tacacs-secret"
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
				if (memberof =~ /^cn=netadmins,/) { profile = netadmin permit }
				if (memberof =~ /^cn=netviewers,/) { profile = netviewer permit }
			}
		}
	}
}
CFG
chmod 640 /etc/tac_plus-ng/tac_plus-ng.cfg
/usr/local/sbin/tac_plus-ng -P /etc/tac_plus-ng/tac_plus-ng.cfg && { pkill -x tac_plus-ng; for i in $(seq 50); do pgrep -x tac_plus-ng >/dev/null || break; sleep 0.2; done; /usr/local/sbin/tac_plus-ng /etc/tac_plus-ng/tac_plus-ng.cfg; }
