# ids: the branch's classifier, beside br1. br1 copies its LAN traffic to ids's eth1 (Task 1 of the sni lab);
# Suricata reads that copy and names the TLS server of each connection without decrypting anything. The
# sni-learn helper (installed, not started) turns Suricata's alerts into addresses for br1's sets.
ip addr add 10.1.9.2/30 dev eth1 2>/dev/null
ip link set eth1 up
sysctl -qw net.ipv4.ip_forward=0
mkdir -p /var/log/suricata /etc/suricata/rules
[ -f /etc/suricata/rules/steer.rules ] || : > /etc/suricata/rules/steer.rules
cat > /usr/local/bin/sni-learn <<'SCRIPT'
#!/usr/bin/env python3
"""sni-learn: turn Suricata's verdicts into steering on br1.

Follows Suricata's event log, /var/log/suricata/eve.json. For each alert whose rule carries
`metadata: steer <set>`, it sends "add <set> <server address>" to br1's sni-sets (UDP 10.1.9.1 port 7300),
and logs how long after the flow's first packet the verdict came.

  sni-learn start | stop | status
"""
import datetime, json, os, signal, socket, sys, time
EVE, LOG, PID, EDGE = "/var/log/suricata/eve.json", "/var/log/sni-learn.log", "/run/sni-learn.pid", ("10.1.9.1", 7300)


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def ts(s):
    return datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%f%z").timestamp()


def run():
    out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    while not os.path.exists(EVE):
        time.sleep(0.5)
    f = open(EVE)
    f.seek(0, 2)
    log("following " + EVE)
    while True:
        line = f.readline()
        if not line:
            time.sleep(0.1)
            continue
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        sets = (ev.get("alert", {}).get("metadata") or {}).get("steer") if ev.get("event_type") == "alert" else None
        if not sets:
            continue
        addr, sni = ev.get("dest_ip"), (ev.get("tls") or {}).get("sni", "?")
        for s in sets:
            out.sendto(f"add {s} {addr}".encode(), EDGE)
        try:
            late = f"{(ts(ev['timestamp']) - ts(ev['flow']['start'])) * 1000:.0f} ms after the flow's first packet"
        except (KeyError, ValueError):
            late = "?"
        log(f"{sni} {addr} -> {' '.join(sets)} (verdict {late}; sent {time.time() - ts(ev['timestamp']):.2f} s after it)")


def pid():
    try:
        p = int(open(PID).read())
        os.kill(p, 0)
        return p
    except (OSError, ValueError):
        return None


cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
if cmd == "start":
    if pid():
        print("sni-learn is already running")
        sys.exit(0)
    if os.fork() == 0:
        os.setsid()
        open(PID, "w").write(str(os.getpid()))
        sys.stdout = sys.stderr = open(os.devnull, "w")
        run()
    time.sleep(0.3)
    print("sni-learn started; log: " + LOG)
elif cmd == "stop":
    p = pid()
    if p:
        os.kill(p, signal.SIGTERM)
    print("sni-learn stopped")
else:
    print("running" if pid() else "not running")
    if os.path.exists(LOG):
        print("".join(open(LOG).readlines()[-8:]), end="")
SCRIPT
chmod 755 /usr/local/bin/sni-learn
# ---- in service: the rule from apps-steer-sni, Suricata on the copy, and sni-learn ----
cat > /etc/suricata/rules/steer.rules <<'RULES'
alert tls $HOME_NET any -> $EXTERNAL_NET 443 (msg:"steer: docs.example by server name"; tls.sni; content:"docs.example"; startswith; endswith; nocase; metadata:steer sni_v4; sid:1000101; rev:1;)
RULES
pgrep -x Suricata-Main >/dev/null || suricata -c /etc/suricata/suricata.yaml -S /etc/suricata/rules/steer.rules --af-packet=eth1 -k none -D >/dev/null 2>&1
sni-learn start >/dev/null
true
