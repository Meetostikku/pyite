# dc2's server object moves to the Branch site; dc2 registers its site's DNS records
export KRB5CCNAME=FILE:/tmp/admin-site2
echo Harbor-Admin-2026 | kinit administrator >/dev/null
S=CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
ldbsearch -H ldap://dc2.ad.harbor.test --use-kerberos=required -b "CN=DC2,CN=Servers,CN=Branch,$S" -s base dn 2>/dev/null </dev/null | grep -q "^dn: " ||
  ldbrename -H ldap://dc2.ad.harbor.test --use-kerberos=required "CN=DC2,CN=Servers,CN=Default-First-Site-Name,$S" "CN=DC2,CN=Servers,CN=Branch,$S" </dev/null >/dev/null
kdestroy
systemctl restart samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.12 >/dev/null 2>&1 && break; sleep 2; done
samba_dnsupdate </dev/null >/dev/null 2>&1; true
