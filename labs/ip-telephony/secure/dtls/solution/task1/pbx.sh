# turn on the PBX's SIP logger, have the PBX call alice (an SDES offer to her), and copy a key from its log
mkdir -p /root/answers
asterisk -rx "pjsip set logger on" >/dev/null
asterisk -rx "channel originate PJSIP/1001 application Wait 3" >/dev/null
sleep 5
grep -ao 'inline:[A-Za-z0-9+/=]*' /var/log/asterisk/messages | tail -n 1 | cut -d: -f2 > /root/answers/sdes-key
