# An SD-WAN edge: its WireGuard key, the controller's agent (running: it builds the tunnels and BGP from
# the controller's configuration), nf-stamp and the path rules. The keys and device secrets are fixed test
# values for this lab only.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/wireguard /etc/sdwan /usr/local/lib/sdwan && chmod 700 /etc/wireguard /etc/sdwan
case "$(hostname)" in
  hq)  key=cEgqrM0ia13odGN9js/OfhRj1ygTd1Nx5L+HiXo1lE8= ; secret=hq-device-secret-7c41 ;;
  br1) key=iG2cSGbn2aW1af5IKU17AVyvfHYmOOOZk8Tyo9k7728= ; secret=br1-device-secret-52af
       # br1's tunnels over LTE leave through eth4 (WireGuard marks them 259): the LTE provider's way out
       # (once eth4 has its address, which can come after this script runs: without it the route is refused)
       (for i in $(seq 90); do ip -4 addr show dev eth4 2>/dev/null | grep -q 192.0.2.2 && break; sleep 1; done
        ip route replace default via 192.0.2.1 dev eth4 table 13) </dev/null >/dev/null 2>&1 &
       ip rule add fwmark 259 lookup 13 priority 13 2>/dev/null
       # keep a closed connection's conntrack entry, with its mark, for an hour instead of two minutes, so
       # labctl check can still see which path a finished transfer took (paths-steer-sticky-flows)
       sysctl -qw net.netfilter.nf_conntrack_tcp_timeout_time_wait=3600 2>/dev/null ;;
esac
(umask 077; echo "$key" > /etc/wireguard/private.key)
printf '{"site": "%s", "controller": "https://ctl:8443", "ca_fingerprint": "8b05665ed33de4565878a5e1770309593eec18bbda9223c48e0b88216f7d48d9"}\n' \
  "$(hostname)" > /etc/sdwan/agent.json
(umask 077; printf '{"secret": "%s"}\n' "$secret" > /etc/sdwan/device.json)
cat > /etc/sdwan/lab-ca.pem <<'EOF_FILE'
-----BEGIN CERTIFICATE-----
MIIBijCCATCgAwIBAgIRAPb4oMl++Beh4Uo0BhouWJEwCgYIKoZIzj0EAwIwIzEh
MB8GA1UEAxMYUFlJVEUgU0QtV0FOIGxhYiByb290IENBMB4XDTI2MTIyMzIwMzgy
NFoXDTM2MTIyMDIwMzgyNFowIzEhMB8GA1UEAxMYUFlJVEUgU0QtV0FOIGxhYiBy
b290IENBMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE8bOeajv/ipdTcBbk1uVg
4Q+wa5qyONfRu1zcWG3pueM6z7wI9h5KhkUgStUmGGpfwRFEMXzX2UvQIUoeHmHs
7aNFMEMwDgYDVR0PAQH/BAQDAgEGMBIGA1UdEwEB/wQIMAYBAf8CAQEwHQYDVR0O
BBYEFBNV4COasS6avFOh5m2TGwYOXtldMAoGCCqGSM49BAMCA0gAMEUCIQCbM++T
HsdaCykCmWuIoU6mmpjnrGOs2ly+0jACEqCwtQIgO3Cyy/hmjictP2QcOrqOZIO8
h0e62l1Fn+YteF9Qj1A=
-----END CERTIFICATE-----
EOF_FILE
cat > /usr/local/lib/sdwan/sdwan_policy.py <<'EOF_FILE'
"""sdwan_policy: how the lab's SD-WAN turns probe results into a path for each traffic class.
The controller (sdwan-ctl) runs it for every edge; an edge's agent runs the same code itself only while it
can't reach the controller. Read it top to bottom: measure (summarize), then decide.

A class in the intent file, for example:
  voice:
    match: {udp: 4000-4999}          # which packets are in the class (either port, so replies too)
    dscp: 46                         # the edge marks them EF; their probes carry the same mark
    prefer: [mpls, inet]             # the transports it may use, best first
    leave: {delay: 150, jitter: 40, loss: 1}    # leave a path that breaks any of these (ms, ms, %)
    return: {loss: 0.2}              # optional: come back to a better path only when it is this good (limits
                                     # it leaves out are the leave ones)...
    hold: 30                         # ...for this many seconds (both together are hysteresis)
"""


def summarize(results, window, now):
    """One probe stream's last `window` seconds as numbers: delay and jitter each way (ms), loss (%)."""
    recent = [r for r in results if r.get("t1", 0) >= now - window]     # lost "?": no answer, way unknown yet
    ok = [r for r in recent if "rtt" in r]
    out = {"probes": len(recent), "lost_forward": sum(r.get("lost") == "forward" for r in recent),
           "lost_return": sum(r.get("lost") == "return" for r in recent)}
    out["loss"] = round(100 * (len(recent) - len(ok)) / len(recent), 1) if recent else None
    for way in ("forward", "return"):
        v = [r[way] for r in ok]
        out[f"delay_{way}"] = round(sum(v) / len(v), 2) if v else None
        steps = [abs(b - a) for a, b in zip(v, v[1:])]      # how much the delay changed from one probe to the next
        out[f"jitter_{way}"] = round(sum(steps) / len(steps), 2) if steps else None
    return out


def judged(s):
    """The three numbers a class's limits are compared with, for the direction this edge sends in: an edge can
    only steer what it sends, so the far edge judges (and steers) the other direction. Test packets lost
    where the way can't be told yet count too. A path nobody could measure counts as 100% loss."""
    if not s or not s.get("probes"):
        return {"delay": None, "jitter": None, "loss": 100.0}
    lost = round(s["loss"] * s["probes"] / 100) - s["lost_return"]
    return {"delay": s["delay_forward"], "jitter": s["jitter_forward"],
            "loss": round(100 * lost / s["probes"], 1)}


def breaks(numbers, limits):
    """The first limit this path breaks, as text, or None if it meets all of them."""
    units = {"delay": "ms", "jitter": "ms", "loss": "%"}
    for k, limit in limits.items():
        v = numbers.get(k)
        if v is None or v > limit:
            return f"{k} {'unmeasured' if v is None else f'{v:g} {units[k]}'} > {limit:g} {units[k]}"
    return None


def decide(cls, current, stats, memory, now, metered=()):
    """The path for one class. stats: {transport: judged numbers}. memory: this class's own dict, kept between
    calls ({"good_since": {transport: time}}). Returns (transport, reason); reason is None if nothing changed."""
    prefer = [t for t in cls["prefer"] if t in stats]
    if not prefer:
        return current, None
    leave, hold = cls["leave"], cls.get("hold", 0)
    back = {**leave, **(cls.get("return") or {})}    # return: the leave limits, with its own stricter ones over them
    good = memory.setdefault("good_since", {})
    for t in prefer:                                 # how long has each path met the stricter return limits?
        if breaks(stats[t], back) is None:
            good.setdefault(t, now)
        else:
            good.pop(t, None)
    if current not in prefer:                        # first decision, or the path is gone: best that meets the limits
        for t in prefer:
            if breaks(stats[t], leave) is None:
                return t, "first choice" if current is None else f"{current} is gone"
        return last_resort(prefer, stats, metered), "no path meets the limits"
    why = breaks(stats[current], leave)
    if why:                                          # the current path broke a limit: the best one that doesn't
        for t in prefer:
            if t != current and breaks(stats[t], leave) is None:
                return t, f"{current}: {why}"
        best = last_resort(prefer, stats, metered)
        return best, (f"{current}: {why}; no path meets the limits" if best != current else None)
    for t in prefer[:prefer.index(current)]:         # current is fine: is a better one back, and for long enough?
        if t in good and now - good[t] >= hold:
            return t, f"{t} meets the limits again" + (f" for {hold} s" if hold else "")
    return current, None


def last_resort(prefer, stats, metered):
    """No path meets the limits: the least lossy one, and a metered one only if every other path is dead."""
    alive = [t for t in prefer if stats[t]["loss"] < 100]
    cheap = [t for t in alive if t not in metered] or alive or prefer
    return min(cheap, key=lambda t: (stats[t]["loss"], prefer.index(t)))
EOF_FILE
cat > /usr/local/bin/nf-stamp <<'EOF_FILE'
#!/usr/bin/env python3
"""nf-stamp: the lab's STAMP sender and reflector (RFC 8762, unauthenticated mode, base packets of 44 octets).

  nf-stamp reflect [-d] [--port 862]            answer every test packet (run it on each edge; -d: in the background)
  nf-stamp send HOST [-c 5] [-i 1] [--dscp 0] [-v] [--port 862]
                                                send test packets to a reflector and print each result
                                                (-v: the four timestamps too). The last line of each run
                                                also goes to /var/log/nf-stamp.log.

A sender puts its sequence number and the time it sent (T1) in a 44-octet UDP packet to port 862. The
reflector notes the time it received it (T2), and sends it back with T1, T2 and the time it sent the answer
(T3). The sender notes when the answer arrived (T4). Then:
  forward delay = T2 - T1      return delay = T4 - T3      round trip = (T4 - T1) - (T3 - T2)
The two one-way figures are only as good as the two clocks: in this lab every node reads the same host
clock, so they agree; across the Internet they need NTP or PTP.

The reflector is stateful (RFC 8762 section 4.2): it counts the packets it got from each sender and sends
that count as its own sequence number. When answers go missing, the sender compares the two counts: a test
packet the reflector never counted was lost on the way there, the rest were lost on the way back.
The reflector answers with the DSCP the test packet arrived with, so the answer is queued like the class it
measures on the way back too (the standard way to ask for that is RFC 8972's Class of Service TLV; this
lab's reflector just copies it).
"""
import os, socket, struct, sys, threading, time

PORT = 862
NTP_EPOCH = 2208988800           # seconds from 1900 (NTP's epoch) to 1970 (the Unix one)
ERR_EST = 0x8C01                 # error estimate (RFC 4656 4.1.2): S=1 synchronized, Z=0 NTP format, scale 12,
                                 # multiplier 1: 1 x 2^12 x 2^-32 s, about 1 us. Every node here reads the same
                                 # clock, and Python's time.time() (a double near 1.8e9 s) resolves about 0.24 us
IP_RECVTTL = getattr(socket, "IP_RECVTTL", 12)        # Linux values, for Pythons that leave them out
IP_RECVTOS = getattr(socket, "IP_RECVTOS", 13)
SENDER = struct.Struct("!IIIH30x")                   # seq, T1 (seconds, fraction), error estimate, padding
REFLECTED = struct.Struct("!IIIHHIIIIIHHB3x")        # seq, T3, err, MBZ, T2, sender seq, T1, sender err, MBZ, TTL


def ntp(t):
    sec = int(t)
    return sec + NTP_EPOCH, int((t - sec) * (1 << 32))


def unix(sec, frac):
    return sec - NTP_EPOCH + frac / (1 << 32)


def reflect(port=PORT):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.IPPROTO_IP, IP_RECVTTL, 1)
    s.setsockopt(socket.IPPROTO_IP, IP_RECVTOS, 1)
    s.bind(("0.0.0.0", port))
    counts = {}                                      # stateful: packets received per sender (address, port)
    while True:
        data, anc, _, addr = s.recvmsg(2048, socket.CMSG_SPACE(4) * 2)
        t2 = time.time()                             # T2: received
        if len(data) < 44:
            continue
        ttl, tos = 255, 0
        for level, kind, value in anc:
            if level == socket.IPPROTO_IP and kind == socket.IP_TTL:
                ttl = int.from_bytes(value[:4], sys.byteorder)
            elif level == socket.IPPROTO_IP and kind == socket.IP_TOS:
                tos = value[0]
        seq, t1s, t1f, err = SENDER.unpack(data[:44])
        mine = counts.get(addr, 0)
        counts[addr] = mine + 1
        s.setsockopt(socket.IPPROTO_IP, socket.IP_TOS, tos)
        t3s, t3f = ntp(time.time())                  # T3: sent back
        r2s, r2f = ntp(t2)
        s.sendto(REFLECTED.pack(mine, t3s, t3f, ERR_EST, 0, r2s, r2f, seq, t1s, t1f, err, 0, ttl & 0xff), addr)


class Session:
    """One stream of test packets to one reflector. results: a list of dicts, one per test packet, in order.
    Each is {"seq", "t1", "t2", "t3", "t4", "forward", "return", "rtt"} (delays in ms), or
    {"seq", "lost": "forward" | "return"} once its answer is overdue (wait seconds)."""

    def __init__(self, host, port=PORT, dscp=0, wait=1.0, keep=10000, source=None):
        self.host, self.port, self.wait, self.keep = host, port, wait, keep
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        if source:
            self.sock.bind((source, 0))
        self.sock.setsockopt(socket.IPPROTO_IP, socket.IP_TOS, dscp << 2)
        self.sock.settimeout(0.05)
        self.seq, self.sent, self.results = 0, {}, []
        self.last = None                             # (sender seq, reflector seq) of the last answer
        self.verdict = {}                            # seq: "forward" or "return", for answers still overdue
        self.lock = threading.Lock()

    def send_one(self):
        now = time.time()
        sec, frac = ntp(now)
        try:
            self.sock.sendto(SENDER.pack(self.seq, sec, frac, ERR_EST), (self.host, self.port))
        except OSError:
            pass                                     # no route right now: it will count as lost
        self.sent[self.seq] = now
        self.seq += 1

    def receive(self, until):
        while time.time() < until:
            try:
                data = self.sock.recv(2048)
            except (socket.timeout, OSError):
                continue
            t4 = time.time()
            if len(data) < 44:
                continue
            f = REFLECTED.unpack(data[:44])
            rseq, t3, t2, sseq, t1 = f[0], unix(f[1], f[2]), unix(f[5], f[6]), f[7], unix(f[8], f[9])
            if self.sent.pop(sseq, None) is None:
                continue                             # an answer that came after we gave up on it
            r = {"seq": sseq, "t1": t1, "t2": t2, "t3": t3, "t4": t4,
                 "forward": round((t2 - t1) * 1000, 3), "return": round((t4 - t3) * 1000, 3),
                 "rtt": round(((t4 - t1) - (t3 - t2)) * 1000, 3)}
            with self.lock:
                self._settle(sseq, rseq)
                self.results.append(r)
        self._expire()

    def _settle(self, sseq, rseq):
        """Answers between the last one and this one never came: which way were they lost? The reflector
        counted rseq - last rseq - 1 of them, so those were lost on the way back, the others on the way there."""
        if self.last and rseq >= self.last[1] and sseq > self.last[0]:
            missing = list(range(self.last[0] + 1, sseq))
            forward = max(0, len(missing) - (rseq - self.last[1] - 1))
            for i, seq in enumerate(missing):
                self.verdict[seq] = "forward" if i < forward else "return"
            for r in self.results:
                if r.get("lost") == "?" and r["seq"] in self.verdict:
                    r["lost"] = self.verdict.pop(r["seq"])
        self.last = (sseq, rseq)

    def _expire(self):
        now = time.time()
        with self.lock:
            for seq, t in [(s, t) for s, t in self.sent.items() if now - t > self.wait]:
                del self.sent[seq]
                self.results.append({"seq": seq, "t1": t, "lost": self.verdict.pop(seq, "?")})
            self.results.sort(key=lambda r: r["seq"])
            del self.results[:-self.keep]


def send(host, count=5, interval=1.0, dscp=0, verbose=False, port=PORT):
    s = Session(host, port, dscp, wait=max(1.0, interval))
    shown = 0
    for _ in range(count):
        s.send_one()
        s.receive(time.time() + interval)
        shown = show(s, shown, verbose)
    s.receive(time.time() + s.wait + 0.1)
    for r in s.results:                              # still unsettled at the end: say so plainly
        if r.get("lost") == "?":
            r["lost"] = "forward or return"
    show(s, shown, verbose)
    ok = [r for r in s.results if "rtt" in r]
    lost = [r for r in s.results if "lost" in r]
    line = (f"--- {host}: {count} sent, {len(ok)} answered, lost on the way there "
            f"{sum(r['lost'] == 'forward' for r in lost)}, on the way back {sum(r['lost'] == 'return' for r in lost)}")
    print(line)
    avg = {}
    for k in ("forward", "return", "rtt"):
        v = [r[k] for r in ok]
        if v:
            avg[k] = sum(v) / len(v)
            print(f"{k:8} min {min(v):.3f}  avg {avg[k]:.3f}  max {max(v):.3f} ms")
    try:
        with open("/var/log/nf-stamp.log", "a") as f:
            f.write(time.strftime("%H:%M:%S ") + line[4:] + f", dscp {dscp}" + "".join(
                f", {k} avg {v:.1f} ms" for k, v in avg.items()) + "\n")
    except OSError:
        pass


def stamp(t):
    return time.strftime("%H:%M:%S", time.localtime(t)) + f".{int(t % 1 * 1e6):06d}"


def show(s, shown, verbose):
    with s.lock:
        done = [r for r in s.results if r.get("lost") != "?"]
    for r in done[shown:]:
        if "lost" in r:
            print(f"seq {r['seq']}: lost ({r['lost']})")
            continue
        print(f"seq {r['seq']}: forward {r['forward']:.3f} ms  return {r['return']:.3f} ms  "
              f"round trip {r['rtt']:.3f} ms")
        if verbose:
            print("  " + "  ".join(f"T{i} {stamp(r[f't{i}'])}" for i in (1, 2, 3, 4)))
    return len(done)


def main(a):
    if len(a) < 2 or a[1] not in ("reflect", "send"):
        print(__doc__)
        return 2
    opts = {"-c": 5, "-i": 1.0, "--dscp": 0, "--port": PORT}
    verbose, background, host, i = "-v" in a, "-d" in a, None, 2
    a = [x for x in a if x != "-d"]
    while i < len(a):
        if a[i] in opts:
            opts[a[i]] = type(opts[a[i]])(a[i + 1])
            i += 2
            continue
        if a[i] != "-v":
            host = a[i]
        i += 1
    if a[1] == "reflect":
        try:                                         # one reflector per port: is there one already?
            socket.socket(socket.AF_INET, socket.SOCK_DGRAM).bind(("0.0.0.0", opts["--port"]))
        except OSError:
            print(f"a reflector already answers on UDP port {opts['--port']}")
            return 0
        if background:                               # in the background, detached from this terminal
            if os.fork():
                return 0
            os.setsid()
            sys.stdin = open(os.devnull)
            sys.stdout = sys.stderr = open(os.devnull, "w")
        return reflect(opts["--port"])
    if not host:
        print(__doc__)
        return 2
    send(host, opts["-c"], opts["-i"], opts["--dscp"], verbose, opts["--port"])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
EOF_FILE
chmod 755 /usr/local/bin/nf-stamp
cat > /usr/local/bin/sdwan-agent <<'EOF_FILE'
#!/usr/bin/env python3
"""sdwan-agent: the controller's helper on an edge. Every 2 seconds it calls the controller over HTTPS,
sends this edge's public key and what it runs, fetches the edge's configuration and applies it when it
changed. If the controller can't be reached, the edge keeps running what it last applied.
When the intent has traffic classes, the agent also measures every tunnel with STAMP (nf-stamp), ten test
packets a second per class mark, reports the results with each call, and steers each class onto the path
the controller chose. If the controller stays unreachable, it chooses by itself with the same rules.

  sdwan-agent start          run in the background (log: /var/log/sdwan-agent.log)
  sdwan-agent stop
  sdwan-agent once           one call to the controller, applied now
  sdwan-agent enroll TOKEN   a new edge: trade a one-time token for this edge's own device secret
  sdwan-agent status         what this edge runs, and what the agent did last
  sdwan-agent paths          what the probes measure on each tunnel, and the path each class uses now
"""
import hashlib, importlib.machinery, importlib.util, json, os, signal, ssl, subprocess, sys, threading, time, urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, "/usr/local/lib/sdwan")
import sdwan_policy as policy                        # the same rules the controller decides with
_loader = importlib.machinery.SourceFileLoader("nf_stamp", "/usr/local/bin/nf-stamp")
stamp = importlib.util.module_from_spec(importlib.util.spec_from_loader("nf_stamp", _loader))
_loader.exec_module(stamp)                            # nf-stamp's sender, used here for the probe loop

ETC, RUN = Path("/etc/sdwan"), Path("/run/sdwan")
LOG, PIDFILE = Path("/var/log/sdwan-agent.log"), Path("/run/sdwan/agent.pid")
KEYFILE = Path("/etc/wireguard/private.key")
CONF = json.loads((ETC / "agent.json").read_text())   # site, controller URL, the CA's fingerprint


def log(msg):
    line = time.strftime("%H:%M:%S ") + msg
    with LOG.open("a") as f:
        f.write(line + "\n")
    print(line)


def sh(*cmd, check=True):
    return subprocess.run(cmd, check=check, capture_output=True, text=True).stdout


def tls():
    """Trust only the lab's CA: the copy this edge got with its configuration, or fetched while enrolling."""
    return ssl.create_default_context(cafile=str(ETC / "root.pem"))


def call(path, body=None, auth=True):
    req = urllib.request.Request(CONF["controller"] + path, method="POST" if body is not None else "GET",
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Content-Type": "application/json"})
    if auth:
        secret = json.loads((ETC / "device.json").read_text())["secret"]
        req.add_header("Authorization", f"Bearer {CONF['site']}:{secret}")
    with urllib.request.urlopen(req, context=tls(), timeout=5) as r:
        return json.loads(r.read())


# ---- zero-touch provisioning: the first call a new edge makes --------------------------------------------

def enroll(token):
    # 1. Fetch the CA certificate without trusting anyone yet, then check it against the fingerprint this
    #    edge was shipped with. A fake controller can't pass this: it can't make a CA with that fingerprint.
    insecure = ssl.create_default_context()
    insecure.check_hostname, insecure.verify_mode = False, ssl.CERT_NONE
    with urllib.request.urlopen(CONF["controller"] + "/v1/root", context=insecure, timeout=5) as r:
        root = json.loads(r.read())["root"]
    der = ssl.PEM_cert_to_DER_cert(root)
    if hashlib.sha256(der).hexdigest() != CONF["ca_fingerprint"]:
        log("enrollment stopped: the controller's CA doesn't match the fingerprint in /etc/sdwan/agent.json")
        return 1
    (ETC / "root.pem").write_text(root)
    # 2. This edge's own WireGuard key: the private half never leaves the edge.
    if not KEYFILE.exists():
        KEYFILE.parent.mkdir(mode=0o700, exist_ok=True)
        KEYFILE.write_text(sh("wg", "genkey"))
        KEYFILE.chmod(0o600)
    # 3. Trade the one-time token for a device secret, now over a connection checked against the CA.
    try:
        answer = call("/v1/enroll", {"site": CONF["site"], "token": token}, auth=False)
    except urllib.error.HTTPError as e:
        log(f"enrollment refused: {json.loads(e.read()).get('error')}")
        return 1
    (ETC / "device.json").write_text(json.dumps({"secret": answer["secret"]}))
    (ETC / "device.json").chmod(0o600)
    log(f"enrolled as {CONF['site']}")
    return 0


# ---- applying a configuration ---------------------------------------------------------------------------

def public_key():
    return subprocess.run(["wg", "pubkey"], input=KEYFILE.read_text(), capture_output=True, text=True).stdout.strip()


def apply(cfg):
    RUN.mkdir(exist_ok=True)
    # segments: one Linux VRF (its own routing table) per segment, with the segment's LAN port in it
    want_vrfs = {s["name"]: s for s in cfg["segments"]}
    have_vrfs = {line.split()[0] for line in sh("ip", "-br", "link", "show", "type", "vrf").splitlines()}
    for name in have_vrfs - set(want_vrfs):
        sh("ip", "link", "del", name)
    for name, s in want_vrfs.items():
        if name not in have_vrfs:
            sh("ip", "link", "add", name, "type", "vrf", "table", str(s["table"]))
        sh("ip", "link", "set", name, "up")
        if s.get("lan_if"):
            sh("ip", "link", "set", s["lan_if"], "master", name)
    # tunnels: one WireGuard interface per peer, per transport, per segment
    want = {t["name"]: t for t in cfg["tunnels"]}
    have = set(sh("wg", "show", "interfaces").split())
    for name in sorted(have - set(want)):
        sh("ip", "link", "del", name)
        log(f"removed tunnel {name}")
    for name, t in want.items():
        if name not in have:
            sh("ip", "link", "add", name, "type", "wireguard")
            log(f"added tunnel {name} to {t['peer']} over {t['transport']}")
        conf = RUN / f"{name}.conf"
        lines = ["[Interface]", f"PrivateKey = {KEYFILE.read_text().strip()}", f"ListenPort = {t['listen_port']}",
                 f"FwMark = {t.get('fwmark', 0)}",
                 "[Peer]", f"PublicKey = {t['peer_key']}", "AllowedIPs = 0.0.0.0/0"]
        if t["endpoint"]:
            lines.append(f"Endpoint = {t['endpoint']}")
        if t["keepalive"]:
            lines.append(f"PersistentKeepalive = {t['keepalive']}")
        conf.write_text("\n".join(lines) + "\n")
        conf.chmod(0o600)
        sh("wg", "syncconf", name, str(conf))    # changes only what differs: an unchanged tunnel stays up
        sh("ip", "addr", "replace", t["address"], "dev", name)
        if t["segment"] == "default":
            sh("ip", "link", "set", name, "nomaster")
        else:
            sh("ip", "link", "set", name, "master", t["segment"])
        sh("ip", "link", "set", name, "up")
    # routing: this edge's own configuration as it runs now, without its BGP, plus the BGP the controller
    # sent. So the controller owns BGP, and everything else (interfaces, the underlay) stays the edge's own.
    base, skip = [], False
    for line in sh("vtysh", "-c", "show running-config").splitlines():
        if line.startswith("router bgp") or line.startswith("route-map METERED"):
            skip = True
        elif skip and line in ("exit", "!"):
            skip = False
            continue
        if not skip and line not in ("Building configuration...", "Current configuration:", "end"):
            base.append(line)
    (RUN / "frr.conf").write_text("\n".join(base) + "\n" + cfg["frr"])
    r = subprocess.run(["/usr/lib/frr/frr-reload.py", "--reload", str(RUN / "frr.conf")],
                       capture_output=True, text=True)
    if r.returncode:
        log("frr-reload failed: " + (r.stderr or r.stdout).strip().splitlines()[-1])
    for w in cfg["waiting"]:
        log(f"controller says: {w}")


def handshakes():
    ages, now = {}, time.time()
    for line in sh("wg", "show", "all", "latest-handshakes", check=False).splitlines():
        name, _, ts = line.split("\t")
        ages[name] = int(now - int(ts)) if int(ts) else None
    return ages


# ---- paths: measure every tunnel, steer every class ------------------------------------------------------
# Marks: path N (the transport's number: mpls 1, inet 2, lte 3) looks up table 100+N, which sends the far LAN
# into that transport's tunnel. Class K's mark 16*K looks up table 200+K, whose route the controller's choice
# sets: change that route and every packet of the class moves, running flows too. A sticky class pins each
# new flow to the path chosen when it started, in the flow's connection mark (ct mark).

PROBES = {}                       # (tunnel, dscp): nf-stamp Session, run by its own thread
STEER = {"base": None, "choice": None, "memory": {}, "by": "controller", "unreachable_since": None}


def probe_loop(key, session, every):
    while PROBES.get(key, (None,))[0] is session:
        session.send_one()
        session.receive(time.time() + every)


def run_probes(cfg):
    """One stream of STAMP test packets per tunnel and per class mark, to the far end's reflector."""
    p = cfg.get("paths") or {}
    want = {}
    for t in cfg["tunnels"]:
        if t["segment"] != "default" or not p.get("classes"):
            continue
        every = p["probe"]["metered_every"] if t["transport"] in p.get("metered", []) else p["probe"]["every"]
        for d in sorted({c.get("probe_dscp", c.get("dscp", 0)) for c in p["classes"].values()}):
            want[(t["name"], d)] = (t, every)
    for key in [k for k in PROBES if k not in want]:
        del PROBES[key]                              # its thread sees that and stops
    for key, (t, every) in want.items():
        if key not in PROBES or PROBES[key][1] != every:     # new, or a new interval (its old thread stops)
            s = stamp.Session(t["peer_address"], dscp=key[1], source=t["address"].split("/")[0],
                              keep=int(p["probe"]["window"] / every) * 3)
            PROBES[key] = (s, every)
            threading.Thread(target=probe_loop, args=(key, s, every), daemon=True).start()
    if want and not reflector_running():
        subprocess.Popen(["/usr/local/bin/nf-stamp", "reflect"], start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def reflector_running():
    return ":862 " in sh("ss", "-uln", check=False)


def measured(cfg):
    """Every tunnel's last window, per class mark: {tunnel: {"transport": ..., "dscp": {mark: numbers}}}."""
    window, now, out = (cfg.get("paths") or {}).get("probe", {}).get("window", 10), time.time(), {}
    for (name, d), (s, _) in list(PROBES.items()):
        with s.lock:
            results = list(s.results)
        t = next((t for t in cfg["tunnels"] if t["name"] == name), None)
        if t:
            out.setdefault(name, {"transport": t["transport"], "dscp": {}})["dscp"][str(d)] = \
                policy.summarize(results, window, now)
    return out


def nft(text):
    r = subprocess.run(["nft", "-f", "-"], input=text, capture_output=True, text=True)
    if r.returncode:
        log("nft refused the rules: " + r.stderr.strip().splitlines()[-1])


def matches(cls):
    """A class's match, both ways: {udp: 4000-4999} is 'udp dport 4000-4999' and 'udp sport 4000-4999'."""
    return [f"{proto} {way} {ports}" for proto, ports in cls["match"].items() for way in ("dport", "sport")]


def steer_base(cfg):
    """The nftables table and the routing tables. Rebuilt only when the classes or the tunnels change."""
    p, lan_if = cfg["paths"], cfg.get("lan_if", "eth1")
    tunnels = [t for t in cfg["tunnels"] if t["segment"] == "default"]
    marks = p["marks"]
    rules_now = sh("ip", "rule", "show", check=False)
    wanted = [(n, 100 + n) for n in sorted(set(marks.values()))]                  # path marks
    wanted += [(16 * k, 200 + k) for k in range(1, len(p["classes"]) + 1)]       # class marks
    for mark, table in wanted:
        if f"lookup {table}" not in rules_now:
            sh("ip", "rule", "add", "fwmark", str(mark), "lookup", str(table), "priority", str(table))
    for t in tunnels:
        if t.get("peer_lan"):
            sh("ip", "route", "replace", t["peer_lan"], "dev", t["name"], "table", str(100 + marks[t["transport"]]))
    rules, counters, count = [], [], []
    for k, (name, c) in enumerate(p["classes"].items(), start=1):
        dscp = f"ip dscp set {c['dscp']} " if c.get("dscp") is not None else ""
        for m in matches(c):
            if c.get("spread") == "packet":          # per packet: take turns between the first two paths
                a, b = (marks[x] for x in c["prefer"][:2])
                rules.append(f"{m} {dscp}meta mark set numgen inc mod 2 map {{ 0 : {a}, 1 : {b} }} accept")
            elif c.get("sticky"):                    # per flow: a flow keeps the path it started on
                rules.append(f"{m} ct mark != 0 {dscp}meta mark set ct mark accept")
                rules.append(f"{m} {dscp}meta mark set {16 * k} ct mark set meta mark map @pin "
                             f"meta mark set ct mark accept")
            else:                                    # per class: every packet follows the class's table
                rules.append(f"{m} {dscp}meta mark set {16 * k} accept")
        for t in tunnels:
            cname = f"{name}_{t['name'].replace('-', '_')}"
            counters.append(f"  counter {cname} {{ }}")
            count += [f'    oifname "{t["name"]}" {m} counter name "{cname}"' for m in matches(c)]
    for name, c in p["classes"].items():           # how a class spreads, once per rebuild (the log keeps it)
        if c.get("spread") == "packet":
            log(f"class {name}: spread packet by packet over {c['prefer'][0]} and {c['prefer'][1]}")
        elif c.get("sticky"):
            log(f"class {name}: sticky, each flow keeps the path it started on")
    pins = ", ".join(f"{16 * k} : {marks[c['prefer'][0]]}" for k, c in enumerate(p["classes"].values(), 1))
    nft("table ip sdwan\ndelete table ip sdwan\ntable ip sdwan {\n" + "\n".join(counters) + f"""
  map pin {{ type mark : mark; elements = {{ {pins} }} }}
  chain classify {{
    type filter hook prerouting priority mangle; policy accept;
    iifname != "{lan_if}" return
""" + "\n".join("    " + r for r in rules) + """
  }
  chain copies {
    type filter hook forward priority filter; policy accept;
  }
  chain count {
    type filter hook postrouting priority filter; policy accept;
""" + "\n".join(count) + "\n  }\n}\n")


def steer(cfg, choice, by):
    """Point each class at its chosen path: the class's table, the pin for new sticky flows, the copies."""
    p = cfg["paths"]
    tunnels = {t["transport"]: t for t in cfg["tunnels"] if t["segment"] == "default"}
    pins, copies = [], []
    for k, (name, c) in enumerate(p["classes"].items(), start=1):
        t = tunnels.get(choice.get(name))
        if not t:
            continue
        if t.get("peer_lan"):
            sh("ip", "route", "replace", t["peer_lan"], "dev", t["name"], "table", str(200 + k))
        pins.append(f"{16 * k} : {p['marks'][t['transport']]}")
        if c.get("duplicate"):                       # a copy of every packet down the next-best path as well
            other = next((tunnels[x] for x in c["prefer"] if x in tunnels and x != t["transport"]), None)
            if other:
                copies += [f'add rule ip sdwan copies oifname "{t["name"]}" {m} '
                           f'dup to {other["peer_address"]} device "{other["name"]}" accept' for m in matches(c)]
                # accept: a packet matching both ways (RTP from port 4000 to port 4000) is copied once
        if STEER["choice"] and STEER["choice"].get(name) != choice.get(name):
            log(f"class {name}: now via {t['name']} ({by})")
    nft("flush map ip sdwan pin\n" + (f"add element ip sdwan pin {{ {', '.join(pins)} }}\n" if pins else "")
        + "flush chain ip sdwan copies\n" + "\n".join(copies) + "\n")
    STEER["choice"], STEER["by"] = dict(choice), by


def paths_round(cfg, reachable):
    """After each call: start or stop probes, apply the controller's choice, or choose here when it's gone."""
    p = cfg.get("paths") or {}
    run_probes(cfg)
    if not p.get("classes"):
        return
    base = json.dumps([p["classes"], p["marks"], cfg["tunnels"]], sort_keys=True)
    if base != STEER["base"]:
        steer_base(cfg)
        STEER["base"], STEER["choice"] = base, None
    now = time.time()
    STEER["unreachable_since"] = None if reachable else (STEER["unreachable_since"] or now)
    choice = dict(p.get("choice") or {})
    by = "controller"
    if not reachable and now - STEER["unreachable_since"] >= p.get("headless_after", 10):
        by = "edge, controller unreachable"          # headless: the same rules, on this edge's own probes
        choice = dict(STEER["choice"] or choice)
        numbers = measured(cfg)
        for name, c in p["classes"].items():
            d = str(c.get("probe_dscp", c.get("dscp", 0)))
            stats = {v["transport"]: policy.judged(v["dscp"].get(d)) for v in numbers.values()}
            new, why = policy.decide(c, choice.get(name), stats, STEER["memory"].setdefault(name, {}), now,
                                     p.get("metered", []))
            if why and new != choice.get(name):
                log(f"class {name}: {choice.get(name)} -> {new} ({why}), decided here")
            choice[name] = new
    if choice and (choice != STEER["choice"] or by != STEER["by"]):
        steer(cfg, choice, by)
    (RUN / "paths.json").write_text(json.dumps({"time": int(now), "by": STEER["by"], "choice": STEER["choice"],
                                                "tunnels": measured(cfg)}, indent=1))


def once(cfg_cache={}):
    state = RUN / "applied.json"
    applied = json.loads(state.read_text()) if state.exists() else {}
    try:
        call("/v1/report", {"public_key": public_key(), "version": applied.get("version"), "tunnels": handshakes(),
                            "paths": measured(cfg_cache["cfg"]) if "cfg" in cfg_cache else {}})
        cfg = call("/v1/config")
    except (urllib.error.URLError, OSError) as e:
        log(f"controller unreachable ({getattr(e, 'reason', e)}): keeping version {applied.get('version')}")
        if "cfg" in cfg_cache:
            paths_round(cfg_cache["cfg"], reachable=False)
        return 1
    fingerprint = hashlib.sha256(json.dumps({"key": public_key(),   # a new private key on this edge counts too (#1863)
                                         **{k: cfg[k] for k in ("tunnels", "segments", "frr")}},
                                            sort_keys=True).encode()).hexdigest()
    if fingerprint != applied.get("fingerprint"):
        log(f"applying version {cfg['version']}: {len(cfg['tunnels'])} tunnels")
        apply(cfg)
    if cfg["version"] != applied.get("version") or fingerprint != applied.get("fingerprint"):
        RUN.mkdir(exist_ok=True)   # a new version that changes nothing here is still the version this edge runs
        state.write_text(json.dumps({"version": cfg["version"], "fingerprint": fingerprint}))
    cfg_cache["cfg"] = cfg
    paths_round(cfg, reachable=True)
    return 0


def show_paths():
    f = RUN / "paths.json"
    if not f.exists():
        print("no measurements yet (the agent measures once the intent has classes)")
        return 0
    d = json.loads(f.read_text())
    print(f"measured {int(time.time() - d['time'])} s ago; classes chosen by the {d['by']}")
    print(f"{'tunnel':8} {'dscp':>4} {'probes':>6} {'loss %':>6} {'there/back':>10} "
          f"{'delay there':>11} {'back':>6} {'jitter there':>12} {'back':>6}")
    n = lambda v: "-" if v is None else f"{v:g}"
    for name, t in sorted(d["tunnels"].items()):
        for dscp, s in sorted(t["dscp"].items(), key=lambda x: -int(x[0])):
            print(f"{name:8} {dscp:>4} {s['probes']:>6} {n(s['loss']):>6} "
                  f"{str(s['lost_forward']) + '/' + str(s['lost_return']):>10} {n(s['delay_forward']):>11} "
                  f"{n(s['delay_return']):>6} {n(s['jitter_forward']):>12} {n(s['jitter_return']):>6}")
    for c, t in sorted((d.get("choice") or {}).items()):
        print(f"class {c}: via {t}")
    return 0


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "help"
    if cmd == "enroll":
        return enroll(argv[2])
    if cmd == "once":
        return once()
    if cmd == "start":
        if PIDFILE.exists() and Path(f"/proc/{PIDFILE.read_text().strip()}").exists():
            print("already running")
            return 0
        if os.fork():
            return 0
        os.setsid()
        RUN.mkdir(exist_ok=True)
        PIDFILE.write_text(str(os.getpid()))
        sys.stdout = sys.stderr = open(os.devnull, "w")
        while True:
            try:
                once()
            except Exception as e:        # keep running whatever one round did
                log(f"error: {e}")
            time.sleep(2)
    if cmd == "stop":
        if PIDFILE.exists():
            try:
                os.kill(int(PIDFILE.read_text()), signal.SIGTERM)
            except ProcessLookupError:
                pass
            PIDFILE.unlink()
        return 0
    if cmd == "paths":
        return show_paths()
    if cmd == "status":
        state = RUN / "applied.json"
        running = PIDFILE.exists() and Path(f"/proc/{PIDFILE.read_text().strip()}").exists()
        print(f"agent: {'running' if running else 'stopped'}; applied version: "
              f"{json.loads(state.read_text())['version'] if state.exists() else 'none'}")
        print("".join(LOG.read_text().splitlines(True)[-8:]) if LOG.exists() else "", end="")
        return 0
    print(__doc__)
    return 0 if cmd == "help" else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
EOF_FILE
chmod 755 /usr/local/bin/sdwan-agent
cp /etc/sdwan/lab-ca.pem /etc/sdwan/root.pem
sdwan-agent start >/dev/null 2>&1
true
