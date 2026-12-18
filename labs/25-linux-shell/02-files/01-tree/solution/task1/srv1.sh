mkdir -p /var/log/tally
[ -f /etc/tally/tally.log ] && mv /etc/tally/tally.log /var/log/tally/tally.log
true
