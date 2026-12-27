# ldap1: the Harbor office's directory (OpenLDAP slapd), as the LDAP labs left it: dc=harbor,dc=test, LDAPS with
# the lab CA. The network team's groups decide what a login gets: netadmins and netviewers on the routers and
# switches, staff and contractors on a desk port. The AAA servers read it as cn=radius and cn=tacacs
# (ou=services), read-only; people's passwords are checked with a bind, never read.
# Administrator: cn=admin,dc=harbor,dc=test, lab password Admin-2026 (stored hashed). Every password here is a
# lab-only test value.
ip link set eth1 mtu 1500
ip addr add 10.60.0.10/24 dev eth1
ip route replace default via 10.60.0.1 dev eth1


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
# ldap1's certificate and the AAA servers' (radius1, radius2: EAP-TTLS and RadSec; sw1: its RadSec client
# certificate). Its own certificate (public, no key) is on http://ldap1/ca.crt. A real CA never sends a key over
# the network (the server makes its key and sends only a signing request); in this lab each server fetches its
# own key and certificate once, from a folder only its address may read (port 8001 below).
pyite-lab-ca init "Harbor lab CA"
for h in ldap1 radius1 radius2; do
  [ -f /etc/pyite/ca/$h.harbor.test.crt ] || pyite-lab-ca issue $h.harbor.test $h
done
# sw1's certificate is a client certificate (RadSec: the switch proves who it is to the RADIUS server)
if [ ! -f /etc/pyite/ca/sw1.harbor.test.crt ]; then
  cd /etc/pyite/ca
  openssl req -newkey rsa:2048 -nodes -subj "/O=PYITE lab/CN=sw1.harbor.test" -keyout sw1.harbor.test.key \
    -out sw1.csr 2>/dev/null
  printf 'subjectAltName=DNS:sw1.harbor.test,DNS:sw1\nextendedKeyUsage=clientAuth\nbasicConstraints=CA:FALSE\n' > sw1.ext
  openssl x509 -req -in sw1.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -extfile sw1.ext \
    -out sw1.harbor.test.crt 2>/dev/null
  rm -f sw1.csr sw1.ext; chmod 640 sw1.harbor.test.key; cd /
fi
chgrp openldap /etc/pyite/ca /etc/pyite/ca/ldap1.harbor.test.key; chmod 750 /etc/pyite/ca
pyite-lab-ca publish /var/www/html
for h in radius1:10.60.0.11 radius2:10.60.0.12 sw1:10.60.1.2; do
  n=${h%%:*}; install -d -m 755 /srv/lab-certs/$n
  install -m 644 /etc/pyite/ca/$n.harbor.test.crt /etc/pyite/ca/$n.harbor.test.key /etc/pyite/ca/ca.crt /srv/lab-certs/$n/
done
cat > /etc/nginx/sites-enabled/lab-certs <<'NGINX'
server {
  listen 8001;
  root /srv/lab-certs;
  location /radius1/ { allow 10.60.0.11; deny all; }
  location /radius2/ { allow 10.60.0.12; deny all; }
  location /sw1/ { allow 10.60.1.2; deny all; }
  location / { deny all; }
}
NGINX
grep -q '^TLS_CACERT' /etc/ldap/ldap.conf || echo 'TLS_CACERT /etc/pyite/ca/ca.crt' >> /etc/ldap/ldap.conf   # ldapsearch here trusts it too
systemctl enable --now nginx >/dev/null 2>&1; systemctl restart nginx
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

dn: uid=alice,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: alice
cn: Alice Harbor
givenName: Alice
sn: Harbor
mail: alice@harbor.test
userPassword: $(P Alice-2026)

dn: uid=bob,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: bob
cn: Bob Harbor
givenName: Bob
sn: Harbor
mail: bob@harbor.test
userPassword: $(P Bob-2026)

dn: uid=carol,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: carol
cn: Carol Harbor
givenName: Carol
sn: Harbor
mail: carol@harbor.test
userPassword: $(P Carol-2026)

dn: uid=dave,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: dave
cn: Dave Harbor
givenName: Dave
sn: Harbor
mail: dave@harbor.test
userPassword: $(P Dave-2026)

dn: uid=erin,ou=people,dc=harbor,dc=test
objectClass: inetOrgPerson
uid: erin
cn: Erin Harbor
givenName: Erin
sn: Harbor
mail: erin@harbor.test
userPassword: $(P Erin-2026)

dn: cn=netadmins,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: netadmins
member: uid=alice,ou=people,dc=harbor,dc=test

dn: cn=netviewers,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: netviewers
member: uid=bob,ou=people,dc=harbor,dc=test

dn: cn=staff,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: staff
member: uid=alice,ou=people,dc=harbor,dc=test
member: uid=bob,ou=people,dc=harbor,dc=test
member: uid=carol,ou=people,dc=harbor,dc=test

dn: cn=contractors,ou=groups,dc=harbor,dc=test
objectClass: groupOfNames
cn: contractors
member: uid=dave,ou=people,dc=harbor,dc=test

dn: cn=radius,ou=services,dc=harbor,dc=test
objectClass: organizationalRole
objectClass: simpleSecurityObject
cn: radius
description: the RADIUS servers' read-only account
userPassword: $(P Radius-2026)

dn: cn=tacacs,ou=services,dc=harbor,dc=test
objectClass: organizationalRole
objectClass: simpleSecurityObject
cn: tacacs
description: the TACACS+ server's read-only account
userPassword: $(P Tacacs-2026)
LDIF
  chown -R openldap:openldap /var/lib/ldap
fi
systemctl enable --now slapd >/dev/null 2>&1; systemctl restart slapd
true
