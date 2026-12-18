# bob (1002) may transfer calls: his endpoint overrides the template's allow_transfer=no
grep -q '^allow_transfer=yes' /etc/asterisk/pjsip.conf || sed -i '/^\[1002\](phone)/a allow_transfer=yes' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
