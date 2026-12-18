# 2000, the sales line: ring bob and carol at the same time for up to 15 s; the first to answer gets the call
grep -q '^exten => 2000,' /etc/asterisk/extensions.conf || cat >> /etc/asterisk/extensions.conf <<'CONF'

; 2000: ring group, both phones at once for up to 15 s
exten => 2000,1,Dial(PJSIP/1002&PJSIP/1003,15)
 same => n,Hangup()
CONF
asterisk -rx "dialplan reload" >/dev/null
