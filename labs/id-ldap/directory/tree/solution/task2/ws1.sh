ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b uid=alice,ou=people,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || \
  ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -f /root/ldif/people.ldif
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b cn=staff,ou=groups,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || \
  ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -f /root/ldif/groups.ldif
ldappasswd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Alice-2026 uid=alice,ou=people,dc=harbor,dc=test
ldappasswd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Bob-2026 uid=bob,ou=people,dc=harbor,dc=test
ldappasswd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Carol-2026 uid=carol,ou=people,dc=harbor,dc=test
ldappasswd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Dave-2026 uid=dave,ou=people,dc=harbor,dc=test
ldappasswd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Erin-2026 uid=erin,ou=people,dc=harbor,dc=test
