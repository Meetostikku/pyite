# ph1: an IP phone on br1's voice LAN (10.1.1.0/24, the phones' own segment), in a call with head office: one small voice packet every 20 ms to srv's
# UDP port 5004, marked EF (DSCP 46, TOS byte 0xb8) by the phone itself, as phones do.
ip addr add 10.1.1.20/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.1.1.1
cat > /usr/local/bin/phone-call <<'SCRIPT'
#!/usr/bin/env python3
import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.IPPROTO_IP, socket.IP_TOS, 0xb8)
s.bind(("10.1.1.20", 40000))
while True:
    try:
        s.sendto(b"v" * 160, ("10.0.0.10", 5004))
    except OSError:
        pass
    time.sleep(0.02)
SCRIPT
chmod 755 /usr/local/bin/phone-call
pgrep -f phone-call >/dev/null || (setsid nohup /usr/local/bin/phone-call >/dev/null 2>&1 < /dev/null &)
true
