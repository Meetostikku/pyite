ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b cn=default,ou=policies,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || \
ldapadd -c -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: ou=policies,dc=harbor,dc=test
objectClass: organizationalUnit
ou: policies

dn: cn=default,ou=policies,dc=harbor,dc=test
objectClass: device
objectClass: pwdPolicy
cn: default
pwdAttribute: userPassword
pwdMaxFailure: 3
pwdLockout: TRUE
pwdLockoutDuration: 900
pwdFailureCountInterval: 900
pwdInHistory: 5
pwdMinLength: 12
pwdCheckQuality: 1
pwdMaxAge: 7776000
pwdExpireWarning: 1209600
pwdAllowUserChange: TRUE
LDIF
