sed -i "s/^direct_media=no/direct_media=yes/" /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
