ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b ou=sudoers,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: ou=sudoers,dc=harbor,dc=test
objectClass: organizationalUnit
ou: sudoers

dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test
objectClass: sudoRole
cn: ops-admins
description: the ops team: every command, on every server
sudoUser: %ops
sudoHost: ALL
sudoRunAsUser: ALL
sudoCommand: ALL

dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test
objectClass: sudoRole
cn: helpdesk-web
description: the helpdesk: restart the web server on srv1, nothing else
sudoUser: %helpdesk
sudoHost: srv1
sudoRunAsUser: root
sudoCommand: /usr/bin/systemctl restart nginx
LDIF
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 -b cn=ops,ou=groups,dc=harbor,dc=test -s base memberUid | grep -q '^memberUid: dave' || ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026 <<'LDIF'
dn: cn=ops,ou=groups,dc=harbor,dc=test
changetype: modify
add: memberUid
memberUid: dave
LDIF
