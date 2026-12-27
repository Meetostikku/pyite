# cli2: a user on r1's second LAN, 192.168.2.10/24. It sends a steady 3 Mbit/s of UDP to web1 (iperf3's own count),
# all the time, so the flow records and interface counters always have something to show.
# `steady-traffic` starts it again; `pkill -f steady-loop` and then `pkill iperf3` stop it.
ip addr add 192.168.2.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip -6 route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.2.1
cat > /usr/local/bin/steady-loop <<'SH'
#!/bin/sh
while :; do iperf3 -c 203.0.113.10 -p 5202 -u -b 3M -l 1200 -t 0; sleep 2; done
SH
chmod 755 /usr/local/bin/steady-loop
cat > /usr/local/bin/steady-traffic <<'SH'
#!/bin/sh
pkill -f steady-loop 2>/dev/null; pkill -f 'iperf3 -c 203.0.113.10 -p 5202' 2>/dev/null; sleep 0.5
# started again if it ends (its control connection can break while a path fails)
setsid /usr/local/bin/steady-loop >/dev/null 2>&1 < /dev/null &
echo "cli2 sends 3 Mbit/s of UDP to web1"
SH
chmod 755 /usr/local/bin/steady-traffic
( for i in $(seq 90); do ping -c1 -W1 203.0.113.10 >/dev/null 2>&1 && break; sleep 1; done; steady-traffic >/dev/null ) &
true
