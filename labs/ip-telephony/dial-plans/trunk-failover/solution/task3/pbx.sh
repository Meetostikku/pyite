# ask each carrier "are you there?" (SIP OPTIONS) every 10 seconds
for c in 198.51.100.10 203.0.113.10; do
  grep -q "^contact=sip:$c:5060$" /etc/asterisk/pjsip.conf || continue
  sed -i "/^contact=sip:$c:5060$/{n;/^qualify_frequency=/d}" /etc/asterisk/pjsip.conf
  sed -i "/^contact=sip:$c:5060$/a qualify_frequency=10" /etc/asterisk/pjsip.conf
done
asterisk -rx "module reload res_pjsip.so"
