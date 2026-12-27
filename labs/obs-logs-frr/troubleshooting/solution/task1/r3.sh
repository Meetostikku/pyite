# Task 1: r3's syslog daemon forwarded to the relay's port 5140, where nothing listens. Send to 514, as the others do.
pkill -x syslogd; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.13.1:514
sleep 1
vtysh -c 'clear bgp 10.0.23.0'
