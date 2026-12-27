kadmin -p alice/admin -w Admin-2026 -q "addprinc -randkey host/srv1.harbor.test" >/dev/null 2>&1
kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/krb5.keytab host/srv1.harbor.test" >/dev/null 2>&1
chmod 600 /etc/krb5.keytab
