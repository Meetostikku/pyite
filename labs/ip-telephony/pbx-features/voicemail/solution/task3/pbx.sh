# unsolicited message-waiting indication: the PBX NOTIFYs bob's phone about mailbox 1002@office
grep -q '^mailboxes=1002@office' /etc/asterisk/pjsip.conf || sed -i '/^\[1002\](phone)$/a mailboxes=1002@office' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so" >/dev/null
