ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null
# the office's steady traffic: 8 Mbit/s of UDP to nms (iperf3's own count, 1,200-byte payloads), all the
# time, so r1's interface counters always move. `pkill iperf3` stops it; `steady-traffic` starts it again.
cat > /usr/local/bin/steady-traffic <<'SH'
#!/bin/sh
pkill -x iperf3 2>/dev/null; for i in $(seq 50); do pgrep -x iperf3 >/dev/null || break; sleep 0.2; done
setsid iperf3 -c 192.168.2.10 -p 5202 -u -b 8M -l 1200 -t 0 >/dev/null 2>&1 < /dev/null &
echo "pc1 sends 8 Mbit/s of UDP to nms"
SH
chmod 755 /usr/local/bin/steady-traffic
( for i in $(seq 30); do ping -c1 -W1 192.168.2.10 >/dev/null 2>&1 && break; sleep 1; done; steady-traffic >/dev/null ) &
