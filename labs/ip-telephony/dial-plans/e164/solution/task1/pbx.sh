# national calls: drop the leading 0 (the national prefix) and put +44 (the UK's country code) in front
sed -i 's|Dial(PJSIP/${EXTEN}@carrier-a,|Dial(PJSIP/+44${EXTEN:1}@carrier-a,|' /etc/asterisk/extensions.conf
asterisk -rx "dialplan reload"
