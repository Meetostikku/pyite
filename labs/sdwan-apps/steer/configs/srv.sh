# srv: head office's server. It answers the phone's voice packets (UDP 5004) and takes the sync tool's
# uploads (UDP 6000); the image's iperf3 server listens on TCP 5201.
ip addr add 10.0.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.0.1
cat > /usr/local/bin/udp-echo <<'SCRIPT'
#!/usr/bin/env python3
import select, socket
socks = []
for port in (5004, 6000):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("0.0.0.0", port))
    socks.append(s)
while True:
    for s in select.select(socks, [], [])[0]:
        data, peer = s.recvfrom(2048)
        if s.getsockname()[1] == 5004:
            s.sendto(data, peer)
SCRIPT
chmod 755 /usr/local/bin/udp-echo
pgrep -f udp-echo >/dev/null || (setsid nohup /usr/local/bin/udp-echo >/dev/null 2>&1 < /dev/null &)
true
