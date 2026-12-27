# srv: head office's server on 10.0.0.0/24, its edge router is 10.0.0.1. It runs two small services:
# the phone system's media port (UDP 4000: it sends every voice packet back, like the far end of a call),
# and the image's own iperf3 server for the nightly backup (TCP 5201, already running).
ip addr add 10.0.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.0.1
cat > /usr/local/bin/voice-echo <<'PY'
#!/usr/bin/env python3
# The far end of every call: each voice packet that arrives on UDP 4000 goes straight back to its sender.
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("0.0.0.0", 4000))
while True:
    data, peer = s.recvfrom(2048)
    s.sendto(data, peer)
PY
chmod 755 /usr/local/bin/voice-echo
setsid voice-echo </dev/null >/dev/null 2>&1 &
true
