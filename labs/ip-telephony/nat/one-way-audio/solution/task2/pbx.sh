# Task 2: send each phone's RTP back to where its RTP comes from (symmetric RTP)
sed -i 's/^rtp_symmetric=no$/rtp_symmetric=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
