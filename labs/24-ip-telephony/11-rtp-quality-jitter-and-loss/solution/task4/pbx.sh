sed -i "/^\[1001\]$/,/^\[1001-auth\]$/s/^allow=ulaw$/allow=ulaw:40/" /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
