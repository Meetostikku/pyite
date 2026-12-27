# carrier-a trusts the office PBX: take the caller's identity from its P-Asserted-Identity (and Privacy) headers
grep -q '^trust_id_inbound=yes$' /etc/asterisk/pjsip.conf || sed -i '/^context=from-office$/a trust_id_inbound=yes' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so" >/dev/null
