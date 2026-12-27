S="-x -ZZ -H ldap://ldap1.harbor.test"
for p in Wrong-1 Wrong-2 Wrong-3; do ldapwhoami $S -D uid=bob,ou=people,dc=harbor,dc=test -w $p >/dev/null 2>&1; done
ldapmodify $S -D uid=carol,ou=people,dc=harbor,dc=test -w Carol-2026 <<'LDIF'
dn: uid=bob,ou=people,dc=harbor,dc=test
changetype: modify
delete: pwdAccountLockedTime
LDIF
ldapwhoami $S -D uid=bob,ou=people,dc=harbor,dc=test -w Bob-2026
