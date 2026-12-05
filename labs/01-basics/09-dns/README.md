# Names to addresses: DNS

## Scenario

People remember names, and packets need addresses. **DNS** (the Domain Name System) turns one into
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

Everything sits on one local area network (LAN) (`10.0.0.0/24`) through `sw1`, standing in for the Internet.

## Concepts for this lab

This lab builds a complete mini-Internet Domain Name System (DNS) hierarchy so you can watch every
step of name resolution, authoritative zone editing, reverse lookups, and caching. DNS exists
because humans remember names while routers forward by Internet Protocol (IP) address; a single
central `hosts` file stopped scaling in the 1980s, so Request for Comments (RFC) 1034 and 1035
replaced it with a distributed, hierarchical database. For the full background alongside Dynamic
Host Configuration Protocol (DHCP), see `basics-reading-dhcp-dns`.

### Hierarchy, delegation, glue and the three roles

DNS is an upside-down tree rooted at `.`. Every **Fully Qualified Domain Name (FQDN)** ends with
that trailing dot (for example `www.pyite.lab.`) and is read from right (most general) to left
(most specific). Each branch is a **zone** managed independently; parent zones **delegate**
sub-branches to child name servers using `NS` (Name Server) records. When a delegated name server
lives *inside* the child zone itself (such as `ns1.pyite.lab.` serving `pyite.lab.`), the parent
zone must also carry a **glue record**—an `A` (or `AAAA`) record for `ns1.pyite.lab.` returned in
the `ADDITIONAL` section—so resolvers do not hit a circular dependency trying to find `ns1`'s own
IP address.

Three roles share every lookup (RFC 9499):

- **Stub resolver:** the minimal client built into every operating system (configured in
  `/etc/resolv.conf` on Linux). It sends a single **recursive** query (`rd = 1`, recursion desired)
  to its configured resolver and waits for a final answer.
- **Recursive resolver:** (`resolver`, running Unbound) does the heavy lifting. Starting from its
  built-in **root hints** (the IP addresses of the root servers), it walks down the tree using
  **iterative** queries (`rd = 0`), following each `NS` referral and glue record from root →
  top-level domain → authoritative server, caches the result, and replies to the client with
  `ra = 1` (recursion available).
- **Authoritative server:** (`root`, `tld`, `ns1`, running NSD) holds the master zone files for its
  assigned domain and answers directly with the Authoritative Answer (`aa = 1`) flag set—never
  performing recursion on a client's behalf.

### DNS transport, message flags and response codes

DNS queries normally travel over **User Datagram Protocol (UDP) port 53** because a single
request-response packet avoids Transmission Control Protocol (TCP) handshake overhead. When a
response exceeds the UDP payload limit, the server sets the **Truncated** flag (`tc`) and the
client automatically retries over **TCP port 53** (which is also used for zone transfers between
primary and secondary servers).

```figure
type: header
title: DNS message header (RFC 1035)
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

Every DNS packet starts with a 12-byte header containing a 16-bit query `ID`, 16 bits of flags and
status, and four 16-bit section counts (`QDCOUNT`, `ANCOUNT`, `NSCOUNT`, `ARCOUNT`). In `dig`
output, those counts map directly to the four printed sections: **`QUESTION`** (what was asked),
**`ANSWER`** (matching records), **`AUTHORITY`** (`NS` referrals or `SOA` records), and
**`ADDITIONAL`** (glue records and Extension Mechanisms for DNS metadata).

- **Flags:** `qr` (query/response), `aa` (authoritative answer from the zone owner), `tc`
  (truncated), `rd` (recursion desired by the client), and `ra` (recursion available on the
  resolver). Comparing `dig www.pyite.lab` (to `resolver`) against `dig www.pyite.lab @10.0.0.4`
  (direct to `ns1`) shows `ra` on the resolver and `aa` on `ns1`.
- **Status (Response Code, RCODE):** `NOERROR` (code 0, query succeeded—note that `NOERROR` with
  `ANSWER: 0` means the name exists but has no record of the requested type, such as an `MX` query
  for a host that only has an `A` record), `NXDOMAIN` (code 3, the domain name does not exist),
  `SERVFAIL` (code 2, the resolver failed to reach upstream servers or validate), and `REFUSED`
  (code 5, policy rejected the query).

### Resource records, zone files, reverse DNS and caching

Every DNS **resource record** has five fields: `name`, `TTL` (Time to Live in seconds), `class`
(`IN` for Internet), `type` (`A`, `AAAA`, `CNAME`, `MX`, `NS`, `SOA`, `PTR`, `TXT`), and `value`.
In zone files, `@` stands for the zone's origin, `$TTL` sets the default lifetime, and any name
missing a trailing dot has the zone origin appended automatically. A `CNAME` alias cannot coexist
with any other record type on the same name (RFC 2181 §10.1, aside from DNS Security Extensions,
DNSSEC, signatures). Every zone begins with one **Start of Authority (`SOA`)** record whose
**serial** number must be incremented whenever the zone changes so secondary servers know to
refresh their copies.

**Reverse DNS** maps an IPv4 address back to a hostname by reversing its four octets under
`in-addr.arpa.` (`10.0.0.80` → `80.0.0.10.in-addr.arpa.`, holding a `PTR` record; IPv6 reverses
32 hex nibbles under `ip6.arpa.`). Reversing the octets puts the most specific part on the left so
address blocks can be delegated down the tree just like forward domains. Recursive resolvers cache
positive answers for the record's **TTL** (counting down to `0` on each repeat query) and cache
non-existence (**negative caching**, RFC 2308 §5) for the smaller of the zone's `SOA` `MINIMUM`
field and the `SOA` record's own TTL, capped by the resolver's configured maximum.

## Before you start

- `basics-packets`: User Datagram Protocol (UDP) and ports. DNS uses UDP port 53.
- `basics-ipv4-addressing`: addresses and subnets.

`dig` is the DNS tool used throughout: `dig <name>` asks the resolver in `/etc/resolv.conf`, and
`dig <name> @<server>` asks a particular server.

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

It's like finding a person in a big organisation. Reception doesn't know everyone, but it knows
which department to send you to. The department sends you to the right team, and the team knows the
person. In DNS the answers are written down, and each one has an expiry date (Part 3).

Three kinds of program take part:

| Role | Job | Here |
|---|---|---|
| **Stub resolver** | the tiny part of every operating system that asks *one* server and waits | on `client`, set by `/etc/resolv.conf` |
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
networks Dynamic Host Configuration Protocol (DHCP) hands it out (option 6, from `basics-dhcp`), so a bad DHCP setting breaks DNS for a
whole office at once.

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
  - {path: [client, sw1, resolver], label: "www.pyite.lab? (rd=1)", color: "#1c7ed6"}
  - {path: [resolver, sw1, root], label: "www.pyite.lab?", at: 1.0, color: "#1c7ed6"}
  - {path: [root, sw1, resolver], label: "ask tld (.3)", at: 2.0, color: "#2b8a3e"}
  - {path: [resolver, sw1, tld], label: "www.pyite.lab?", at: 3.0, color: "#1c7ed6"}
  - {path: [tld, sw1, resolver], label: "ask ns1 (.4)", at: 4.0, color: "#2b8a3e"}
  - {path: [resolver, sw1, ns1], label: "www.pyite.lab?", at: 5.0, color: "#1c7ed6"}
  - {path: [ns1, sw1, resolver], label: "10.0.0.80 (aa=1)", at: 6.0, color: "#2b8a3e"}
  - {path: [resolver, sw1, client], label: "10.0.0.80 (ra=1)", at: 7.0, color: "#2b8a3e"}
```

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

**A: "What's this name's IPv4 address?"** By far the most common question. Your browser asks it
every time you type a web address, before it can send a single packet to the site.

```text
www.example.com.   300  IN  A     93.184.215.14
```

**IPv6 Address (AAAA): the same question for IPv6.** Pronounced "quad-A", because an IPv6 address is four times
as long. A name can have both, and a computer with IPv6 usually asks for both and prefers AAAA.

```text
www.example.com.   300  IN  AAAA  2001:db8::14
```

**Canonical Name (CNAME): "This name is really another name."** An alias. Ask for `blog`, and the answer is "`blog`
is really `www`". The resolver then looks up `www` for you and returns both records together.

```text
blog.example.com.  300  IN  CNAME www.example.com.
www.example.com.   300  IN  A     93.184.215.14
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

**TXT: free text.** This record holds any text at all. Today its main uses are proving you own a
domain (a cloud provider asks you to publish a code it gave you) and listing which servers may send
email for the domain, called Sender Policy Framework (SPF).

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

Raising the serial matters as soon as a zone has copies. Real domains keep their zone on two or
more servers, and the copies only fetch a new version when the serial goes up. Forget to raise it,
and some of your users get the old answers.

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

Forward and reverse are separate zones, often run by different people: the domain's owner runs
`pyite.lab.`, but whoever holds the addresses (usually the Internet Service Provider (ISP)) runs the reverse zone. That's why
reverse lookups so often return nothing.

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

The second answer came from the resolver's **cache**, and its TTL is counting down. Until it
reaches zero, the resolver won't ask `ns1` again. That's what makes DNS fast, and it's also why a
changed record can take up to its TTL to reach everyone. Before moving a server, engineers lower
the TTL a day ahead.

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

## Implementation notes

- The resolver is unbound and the authoritative servers are NSD, both widely used on the real
  Internet. BIND, the oldest DNS server, does both jobs in one program.
- `root`'s address comes from unbound's **root hints**, a file every resolver ships with. On the
  Internet it lists the 13 root server names, `a.root-servers.net` to `m.root-servers.net`, served
  from hundreds of locations.
- DNS Security Extensions (DNSSEC, signed answers) is turned off to keep the lab simple. On the Internet most resolvers
  validate it.
- The resolver remembers "no such name" for at most 10 seconds (`cache-max-negative-ttl`), so a
  record you've just added shows up quickly. Per RFC 2308 §5, real resolvers use the smaller of the
  SOA's `MINIMUM` field and the SOA record's own TTL (capped by the resolver's max negative TTL).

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

- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034): DNS concepts, the tree, delegation, recursive and iterative resolution (Part 1)
- [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035): record types and zone file format (Part 2)
- [RFC 2181](https://www.rfc-editor.org/rfc/rfc2181): clarifications, including TTLs and CNAME rules (Parts 2 and 3)
- [RFC 2308](https://www.rfc-editor.org/rfc/rfc2308): negative caching (Implementation notes)
- [RFC 9499](https://www.rfc-editor.org/rfc/rfc9499): DNS terminology: stub, recursive, authoritative (Part 1)
- [NSD](https://nsd.docs.nlnetlabs.nl/) and [Unbound](https://unbound.docs.nlnetlabs.nl/) documentation
