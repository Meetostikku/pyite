# alice's keypad digits as SIP INFO requests instead of RFC 4733 telephone-events
sed -i '/^\[1001\](phone)/,/^\[1001-auth\]/{/^dtmf_mode=/d}' /etc/asterisk/pjsip.conf
sed -i '/^\[1001\](phone)/a dtmf_mode=info' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
