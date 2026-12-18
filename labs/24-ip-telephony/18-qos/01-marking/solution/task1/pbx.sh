# the PBX marks its RTP EF: tos_audio on the endpoint template every phone inherits
grep -q '^tos_audio=ef$' /etc/asterisk/pjsip.conf || sed -i 's/^rtp_symmetric=yes$/rtp_symmetric=yes\ntos_audio=ef/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
