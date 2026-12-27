# r1's management plane, on its management LAN to noc (eth6, 192.168.101.1; noc is 192.168.101.10). Every signal leaves
# through this port, so an outage on the routed links never cuts the noc off from the evidence.
#   BusyBox syslogd   FRR's log lines (and the heartbeat), RFC 3164 over UDP 514 to noc
#   snmpd             SNMP agent on udp/161; master agent for FRR's AgentX modules; traps to noc (udp/162)
#   node_exporter     :9100, Linux interface counters, link state and queue drops
#   frr_exporter      :9342, FRR's BGP peers and their state, read through vtysh
#   softflowd         IPFIX flow records of eth4 (to r2) and eth5 (to r3), to noc's nfcapd on UDP 4739
ip route del default dev eth0 2>/dev/null
NOC=192.168.101.10 ME=192.168.101.1
# wait until zebra has put the management address on eth6, or the exporters can't bind to it
for i in $(seq 60); do ip -4 -o addr show dev eth6 | grep -q "$ME/" && break; sleep 1; done

# syslog: BusyBox syslogd keeps a copy in /var/log/messages and hands every line to logclock (-R), which stamps
# it with this router's clock and sends it to noc. Containers share the VM's kernel clock, so no router here can
# really have a wrong clock; logclock stands in for the router's own clock, set in /etc/pyite/clock.
mkdir -p /etc/pyite /usr/local/sbin
[ -f /etc/pyite/clock ] || echo 'offset_seconds=0' > /etc/pyite/clock
cat > /usr/local/sbin/logclock <<'PY'
#!/usr/bin/env python3
"""logclock NOC: receive syslog from BusyBox syslogd on 127.0.0.1:5514, replace its RFC 3164 time with this
router's clock (the kernel's time plus offset_seconds from /etc/pyite/clock, read for every message) and send
it on to NOC:514 over UDP."""
import re, socket, sys, time
noc = (sys.argv[1], 514)
rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); rx.bind(("127.0.0.1", 5514))
tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
while True:
    data = rx.recv(8192).decode(errors="replace")
    try:
        off = float(open("/etc/pyite/clock").read().split("=")[1])
    except (OSError, IndexError, ValueError):
        off = 0.0
    stamp = time.strftime("%b %e %H:%M:%S", time.gmtime(time.time() + off))
    data = re.sub(r"^(<\d+>)[A-Z][a-z]{2} [ \d]\d \d\d:\d\d:\d\d ", lambda m: m.group(1) + stamp + " ", data)
    tx.sendto(data.encode(), noc)
PY
chmod 755 /usr/local/sbin/logclock
pgrep -f /usr/local/sbin/logclock >/dev/null || setsid /usr/local/sbin/logclock "$NOC" >/dev/null 2>&1 < /dev/null &
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 127.0.0.1:5514
# heartbeat: one line every 30 s, so noc can tell a quiet router from a silent one
cat > /usr/local/bin/heartbeat <<'SH'
#!/bin/sh
while :; do logger -t heartbeat -p local7.info "alive"; sleep 30; done
SH
chmod 755 /usr/local/bin/heartbeat
pgrep -f /usr/local/bin/heartbeat >/dev/null || setsid /usr/local/bin/heartbeat >/dev/null 2>&1 < /dev/null &

# SNMP: net-snmp's snmpd. Left out of net-snmp's example file: its process, disk and load checks
# (defaultMonitors), which crash net-snmp 5.9.4 in these containers.
cat > /etc/snmp/snmpd.conf <<CONF
# the agent ($ME), read by noc with the community lab-ro
agentAddress  udp:$ME:161
rocommunity   lab-ro $NOC
sysLocation   lab, noc-lab
sysContact    noc@example.net
# master agent for FRR: bgpd's BGP4-MIB and its notifications come in through AgentX
master        agentx
agentXPerms   0660 0755 frr frr
# link monitors every 5 s, sent as linkDown and linkUp traps with the interface's index and name
iquerySecName internalUser
rouser        internalUser
notificationEvent  linkDownTrap  linkDown ifIndex ifName ifAdminStatus ifOperStatus
notificationEvent  linkUpTrap    linkUp   ifIndex ifName ifAdminStatus ifOperStatus
monitor  -r 5 -e linkUpTrap   "link up"   ifOperStatus != 2
monitor  -r 5 -e linkDownTrap "link down" ifOperStatus == 2
trap2sink     $NOC lab-trap
CONF
pkill -x snmpd 2>/dev/null; while pgrep -x snmpd >/dev/null; do sleep 0.2; done
rm -rf /var/agentx
# its own messages go to a file, not to syslog: net-snmp 5.9.4 logs a /proc/net/snmp header warning every minute here
snmpd -Lf /var/log/snmpd.log
# FRR joins as an AgentX subagent once snmpd is up (agentx can't be undone: FRR's SNMP docs)
for i in $(seq 60); do vtysh -c 'show version' >/dev/null 2>&1 && break; sleep 1; done
vtysh -c 'configure terminal' -c 'agentx' -c 'end' >/dev/null 2>&1

# the exporters, on the management address only
mkdir -p /var/lib/node_exporter/textfile
pgrep -x node_exporter >/dev/null || node_exporter --web.listen-address="$ME:9100" --collector.disable-defaults \
  --collector.netdev --collector.netclass --collector.qdisc --collector.textfile \
  --collector.textfile.directory=/var/lib/node_exporter/textfile \
  --collector.netdev.device-exclude='^(lo|eth0)$' --collector.netclass.ignored-devices='^(lo|eth0)$' \
  --collector.qdisc.device-exclude='^(lo|eth0)$' >/var/log/node_exporter.log 2>&1 &
pgrep -x frr_exporter >/dev/null || frr_exporter --web.listen-address="$ME:9342" >/var/log/frr_exporter.log 2>&1 &

# flow export: one softflowd per uplink, IPFIX (-v 10) to noc. The number before the interface's name is the
# interface index each record carries (softflowd's -i [if_ndx:]interface), so noc can tell the paths apart:
# 4 = eth4 (to r2), 5 = eth5 (to r3). maxlife is the active timeout: a long flow gets a record at least that often.
MAXLIFE=10
for i in 4 5; do
  [ -f /run/softflowd-eth$i.pid ] && kill "$(cat /run/softflowd-eth$i.pid)" 2>/dev/null
  softflowd -i $i:eth$i -n "$NOC:4739" -v 10 -t maxlife=$MAXLIFE -t tcp.fin=1 -t udp=10 -t expint=5 \
    -p /run/softflowd-eth$i.pid -c /run/softflowd-eth$i.ctl
done

# a policy rule left from a test last week
ip rule add from 192.168.2.10 to 203.0.113.0/24 blackhole pref 100 2>/dev/null
true
