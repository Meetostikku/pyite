# alice's leg may use A-law too (added to the template's ulaw); the PBX transcodes to bob's ulaw
grep -q '^allow=alaw$' /etc/asterisk/pjsip.conf || sed -i '/^\[1001\](phone)/a allow=alaw' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
