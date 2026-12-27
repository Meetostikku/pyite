# pc1: a staff laptop on br1's LAN. It asks br1 for names (dnsmasq), and its user is busy: every 5 seconds
# it opens the video app, the payroll app and a news site, and the docs app, whose address its browser
# learned from its own DNS over HTTPS resolver (so br1 never sees that lookup). Its sync tool marks its
# own uploads EF (UDP to srv port 6000), as if it were voice.
ip addr add 10.1.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.1.0.1
echo "nameserver 10.1.0.1" > /etc/resolv.conf
cat > /usr/local/bin/user-loop <<'SCRIPT'
#!/bin/sh
while :; do
  for u in https://video.example/ https://payroll.example/ https://news.example/; do
    curl -sk -m 4 -o /dev/null "$u"
  done
  curl -sk -m 4 -o /dev/null --resolve docs.example:443:192.0.2.26 https://docs.example/
  sleep 5
done
SCRIPT
cat > /usr/local/bin/sync-upload <<'SCRIPT'
#!/usr/bin/env python3
# a sync tool that marks its own packets EF (DSCP 46, TOS byte 0xb8): ten 1,000-byte packets a second
import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.IPPROTO_IP, socket.IP_TOS, 0xb8)
s.bind(("10.1.0.10", 46000))
while True:
    try:
        s.sendto(b"x" * 1000, ("10.0.0.10", 6000))
    except OSError:
        pass
    time.sleep(0.1)
SCRIPT
chmod 755 /usr/local/bin/user-loop /usr/local/bin/sync-upload
pgrep -f user-loop >/dev/null || (setsid nohup /usr/local/bin/user-loop >/dev/null 2>&1 < /dev/null &)
pgrep -f sync-upload >/dev/null || (setsid nohup /usr/local/bin/sync-upload >/dev/null 2>&1 < /dev/null &)
true
