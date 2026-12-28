# a GPO for the servers, linked to OU=Servers, and srv1's computer account moved into that OU
export KRB5CCNAME=FILE:/tmp/admin-gpo1
echo Harbor-Admin-2026 | kinit administrator >/dev/null
H="-H ldap://dc2.ad.harbor.test --use-kerberos=required"
G=$(samba-tool gpo listall 2>/dev/null | awk '/^GPO/ {g=$3} /^display name *: Harbor Servers Logon$/ {print g}')
[ -n "$G" ] || samba-tool gpo create "Harbor Servers Logon" $H </dev/null >/dev/null 2>&1
G=$(samba-tool gpo listall 2>/dev/null | awk '/^GPO/ {g=$3} /^display name *: Harbor Servers Logon$/ {print g}')
samba-tool gpo getlink OU=Servers,DC=ad,DC=harbor,DC=test $H 2>/dev/null </dev/null | grep -qi "$G" ||
  samba-tool gpo setlink OU=Servers,DC=ad,DC=harbor,DC=test "$G" $H </dev/null >/dev/null 2>&1
ldbsearch -H /var/lib/samba/private/sam.ldb -b OU=Servers,DC=ad,DC=harbor,DC=test "(sAMAccountName=SRV1\$)" dn 2>/dev/null | grep -q "^dn: " ||
  samba-tool computer move SRV1 OU=Servers,DC=ad,DC=harbor,DC=test $H </dev/null >/dev/null 2>&1
kdestroy
