mkdir -p /root/answers
export KRB5CCNAME=FILE:/tmp/t4-alice
echo Alice-2026 | kinit alice >/dev/null
smbclient -d 10 --use-kerberos=required //fs1.ad.harbor.test/projects -c ls > /root/answers/smb-session.log 2>&1
