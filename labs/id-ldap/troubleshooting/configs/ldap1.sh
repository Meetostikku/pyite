# ldap1: Harbor's directory server and replication provider: TLS (StartTLS and LDAPS) with the lab's CA, simple
# binds only over TLS, access rules, the service accounts, the sudo rules, and syncprov for ldap2.
# Lab passwords (stored hashed): cn=admin Admin-2026, cn=sssd Sssd-2026, cn=replicator Repl-Dec-2026,
# each person <Name>-2026.
ip link set eth1 mtu 1500
ip addr add 10.20.0.11/24 dev eth1
# lab plumbing: the office's full names
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts

# lab plumbing: the office's certificate authority (CA), made here at lab start (lab-local, 30 days); its
# certificate (public, no key) is on http://ldap1.harbor.test/ca.crt
pyite-lab-ca init "Harbor lab CA"
[ -f /etc/pyite/ca/ldap1.harbor.test.crt ] || pyite-lab-ca issue ldap1.harbor.test ldap1
[ -f /etc/pyite/ca/ldap2.harbor.test.crt ] || pyite-lab-ca issue ldap2.harbor.test ldap2
chgrp openldap /etc/pyite/ca /etc/pyite/ca/ldap1.harbor.test.key; chmod 750 /etc/pyite/ca
pyite-lab-ca publish /var/www/html
systemctl enable --now nginx >/dev/null 2>&1

# slapd's configuration and the directory, loaded offline once (slapadd), as after a restore
if [ ! -f /etc/ldap/slapd.d/cn=config.ldif ]; then
  ROOTPW=$(slappasswd -s Admin-2026)
  cat > /root/slapd-config.ldif <<LDIF
dn: cn=config
objectClass: olcGlobal
cn: config
olcArgsFile: /run/slapd/slapd.args
olcPidFile: /run/slapd/slapd.pid
olcLogLevel: stats
olcTLSCACertificateFile: /etc/pyite/ca/ca.crt
olcTLSCertificateFile: /etc/pyite/ca/ldap1.harbor.test.crt
olcTLSCertificateKeyFile: /etc/pyite/ca/ldap1.harbor.test.key
olcSecurity: simple_bind=128

dn: cn=module{0},cn=config
objectClass: olcModuleList
cn: module{0}
olcModulePath: /usr/lib/ldap
olcModuleLoad: back_mdb
olcModuleLoad: syncprov

dn: cn=schema,cn=config
objectClass: olcSchemaConfig
cn: schema

include: file:///etc/ldap/schema/core.ldif
include: file:///etc/ldap/schema/cosine.ldif
include: file:///etc/ldap/schema/nis.ldif
include: file:///etc/ldap/schema/inetorgperson.ldif
include: file:///etc/ldap/schema/sudo.ldif

dn: olcDatabase={-1}frontend,cn=config
objectClass: olcDatabaseConfig
objectClass: olcFrontendConfig
olcDatabase: {-1}frontend
olcSizeLimit: 500

dn: olcDatabase={0}config,cn=config
objectClass: olcDatabaseConfig
olcDatabase: {0}config
olcAccess: {0}to * by dn.exact=gidNumber=0+uidNumber=0,cn=peercred,cn=external,cn=auth manage by * break

dn: olcDatabase={1}mdb,cn=config
objectClass: olcDatabaseConfig
objectClass: olcMdbConfig
olcDatabase: {1}mdb
olcDbDirectory: /var/lib/ldap
olcSuffix: dc=harbor,dc=test
olcRootDN: cn=admin,dc=harbor,dc=test
olcRootPW: $ROOTPW
olcDbIndex: objectClass eq
olcDbIndex: uid,cn,memberUid eq
olcDbIndex: uidNumber,gidNumber eq
olcDbIndex: sudoUser,sudoHost eq,sub
olcDbIndex: entryCSN,entryUUID eq
olcDbMaxSize: 1073741824
olcLimits: dn.exact="cn=replicator,ou=services,dc=harbor,dc=test" size=unlimited time=unlimited
olcAccess: {0}to * by dn.exact="cn=replicator,ou=services,dc=harbor,dc=test" read by * break
olcAccess: {1}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {2}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {3}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {4}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {5}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {6}to * by users read by * none

dn: olcOverlay={0}syncprov,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcSyncProvConfig
olcOverlay: {0}syncprov
olcSpCheckpoint: 100 10
olcSpSessionLog: 100
LDIF
  install -d -o openldap -g openldap -m 750 /etc/ldap/slapd.d
  slapadd -n0 -F /etc/ldap/slapd.d -l /root/slapd-config.ldif >/dev/null 2>&1
  {
    printf 'dn: dc=harbor,dc=test\nobjectClass: dcObject\nobjectClass: organization\ndc: harbor\no: Harbor Logistics\n\n'
    for ou in people groups services sudoers; do printf 'dn: ou=%s,dc=harbor,dc=test\nobjectClass: organizationalUnit\nou: %s\n\n' $ou $ou; done
    for p in "alice:Alice Ng:10001:20001:staff" "bob:Bob Okafor:10002:20002:ops" "carol:Carol Diaz:10003:20003:helpdesk" \
             "dave:Dave Lin:10004:20004:contractors" "frank:Frank Osei:10006:20002:ops"; do
      IFS=: read u name un gn dept <<P
$p
P
      cap=$(printf %s "$u" | cut -c1 | tr a-z A-Z)$(printf %s "$u" | cut -c2-)
      printf 'dn: uid=%s,ou=people,dc=harbor,dc=test\nobjectClass: inetOrgPerson\nobjectClass: posixAccount\nobjectClass: shadowAccount\n' $u
      printf 'uid: %s\ncn: %s\nsn: %s\ngivenName: %s\nmail: %s@harbor.test\ndepartmentNumber: %s\n' $u "$name" "${name#* }" "${name%% *}" $u $dept
      printf 'uidNumber: %s\ngidNumber: %s\nhomeDirectory: /home/%s\nloginShell: /bin/bash\nuserPassword: %s\n\n' $un $gn $u "$(slappasswd -s "$cap-2026")"
    done
    printf 'dn: cn=staff,ou=groups,dc=harbor,dc=test\nobjectClass: posixGroup\ncn: staff\ngidNumber: 20001\nmemberUid: alice\n\n'
    printf 'dn: cn=ops,ou=groups,dc=harbor,dc=test\nobjectClass: posixGroup\ncn: ops\ngidNumber: 20002\nmemberUid: bob\nmemberUid: frank\n\n'
    printf 'dn: cn=helpdesk,ou=groups,dc=harbor,dc=test\nobjectClass: posixGroup\ncn: helpdesk\ngidNumber: 20003\nmemberUid: carol\n\n'
    printf 'dn: cn=contractors,ou=groups,dc=harbor,dc=test\nobjectClass: posixGroup\ncn: contractors\ngidNumber: 20004\nmemberUid: dave\n\n'
    printf 'dn: cn=sssd,ou=services,dc=harbor,dc=test\nobjectClass: applicationProcess\nobjectClass: simpleSecurityObject\ncn: sssd\n'
    printf 'description: SSSD on the servers: reads accounts, groups and sudo rules, writes nothing\nuserPassword: %s\n\n' "$(slappasswd -s Sssd-2026)"
    printf 'dn: cn=replicator,ou=services,dc=harbor,dc=test\nobjectClass: applicationProcess\nobjectClass: simpleSecurityObject\ncn: replicator\n'
    printf 'description: ldap2 reads every entry, passwords included, to keep its copy; writes nothing\nuserPassword: %s\n\n' "$(slappasswd -s Repl-Dec-2026)"
    printf 'dn: cn=ops-admins,ou=sudoers,dc=harbor,dc=test\nobjectClass: sudoRole\ncn: ops-admins\n'
    printf 'description: the ops team: every command, on every server\nsudoUser: %%ops\nsudoHost: ALL\nsudoRunAsUser: ALL\nsudoCommand: ALL\n\n'
    printf 'dn: cn=helpdesk-web,ou=sudoers,dc=harbor,dc=test\nobjectClass: sudoRole\ncn: helpdesk-web\n'
    printf 'description: the helpdesk: restart the web server on srv1, nothing else\nsudoUser: helpdesk\nsudoHost: srv1\n'
    printf 'sudoRunAsUser: root\nsudoCommand: /usr/bin/systemctl restart nginx\n\n'
  } > /root/harbor.ldif
  slapadd -w -n1 -F /etc/ldap/slapd.d -l /root/harbor.ldif >/dev/null 2>&1
  chown -R openldap:openldap /etc/ldap/slapd.d /var/lib/ldap
fi
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
systemctl enable --now slapd >/dev/null 2>&1
# lab plumbing: ldap2's key and certificate, handed to ldap2 once (a real CA would sign ldap2's own request)
setsid sh -c 'for i in $(seq 120); do
  tar -C /etc/pyite/ca -cf - ca.crt ldap2.harbor.test.key ldap2.harbor.test.crt | nc -N -w 3 10.20.0.12 7999 2>/dev/null && exit 0
  sleep 1
done' >/dev/null 2>&1 < /dev/null &
true
