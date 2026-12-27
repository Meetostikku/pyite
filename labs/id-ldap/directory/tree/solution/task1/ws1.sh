ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b dc=harbor,dc=test -s base dn >/dev/null 2>&1 || \
  ldapadd -x -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -f /root/ldif/base.ldif
