# Task 4 (receiver): r1's user traps, localized to r1's engine ID
grep -q '^createUser -e' /etc/snmp/snmptrapd.conf || cat >> /etc/snmp/snmptrapd.conf <<'CONF'
createUser -e 0x80001F880472312D6167656E74 traps SHA-256 trap-auth-pass AES trap-priv-pass
authUser log,execute traps
CONF
trapd-ctl restart
