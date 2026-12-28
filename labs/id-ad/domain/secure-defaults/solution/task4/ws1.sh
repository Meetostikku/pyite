export KRB5CCNAME=FILE:/tmp/t4-alice
echo Alice-2026 | kinit alice >/dev/null
smbclient //dc1.ad.harbor.test/netlogon --use-kerberos=required -c 'get harbor-dc1-ca.pem /usr/local/share/ca-certificates/harbor-dc1-ca.crt' >/dev/null 2>&1
update-ca-certificates >/dev/null 2>&1
kdestroy 2>/dev/null; true
