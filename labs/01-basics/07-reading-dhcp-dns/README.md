# DHCP and DNS: how hosts bootstrap and find names

Before a laptop can open a single web page, two services have to work behind the scenes. First, the
**Dynamic Host Configuration Protocol (DHCP)** hands the host its Internet Protocol (IP) address,
subnet mask, default gateway and name server address. Second, the **Domain Name System (DNS)** turns
human-readable names like `www.pyite.lab` into IP addresses that packets can carry. This lesson
explains both protocols end to end: their messages, headers, state machines, hierarchies and common
failure modes.

## Dynamic Host Configuration Protocol (DHCP)

Typing an IP address, subnet mask, default gateway and DNS server by hand on every laptop, phone
and printer does not scale — and a single typo creates a duplicate IP or broken mask. **DHCP**
(Request for Comments, RFC, 2131) automates all four settings, lending each host an address for a
limited **lease** time so addresses return to the pool when devices leave.

DHCP evolved from the 1985 Bootstrap Protocol (BOOTP, RFC 951) and inherited its User Datagram
Protocol (UDP) ports: **UDP port 67** for servers and relays, and **UDP port 68** for clients.

### The four-step exchange: DORA

A newly connected client has no IP address and does not know where any DHCP server lives. Its only
identity is its 48-bit Media Access Control (MAC) address. So it shouts to the entire local area
network (LAN) using source IP `0.0.0.0`, destination IP `255.255.255.255` and destination MAC
`ff:ff:ff:ff:ff:ff`. The four-message conversation is remembered as **Discover, Offer, Request, Acknowledge (DORA)**:

```mermaid
sequenceDiagram
  participant C as Client (UDP 68)
  participant S as DHCP Server (UDP 67)
  C->>S: 1. DHCPDISCOVER (broadcast: 0.0.0.0 → 255.255.255.255)
  S->>C: 2. DHCPOFFER (yiaddr = 192.168.20.140, options)
  C->>S: 3. DHCPREQUEST (broadcast: I choose server .20.5, .140)
  S->>C: 4. DHCPACK (lease 10m, T1 5m, T2 8m45s, mask, router, DNS)
```

1. **DHCPDISCOVER (client → broadcast):** "Are there any DHCP servers on this network? Here is my
   MAC (`chaddr`) and a random transaction ID (`xid`)."
2. **DHCPOFFER (server → client):** One or more servers answer with an available IP in `yiaddr`
   ("your IP address"), a lease time, and configuration options.
3. **DHCPREQUEST (client → broadcast):** The client chooses one offer (usually the first it hears)
   and **broadcasts** its choice, naming the winning server in Option 54 (Server Identifier).
   Broadcasting lets any *other* server that made an offer immediately reclaim its unchosen address.
4. **`DHCPACK` (server → client):** The chosen server commits the lease and confirms all parameters.
   If the address is no longer valid, the server sends **`DHCPNAK`** instead, forcing the client back
   to `DISCOVER`.

Three additional message types handle edge cases: **DHCPDECLINE** (the client ran an Address
Resolution Protocol probe and found the offered IP already in use), **DHCPRELEASE** (the client
voluntarily gives the address back before shutdown), and **DHCPINFORM** (a host with a static IP asks
only for options like DNS servers).

### Inside a DHCP message

Every DHCP message shares the same fixed header followed by a 4-byte **magic cookie** (`0x63825363`)
and variable-length **Type-Length-Value (TLV) options** (RFC 2132):

```figure
type: header
title: DHCP message (RFC 2131, options RFC 2132)
fields:
  - {name: Operation, short: op, bits: 8, about: "1 is a request from a client, 2 is a reply from a server"}
  - {name: Hardware Type, short: htype, bits: 8, value: 1, about: "Kind of link: 1 is Ethernet"}
  - {name: Hardware Address Length, short: hlen, bits: 8, value: 6, about: "MAC address size in bytes"}
  - {name: Hops, bits: 8, about: "Added to by each relay agent"}
  - {name: Transaction ID, short: xid, bits: 32, about: "Random number that matches replies to the client's request"}
  - {name: Seconds, short: secs, bits: 16, about: "Seconds since the client began getting an address"}
  - {name: Broadcast, short: B, bits: 1, highlight: true, about: "Client asks the server to broadcast its replies"}
  - {name: Must Be Zero, short: MBZ, bits: 15, about: "Reserved for future use"}
  - {name: Client IP Address, short: ciaddr, bits: 32, about: "Client's current IP, only when it already holds a lease"}
  - {name: Your IP Address, short: yiaddr, bits: 32, about: "The address the server is offering or assigning"}
  - {name: Server IP Address, short: siaddr, bits: 32, about: "Next server for network boot"}
  - {name: Relay IP Address, short: giaddr, bits: 32, about: "Gateway address, filled in by a DHCP relay"}
  - {name: Client Hardware Address, short: chaddr, bytes: 16, about: "Client's MAC address, padded to 16 bytes"}
  - {name: Server Host Name, short: sname, bytes: 64, about: "Optional name of the boot server"}
  - {name: Boot File Name, short: file, bytes: 128, about: "Optional name of a boot file"}
  - {name: Magic Cookie, bytes: 4, value: "0x63825363", about: "Fixed value that marks the start of the options"}
  - {name: Options, bytes: var, about: "Type-Length-Value settings: message type, mask, router, DNS, lease time"}
```

| Field | Size | Purpose |
|---|---|---|
| `op` | 1 byte | `1` = BOOTREQUEST (client → server), `2` = BOOTREPLY (server → client) |
| `hops` | 1 byte | Starts at `0`; incremented by each relay agent to prevent relay loops |
| `xid` | 4 bytes | Random Transaction ID chosen by the client to match replies to its request |
| `flags` | 2 bytes | Highest bit (`0x8000`) is the Broadcast flag — asks the server to broadcast replies if the client cannot receive unicast before having an IP |
| `ciaddr` | 4 bytes | Client IP address (filled in only when the client already holds a lease and is renewing) |
| `yiaddr` | 4 bytes | "Your" IP address — the address the server is offering or assigning |
| `giaddr` | 4 bytes | Gateway (relay) IP address — `0.0.0.0` on a local LAN, or filled in by a DHCP relay |
| `chaddr` | 16 bytes | Client Hardware Address (first 6 bytes hold the Ethernet MAC) |
| Options | Variable | Option `53` = DHCP Message Type; `1` = Subnet Mask; `3` = Router; `6` = DNS Server; `51` = Lease Time; `54` = Server ID; `55` = Parameter Request List; `58` = T1; `59` = T2 |

### The DHCP lease state machine

A lease is a temporary contract. RFC 2131 §4.4 defines the client's lifecycle and two renewal
timers — **T1** (default 50% of the lease) and **T2** (default 87.5% of the lease):

```mermaid
stateDiagram-v2
  [*] --> INIT
  INIT --> SELECTING: send DISCOVER (broadcast)
  SELECTING --> REQUESTING: receive OFFER, send REQUEST
  REQUESTING --> BOUND: receive ACK
  REQUESTING --> INIT: receive NAK
  BOUND --> RENEWING: T1 (50% lease) · unicast REQUEST
  RENEWING --> BOUND: receive ACK
  RENEWING --> REBINDING: T2 (87.5% lease) · broadcast REQUEST
  REBINDING --> BOUND: receive ACK
  REBINDING --> INIT: lease expires or NAK
```

For a 10-minute (600-second) lease: at **5:00 (T1)** the client sends a quiet **unicast**
`DHCPREQUEST` directly to the original server to extend the lease. If that server is unreachable, at
**8:45 (T2)** the client enters `REBINDING` and **broadcasts** `DHCPREQUEST` to any server that can
extend it. If the full 10 minutes pass with no answer, the client must drop the IP and return to
`INIT`.

### Crossing routers: the DHCP relay agent

Routers do not forward Layer 2 or limited IP broadcasts (`255.255.255.255`). Without help, you would
need a separate DHCP server on every single LAN. A **DHCP relay agent** (RFC 1542, RFC 2131 §4.1)
running on the router bridges that gap:

1. The client broadcasts `DHCPDISCOVER` on LAN A (`192.168.10.0/24`).
2. The router hears it on its LAN A interface (`192.168.10.1`), increments `hops`, writes
   `192.168.10.1` into the **`giaddr`** field, and forwards the message as a **unicast** UDP packet
   (port 67 → port 67) to the central DHCP server on LAN B (`192.168.20.5`).
3. The server reads `giaddr` (`192.168.10.1`), which tells it two things at once: **which address
   pool** to allocate from (LAN A's pool, with LAN A's gateway option) and **where to send the
   unicast reply**.
4. The router receives the `DHCPOFFER` on UDP 67 and delivers it to the client on LAN A.

For printers or servers that need the same IP every time without manual configuration, an
administrator adds a **DHCP reservation** mapping the device's MAC address (`chaddr`) to a fixed IP
outside the dynamic pool.

## Domain Name System (DNS)

IP addresses are built for routers, not people. **DNS** (RFC 1034, RFC 1035) is a globally
distributed, hierarchical database that maps names to IP addresses, mail servers, aliases and
reverse pointers.

### Hierarchy, delegation and glue records

DNS is an upside-down tree. Every complete name — a **Fully Qualified Domain Name (FQDN)** — ends
with a trailing dot representing the **root** (`.`). Below the root sit **Top-Level Domains (TLDs)**
like `.com`, `.org` or `.lab`, and below those sit individual domains like `pyite.lab.`. Labels are
separated by dots (up to 63 characters per label, 253 characters total).

No single server holds the whole tree. Instead, a parent zone **delegates** a branch to child name
servers using **Name Server (`NS`)** records. When the child's name server lives *inside* the branch
being delegated (for example, `pyite.lab.` is served by `ns1.pyite.lab.`), the parent must also
supply a **glue record** — an `A` (or `AAAA`) record for `ns1.pyite.lab.` in the Additional section
— to break the chicken-and-egg loop.

### Three roles: stub, recursive and authoritative

DNS splits resolution across three distinct pieces of software (RFC 9499):

- **Stub resolver:** Built into every operating system. It sends a single recursive query (`rd = 1`)
  to the configured resolver and waits for the final answer.
- **Recursive resolver:** Runs on your local network or Internet Service Provider (ISP). Starting
  from its built-in **root hints** (on the public Internet, `a.root-servers.net` through
  `m.root-servers.net`), it walks down the tree via **iterative** queries — root → TLD →
  authoritative — caches the result, and returns the final answer to the stub.
- **Authoritative name server:** Holds the actual **zone file** for a domain and answers with the
  Authoritative Answer (`aa`) flag set.

```mermaid
sequenceDiagram
  participant S as Stub (client)
  participant R as Recursive resolver
  participant Ro as Root (.)
  participant T as TLD (lab.)
  participant A as Authoritative (pyite.lab.)
  S->>R: www.pyite.lab? (rd=1)
  R->>Ro: www.pyite.lab?
  Ro-->>R: Referral: ask tld (NS + glue)
  R->>T: www.pyite.lab?
  T-->>R: Referral: ask ns1 (NS + glue)
  R->>A: www.pyite.lab?
  A-->>R: 10.0.0.80 (aa=1, TTL 300)
  R-->>S: 10.0.0.80 (ra=1, TTL 300)
```

### DNS messages, flags and response codes

DNS normally runs over **UDP port 53** for speed. If an answer is too large to fit in one UDP
datagram, the server sets the **Truncated** flag (`tc`) in the header and the client retries over
**Transmission Control Protocol (TCP) port 53** (which is also used for zone transfers between authoritative servers).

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

Every DNS reply contains a 12-byte header and up to four sections: **`QUESTION`** (what was asked),
**`ANSWER`** (the records that answer it), **`AUTHORITY`** (NS referrals or Start of Authority,
SOA, records) and **`ADDITIONAL`** (glue records and extension options). Five header flags and four
Response Codes (RCODEs) appear in almost every lookup:

| Header flag / code | Meaning |
|---|---|
| `qr` | Query (`0`) or Response (`1`) |
| `aa` | Authoritative Answer — the server owns this zone, not a cached copy |
| `tc` | Truncated — answer did not fit in UDP; retry over TCP |
| `rd` / `ra` | Recursion Desired (set by stub) / Recursion Available (supported by resolver) |
| `NOERROR` (0) | Query succeeded (note: can still return 0 answers if the name exists but not that record type) |
| `NXDOMAIN` (3) | Non-Existent Domain — the queried name does not exist |
| `SERVFAIL` (2) | Server Failure — the resolver could not reach the authoritative server or validation failed |
| `REFUSED` (5) | Policy refusal — the server will not answer queries from this client |

### Resource records and reverse DNS

Every fact in a zone is a **resource record** with five fields: `name`, Time to Live (TTL) in
seconds, `class` (`IN` for Internet), `type` and `value`.

| Type | Question it answers | Worked example |
|---|---|---|
| `A` | Name → IPv4 address | `www.example.com. 300 IN A 93.184.215.14` |
| `AAAA` | Name → IPv6 address | `www.example.com. 300 IN AAAA 2001:db8::14` |
| `CNAME` | Alias → canonical name (cannot coexist with other records on the same name, RFC 2181 §10.1) | `blog.example.com. 300 IN CNAME www.example.com.` |
| `MX` | Domain → mail server name + preference (lower tried first) | `example.com. 300 IN MX 10 mail.example.com.` |
| `NS` | Zone → authoritative name server | `example.com. 3600 IN NS ns1.example.com.` |
| `SOA` | Start of Authority: primary server, admin email, serial, refresh, retry, expire, negative TTL | `@ SOA ns1.example.com. admin.example.com. 2 3600 600 86400 300` |
| `PTR` | IP address → name (reverse lookup) | `80.0.0.10.in-addr.arpa. 300 IN PTR www.pyite.lab.` |
| `TXT` | Arbitrary text (domain verification, email Sender Policy Framework) | `example.com. 300 IN TXT "v=spf1 mx -all"` |

**Reverse DNS** maps an IPv4 address back to a name by reversing its four octets under the special
domain `in-addr.arpa.` (so `10.0.0.80` becomes `80.0.0.10.in-addr.arpa.`, and IPv6 uses reversed
hex nibbles under `ip6.arpa.`). Reversing the octets puts the most-specific part on the left, just
like forward names, so address blocks can be delegated cleanly down the tree.

### Positive and negative caching

Every DNS record carries a **Time to Live (TTL)** in seconds. A recursive resolver stores the
answer in its cache and counts the TTL down toward zero; any client asking during that window gets
an instant cached reply without hitting the authoritative server.

Resolvers also cache *non-existence* (**negative caching**, RFC 2308 §5) so repeated typos do not
hammer authoritative servers. The negative cache duration is the smaller of the zone's SOA `MINIMUM`
field and the SOA record's own TTL (capped by the resolver's configured maximum).

## What goes wrong

- **Missing or misconfigured DHCP relay:** Clients on a remote LAN broadcast `DHCPDISCOVER` forever
  and time out without an IP address; the central DHCP server logs nothing because broadcasts never
  crossed the router.
- **Rogue DHCP server:** Because DHCP is unauthenticated, an unauthorised server on the same LAN can
  beat the real server's `DHCPOFFER` and hand out a bogus gateway or DNS server.
- **Wrong stub resolver address:** Every `dig` or browser lookup times out even though pinging IP
  addresses works fine.
- **Stale cache or forgotten SOA serial:** Moving a server without lowering TTL ahead of time leaves
  users hitting the old IP until caches expire; editing a zone without bumping the SOA serial stops
  secondary name servers from pulling the update.
- **Missing trailing dot in a zone file:** Writing `www.pyite.lab` without the final `.` inside the
  `pyite.lab.` zone silently expands it to `www.pyite.lab.pyite.lab.`.

## Check your understanding

1. Why does a DHCP client broadcast its `DHCPREQUEST` even after receiving a `DHCPOFFER` that tells
   it the server's IP address?

   <details class="deeper"><summary>Answer</summary>

   More than one DHCP server may have sent an offer. Broadcasting `DHCPREQUEST` with the chosen
   server's Option 54 Server Identifier lets every unchosen server hear that its offer was declined
   so it can return that address to its pool immediately.

   </details>

2. A DHCP relay on `192.168.10.1` forwards a client's `DHCPDISCOVER` to a server at `192.168.20.5`.
   What two jobs does the `giaddr` field perform?

   <details class="deeper"><summary>Answer</summary>

   First, it tells the DHCP server which subnet pool to allocate an address and gateway from
   (`192.168.10.0/24`). Second, it tells the server which IP address to send the unicast reply back
   to (`192.168.10.1`).

   </details>

3. What is the difference between a `NOERROR` response, an `NXDOMAIN` response and a query timeout
   when troubleshooting DNS?

   <details class="deeper"><summary>Answer</summary>

   `NOERROR` means the server answered and the name exists. `NXDOMAIN` means the server answered
   that the name does not exist. A timeout means the client never received any reply at all —
   pointing to a wrong resolver IP, routing failure, or a dead/blocked DNS server.

   </details>

4. Why are the octets reversed in `80.0.0.10.in-addr.arpa.`?

   <details class="deeper"><summary>Answer</summary>

   DNS reads from most specific on the left to least specific (the root) on the right. Reversing the
   octets places the network prefix closer to the root so `10.in-addr.arpa.` can delegate
   `0.0.10.in-addr.arpa.` to the organisation that owns `10.0.0.0/24`.

   </details>

## Where you'll see this

- `basics-dhcp`: capture DORA live, read DHCP options and timers, configure an SR Linux DHCP relay
  with `giaddr`, create a MAC reservation and test a rogue DHCP server.
- `basics-dns`: fix a broken stub resolver, walk a live delegation chain from root to authoritative,
  add `CNAME`, `MX`, `A` and `PTR` records, and watch resolver caching and `aa`/`ra` flags.
- `basics-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
