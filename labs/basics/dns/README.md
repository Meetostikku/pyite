# Names to addresses: DNS

## Introduction

**The problem, and where the answer came from.** Humans remember names, but routers forward by Internet Protocol (IP) address. In the early days, one
central `hosts` file listed every name and its address. That stopped scaling in the 1980s. Request
for Comments (RFC) 1034 and 1035 replaced it with the Domain Name System (DNS): a database that is split up and arranged as a
hierarchy.

**Why the single file failed.** Why the single file stopped working explains the design: one central copy meant ever more traffic
to send it out, and a wait for one office to make every change. A fold in "Concepts for this lab" gives the full account,
and the reading `basics-reading-dhcp-dns` adds the design goals that came out of it.

**Where this lab fits.** The module's first lesson, `basics-primer`, put turning a name into an
address among the first jobs a host does. This lab builds a complete mini-Internet of name servers
so you can watch each step. It follows `basics-dhcp`, and `basics-troubleshooting`, the module's
last lab, uses everything so far.

## Before you start

- `basics-packets`: User Datagram Protocol (UDP) and ports. The Domain Name System (DNS) uses UDP port 53.
- `basics-ipv4-addressing`: addresses and subnets.
- A name server's address usually reaches a host by Dynamic Host Configuration Protocol (DHCP), the
  subject of the lab before this one. You don't need its details here.

`dig` is the DNS tool used throughout: `dig <name>` asks the resolver in `/etc/resolv.conf`, and
`dig <name> @<server>` asks a particular server.

## Scenario

People remember names, and packets need addresses. **DNS** turns one into
the other. Every web page, email and Application Programming Interface (API) call starts with a DNS lookup, so when DNS breaks,
everything looks broken.

This lab contains a complete, tiny Internet DNS: its own root server, a server for the top-level
domain `lab.`, and a server for the domain `pyite.lab.`. A resolver does the looking-up for `client`.
Today `client` can't open `http://www.pyite.lab/`, and the domain's owner wants new names added.

| Node | Role | Address |
|---|---|---|
| `client` | a computer that wants to open web pages | `10.0.0.10` |
| `resolver` | the recursive resolver: looks things up on the client's behalf (unbound) | `10.0.0.53` |
| `root` | the root server: knows who runs each top-level domain (nsd) | `10.0.0.2` |
| `tld` | the server for `lab.` (nsd) | `10.0.0.3` |
| `ns1` | the authoritative server for `pyite.lab.` and its reverse names (nsd) | `10.0.0.4` |
| `web` | the web server `www.pyite.lab` | `10.0.0.80` |

Everything sits on one local area network (LAN), `10.0.0.0/24`, through `sw1`, standing in for the Internet.

## Concepts for this lab

This lab builds a complete mini-Internet DNS, so you can watch every step: a lookup, an
edit to a zone, a reverse lookup and the cache. For the full background, alongside Dynamic Host
Configuration Protocol (DHCP), read `basics-reading-dhcp-dns`.

<details class="deeper"><summary>Going deeper: why the single hosts file stopped working</summary>

RFC 1034, written by P. Mockapetris of the Information Sciences Institute in November 1987, gives
three reasons why the single hosts file stopped working ([RFC 1034
§2.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.1)):

- The Network Information Center (NIC) kept every name in one file, which every host copied by File
  Transfer Protocol (FTP). The bandwidth spent sending out each new version grew with the square of
  the number of hosts.
- Organizations running their own networks of workstations had to wait for the NIC to edit the file
  before a change was visible to everyone else.
- Applications needed a general-purpose name service, not just a list of host addresses.

Mockapetris had first described the domain system in RFC 882 and RFC 883, in November 1983 ([RFC
882](https://www.rfc-editor.org/rfc/rfc882.html)).

</details>

### Hierarchy, delegation, glue and the three roles

DNS is a tree, drawn upside down, with its root at `.`. A **Fully Qualified Domain Name (FQDN)**
ends with that trailing dot, for example `www.pyite.lab.`. You read it from right to left, from the
most general part to the most specific.

Each branch of the tree is a **zone**, run on its own. A parent zone **delegates** a branch to the
child's name servers with `NS` (Name Server) records.

Sometimes the child's name server lives
*inside* the child zone, like `ns1.pyite.lab.` serving `pyite.lab.`. Then there is a chicken-and-egg
problem: to find `ns1`'s address, a resolver would have to ask `ns1`. So the parent zone also carries
a **glue record**. That is an `A` (or `AAAA`) record for `ns1.pyite.lab.`, returned in the
`ADDITIONAL` section.

Three roles share every lookup (RFC 9499):

- **Stub resolver:** the small client on a computer that depends on a recursive resolver to do the
  lookup. On Linux it is configured
  in `/etc/resolv.conf`. It sends one **recursive** query (`rd = 1`, recursion desired) to its
  resolver, and waits for the final answer.
- **Recursive resolver:** here `resolver`, running Unbound. It does the heavy lifting. It starts from
  its built-in **root hints**, the IP addresses of the root servers. From there it walks down the
  tree with **iterative** queries (`rd = 0`). It follows each `NS` referral and glue record: root,
  then top-level domain, then the authoritative server. It caches the result, and answers the client
  with `ra = 1` (recursion available).
- **Authoritative server:** here `root`, `tld` and `ns1`, running NSD. It holds the master zone
  files for its own domain. It answers directly, with the Authoritative Answer flag set (`aa = 1`).
  It never does recursion on a client's behalf.

### DNS transport, message flags and response codes

DNS queries normally travel over UDP **port 53**. One request and one response packet is all it
takes, so there's no Transmission Control Protocol (TCP) handshake to wait for. Sometimes the
response is too big for UDP. Then the server sets the **Truncated** flag (`tc`), and the client
retries over **TCP port 53** by itself (RFC 7766 §4). TCP port 53 is also used for zone transfers between primary
and secondary servers.

```figure
type: header
title: DNS message header
note: "Layout from RFC 1035."
fields:
  - {name: Identification, short: ID, bits: 16, about: "Copied from query to answer so the client can match them"}
  - {name: Query/Response, short: QR, bits: 1, about: "0 is a query, 1 is a response"}
  - {name: Opcode, bits: 4, about: "Kind of query; 0 is a standard query"}
  - {name: Authoritative Answer, short: AA, bits: 1, about: "The answering server owns the zone"}
  - {name: Truncated, short: TC, bits: 1, highlight: true, about: "Answer did not fit in UDP: retry over TCP"}
  - {name: Recursion Desired, short: RD, bits: 1, about: "Client asks the server to do the full lookup"}
  - {name: Recursion Available, short: RA, bits: 1, about: "Server is willing to do the full lookup"}
  - {name: Reserved, short: Z, bits: 3, about: "Must be zero"}
  - {name: Response Code, short: RCODE, bits: 4, about: "Outcome: 0 no error, 2 server failure, 3 name does not exist, 5 refused"}
  - {name: Question Count, short: QDCOUNT, bits: 16, about: "Entries in the Question section"}
  - {name: Answer Count, short: ANCOUNT, bits: 16, about: "Records in the Answer section"}
  - {name: Authority Count, short: NSCOUNT, bits: 16, about: "Records in the Authority section"}
  - {name: Additional Count, short: ARCOUNT, bits: 16, about: "Records in the Additional section"}
```

Every DNS packet starts with a 12-byte header, drawn above. It holds a 16-bit query `ID`, 16 bits of
flags and status, and four 16-bit section counts (`QDCOUNT`, `ANCOUNT`, `NSCOUNT`, `ARCOUNT`). In
`dig` output, those four counts map straight to the four printed sections:

| Section | What it holds |
|---|---|
| **`QUESTION`** | what was asked |
| **`ANSWER`** | the matching records |
| **`AUTHORITY`** | `NS` referrals or `SOA` records |
| **`ADDITIONAL`** | glue records, and Extension Mechanisms for DNS metadata |

The flags say who answered and how:

| Flag | Means |
|---|---|
| `qr` | query or response |
| `aa` | authoritative answer, from the zone's owner |
| `tc` | truncated |
| `rd` | recursion desired, set by the client |
| `ra` | recursion available, set by the resolver |

Compare `dig www.pyite.lab` (to `resolver`) with `dig www.pyite.lab @10.0.0.4` (straight to `ns1`).
The resolver's answer has `ra`, and `ns1`'s has `aa`.

The status line shows the Response Code (RCODE):

| Status | Code | Means |
|---|---|---|
| `NOERROR` | 0 | the query succeeded |
| `SERVFAIL` | 2 | the resolver failed to reach the upstream servers, or to validate |
| `NXDOMAIN` | 3 | the domain name does not exist |
| `REFUSED` | 5 | a policy rejected the query |

Watch for `NOERROR` with `ANSWER: 0`. It means the name exists, but has no record of the type you
asked for: an `MX` query for a host that only has an `A` record, for example.

### Resource records, zone files, reverse DNS and caching

Every DNS **resource record** has five fields:

| Field | Holds |
|---|---|
| `name` | the name the record is about |
| `TTL` | its Time to Live, in seconds |
| `class` | `IN`, for Internet |
| `type` | `A`, `AAAA`, `CNAME`, `MX`, `NS`, `SOA`, `PTR`, `TXT` |
| `value` | the data itself |

Why does every record carry a class as well as a type? Both come from the design goals RFC 1034 sets
out ([RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)). The type lets one name
hold host addresses, mail data and kinds of information nobody had thought of yet, and lets a query
ask for just one kind. The class was there so the same name space could serve different protocol
families, whose address formats differ. This lab uses only the Internet class.

A zone file has three shortcuts. `@` stands for the zone's origin, its own name. `$TTL` sets the
default lifetime. And a name without a trailing dot gets the zone's origin added to it.

Two rules matter in this lab. A `CNAME` alias can't share its name with any other record type
(RFC 2181 §10.1). The only exception is DNS Security Extensions (DNSSEC) signatures. And every zone
begins with one **Start of Authority (`SOA`)** record. Its **serial** number must go up whenever
the zone changes, so that secondary servers know to refresh their copies.

**Reverse DNS** maps an address back to a host name. For IPv4 it reverses the four octets, under
`in-addr.arpa.`: `10.0.0.80` becomes `80.0.0.10.in-addr.arpa.`, which holds a `PTR` record. IPv6
reverses 32 hex nibbles, under `ip6.arpa.`. The reversal puts the most significant octet nearest the root, so a block of
addresses can be delegated down the tree like a forward domain (RFC 1034 §5.2.1 describes the mapping).

Recursive resolvers cache answers. A positive answer is kept for the record's **TTL**; each repeat
query shows it counting down to `0`. The fact that a name *doesn't* exist is cached too: that's
**negative caching** (RFC 2308 §5). It lasts for the smaller of the zone's `SOA` `MINIMUM` field and
the `SOA` record's own TTL, capped by the resolver's configured maximum.

Why may a resolver keep an answer that might go stale, and why does the zone, not the resolver,
choose for how long? Both choices are written into RFC 1034. Its author assumed that being able to
reach information matters more than instant updates or guaranteed consistency. So copies spread with
timeouts, and a resolver that can't refresh keeps believing the old data while it keeps trying ([RFC
1034 §2.3](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.3)).

Where the cost of fetching data,
the speed of updates and the accuracy of caches pull against each other, the goal was that the
source of the data controls the trade-off ([RFC 1034
§2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)). That source is the zone's owner, through
each record's TTL.

The cost is the flip side: once a resolver has cached a record, a change made in
the zone isn't seen through that resolver until the cached copy's TTL runs out.

## Part 1 — Who answers a lookup

### The idea

No server knows every name. DNS is a tree, and each part of the tree is run by someone different.
Each server only knows its own part, plus who to ask about the parts below it. Handing a part of
the tree to someone else is called **delegation**.

```mermaid
flowchart TD
  R["root (.)<br/>root · 10.0.0.2"] -->|delegates lab.| T["lab.<br/>tld · 10.0.0.3"]
  T -->|delegates pyite.lab.| P["pyite.lab.<br/>ns1 · 10.0.0.4"]
  P --> W["www.pyite.lab → 10.0.0.80"]
```

It's like finding a person in a big organization. Reception doesn't know everyone, but it knows
which department to send you to. The department sends you to the right team, and the team knows the
person. In DNS the answers are written down, and each one has an expiry date (Part 3).

Three kinds of program take part:

| Role | Job | Here |
|---|---|---|
| **Stub resolver** | the small client on a computer that asks *one* server and waits | on `client`, set by `/etc/resolv.conf` |
| **Recursive resolver** | does the whole walk down the tree on the stub's behalf, and caches what it learns | `resolver` |
| **Authoritative server** | holds the real records for its part of the tree | `root`, `tld`, `ns1` |

### See it

```bash on:client
cat /etc/resolv.conf
curl -m 5 http://www.pyite.lab/
```

**Predict:** `curl` gives up after five seconds. Which of the three roles is failing, and why?

**Task 1.** Point `client`'s stub resolver at the recursive resolver, `10.0.0.53`, so that `curl`
opens `http://www.pyite.lab/` by name.

```bash on:client
echo "nameserver 10.0.0.53" > /etc/resolv.conf
```

### What happened

`client` had been sending every question to `10.0.0.99`, where nobody is listening. The stub
resolver only knows one thing, the address of its resolver, and that address was wrong. In real
networks DHCP hands it out (option 6, from `basics-dhcp`), so a bad DHCP setting breaks DNS for a
whole office at once.

```show
title: The stub resolver's one setting
text: client's stub resolver sends every question to the one server /etc/resolv.conf names. Task 1 changes that line.
simplifies: The file's first line is what the lab's start-up script writes; the answer is the lab's own run, as the README prints it. curl's error message is left out.
scene: {type: terminal, host: "root@client", prompt: "#", from: "basics-dns: client's start-up script, Task 1, then dig on pyite/host"}
simulate:
  - caption: The file names one server, 10.0.0.99. No host has that address, so no question gets an answer, and curl gives up after five seconds. Every address works; only names fail.
    run:
      cmd: cat /etc/resolv.conf
      out: "nameserver 10.0.0.99"
      hl: {"10.0.0.99": bad}
  - caption: Task 1 writes one line that points the stub at the recursive resolver, 10.0.0.53.
    run:
      cmd: echo "nameserver 10.0.0.53" > /etc/resolv.conf; cat /etc/resolv.conf
      out: "nameserver 10.0.0.53"
      hl: {"10.0.0.53": ok}
  - caption: Now a question gets an answer. The resolver walked the tree and found www.pyite.lab at 10.0.0.80, so curl can open the page.
    run:
      cmd: dig +noall +answer www.pyite.lab
      out: "www.pyite.lab.  300  IN  A  10.0.0.80"
      hl: {"10.0.0.80": ok}
```

```quiz
question: "Before Task 1, `curl http://10.0.0.80/` (by address) would have…"
choices:
  - text: "worked: only name lookups were broken, because the stub was asking a server that doesn't exist"
    correct: true
    why: "With an address there's nothing to look up, so the bad resolver setting doesn't matter."
  - text: "failed too, because DNS was down"
    why: "DNS servers were fine; only the client's pointer to them was wrong, and an address needs no lookup."
  - text: "failed with NXDOMAIN"
    why: "Nothing answered at all, so no NXDOMAIN could come back; and with an address no lookup is made."
```

```quiz
question: "In the delegation walk, why did the root answer the resolver with a referral instead of the address?"
choices:
  - text: "The root only knows its own part of the tree: who serves lab., not what's inside pyite.lab."
    correct: true
    why: "Each server holds its zone plus NS records for the zones it delegates. The root points one step down; only ns1 holds www's record."
  - text: "The root was too busy to look it up"
    why: "Authoritative servers never do the walk for anyone; that's the recursive resolver's job."
  - text: "The resolver asked the wrong question"
    why: "It asked the same question at every step; each server answered from its own part of the tree."
```

Now do the resolver's job by hand. `dig +trace` starts at the root and follows each delegation
(run **Follow the delegation from the root** from the Tests panel):

```bash on:client
dig +trace +nodnssec www.pyite.lab @10.0.0.2
```

```text
lab.            3600  IN  NS  ns.tld.lab.
;; Received 79 bytes from 10.0.0.2#53(a.root.lab)
pyite.lab.      3600  IN  NS  ns1.pyite.lab.
;; Received 76 bytes from 10.0.0.3#53(ns.tld.lab)
www.pyite.lab.  300   IN  A   10.0.0.80
;; Received 92 bytes from 10.0.0.4#53(ns1.pyite.lab)
```

```mermaid
sequenceDiagram
  participant C as client
  participant Rv as resolver
  participant Ro as root
  participant T as tld
  participant N as ns1
  C->>Rv: www.pyite.lab?
  Rv->>Ro: www.pyite.lab?
  Ro-->>Rv: ask tld
  Rv->>T: www.pyite.lab?
  T-->>Rv: ask ns1
  Rv->>N: www.pyite.lab?
  N-->>Rv: 10.0.0.80
  Rv-->>C: 10.0.0.80
```

The root didn't know the answer, and neither did `tld`. Each one pointed one step further down,
sending an `NS` referral plus a **glue** `A` record so the resolver knew the next server's IP.
Only `ns1` gave the answer itself.

```show
title: Recursive walk down the DNS tree
text: client asks resolver once; resolver walks root → tld → ns1, caches 10.0.0.80, and replies to client.
simulate:
  - caption: "client's stub resolver asks the resolver, 10.0.0.53, just once, with rd=1 (recursion desired): please do the whole job for me."
    send:
      - path: [client, sw1, resolver]
        label: "www.pyite.lab? (rd=1)"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Source IP: 10.0.0.10, Destination IP: 10.0.0.53, Destination port: 53, Question: www.pyite.lab A, RD: 1}
        tag: [Question, RD]
  - caption: "The resolver's cache is empty, so it starts at the top and asks the root, 10.0.0.2. The root doesn't know the answer; it refers the resolver to tld, 10.0.0.3, with an NS record plus a glue A record."
    send:
      - path: [resolver, sw1, root]
        label: "www.pyite.lab?"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Source IP: 10.0.0.53, Destination IP: 10.0.0.2, Question: www.pyite.lab A, RD: 0}
        tag: [Destination IP, Question]
      - path: [root, sw1, resolver]
        label: "ask tld (.3)"
        color: "#2b8a3e"
        at: 1.4
        pdu: {proto: DNS Referral, Source IP: 10.0.0.2, Destination IP: 10.0.0.53, Authority: NS for lab., Glue: tld A 10.0.0.3}
        tag: [Authority, Glue]
  - caption: "The resolver asks tld. tld doesn't hold the answer either, and refers it one step further down, to ns1, 10.0.0.4, again with glue."
    send:
      - path: [resolver, sw1, tld]
        label: "www.pyite.lab?"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Source IP: 10.0.0.53, Destination IP: 10.0.0.3, Question: www.pyite.lab A, RD: 0}
        tag: [Destination IP, Question]
      - path: [tld, sw1, resolver]
        label: "ask ns1 (.4)"
        color: "#2b8a3e"
        at: 1.4
        pdu: {proto: DNS Referral, Source IP: 10.0.0.3, Destination IP: 10.0.0.53, Authority: NS for pyite.lab., Glue: ns1 A 10.0.0.4}
        tag: [Authority, Glue]
  - caption: "The resolver asks ns1, which is authoritative for pyite.lab. It answers 10.0.0.80 itself, with aa=1 (authoritative answer)."
    send:
      - path: [resolver, sw1, ns1]
        label: "www.pyite.lab?"
        color: "#1c7ed6"
        pdu: {proto: DNS Query, Source IP: 10.0.0.53, Destination IP: 10.0.0.4, Question: www.pyite.lab A, RD: 0}
        tag: [Destination IP, Question]
      - path: [ns1, sw1, resolver]
        label: "10.0.0.80 (aa=1)"
        color: "#2b8a3e"
        at: 1.4
        pdu: {proto: DNS Response, Source IP: 10.0.0.4, Destination IP: 10.0.0.53, Answer: www.pyite.lab A 10.0.0.80, AA: 1}
        tag: [Answer, AA]
  - caption: "The resolver caches 10.0.0.80 and answers client with ra=1 (recursion available) but no aa: it is passing on what it was told."
    send:
      - path: [resolver, sw1, client]
        label: "10.0.0.80 (ra=1)"
        color: "#2b8a3e"
        pdu: {proto: DNS Response, Source IP: 10.0.0.53, Destination IP: 10.0.0.10, Answer: www.pyite.lab A 10.0.0.80, RA: 1, AA: 0}
        tag: [Answer, RA]
```

The same walk by hand, as `dig +trace` made it from `client`:

```show
title: dig +trace asks each server in turn
text: dig does the resolver's job itself. It asks with recursion off, so each server answers only from its own zone.
simplifies: From the lab's own run, as the README prints it. dig's first question, for the root's own list of servers, is left out.
scene:
  type: ladder
  parties: [{dig: "dig on client"}, {root: "root 10.0.0.2"}, {tld: "tld 10.0.0.3"}, {ns1: "ns1 10.0.0.4"}]
  from: "basics-dns: dig +trace +nodnssec www.pyite.lab @10.0.0.2 on client"
simulate:
  - caption: dig asks the root for www.pyite.lab. The root doesn't know it. It answers with a pointer one step down (a referral, an NS record) plus that server's address (glue).
    send:
      - {from: dig, to: root, label: "where is www.pyite.lab?"}
      - {from: root, to: dig, label: "ask ns.tld.lab for lab. (NS)", at: 0.8, pdu: {proto: DNS referral, Authority: "lab. 3600 IN NS ns.tld.lab.", Size: 79 bytes}, tag: [Authority]}
    mark: {root: {text: "79 bytes", tone: info}}
  - caption: dig asks tld the same question. tld holds lab. but not the records inside pyite.lab, so it points one more step down, to ns1.
    send:
      - {from: dig, to: tld, label: "where is www.pyite.lab?"}
      - {from: tld, to: dig, label: "ask ns1 for pyite.lab. (NS)", at: 0.8, pdu: {proto: DNS referral, Authority: "pyite.lab. 3600 IN NS ns1.pyite.lab.", Size: 76 bytes}, tag: [Authority]}
    mark: {tld: {text: "76 bytes", tone: info}}
  - caption: ns1 holds the pyite.lab zone, so it answers with the address itself, TTL 300 seconds. Three servers, three questions, one answer.
    send:
      - {from: dig, to: ns1, label: "where is www.pyite.lab?"}
      - {from: ns1, to: dig, label: "10.0.0.80 (an A record)", at: 0.8, pdu: {proto: DNS answer, Answer: "www.pyite.lab. 300 IN A 10.0.0.80", Size: 92 bytes}, tag: [Answer]}
    mark: {ns1: {text: "the answer", tone: ok}}
```

<details class="deeper"><summary>Going deeper: what the resolver does at each step</summary>

A **referral** is a normal DNS response with a particular shape. When `root` is asked about
`www.pyite.lab`, it answers with `aa` clear, an empty Answer section, the `NS` record for `lab.` in
the Authority section, and the glue `A` record for `ns.tld.lab` in the Additional section. The
resolver reads that as "not me, ask there", and sends the same question again to the next server.

Before its first lookup the resolver **primes** itself: it asks one of the addresses in its root
hints for the current list of root servers (`. NS`), so an old hints file still works (RFC 8109).

The resolver caches everything it learns on the way, not only the final answer. After this lookup
it holds the `NS` records for `lab.` and `pyite.lab.` for their TTL (3600 seconds in the `root` and `tld` zones here). A question
about `ftp.pyite.lab` a minute later goes straight to `ns1`, skipping `root` and `tld`. So a resolver doesn't go back to the root for every name.

A resolver is careful about which records it believes. Unbound trusts glue only if it is within the authority of the
server that sent it (harden-glue, on by default). A server for `lab.` can supply an address for
`ns1.pyite.lab`, but not for `www.example.com`.

When a zone has several name servers, the resolver chooses between them by measured response time.
Unbound keeps a round-trip estimate per server and picks at random among the ones close to the
fastest, so a slow or dead server is mostly avoided after the first timeout.

</details>

## Part 2 — Records

### The idea

A DNS server answers from a **zone**: a file listing the facts about one domain. Each fact is a
**record**, one per line. Every record has the same five parts, and `dig` prints them in this order:

```text
www.pyite.lab.   300   IN     A      10.0.0.80
name             TTL   class  type   value
```

- **name**: what the record is about.
- **TTL** (time to live): how many seconds anyone may remember this answer before asking again. Part 3 shows it counting down.
- **class**: always `IN`, for Internet. You can ignore it.
- **type**: which question this record answers.
- **value**: the answer. What it looks like depends on the type.

The type matters because one name can answer several different questions. "What's the address of
`pyite.lab`?" and "Where does email for `pyite.lab` go?" are separate questions, stored in separate
records. `dig` asks for an address (type `A`) unless you name another type: `dig MX pyite.lab`.

### The record types you'll meet everywhere

The examples use `example.com`, a name set aside for documentation.

**A: "What's this name's IPv4 address?"** Your browser needs the answer before it can send a single packet to the site.

```text
www.example.com.   300  IN  A     192.0.2.14
```

**IPv6 Address (AAAA): the same question for IPv6.** A name can have both an A and an AAAA record (RFC 3596 defines the type).

```text
www.example.com.   300  IN  AAAA  2001:db8::14
```

**Canonical Name (CNAME): "This name is really another name."** An alias. Ask for `blog`, and the answer is "`blog`
is really `www`". The resolver then looks up `www` for you and returns both records together.

```text
blog.example.com.  300  IN  CNAME www.example.com.
www.example.com.   300  IN  A     192.0.2.14
```

Use a CNAME when one server goes by several names. If `www` moves, you change one A record and
every alias follows. One rule: a name that is a CNAME can't have any other records (RFC 2181 §10.1,
aside from DNSSEC signatures).

**Mail Exchanger (MX): "Where does email for this domain go?"** When someone writes to `ana@example.com`, their mail
server doesn't care about `www`. It asks for the MX records of `example.com`. Each one names a mail
server and gives it a **preference**: lower numbers are tried first, so a domain can list a backup.

```text
example.com.       300  IN  MX    10 mail.example.com.
example.com.       300  IN  MX    20 backup.example.com.
mail.example.com.  300  IN  A     203.0.113.25
```

An MX record gives a server's *name*, never its address, so delivering one email takes two lookups:

```mermaid
flowchart TD
  E["email to ana@example.com"] -->|"MX example.com?"| M["10 mail.example.com"]
  M -->|"A mail.example.com?"| A["203.0.113.25"]
  A --> D["deliver the email"]
```

**Name Server (NS): "Which servers hold this zone?"** These are the signposts you followed in Part 1. `tld` holds
an NS record saying that `pyite.lab.` is served by `ns1.pyite.lab.`, which is how the resolver knew
where to go next. A zone also lists its own NS records.

```text
example.com.       3600 IN  NS    ns1.example.com.
```

**SOA: "Facts about the zone itself."** SOA stands for *start of authority*. Every zone has exactly
one, at the top. Here is `ns1`'s, field by field:

```text
@  SOA  ns1.pyite.lab.  admin.pyite.lab.  1       3600     600    86400   300
        primary server  admin's email     serial  refresh  retry  expire  negative TTL
```

The admin's email is written with a dot instead of the `@`, so it reads `admin@pyite.lab`. The
**serial** is the zone's version number. Copies of the zone on other servers check it to see
whether anything changed. The last three numbers tell those copies how often to check, and how
long to remember that a name doesn't exist.

**TXT: free text.** This record holds any text at all. Two uses are these. One is proving you own a
domain: a cloud provider asks you to publish a code it gave you. The other is listing which servers may send
email for the domain, called Sender Policy Framework (SPF; RFC 7208 §3.1 publishes it in a TXT record).

**PTR** turns an address back into a name. It's the subject of Part 3.

### Reading a zone file

Here's `ns1`'s zone for `pyite.lab.`:

```bash on:ns1
cat /etc/nsd/pyite.lab.zone
```

```text
$TTL 300
@      SOA  ns1.pyite.lab. admin.pyite.lab. 1 3600 600 86400 300
@      NS   ns1
ns1    A    10.0.0.4
www    A    10.0.0.80
```

Zone files use two shortcuts, so the same names aren't typed over and over:

| You write | It means | Why |
|---|---|---|
| `@` | `pyite.lab.` | `@` stands for the zone's own name |
| `www` | `www.pyite.lab.` | a name without a final dot gets the zone name added |
| `ns1.pyite.lab.` | `ns1.pyite.lab.` | a final dot means "this name is complete, add nothing" |
| `$TTL 300` | records below get TTL 300 | unless a line gives its own TTL |

The final dot catches everyone once. Inside this zone, `www.pyite.lab` with no final dot becomes
`www.pyite.lab.pyite.lab.`

### See it

Ask the resolver about the records that already exist. Each command asks a different question
about the same domain:

```bash on:client
dig +noall +answer www.pyite.lab
dig +noall +answer NS pyite.lab
dig +noall +answer SOA pyite.lab
dig +noall +answer MX pyite.lab
```

**Predict:** the last command finds nothing. What does that mean for anyone emailing
`someone@pyite.lab` today?

**Task 2.** The domain owner wants:

- `shop.pyite.lab` to be an alias of `www.pyite.lab`
- mail for `pyite.lab` to go to `mail.pyite.lab`, which is `10.0.0.25`

Add the records to `/etc/nsd/pyite.lab.zone` on `ns1`, raise the SOA serial (the `1`) to `2`, and
tell nsd to reload its zones:

```bash on:ns1
vi /etc/nsd/pyite.lab.zone
kill -HUP $(cat /run/nsd.pid)
```

Then check from `client`:

```bash on:client
dig shop.pyite.lab
dig MX pyite.lab
```

### What happened

```text
shop.pyite.lab.   300  IN  CNAME  www.pyite.lab.
www.pyite.lab.    296  IN  A      10.0.0.80
```

You asked about `shop` and got two records: the alias, then the address the resolver found by
following it. The mail task needed two records too, an MX naming `mail` and an A record giving
`mail`'s address. Leave out the A record, and senders learn the server's name but can't reach it.

Step through both lookups: the alias the resolver follows, then the mail server's two questions:

```show
title: Following an alias, and delivering mail in two lookups
text: After Task 2, client asks for shop.pyite.lab, then a mail server finds where mail for pyite.lab goes.
simplifies: The resolver already knows ns1 from Part 1, so the root and tld steps are skipped. The mail server is played by client.
tables:
  "answers":
    columns: [question, record]
    rows: []
simulate:
  - caption: client asks for shop.pyite.lab. ns1 holds a CNAME saying shop is really www, so the resolver follows it and returns both records.
    send:
      - {path: [client, sw1, resolver], label: "shop.pyite.lab A?", color: "#e8590c"}
      - {path: [resolver, sw1, ns1], label: "shop.pyite.lab A?", color: "#e8590c", at: 1.4}
      - {path: [ns1, sw1, resolver], label: "CNAME www + A .80", color: "#c2255c", at: 2.8}
      - {path: [resolver, sw1, client], label: "CNAME www + A .80", color: "#c2255c", at: 4.2}
    tables: {"answers": {set: [[shop.pyite.lab A, "CNAME www.pyite.lab. → A 10.0.0.80"]]}}
  - caption: A sender's mail server asks for the MX of pyite.lab. The answer is a server name with a preference, not an address.
    send:
      - {path: [client, sw1, resolver], label: "pyite.lab MX?", color: "#e8590c"}
      - {path: [resolver, sw1, client], label: "MX 10 mail.pyite.lab.", color: "#c2255c", at: 1.4}
    tables: {"answers": {set: [[pyite.lab MX, "10 mail.pyite.lab."]]}}
  - caption: So it makes a second lookup, for mail's A record. Without that A record, it would know the name and still have nowhere to connect.
    send:
      - {path: [client, sw1, resolver], label: "mail.pyite.lab A?", color: "#e8590c"}
      - {path: [resolver, sw1, client], label: "A 10.0.0.25", color: "#c2255c", at: 1.4}
    tables: {"answers": {set: [[mail.pyite.lab A, 10.0.0.25]]}}
```

```show
title: The alias and the mail records, as dig and the zone show them
text: The three records Task 2 adds to ns1's zone, and client's dig for shop.pyite.lab afterwards.
simplifies: The records are the ones the lab's solution adds; dig's output is from the lab's own run, cut to the answer section as the README prints it.
scene:
  - {type: terminal, host: "root@client", prompt: "#", from: "basics-dns: dig on client after Task 2"}
  - {type: table, from: "basics-dns: the lines Task 2's solution adds to /etc/nsd/pyite.lab.zone"}
tables:
  "added to pyite.lab.zone":
    columns: [name, type, value]
    rows: []
simulate:
  - caption: "Task 2 adds three lines: an alias (CNAME) for shop, a mail server (MX) for the domain, and mail's own address (A)."
    tables: {"added to pyite.lab.zone": {set: [[shop, CNAME, www], ["@", MX, 10 mail], [mail, A, 10.0.0.25]]}}
  - caption: "One question about shop, two records back: the alias says shop is really www, and the resolver followed it to www's address. That TTL is 296, not 300, because the resolver already held www's record and its time was counting down."
    run:
      cmd: dig shop.pyite.lab
      out: |
        shop.pyite.lab.   300  IN  CNAME  www.pyite.lab.
        www.pyite.lab.    296  IN  A      10.0.0.80
      hl: {"CNAME  www.pyite.lab.": info, "10.0.0.80": ok}
    mark: {"added to pyite.lab.zone": {shop: ok}}
  - caption: Mail needs two of the lines. The MX gives only a name, mail.pyite.lab; the A record gives the address a sender connects to.
    mark: {"added to pyite.lab.zone": {"@": info, mail: info, shop: null}}
```

Raising the serial matters as soon as a zone has copies. Real domains keep their zone on two or
more servers, and the copies only fetch a new version when the serial goes up. Forget to raise it,
and some of your users get the old answers.

```quiz
question: "You add `@ MX 10 mail.pyite.lab.` but forget the A record for mail. What happens to email for pyite.lab?"
choices:
  - text: "Senders learn the mail server's name but can't find its address, so delivery fails"
    correct: true
    why: "An MX gives a name, never an address. Delivery needs a second lookup, for mail's A record."
  - text: "Mail goes to www's address instead"
    why: "Nothing links the MX to www; with no A record for mail, there's simply no address."
  - text: "It works, because the MX already names the server"
    why: "A name alone can't be connected to; the sender needs mail's IP address."
```

```quiz
question: "Inside the pyite.lab. zone you write `shop CNAME www.pyite.lab` with no final dot. What does it point to?"
choices:
  - text: "www.pyite.lab.pyite.lab., a name that doesn't exist"
    correct: true
    why: "A name without a final dot gets the zone name added. Write www.pyite.lab. or just www."
  - text: "www.pyite.lab., as intended"
    why: "Only a final dot marks a name complete; without it the zone name is appended."
  - text: "The zone file is rejected"
    why: "It loads fine, which is why this mistake is so easy to miss."
```

<details class="deeper"><summary>Going deeper: SOA timers and zone transfers</summary>

The four numbers after the serial run the copies of a zone, called **secondary** servers. Using
`ns1`'s values:

| Field | Value | What a secondary does with it |
|---|---|---|
| refresh | 3600 | checks the primary's serial this often |
| retry | 600 | if a check fails, tries again this often |
| expire | 86400 | if it can't reach the primary for this long, stops answering for the zone |
| minimum | 300 | not a secondary timer: how long resolvers may cache "no such name" (RFC 2308) |

When the serial is higher, the secondary fetches the zone over TCP: the whole zone with a full
transfer (`AXFR`, RFC 5936), or just the changes with an incremental transfer (`IXFR`, RFC 1995).
Waiting up to an hour for refresh is slow, so primaries also send a `NOTIFY` message (RFC 1996) the
moment a zone changes, and the secondary checks the serial at once.

Serials are compared with **serial number arithmetic** (RFC 1982): a 32-bit counter that wraps
around, where "higher" means "less than half the number space ahead". RFC 1912 §2.2 recommends writing the serial as
a date plus a counter, `2026120601` for the first change on 6 December 2026, so it always grows. The
classic mistake is lowering a serial by accident: every secondary then believes it already has a
newer copy and keeps serving the old data.

</details>

<details class="deeper"><summary>Going deeper: record sets and the rules for aliases</summary>

DNS answers in whole **record sets** (RRsets): all the records with the same name, class and type.
If `www` had two `A` records, every answer would carry both, and RFC 2181 §5.2 says they must share
one TTL. RFC 1034 §6.2.1 says the order of records in an answer is not significant, so a server or
resolver is free to rotate it.

The CNAME rule has a consequence at the top of a zone. The zone's own name (`pyite.lab.`, written
`@`) always has `SOA` and `NS` records, so it can never be a CNAME. Some DNS providers offer a
non-standard workaround for apex names, called `ALIAS`, `ANAME` or CNAME flattening, where
their own servers follow the alias and answer with the final address.

Two more rules from RFC 2181 §10.3: an `MX` or `NS` record must name a host that has its own address
records, never a CNAME. And if a domain has no `MX` at all, mail servers fall back to the domain's
own address records, the "implicit MX" of RFC 5321 §5.1. `pyite.lab.` has neither an `MX` nor an
address of its own before Task 2, so mail for it had nowhere to go.

</details>

## Part 3 — Reverse lookups and caching

### The idea

Sometimes you have an address and want the name, for example to make logs readable or to check a
mail server. Addresses get names under a special domain, `in-addr.arpa.`, written backwards:
`10.0.0.80` becomes `80.0.0.10.in-addr.arpa.`. They're backwards so that, like any other name, the
most specific part comes first. Then whoever owns `10.0.0.x` can be delegated its own piece of the
tree.

**Predict:** to look up the name for `10.0.0.80`, what reverse domain name will `dig -x 10.0.0.80`
actually query?

**Task 3.** Make `10.0.0.80` look up to `www.pyite.lab`. The reverse zone for `10.0.0.x` is already
delegated to `ns1` (find it with `dig +trace -x 10.0.0.80 @10.0.0.2`): add a PTR record to
`/etc/nsd/0.0.10.zone`, raise the serial and reload.

```bash on:client
dig -x 10.0.0.80
```

### What happened

```text
80.0.0.10.in-addr.arpa. 270 IN PTR www.pyite.lab.
```

Forward and reverse are separate zones, and can be run by different people: the domain's owner runs
`pyite.lab.`, but whoever holds the addresses, such as an Internet Service Provider (ISP), runs the reverse zone. If they
don't publish a PTR record, the reverse lookup returns nothing.

```show
title: dig -x walks a reversed name
text: client looks up the name for 10.0.0.80 after Task 3.
simplifies: The resolver's cached referrals are ignored so the whole walk shows. In this lab the root delegates the reverse zone straight to ns1.
simulate:
  - caption: "dig -x turns 10.0.0.80 into the name 80.0.0.10.in-addr.arpa. and asks for its PTR record."
    send: [{path: [client, sw1, resolver], label: "80.0.0.10.in-addr.arpa PTR?", color: "#e8590c"}]
  - caption: The resolver asks the root, which delegates 0.0.10.in-addr.arpa. to ns1.pyite.lab.
    send:
      - {path: [resolver, sw1, root], label: "PTR?", color: "#e8590c"}
      - {path: [root, sw1, resolver], label: "ask ns1 (.4)", color: "#2b8a3e", at: 1.4}
  - caption: ns1 holds the reverse zone and the PTR record you added, and answers.
    send:
      - {path: [resolver, sw1, ns1], label: "PTR?", color: "#e8590c"}
      - {path: [ns1, sw1, resolver], label: "PTR www.pyite.lab. aa=1", color: "#2b8a3e", at: 1.4}
  - caption: The resolver passes the name back to client.
    send: [{path: [resolver, sw1, client], label: "www.pyite.lab.", color: "#c2255c"}]
```

```show
title: Where 80.0.0.10.in-addr.arpa. sits in the tree
text: The reverse name for 10.0.0.80, read from the right, walks down from the root. In this lab the root holds every level down to 0.0.10.in-addr.arpa.
simplifies: The names come from the root's zone file in this lab and from Task 3. On the Internet, arpa. and in-addr.arpa. are delegated to servers of their own.
scene:
  type: tree
  from: "basics-dns: root.zone in the root's start-up script, Task 3's PTR, dig -x on client"
  nodes:
    - {id: root, label: ". (the root, 10.0.0.2)"}
    - {id: arpa, label: arpa., parent: root}
    - {id: inaddr, label: in-addr.arpa., parent: arpa}
    - {id: ten, label: 10.in-addr.arpa., parent: inaddr}
    - {id: zero, label: 0.10.in-addr.arpa., parent: ten}
    - {id: zone, label: 0.0.10.in-addr.arpa., parent: zero}
    - {id: ptr, label: "80: PTR www.pyite.lab.", parent: zone, hidden: true}
simulate:
  - caption: "dig -x 10.0.0.80 turns the address around and adds in-addr.arpa.: 80.0.0.10.in-addr.arpa. Read right to left, each label is one level down the tree."
    mark: {root: info, arpa: info, inaddr: info}
  - caption: "The root's zone holds the levels down to 0.10. It has one delegation here: 0.0.10.in-addr.arpa., the reverse zone for 10.0.0.x, belongs to ns1.pyite.lab, 10.0.0.4."
    mark: {ten: info, zero: info, zone: {text: "on ns1 (10.0.0.4)", tone: ok}}
  - caption: Task 3 adds a PTR record (pointer) for 80 in ns1's reverse zone. dig -x now gets www.pyite.lab. back, with 270 seconds left on its TTL.
    add: [ptr]
    mark: {ptr: {text: "TTL 270", tone: ok}}
```

<details class="deeper"><summary>Going deeper: reverse zones for small blocks, and IPv6</summary>

Reverse delegation follows the dots, so it works cleanly only on whole octets: `0.0.10.in-addr.arpa.`
covers exactly `10.0.0.0/24`. A customer given a smaller block, say `192.0.2.64/26`, can't be
delegated a piece of `2.0.192.in-addr.arpa.` directly. RFC 2317 solves it with aliases: the provider
puts a CNAME in its zone for each address, such as `65.2.0.192.in-addr.arpa.` → `65.64/26.2.0.192.in-addr.arpa.`,
and delegates the made-up zone `64/26.2.0.192.in-addr.arpa.` to the customer, who then adds the
`PTR` records there.

IPv6 reverse names use every hex digit (nibble) of the full address, reversed. `2001:db8::14`
written out in full is `2001:0db8:0000:0000:0000:0000:0000:0014`, so its name is
`4.1.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.0.8.b.d.0.1.0.0.2.ip6.arpa.`, 32 labels long. Each
nibble boundary can be delegated, so a `/48` or a `/64` maps neatly onto a zone.

A mail server can check reverse DNS on the sending address. It looks up the `PTR` for that address,
then looks up the `A` record of that name, and expects to get the same address back. This
**forward-confirmed reverse DNS** check is called iprev in RFC 8601 §3.

</details>

### What if you ask the same thing twice?

Ask the resolver for `www.pyite.lab` twice, a few seconds apart:

```bash on:client
dig +noall +answer www.pyite.lab
sleep 4
dig +noall +answer www.pyite.lab
```

```text
www.pyite.lab.  300  IN  A  10.0.0.80
www.pyite.lab.  296  IN  A  10.0.0.80
```

The second answer came from the resolver's **cache**, and its TTL is counting down. If you looked
up `www.pyite.lab` in the last five minutes (Part 3 did), the first answer comes from the cache too
and starts below 300: in our walk it read `290`, then `284`. Until it
reaches zero, the resolver won't ask `ns1` again.

That's what makes DNS fast, and it's also why a
changed record can take up to its TTL to reach everyone. Lowering a record's TTL before a planned change makes
caches expire sooner once the change is made.

**Measure it.** Open the **Viewer** and its **Experiments** tab. Set **Resolver's cache** to
*Emptied first* and press **▶ Run**: `client` asks the resolver for `www.pyite.lab` five times, one
second apart, and the tiles show the first answer's time against the four after it. Pin that run,
add delay to `ns1`'s replies, and run again. Which of the five lookups waits for `ns1`?

```mermaid
sequenceDiagram
  participant C as client
  participant Rv as resolver
  participant N as ns1
  C->>Rv: www.pyite.lab?
  Rv->>N: www.pyite.lab?
  N-->>Rv: 10.0.0.80 (TTL 300)
  Rv-->>C: 10.0.0.80 (TTL 300)
  Note over Rv: 4 s later (cached)
  C->>Rv: www.pyite.lab?
  Rv-->>C: 10.0.0.80 (TTL 296)
```

Compare the flags in the resolver's answer with `ns1`'s:

```bash on:client
dig www.pyite.lab | grep flags
dig www.pyite.lab @10.0.0.4 | grep flags
```

`ns1` sets `aa`, **authoritative answer**: "this is my zone, this is the truth". The resolver sets
`ra`, **recursion available**, but never `aa`. It is passing on what it was told.

```show
title: The second ask comes from the cache
text: client asks for www.pyite.lab twice, four seconds apart.
simplifies: The resolver starts with ns1 already known from earlier lookups, so root and tld aren't asked.
tables:
  "resolver: cache":
    columns: [name, answer, TTL left]
    rows: []
simulate:
  - caption: The cache is empty. The resolver asks ns1, gets TTL 300, caches it and answers with ra set but no aa.
    send:
      - {path: [client, sw1, resolver], label: "www.pyite.lab?", color: "#e8590c"}
      - {path: [resolver, sw1, ns1], label: "www.pyite.lab?", color: "#e8590c", at: 1.4}
      - {path: [ns1, sw1, resolver], label: "A .80 TTL 300 aa", color: "#2b8a3e", at: 2.8}
      - {path: [resolver, sw1, client], label: "A .80 TTL 300 ra", color: "#c2255c", at: 4.2}
    tables: {"resolver: cache": {set: [[www.pyite.lab., 10.0.0.80, 300]]}}
  - caption: Four seconds later the same question is answered straight from the cache, TTL 296. ns1 isn't asked, and won't be until the TTL reaches zero.
    send:
      - {path: [client, sw1, resolver], label: "www.pyite.lab?", color: "#e8590c"}
      - {path: [resolver, sw1, client], label: "A .80 TTL 296 ra", color: "#c2255c", at: 1.4}
    tables: {"resolver: cache": {set: [[www.pyite.lab., 10.0.0.80, 296]]}}
```

```show
title: The falling TTL, as dig prints it
text: The same question twice, four seconds apart. The number after the name is how many seconds the answer may still be kept.
simplifies: From the lab's own run, as the README prints it.
scene: {type: terminal, host: "root@client", prompt: "#", from: "basics-dns: dig on client, Part 3"}
simulate:
  - caption: The first answer comes with the full 300 seconds that ns1's zone sets for www.
    run:
      cmd: dig +noall +answer www.pyite.lab
      out: "www.pyite.lab.  300  IN  A  10.0.0.80"
      hl: {"300": info}
  - caption: Four seconds later the resolver answers from its cache, with 296 seconds left. It won't ask ns1 again until that reaches zero.
    run:
      cmd: sleep 4; dig +noall +answer www.pyite.lab
      out: "www.pyite.lab.  296  IN  A  10.0.0.80"
      hl: {"296": ok}
```

```quiz
question: "Why is the reverse name for 10.0.0.80 written 80.0.0.10.in-addr.arpa.?"
choices:
  - text: "DNS names go from most specific on the left to the root on the right, so the octets are reversed to put the network part nearer the root"
    correct: true
    why: "That lets the owner of 10.0.0.x be delegated its own piece, 0.0.10.in-addr.arpa., like any other zone."
  - text: "To hide the address from attackers"
    why: "Reversing hides nothing; it just fits addresses into DNS's naming order."
  - text: "Because PTR records must be backwards"
    why: "The record is ordinary; it's the name's structure, most specific first, that requires the reversal."
```

```quiz
question: "You change www's address in ns1's zone. The resolver answered for www 100 seconds ago with TTL 300. When does client see the new address?"
choices:
  - text: "When the cached copy expires, about 200 seconds from now, and the resolver asks ns1 again"
    correct: true
    why: "The resolver answers from cache until the TTL runs out. That's why engineers lower TTLs before a move."
  - text: "At once: ns1 tells the resolver about the change"
    why: "Authoritative servers don't push changes to resolvers; caches only refresh when they expire."
  - text: "Never, until the resolver restarts"
    why: "Caches expire on their own when the TTL reaches zero."
```

<details class="deeper"><summary>Going deeper: what a resolver caches, and for how long</summary>

A TTL is a 32-bit field, but RFC 2181 §8 says values with the top bit set are treated as zero, so
the longest TTL is 2³¹ − 1 seconds. Resolvers clamp TTLs further with their own settings. In
Unbound, `cache-max-ttl` (default 86400, one day) caps positive answers, `cache-min-ttl` (default 0)
can raise very short ones, and `cache-max-negative-ttl` (default 3600) caps negative ones; this lab
sets the last one to 10 seconds.

A TTL of 0 means the record can only be used for the transaction in progress (RFC 1035 §3.2.1).

Negative caching covers two different answers (RFC 2308 §2): `NXDOMAIN`, "this name doesn't
exist", and an empty `NOERROR`, "the name exists but has no record of that type", often called
`NODATA`. Both come with the zone's `SOA` in the Authority section, and its minimum field sets how
long they're remembered.

When a cached answer expires and the authoritative servers can't be reached, the resolver would
normally answer `SERVFAIL`. RFC 8767 lets it **serve stale** data instead, for a limited time, so a
short outage of a zone's servers doesn't take its names offline. Unbound supports this with
`serve-expired`, off by default.

The resolver isn't the only cache. The operating system, a local caching service or a browser may keep
answers too: `systemd-resolved` (systemd-resolved(8)) and `nscd` (nscd(8)) both cache. When a changed record "still shows the old
address", check every cache between the program and the authoritative server, not just the resolver.

</details>

## Explore: every lookup as a ladder

`dig +trace` did the resolver's walk for you, by hand. The lab also records every link at once, and
the viewer draws each lookup as a ladder: one lane per server, one arrow per DNS message. On the lab
page, click **⛶ Open the viewer**; it opens on its **Experiments** tab, with the newest lookup picked.

1. Empty the resolver's cache by restarting unbound, then look a name up:

   ```bash on:resolver
   pkill -x unbound; for i in $(seq 50); do pgrep -x unbound >/dev/null || break; sleep 0.2; done; unbound -c /etc/unbound/unbound.conf
   ```

   The loop waits, for up to 10 seconds, until the old unbound has exited and let go of port 53.

   ```bash on:client
   dig +short www.pyite.lab
   ```

   The ladder has five lanes, `client`, `resolver`, `root`, `tld` and `ns1`, and the pills say
   **4 queries by the resolver**. Read it top to bottom. The first query, `NS <Root>`, is the
   resolver checking its list of root servers (a priming query, RFC 8109).

   Then the root and `tld`
   each send a **Referral**, and `ns1` sends the answer with the **authoritative** bit set. Only then
   does the resolver answer `client`. Click any arrow to see its flags (Recursion Desired, Authoritative Answer, Recursion Available) and records on
   the right. In our runs the whole walk took 0.8 to 3.9 ms; the time varies from run to run.

2. Ask a second name in the same zone:

   ```bash on:client
   dig +short MX pyite.lab
   ```

   This ladder has three lanes: **1 query by the resolver**, straight to `ns1`. The resolver
   still had the referrals for `lab.` and `pyite.lab.` in its cache, so it skipped `root` and `tld`.
   In our runs it took 0.26 to 0.29 ms.

3. Ask the first name again. The ladder has two lanes and the pill **from the resolver's cache**:
   the resolver answered without asking anyone (0.33 ms in our run). That is Part 3's cache, drawn.

## Implementation notes

- The resolver is unbound and the authoritative servers are NSD, both from NLnet Labs.
- `root`'s address comes from unbound's **root hints**, a list of root server addresses that a resolver starts from. On the
  Internet it lists the 13 root server names, `a.root-servers.net` to `m.root-servers.net`, served
  by many instances around the world (root-servers.org lists them).
- DNS Security Extensions (DNSSEC, signed answers) is turned off to keep the lab simple. On the Internet, the Asia Pacific
  Network Information Centre (APNIC) measured about 40% of users behind a validating resolver in
  October 2026.
- The resolver remembers "no such name" for at most 10 seconds (`cache-max-negative-ttl`), so a
  record you've just added shows up quickly. Per RFC 2308 §5, real resolvers use the smaller of the
  SOA's `MINIMUM` field and the SOA record's own TTL (capped by the resolver's max negative TTL).

## Summary

- DNS is a tree of zones, each run on its own. A parent zone delegates a branch with NS records,
  and adds a glue record when the child's name server lives inside the child zone.
- A stub resolver asks one question and waits. A recursive resolver walks down the tree for it,
  and authoritative servers answer only for their own zones.
- You pointed the client's stub resolver at the right recursive resolver, then followed the same
  walk by hand: root, then lab, then pyite.lab.
- Each record has a name, a TTL, a class, a type and a value. The type says which question it
  answers, such as A for an IPv4 address or MX for mail.
- You added an alias and a mail record. An MX record gives only a server's name, so that server
  needs an address record too, and the SOA serial must go up with every change.
- In a zone file, a name without a final dot gets the zone's name added to it.
- Reverse lookups use PTR records under in-addr.arpa, with the octets written backwards so that
  blocks can be delegated.
- A resolver caches an answer until its TTL runs out, so repeats are fast and a changed record can
  take up to its TTL to be seen.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Zone | One branch of the DNS tree, run on its own; its records are kept in a zone file | Hierarchy, delegation, glue and the three roles |
| Delegation | A parent zone hands a branch to the child's name servers with NS records | Hierarchy, delegation, glue and the three roles |
| Glue record | The address of a child's name server, carried by the parent zone | Hierarchy, delegation, glue and the three roles |
| Stub resolver | The client on a computer that asks one resolver and waits for the final answer | Part 1 — Who answers a lookup |
| Recursive resolver | Walks down the tree on the stub's behalf, and caches what it learns | Part 1 — Who answers a lookup |
| Authoritative server | Holds the real records for its own part of the tree | Part 1 — Who answers a lookup |
| Resource record | One fact in a zone: name, TTL, class, type and value | Resource records, zone files, reverse DNS and caching |
| CNAME (Canonical Name) | An alias: this name is really another name | The record types you'll meet everywhere |
| SOA (Start of Authority) | The record that begins every zone; its serial is the zone's version number | The record types you'll meet everywhere |
| PTR record | Turns an address back into a name | Part 3 — Reverse lookups and caching |
| TTL (Time to Live) | How many seconds an answer may be remembered before asking again | Part 2 — Records |
| Negative caching | Remembering for a while that a name does not exist | Resource records, zone files, reverse DNS and caching |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-dns
```

## Further consideration

1. The resolver is a single point of failure for every client using it. How do real networks make
   recursive DNS resilient, and what does anycast have to do with it?
2. You need to move `www` to a new address tonight with as little disruption as possible. Plan the
   TTL changes, and say what happens to clients whose resolvers ignore TTLs.
3. Why does `dig +trace` sometimes give a different answer from the resolver, and which one would
   you believe while troubleshooting?
4. DNS answers travel over UDP with no protection. What could an attacker on the path do, and what
   do DNSSEC and DNS over Transport Layer Security (TLS) or HTTP over TLS (HTTPS, encrypted Hypertext Transfer Protocol) each protect against?

## Reference

- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html): DNS concepts, the tree, delegation, recursive and iterative resolution (Part 1)
- [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html): record types and zone file format (Part 2); §3.2.1, a TTL of zero (Part 3 fold)
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html) §5.2.1 and §6.2.1: the reversed in-addr.arpa octets, and that answer order isn't significant (Concepts, Part 2 fold)
- [RFC 7766](https://www.rfc-editor.org/rfc/rfc7766.html) §4: retry over TCP when the TC flag is set (Concepts). [RFC 1912](https://www.rfc-editor.org/rfc/rfc1912.html) §2.2: date-based serial numbers (Part 2 fold). [RFC 7208](https://www.rfc-editor.org/rfc/rfc7208.html) §3.1: SPF records are TXT records (Part 2)
- [RFC 2181](https://www.rfc-editor.org/rfc/rfc2181.html): clarifications, including TTLs and CNAME rules (Parts 2 and 3); §5.2, §5.4.1, §8, §10.3: one TTL per RRset, ranking of data, the TTL's top bit, MX and NS must not name an alias (Parts 1–3 folds)
- [RFC 2308](https://www.rfc-editor.org/rfc/rfc2308.html): negative caching (Implementation notes); §2, §5: NXDOMAIN and NODATA, negative caching with the SOA (Part 3 fold)
- [RFC 9499](https://www.rfc-editor.org/rfc/rfc9499.html): DNS terminology: stub, recursive, authoritative (Part 1)
- [RFC 8109](https://www.rfc-editor.org/rfc/rfc8109.html): priming queries for the root servers (Part 1)
- [RFC 1982](https://www.rfc-editor.org/rfc/rfc1982.html), [RFC 1995](https://www.rfc-editor.org/rfc/rfc1995.html), [RFC 1996](https://www.rfc-editor.org/rfc/rfc1996.html), [RFC 5936](https://www.rfc-editor.org/rfc/rfc5936.html): serial arithmetic, incremental transfer, NOTIFY, full transfer (Part 2)
- [RFC 5321 §5.1](https://www.rfc-editor.org/rfc/rfc5321.html#section-5.1): how mail servers use MX records, and the implicit MX (Part 2)
- [RFC 2317](https://www.rfc-editor.org/rfc/rfc2317.html): reverse delegation for blocks smaller than /24 (Part 3)
- [RFC 8767](https://www.rfc-editor.org/rfc/rfc8767.html): serving stale data (Part 3)
- [root-servers.org](https://root-servers.org/): the 13 root server identities and their instances (Implementation notes)
- [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): harden-glue trusts glue only within the sending server's authority (Part 1 fold)
- [Unbound, Timeout and Server Selection Information](https://unbound.docs.nlnetlabs.nl/en/latest/reference/history/info-timeout-server-selection.html): random choice within a 400 ms round-trip band (Part 1 fold)
- [RFC 3596 §2.5](https://www.rfc-editor.org/rfc/rfc3596.html#section-2.5): the `ip6.arpa` nibble format (Part 3 fold)
- [RFC 8601 §3](https://www.rfc-editor.org/rfc/rfc8601.html#section-3): the `iprev` check, forward-confirmed reverse DNS for mail (Part 3 fold)
- [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html): `cache-max-ttl` 86400, `cache-min-ttl` 0, `cache-max-negative-ttl` 3600, `serve-expired` off by default (Part 3 fold)
- [NSD](https://nsd.docs.nlnetlabs.nl/) and [Unbound](https://unbound.docs.nlnetlabs.nl/) documentation
- [Geoff Huston, APNIC Blog: Rolling the root key: what happened? (October 2026)](https://blog.apnic.net/2026/10/21/rolling-the-root-key-what-happened/): global DNSSEC validation rate 39.7% before the key roll, 40.6% after (Part 3)
- P. Mockapetris, ["Domain Names - Concepts and Facilities"](https://www.rfc-editor.org/rfc/rfc1034.html), RFC 1034, November 1987: §2.1, the history (one hosts file from the NIC, bandwidth growing with the square of the hosts, local administration, general-purpose name service) (Concepts fold); §2.2, the design goals (types, classes, the source controls the trade-off); §2.3, access matters more than consistency, copies with timeouts (Concepts)
- P. Mockapetris, ["Domain Names - Concepts and Facilities"](https://www.rfc-editor.org/rfc/rfc882.html), RFC 882, Information Sciences Institute, November 1983: the first description of the domain system, with RFC 883 (Concepts fold)
