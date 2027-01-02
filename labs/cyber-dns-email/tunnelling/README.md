# DNS tunneling: when DNS is the only way out

## Introduction

**What this lab is about.** DNS tunneling hides data inside ordinary Domain Name System (DNS)
lookups, so that it passes through a network that lets nothing else out. `dnsmail-primer` showed the
idea in "DNS as a way out": a resolver forwards a question for any name to that name's own server, so a
program can put its data in the name itself. This lab is about seeing and stopping that from the
defender's side, with the logs and the resolver an office already has.

**Where it came from.** The channel exists because DNS works as designed. DNS was built as one
database maintained in a distributed manner ([Request for Comments (RFC) 1034
§2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)), so any resolver will go and ask the
server of any domain, a new one included. MITRE's public catalog of attacker techniques lists the abuse
as technique T1071.004, with the signs a detector can look for
([T1071.004](https://attack.mitre.org/techniques/T1071/004/)). As `dnsmail-primer` noted, the DNS Security
Extensions (DNSSEC) don't help here: the attacker's zone can be perfectly signed.

**Where this lab fits.** This lab stands apart from the `dnssec` and `email` series of the DNS and
email security module and can be taken on its own. It builds on the firewall and detection labs named
under Before you start. `dnsmail-troubleshooting` closes the module.

## Before you start

- `dnsmail-primer`: how a recursive resolver and authoritative servers answer a query.
- `firewall-policy-zones` and `firewall-inspection-ips`: egress filtering and Suricata, which this lab builds on.
- `security-detection-rules`: Suricata's `eve.json` events and reading them with `jq`.
- What a firewall rule matches: a source address, a protocol and a port.

## Scenario

An office keeps a tight firewall: laptops have no route to the internet at all, except that they may
look up names through the office resolver. That one exception is enough. A laptop, `ws1`, has been
compromised, and the attacker controls `t.attacker.example` out on the internet. Two one-click
defense tests put on the wire what such an attacker would: a two-way tunnel made of nothing but DNS
(Domain Name System) lookups, and a file sent out the same way. You see what each looks like in the
logs you already have, then find both and shut them.

| Node | Interface | Address | Role |
|---|---|---|---|
| `ws1` | eth1 | `192.168.50.10/24` | a staff laptop; the compromised host |
| `resolver` | eth1 | `192.168.50.2/24` | the office recursive resolver (Unbound), logs every query |
| `fw1` | br-lan / eth2 | `192.168.50.1/24`, `10.10.0.1/30` | the edge firewall (nftables) and sensor (Suricata) |
| `r1` | eth1–eth3 | `.2`, `.1`, `.1` | the internet core (FRR) |
| `attacker` | eth1 | `203.0.113.10`, `.11` | authoritative for `attacker.example` (NSD) and the tunnel server (iodined) |
| `web` | eth1 | `198.51.100.10/24` | a legitimate site, `www.pyite.lab`, for a baseline |

`203.0.113.0/24` and `198.51.100.0/24` are documentation ranges (Request for Comments, RFC, 5737). `attacker.example` uses the
`.example` name reserved for documentation (RFC 2606).

## Concepts for this lab

### Why DNS gets out when nothing else does

A recursive resolver exists to answer any name, anywhere. When `ws1` asks the office resolver for
`anything.t.attacker.example`, the resolver doesn't know the answer, so it walks the delegation and
asks the authoritative server for `t.attacker.example` — which is the attacker's machine. The office
firewall never sees `ws1` talk to the attacker; it sees the resolver make an ordinary recursive
lookup. So any name `ws1` can invent becomes a message to the attacker, and the attacker's answer
(an A, TXT (text) or NULL record) becomes a message back.

That round trip is a covert channel, a way to pass data through something that wasn't meant to carry it; the MITRE technique catalog
lists it as Application Layer Protocol: DNS, technique T1071.004.

None of this is a fault in the resolver. DNS was designed as one database maintained in a distributed manner
([RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)). A resolver that is asked for a name it
doesn't know has to go and ask whoever owns it, and it has no way of judging whether the name is a
question or a message. The property that makes a brand-new, honest domain reachable from everywhere
makes the attacker's domain reachable too.

### The signs it leaves

Normal lookups are short, few per name, and point at names people type. A tunnel is the opposite, and
that is what a detector keys on (MITRE technique T1071.004):

| Sign | Normal DNS | A tunnel |
|---|---|---|
| unique names under one domain | a handful | hundreds or thousands |
| leftmost label | a word (`www`, `mail`) | 30-60 random-looking characters |
| entropy of the label | low (real words) | high (encoded data, near 5 bits/char) |
| record types | A (an address) | text (TXT) and NULL carry more bytes per answer |
| volume from one client | bursty, then quiet | steady streams |

Entropy here means how unpredictable a label's characters are, in bits per character. A real word
repeats a few letters; encoded data uses its whole alphabet about evenly.

The signs follow from the protocol's limits. A label holds at most 63 characters and a full name 255,
and the preferred name syntax allows only a few characters ([RFC 1035 §2.3.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.1)), so data has to be
encoded and cut into small pieces, with one question for each piece ([RFC 1035 §2.3.4](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.4)).
Every name must also be new, or a cache would answer it and the message would never reach the attacker.

Long, random-looking and never repeated is therefore not carelessness. The attacker can go slower or use
shorter names, and pays for it in time.

Defenders have a difficulty of their own. MITRE notes that DNS is very common in any network, may be
allowed even before a device has authenticated, and has many fields in which data can hide
([T1071.004](https://attack.mitre.org/techniques/T1071/004/)). Blocking it isn't an option, so the work
is to route it through one place and look at it there. The rest of this lab does both.

## Part 1 — The tunnel

**Why.** An attacker on `ws1` wants a two-way connection out, but `ws1` can't open one to the
internet. It can look up names, though.

**What it looks like.** A DNS tunnel (this test uses iodine, an open-source one) carries an Internet
Protocol (IP) link inside query names under one domain, `t.attacker.example`, and the answers carry
the return traffic. To the office it is a stream of long, unreadable names under one domain, asked by
one laptop, which the resolver dutifully recurses to that domain's server.

iodine isn't malware. Its authors describe it as a way to carry IPv4 through a DNS server, useful where
Internet access is blocked by a firewall but DNS questions are allowed ([iodine
README](https://github.com/yarrick/iodine/blob/master/README.md)). It tries several record types and
prefers those with the most room in the answer. For a defender that fits the odd types in the log: a
run of NULL or TXT questions from a laptop is consistent with a program looking for the type with the most room.

```show
title: An IP link hidden inside recursive DNS
text: Run Defense test - a DNS tunnel from ws1 while this card is live, and watch fw1's uplink.
live:
  link: fw1:eth2
  filter: DNS
```

**Predict.** When the tunnel is up and `ws1` connects to a service on the attacker, what source
address will `fw1` see for the DNS on its uplink?

Run **Defense test: a DNS tunnel from ws1** from **Tests**:

```text
tunnel up via the office resolver; reached the attacker: tunnel-ok: you reached the attacker over DNS
```

`ws1` reached a service on the attacker with no route to it. Look at **fw1: the DNS the firewall saw
leave (Suricata)**:

```text
192.168.50.2 -> 4F7P...QXKA.t.attacker.example NULL
192.168.50.2 -> 7JZM...A2VP.t.attacker.example NULL
```

The firewall sees the **resolver** (`192.168.50.2`) querying `t.attacker.example`, not `ws1`. From
the uplink, this is a resolver doing its job.

```quiz
question: "The firewall allows only DNS out, yet ws1 reached a service on the attacker. How?"
choices:
  - text: "iodine encodes the connection into DNS queries the resolver forwards to the attacker's authoritative server"
    correct: true
    why: "The resolver recurses any name, so any name ws1 invents reaches the attacker, and the answers come back the same way."
  - text: "iodine opened a hole in the firewall"
    why: "Nothing changed on the firewall; the tunnel rides the one protocol already allowed."
  - text: "ws1 used a different port than 53"
    why: "The traffic is ordinary DNS on 53; that is the point."
```

## Part 2 — A file leaving in DNS names

**Why.** A tunnel needs a program on the host. Data can also leave with no special tool at all: one
ordinary lookup per piece of a file.

**What it looks like.** Each name carries a piece of the file, encoded as letters and digits, with
the piece's number after it, under the attacker's domain: `<40 characters of data>.0047.x.attacker.example`.
Each lookup is a normal query, and the domain's server only has to log the names. For the defender,
the sign is the shape: many unique, long, random-looking names under one domain, from one laptop.

```show
title: A file leaving as query names
text: Simulated. ws1 sends customers.csv out, one chunk per DNS lookup. The names are three of the 51 in the resolver's log below.
simplifies: Three of the 51 chunks, and each name's 40 characters of data cut to 8.
stage:
  nodes:
    ws1: {at: [40, 120], kind: server, label: ws1}
    resolver: {at: [340, 120], kind: cloud, label: office resolver}
    attacker: {at: [680, 120], kind: server, label: attacker (authoritative)}
  links: [ws1-resolver, resolver-attacker]
simulate:
  - caption: ws1 asks the resolver for a name under x.attacker.example that carries piece 47 of the file, as letters and digits.
    send: [{from: ws1, to: resolver, label: "ONNFOODH….0047.x.attacker.example", pdu: {proto: DNS query, Type: TXT, Name: "ONNFOODH….0047.x.attacker.example"}}]
  - caption: The resolver doesn't know the name, so it recurses to the attacker's server, carrying the chunk.
    send: [{from: resolver, to: attacker, label: "ONNFOODH….0047.x.attacker.example", color: "#e8590c"}]
  - caption: The attacker logs the name (that is the data) and answers anything. ws1 moves to the next chunk.
    send: [{from: attacker, to: resolver, label: "TXT (ignored)"}, {from: resolver, to: ws1, label: "answer"}]
  - caption: Pieces 48 and 49 go the same way. Every one of them passes through the resolver, which is why its log is where you find them.
    send: [{from: ws1, to: resolver, label: "JVCEC52O….0048.x.attacker.example"}, {from: resolver, to: attacker, label: "NF3TETKE….0049.x.attacker.example", color: "#e8590c"}]
```

**Predict.** `customers.csv` is just under a kilobyte (943 bytes). Roughly how many DNS queries will carry it?

Run **Defense test: a file leaves ws1 in DNS names**:

```text
sent 51 DNS queries carrying 2016 base32 characters of /root/stolen/customers.csv
```

Then **resolver: the most recent queries**:

```text
192.168.50.10 ONNFOODHKRLUMNCMIRGTGT2EJE2E22SJGBHGUTLY.0047.x.attacker.example. TXT IN
192.168.50.10 JVCEC52OKN3XOTSTHB4U6QLQIVMVONDHKVXFM4DF.0048.x.attacker.example. TXT IN
192.168.50.10 NF3TETKEIV4E2VCFPBGVIRLYJVKEK6CNKRCTGTCE.0049.x.attacker.example. TXT IN
```

Every chunk is in the office resolver's log, with `ws1` as the client. The attacker now has the file.

```quiz
question: "Why does the exfiltration use long labels?"
choices:
  - text: "To carry more of the file in each query"
    correct: true
    why: "The data travels in the question, and a label holds up to 63 characters (RFC 1035 §2.3.4), so longer labels move the file in fewer queries. The answers are ignored here."
  - text: "Because the resolver refuses short names"
    why: "The resolver refuses nothing yet; the choice is about how much data fits in each query."
  - text: "To encrypt the file"
    why: "Base32 is encoding, not encryption; it only makes the bytes legal in a DNS name."
```

## Part 3 — Spot it

**Why.** Both attacks look like DNS, so a port-based firewall won't flag them. The signs are in the
*shape* of the queries, and two places recorded them: the resolver's query log (which knows the real
client) and Suricata on the firewall (which sees what left).

**How.** First, Suricata's `dns` events on the uplink, with `jq` (**fw1: the DNS the firewall saw
leave**). You will see the long names, but the client is always the resolver. Then the resolver's own
log, which has the office client. `dns-tunnel-scan` (ours) reads that log, groups queries by domain,
and scores each on the signs from the Concepts table.

**Predict.** Which log can tell you *which laptop* is tunneling, and why not the other?

Run **Defense test: a file leaves ws1 in DNS names** again, then **resolver: score the query log for
tunnels** (`dns-tunnel-scan`):

```text
domain                   q  uniq   len   ent  TXT%  hosts
attacker.example        51    51    40   4.3   100  ws1                    SUSPECT
    -> DNS tunnel: x.attacker.example used by ws1
pyite.lab                1     1     3   0.0     0  ws1                    ok
```

51 unique names under `attacker.example`, each with a long leftmost label of high entropy, all TXT, all from `ws1`. `pyite.lab`, the real browsing, sits quietly below it.

```show
title: Two logs, two views
text: The same office, seen from fw1's Suricata and from the resolver's own log. Only the resolver can name the laptop.
simplifies: "Suricata's two lines are from the tunnel (Part 1), the resolver's three from the exfiltration (Part 2), in the README's run. Long names are cut; the scan's entropy column is left out."
scene:
  type: table
  from: "dnsmail-tunnelling README run: Suricata eve.json on fw1, unbound.log, dns-tunnel-scan"
tables:
  "fw1: what Suricata saw leave":
    columns: [name asked, type, "client (src_ip)"]
    rows: []
  "resolver: who asked it":
    columns: [name asked, type, client]
    rows: []
  "dns-tunnel-scan on the resolver":
    columns: [domain, queries, unique names, avg label, TXT %, asked by]
    rows: []
simulate:
  - caption: On the uplink, Suricata logs every question that leaves. The names are long and unreadable, but the client is always 192.168.50.2, the resolver itself.
    tables: {"fw1: what Suricata saw leave": {set: [["4F7P...QXKA.t.attacker.example", "NULL", "192.168.50.2"], ["7JZM...A2VP.t.attacker.example", "NULL", "192.168.50.2"]]}}
    mark: {"fw1: what Suricata saw leave": {"4F7P...QXKA.t.attacker.example": {"client (src_ip)": warn}, "7JZM...A2VP.t.attacker.example": {"client (src_ip)": warn}}}
  - caption: The resolver's query log records who asked it. Every exfiltration name came from 192.168.50.10, which is ws1.
    tables: {"resolver: who asked it": {set: [["ONNFOO….0047.x.attacker.example", TXT, "192.168.50.10"], ["JVCEC5….0048.x.attacker.example", TXT, "192.168.50.10"], ["NF3TET….0049.x.attacker.example", TXT, "192.168.50.10"]]}}
    mark: {"resolver: who asked it": {"ONNFOO….0047.x.attacker.example": {client: bad}, "JVCEC5….0048.x.attacker.example": {client: bad}, "NF3TET….0049.x.attacker.example": {client: bad}}}
  - caption: "dns-tunnel-scan groups the resolver's log by domain. attacker.example: 51 names, all different, 40 characters long on average, all TXT, from ws1. It prints SUSPECT. The real browsing, pyite.lab, is ok."
    tables: {"dns-tunnel-scan on the resolver": {set: [[attacker.example, "51", "51", "40", "100", ws1], [pyite.lab, "1", "1", "3", "0", ws1]]}}
    mark: {"dns-tunnel-scan on the resolver": {attacker.example: bad, pyite.lab: ok}}
```

`dns-tunnel-scan` flags `x.attacker.example`: 51 unique names in one short run, an average label length far above a word, high entropy, all TXT, and it maps the office client back to `ws1`. That is the
name and the host to act on.

```quiz
question: "On the firewall's Suricata events, every tunneling query comes from 192.168.50.2. Why?"
choices:
  - text: "The firewall only sees the resolver's recursion, so the real client is hidden behind it"
    correct: true
    why: "To find the laptop you need the resolver's own log, which records who asked it."
  - text: "Suricata can't read source addresses"
    why: "It records them; the source really is the resolver from the uplink's point of view."
  - text: "ws1 spoofed the resolver's address"
    why: "No spoofing; the resolver genuinely makes the outbound queries."
```

## Part 4 — Stop it

**Why.** Two different holes: the resolver carries anything (including the tunnel), and a host can try
to reach an external DNS server directly. Close both.

**How.** A DNS firewall at the resolver: an Unbound Response Policy Zone (RPZ) that answers NXDOMAIN
(no such name) for the attacker's domain, so the resolver refuses to carry it. And an egress rule on
`fw1` so only the resolver may send DNS to the internet; any other host's direct DNS is dropped.

Why at the resolver, when there is a firewall? In this layout the firewall sees only the resolver's own
questions, not which laptop asked, while the resolver reads each name and knows who asked. RPZ was invented at the Internet Systems Consortium and first built into its BIND server,
as an open format that any vendor's list and any resolver can use ([Response Policy
Zones](https://www.isc.org/rpz/)). The rules are an ordinary DNS zone, so a list can be delivered and
updated by zone transfer.

The limits are worth knowing before you rely on it. An RPZ refuses what is on a list, and a tunnel can
use a domain registered this morning. That is why Part 3 comes first: detection finds the name, and the
RPZ makes the finding stick.

An RPZ also changes answers on purpose. BIND's manual says that results rewritten by RPZ cannot verify, and that by default it applies RPZ only to
queries that don't ask for DNS Security Extensions (DNSSEC) data or to names without DNSSEC records ([BIND 9 manual, response-policy](https://bind9.readthedocs.io/en/latest/reference.html)). A machine that
checks signatures for itself can therefore notice a rewritten signed name.

**Task 1.** On `fw1`, let only the resolver speak DNS outbound, and count the rest:

```bash on:fw1
nft -f - <<'NFT'
table inet eg
delete table inet eg
table inet eg {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    oifname != "eth2" accept
    ip saddr 192.168.50.2 udp dport 53 accept
    ip saddr 192.168.50.2 tcp dport 53 accept
    ip saddr 192.168.50.0/24 udp dport 53 counter drop comment "direct DNS from a host other than the resolver"
    ip saddr 192.168.50.0/24 tcp dport 53 counter drop comment "direct DNS from a host other than the resolver"
    ip saddr 192.168.50.0/24 counter drop comment "no general internet from the office LAN"
  }
}
NFT
```

Run **Defense test: ws1 skips the resolver**, then look at the counter:

```text
ip saddr 192.168.50.0/24 udp dport 53 counter packets 1 bytes 93 drop comment "direct DNS from a host other than the resolver"
```

`ws1`'s direct query never left; the counter is the proof.

**Task 2.** On the `resolver`, add the RPZ:

```bash on:resolver
cat > /etc/unbound/rpz.zone <<'ZONE'
$ORIGIN rpz.office.
$TTL 60
@                       IN SOA localhost. root.localhost. (1 60 60 600 60)
@                       IN NS  localhost.
attacker.example        IN CNAME .
*.attacker.example      IN CNAME .
ZONE
cat > /etc/unbound/unbound.conf.d/rpz.conf <<'CONF'
server:
  module-config: "respip validator iterator"
rpz:
  name: "rpz.office"
  zonefile: "/etc/unbound/rpz.zone"
  rpz-log: yes
  rpz-log-name: "office-rpz"
CONF
pkill -x unbound; for i in $(seq 50); do pgrep -x unbound >/dev/null || break; sleep 0.2; done; unbound -c /etc/unbound/unbound.conf
```

The `for` loop waits, for up to 10 seconds, until the old `unbound` has exited, so the new one does not start while the old one still holds its port or socket.

`CNAME .` is the RPZ shorthand for NXDOMAIN. Now run **Defense test: a DNS tunnel from ws1** and
**Defense test: a file leaves ws1 in DNS names** again:

```text
tunnel failed: iodine could not complete its handshake
iodine: Got NXDOMAIN as reply: domain does not exist
```

and the exfiltration's queries now return NXDOMAIN:

```text
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 48979
```

The tunnel can't complete its handshake, and every exfiltration query returns NXDOMAIN, so it carries
nothing. Meanwhile **Baseline** still holds: `dig www.pyite.lab` from `ws1` resolves, because the RPZ
blocks only attacker.example and the egress rule still lets the resolver out.

```show
title: The resolver refuses the attacker's domain
text: What ws1 and fw1 printed once both holes were closed.
simplifies: "Output from the README's run, cut to the lines that matter, and the nft rule broken in two; the resolver's own RPZ log line is not shown."
scene: {type: terminal, host: "ws1, then fw1", prompt: "#", from: "dnsmail-tunnelling README run, iodine and dig on ws1, nftables on fw1"}
simulate:
  - caption: With the policy zone (RPZ) on the resolver, the tunnel test runs again on ws1. iodine's handshake gets "no such name" (NXDOMAIN) back, so no tunnel comes up.
    run:
      cmd: cat /tmp/tunnel-result; grep -m1 NXDOMAIN /tmp/iodine.log
      out: |
        tunnel failed: iodine could not complete its handshake
        iodine: Got NXDOMAIN as reply: domain does not exist
      hl: {"tunnel failed": ok, "Got NXDOMAIN": ok}
  - caption: A question under x.attacker.example, the exfiltration's domain, also gets NXDOMAIN. The resolver answers from its policy and never asks the attacker's server.
    run:
      cmd: dig probe.x.attacker.example TXT | grep status
      out: ";; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 48979"
      hl: {"status: NXDOMAIN": ok}
  - caption: "The second hole: ws1 tried to skip the resolver and ask the attacker's server straight. On fw1 the egress rule's counter shows the one packet it dropped."
    run:
      cmd: nft list table inet eg | grep 'udp dport 53 counter'
      out: |
        ip saddr 192.168.50.0/24 udp dport 53 counter packets 1 bytes 93 drop
          comment "direct DNS from a host other than the resolver"
      hl: {"counter packets 1": ok}
```

```quiz
question: "The RPZ blocks the tunnel. Why also restrict which host may send DNS out?"
choices:
  - text: "Malware can skip the resolver and talk DNS straight to its own server; the egress rule stops that"
    correct: true
    why: "The RPZ only protects queries that go through the resolver. Direct DNS bypasses it, so the firewall must force all DNS through the resolver."
  - text: "The RPZ slows the resolver down"
    why: "RPZ lookups are cheap; the egress rule closes a different path, not a performance problem."
  - text: "It isn't needed; the RPZ is enough"
    why: "A host querying an external server directly never touches the resolver or its RPZ."
```

## Security lens

- A resolver is an exfiltration path by design: it will carry any name anywhere. Treat the resolver's
  query log as a security log, and block known-bad domains with an RPZ or a DNS firewall feed.
- Forcing all DNS through the resolver (the egress rule) is what makes the RPZ effective. Watch its
  drop counter: a host hitting it is either misconfigured or bypassing you. `nft list ruleset` shows it.
- The signs of a tunnel are statistical, not a signature: unique names per domain, label length and
  entropy, TXT/NULL share, and volume per client. Score them continuously, not once.
- Encrypted DNS, which wraps queries inside ordinary web encryption to an outside provider, defeats
  both the resolver log and the egress rule, because the traffic no longer looks like DNS. Block or
  proxy it, and require hosts to use the internal resolver.
- A slow tunnel, a few queries an hour, hides in normal volume (MITRE technique T1071.004). Thresholds
  tuned only to the loud case will miss it.

## Summary

- You watched a two-way tunnel and a file leave an office whose laptops could do nothing but look up
  names.
- A resolver carries a question for any name to that name's own server. The question carries data
  out, and the answer carries data back.
- A tunnel shows in the shape of its questions: many unique names under one domain, long labels,
  high entropy, and TXT or NULL types.
- Those signs follow from DNS itself, because data has to be encoded and cut to fit short labels,
  and every name must be new to get past the cache.
- The firewall saw only the resolver asking. The resolver's own log named the laptop.
- You closed two holes: a response policy zone makes the resolver refuse the domain, and an egress
  rule keeps other hosts from asking servers outside directly.
- A policy zone refuses only what is on its list, so detection has to come first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DNS tunnel | A connection carried inside DNS questions and answers | Part 1 — The tunnel |
| Covert channel | A way to pass data through something that wasn't meant to carry it | Why DNS gets out when nothing else does |
| Exfiltration | Data leaving the network; here, a piece of a file in each name | Part 2 — A file leaving in DNS names |
| Label | One part of a name between dots, at most 63 characters | The signs it leaves |
| Entropy | How unpredictable a label's characters are, in bits per character | The signs it leaves |
| Query log | The resolver's record of who asked for which name | Part 3 — Spot it |
| Response Policy Zone (RPZ) | A list, written as a DNS zone, of names a resolver should answer differently | Part 4 — Stop it |
| Egress rule | A firewall rule on what may leave the network | Part 4 — Stop it |

## Verify

```console
labctl check dnsmail-tunnelling
```

## Further consideration

1. `dns-tunnel-scan` flags a domain on unique names, label length and entropy. A content delivery
   network and some anti-spam systems also use long, random-looking names. How would you cut those
   false positives without letting a slow tunnel through?
2. The office could forward all DNS to a filtered provider over an encrypted DNS service instead of running its own
   resolver. What would it gain for this attack, and what would it lose?
3. The exfiltration here is one-way and leaves every byte in the resolver's log. If the attacker
   encrypted each chunk before encoding it, what could you still detect, and what could you not?
4. The egress rule drops direct DNS from laptops. What breaks for a developer who runs a local
   resolver or a container that ships its own, and how would you allow that safely?

## Reference

- [MITRE technique T1071.004](https://attack.mitre.org/techniques/T1071/004/): Application Layer Protocol: DNS; the technique, DNS beaconing, and its detection (Introduction, Concepts, Parts 1, 3, Security lens)
- [iodine README](https://github.com/yarrick/iodine/blob/master/README.md): recursive (`-r`) mode, the tunnel interface, the password (Part 1)
- [Unbound: unbound.conf, Response Policy Zones](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `rpz`, `module-config respip`, `log-queries` (Parts 3-4)
- [RFC 1035 §3.1, §4.1.2](https://www.rfc-editor.org/rfc/rfc1035.html): DNS labels up to 63 octets, the query name (Concepts, Part 2)
- [RFC 1034 §4](https://www.rfc-editor.org/rfc/rfc1034.html): recursive resolution, why a resolver fetches any name (Concepts)
- [RFC 4648 §6](https://www.rfc-editor.org/rfc/rfc4648.html#section-6): Base32, used to make file bytes legal in a DNS name (Part 2)
- [Suricata 8.0.8: DNS events in EVE JSON](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-format.html#event-type-dns): the `dns` event and its fields (Part 3)
- [nftables wiki: Quick reference](https://wiki.nftables.org/wiki-nftables/index.php/Quick_reference-nftables_in_10_minutes): chains, policy, counters (Parts 1, 4)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html) and [RFC 2606](https://www.rfc-editor.org/rfc/rfc2606.html): documentation addresses and the `.example` name (Scenario)
- [RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2): a database maintained in a distributed manner (Introduction, Concepts)
- [BIND 9 Administrator Reference Manual](https://bind9.readthedocs.io/en/latest/reference.html): response-policy, and why RPZ-rewritten answers cannot verify (Part 4)
- [RFC 1035 §2.3.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.1): preferred name syntax (Concepts)
- [RFC 1035 §2.3.4](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.4): size limits, 63 octets for a label and 255 for a name (Concepts)
- [Internet Systems Consortium: Response Policy Zones](https://www.isc.org/rpz/): who invented RPZ, and what a DNS firewall can match and do (Part 4)
