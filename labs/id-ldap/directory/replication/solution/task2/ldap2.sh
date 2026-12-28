for i in $(seq 60); do [ -f /etc/pyite/ca/ldap2.harbor.test.crt ] && break; sleep 1; done
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=schema,cn=config dn | grep -q 'sudoschema' || \
  ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/sudo.ldif
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'cn=module{0},cn=config' -s base olcModuleLoad | grep -q ppolicy || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: ppolicy
LDIF
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base olcTLSCertificateFile | grep -q olcTLSCertificateFile || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=config
changetype: modify
add: olcTLSCACertificateFile
olcTLSCACertificateFile: /etc/pyite/ca/ca.crt
-
add: olcTLSCertificateFile
olcTLSCertificateFile: /etc/pyite/ca/ldap2.harbor.test.crt
-
add: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: /etc/pyite/ca/ldap2.harbor.test.key
-
replace: olcSecurity
olcSecurity: simple_bind=128
LDIF
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s base olcSyncrepl | grep -q olcSyncrepl || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
add: olcSyncrepl
olcSyncrepl: rid=001 provider=ldap://ldap1.harbor.test bindmethod=simple binddn="cn=replicator,ou=services,dc=harbor,dc=test" credentials=Repl-2026 searchbase="dc=harbor,dc=test" type=refreshAndPersist retry="5 5 60 +" starttls=critical tls_reqcert=demand tls_cacert=/etc/pyite/ca/ca.crt
-
add: olcUpdateRef
olcUpdateRef: ldap://ldap1.harbor.test
-
add: olcDbIndex
olcDbIndex: entryCSN,entryUUID eq
-
replace: olcAccess
olcAccess: {0}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {1}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {2}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {3}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=pwdAccountLockedTime by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {4}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {5}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {6}to * by users read by * none
LDIF
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
systemctl restart slapd
for i in $(seq 30); do ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=ops,ou=groups,dc=harbor,dc=test -s base dn 2>/dev/null | grep -q cn=ops && break; sleep 1; done
