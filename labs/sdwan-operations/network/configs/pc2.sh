# pc2: a desk at branch 2 on 10.2.0.0/24, its edge router is 10.2.0.1. It also stands in for the branch's
# printer, whose management page answers on TCP 8080 (for people in the office only). Its phone is on a
# call to head office too, like pc1's: 50 voice packets a second from UDP port 4000 to srv's port 4000.
ip addr add 10.2.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.2.0.1
mkdir -p /srv/printer && echo "printer at branch 2: status page" > /srv/printer/index.html
(cd /srv/printer && setsid python3 -m http.server 8080 </dev/null >/dev/null 2>&1 &)
cat > /usr/local/bin/phone <<'PY'
#!/usr/bin/env python3
# A stand-in for a phone on a call: it sends a 172-byte payload (with UDP and IP headers, 200 bytes) every
# 20 ms and counts the echoes that come back. Counters in /run/phone (lost: sent but not yet back, so a
# packet or two in flight is counted too).
import socket, struct, threading, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("0.0.0.0", 4000))
sent = back = 0
def receive():
    global back
    while True:
        s.recvfrom(2048)
        back += 1
threading.Thread(target=receive, daemon=True).start()
n, t0 = 0, time.time()
while True:
    s.sendto(struct.pack("!I", n) + bytes(168), ("10.0.0.10", 4000))
    n += 1
    sent = n
    if n % 50 == 0:
        open("/run/phone", "w").write(f"sent {sent} echoed {back} lost {sent - back}\n")
    time.sleep(max(0, t0 + n * 0.02 - time.time()))
PY
cat > /usr/local/bin/call-stats <<'SH'
#!/bin/sh
# how many voice packets the phone sent, and how many came back from head office
cat /run/phone
SH
chmod 755 /usr/local/bin/phone /usr/local/bin/call-stats
setsid phone </dev/null >/dev/null 2>&1 &
true
