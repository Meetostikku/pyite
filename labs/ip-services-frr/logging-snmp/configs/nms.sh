ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
# --- syslog: a tiny receiver on udp/514 that writes each message on its own line, exactly as it
# arrived, with the time it arrived and who sent it. Read it: cat $(which syslog-recv)
cat > /usr/local/bin/syslog-recv <<'PY'
#!/usr/bin/env python3
import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("0.0.0.0", 514))
with open("/var/log/remote.log", "a", buffering=1) as log:
    while True:
        data, (ip, port) = s.recvfrom(8192)
        log.write(f"{time.strftime('%H:%M:%S')} from {ip}: {data.decode(errors='replace').rstrip()}\n")
PY
chmod +x /usr/local/bin/syslog-recv
touch /var/log/remote.log
setsid syslog-recv >/dev/null 2>&1 < /dev/null &
# --- SNMP traps: net-snmp's snmptrapd accepts traps with the community lab-trap and logs them
mkdir -p /etc/snmp
echo 'authCommunity log lab-trap' > /etc/snmp/snmptrapd.conf
touch /var/log/snmptraps.log
snmptrapd -Lf /var/log/snmptraps.log -c /etc/snmp/snmptrapd.conf
