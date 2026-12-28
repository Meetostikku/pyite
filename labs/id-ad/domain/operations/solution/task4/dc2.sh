S=CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
w() { ldbsearch -H /var/lib/samba/private/sam.ldb -b "CN=NTDS Settings,CN=$1,$S" -s base whenCreated 2>/dev/null | sed -n 's/^whenCreated: //p'; }
samba-tool fsmo show | grep -c 'owner: CN=NTDS Settings,CN=DC2,' | grep -qx 7 || samba-tool fsmo seize --role=all -U administrator%Harbor-Admin-2026
w1=$(w DC1); w2=$(w DC2)
if [ -n "$w1" ] && ! [ "$w1" \> "$w2" ]; then
  samba-tool domain demote --remove-other-dead-server=dc1 -U administrator%Harbor-Admin-2026
fi
# the removal leaves dc2's replication partners for the deleted dc1 behind (\0ADEL: in showrepl);
# the KCC writes the list again from the directory, before a new dc1 joins (#1940)
a() { samba-tool drs showrepl 2>/dev/null | grep -c 'ADEL:'; }
if [ "$(a)" != 0 ]; then
  export KRB5CCNAME=FILE:/tmp/admin-kcc
  echo Harbor-Admin-2026 | kinit administrator >/dev/null
  for i in $(seq 6); do
    samba-tool drs kcc dc2.ad.harbor.test --use-kerberos=required </dev/null >/dev/null 2>&1
    sleep 5
    [ "$(a)" = 0 ] && break
  done
  kdestroy; unset KRB5CCNAME
fi
true
