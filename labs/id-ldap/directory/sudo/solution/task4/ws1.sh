ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b cn=ops,ou=groups,dc=harbor,dc=test -s base memberUid | grep -q '^memberUid: dave' && ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=ops,ou=groups,dc=harbor,dc=test
changetype: modify
delete: memberUid
memberUid: dave
LDIF
true
