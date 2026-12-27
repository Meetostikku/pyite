#!/bin/bash
# eve: someone else's laptop on the office LAN. sw1 floods every frame to her port, so she only listens:
# tcpdump for the SIP, and `rtp-listen`, which turns one phone's RTP back into sound.
ip addr add 10.0.1.66/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.1.1
mkdir -p /root/answers
cat > /usr/local/bin/rtp-listen <<'PY'
#!/usr/bin/env python3
"""rtp-listen <phone address> [seconds]: capture the RTP that phone sends on eth1, take the payload after
the 12-byte RTP header as G.711 u-law audio, save it as /root/heard.wav and say what it sounds like."""
import subprocess, sys
from scapy.all import sniff, UDP, IP
src, secs = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 3
pkts = sniff(iface="eth1", timeout=secs, filter=f"udp and src host {src} and not port 5060 and not port 5061")
rtp = [bytes(p[UDP].payload) for p in pkts if UDP in p and len(p[UDP].payload) > 12
       and bytes(p[UDP].payload)[0] >> 6 == 2 and not 200 <= bytes(p[UDP].payload)[1] <= 204 and p[UDP].sport % 2 == 0]  # RTP, not RTCP
if not rtp:
    sys.exit(f"no RTP from {src} in {secs} s")
sizes = sorted({len(b) for b in rtp})
print(f"{len(rtp)} RTP packets from {src}, UDP payload {'/'.join(map(str, sizes))} bytes, "
      f"payload type {rtp[0][1] & 0x7f}")
open("/tmp/heard.ul", "wb").write(b"".join(b[12:12 + 160] for b in rtp))
subprocess.run(["sox", "-q", "-t", "ul", "-r", "8000", "-c", "1", "/tmp/heard.ul", "/root/heard.wav"], check=True)
stat = subprocess.run(["sox", "/root/heard.wav", "-n", "stat"], capture_output=True, text=True).stderr
for line in stat.splitlines():
    if line.startswith(("Rough   frequency", "RMS     amplitude")):
        print(line)
PY
chmod 755 /usr/local/bin/rtp-listen
