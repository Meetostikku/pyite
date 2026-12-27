ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
# fake-ack: send ONE crafted TCP packet with only the ACK flag set, as if it were part of a
# connection that already exists, and report whether anything answers. Read it: cat $(which fake-ack)
cat > /usr/local/bin/fake-ack <<'PY'
#!/usr/bin/env python3
import sys
from scapy.all import IP, TCP, sr1
dst, port = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 22
probe = IP(dst=dst) / TCP(sport=40404, dport=port, flags="A", seq=1000, ack=1)
reply = sr1(probe, timeout=2, verbose=0)
if reply is None:
    print(f"sent a lone ACK to {dst}:{port}: no answer (dropped on the way)")
else:
    print(f"sent a lone ACK to {dst}:{port}: {dst} answered with flags {reply[TCP].flags} (it got through)")
PY
chmod +x /usr/local/bin/fake-ack
