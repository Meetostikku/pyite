kadmin -p alice/admin -w Admin-2026 -q "addprinc -randkey host/kdc2.harbor.test" >/dev/null 2>&1
klist -k /etc/krb5.keytab 2>/dev/null | grep -q ' host/kdc2.harbor.test@' || kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/krb5.keytab host/kdc2.harbor.test" >/dev/null 2>&1
chmod 600 /etc/krb5.keytab
