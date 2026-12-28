# international calls: drop the 00 (the international prefix) and put + in front of the country code
sed -i 's|Dial(PJSIP/${EXTEN}@carrier-b,|Dial(PJSIP/+${EXTEN:2}@carrier-b,|' /etc/asterisk/extensions.conf
asterisk -rx "dialplan reload"
