# resolver: the office's recursive resolver (Unbound). Every office host points here. It recurses to
# the internet through fw1. In this lab it also logs every query, so you can spot a tunnel in its log,
# and later an RPZ (Response Policy Zone) blocks the attacker's domain.
set -e
ip addr add 192.168.50.2/24 dev eth1
ip route del default 2>/dev/null || true
ip route add default via 192.168.50.1
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null || true
mkdir -p /etc/unbound /var/log

cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 192.168.50.2
  interface: 127.0.0.1
  do-ip6: no
  access-control: 192.168.50.0/24 allow
  access-control: 127.0.0.0/8 allow
  username: ""
  chroot: ""
  directory: "/etc/unbound"
  pidfile: "/run/unbound.pid"
  # this lab has no real internet: these two zones stand in for the internet's authoritative servers
  do-not-query-localhost: no
  harden-glue: no
  qname-minimisation: no
  # log every query (name, type, client), so a tunnel's flood of odd names is visible
  log-queries: yes
  verbosity: 1
  use-syslog: no
  logfile: "/var/log/unbound.log"
  # short caches, so the lab reacts quickly
  cache-max-ttl: 60
  cache-max-negative-ttl: 10
  # RPZ is added by the Part 4 solution via /etc/unbound/unbound.conf.d/

include: "/etc/unbound/unbound.conf.d/*.conf"

# where to find each zone (a stub is what a real delegation would hand back)
stub-zone:
  name: "attacker.example"
  stub-addr: 203.0.113.10
stub-zone:
  # t.attacker.example is delegated to the attacker's tunnel server (iodined on its own address)
  name: "t.attacker.example"
  stub-addr: 203.0.113.11
stub-zone:
  name: "pyite.lab"
  stub-addr: 198.51.100.10
CONF
mkdir -p /etc/unbound/unbound.conf.d
: > /var/log/unbound.log
# dns-tunnel-scan (ours): score the query log for tunnel signs (installed, not run)
cat > /usr/local/bin/dns-tunnel-scan <<'DET'
#!/usr/bin/env python3
"""dns-tunnel-scan (ours, not part of Unbound): score each domain in the resolver's query log for the
signs of a DNS tunnel. It reads /var/log/unbound.log, groups queries by their registrable domain, and
for each prints how many queries and unique names it saw, the average length and randomness (Shannon
entropy, bits per character) of the leftmost label, how many used TXT or NULL, and which office hosts
asked. A domain with many unique, long, high-entropy names is almost certainly a tunnel, not browsing.

These are the signs MITRE ATT&CK lists for T1071.004 (Application Layer Protocol: DNS). Usage:
  dns-tunnel-scan           score every domain
  dns-tunnel-scan --json    one JSON object per domain
"""
import collections, json, math, re, sys

LOG = "/var/log/unbound.log"
# the office's own hosts, so the report can name them (a real console knows its inventory)
HOSTS = {"192.168.50.10": "ws1", "192.168.50.2": "resolver"}
# info: <client> <qname>. <type> <class>
LINE = re.compile(r"info:\s+(\d+\.\d+\.\d+\.\d+)\s+(\S+?)\.?\s+([A-Z0-9]+)\s+IN\b")


def entropy(s):
    if not s:
        return 0.0
    n = len(s)
    return -sum((c / n) * math.log2(c / n) for c in collections.Counter(s).values())


def registrable(name):            # last two labels: attacker.example, pyite.lab
    labels = name.rstrip(".").split(".")
    return ".".join(labels[-2:]) if len(labels) >= 2 else name


def main(as_json):
    doms = collections.defaultdict(lambda: {
        "q": 0, "names": set(), "leftlens": [], "ents": [], "txtnull": 0,
        "clients": collections.Counter(), "parents": collections.Counter()})
    try:
        fh = open(LOG, errors="replace")
    except OSError:
        print("no query log yet; run the resolver and some lookups first")
        return
    for line in fh:
        m = LINE.search(line)
        if not m:
            continue
        client, qname, qtype = m.group(1), m.group(2).lower(), m.group(3)
        reg = registrable(qname)
        d = doms[reg]
        # the data a tunnel carries is in the labels above the registrable domain; score the longest
        labels = qname.split(".")
        upper = labels[:-2] if len(labels) > 2 else labels
        big = max(upper, key=len) if upper else ""
        d["q"] += 1
        d["names"].add(qname)
        d["leftlens"].append(len(big))
        d["ents"].append(entropy(big))
        if qtype in ("TXT", "NULL"):
            d["txtnull"] += 1
        d["clients"][HOSTS.get(client, client)] += 1
        d["parents"][".".join(qname.split(".")[-3:])] += 1

    rows = []
    for dom, d in doms.items():
        uniq = len(d["names"])
        avglen = sum(d["leftlens"]) / len(d["leftlens"])
        avgent = sum(d["ents"]) / len(d["ents"])
        txtpct = 100 * d["txtnull"] / d["q"]
        # a tunnel: many unique names, long and random leftmost labels
        suspect = uniq >= 20 and avglen >= 20 and avgent >= 3.0
        parent = d["parents"].most_common(1)[0][0]
        clients = ", ".join(n for n, _ in d["clients"].most_common())
        rows.append((suspect, dom, uniq, d["q"], avglen, avgent, txtpct, parent, clients))

    rows.sort(key=lambda r: (not r[0], -r[2]))
    if as_json:
        for s, dom, uniq, q, al, ae, tp, parent, cl in rows:
            print(json.dumps({"domain": dom, "suspect": s, "queries": q, "unique": uniq,
                              "avg_label_len": round(al, 1), "avg_entropy": round(ae, 2),
                              "pct_txt_null": round(tp, 1), "tunnel_domain": parent, "clients": cl}))
        return
    print(f"{'domain':20} {'q':>5} {'uniq':>5} {'len':>5} {'ent':>5} {'TXT%':>5}  hosts")
    for s, dom, uniq, q, al, ae, tp, parent, cl in rows:
        flag = "SUSPECT" if s else "ok"
        print(f"{dom:20} {q:>5} {uniq:>5} {al:>5.0f} {ae:>5.1f} {tp:>5.0f}  {cl:<22} {flag}")
        if s:
            print(f"    -> DNS tunnel: {parent} used by {cl}")


if __name__ == "__main__":
    main("--json" in sys.argv[1:])
DET
chmod 755 /usr/local/bin/dns-tunnel-scan
unbound -c /etc/unbound/unbound.conf
echo resolver ready
