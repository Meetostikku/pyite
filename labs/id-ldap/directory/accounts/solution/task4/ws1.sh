ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b uid=dave,ou=people,dc=harbor,dc=test -s base pwdAccountLockedTime | grep -q '000001010000Z' || \
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: uid=dave,ou=people,dc=harbor,dc=test
changetype: modify
replace: pwdAccountLockedTime
pwdAccountLockedTime: 000001010000Z
LDIF
