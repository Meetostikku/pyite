ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b cn=replicator,ou=services,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=replicator,ou=services,dc=harbor,dc=test
objectClass: applicationProcess
objectClass: simpleSecurityObject
cn: replicator
description: ldap2 reads every entry, passwords included, to keep its copy; writes nothing
userPassword: unset
LDIF
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Repl-2026 cn=replicator,ou=services,dc=harbor,dc=test
