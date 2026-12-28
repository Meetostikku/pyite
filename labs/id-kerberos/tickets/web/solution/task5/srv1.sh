id svc-report >/dev/null 2>&1 || useradd -r -m -s /usr/sbin/nologin svc-report
kadmin -p alice/admin -w Admin-2026 -q "addprinc -randkey svc-report" >/dev/null 2>&1
kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/svc-report.keytab svc-report" >/dev/null 2>&1
chown svc-report:svc-report /etc/svc-report.keytab; chmod 600 /etc/svc-report.keytab
cat > /usr/local/bin/intranet-report <<'SH'
#!/bin/sh
# sign in as svc-report from its keytab, into a cache of its own, fetch the intranet, and throw the tickets away
export KRB5CCNAME=FILE:/tmp/krb5cc_svc-report
kinit -k -t /etc/svc-report.keytab svc-report || exit 1
curl -s --negotiate -u : http://web1.harbor.test/intranet/
kdestroy
SH
chmod 755 /usr/local/bin/intranet-report
printf '*/15 * * * * svc-report /usr/local/bin/intranet-report >/dev/null\n' > /etc/cron.d/intranet-report
su -s /bin/sh svc-report -c /usr/local/bin/intranet-report >/dev/null 2>&1
true
