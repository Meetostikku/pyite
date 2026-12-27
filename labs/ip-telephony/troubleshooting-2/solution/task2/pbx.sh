# the PBX has no public address: stop advertising 198.51.100.20 to phones outside local_net, so a phone's
# ACK (sent to the Contact in the PBX's 200 OK) reaches the PBX. A transport change needs a restart.
sed -i '/^external_signaling_address=/d; /^local_net=/d' /etc/asterisk/pjsip.conf
grep -q '^allow_reload=yes' /etc/asterisk/pjsip.conf || true
asterisk -rx "core restart now" >/dev/null 2>&1
for i in $(seq 1 30); do asterisk -rx "core show uptime" >/dev/null 2>&1 && break; sleep 1; done
sleep 3
