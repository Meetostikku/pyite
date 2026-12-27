mkdir -p /root/answers
grep -rliE '^[[:space:]]*debug[[:space:]]*=[[:space:]]*(true|yes|on)' /srv/conf > /root/answers/debug-on
