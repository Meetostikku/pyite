# Task 5 on ws1: two groups by DN, editors inside admins, then the editors' group renamed
S="-x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026"
if ! ldapsearch -LLL $S -b cn=wiki-admins,ou=groups,dc=harbor,dc=test -s base dn >/dev/null 2>&1; then
ldapadd $S <<'LDIF'
dn: cn=wiki-editors,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: wiki-editors
member: uid=alice,ou=people,dc=harbor,dc=test
member: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=wiki-admins,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: wiki-admins
member: uid=bob,ou=people,dc=harbor,dc=test
member: cn=wiki-editors,ou=groups,dc=harbor,dc=test
LDIF
fi
if ldapsearch -LLL $S -b cn=wiki-editors,ou=groups,dc=harbor,dc=test -s base dn >/dev/null 2>&1; then
  ldapmodrdn $S -r cn=wiki-editors,ou=groups,dc=harbor,dc=test cn=wiki-writers
fi
