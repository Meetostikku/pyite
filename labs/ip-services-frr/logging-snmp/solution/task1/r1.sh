# Task 1: syslogd keeps its local file (-L) and also sends every message to nms (-R). Restart it
# first, then (re)configure FRR's logging: a program that was logging stays attached to the old
# syslogd's socket until it reopens its log.
pkill -x syslogd; while pgrep -x syslogd >/dev/null; do sleep 0.2; done
syslogd -L -R 192.168.2.10:514 -O /var/log/messages
sleep 1
vtysh -c 'configure terminal' -c 'log syslog informational' -c 'log facility local6'
logger -p local6.notice "r1: remote logging to nms is on"
