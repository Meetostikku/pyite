kadmin.local -q "addprinc -randkey host/kdc1.harbor.test" >/dev/null 2>&1
klist -k /etc/krb5.keytab 2>/dev/null | grep -q ' host/kdc1.harbor.test@' || kadmin.local -q "ktadd -k /etc/krb5.keytab host/kdc1.harbor.test" >/dev/null 2>&1
chmod 600 /etc/krb5.keytab
