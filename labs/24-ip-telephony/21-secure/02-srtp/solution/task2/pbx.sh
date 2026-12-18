# every phone's media must be SRTP, keyed with SDES (a=crypto in the SDP)
grep -q '^media_encryption=sdes' /etc/asterisk/pjsip.conf || sed -i 's/^rewrite_contact=yes$/rewrite_contact=yes\nmedia_encryption=sdes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
