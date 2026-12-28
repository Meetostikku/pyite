# publish dc1's certificate authority (a public certificate, no key) in the netlogon share, written over SMB as
# the administrator so the file gets the share's own ACLs
export KRB5CCNAME=FILE:/tmp/t4-admin
echo 'Harbor-Admin-2026' | kinit administrator >/dev/null
smbclient //dc1.ad.harbor.test/netlogon --use-kerberos=required -c 'put /var/lib/samba/private/tls/ca.pem harbor-dc1-ca.pem' >/dev/null 2>&1
kdestroy 2>/dev/null; true
