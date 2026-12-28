# netadmins as the systems see it: every member, through every group inside it (the in-chain rule)
B=DC=ad,DC=harbor,DC=test
samba-tool group listmembers netadmins
ldbsearch -H /var/lib/samba/private/sam.ldb -b $B "(&(objectClass=user)(memberOf:1.2.840.113556.1.4.1941:=CN=netadmins,OU=Staff,$B))" sAMAccountName | sed -n 's/^sAMAccountName: //p' | sort > /tmp/in-chain
samba-tool group listmembers netadmins | sort > /tmp/direct
mkdir -p /root/review
comm -23 /tmp/in-chain /tmp/direct | head -1 > /root/review/nested
cat /root/review/nested
