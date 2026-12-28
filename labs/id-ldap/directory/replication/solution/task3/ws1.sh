ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b uid=frank,ou=people,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || {
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: uid=frank,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: frank
cn: Frank Osei
sn: Osei
givenName: Frank
mail: frank@harbor.test
departmentNumber: ops
uidNumber: 10006
gidNumber: 20002
homeDirectory: /home/frank
loginShell: /bin/bash
LDIF
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=ops,ou=groups,dc=harbor,dc=test
changetype: modify
add: memberUid
memberUid: frank
LDIF
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Frank-2026 uid=frank,ou=people,dc=harbor,dc=test
}
