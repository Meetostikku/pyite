# ldap1: the Harbor office's directory (OpenLDAP slapd), as the LDAP labs left it: dc=harbor,dc=test with three
# people Keycloak doesn't know yet (erin and hank in ops, erin and frank in staff), their groups, and LDAPS with the lab CA. Lab
# sso-web-directory connects Keycloak to it, read-only, as cn=keycloak,ou=services (lab password Keycloak-2026).
# Administrator: cn=admin,dc=harbor,dc=test, lab password Admin-2026 (stored hashed). Only signed-in clients
# read entries (the access rules below); people's passwords are checked with a bind, never read. The password
# policy overlay is loaded, with a default policy that sets nothing.
ip link set eth1 mtu 1500
ip addr add 10.50.0.30/24 dev eth1

# slapd's own configuration (cn=config), made once from an LDIF file, as in the id-ldap labs.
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
olcDbIndex: uid,cn,member eq
olcDbIndex: uidNumber,gidNumber eq
olcDbMaxSize: 1073741824
olcAccess: {0}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {1}to attrs=shadowLastChange by self write by * read
olcAccess: {2}to * by users read by * none
LDIF
  } > /root/slapd-config.ldif
  install -d -o openldap -g openldap -m 750 /etc/ldap/slapd.d
  slapadd -n0 -F /etc/ldap/slapd.d -l /root/slapd-config.ldif >/dev/null 2>&1
  chown -R openldap:openldap /etc/ldap/slapd.d /var/lib/ldap
}
[ -f /etc/ldap/slapd.d/cn=config.ldif ] || ROOTPW=$(slappasswd -s Admin-2026) slapd_base

# lab plumbing: the office's certificate authority (CA), made here at lab start (lab-local, 30 days). It signs
# ldap1's certificate (names ldap1.harbor.test and ldap1); its own certificate (public, no key) is on ldap1's
# web page, http://ldap1/ca.crt, where Keycloak fetches it before it starts (pyite-keycloak-start).
pyite-lab-ca init "Harbor lab CA"
[ -f /etc/pyite/ca/ldap1.harbor.test.crt ] || pyite-lab-ca issue ldap1.harbor.test ldap1
chgrp openldap /etc/pyite/ca /etc/pyite/ca/ldap1.harbor.test.key; chmod 750 /etc/pyite/ca
pyite-lab-ca publish /var/www/html
grep -q '^TLS_CACERT' /etc/ldap/ldap.conf || echo 'TLS_CACERT /etc/pyite/ca/ca.crt' >> /etc/ldap/ldap.conf   # ldapsearch here trusts it too
systemctl enable --now nginx >/dev/null 2>&1
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base olcTLSCertificateFile 2>/dev/null | grep -q olcTLSCertificateFile || \
  slapmodify -n0 -F /etc/ldap/slapd.d >/dev/null 2>&1 <<'LDIF'
dn: cn=config
changetype: modify
add: olcTLSCACertificateFile
olcTLSCACertificateFile: /etc/pyite/ca/ca.crt
-
add: olcTLSCertificateFile
olcTLSCertificateFile: /etc/pyite/ca/ldap1.harbor.test.crt
-
add: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: /etc/pyite/ca/ldap1.harbor.test.key
LDIF
chown -R openldap:openldap /etc/ldap/slapd.d
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd

# the directory's entries, loaded once into the new database (slapadd, before slapd starts)
if ! slapcat -n1 -F /etc/ldap/slapd.d -a "(dc=harbor)" 2>/dev/null | grep -q "^dn: dc=harbor,dc=test"; then
  P() { slappasswd -s "$1"; }
  slapadd -n1 -F /etc/ldap/slapd.d >/dev/null 2>&1 <<LDIF
dn: dc=harbor,dc=test
objectClass: dcObject
objectClass: organization
dc: harbor
o: Harbor office

dn: ou=people,dc=harbor,dc=test
objectClass: organizationalUnit
ou: people

dn: ou=groups,dc=harbor,dc=test
objectClass: organizationalUnit
ou: groups

dn: ou=services,dc=harbor,dc=test
objectClass: organizationalUnit
ou: services

dn: uid=erin,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: erin
cn: Erin Harbor
givenName: Erin
sn: Harbor
mail: erin@harbor.test
userPassword: $(P Erin-2026)

dn: uid=frank,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: frank
cn: Frank Harbor
givenName: Frank
sn: Harbor
mail: frank@harbor.test
userPassword: $(P Frank-2026)

dn: uid=hank,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: hank
cn: Hank Harbor
givenName: Hank
sn: Harbor
mail: hank@harbor.test
userPassword: $(P Hank-2026)

dn: cn=ops,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: ops
member: uid=erin,ou=people,dc=harbor,dc=test
member: uid=hank,ou=people,dc=harbor,dc=test

dn: cn=staff,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: staff
member: uid=erin,ou=people,dc=harbor,dc=test
member: uid=frank,ou=people,dc=harbor,dc=test

dn: cn=keycloak,ou=services,dc=harbor,dc=test
objectClass: organizationalRole
objectClass: simpleSecurityObject
cn: keycloak
description: Keycloak's read-only account for user federation
userPassword: $(P Keycloak-2026)
LDIF
  chown -R openldap:openldap /var/lib/ldap
fi
systemctl enable --now slapd >/dev/null 2>&1; systemctl restart slapd

# the password policy overlay (slapo-ppolicy), as many directories run it, with a default policy that sets
# nothing but the attribute it is about: no lockout, no expiry. It refuses a bind whose password has an end
# time (pwdEndTime) in the past.
for i in $(seq 30); do ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base dn >/dev/null 2>&1 && break; sleep 1; done
if ! ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config "(olcOverlay=ppolicy)" dn 2>/dev/null | grep -q ppolicy; then
  printf 'dn: cn=module{0},cn=config\nchangetype: modify\nadd: olcModuleLoad\nolcModuleLoad: ppolicy\n' | ldapmodify -Q -Y EXTERNAL -H ldapi:/// >/dev/null
  printf 'dn: olcOverlay=ppolicy,olcDatabase={1}mdb,cn=config\nobjectClass: olcOverlayConfig\nobjectClass: olcPPolicyConfig\nolcOverlay: ppolicy\nolcPPolicyDefault: cn=default,ou=policies,dc=harbor,dc=test\n' | ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null
fi
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=default,ou=policies,dc=harbor,dc=test -s base dn >/dev/null 2>&1 || \
  printf 'dn: ou=policies,dc=harbor,dc=test\nobjectClass: organizationalUnit\nou: policies\n\ndn: cn=default,ou=policies,dc=harbor,dc=test\nobjectClass: organizationalRole\nobjectClass: pwdPolicy\ncn: default\npwdAttribute: userPassword\n' | \
  ldapadd -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w Admin-2026 >/dev/null
true
