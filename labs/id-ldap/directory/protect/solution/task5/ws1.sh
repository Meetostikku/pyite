ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=dave,ou=people,dc=harbor,dc=test -w Dave-Temp-2026 >/dev/null 2>&1 || \
  ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D uid=carol,ou=people,dc=harbor,dc=test -w Carol-2026 -s Dave-Temp-2026 uid=dave,ou=people,dc=harbor,dc=test
