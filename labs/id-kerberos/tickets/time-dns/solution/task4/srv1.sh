kadmin -p alice/admin -w Admin-2026 -q "addprinc -randkey host/files.harbor.test" >/dev/null 2>&1
kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/krb5.keytab host/files.harbor.test" >/dev/null 2>&1
grep -q '^GSSAPIStrictAcceptorCheck' /etc/ssh/sshd_config.d/kerberos.conf || printf 'GSSAPIStrictAcceptorCheck no\n' >> /etc/ssh/sshd_config.d/kerberos.conf
systemctl restart ssh
