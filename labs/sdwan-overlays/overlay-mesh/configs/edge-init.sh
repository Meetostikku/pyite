# An SD-WAN edge: its WireGuard key, the wg-tunnel helper, the controller's agent (not started), and the
# tunnels this series starts with. The keys and device secrets are fixed test values for this lab only.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/wireguard /etc/sdwan && chmod 700 /etc/wireguard /etc/sdwan
case "$(hostname)" in
  hq)   key=cEgqrM0ia13odGN9js/OfhRj1ygTd1Nx5L+HiXo1lE8= ; secret=hq-device-secret-7c41 ;;
  hub2) key=oNlwFDUNN8QFueSmqlFDw1O6drYBrPyrrFt3nslHnmI= ; secret=hub2-device-secret-0e9d ;;
  br1)  key=iG2cSGbn2aW1af5IKU17AVyvfHYmOOOZk8Tyo9k7728= ; secret=br1-device-secret-52af ;;
  br2)  key=gABofuOTLMmcqSvnHTKvHiUYGxf8mXOmvuQIK70+fWY= ; secret=br2-device-secret-b833 ;;
  br3)  key=+IVacODA44WV4KS8oHO9qhl3oF1eVadqDlqXbMZdnVY= ; secret=br3-device-secret-61d0 ;;
  *)    key= ; secret= ;;   # br4 is new: it makes its own key when it enrolls (wan-overlay-mesh-ztp)
esac
[ -n "$key" ] && (umask 077; echo "$key" > /etc/wireguard/private.key)
# what every agent knows: where the controller is and which certificate authority signs its certificate
printf '{"site": "%s", "controller": "https://ctl:8443", "ca_fingerprint": "8b05665ed33de4565878a5e1770309593eec18bbda9223c48e0b88216f7d48d9"}\n' \
  "$(hostname)" > /etc/sdwan/agent.json
# edges already in service hold their device secret and the CA's certificate; br4 gets both by enrolling
if [ -n "$secret" ]; then
  (umask 077; printf '{"secret": "%s"}\n' "$secret" > /etc/sdwan/device.json)
fi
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
cat > /usr/local/bin/sdwan-agent <<'EOF_FILE'
#!/usr/bin/env python3
"""sdwan-agent: the controller's helper on an edge. Every 5 seconds it calls the controller over HTTPS,
sends this edge's public key and what it runs, fetches the edge's configuration and applies it when it
changed. If the controller can't be reached, the edge keeps running what it last applied.

  sdwan-agent start          run in the background (log: /var/log/sdwan-agent.log)
  sdwan-agent stop
  sdwan-agent once           one call to the controller, applied now
  sdwan-agent enroll TOKEN   a new edge: trade a one-time token for this edge's own device secret
  sdwan-agent status         what this edge runs, and what the agent did last
"""
import hashlib, json, os, signal, ssl, subprocess, sys, time, urllib.error, urllib.request
from pathlib import Path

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
        if line.startswith("router bgp"):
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


def once():
    state = RUN / "applied.json"
    applied = json.loads(state.read_text()) if state.exists() else {}
    try:
        call("/v1/report", {"public_key": public_key(), "version": applied.get("version"), "tunnels": handshakes()})
        cfg = call("/v1/config")
    except (urllib.error.URLError, OSError) as e:
        log(f"controller unreachable ({getattr(e, 'reason', e)}): keeping version {applied.get('version')}")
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
            time.sleep(5)
    if cmd == "stop":
        if PIDFILE.exists():
            try:
                os.kill(int(PIDFILE.read_text()), signal.SIGTERM)
            except ProcessLookupError:
                pass
            PIDFILE.unlink()
        return 0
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
[ -n "$secret" ] && cp /etc/sdwan/lab-ca.pem /etc/sdwan/root.pem

# wg-tunnel: one WireGuard tunnel to one peer, the four commands you'd otherwise type for every tunnel
cat > /usr/local/bin/wg-tunnel <<'SCRIPT'
#!/bin/sh
# wg-tunnel NAME ADDRESS/31 LISTEN-PORT PEER-KEY [ENDPOINT] [KEEPALIVE]
#   NAME       the interface, e.g. wgi-hq: a tunnel over the Internet (i) or the private WAN (m) to hq
#   ADDRESS    this end's tunnel address, e.g. 10.202.0.5/31
#   LISTEN-PORT the UDP port this end listens on
#   PEER-KEY   the peer's public key
#   ENDPOINT   the peer's public address:port; leave it out (or give -) if the peer is behind NAT
#   KEEPALIVE  seconds between keepalives, for an end behind NAT; leave it out otherwise
[ $# -ge 4 ] || { sed -n '2,8p' "$0"; exit 2; }
ip link add "$1" type wireguard 2>/dev/null
ep=; [ -n "$5" ] && [ "$5" != - ] && ep="endpoint $5"
ka=; [ -n "$6" ] && ka="persistent-keepalive $6"
wg set "$1" listen-port "$3" private-key /etc/wireguard/private.key peer "$4" allowed-ips 0.0.0.0/0 $ep $ka
ip addr replace "$2" dev "$1"
ip link set "$1" up
SCRIPT
chmod 755 /usr/local/bin/wg-tunnel

# the tunnels the series starts with: hq is the hub, br1 is already joined to it, br2 and br3 are expected
HQ=cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc=
BR1=csRn5PEScfZw48Kbc088DSWb5KLSHMvoSOl1Op1iSws=
BR2=I1Bpwsa+hrBuJXSuB+4iFBQQov6XKWudyEwthGl+T20=
BR3=4rjA8gl3fyjDfppJ/pzET7HWUiEdEhyoUt3mzddFIWk=
case "$(hostname)" in
  hq)  wg-tunnel wgm-br1 10.201.0.2/31 51001 "$BR1" 172.16.1.2:51000
       wg-tunnel wgi-br1 10.202.0.2/31 52001 "$BR1" 203.0.113.2:52000
       wg-tunnel wgm-br2 10.201.0.4/31 51002 "$BR2" 172.16.2.2:51000
       wg-tunnel wgi-br2 10.202.0.4/31 52002 "$BR2" 203.0.113.6:52000
       wg-tunnel wgi-br3 10.202.0.6/31 52003 "$BR3" ;;
  br1) wg-tunnel wgm-hq 10.201.0.3/31 51000 "$HQ" 172.16.0.2:51001
       wg-tunnel wgi-hq 10.202.0.3/31 52000 "$HQ" 198.51.100.2:52001 ;;
esac
true
