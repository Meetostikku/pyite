# a second site, Branch, with its subnet, added to the default site link with a 15-minute interval
export KRB5CCNAME=FILE:/tmp/admin-site1
echo Harbor-Admin-2026 | kinit administrator >/dev/null
H="-H ldap://dc2.ad.harbor.test --use-kerberos=required"
C=CN=Configuration,DC=ad,DC=harbor,DC=test
samba-tool sites list $H 2>/dev/null </dev/null | grep -qx Branch || samba-tool sites create Branch $H </dev/null >/dev/null 2>&1
samba-tool sites subnet list Branch $H 2>/dev/null </dev/null | grep -q '10.40.0.20/30' ||
  samba-tool sites subnet create 10.40.0.20/30 Branch $H </dev/null >/dev/null 2>&1
L="CN=DEFAULTIPSITELINK,CN=IP,CN=Inter-Site Transports,CN=Sites,$C"
if ! ldbsearch $H -b "$L" -s base siteList 2>/dev/null </dev/null | grep -q -i "siteList: CN=Branch,"; then
  printf 'dn: %s\nchangetype: modify\nadd: siteList\nsiteList: CN=Branch,CN=Sites,%s\n' "$L" "$C" > /tmp/sitelink.ldif
  ldbmodify $H /tmp/sitelink.ldif </dev/null >/dev/null
fi
printf 'dn: %s\nchangetype: modify\nreplace: replInterval\nreplInterval: 15\n' "$L" > /tmp/sitelink-interval.ldif
ldbmodify $H /tmp/sitelink-interval.ldif </dev/null >/dev/null
kdestroy
