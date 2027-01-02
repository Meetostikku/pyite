# Protective DNS at the point of presence: a resolver with a policy

## Introduction

**The problem.** Almost every connection, whatever its protocol, starts with a Domain Name System (DNS) question:
a device asks a resolver for a name's address, then connects to it. **Protective DNS** puts a policy at that
first step. The resolver refuses to give out the addresses of names on a list, so a device never opens a
connection to them, by any protocol. A web gateway can block by name too, but only for the web, and only for
traffic that reaches it.

**Where it came from.** The common open way to write such a policy is a Response Policy Zone (RPZ), designed in
2009 so that the producers of block lists could publish them to every subscriber's resolver as an ordinary DNS
zone. `sse-primer` tells that story.

**Where this lab fits.** This is the fifth of the nine `sse-pop` labs. It starts where `sse-pop-fwaas` ended and
adds a second control, earlier in every connection than the web gateway of `sse-pop-web-gateway` and
`sse-pop-categories-tls`: a resolver at the point of presence (PoP) for branch 2. `sse-pop-two-pops` comes next.

## Before you start

- `sse-pop-fwaas`: branch 2 sends everything down its tunnel to `pop1`, and `pop1`'s firewall policy for branch 2
  (`chain site_br2` in `table inet fwaas`) lets it send Domain Name System (DNS) queries and web requests, nothing
  else. This lab starts where it ended.
- `sse-pop-web-gateway` and `sse-pop-categories-tls`: the web gateway on `pop1`, which blocks categories of sites
  by name. This lab adds a second control, earlier in every connection.
- How a name is looked up (a stub resolver, a recursive resolver, a cache) is the subject of `basics-dns`; this
  lab uses it and says what the PoP adds.

## Scenario

The security team keeps a list of names nobody at Harbor Freight Lines should reach. This week it has two:

| Name | What it is | What the policy should do |
|---|---|---|
| `harbor-login.example` | a look-alike of the company's own sign-in page, sent around in an email | send people to a page that says why it was blocked |
| `dl.badware.example`, and anything else under `badware.example` | a site that a threat feed lists for malware downloads | answer that the name doesn't exist |

The web gateway could block both by name too, but only for the web, and only for traffic that reaches it. Every
connection a till makes, whatever its protocol, starts with a DNS question. So the provider offers **protective
DNS**: a resolver at the point of presence (PoP) that answers the branches' questions and refuses, by policy, to
give out the addresses on the list. In this lab it serves branch 2, the shop, whose tunnel always ends at `pop1`.

| Node | What it is | Address |
|---|---|---|
| `pc2` | a till at branch 2; it asks `web`'s DNS server for names today | `10.2.0.10` |
| `br2` | branch 2's edge; everything goes down its tunnel to `pop1` | `10.2.0.1`, tunnel `10.250.0.5` |
| `pop1` | the near PoP: web gateway, firewall policy per site | `198.51.100.2`, and `10.255.53.1` towards its resolver |
| `pdns1` | the PoP's DNS resolver, a server of its own behind `pop1`, with Unbound installed and stopped | `10.255.53.2` |
| `web` | the in-lab Internet's sites and its DNS server (`dnsmasq`), which knows both names on the list | `192.0.2.53` |

`harbor-login.example` is `192.0.2.17` and `dl.badware.example` is `192.0.2.18` on `web`. Both serve one line of
harmless text: they stand in for the real thing, and nothing in this lab is malware.

## Concepts for this lab

### A resolver is a place to put a policy

A device doesn't look names up itself. Its stub resolver sends each question to the one server named in
`/etc/resolv.conf` (or handed out by the network), and that **recursive resolver** finds the answer, from its cache
or by asking other servers, and sends it back. Whoever runs that resolver sees every name every device asks for,
and decides what it answers. That is the idea behind protective DNS: the resolver applies a policy before it
answers, so a device that never gets an address for a name never opens a connection to it, by any protocol.

Here the resolver is **Unbound** (NLnet Labs), on `pdns1`. It doesn't ask the Internet's root servers: this lab has
none. A `forward-zone` for the root, `.`, sends every question it can't answer from its cache to `web`'s DNS server,
as many company resolvers forward to their provider's.

| `unbound.conf` line | Meaning |
|---|---|
| `interface: 10.255.53.2` | the address it listens on, port 53, over the User Datagram Protocol (UDP) and the Transmission Control Protocol (TCP) (and `127.0.0.1`, for tests on `pdns1` itself) |
| `access-control: 10.0.0.0/8 allow` | who may ask: the branches' networks. Anyone else is refused (Unbound's default) |
| `username: ""`, `chroot: ""` | stay as root, in the normal file system: a lab simplification (the Security lens says why a real one drops both) |
| `logfile:`, `log-queries: yes`, `verbosity: 1` | write a line for every question, with the address that asked, to `/var/log/unbound.log` |
| `cache-max-ttl: 60`, `cache-max-negative-ttl: 10` | keep answers at most 60 seconds, and "no such name" 10, so a policy change shows quickly |
| `include: "/etc/unbound/unbound.conf.d/*.conf"` | read the files there too: Task 2 puts the policy in one |
| `forward-zone: name: "."`, `forward-addr: 192.0.2.53` | send every question for the whole tree to `web`'s server |

### A Response Policy Zone: the policy as DNS data

A **Response Policy Zone (RPZ)** writes a DNS policy as an ordinary zone file, so it can be kept in a file or
copied from server to server like any other zone. It was described by Paul Vixie and Vernon Schryver in an
Internet-Draft, `draft-vixie-dnsop-dns-rpz-00` (2018, now expired, never a Request for Comments (RFC)); Unbound supports it since version
1.10 and the whole draft since 1.14 (Unbound documentation, Response Policy Zones). This lab's Unbound is 1.20.

The draft is the late write-up of an older design (Introduction): writing the policy as a zone lets it be
copied between servers with an ordinary zone transfer (§2). The price is that every action has to be spelled as a DNS
record: the draft encodes most of them as canonical name (CNAME) records with special targets (§3), as the next table shows.

Each record in the zone is a rule. Its owner name is the **trigger**, what the rule matches; its data is the
**action**, what the resolver answers instead. This lab uses the **query name trigger** (draft §4.2): the owner name,
less the zone's own name, is the name asked for. Other triggers match the client's address, an address in the
answer, or the name servers on the way (§4.1, §4.3–§4.5).

| Record in the zone | Action (draft §3) | What the till gets |
|---|---|---|
| `harbor-login.example A 198.51.100.2` | Local Data (§3.6): the records given here | the address `198.51.100.2`: the PoP's block page |
| `badware.example CNAME .` | NXDOMAIN (§3.1) | "no such name", as if the site never existed |
| `*.badware.example CNAME .` | NXDOMAIN, for every name under it | the same, for `dl.badware.example` and the rest |
| `name CNAME *.` | NODATA, no data (§3.2) | the name exists, but has no record of that type |
| `name CNAME rpz-passthru.` | PASSTHRU (§3.3) | the real answer: an exception to a wider rule |
| `name CNAME rpz-drop.` | DROP (§3.4) | no answer at all |

A wildcard covers the names under a name, not the name itself, so blocking a domain and everything in it takes two
records (draft §4.2). The zone also needs the two records every zone has, a Start of Authority (`SOA`) and a name
server (`NS`); their values don't matter for a policy zone read from a file.

To use the zone, Unbound needs two things in its configuration (unbound.conf(5), Response Policy Zone Options):

| Line | Meaning |
|---|---|
| `module-config: "respip iterator"` | the modules each question passes: `respip`, which applies the policy, before `iterator`, which finds answers. The documentation says the `respip` module must be added |
| `rpz:` `name: "rpz.harbor"` | a policy zone, and the zone's name (its `$ORIGIN`) |
| `zonefile: "/etc/unbound/rpz/harbor.rpz"` | read it from this local file. A real resolver would also name a `primary:` or `url:` to fetch updates; this lab has no Internet, so the file is all there is |
| `rpz-log: yes`, `rpz-log-name: "harbor-dns-policy"` | log every action applied, with this name in the line |

### What DNS filtering can't see

The policy acts on questions that reach `pdns1`. A device can get an address without asking it:

| Way around | What happens | What closes it |
|---|---|---|
| asking another DNS server | the till sends its question to `192.0.2.53` directly, which knows nothing of the policy | the firewall at the PoP lets branch DNS go only to the PoP's resolver: port 53, TCP and UDP, and 853, the port of DNS over Transport Layer Security (TLS, RFC 7858) and DNS over QUIC (a transport on UDP, RFC 9000, its name once short for Quick UDP Internet Connections; RFC 9250) |
| DNS over HTTP Secure (HTTPS), DoH | DNS questions inside ordinary HTTPS to a DoH server, port 443 (RFC 8484 §8.1): to a firewall it is web traffic | not a port rule: the web gateway blocks the DoH servers' names, and managed devices are set to use the company resolver |
| connecting to an address directly | a till that has the address (from a link, a cache, a hosts file) needs no DNS at all | the controls that see the connection itself: the web gateway's policy and the firewall |

DoH is hard to stop on purpose. Its standard names two use cases, the first being "preventing on-path devices
from interfering with DNS operations" ([RFC 8484 §1](https://www.rfc-editor.org/rfc/rfc8484.html#section-1)): a
program that chooses its own DoH server is working as designed, and the network's answer has to be the device's
settings and the web gateway, not the resolver.

This lab has no DoH server, so DoH appears only in that table. Asking another server and connecting directly are
both tried in Part 3.

## Part 1: a resolver at the PoP

```show
title: pc2's question goes to the PoP's resolver
text: Step through Task 1 and pc2's first question.
simplifies: The tunnel between br2 and pop1 is drawn as the path through inet that carries it.
simulate:
  - caption: Today pc2 asks web's DNS server, 192.0.2.53. Its question goes down branch 2's tunnel, and pop1's policy for branch 2 lets DNS to that server through.
    send:
      - {path: [pc2, br2, inet, pop1, inet, web], label: "www.news.example?", color: "#868e96"}
  - caption: After Task 1 pc2 asks 10.255.53.2 instead, pdns1 behind pop1. pop1's policy needs a rule for it, or site_br2's last rule drops it.
    send:
      - {path: [pc2, br2, inet, pop1, pdns1], label: "www.news.example?", color: "#e8590c"}
    ports: {pop1:eth2: {text: "site_br2: 53 → pdns1", tone: info}}
  - caption: pdns1 logs the question with pc2's address, then forwards it to web's server, through pop1, which sends it out with its own address.
    send:
      - {path: [pdns1, pop1, inet, web], label: "forward", color: "#1c7ed6"}
    ports: {pdns1:eth1: {text: "log: 10.2.0.10", tone: info}}
  - caption: The answer comes back to pdns1, which caches it for at most 60 seconds and answers pc2.
    send:
      - {path: [web, inet, pop1, pdns1], label: "192.0.2.11", color: "#c2255c"}
      - {path: [pdns1, pop1, inet, br2, pc2], label: "192.0.2.11", color: "#c2255c", at: 1}
```

**Predict.** `pop1` doesn't apply Network Address Translation (NAT) to what it sends to `pdns1`, only what leaves on its Internet link. Which address will
`pdns1`'s log show for `pc2`'s question: `pc2`'s, `br2`'s or `pop1`'s?

**Task 1.** Three nodes. On `pdns1`, write Unbound's configuration and start it:

```bash on:pdns1
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 10.255.53.2
  interface: 127.0.0.1
  do-ip6: no
  access-control: 10.0.0.0/8 allow
  access-control: 127.0.0.0/8 allow
  username: ""
  chroot: ""
  pidfile: "/run/unbound.pid"
  use-syslog: no
  logfile: "/var/log/unbound.log"
  log-queries: yes
  verbosity: 1
  cache-max-ttl: 60
  cache-max-negative-ttl: 10
include: "/etc/unbound/unbound.conf.d/*.conf"
forward-zone:
  name: "."
  forward-addr: 192.0.2.53
CONF
unbound-checkconf /etc/unbound/unbound.conf
unbound -c /etc/unbound/unbound.conf
```

`unbound-checkconf` reads the file and says `no errors` or names the line it can't read; `unbound -c` starts the
resolver, which then runs in the background. `do-ip6: no`: this lab has no IPv6.

On `pop1`, let branch 2's DNS reach the resolver. `nft insert rule` puts the rule at the top of `site_br2`, before
its last rule, which drops everything not allowed:

```bash on:pop1
nft insert rule inet fwaas site_br2 ip daddr 10.255.53.2 meta l4proto '{ tcp, udp }' th dport 53 counter name br2_allowed accept
```

| Part of the rule | Meaning |
|---|---|
| `ip daddr 10.255.53.2` | to the PoP's resolver |
| `meta l4proto '{ tcp, udp }'` | TCP or UDP: DNS uses both (a large answer is retried over TCP). The quotes keep the shell from reading the braces |
| `th dport 53` | destination port 53 in the transport header, whichever of the two it is |
| `counter name br2_allowed accept` | count it with branch 2's allowed traffic, and let it through |

On `pc2`, the till, ask the PoP's resolver from now on. A real branch would hand the address out with the
Dynamic Host Configuration Protocol (DHCP); here it is one line:

```bash on:pc2
printf 'nameserver 10.255.53.2\n' > /etc/resolv.conf
```

Ask for a name, then read the resolver's log on `pdns1`:

```bash on:pc2
dig www.news.example
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 62822
;; flags: qr rd ra; QUERY: 1, ANSWER: 1, AUTHORITY: 0, ADDITIONAL: 1
…
;; ANSWER SECTION:
www.news.example.	0	IN	A	192.0.2.11

;; Query time: 5 msec
;; SERVER: 10.255.53.2#53(10.255.53.2) (UDP)
```

```bash on:pdns1
grep www.news.example /var/log/unbound.log | tail -n 3
```

```text
[1798241302] unbound[89:0] info: 10.2.0.10 www.news.example. A IN
[1798241303] unbound[89:0] info: 10.2.0.10 www.news.example. A IN
[1798241330] unbound[89:0] info: 10.2.0.10 www.news.example. A IN
```

### What happened

`SERVER: 10.255.53.2#53` is the PoP's resolver: `pc2`'s stub resolver now asks it, over UDP. `ra` (recursion
available) in the flags says the server will look names up for the client. The answer is the same `192.0.2.11` as
before: `pdns1` asked `web`'s server for it, through `pop1`.

Each `log-queries` line has the time in seconds since 1970 in brackets, the program and its process and thread
numbers (`unbound[89:0]`), the level (`info:`), then the question: the client's address, the name with its final
dot, the record type and the class. The client is `10.2.0.10`, `pc2` itself, which answers the Predict: `pop1`
routes the question from the tunnel to `pdns1` without NAT. (The three lines are three questions: the lab's own
checks asked too.)

```quiz
question: "Why does pdns1's log show the till's own address, 10.2.0.10?"
choices:
  - text: "pop1 routes the question from branch 2's tunnel to pdns1 without NAT; it NATs only what leaves on its Internet link"
    correct: true
    why: "pop1's pop_nat table masquerades on oifname eth1 only. A resolver that sees each device's address can log and act per device."
  - text: "Unbound reads the address from the DNS question itself"
    why: "A DNS question carries no client address; the resolver sees the source address of the packet."
  - text: "WireGuard adds the address to every packet"
    why: "WireGuard carries the till's packet unchanged inside the tunnel; pop1 delivers it with its own source address, 10.2.0.10."
```

## Part 2: the policy as a Response Policy Zone

```show
title: Two names on the list, two answers
text: Step through pc2 asking for the two names on the security team's list after Task 2.
simulate:
  - caption: pc2 asks for harbor-login.example. respip finds the name in the policy zone, a Local Data rule, and answers with its record. No question goes to web's server.
    send:
      - {path: [pc2, br2, inet, pop1, pdns1], label: "harbor-login.example?", color: "#e8590c"}
      - {path: [pdns1, pop1, inet, br2, pc2], label: "198.51.100.2", color: "#c92a2a", at: 1}
    ports: {pdns1:eth1: {text: "rpz: local-data", tone: bad}}
  - caption: pc2 opens the page at that address. The PoP's web server answers with the block page, which says why.
    send:
      - {path: [pc2, br2, inet, pop1], label: "GET /", color: "#e8590c"}
      - {path: [pop1, inet, br2, pc2], label: "block page", color: "#c2255c", at: 1}
  - caption: pc2 asks for dl.badware.example. The wildcard matches it, and the action is NXDOMAIN, no such name. pc2 has no address to connect to.
    send:
      - {path: [pc2, br2, inet, pop1, pdns1], label: "dl.badware.example?", color: "#e8590c"}
      - {path: [pdns1, pop1, inet, br2, pc2], label: "NXDOMAIN", color: "#c92a2a", at: 1}
    ports: {pdns1:eth1: {text: "rpz: nxdomain", tone: bad}}
  - caption: Every other name is answered as before, from the cache or by asking web's server.
    send:
      - {path: [pdns1, pop1, inet, web], label: "www.news.example?", color: "#1c7ed6"}
```

**Predict.** Before the task, what does `pc2` get for `dl.badware.example`? And once the policy says NXDOMAIN, how
would a user tell "blocked" from "mistyped"?

**Task 2.** On `pdns1`, write the policy zone and tell Unbound to use it, then start it again:

```bash on:pdns1
cat > /etc/unbound/rpz/harbor.rpz <<'ZONE'
$ORIGIN rpz.harbor.
$TTL 60
@                     IN SOA localhost. hostmaster.harbor.example. (1 3600 600 86400 60)
@                     IN NS  localhost.
harbor-login.example  IN A     198.51.100.2
badware.example       IN CNAME .
*.badware.example     IN CNAME .
ZONE
cat > /etc/unbound/unbound.conf.d/rpz.conf <<'CONF'
server:
  module-config: "respip iterator"
rpz:
  name: "rpz.harbor"
  zonefile: "/etc/unbound/rpz/harbor.rpz"
  rpz-log: yes
  rpz-log-name: "harbor-dns-policy"
CONF
unbound-checkconf /etc/unbound/unbound.conf
pkill -x unbound; sleep 1; unbound -c /etc/unbound/unbound.conf
```

| Zone line | Meaning |
|---|---|
| `$ORIGIN rpz.harbor.` | names in the file that don't end in a dot get `rpz.harbor.` added: `harbor-login.example` is `harbor-login.example.rpz.harbor.`, the trigger for the name `harbor-login.example` |
| `$TTL 60` | answers made from this zone may be cached for 60 seconds |
| `@ IN SOA …`, `@ IN NS localhost.` | the two records every zone needs; `@` is the zone's own name |
| the last three lines | the rules: the Concepts table |

`pkill -x unbound` stops the running resolver (`-x`: a process named exactly `unbound`), so the new start reads both
files. Ask for the three names on `pc2`, and open the look-alike:

```bash on:pc2
dig +short harbor-login.example
dig dl.badware.example | grep -E 'status:|SOA'
dig +short www.news.example
curl -s http://harbor-login.example/
```

```text
198.51.100.2
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 60131
192.0.2.11
Blocked by Harbor Freight Lines' DNS policy: this name is on the security team's list. Questions: the IT service desk.
```

The whole answer for the malware site (`dig dl.badware.example`):

```text
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 17470
;; flags: qr aa rd ra; QUERY: 1, ANSWER: 0, AUTHORITY: 0, ADDITIONAL: 1
…
;; QUESTION SECTION:
;dl.badware.example.		IN	A

;; Query time: 30 msec
;; SERVER: 10.255.53.2#53(10.255.53.2) (UDP)
```

The look-alike now resolves to the PoP's address, and the page there is the block page; the malware site doesn't
exist; the news site is as before. The `SOA` the command looked for isn't there: the answer has `AUTHORITY: 0`,
so it says nothing about who is responsible for the name, and the `aa` flag (authoritative answer) is set,
because the resolver made the answer itself from its policy. A user sees the same "not found" as for a typo:
that answers the second half of the Predict, and is why the look-alike gets a page instead.

The block page came through `pop1`'s web gateway like any page from branch 2: Squid's log on `pop1` has
`10.2.0.10 TCP_MISS/200 GET http://harbor-login.example/`. Squid forwarded it to the address `pc2` connected
to, `pop1`'s own web server, even though its own DNS server gives a different address for the name: Squid's
`host_verify_strict` documentation says an intercepted request whose name doesn't match its destination address
goes to the client's original destination, and its answer isn't cached.

### Read the log line

Each applied action writes one line to `pdns1`'s log:

```bash on:pdns1
grep 'rpz: applied' /var/log/unbound.log
```

```text
[1798241496] unbound[360:0] info: rpz: applied [harbor-dns-policy] harbor-login.example. rpz-local-data 10.2.0.10@35690 harbor-login.example. A IN
[1798241496] unbound[360:0] info: rpz: applied [harbor-dns-policy] *.badware.example. rpz-nxdomain 10.2.0.10@58754 dl.badware.example. A IN
…
[1798241722] unbound[360:0] info: rpz: applied [harbor-dns-policy] harbor-login.example. rpz-local-data 10.2.0.10@49855 harbor-login.example. AAAA IN
[1798241754] unbound[360:0] info: rpz: applied [harbor-dns-policy] *.badware.example. rpz-nxdomain 10.2.0.10@39807 dl.badware.example. A IN
```

Field by field, the second line:

| Field | Example | Says |
|---|---|---|
| time | `[1798241496]` | when, in seconds since 1970 |
| program | `unbound[360:0] info:` | Unbound, its process and thread, the log level |
| `rpz: applied` | | a policy rule changed the answer |
| `[harbor-dns-policy]` | | the `rpz-log-name` of the zone whose rule matched |
| trigger | `*.badware.example.` | the rule that matched, as written in the zone: here the wildcard, not the name asked |
| action | `rpz-nxdomain` | what the rule did; `rpz-local-data` for the look-alike |
| client | `10.2.0.10@58754` | who asked, and from which port |
| question | `dl.badware.example. A IN` | the name, type and class that were asked |

The look-alike has two lines per lookup, `A` and `AAAA`: `curl` asked for an IPv4 and an IPv6 address, and the
rule matched both, though the zone has only an `A` record for it. Every line names `10.2.0.10`: the resolver
knows which till asked, which the security team needs to follow up a click on the look-alike.

```quiz
question: "The security team wants to know which tills tried to reach the look-alike this week. Where is that answer?"
choices:
  - text: "In the resolver's rpz: applied lines: each names the client's address, the name and the action"
    correct: true
    why: "rpz-log writes a line per applied action with the client address, because pop1 delivers the question without NAT."
  - text: "In web's DNS log"
    why: "With the policy in place, pdns1 answers the look-alike itself; web's server never hears the question."
  - text: "Nowhere: a blocked name leaves no trace"
    why: "rpz-log: yes is what leaves the trace. Without it the block would still work, but silently."
```

## Part 3: what DNS filtering can't see

```show
title: Two ways around the resolver, and the rule that closes one
text: Step through pc2 going around pdns1, then Task 3.
simulate:
  - caption: pc2 asks web's DNS server directly. site_br2 still has its rule from sse-pop-fwaas letting DNS to 192.0.2.53 through, and web's server knows nothing of the policy.
    send:
      - {path: [pc2, br2, inet, pop1, inet, web], label: "dl.badware.example?", color: "#e8590c"}
      - {path: [web, inet, pop1, inet, br2, pc2], label: "192.0.2.18", color: "#c2255c", at: 1}
  - caption: pc2 connects to the address directly. No DNS question is asked, so pdns1 never sees it. The web gateway intercepts it, but has no category for the name.
    send:
      - {path: [pc2, br2, inet, pop1, inet, web], label: "GET dl.badware.example", color: "#e8590c"}
    ports: {pop1:eth1: {text: "Squid: no rule", tone: warn}}
  - caption: After Task 3, pop1's policy for branch 2 drops DNS to anyone but pdns1, and counts it.
    send:
      - {path: [pc2, br2, inet, pop1], label: "→ 192.0.2.53:53", color: "#c92a2a", drop: "br2_dns_bypass"}
  - caption: Questions to pdns1 still pass, and the policy still answers them.
    send:
      - {path: [pc2, br2, inet, pop1, pdns1], label: "www.news.example?", color: "#2b8a3e"}
```

**Predict.** The policy blocks `dl.badware.example` at `pdns1`. Name two ways `pc2` can still reach it, with the
network as it is now.

Try both from `pc2`. `@192.0.2.53` sends the question to that server instead of the one in `/etc/resolv.conf`;
`curl --resolve NAME:PORT:ADDRESS` connects to the address given, with the name in the request, and asks no DNS:

```bash on:pc2
dig +short @192.0.2.53 dl.badware.example
curl -s --resolve dl.badware.example:80:192.0.2.18 http://dl.badware.example/
```

```text
192.0.2.18
dl.badware.example: a stand-in for a malware download site (harmless text)
```

Both worked. `web`'s DNS server has no policy and gave the address; and with the address, the page came
without any DNS at all. `pop1`'s web gateway intercepted the request and logged it (`10.2.0.10 TCP_MISS/200 GET
http://dl.badware.example/`), but no category of its lists names the site, so it let it through.

**Task 3.** On `pop1`, let branch 2's DNS go to the PoP's resolver and nowhere else. First list branch 2's
chain with its handles: `-a` prints each rule's handle, its number in the chain, after `# handle`:

```bash on:pop1
nft -a list chain inet fwaas site_br2
```

```text
table inet fwaas {
	chain site_br2 { # handle 3
		ip daddr 10.255.53.2 meta l4proto { tcp, udp } th dport 53 counter name "br2_allowed" accept # handle 21
		ip daddr 192.0.2.53 udp dport 53 counter name "br2_allowed" accept # handle 16
		tcp dport { 80, 443 } counter name "br2_allowed" accept # handle 18
		counter name "br2_denied" drop # handle 19
	}
}
```

Add a counter and a rule that drops DNS on port 53 and 853 to any other address, then delete the old rule for
`192.0.2.53` by its handle (16 in this run; use the number your own listing shows):

```bash on:pop1
nft add counter inet fwaas br2_dns_bypass
nft insert rule inet fwaas site_br2 ip daddr != 10.255.53.2 meta l4proto '{ tcp, udp }' th dport '{ 53, 853 }' counter name br2_dns_bypass drop
nft delete rule inet fwaas site_br2 handle 16
```

| Part of the rule | Meaning |
|---|---|
| `ip daddr != 10.255.53.2` | to any address but the PoP's resolver |
| `th dport '{ 53, 853 }'` | DNS, and DNS over TLS or QUIC |
| `counter name br2_dns_bypass drop` | count it on a counter of its own, so a till that tries is visible, and drop it |

Try both ways around again, and read the counter:

```bash on:pc2
dig +time=2 +tries=1 @192.0.2.53 dl.badware.example; echo "rc=$?"
curl -s --resolve dl.badware.example:80:192.0.2.18 http://dl.badware.example/
```

```text
;; communications error to 192.0.2.53#53: timed out
…
;; no servers could be reached
rc=9
dl.badware.example: a stand-in for a malware download site (harmless text)
```

```bash on:pop1
nft list chain inet fwaas site_br2; nft list counter inet fwaas br2_dns_bypass
```

```text
table inet fwaas {
	chain site_br2 {
		ip daddr != 10.255.53.2 meta l4proto { tcp, udp } th dport { 53, 853 } counter name "br2_dns_bypass" drop
		ip daddr 10.255.53.2 meta l4proto { tcp, udp } th dport 53 counter name "br2_allowed" accept
		tcp dport { 80, 443 } counter name "br2_allowed" accept
		counter name "br2_denied" drop
	}
}
table inet fwaas {
	counter br2_dns_bypass {
		packets 2 bytes 174
	}
}
```

### What happened

The question to `web`'s server got no answer: `dig` waited its 2 seconds, tried once, and gave up with exit code
9, "no servers could be reached". `pop1` dropped it, and counted it: the counter is the security team's view of
tills that try to go around the policy (2 packets here: the lab's own check tried too). Questions to `pdns1`
still pass, and still get the policy's answers.

The direct connection still worked. A firewall rule on DNS ports can't stop a device that already has an
address; only a control that sees the connection itself can, and here the web gateway let it through because
it has no list naming the site. That is why protective DNS is one layer among the PoP's controls, not a
replacement for them (Further consideration 2).

```quiz
question: "A browser on a till is set to use DNS over HTTPS to a public DoH server. What does Task 3's rule do about it?"
choices:
  - text: "Nothing: DoH is HTTPS on port 443, which branch 2 may send; it takes the web gateway (the DoH server's name) or the device's settings"
    correct: true
    why: "RFC 8484 carries DNS in HTTPS on the HTTPS port. A port rule can't tell it from web browsing."
  - text: "It drops it, because DoH uses port 853"
    why: "853 is DNS over TLS and DNS over QUIC. DoH uses HTTPS, port 443."
  - text: "pdns1 answers it, because the till's resolver is set to pdns1"
    why: "A browser with DoH on asks its DoH server itself, not the system's resolver."
```

## Verify

```console
labctl check sse-pop-protective-dns
```

## Security lens

- A resolver with a policy is a control that fails quietly: if it stops, or the policy zone stops updating, names
  resolve again and nothing logs an error. Test it from a branch every day with a name that must be blocked, the
  way the security team tests the web gateway with the European Institute for Computer Antivirus Research (EICAR) test file.
- The resolver's log is a list of every name every till asked for: useful in an incident, and personal data the
  rest of the time. Keep it as long as the company's policy says, and no longer.
- NXDOMAIN hides the reason: the user sees "site not found" and tries again, or calls the service desk. A block page
  explains, but only for the web, and over HTTPS the browser checks the page's certificate against the blocked
  name, so the page shows only where the device trusts a certificate made for that name. Choose per rule.
- This lab's Unbound runs as root with no `chroot`, to keep the files simple. A real resolver keeps Unbound's
  defaults, which drop to an unprivileged user and a `chroot`.
- A policy zone from a feed is a list someone else wrote. Use PASSTHRU (`CNAME rpz-passthru.`) for the company's own
  names, so a mistake in a feed can't block them, and keep the feed's zone in its own `rpz:` clause after the
  exceptions: the first zone that matches ends the lookup (unbound.conf(5)).

## Further consideration

1. Branch 1 moves between `pop1` and `pop2` in the next labs. What would each PoP need for its laptops to keep
   protective DNS whichever PoP they use, and why might a provider give its resolvers the same address at every
   PoP?
2. The direct-address download in Part 3 still worked after Task 3. Which control in this series could block it,
   and with what list? What would it need to know that DNS didn't?
3. Some RPZ feeds list names by when they were first seen, not by what they do. What would you block that way,
   and what would break?

## Reference

- [Unbound: unbound.conf(5), Response Policy Zone Options](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html#response-policy-zone-options): `rpz:`, `zonefile`, `rpz-log`, `rpz-log-name`, the `respip` module, triggers and actions supported (Concepts, Part 2)
- [Unbound: Response Policy Zones](https://unbound.docs.nlnetlabs.nl/en/latest/topics/filtering/rpz.html): the versions that added RPZ and its full trigger set (Concepts)
- [draft-vixie-dnsop-dns-rpz-00, DNS Response Policy Zones (RPZ)](https://datatracker.ietf.org/doc/html/draft-vixie-dnsop-dns-rpz-00): P. Vixie and V. Schryver, June 2018: §2 the policy published by zone transfer, §3 actions and their encodings, §4.2 the query name trigger and wildcards, §10 history (designed in 2009) (Introduction, Concepts, Part 2)
- [RFC 7858, DNS over TLS](https://www.rfc-editor.org/rfc/rfc7858.html) and [RFC 9250, DNS over Dedicated QUIC Connections](https://www.rfc-editor.org/rfc/rfc9250.html): port 853 (Concepts, Part 3)
- [RFC 8484, DNS Queries over HTTPS (DoH)](https://www.rfc-editor.org/rfc/rfc8484.html) (P. Hoffman, P. McManus, October 2018): DNS inside HTTPS, on the HTTPS port (§8.1); §1 its use cases, the first preventing on-path interference (Concepts, Part 3)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): `insert rule`, `-a` and handles, `th dport`, named counters (Parts 1 and 3)
- [Squid: host_verify_strict](https://www.squid-cache.org/Doc/config/host_verify_strict/): an intercepted request whose name doesn't match its address (Part 2)
- [dig(1)](https://manpages.debian.org/trixie/bind9-dnsutils/dig.1.en.html): `@server`, `+short`, `+time`, `+tries` (Parts 1 to 3)
- This lab's dispatcher capture of Dec 25, 2026: every output above
