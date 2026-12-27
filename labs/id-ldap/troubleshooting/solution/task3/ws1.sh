ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test
changetype: modify
replace: sudoUser
sudoUser: %helpdesk
LDIF
