ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base olcSecurity | grep -q 'olcSecurity: simple_bind=128' || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=config
changetype: modify
replace: olcSecurity
olcSecurity: simple_bind=128
LDIF
