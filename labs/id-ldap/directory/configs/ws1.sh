# ws1: the admin's workstation. ldap-utils (ldapsearch, ldapadd, ldapmodify, ldappasswd) talk to the directory
# from here; /root/ldif holds the office's entries, from HR's export, for lab ldap-directory-tree.
ip link set eth1 mtu 1500
ip addr add 10.20.0.31/24 dev eth1
# lab plumbing: the office's full names (DNS for harbor.test comes in the Kerberos module)
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' \
  '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts
mkdir -p /root/answers
mkdir -p /root/ldif
cat > /root/ldif/base.ldif <<'LDIF'
# The top of the Harbor tree and its two branches: people and groups.
dn: dc=harbor,dc=test
objectClass: dcObject
objectClass: organization
dc: harbor
o: Harbor Logistics

dn: ou=people,dc=harbor,dc=test
objectClass: organizationalUnit
ou: people

dn: ou=groups,dc=harbor,dc=test
objectClass: organizationalUnit
ou: groups
LDIF
cat > /root/ldif/people.ldif <<'LDIF'
# The office's people, from HR's export. No passwords: those are set with ldappasswd, which the server hashes.
dn: uid=alice,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: alice
cn: Alice Ng
sn: Ng
givenName: Alice
mail: alice@harbor.test
departmentNumber: staff
uidNumber: 10001
gidNumber: 20001
homeDirectory: /home/alice
loginShell: /bin/bash

dn: uid=bob,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: bob
cn: Bob Okafor
sn: Okafor
givenName: Bob
mail: bob@harbor.test
departmentNumber: ops
uidNumber: 10002
gidNumber: 20002
homeDirectory: /home/bob
loginShell: /bin/bash

dn: uid=carol,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: carol
cn: Carol Diaz
sn: Diaz
givenName: Carol
mail: carol@harbor.test
departmentNumber: helpdesk
uidNumber: 10003
gidNumber: 20003
homeDirectory: /home/carol
loginShell: /bin/bash

dn: uid=dave,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: dave
cn: Dave Lin
sn: Lin
givenName: Dave
mail: dave@contractor.example
departmentNumber: contractors
uidNumber: 10004
gidNumber: 20004
homeDirectory: /home/dave
loginShell: /bin/bash

dn: uid=erin,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
objectClass: posixAccount
objectClass: shadowAccount
uid: erin
cn: Erin Walsh
sn: Walsh
givenName: Erin
mail: erin@harbor.test
departmentNumber: staff
uidNumber: 10005
gidNumber: 20001
homeDirectory: /home/erin
loginShell: /bin/bash
LDIF
cat > /root/ldif/groups.ldif <<'LDIF'
# The office's groups (RFC 2307 posixGroup): each member by user name, in memberUid.
dn: cn=staff,ou=groups,dc=harbor,dc=test
objectClass: posixGroup
cn: staff
gidNumber: 20001
memberUid: alice
memberUid: erin

dn: cn=ops,ou=groups,dc=harbor,dc=test
objectClass: posixGroup
cn: ops
gidNumber: 20002
memberUid: bob

dn: cn=helpdesk,ou=groups,dc=harbor,dc=test
objectClass: posixGroup
cn: helpdesk
gidNumber: 20003
memberUid: carol

dn: cn=contractors,ou=groups,dc=harbor,dc=test
objectClass: posixGroup
cn: contractors
gidNumber: 20004
memberUid: dave
LDIF
true
