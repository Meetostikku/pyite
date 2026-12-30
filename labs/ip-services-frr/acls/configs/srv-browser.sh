ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 route del default dev eth0 2>/dev/null
# fake-ack: send ONE crafted TCP packet with only the ACK flag set, as if it were part of a
# connection that already exists, and report whether anything answers. Read it: cat $(which fake-ack)
# (The browser copy of this lab: the packet is built by hand on a raw socket. scapy, which the full lab
# uses, takes 20 s or more to load in the browser's emulated computer.)
cat > /usr/local/bin/fake-ack <<'PY'
#!/usr/bin/env python3
# Build one TCP header by hand (ACK only), send it on a raw socket, wait 2 s for an answer from dst:port.
import select, socket, struct, sys, time
dst, port = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 22
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.connect((dst, 9)); src = u.getsockname()[0]; u.close()


def csum(b):
    b += b"\0" * (len(b) % 2)
    s = sum(struct.unpack(f"!{len(b) // 2}H", b))
    s = (s >> 16) + (s & 0xFFFF); s += s >> 16
    return ~s & 0xFFFF


tcp = struct.pack("!HHIIBBHHH", 40404, port, 1000, 1, 5 << 4, 0x10, 8192, 0, 0)   # flags 0x10: ACK only
pseudo = socket.inet_aton(src) + socket.inet_aton(dst) + struct.pack("!BBH", 0, socket.IPPROTO_TCP, len(tcp))
tcp = tcp[:16] + struct.pack("!H", csum(pseudo + tcp)) + tcp[18:]
r = socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_TCP)
r.sendto(tcp, (dst, 0))
end, flags = time.time() + 2, None
while flags is None and time.time() < end:
    if not select.select([r], [], [], max(0, end - time.time()))[0]:
        break
    p = r.recv(65535)
    h = (p[0] & 15) * 4
    sport, dport = struct.unpack("!HH", p[h:h + 4])
    if socket.inet_ntoa(p[12:16]) == dst and sport == port and dport == 40404:
        flags = "".join(c for i, c in enumerate("FSRPAUEC") if p[h + 13] >> i & 1)
if flags is None:
    print(f"sent a lone ACK to {dst}:{port}: no answer (dropped on the way)")
else:
    print(f"sent a lone ACK to {dst}:{port}: {dst} answered with flags {flags} (it got through)")
PY
chmod +x /usr/local/bin/fake-ack
