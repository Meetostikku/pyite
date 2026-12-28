# Task 4 (radius2, as on radius1): alice's router logins need her password and a TOTP code (RFC 6238) typed after it
R=/etc/freeradius/3.0
ln -sf ../mods-available/totp $R/mods-enabled/totp
cat > $R/mods-config/files/totp_users <<'USERS'
alice	TOTP-Secret := "NBQXEYTPOIWWYYLCFVQWY2LDMUWW65DQ"
USERS
cat > $R/mods-available/totp_users <<'CONF'
files totp_users {
	filename = ${modconfdir}/files/totp_users
}
CONF
ln -sf ../mods-available/totp_users $R/mods-enabled/totp_users
grep -q harbor_totp $R/policy.d/harbor || cat >> $R/policy.d/harbor <<'CONF'
harbor_totp {
	totp_users
	if (ok && &control:TOTP-Secret) {
		if (&User-Password =~ /^(.+)([0-9]{6})$/) {
			update request {
				&User-Password := "%{1}"
				&TOTP-Password := "%{2}"
			}
		}
		else {
			update request {
				&Module-Failure-Message := "totp: no code after the password"
			}
			reject
		}
	}
}
ldap_then_totp {
	ldap
	if (ok && &control:TOTP-Secret) {
		totp {
			reject = 1
		}
		if (reject) {
			update request {
				&Module-Failure-Message := "totp: code %{TOTP-Password} refused"
			}
			reject
		}
	}
}
CONF
f=$R/sites-available/default
grep -q harbor_totp $f || sed -i '0,/^\t-sql$/ s/^\t-sql$/\tharbor_totp\n\t-sql/' $f
sed -i '/^\tAuth-Type LDAP {/,/^\t}/ s/^\t\tldap$/\t\tldap_then_totp/' $f
freeradius -XC </dev/null | tail -1
systemctl restart freeradius
