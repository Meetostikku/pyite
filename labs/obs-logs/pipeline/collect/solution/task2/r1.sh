# Task 2: r1's BusyBox syslogd also forwards to the relay over UDP (-R), keeping its local copy (-L).
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.11.1:514
