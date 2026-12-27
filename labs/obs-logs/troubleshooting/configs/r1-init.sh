# r1's syslog daemon: BusyBox syslogd, the small one in the router's image. FRR's daemons log to it through
# /dev/log; it keeps a copy in /var/log/messages and forwards every line to relay over UDP (-R), and keeps
# logging locally too (-L).
ip route del default dev eth0 2>/dev/null
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.11.1:514
true
