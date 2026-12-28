ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b ou=people,dc=harbor,dc=test '(&(objectClass=inetOrgPerson)(!(mail=*@harbor.test)))' entryUUID | sed -n 's/^entryUUID: //p' > /root/answers/outside-mail
ldapsearch -LLL -x -H ldap://ldap1.harbor.test -b dc=harbor,dc=test -s one '(objectClass=*)' dn | grep -c '^dn:' > /root/answers/one-level
