# r4's syslog daemon: BusyBox syslogd. FRR's daemons log to it through /dev/log; it keeps a copy in
# /var/log/messages and forwards every line to relay over UDP (-R), and keeps logging locally too (-L).
ip route del default dev eth0 2>/dev/null
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.14.1:514
# This morning's event: once the session to r3 is up and the log path has settled, it is reset once.
( for i in $(seq 120); do vtysh -c 'show bgp neighbors 10.0.34.0 json' 2>/dev/null | grep -q '"bgpState":"Established"' && break; sleep 2; done
  sleep 120; vtysh -c 'clear bgp 10.0.34.0' ) >/dev/null 2>&1 &
true
