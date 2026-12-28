systemctl start krb5-kdc krb5-admin-server
kadmin.local -q "addprinc -pw Carol-Harbor-2027 carol" >/dev/null 2>&1
kdb5_util dump /var/lib/krb5kdc/replica_datatrans
kprop -f /var/lib/krb5kdc/replica_datatrans kdc2.harbor.test >/dev/null
