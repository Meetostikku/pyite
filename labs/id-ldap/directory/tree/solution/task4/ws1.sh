ldapmodify -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=staff,ou=groups,dc=harbor,dc=test
changetype: modify
delete: memberUid
memberUid: erin
LDIF
ldapdelete -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 uid=erin,ou=people,dc=harbor,dc=test
