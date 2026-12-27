# send P-Asserted-Identity on both trunks: one line in the trunk template that carrier-a and carrier-b share
grep -q '^send_pai=yes$' /etc/asterisk/pjsip.conf || sed -i '/^\[trunk\](!)$/a send_pai=yes' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so" >/dev/null
