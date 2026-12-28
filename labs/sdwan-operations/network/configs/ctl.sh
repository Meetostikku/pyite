# ctl: the SD-WAN controller, hosted on the Internet like most products' controllers. It runs sdwan-ctl
# with a certificate from the lab's own certificate authority (the CA's key is a test value for this lab only).
ip addr add 198.51.100.10/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 198.51.100.9
mkdir -p /etc/sdwan /var/lib/sdwan
cat > /etc/sdwan/intent.yaml <<'EOF_FILE'
# sdwan-ctl's intent for the whole company: what the network should be. sdwan-ctl turns it into every edge's
# configuration. Edit it, look at the result with `sdwan-ctl render <site>`, then `sdwan-ctl publish`.
topology: regional     # hub-spoke | full-mesh | regional (a mesh inside each region, hubs joining regions)
bgp:
  # every tunnel's BGP session: keepalive and hold time in seconds, and whether BFD (RFC 5880) runs on it
  timers: [3, 9]
  bfd: false
transports:
  # the underlay services: letter in tunnel names, number in tunnel addresses, ports and table numbers.
  # backup: carries traffic only when nothing better is left (BGP local preference 50 on what it learns).
  mpls: {letter: m, number: 1, type: private}
  inet: {letter: i, number: 2, type: public}
  lte:  {letter: l, number: 3, type: public, backup: true}
sites:
  # index: the site's number in tunnel addresses and ports. as: its BGP AS number.
  # wan: its address on each transport; nat means behind NAT, so no one can open a tunnel to it.
  hq:
    {index: 0, as: 65100, role: hub, region: a, router_id: 10.0.0.1, lan: 10.0.0.0/24,
     wan: {mpls: 172.16.0.2, inet: 198.51.100.2, lte: 192.0.2.2}}
  hub2:
    {index: 20, as: 65200, role: hub, region: b, router_id: 10.20.0.1,
     wan: {mpls: 172.16.20.2, inet: 198.51.100.6, lte: 192.0.2.6}}
  br1:
    {index: 1, as: 65101, region: a, router_id: 10.1.0.1, lan: 10.1.0.0/24,
     wan: {mpls: 172.16.1.2, inet: 203.0.113.2}}
  br2:
    {index: 2, as: 65102, region: a, router_id: 10.2.0.1, lan: 10.2.0.0/24,
     wan: {mpls: 172.16.2.2, inet: 203.0.113.6, lte: 192.0.2.10}}
  br3:
    {index: 3, as: 65103, region: b, router_id: 10.3.0.1, lan: 10.3.0.0/24,
     wan: {inet: nat}}
  br4:
    {index: 4, as: 65104, region: b, router_id: 10.4.0.1, lan: 10.4.0.0/24,
     wan: {mpls: 172.16.4.2, inet: 203.0.113.14, lte: 192.0.2.14}}
segments:
  guest:
    topology: hub-spoke
    transports: [inet]
    sites: [hq, br1, br2]
    lan_if: {br1: eth4, br2: eth4}
    lans: {br1: 10.101.0.0/24, br2: 10.102.0.0/24}
policies:
  # application classes, first match wins: what a flow looks like (nftables words), and the transport it
  # prefers. A flow no class matches takes BGP's routes over every transport.
  voice:  {match: udp dport 4000-4999, transport: mpls}
  backup: {match: tcp dport 5201, transport: inet}
breakout:
  # the SaaS app's addresses leave each listed site straight out of its broadband, with source NAT
  transport: inet
  sites: [hq, br1, br2, br4]
  destinations: [198.51.100.12/30]
EOF_FILE
cat > /etc/sdwan/root.pem <<'EOF_FILE'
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
(umask 077; cat > /etc/sdwan/ca.key <<'EOF_FILE'
-----BEGIN EC PRIVATE KEY-----
MHcCAQEEILiprGF5p5Lfy8qVDOyLtvXUnpBbzASa72siKGJfw3SpoAoGCCqGSM49
AwEHoUQDQgAE8bOeajv/ipdTcBbk1uVg4Q+wa5qyONfRu1zcWG3pueM6z7wI9h5K
hkUgStUmGGpfwRFEMXzX2UvQIUoeHmHs7Q==
-----END EC PRIVATE KEY-----
EOF_FILE
)
cat > /usr/local/bin/sdwan-ctl <<'EOF_FILE'
#!/usr/bin/env python3
"""sdwan-ctl: the lab's SD-WAN controller, small enough to read in one sitting.

It does a controller's jobs and nothing else:
  1. keeps the intent: what the overlay should be (/etc/sdwan/intent.yaml), and the copy you published;
  2. turns the intent into each edge's configuration: which tunnels, which addresses, which BGP sessions;
  3. hands out keys: every edge makes its own WireGuard key and sends only the public half here;
  4. lets new edges in (zero-touch provisioning) with one-time tokens;
  5. hands every edge the company's policy: which transport each application class prefers, which
     destinations leave locally (breakout), and the edge's own firewall on its underlay ports.
Edges pull their configuration over HTTPS (they dial out, so an edge behind NAT works too).

  sdwan-ctl render SITE      print the configuration SITE would get from the intent file now (--json: as sent)
  sdwan-ctl publish [SITE…]  make the intent file the version every edge fetches, or only the SITEs listed
                             (a staged rollout: the other sites keep the version they have)
  sdwan-ctl rollback [SITE…] send every site, or the SITEs listed, back to the version it had before
  sdwan-ctl status           every site: its key, the version it runs, when it last called in
  sdwan-ctl wait [SECONDS]   wait until every site runs the version assigned to it (default 60 s)
  sdwan-ctl keys             every site's registered public key, and key changes held for a person to accept
  sdwan-ctl accept-key SITE  accept the key change held for SITE (check it on the edge first: wg show)
  sdwan-ctl token SITE       a one-time enrollment token for a new edge (--token TEXT to choose it)
  sdwan-ctl log              what the controller did and refused
  sdwan-ctl serve            the HTTPS service the edges talk to (ctl starts it at boot)
"""
import hashlib, ipaddress, json, os, secrets, ssl, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import yaml   # PyYAML, part of the lab's host image

INTENT = Path("/etc/sdwan/intent.yaml")
STATE = Path("/var/lib/sdwan")   # versions/N.yaml, version, assigned.json, keys.json, held.json, devices.json, tokens.json, seen.json
LOG = Path("/var/log/sdwan-ctl.log")
CERT, KEY, ROOT = Path("/etc/sdwan/ctl.crt"), Path("/etc/sdwan/ctl.key"), Path("/etc/sdwan/root.pem")
# the transports, when the intent doesn't list its own: name -> letter in interface names, number in addresses
DEFAULT_TRANSPORTS = {"mpls": {"letter": "m", "number": 1}, "inet": {"letter": "i", "number": 2}}


def log(msg):
    line = time.strftime("%H:%M:%S ") + msg
    with LOG.open("a") as f:
        f.write(line + "\n")
    return line


def load(name, default):
    p = STATE / name
    return json.loads(p.read_text()) if p.exists() else default


STATE_LOCK = threading.Lock()   # the service answers edges in parallel threads: one at a time touches the state


def save(name, data):
    STATE.mkdir(parents=True, exist_ok=True)
    tmp = STATE / f"{name}.{os.getpid()}.{threading.get_ident()}.tmp"   # one temp file per writer
    tmp.write_text(json.dumps(data, indent=1, sort_keys=True))
    tmp.replace(STATE / name)


# ---- 1. the intent: which sites, which links, which topology --------------------------------------------

def read_intent(path):
    intent = yaml.safe_load(Path(path).read_text())
    intent.setdefault("segments", {})
    intent.setdefault("transports", DEFAULT_TRANSPORTS)
    intent.setdefault("policies", {})
    intent.setdefault("bgp", {})
    for name, site in intent["sites"].items():
        site.setdefault("role", "branch")
        site.setdefault("region", "a")
        site.setdefault("wan", {})
    return intent


def wanted_pairs(intent, topology, members):
    """Which pairs of sites get a tunnel, for one topology:
    hub-spoke: each branch to the hubs of its region; full-mesh: every site to every site;
    regional: every site to every site in its own region, and the hubs of different regions to each other."""
    sites = intent["sites"]
    names = [n for n in sites if n in members]
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            sa, sb = sites[a], sites[b]
            hubs = sa["role"] == "hub" and sb["role"] == "hub"
            same_region = sa["region"] == sb["region"]
            if topology == "full-mesh":
                yield a, b
            elif topology == "hub-spoke" and (hubs or (same_region and "hub" in (sa["role"], sb["role"]))):
                yield a, b
            elif topology == "regional" and (same_region or hubs):
                yield a, b


# ---- 2. one tunnel's numbers, from the two sites' index numbers ---------------------------------------

def tunnel(intent, site, peer, transport, segment, seg_no):
    """This end of the tunnel between site and peer: interface name, address, ports. The lower index gets
    the even address of the /31: 10.2<seg><transport>.<lower index>.<2 x higher index>."""
    tr = intent["transports"][transport]
    letter, t = tr["letter"], tr["number"]
    me, other = intent["sites"][site]["index"], intent["sites"][peer]["index"]
    lo, hi = min(me, other), max(me, other)
    net = ipaddress.ip_address(f"10.2{seg_no}{t}.{lo}.{2 * hi}")
    mine, theirs = (net, net + 1) if me == lo else (net + 1, net)
    prefix = "wg" if seg_no == 0 else segment[:2]
    return {
        "name": f"{prefix}{letter}-{peer}",
        "segment": segment,
        "peer": peer,
        "transport": transport,
        "address": f"{mine}/31",
        "peer_address": str(theirs),
        "listen_port": 50000 + (seg_no * 10 + t) * 1000 + other,
        "peer_port": 50000 + (seg_no * 10 + t) * 1000 + me,
    }


def render(intent, site, keys, version):
    """Everything one edge needs, as one JSON document."""
    me = intent["sites"][site]
    segments = [("default", 0, {"topology": intent["topology"], "transports": list(intent["transports"]),
                                "lans": {n: s.get("lan") for n, s in intent["sites"].items() if s.get("lan")}})]
    for no, (name, seg) in enumerate(intent["segments"].items(), start=1):
        segments.append((name, no, seg))
    out = {"site": site, "version": version, "lan": me.get("lan"), "tunnels": [], "segments": [], "frr": "", "waiting": [],
           "policy": policy(intent), "firewall": {"breakout": breakout(intent, site)}}
    for name, no, seg in segments:
        members = set(intent["sites"]) if no == 0 else set(seg["sites"])
        if site not in members:
            continue
        if no:
            out["segments"].append({"name": name, "table": 100 + no, "lan_if": seg.get("lan_if", {}).get(site)})
        bgp = []
        for a, b in wanted_pairs(intent, seg.get("topology", intent["topology"]), members):
            if site not in (a, b):
                continue
            peer = b if site == a else a
            them = intent["sites"][peer]
            for transport in seg.get("transports", list(intent["transports"])):
                if transport not in me["wan"] or transport not in them["wan"]:
                    continue                           # one of them isn't on this transport
                if me["wan"][transport] == "nat" and them["wan"][transport] == "nat":
                    out["waiting"].append(f"{peer} via {transport}: both ends behind NAT, no tunnel")
                    continue                           # neither can reach the other
                if peer not in keys:
                    out["waiting"].append(f"{peer} via {transport}: no public key yet")
                    continue
                t = tunnel(intent, site, peer, transport, name, no)
                t["peer_key"] = keys[peer]
                theirs = them["wan"][transport]
                t["endpoint"] = None if theirs == "nat" else f"{theirs}:{t['peer_port']}"
                t["keepalive"] = 25 if me["wan"][transport] == "nat" else None
                out["tunnels"].append(t)
                backup = intent["transports"][transport].get("backup", False)
                bgp.append((t["peer_address"], them["as"], f"{peer} via {transport}", backup))
        out["frr"] += bgp_config(me, name if no else None, bgp, seg["lans"].get(site) if no else me.get("lan"),
                                 intent.get("bgp") or {})
    if "BACKUP-IN" in out["frr"]:
        out["frr"] += ("route-map BACKUP-IN permit 10\n"
                       " description routes over a backup transport: used only when nothing better is left\n"
                       " set local-preference 50\nexit\n!\n")
    return out


def policy(intent):
    """The application classes, in order: what each matches (nftables words) and the transport it prefers.
    Class n gets mark n; the edge sends marked packets to the table of the class's transport, which holds
    only the routes BGP learned over that transport. With no such route, the packet takes the normal route."""
    classes = []
    for n, (name, c) in enumerate(intent["policies"].items(), start=1):
        tr = intent["transports"][c["transport"]]
        classes.append({"name": name, "mark": n, "match": c["match"], "transport": c["transport"],
                        "letter": tr["letter"], "table": 200 + tr["number"]})
    return {"classes": classes,
            "transports": {n: {"letter": t["letter"], "table": 200 + t["number"]} for n, t in intent["transports"].items()}}


def breakout(intent, site):
    """Destinations this site sends straight out of one of its own transports, with source NAT (local breakout)."""
    b = intent.get("breakout") or {}
    if site not in b.get("sites", []):
        return None
    return {"transport": b["transport"], "destinations": b["destinations"]}


def bgp_config(me, vrf, neighbors, lan, opts):
    """FRR configuration for one segment: eBGP over every tunnel, the site's LAN announced."""
    keepalive, hold = (opts.get("timers") or [3, 9])   # hold: a dead tunnel is noticed within this many seconds
    lines = [f"router bgp {me['as']}" + (f" vrf {vrf}" if vrf else ""),
             f" bgp router-id {me['router_id']}",
             " no bgp ebgp-requires-policy"]
    for addr, asn, why, backup in neighbors:
        lines += [f" neighbor {addr} remote-as {asn}",
                  f" neighbor {addr} description {why}",
                  f" neighbor {addr} timers {keepalive} {hold}",
                  f" neighbor {addr} timers connect 5"]
        if opts.get("bfd"):                            # BFD's own hellos: FRR's default, 300 ms x 3
            lines += [f" neighbor {addr} bfd"]
    lines += [" address-family ipv4 unicast"]
    if lan:
        lines += [f"  network {lan}"]
    for addr, asn, why, backup in neighbors:
        if backup:
            lines += [f"  neighbor {addr} route-map BACKUP-IN in"]
    lines += ["  maximum-paths 4", " exit-address-family", "!"]
    return "\n".join(lines) + "\n"


# ---- 3 and 4. the service the edges call: keys, configuration, enrollment ------------------------------

def published():
    """The latest version: its intent and number."""
    v = int((STATE / "version").read_text()) if (STATE / "version").exists() else 0
    return (version_intent(v), v) if v else (None, 0)


def version_intent(v):
    return yaml.safe_load((STATE / "versions" / f"{v}.yaml").read_text())


def assigned_version(site, latest):
    """The version a site is to run: the last one published to it (assigned.json keeps each site's history)."""
    hist = load("assigned.json", {}).get(site)
    return hist[-1] if hist else latest


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


class Api(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def site(self):
        """The edge calling: 'Authorization: Bearer <site>:<secret>', checked against devices.json."""
        site, _, secret = self.headers.get("Authorization", "").removeprefix("Bearer ").partition(":")
        if site and load("devices.json", {}).get(site) == digest(secret):
            return site
        log(f"refused {self.path} from {self.client_address[0]}: bad device secret for '{site}'")
        self.reply(401, {"error": "unknown device"})
        return None

    def do_GET(self):
        with STATE_LOCK:
            self.get()

    def do_POST(self):
        with STATE_LOCK:
            self.post()

    def get(self):
        if self.path == "/v1/root":                    # the CA certificate, for an edge to compare with its fingerprint
            return self.reply(200, {"root": ROOT.read_text()})
        if self.path == "/v1/config":
            site = self.site()
            if not site:
                return
            latest = published()[1]
            if not latest:
                return self.reply(404, {"error": "nothing published yet"})
            version = assigned_version(site, latest)
            intent = version_intent(version)
            if site not in intent["sites"]:
                return self.reply(404, {"error": f"{site} is not in the published intent"})
            seen = load("seen.json", {})
            seen.setdefault(site, {})["seen"] = int(time.time())
            save("seen.json", seen)
            return self.reply(200, render(intent, site, load("keys.json", {}), version))
        self.reply(404, {"error": "no such path"})

    def post(self):
        if self.path == "/v1/enroll":                  # a new edge: one-time token in, device secret out
            req = self.body()
            tokens = load("tokens.json", {})
            t = tokens.get(digest(req.get("token", "")))
            if not t or t["site"] != req.get("site"):
                log(f"refused enrollment of '{req.get('site')}' from {self.client_address[0]}: unknown token")
                return self.reply(403, {"error": "unknown token"})
            if t["used"]:
                log(f"refused enrollment of '{req.get('site')}' from {self.client_address[0]}: "
                    f"token already used at {time.strftime('%H:%M:%S', time.localtime(t['used']))}")
                return self.reply(403, {"error": "token already used"})
            if time.time() > t["expires"]:
                log(f"refused enrollment of '{req.get('site')}': token expired")
                return self.reply(403, {"error": "token expired"})
            t["used"] = int(time.time())
            save("tokens.json", tokens)
            secret = secrets.token_hex(16)
            devices = load("devices.json", {})
            devices[t["site"]] = digest(secret)
            save("devices.json", devices)
            log(f"enrolled {t['site']} from {self.client_address[0]}")
            return self.reply(200, {"secret": secret})
        if self.path == "/v1/report":                  # an edge's public key and the version it runs
            site = self.site()
            if not site:
                return
            req = self.body()
            keys, held = load("keys.json", {}), load("held.json", {})
            new = req.get("public_key")
            if new and site not in keys:               # an edge's first key: it enrolled with a one-time token
                keys[site] = new
                save("keys.json", keys)
                log(f"{site}: new public key {new[:12]}…")
            elif new and keys[site] != new and held.get(site) != new:
                held[site] = new                       # a changed key waits for a person: see `sdwan-ctl keys`
                save("held.json", held)
                log(f"{site}: reported public key {new[:12]}…, not its registered {keys[site][:12]}…: "
                    f"held until someone runs sdwan-ctl accept-key {site}")
            seen = load("seen.json", {})
            seen[site] = {"seen": int(time.time()), "version": req.get("version"), "tunnels": req.get("tunnels", {})}
            save("seen.json", seen)
            return self.reply(200, {"ok": True})
        self.reply(404, {"error": "no such path"})

    def log_message(self, fmt, *args):         # keep HTTP request lines out of the decision log
        pass


def serve():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(CERT, KEY)
    httpd = ThreadingHTTPServer(("0.0.0.0", 8443), Api)
    httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)
    log("serving on https://ctl:8443")
    httpd.serve_forever()


# ---- the commands you type -----------------------------------------------------------------------------

def main(argv):
    cmd = argv[1] if len(argv) > 1 else "help"
    if cmd == "serve":
        return serve()
    if cmd == "render":
        intent = read_intent(INTENT)
        out = render(intent, argv[2], load("keys.json", {}), "(not published)")
        if "--json" in argv:                       # exactly what the edge would download
            print(json.dumps(out, indent=1))
            return 0
        print(f"{argv[2]}: {len(out['tunnels'])} tunnels")
        print(f"  {'interface':9} {'segment':8} {'address':15} {'port':>5}  {'peer':5} endpoint")
        for t in out["tunnels"]:
            ka = f"  (keepalive {t['keepalive']} s)" if t["keepalive"] else ""
            print(f"  {t['name']:9} {t['segment']:8} {t['address']:15} {t['listen_port']:>5}  {t['peer']:5} "
                  f"{t['endpoint'] or '- (behind NAT: waits for the peer to call)'}{ka}")
        for s in out["segments"]:
            print(f"  segment {s['name']}: VRF table {s['table']}, LAN port {s['lan_if']}")
        for w in out["waiting"]:
            print(f"  not built: {w}")
        for c in out["policy"]["classes"]:
            print(f"  class {c['name']} (mark {c['mark']}): {c['match']} -> prefers {c['transport']} "
                  f"(table {c['table']})")
        b = out["firewall"]["breakout"]
        print(f"  breakout: {', '.join(b['destinations'])} straight out of {b['transport']}, with source NAT"
              if b else "  breakout: none (Internet-bound traffic isn't sent out locally)")
        print("  firewall: on the underlay ports, only this edge's tunnels, pings and replies come in")
        print(out["frr"], end="")
        return 0
    if cmd == "publish":
        intent = read_intent(INTENT)
        last_intent, last = published()
        sites = argv[2:] or list(intent["sites"])
        unknown = [s for s in sites if s not in intent["sites"]]
        if unknown:
            print(f"not in the intent: {' '.join(unknown)}")
            return 1
        with STATE_LOCK:
            if intent == last_intent:                  # nothing changed since the latest version: send that one
                version, what = last, "unchanged intent"
            else:
                version = last + 1
                (STATE / "versions").mkdir(parents=True, exist_ok=True)
                (STATE / "versions" / f"{version}.yaml").write_text(yaml.safe_dump(intent, sort_keys=False))
                (STATE / "version").write_text(str(version))
                what = (f"topology {intent['topology']}, {len(intent['sites'])} sites, "
                        f"segments {['default'] + list(intent['segments'])}")
            assigned = load("assigned.json", {})
            for s in sites:
                hist = assigned.setdefault(s, [])
                if not hist or hist[-1] != version:
                    hist.append(version)
            save("assigned.json", assigned)
        rest = sorted(set(intent["sites"]) - set(sites))
        print(log(f"published version {version} ({what}) to {' '.join(sites) if rest else 'every site'}"
                  + (f"; {' '.join(rest)} keep the version they have" if rest else "")))
        return 0
    if cmd == "rollback":
        latest = published()[1]
        with STATE_LOCK:
            assigned = load("assigned.json", {})
            sites = argv[2:] or sorted(assigned)
            for s in sites:
                hist = assigned.get(s, [])
                if len(hist) < 2:
                    print(f"{s}: no earlier version to go back to")
                    continue
                was = hist.pop()
                print(log(f"{s}: rolled back from version {was} to version {hist[-1]}"))
            save("assigned.json", assigned)
        print("intent.yaml is unchanged: the next publish sends what it says now (sdwan-ctl render shows it)")
        return 0
    if cmd == "wait":
        secs = int(argv[2]) if len(argv) > 2 else 60
        deadline = time.time() + secs
        while True:
            intent, latest = published()
            seen = load("seen.json", {})
            behind = []
            for s in sorted(intent["sites"] if intent else []):
                want, st = assigned_version(s, latest), seen.get(s, {})
                if st.get("version") != want or time.time() - st.get("seen", 0) > 15:
                    behind.append(f"{s} runs {st.get('version', '-')}, assigned {want}")
            if not behind:
                print("every site runs the version assigned to it")
                return 0
            if time.time() >= deadline:
                print("not yet: " + "; ".join(behind))
                return 1
            time.sleep(1)
    if cmd == "status":
        intent, version = published()
        print(f"published version: {version}")
        keys, seen = load("keys.json", {}), load("seen.json", {})
        sites = set(intent["sites"] if intent else []) | set(keys) | set(seen)
        print(f"{'site':6} {'key':14} {'runs':>5} {'last call':>10}  tunnels with a handshake in the last 3 minutes")
        for s in sorted(sites):
            st = seen.get(s, {})
            ago = f"{int(time.time() - st['seen'])} s ago" if "seen" in st else "never"
            up = sorted(n for n, age in st.get("tunnels", {}).items() if age is not None and age < 180)
            print(f"{s:6} {keys.get(s, '-')[:12]:14} {str(st.get('version', '-')):>5} {ago:>10}  {' '.join(up)}")
        by_version = {}
        for s in sorted(intent["sites"] if intent else []):
            by_version.setdefault(assigned_version(s, version), []).append(s)
        if len(by_version) > 1:                        # a staged rollout: not every site is to run the latest
            print("staged: " + "; ".join(f"version {v} to {' '.join(ss)}" for v, ss in sorted(by_version.items())))
        held = load("held.json", {})
        if held:
            print(f"key changes held: {' '.join(sorted(held))} (sdwan-ctl keys)")
        return 0
    if cmd == "keys":
        keys, held = load("keys.json", {}), load("held.json", {})
        print(f"{'site':6} {'registered public key':46} held change")
        for s in sorted(set(keys) | set(held)):
            print(f"{s:6} {keys.get(s, '-'):46} {held.get(s, '-')}")
        return 0
    if cmd == "accept-key":
        site = argv[2]
        keys, held = load("keys.json", {}), load("held.json", {})
        if site not in held:
            print(f"no key change held for {site}")
            return 1
        keys[site] = held.pop(site)
        save("keys.json", keys)
        save("held.json", held)
        print(log(f"{site}: key change accepted, new public key {keys[site][:12]}…; its peers get it on their next call"))
        return 0
    if cmd == "token":
        site = argv[2]
        token = argv[4] if len(argv) > 4 and argv[3] == "--token" else secrets.token_urlsafe(12)
        tokens = load("tokens.json", {})
        if digest(token) not in tokens:            # a token, once issued, is never reset
            tokens[digest(token)] = {"site": site, "expires": int(time.time()) + 3600, "used": 0}
            save("tokens.json", tokens)
            log(f"token issued for {site}, valid for one enrollment within an hour")
        print(token)
        return 0
    if cmd == "log":
        print(LOG.read_text() if LOG.exists() else "", end="")
        return 0
    print(__doc__)
    return 0 if cmd == "help" else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
EOF_FILE
chmod 755 /usr/local/bin/sdwan-ctl
# the controller's own certificate, valid for 30 days, for the names the edges use
step certificate create ctl /etc/sdwan/ctl.crt /etc/sdwan/ctl.key --profile leaf \
  --ca /etc/sdwan/root.pem --ca-key /etc/sdwan/ca.key --san ctl --san 198.51.100.10 \
  --not-after 720h --no-password --insecure --force >/dev/null 2>&1
# the edges already in service: a hash of each device secret (the secret itself stays on the edge)
python3 - <<'PY'
import hashlib, json
secrets = {"hq": "hq-device-secret-7c41", "hub2": "hub2-device-secret-0e9d", "br1": "br1-device-secret-52af",
           "br2": "br2-device-secret-b833", "br3": "br3-device-secret-61d0", "br4": "br4-device-secret-9a3e"}
json.dump({s: hashlib.sha256(v.encode()).hexdigest() for s, v in secrets.items()},
          open("/var/lib/sdwan/devices.json", "w"), indent=1)
# and their public keys, registered when they were installed
keys = {"hq": "cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc=", "hub2": "qw8Gwx2lnCOFZ9k3DZh3gngFcdUk/V8+6mm9dpKdVEo=",
        "br1": "csRn5PEScfZw48Kbc088DSWb5KLSHMvoSOl1Op1iSws=", "br2": "I1Bpwsa+hrBuJXSuB+4iFBQQov6XKWudyEwthGl+T20=",
        "br3": "4rjA8gl3fyjDfppJ/pzET7HWUiEdEhyoUt3mzddFIWk=",
        "br4": "TLN2uXCMBkFvADJ3n/cQ7SE9op69aCvjBEgLz1y9p1k="}
json.dump(keys, open("/var/lib/sdwan/keys.json", "w"), indent=1)
PY
setsid sdwan-ctl serve </dev/null >/dev/null 2>&1 &
# the company's intent, published: every edge fetches its part of it
sleep 1
sdwan-ctl publish >/dev/null
