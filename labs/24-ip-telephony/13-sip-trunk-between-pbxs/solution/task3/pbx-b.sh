# office B: calls from the trunk must now authenticate as office-a
sed -i '/^\[office-a\]$/{n;/^type=endpoint$/a auth=office-a-auth
}' /etc/asterisk/pjsip.conf
cat >> /etc/asterisk/pjsip.conf <<'CONF'
[office-a-auth]
type=auth
auth_type=userpass
username=office-a
password=trunk-secret
CONF
asterisk -rx "module reload res_pjsip.so"
