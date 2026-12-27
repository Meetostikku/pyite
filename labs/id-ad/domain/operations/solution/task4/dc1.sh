# dc1 dies: only the DC made at provision, never the one Task 5 builds again
S=CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
w() { ldbsearch -H /var/lib/samba/private/sam.ldb -b "CN=NTDS Settings,CN=$1,$S" -s base whenCreated 2>/dev/null | sed -n 's/^whenCreated: //p'; }
w1=$(w DC1); w2=$(w DC2)
if [ -z "$w1" ] || ! [ "$w1" \> "$w2" ]; then
  systemctl stop samba-ad-dc; systemctl disable samba-ad-dc >/dev/null 2>&1; true
fi
