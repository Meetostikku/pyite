ip addr add 192.168.9.10/24 dev eth1
ip route replace default via 192.168.9.1
mkdir -p /opt/bmp
cat > /opt/bmp/nf-bmp <<'PY'
#!/usr/bin/env python3
"""A tiny, readable BMP collector (RFC 7854) for PYITE.

  nf-bmp serve            listen on tcp/11019, log every message, keep per-peer tables
  nf-bmp log [N]          the last N messages, one line each (default 30)
  nf-bmp peers            peers the router reported, up or down
  nf-bmp rib [pre|post]   routes per peer, before or after the router's inbound policy
  nf-bmp stats            the last statistics report per peer
"""
import ipaddress, json, os, socket, struct, sys, time

STATE, LOG, PORT = "/run/bmp-state.json", "/var/log/bmp.log", 11019
TYPES = {0: "Route Monitoring", 1: "Statistics Report", 2: "Peer Down", 3: "Peer Up",
         4: "Initiation", 5: "Termination", 6: "Route Mirroring"}
DOWN = {1: "local router sent a NOTIFICATION", 2: "local router closed the session (no NOTIFICATION)",
        3: "remote peer sent a NOTIFICATION", 4: "remote peer closed the session", 5: "monitoring stopped for this peer"}
STATS = {0: "rejected by inbound policy", 1: "duplicate prefix advertisements", 2: "duplicate withdraws",
         3: "invalid: cluster list loop", 4: "invalid: AS path loop", 5: "invalid: originator id",
         6: "invalid: AS confed loop", 7: "routes in Adj-RIB-In (pre-policy)", 8: "routes in Loc-RIB",
         11: "updates treated as withdraw", 12: "prefixes treated as withdraw", 13: "duplicate updates",
         14: "routes in Adj-RIB-In (post-policy)", 65531: "FRR vendor-specific counter"}
PTYPE = {0: "", 1: " (RD instance)", 2: " (local instance)", 3: " (Loc-RIB)"}


def load():
    try:
        return json.load(open(STATE))
    except Exception:
        return {"router": {}, "peers": {}, "pre": {}, "post": {}, "stats": {}}


def save(st):
    json.dump(st, open(STATE + ".tmp", "w"), indent=1)
    os.replace(STATE + ".tmp", STATE)


def log(line):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ") + line + "\n")


def addr(b, v6):
    return str(ipaddress.ip_address(b if v6 else b[12:16]))


def prefixes(b):
    out, i = [], 0
    while i < len(b):
        plen = b[i]; n = (plen + 7) // 8
        out.append(f"{ipaddress.ip_address(b[i + 1:i + 1 + n] + bytes(4 - n))}/{plen}")
        i += 1 + n
    return out


def update(msg):
    """Parse a BGP UPDATE (4-byte ASNs, as BMP requires) into withdrawn, announced, AS path."""
    body = msg[19:]
    wl = struct.unpack("!H", body[:2])[0]; withdrawn = prefixes(body[2:2 + wl])
    al = struct.unpack("!H", body[2 + wl:4 + wl])[0]; attrs = body[4 + wl:4 + wl + al]
    nlri = prefixes(body[4 + wl + al:]); path = []
    i = 0
    while i < len(attrs):
        flags, code = attrs[i], attrs[i + 1]
        ln, h = (struct.unpack("!H", attrs[i + 2:i + 4])[0], 4) if flags & 0x10 else (attrs[i + 2], 3)
        val = attrs[i + h:i + h + ln]
        if code == 2:
            j = 0
            while j < len(val):
                cnt = val[j + 1]
                path += [str(a) for a in struct.unpack(f"!{cnt}I", val[j + 2:j + 2 + 4 * cnt])]
                j += 2 + 4 * cnt
        i += h + ln
    return withdrawn, nlri, " ".join(path)


def handle(st, mtype, body):
    if mtype in (4, 5):  # Initiation / Termination: TLVs
        info, i = {}, 0
        while i + 4 <= len(body):
            t, ln = struct.unpack("!HH", body[i:i + 4]); info[t] = body[i + 4:i + 4 + ln].decode(errors="replace"); i += 4 + ln
        if mtype == 4:
            st["router"] = {"sysName": info.get(2, "?"), "sysDescr": info.get(1, "?")}
            return f"Initiation from router {info.get(2, '?')} ({info.get(1, '?').splitlines()[0][:60]})"
        return "Termination: the router closed the monitoring session"
    ptype, flags = body[0], body[1]
    v6, post = bool(flags & 0x80), bool(flags & 0x40)
    peer = addr(body[10:26], v6); asn = struct.unpack("!I", body[26:30])[0]
    rest = body[42:]; key = f"{peer} AS{asn}{PTYPE.get(ptype, f' (type {ptype})')}"
    if mtype == 3:
        st["peers"][key] = "up"
        return f"Peer Up      {key}"
    if mtype == 2:
        st["peers"][key] = "down"; st["pre"].pop(key, None); st["post"].pop(key, None)
        return f"Peer Down    {key}: {DOWN.get(rest[0], f'reason {rest[0]}')}"
    if mtype == 0:
        withdrawn, nlri, path = update(rest)
        rib = st["post" if post else "pre"].setdefault(key, {})
        for p in withdrawn:
            rib.pop(p, None)
        for p in nlri:
            rib[p] = path
        view = "post-policy" if post else "pre-policy "
        if not withdrawn and not nlri:
            return f"Route Mon.   {key} {view}: End-of-RIB"
        what = (f"+{' +'.join(nlri)} [{path}]" if nlri else "") + (f" -{' -'.join(withdrawn)}" if withdrawn else "")
        return f"Route Mon.   {key} {view}: {what.strip()}"
    if mtype == 1:
        cnt = struct.unpack("!I", rest[:4])[0]; i, out = 4, {}
        for _ in range(cnt):
            t, ln = struct.unpack("!HH", rest[i:i + 4]); v = rest[i + 4:i + 4 + ln]
            if ln in (4, 8):
                out[STATS.get(t, f"type {t}")] = int.from_bytes(v, "big")
            i += 4 + ln
        st["stats"][key] = out
        return f"Statistics   {key}: " + ", ".join(f"{k} = {v}" for k, v in out.items())
    return f"{TYPES.get(mtype, mtype)} {key}"


def serve():
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("0.0.0.0", PORT)); s.listen(4)
    while True:
        c, (ip, _) = s.accept(); st = load(); log(f"router {ip} connected"); buf = b""
        try:
            while True:
                data = c.recv(65536)
                if not data:
                    break
                buf += data
                while len(buf) >= 6:
                    ver, ln, mtype = struct.unpack("!BIB", buf[:6])
                    if len(buf) < ln:
                        break
                    try:
                        log(handle(st, mtype, buf[6:ln]))
                    except Exception as e:
                        log(f"{TYPES.get(mtype, mtype)}: could not decode ({e})")
                    buf = buf[ln:]
                save(st)
        finally:
            log(f"router {ip} disconnected"); c.close()


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "log"; st = load()
    if cmd == "serve":
        serve()
    elif cmd == "log":
        n = int(sys.argv[2]) if len(sys.argv) > 2 else 30
        print("".join(open(LOG).readlines()[-n:]) if os.path.exists(LOG) else "no messages yet", end="")
    elif cmd == "peers":
        print(f"router: {st['router'].get('sysName', '(no Initiation yet)')}")
        for k, v in st["peers"].items():
            print(f"  {k:24} {v}")
    elif cmd == "rib":
        views = [sys.argv[2]] if len(sys.argv) > 2 else ["pre", "post"]
        for view in views:
            print(f"{view}-policy Adj-RIB-In")
            for peer, rib in st[view].items():
                for p, path in sorted(rib.items()):
                    print(f"  {peer:24} {p:20} [{path}]")
    elif cmd == "stats":
        for peer, out in st["stats"].items():
            print(peer)
            for k, v in out.items():
                print(f"  {k:40} {v}")
    else:
        print(__doc__)


if __name__ == "__main__":
    main()
PY
chmod +x /opt/bmp/nf-bmp; ln -sf /opt/bmp/nf-bmp /usr/local/bin/nf-bmp
nohup nf-bmp serve >/dev/null 2>&1 &
