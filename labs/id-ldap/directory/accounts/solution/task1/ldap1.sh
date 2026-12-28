ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'cn=module{0},cn=config' -s base olcModuleLoad | grep -q '}ppolicy' || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: ppolicy
LDIF
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s one dn | grep -q '}ppolicy,' || \
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcOverlay=ppolicy,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcPPolicyConfig
olcOverlay: ppolicy
olcPPolicyDefault: cn=default,ou=policies,dc=harbor,dc=test
LDIF
