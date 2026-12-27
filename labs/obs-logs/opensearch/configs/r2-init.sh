# r2's syslog daemon: BusyBox syslogd, the small one in the router's image. FRR's daemons log to it through
# /dev/log (log syslog); it keeps a copy in /var/log/messages (-L) and forwards every line to shipper over
# UDP (-R). BusyBox sends RFC 3164 with no host name: shipper names the sender by its address.
ip route del default dev eth0 2>/dev/null
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.42.1:514
true
