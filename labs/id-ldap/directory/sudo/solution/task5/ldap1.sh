# Task 5 on ldap1: the dyngroup schema, then dynlist (memberOf) and refint (member) on the database
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=schema,cn=config -s one dn | grep -q dyngroup || \
  ldapadd -Q -Y EXTERNAL -H ldapi:/// -f /etc/ldap/schema/dyngroup.ldif
for m in dynlist refint; do
  ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'cn=module{0},cn=config' -s base olcModuleLoad | grep -q "}$m" || \
    printf 'dn: cn=module{0},cn=config\nchangetype: modify\nadd: olcModuleLoad\nolcModuleLoad: %s\n' "$m" | ldapmodify -Q -Y EXTERNAL -H ldapi:///
done
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s one dn | grep -q '}dynlist,' || \
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcOverlay=dynlist,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcDynListConfig
olcOverlay: dynlist
olcDynListAttrSet: groupOfURLs memberURL member+memberOf@groupOfNames*
LDIF
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s one dn | grep -q '}refint,' || \
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcOverlay=refint,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcRefintConfig
olcOverlay: refint
olcRefintAttribute: member
LDIF
