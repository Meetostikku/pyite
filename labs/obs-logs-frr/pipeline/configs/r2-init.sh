# r2's syslog daemon: BusyBox syslogd, the small one in the router's image. FRR's daemons log to it through
# /dev/log (log syslog), and it keeps a copy in /var/log/messages.
# It forwards every line to relay over UDP (-R). BusyBox sends RFC 3164 with no host name.
ip route del default dev eth0 2>/dev/null
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.12.1:514
true
# seqsend TAG COUNT: log COUNT numbered lines ("TAG 1 of COUNT" ...) at local7.info, 500 a second, for
# the transport step's loss and outage tests
cat > /usr/local/bin/seqsend <<'SH'
#!/bin/sh
tag=${1:?usage: seqsend TAG COUNT}; n=${2:-1000}; i=1
while [ "$i" -le "$n" ]; do logger -t "$tag" -p local7.info "$tag $i of $n"; usleep 2000; i=$((i + 1)); done
echo "sent $n lines tagged $tag"
SH
chmod +x /usr/local/bin/seqsend
true
