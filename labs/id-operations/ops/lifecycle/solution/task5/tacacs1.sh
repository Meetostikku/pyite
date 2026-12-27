# Task 5: tac_plus-ng asks the domain at every sign-in (no MAVIS cache), then restarts with the new file
c=/etc/tac_plus-ng/tac_plus-ng.cfg
grep -q '^[[:space:]]*mavis cache timeout' $c || sed -i '/^[[:space:]]*user backend = mavis/a\	mavis cache timeout = 0' $c
sed -i -E 's/^([[:space:]]*mavis cache timeout[[:space:]]*=[[:space:]]*)[0-9]+/\10/' $c
/usr/local/sbin/tac_plus-ng -P $c
pkill -x tac_plus-ng || true; sleep 1
/usr/local/sbin/tac_plus-ng $c
