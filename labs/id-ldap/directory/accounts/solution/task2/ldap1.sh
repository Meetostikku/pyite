ldapsearch -Q -LLL -o ldif-wrap=no -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s base olcAccess | grep -q 'attrs=pwdAccountLockedTime' || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
add: olcAccess
olcAccess: {3}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=pwdAccountLockedTime by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
LDIF
