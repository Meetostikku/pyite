# the helpdesk's rule for people's passwords before the general password rule: the first rule whose to matches decides
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
replace: olcAccess
olcAccess: {0}to * by dn.exact="cn=replicator,ou=services,dc=harbor,dc=test" read by * break
olcAccess: {1}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=userPassword by self write by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" =w by anonymous auth by * none
olcAccess: {2}to attrs=userPassword by self write by anonymous auth by * none
olcAccess: {3}to attrs=shadowLastChange by self write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {4}to dn.subtree="ou=people,dc=harbor,dc=test" by self read by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" read by * none
olcAccess: {5}to dn.subtree="ou=sudoers,dc=harbor,dc=test" by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
olcAccess: {6}to * by users read by * none
LDIF
