ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
# a second iperf3 server, on port 5202, for pc1's steady stream (the image's own server on 5201 stays free)
iperf3 -s -p 5202 -D
# SNMP traps and informs: net-snmp's snmptrapd accepts the community lab-trap and logs each one
mkdir -p /etc/snmp
cat > /etc/snmp/snmptrapd.conf <<'CONF'
createUser traps SHA-256 trap-auth-pass AES trap-priv-pass
authUser log traps
CONF
touch /var/log/snmptraps.log
# trapd-ctl stop|start|restart: the lab's service command for snmptrapd. It logs each notification as one
# line: time, sender, then how it came (version, and community or user), then its variables.
cat > /usr/local/bin/trapd-ctl <<'SH'
#!/bin/sh
stop() { pkill -x snmptrapd; while pgrep -x snmptrapd >/dev/null; do sleep 0.2; done; }
start() {
  snmptrapd -F '%y-%02.2m-%02.2l %02.2h:%02.2j:%02.2k %B [%b] %P: %v\n' -Lf /var/log/snmptraps.log -c /etc/snmp/snmptrapd.conf
  sleep 0.5
  pgrep -x snmptrapd >/dev/null && echo "snmptrapd running" || echo "snmptrapd failed to start"
}
case "$1" in
  stop) stop; echo "snmptrapd stopped" ;;
  start) start ;;
  restart) stop; start ;;
  *) echo "usage: trapd-ctl stop|start|restart"; exit 1 ;;
esac
SH
chmod 755 /usr/local/bin/trapd-ctl
trapd-ctl start >/dev/null
# poll-rate AGENT IFNAME [SECONDS [COUNT]]: the team's poller. It prints IFNAME's input rate every SECONDS
# (default 30), COUNT times (default: until stopped), from two readings of one counter.
cat > /usr/local/bin/poll-rate <<'SH'
#!/bin/sh
a=$1; name=$2; s=${3:-30}; n=${4:-0}
[ -n "$a" ] && [ -n "$name" ] || { echo "usage: poll-rate AGENT IFNAME [SECONDS [COUNT]]"; exit 1; }
V=-v1                           # the SNMP version it speaks
OID=IF-MIB::ifHCInOctets        # the counter this poller reads
# the interface's index, by its name (it can change whenever the agent restarts)
i=$(snmpwalk $V -c lab-ro -Oqs "$a" IF-MIB::ifName | awk -v n="$name" '$2 == n {sub(/^ifName\./, "", $1); print $1}')
[ -n "$i" ] || { echo "$a has no interface named $name"; exit 1; }
read_counter() { set -- $(snmpget $V -c lab-ro -Oqvt "$a" sysUpTime.0 "$OID.$i"); t=$1 c=$2; }
read_counter; t1=$t c1=$c
k=0
while sleep "$s"; do
  read_counter; t2=$t c2=$c
  [ "$t2" -lt "$t1" ] && { echo "$(date +%T) $name agent restarted (sysUpTime went backwards): no rate"; t1=$t2 c1=$c2; continue; }
  echo "$(date +%T) $name $(( (c2 - c1) * 800 / (t2 - t1) )) bit/s"
  t1=$t2 c1=$c2
  k=$((k + 1)); [ "$n" -gt 0 ] && [ "$k" -ge "$n" ] && break
done
SH
chmod 755 /usr/local/bin/poll-rate
