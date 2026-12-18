# 2001, the support line: ring bob for 6 s; if he doesn't answer, carol for 6 s
grep -q '^exten => 2001,' /etc/asterisk/extensions.conf || cat >> /etc/asterisk/extensions.conf <<'CONF'

; 2001: hunt group, one phone after the other, 6 s each
exten => 2001,1,Dial(PJSIP/1002,6)
 same => n,Dial(PJSIP/1003,6)
 same => n,Hangup()
CONF
asterisk -rx "dialplan reload" >/dev/null
