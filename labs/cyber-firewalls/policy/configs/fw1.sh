# fw1: the company's only firewall. Six ports, one per zone. At the start it routes everything and
# filters nothing: the policy is the series' work.
#   eth1 outside 203.0.113.2/24  2001:db8:1::2/64   (inet, the internet router)
#   eth2 DMZ     192.168.2.1/24  2001:db8:2::1/64   web
#   eth3 staff   192.168.3.1/24  2001:db8:3::1/64   staff1
#   eth4 guest   192.168.4.1/24  2001:db8:4::1/64   guest1
#   eth5 servers 192.168.5.1/24  2001:db8:5::1/64   app1
#   eth6 mgmt    192.168.6.1/24  2001:db8:6::1/64   log1
pkill lldpd 2>/dev/null
ip link set eth1 mtu 1500
ip addr add 203.0.113.2/24 dev eth1
ip -6 addr add 2001:db8:1::2/64 dev eth1 nodad
for n in 2 3 4 5 6; do
  ip link set eth$n mtu 1500
  ip addr add 192.168.$n.1/24 dev eth$n
  ip -6 addr add 2001:db8:$n::1/64 dev eth$n nodad
done
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
ip route add default via 203.0.113.1
ip -6 route add default via 2001:db8:1::1

# Log shipping (as in security-detection-central-logging): whatever the rule set logs to netfilter log
# group 1 is written, one line per packet, to /var/log/fw1/nflog.log; rsyslog reads that file and sends
# each line to log1 over TCP 514.
mkdir -p /var/log/fw1 /var/spool/rsyslog /etc/rsyslog.d
cat > /etc/rsyslog.d/ship.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imfile" statefile.directory="/var/spool/rsyslog")
ruleset(name="to-log1") {
  action(type="omfwd" target="192.168.6.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
}
input(type="imfile" File="/var/log/fw1/nflog.log" Tag="fw1-nflog" Facility="local4" Severity="notice" ruleset="to-log1")
CONF
touch /var/log/fw1/nflog.log
rm -f /var/run/rsyslogd.pid; rsyslogd
setsid sh -c 'exec tcpdump -lnni nflog:1 -tttt >> /var/log/fw1/nflog.log 2>/dev/null' </dev/null >/dev/null 2>&1 &

mkdir -p /root/policy

# A change ticket for firewall-policy-order, as the on-call engineer applied it (the learner replays it)
mkdir -p /root/changes
cat > /root/changes/CHG-1042.txt <<'TXT'
CHG-1042  Pilot of the new ordering app on app1
Requested by: the app team          Approved by: the change board, 2 December
Need:    staff (zone staff) reach app1 on TCP 8443 for the pilot. Nothing else changes.
Owner:   app team                   Expires: 31 January, when the pilot ends
Applied: live on fw1 by the on-call engineer, 23:40, with /root/changes/CHG-1042-as-applied.sh
TXT
cat > /root/changes/CHG-1042-as-applied.sh <<'SH'
# CHG-1042, as the on-call engineer typed it at 23:40
nft insert rule ip fw forward ip daddr @app_servers accept comment '"CHG-1042"'
SH
# The rule-base review kit for firewall-policy-review: the migrated rule base, a month's flow summary, the
# replay that gives the rules their hit counts, the notes from the owners, and the review script.
mkdir -p /root/review
cat > /root/review/fw1-migrated.nft <<'NFT'
#!/usr/sbin/nft -f
# fw1's policy after the migration: your zone policy, plus the rules the migration team carried over from
# the old main-office firewall (marked "from old fw"). Every rule has a counter, for the review.
table ip fw
delete table ip fw
table ip fw {
  # Objects: who and what, named once
  set dmz_public {
    type ipv4_addr
    elements = { 192.168.2.10 }
  }
  set app_servers {
    type ipv4_addr
    flags interval
    elements = { 192.168.5.10-192.168.5.19 }
  }
  set web_services {
    type inet_service
    elements = { 80, 443 }
  }
  set admin_access {
    type ipv4_addr . inet_service
    elements = { 192.168.6.10 . 22, 192.168.6.20 . 22 }
  }

  chain outside_to_dmz {
    ip daddr @dmz_public tcp dport @web_services counter accept
    ip daddr @dmz_public udp dport 53 counter accept
    ip daddr @dmz_public tcp dport 8080 counter accept
    ip saddr 203.0.113.0/24 ip daddr @dmz_public tcp dport 443 counter drop comment "from old fw: block the partner range from HTTPS, TKT-311, owner netops"
    limit rate 10/minute burst 10 packets log prefix "deny outside_to_dmz " group 1
    counter drop comment "deny outside_to_dmz"
  }
  chain dmz_to_servers {
    ip saddr @dmz_public ip daddr @app_servers tcp dport 443 counter accept
    ip saddr @dmz_public ip daddr 192.168.5.12 tcp dport 1433 counter accept comment "from old fw: web to the SQL server sql2, owner dba team"
    limit rate 10/minute burst 10 packets log prefix "deny dmz_to_servers " group 1
    counter drop comment "deny dmz_to_servers"
  }
  chain staff_to_outside {
    tcp dport 443 counter accept
    icmp type echo-request counter accept
    tcp dport 1-65535 counter accept comment "from old fw: staff internet, every port, temporary (2023), owner it-helpdesk"
    limit rate 10/minute burst 10 packets log prefix "deny staff_to_outside " group 1
    counter drop comment "deny staff_to_outside"
  }
  chain staff_to_servers {
    ip daddr @app_servers tcp dport 8443 counter accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan"
    ip daddr @app_servers tcp dport 443 counter accept
    ip daddr 192.168.5.10 tcp dport 443 counter drop comment "from old fw: app1 maintenance window, March 2025, owner app team"
    limit rate 10/minute burst 10 packets log prefix "deny staff_to_servers " group 1
    counter drop comment "deny staff_to_servers"
  }
  chain guest_to_outside {
    tcp dport @web_services counter accept
    tcp dport 443 counter accept comment "from old fw: guest HTTPS, owner facilities"
    limit rate 10/minute burst 10 packets log prefix "deny guest_to_outside " group 1
    counter drop comment "deny guest_to_outside"
  }
  chain servers_to_outside {
    ip saddr @app_servers tcp dport 443 counter accept
    ip saddr @app_servers tcp dport 21 counter accept comment "from old fw: FTP to the payroll vendor, owner j.smith"
    ip saddr @app_servers tcp dport 873 counter accept comment "from old fw: yearly archive sync to the records vault, every 1 January, owner records team"
    limit rate 10/minute burst 10 packets log prefix "deny servers_to_outside " group 1
    counter drop comment "deny servers_to_outside"
  }
  chain mgmt_to_dmz {
    ip saddr . tcp dport @admin_access counter accept
    udp dport 161 counter accept
    limit rate 10/minute burst 10 packets log prefix "deny mgmt_to_dmz " group 1
    counter drop comment "deny mgmt_to_dmz"
  }
  chain mgmt_to_servers {
    ip saddr . tcp dport @admin_access counter accept
    ip saddr 192.168.6.10 tcp dport 22 counter accept comment "from old fw: log1 SSH to the servers, owner ops"
    limit rate 10/minute burst 10 packets log prefix "deny mgmt_to_servers " group 1
    counter drop comment "deny mgmt_to_servers"
  }
  map zones {
    type devgroup . devgroup : verdict
    elements = {
      "outside" . "dmz" : jump outside_to_dmz,
      "dmz" . "servers" : jump dmz_to_servers,
      "staff" . "outside" : jump staff_to_outside,
      "staff" . "servers" : jump staff_to_servers,
      "guest" . "outside" : jump guest_to_outside,
      "servers" . "outside" : jump servers_to_outside,
      "mgmt" . "dmz" : jump mgmt_to_dmz,
      "mgmt" . "servers" : jump mgmt_to_servers
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ip daddr 192.168.5.0/24 counter accept comment "from old fw: vendor access to the server network, TKT-118"
    ct state invalid counter drop comment "deny invalid"
    ct state established,related counter accept
    iifgroup . oifgroup vmap @zones
    limit rate 10/minute burst 10 packets log prefix "deny no-pair " group 1
    counter drop comment "deny no-pair"
  }
}
NFT
cat > /root/review/fw6-migrated.nft <<'NFT'
#!/usr/sbin/nft -f
# The old main-office firewall's IPv6 rules, as the migration team carried them over
table ip6 fw6
delete table ip6 fw6
table ip6 fw6 {
  chain forward {
    type filter hook forward priority filter; policy accept;
    meta l4proto ipv6-icmp counter drop comment "from old fw: no ICMPv6, against ping sweeps (2019)"
  }
}
NFT
cat > /root/review/month-flows.txt <<'TXT'
# November on fw1, summed by kind of connection: from, to, service, connections in the month.
# Taken from the old firewall's connection logs by the migration team.
inet-host  web        tcp/80    25400
inet-host  web        tcp/443   88100
inet-host  web        udp/53    15520
partner    web        tcp/443   3100
inet-host  web        tcp/8080  260
inet-host  web        tcp/22    410
inet-host  app1       tcp/443   140
inet-host  app1       tcp/3389  75
inet-host  staff1     tcp/22    96
web        app1       tcp/443   61200
staff1     app1       tcp/443   23050
staff1     app1       tcp/8443  910
staff1     app1       tcp/22    35
staff1     inet-host  tcp/443   41800
staff1     inet-host  tcp/80    9240
staff1     inet-host  tcp/25    18
staff1     inet-host  icmp      310
guest1     inet-host  tcp/443   12030
guest1     inet-host  tcp/80    3110
guest1     staff1     tcp/22    12
app1       inet-host  tcp/443   4420
log1       web        tcp/22    120
log1       app1       tcp/22    150
log1       web        udp/161   8640
TXT
cat > /root/review/notes.txt <<'TXT'
Notes for the rule-base review: what the change records, the asset list and a few phone calls say.

TKT-311   block the partner range 203.0.113.0/24 from HTTPS: closed in 2024 when the partner contract
          ended. netops: "take it out".
TKT-118   vendor access to the server network: closed in 2023 when the vendor's project ended. No
          current owner.
sql2      192.168.5.12, the old SQL server: decommissioned in June 2025 (asset list). The dba team agrees.
j.smith   FTP to the payroll vendor: j.smith left in 2024; payroll now uses the vendor's HTTPS portal.
records   the archive sync to the records vault runs once a year, on 1 January. It must stay.
helpdesk  the "every port" rule was for a 2023 software roll-out; staff need HTTPS and ping only.
app team  the March 2025 maintenance window is long over.
facilities guests need HTTP and HTTPS out, as the flow inventory says; nothing else.
ops       log1 polls the DMZ servers over SNMP (UDP 161) every 5 minutes; nobody wrote that rule down.
          Keep it.
nobody    knows what TCP 8080 to web was for; web doesn't listen on it.
TXT
cat > /root/review/takeover.sh <<'SH'
# Take over the migrated rule base: it replaces /root/policy/fw1.nft (your rules are all in it) and adds the
# old IPv6 rules as /root/policy/fw6.nft; fw1.nft is checked
# and loaded in one transaction, gets November's hit counts, and is saved with them as /root/review/month.json.
set -e
cp /root/review/fw1-migrated.nft /root/policy/fw1.nft
cp /root/review/fw6-migrated.nft /root/policy/fw6.nft
nft -c -f /root/policy/fw1.nft
nft -f /root/policy/fw1.nft
nft -f /root/policy/fw6.nft
/root/review/replay-month
nft -j list table ip fw > /root/review/month.json
echo "taken over: $(jq '[.nftables[] | select(.rule)] | length' /root/review/month.json) rules in table ip fw; November's counters saved in /root/review/month.json"
SH
cat > /root/review/replay-month <<'PY'
#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 the PYITE authors
#
# replay-month: give fw1's rules the hit counts a month in production would have left them
# (PYITE lab content, firewall-policy-review).
#
# A month of connections can't be sent through the lab in a few seconds, so this replays a month's flow
# summary instead: for each kind of connection (from, to, service, how many in the month) it walks fw1's
# running table ip fw the way the kernel does (first match wins; the zones map jumps to a pair chain; a
# chain that ends without a verdict returns to forward; then the policy), and adds the connections to the
# counter of every counting rule the connection meets. It then writes the totals into the running rules
# with `nft replace rule`. One counted packet here is one connection (a real counter counts every packet).
#
#   replay-month               replay /root/review/month-flows.txt and set the counters
#   replay-month --dry-run     print which rule each kind of connection ends at, change nothing
import argparse, importlib.machinery, ipaddress, re, subprocess, sys

nr = importlib.machinery.SourceFileLoader("nftreview", "/usr/local/bin/nft-review").load_module()

# The lab's nodes: address and zone (fw1's interface group of the port the node sits behind)
NODES = {"inet-host": ("198.51.100.10", "outside"), "web": ("192.168.2.10", "dmz"),
         "staff1": ("192.168.3.10", "staff"), "guest1": ("192.168.4.10", "guest"),
         "app1": ("192.168.5.10", "servers"), "sql2": ("192.168.5.12", "servers"),
         "log1": ("192.168.6.10", "mgmt"), "vault": ("198.51.100.20", "outside"),
         "partner": ("203.0.113.50", "outside")}


def walk(t, chain, f, hits, depth=0):
    for r in t.chains[chain]["rules"]:
        if not r.matches(f):
            continue
        if r.packets is not None:
            hits[(chain, r.handle)] = hits.get((chain, r.handle), 0) + f["n"]
        v = r.verdict or ""
        if v in ("accept", "drop"):
            return v, (chain, r.handle)
        target = None
        if v.startswith("jump:"):
            target = v[5:]
        elif v.startswith("vmap:"):
            m = t.maps[v[5:]]
            for key, val in m.get("elem", []):
                if key.get("concat") == [f["iif"], f["oif"]]:
                    target = val["jump"]["target"]
        if target:
            got = walk(t, target, f, hits, depth + 1)
            if got:
                return got
    if depth == 0:
        return t.chains[chain]["meta"].get("policy", "accept"), (chain, "policy")
    return None


def read_flows(path):
    out = []
    for line in open(path):
        line = line.split("#", 1)[0].split()
        if not line:
            continue
        src, dst, svc, n = line[0], line[1], line[2], int(line[3])
        f = {"saddr": int(ipaddress.ip_address(NODES[src][0])), "daddr": int(ipaddress.ip_address(NODES[dst][0])),
             "iif": NODES[src][1], "oif": NODES[dst][1], "ct": "new", "n": n, "name": f"{src} -> {dst} {svc}"}
        if svc == "icmp":
            f.update(l4="icmp", icmp="echo-request")
        else:
            proto, port = svc.split("/")
            f.update(l4=proto, dport=int(port))
        out.append(f)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--flows", default="/root/review/month-flows.txt")
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    t = nr.Table(nr.nft_json(["list", "table", "ip", "fw"]), "ip", "fw")
    hits = {}
    est = next((r for r in t.chains["forward"]["rules"] if r.c.get("ct") == {"established", "related"}), None)
    for f in read_flows(a.flows):
        v, where = walk(t, "forward", f, hits)
        if v == "accept" and est is not None and est.packets is not None:   # the rest of each connection
            hits[("forward", est.handle)] = hits.get(("forward", est.handle), 0) + 9 * f["n"]
        if a.dry_run:
            print(f"{f['name']:36} x{f['n']:<6} {v:6} at {where[0]} handle {where[1]}")
    if a.dry_run:
        return 0
    listing = subprocess.run(["nft", "-a", "list", "table", "ip", "fw"], capture_output=True, text=True, check=True).stdout
    chain = None
    for line in listing.splitlines():
        m = re.match(r"\s*chain (\S+) \{", line)
        if m:
            chain = m.group(1)
            continue
        m = re.match(r"\s*(.*counter packets )\d+ bytes \d+(.*) # handle (\d+)$", line)
        if m and chain:
            n = hits.get((chain, int(m.group(3))), 0)
            rule = f"{m.group(1)}{n} bytes {n * 640}{m.group(2)}"
            subprocess.run(["nft", "replace", "rule", "ip", "fw", chain, "handle", m.group(3), rule], check=True)
    print(f"replayed {sum(f['n'] for f in read_flows(a.flows))} connections into {len(hits)} counters")
    return 0


if __name__ == "__main__":
    sys.exit(main())
PY
cat > /usr/local/bin/nft-review <<'PY'
#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 the PYITE authors
#
# nft-review: a small rule-base review for one nftables table (PYITE lab content, firewall-policy-review).
#
#   nft-review                         review table ip fw as it runs now (rules and live counters)
#   nft-review --from FILE             review a saved export (nft -j list table ip fw > FILE)
#   nft-review --counters FILE         review the running rules, with the hit counts saved in FILE
#   nft-review --table inet:fw         another table (family:name)
#   nft-review record RECORD --month FILE   check a review record against the export and the running rules
#
# What it reports, chain by chain, for rules that end in accept or drop:
#   shadowed   an earlier rule in the same chain matches every packet this one could, with another verdict
#   redundant  an earlier rule matches every packet this one could, with the same verdict
#   zero-hits  an accept rule whose counter is 0 (with "owner" in its comment it is reported as documented)
#   too-broad  an accept rule with no port, or a port range of more than 1024 ports, or no source and a
#              destination wider than one host
#   no-comment an accept or drop rule without a comment
# It reads only what it understands: ip saddr/daddr, tcp/udp dport, icmp type, meta l4proto, ct state and
# an ip saddr . tcp dport set. A rule with anything else (a limit, a mark) is never used to shadow another.
import argparse, ipaddress, json, subprocess, sys

FIELDS = ("saddr", "daddr", "l4", "dport", "icmp", "ct")
FULL = {"saddr": [(0, 2**32 - 1)], "daddr": [(0, 2**32 - 1)], "dport": [(0, 65535)]}


def nft_json(args):
    return json.loads(subprocess.run(["nft", "-j"] + args, capture_output=True, text=True, check=True).stdout)


class Table:
    def __init__(self, data, family="ip", name="fw"):
        self.sets, self.maps, self.chains, self.order = {}, {}, {}, []
        for it in data["nftables"]:
            for kind in ("set", "map"):
                if kind in it and it[kind].get("table") == name:
                    getattr(self, kind + "s")[it[kind]["name"]] = it[kind]
            if "chain" in it and it["chain"].get("table") == name:
                self.chains[it["chain"]["name"]] = {"meta": it["chain"], "rules": []}
                self.order.append(it["chain"]["name"])
            if "rule" in it and it["rule"].get("table") == name:
                self.chains[it["rule"]["chain"]]["rules"].append(Rule(it["rule"], self))


def to_int(v):
    return int(ipaddress.ip_address(v)) if isinstance(v, str) and not v.isdigit() else int(v)


def intervals(v, table):
    """A match value as a list of (low, high) integer intervals; None if it is something else."""
    if isinstance(v, str) and v.startswith("@"):
        s = table.sets.get(v[1:])
        if s is None or isinstance(s.get("type"), list):
            return None
        out = []
        for e in s.get("elem", []):
            iv = intervals(e, table)
            if iv is None:
                return None
            out += iv
        return out
    if isinstance(v, (int, str)):
        try:
            n = to_int(v)
        except ValueError:
            return None
        return [(n, n)]
    if isinstance(v, dict):
        if "elem" in v:
            return intervals(v["elem"]["val"], table)
        if "prefix" in v:
            net = ipaddress.ip_network(f"{v['prefix']['addr']}/{v['prefix']['len']}", strict=False)
            return [(int(net.network_address), int(net.broadcast_address))]
        if "range" in v:
            return [(to_int(v["range"][0]), to_int(v["range"][1]))]
        if "set" in v:
            out = []
            for e in v["set"]:
                iv = intervals(e, table)
                if iv is None:
                    return None
                out += iv
            return out
    return None


def names(v):
    if isinstance(v, str):
        return {v}
    if isinstance(v, list):
        return set(v)
    if isinstance(v, dict) and "set" in v:
        return set(v["set"])
    return None


class Rule:
    def __init__(self, r, table):
        self.raw, self.handle, self.chain = r, r.get("handle"), r["chain"]
        self.comment = r.get("comment", "")
        self.c = {}             # field -> intervals (saddr, daddr, dport) or a set of names (l4, icmp, ct)
        self.alts = None        # an ip saddr . tcp dport set: a list of (saddr, dport) interval pairs
        self.verdict = None     # accept, drop, jump:<chain>, vmap:<map>
        self.packets = None
        self.understood = True
        for e in r["expr"]:
            if "match" in e:
                self._match(e["match"], table)
            elif "counter" in e:
                self.packets = (e["counter"] or {}).get("packets", 0)
            elif "accept" in e:
                self.verdict = "accept"
            elif "drop" in e:
                self.verdict = "drop"
            elif "jump" in e:
                self.verdict = "jump:" + e["jump"]["target"]
            elif "vmap" in e:
                self.verdict = "vmap:" + str(e["vmap"]["data"]).lstrip("@")
            elif "log" in e:
                pass
            else:               # limit, mangle, ...: this rule doesn't always match what it says
                self.understood = False

    def _match(self, m, table):
        left, right, op = m["left"], m["right"], m["op"]
        if op not in ("==", "in"):
            self.understood = False
            return
        if "payload" in left:
            p = left["payload"]
            if p.get("protocol") == "ip" and p.get("field") in ("saddr", "daddr"):
                iv = intervals(right, table)
                if iv is None:
                    self.understood = False
                else:
                    self.c[p["field"]] = iv
            elif p.get("protocol") in ("tcp", "udp") and p.get("field") == "dport":
                iv = intervals(right, table)
                self.c["l4"] = {p["protocol"]}
                if iv is None:
                    self.understood = False
                else:
                    self.c["dport"] = iv
            elif p.get("protocol") == "icmp" and p.get("field") == "type":
                self.c["l4"], self.c["icmp"] = {"icmp"}, names(right)
            else:
                self.understood = False
        elif "meta" in left and left["meta"].get("key") == "l4proto":
            self.c["l4"] = names(right)
        elif "ct" in left and left["ct"].get("key") == "state":
            self.c["ct"] = names(right)
        elif "concat" in left and isinstance(right, str) and right.startswith("@"):
            parts = [x.get("payload", {}) for x in left["concat"]]
            s = table.sets.get(right[1:])
            if (len(parts) == 2 and parts[0].get("field") == "saddr" and parts[1].get("field") == "dport"
                    and s is not None):
                self.c["l4"] = {parts[1]["protocol"]}
                self.alts = []
                for e in s.get("elem", []):
                    e = e["elem"]["val"] if isinstance(e, dict) and "elem" in e else e
                    a, b = e["concat"]
                    self.alts.append((intervals(a, table), intervals(b, table)))
            else:
                self.understood = False
        else:
            self.understood = False

    def text(self):
        return rule_text(self.raw)

    # --- matching a flow (the month replay) -----------------------------------------------------
    def matches(self, f):
        for k, v in self.c.items():
            if k in ("saddr", "daddr", "dport"):
                if f.get(k) is None or not any(lo <= f[k] <= hi for lo, hi in v):
                    return False
            elif f.get(k) not in v:
                return False
        if self.alts is not None:
            return any(any(lo <= f["saddr"] <= hi for lo, hi in a) and f.get("dport") is not None
                       and any(lo <= f["dport"] <= hi for lo, hi in b) for a, b in self.alts)
        return True

    # --- does this rule match everything `other` matches? --------------------------------------------
    def covers(self, other):
        if not self.understood or not other.understood:
            return False
        mine = [dict(self.c)] if self.alts is None else [dict(self.c, saddr=a, dport=b) for a, b in self.alts]
        theirs = [dict(other.c)] if other.alts is None else [dict(other.c, saddr=a, dport=b) for a, b in other.alts]
        return all(any(_covers(m, t) for m in mine) for t in theirs)

    def broad(self):
        if self.verdict != "accept" or "ct" in self.c:
            return None
        if self.alts is not None:
            return None
        if "l4" not in self.c:
            return "any protocol, any port"
        if "dport" not in self.c:
            return "any port" if self.c["l4"] & {"tcp", "udp"} else None
        ports = sum(hi - lo + 1 for lo, hi in self.c["dport"])
        if ports > 1024:
            return f"{ports} ports"
        return None


def _covers(a, b):
    for k in FIELDS:
        if k not in a:
            continue                 # a doesn't constrain k: anything
        if k not in b:
            return False             # a constrains k, b doesn't: b matches more
        if k in ("saddr", "daddr", "dport"):
            if not all(any(alo <= lo and hi <= ahi for alo, ahi in a[k]) for lo, hi in b[k]):
                return False
        elif not b[k] <= a[k]:
            return False
    return True


def rule_text(raw):
    """A rule's identity, for matching it across reloads: its chain and expressions, without counter values."""
    ex = [{"counter": None} if "counter" in e else e for e in raw["expr"]]
    return raw["chain"] + " " + json.dumps(ex, sort_keys=True)


def load(args):
    fam, _, name = args.table.partition(":")
    data = json.load(open(args.from_file)) if args.from_file else nft_json(["list", "table", fam, name])
    t = Table(data, fam, name)
    if args.counters:
        saved = Table(json.load(open(args.counters)), fam, name)
        hits = {r.text(): r.packets for c in saved.chains.values() for r in c["rules"]}
        for c in t.chains.values():
            for r in c["rules"]:
                r.packets = hits.get(r.text())          # None: a rule the export doesn't have
    return t


def findings(t):
    out = []
    for cname in t.order:
        rules = t.chains[cname]["rules"]
        for i, r in enumerate(rules):
            if r.verdict not in ("accept", "drop"):
                continue
            f = []
            for e in rules[:i]:
                if e.verdict in ("accept", "drop") and e.covers(r):
                    f.append(("redundant" if e.verdict == r.verdict else "shadowed", f"by handle {e.handle}"))
                    break
            if r.verdict == "accept" and r.packets == 0:
                f.append(("zero-hits", "documented" if "owner" in r.comment.lower() else "no owner in comment"))
            b = r.broad()
            if b:
                f.append(("too-broad", b))
            if not r.comment and "ct" not in r.c:      # ct state rules are the chain's plumbing
                f.append(("no-comment", ""))
            if f:
                out.append((cname, r, f))
    return out


def report(t):
    rows = findings(t)
    print(f"{'chain':20} {'handle':>6} {'hits':>7}  finding")
    for cname, r, f in rows:
        hits = "-" if r.packets is None else str(r.packets)
        print(f"{cname:20} {r.handle!s:>6} {hits:>7}  " + "; ".join(k + (f" ({d})" if d else "") for k, d in f))
        print(f"{'':36}{(r.comment or '(no comment)')[:70]}")
    kinds = {}
    for _, _, f in rows:
        for k, _ in f:
            kinds[k] = kinds.get(k, 0) + 1
    print("summary: " + (", ".join(f"{k} {n}" for k, n in sorted(kinds.items())) or "nothing found"))


VOCAB_FINDING = {"shadowed", "redundant", "stale", "too-broad", "undocumented"}
VOCAB_ACTION = {"remove", "keep", "change"}


def check_record(path, month, t):
    """Each line: handle;chain;finding;action;owner;note (handle and chain as in the month export)."""
    m = Table(json.load(open(month)), "ip", "fw")
    by_handle = {(r.chain, r.handle): r for c in m.chains.values() for r in c["rules"]}
    live = {r.text() for c in t.chains.values() for r in c["rules"]}
    problems, n = [], 0
    for ln, line in enumerate(open(path), 1):
        line = line.strip()
        if not line or line.startswith("#") or line.lower().startswith("handle;"):
            continue
        f = [x.strip() for x in line.split(";", 5)]
        n += 1
        if len(f) != 6 or not all(f):
            problems.append(f"line {ln}: want 6 filled fields: handle;chain;finding;action;owner;note")
            continue
        h, chain, finding, action = f[0], f[1], f[2], f[3]
        r = by_handle.get((chain, int(h) if h.isdigit() else h))
        if r is None:
            problems.append(f"line {ln}: no rule with handle {h} in chain {chain} of the month export")
            continue
        if finding not in VOCAB_FINDING:
            problems.append(f"line {ln}: finding '{finding}' isn't one of {sorted(VOCAB_FINDING)}")
        if action not in VOCAB_ACTION:
            problems.append(f"line {ln}: action '{action}' isn't one of {sorted(VOCAB_ACTION)}")
        if action == "remove" and r.text() in live:
            problems.append(f"line {ln}: handle {h} is marked remove but is still in the running rule set")
    print(f"record: {n} findings, {len(problems)} problems")
    for p in problems:
        print("  " + p)
    return 0 if n and not problems else 1


def main():
    ap = argparse.ArgumentParser(description="Review one nftables table: shadowed, redundant, zero-hit, broad rules.")
    ap.add_argument("--table", default="ip:fw", help="family:name (default ip:fw)")
    ap.add_argument("--from", dest="from_file", help="a saved export (nft -j list table ...) instead of the live table")
    ap.add_argument("--counters", help="take hit counts from this saved export (rules matched by content)")
    ap.add_argument("--month", help="for record: the export the record's handles refer to")
    ap.add_argument("cmd", nargs="*", help="record RECORD")
    a = ap.parse_args()
    t = load(a)
    if a.cmd:
        if len(a.cmd) != 2 or a.cmd[0] != "record" or not a.month:
            ap.error("use: nft-review record RECORD --month EXPORT")
        return check_record(a.cmd[1], a.month, t)
    report(t)
    return 0


if __name__ == "__main__":
    sys.exit(main())
PY
chmod +x /root/review/replay-month /usr/local/bin/nft-review
true
