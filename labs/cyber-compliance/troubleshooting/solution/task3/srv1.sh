# Ticket 3: srv1's time zone is not UTC, so its logs carry another offset; rsyslog reads the zone at start.
ln -sf /usr/share/zoneinfo/Etc/UTC /etc/localtime
echo Etc/UTC > /etc/timezone
systemctl restart rsyslog
