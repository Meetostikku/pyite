# the replicator's current password in ldap2's consumer settings (cn=replicator's password is Repl-Dec-2026)
ldapsearch -Q -LLL -o ldif-wrap=no -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s base olcSyncrepl | grep -q 'credentials=Repl-Dec-2026' || \
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
replace: olcSyncrepl
olcSyncrepl: rid=001 provider=ldap://ldap1.harbor.test bindmethod=simple binddn="cn=replicator,ou=services,dc=harbor,dc=test" credentials=Repl-Dec-2026 searchbase="dc=harbor,dc=test" type=refreshAndPersist retry="5 5 60 +" starttls=critical tls_reqcert=demand tls_cacert=/etc/pyite/ca/ca.crt
LDIF
# wait for the refresh: frank is in ops on ldap1
for i in $(seq 60); do
  ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=ops,ou=groups,dc=harbor,dc=test -s base memberUid 2>/dev/null | grep -q 'memberUid: frank' && break
  sleep 1
done
