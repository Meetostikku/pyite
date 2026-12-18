# office A: answer office B's challenge with the trunk's username and password
sed -i '/^\[office-b\]$/{n;/^type=endpoint$/a outbound_auth=office-b-auth
}' /etc/asterisk/pjsip.conf
cat >> /etc/asterisk/pjsip.conf <<'CONF'
[office-b-auth]
type=auth
auth_type=userpass
username=office-a
password=trunk-secret
CONF
asterisk -rx "module reload res_pjsip.so"
