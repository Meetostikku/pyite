# Task 4: carol moves from staff to contractors in the directory (as the directory's administrator)
ldapmodify -c -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 >/dev/null 2>&1 <<'LDIF'
dn: cn=staff,ou=groups,dc=harbor,dc=test
changetype: modify
delete: member
member: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=contractors,ou=groups,dc=harbor,dc=test
changetype: modify
add: member
member: uid=carol,ou=people,dc=harbor,dc=test
LDIF
true
