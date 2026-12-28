# the privileged groups' members and their last sign-in; and every account whose password never expires
B=DC=ad,DC=harbor,DC=test; mkdir -p /root/review
now=$(( $(date +%s) + 11644473600 )); old=$(( (now - 90*86400) * 10000000 ))
for u in $(ldbsearch -H /var/lib/samba/private/sam.ldb -b $B "(&(objectClass=user)(memberOf:1.2.840.113556.1.4.1941:=CN=Domain Admins,CN=Users,$B))" sAMAccountName | sed -n 's/^sAMAccountName: //p'); do
  t=$(samba-tool user show $u --attributes=lastLogonTimestamp,userAccountControl | sed -n 's/^lastLogonTimestamp: //p')
  c=$(samba-tool user show $u --attributes=userAccountControl | sed -n 's/^userAccountControl: //p')
  echo "$u lastLogonTimestamp=${t:-never} userAccountControl=$c"
  [ "$u" != Administrator ] && [ $(( c & 2 )) = 0 ] && [ "${t:-0}" -lt $old ] && echo $u > /root/review/dormant
done
ldbsearch -H /var/lib/samba/private/sam.ldb -b $B "(&(objectClass=user)(userAccountControl:1.2.840.113556.1.4.803:=65536))" sAMAccountName | sed -n 's/^sAMAccountName: //p' | sort > /root/review/never-expires
cat /root/review/dormant /root/review/never-expires
