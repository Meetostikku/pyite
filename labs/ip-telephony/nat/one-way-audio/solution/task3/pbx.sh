# Task 3: one test call with direct media, then the media anchored at the PBX again
sed -i 's/^direct_media=no$/direct_media=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "channel originate PJSIP/1002 extension 1001@office"
sleep 10
asterisk -rx "channel request hangup all"
sleep 1
sed -i 's/^direct_media=yes$/direct_media=no/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
