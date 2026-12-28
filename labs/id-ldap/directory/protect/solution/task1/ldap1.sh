ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base olcTLSCertificateFile | grep -q olcTLSCertificateFile || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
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
sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
systemctl restart slapd
