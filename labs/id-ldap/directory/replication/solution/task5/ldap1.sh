# Task 5 on ldap1: back up both databases, delete ou=sudoers by mistake, restore it from the backup.
# Safe to run twice: the backup is taken once, and the delete and restore run only while the rule
# still has the entryUUID it had in the backup.
export LDAPTLS_CACERT=/etc/pyite/ca/ca.crt
S="-x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -w Admin-2026"
mkdir -p /root/backup
[ -s /root/backup/data.ldif ] || { slapcat -n0 -l /root/backup/config.ldif && slapcat -n1 -l /root/backup/data.ldif; }
old=$(awk '/^dn: cn=ops-admins,ou=sudoers,/,/^$/' /root/backup/data.ldif | sed -n 's/^entryUUID: //p')
now=$(ldapsearch -LLL $S -b cn=ops-admins,ou=sudoers,dc=harbor,dc=test -s base entryUUID 2>/dev/null | sed -n 's/^entryUUID: //p')
if [ -n "$old" ] && [ "$now" = "$old" ]; then
  ldapdelete $S -r ou=sudoers,dc=harbor,dc=test
  awk '/^dn: .*ou=sudoers,dc=harbor,dc=test$/,/^$/' /root/backup/data.ldif \
    | grep -vE '^(entryUUID|entryCSN|creatorsName|createTimestamp|modifiersName|modifyTimestamp|structuralObjectClass):' \
    > /root/backup/sudoers.ldif
  ldapadd $S -f /root/backup/sudoers.ldif
fi
