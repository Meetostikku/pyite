sed -i "/^\[1001\]$/,/^\[/s/^allow=ulaw$/allow=ulaw:40/" /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
