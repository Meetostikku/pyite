# Ticket 2: an rsyslog rule stops every message from sudo before the rule that writes auth.log.
rm -f /etc/rsyslog.d/10-volume.conf
systemctl restart rsyslog
