# ldap2: Harbor's second directory server, a syncrepl consumer of ldap1 (read-only copy): TLS with the lab's CA,
# simple binds only over TLS, its access rules, and writes referred to ldap1.
ip link set eth1 mtu 1500
ip addr add 10.20.0.12/24 dev eth1
# lab plumbing: the office's full names
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts

# slapd's configuration, loaded offline once (slapadd), as when the server was built
if [ ! -f /etc/ldap/slapd.d/cn=config.ldif ]; then
  cat > /root/slapd-config.ldif <<'LDIF'
dn: cn=config
objectClass: olcGlobal
cn: config
olcArgsFile: /run/slapd/slapd.args
olcPidFile: /run/slapd/slapd.pid
olcLogLevel: stats
olcTLSCACertificateFile: /etc/pyite/ca/ca.crt
olcTLSCertificateFile: /etc/pyite/ca/ldap2.harbor.test.crt
olcTLSCertificateKeyFile: /etc/pyite/ca/ldap2.harbor.test.key
olcSecurity: simple_bind=128

dn: cn=module{0},cn=config
objectClass: olcModuleList
cn: module{0}
olcModulePath: /usr/lib/ldap
olcModuleLoad: back_mdb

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
olcDbIndex: objectClass eq
olcDbIndex: uid,cn,memberUid eq
olcDbIndex: uidNumber,gidNumber eq
olcDbIndex: sudoUser,sudoHost eq,sub
olcDbIndex: entryCSN,entryUUID eq
olcDbMaxSize: 1073741824
olcSyncrepl: rid=001 provider=ldap://ldap1.harbor.test bindmethod=simple binddn="cn=replicator,ou=services,dc=harbor,dc=test" credentials=Repl-2026 searchbase="dc=harbor,dc=test" type=refreshAndPersist retry="5 5 60 +" starttls=critical tls_reqcert=demand tls_cacert=/etc/pyite/ca/ca.crt
olcUpdateRef: ldap://ldap1.harbor.test
olcAccess: {0}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {1}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {2}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {3}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {4}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {5}to * by users read by * none
LDIF
  install -d -o openldap -g openldap -m 750 /etc/ldap/slapd.d
  slapadd -n0 -F /etc/ldap/slapd.d -l /root/slapd-config.ldif >/dev/null 2>&1
  chown -R openldap:openldap /etc/ldap/slapd.d /var/lib/ldap
fi
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
# lab plumbing: receive ldap2's key and certificate from the lab CA on ldap1, once; slapd starts once they are here
install -d -m 750 -g openldap /etc/pyite/ca
if [ ! -f /etc/pyite/ca/ldap2.harbor.test.crt ]; then
  setsid sh -c 'for i in $(seq 120); do
    nc -l -N 7999 > /tmp/tls.tar 2>/dev/null && tar -C /etc/pyite/ca -xf /tmp/tls.tar 2>/dev/null && break
    sleep 1
  done; rm -f /tmp/tls.tar; chgrp openldap /etc/pyite/ca/*; chmod 640 /etc/pyite/ca/ldap2.harbor.test.key
  systemctl enable --now slapd' >/dev/null 2>&1 < /dev/null &
else
  systemctl enable --now slapd >/dev/null 2>&1
fi
true
