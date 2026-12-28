# cli1: a host on its LAN, 192.168.11.10/24, default route through 192.168.11.1
ip addr add 192.168.11.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.11.1
# flowgen: UDP flows with exact packet counts, for the sampling step
cat > /usr/local/bin/flowgen <<'PY'
#!/usr/bin/env python3
"""flowgen DST PACKETS [SIZE] [PORT] [RATE]: one UDP flow with an exact number of packets, so a flow record's
count can be compared with the truth. SIZE is the UDP payload in bytes (default 200), PORT the destination
port (default 9000), RATE packets a second (default 1000). It prints what it sent.
flowgen --mix DST: the sampling step's mix: 200 small flows of 5 packets (ports 10000-10199) and 4 large flows
of 20,000 packets (ports 9001-9004), one after another: the small ones at 1,000 packets a second,
the large ones at 2,000."""
import socket, sys, time

def flow(dst, n, size=200, port=9000, rate=1000):
    # not connected: an ICMP port unreachable from a host with nothing on the port doesn't stop the flow
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    data = b"x" * size
    gap, t = 1.0 / rate, time.monotonic()
    for i in range(n):
        try:
            s.sendto(data, (dst, port))
        except OSError:
            pass
        t += gap
        d = t - time.monotonic()
        if d > 0:
            time.sleep(d)
    s.close()
    return n * (size + 28)   # the IP and UDP headers are 28 bytes

a = sys.argv[1:]
if not a:
    sys.exit(__doc__)
if a[0] == "--mix":
    dst = a[1]
    total = 0
    for p in range(10000, 10200):
        total += flow(dst, 5, 200, p, 1000)
    for p in range(9001, 9005):
        total += flow(dst, 20000, 200, p, 2000)
    print(f"sent 200 flows of 5 packets (ports 10000-10199) and 4 flows of 20000 packets (ports 9001-9004), "
          f"{200 * 5 + 4 * 20000} packets, {total} bytes at the IP layer, to {dst}")
else:
    dst, n = a[0], int(a[1])
    size = int(a[2]) if len(a) > 2 else 200
    port = int(a[3]) if len(a) > 3 else 9000
    rate = int(a[4]) if len(a) > 4 else 1000
    b = flow(dst, n, size, port, rate)
    print(f"sent {n} packets of {size} bytes of payload to {dst}:{port}/udp, {b} bytes at the IP layer")
PY
chmod +x /usr/local/bin/flowgen
# the site's steady traffic: cli1 pings srv1 once a second, so eth3 carries a flow each way all the time
pgrep -f 'ping -i 1 203.0.113.10' >/dev/null || setsid sh -c 'exec ping -i 1 203.0.113.10' >/dev/null 2>&1 < /dev/null &

true
