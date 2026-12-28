# r4's syslog daemon: BusyBox syslogd, as on r1 to r3. It already forwards every line to relay over UDP (-R)
# and keeps a copy in /var/log/messages (-L), but r4's FRR doesn't log to syslog yet (syslog-pipeline-collect-frr, Task 3).
ip route del default dev eth0 2>/dev/null
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.14.1:514
true
