# the PBX marks its SIP CS5: tos on the transport, which only a full restart applies
grep -q '^tos=cs5$' /etc/asterisk/pjsip.conf || sed -i 's/^bind=0.0.0.0:5060$/bind=0.0.0.0:5060\ntos=cs5/' /etc/asterisk/pjsip.conf
asterisk -rx "core restart now"
for i in $(seq 1 20); do asterisk -rx "pjsip show transport udp" 2>/dev/null | grep -q 'tos.*160' && break; sleep 1; done
