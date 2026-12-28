ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b cn=sssd,ou=services,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: ou=services,dc=harbor,dc=test
objectClass: organizationalUnit
ou: services

dn: cn=sssd,ou=services,dc=harbor,dc=test
objectClass: applicationProcess
objectClass: simpleSecurityObject
cn: sssd
description: SSSD on the servers: reads accounts, groups and sudo rules, writes nothing
userPassword: unset
LDIF
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -s Sssd-2026 cn=sssd,ou=services,dc=harbor,dc=test
