#!/usr/bin/env python3
"""IPv4-first DNS for lab containers: answers AAAA queries itself with 'no address' (NOERROR, no records)
and forwards everything else to the VM's resolver. Lima's DNS service answers AAAA with SERVFAIL for some
names, and Alpine (musl) then fails the whole lookup (Gitea #666)."""
import socket, struct, sys, threading

# scripts/install.sh runs this as the pyite-dns service: dns-ipv4.py <listen address> <upstream address>
LISTEN = (sys.argv[1] if len(sys.argv) > 1 else "172.17.0.1", 53)
UPSTREAM = (sys.argv[2] if len(sys.argv) > 2 else "127.0.0.53", 53)


def qtype(pkt):
    i = 12
    while i < len(pkt) and pkt[i]:
        i += pkt[i] + 1
    return struct.unpack("!H", pkt[i + 1:i + 3])[0] if i + 3 <= len(pkt) else None


def nodata(pkt):
    flags = struct.unpack("!H", pkt[2:4])[0]
    flags = 0x8000 | (flags & 0x7900) | 0x0080          # QR, keep opcode/RD, RA; RCODE 0
    qd = struct.unpack("!H", pkt[4:6])[0]
    i = 12
    while pkt[i]:
        i += pkt[i] + 1
    return pkt[:2] + struct.pack("!HHHHH", flags, qd, 0, 0, 0) + pkt[12:i + 5]


def handle(sock, pkt, addr):
    try:
        if qtype(pkt) == 28:
            sock.sendto(nodata(pkt), addr); return
        up = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        up.settimeout(5)
        up.sendto(pkt, UPSTREAM)
        sock.sendto(up.recv(4096), addr)
        up.close()
    except (OSError, IndexError, struct.error):
        pass


def main():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_IP, 15, 1)   # IP_FREEBIND: start even before docker0 has its address
    s.bind(LISTEN)
    while True:
        pkt, addr = s.recvfrom(4096)
        threading.Thread(target=handle, args=(s, pkt, addr), daemon=True).start()


if __name__ == "__main__":
    main()
