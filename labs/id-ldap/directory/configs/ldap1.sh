# ldap1: the Harbor office's directory server (OpenLDAP slapd). It starts with an empty database for
# dc=harbor,dc=test, which the labs fill, protect and replicate. Its administrator: cn=admin,dc=harbor,dc=test,
# lab password Admin-2026 (stored hashed).
ip link set eth1 mtu 1500
ip addr add 10.20.0.11/24 dev eth1
# lab plumbing: the office's full names (DNS for harbor.test comes in the Kerberos module)
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' \
  '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts
mkdir -p /root/answers

# slapd's own configuration (cn=config) on a new directory server, made once from an LDIF file, as an
# administrator does: the schemas, one MDB database for dc=harbor,dc=test and its access rules. ldap1 and
# ldap2 start from the same file; ROOTPW (a hashed password) gives the database an administrator.
slapd_base() {
  {
  cat <<'LDIF'
dn: cn=config
objectClass: olcGlobal
cn: config
olcArgsFile: /run/slapd/slapd.args
olcPidFile: /run/slapd/slapd.pid
olcLogLevel: stats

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
LDIF
  [ -n "${ROOTPW:-}" ] && echo "olcRootPW: $ROOTPW"
  cat <<'LDIF'
olcDbIndex: objectClass eq
olcDbIndex: uid,cn,memberUid eq
olcDbIndex: uidNumber,gidNumber eq
olcDbMaxSize: 1073741824
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by * read
olcAccess: {2}to * by * read
LDIF
  } > /root/slapd-config.ldif
  install -d -o openldap -g openldap -m 750 /etc/ldap/slapd.d
  slapadd -n0 -F /etc/ldap/slapd.d -l /root/slapd-config.ldif >/dev/null 2>&1
  chown -R openldap:openldap /etc/ldap/slapd.d /var/lib/ldap
}
[ -f /etc/ldap/slapd.d/cn=config.ldif ] || ROOTPW=$(slappasswd -s Admin-2026) slapd_base
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldapi:///"|' /etc/default/slapd
systemctl enable --now slapd >/dev/null 2>&1

# lab plumbing: the office's certificate authority (CA), made here at lab start (lab-local, 30 days). It signs a
# certificate for each directory server; slapd uses them only once lab ldap-directory-protect turns TLS on.
# The CA's own certificate (public, no key) is on ldap1's web page, http://ldap1.harbor.test/ca.crt.
pyite-lab-ca init "Harbor lab CA"
[ -f /etc/pyite/ca/ldap1.harbor.test.crt ] || pyite-lab-ca issue ldap1.harbor.test ldap1
[ -f /etc/pyite/ca/ldap2.harbor.test.crt ] || pyite-lab-ca issue ldap2.harbor.test ldap2
chgrp openldap /etc/pyite/ca /etc/pyite/ca/ldap1.harbor.test.key; chmod 750 /etc/pyite/ca
pyite-lab-ca publish /var/www/html
systemctl enable --now nginx >/dev/null 2>&1
# lab plumbing: ldap2's key and certificate, handed to ldap2 once (a real CA would sign ldap2's own request)
setsid sh -c 'for i in $(seq 120); do
  tar -C /etc/pyite/ca -cf - ca.crt ldap2.harbor.test.key ldap2.harbor.test.crt | nc -N -w 3 10.20.0.12 7999 2>/dev/null && exit 0
  sleep 1
done' >/dev/null 2>&1 < /dev/null &
true
