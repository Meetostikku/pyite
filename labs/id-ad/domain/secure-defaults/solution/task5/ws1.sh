# a sign-in for the audit log to record
export KRB5CCNAME=FILE:/tmp/alice-t5
echo Alice-2026 | kinit alice >/dev/null
smbclient //dc1.ad.harbor.test/netlogon --use-kerberos=required -c ls </dev/null >/dev/null 2>&1
