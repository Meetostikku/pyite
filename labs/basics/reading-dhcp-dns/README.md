# DHCP and DNS: how hosts bootstrap and find names

## Introduction

**What this lesson is about.** Before a laptop can open a single web page, two services have to work behind the scenes:

1. The **Dynamic Host Configuration Protocol (DHCP)** hands the host its settings: its Internet
   Protocol (IP) address, subnet mask, default gateway and name server address.
2. The **Domain Name System (DNS)** turns human-readable names like `www.pyite.lab` into IP
   addresses that packets can carry.

This lesson explains both protocols end to end: their messages, headers, state machines,
hierarchies and common failure modes.

**Where they came from.** Both protocols replaced something that stopped scaling. DHCP grew out of
the Bootstrap Protocol (BOOTP) of 1985, which could only answer machines listed in advance. DNS,
first described in 1983, replaced one shared file of every host's name. Each section tells its
protocol's story, with the people and the dates, in a fold.

**Where this lesson fits.** The module's first lesson, `basics-primer`, listed getting an address
and turning a name into an address as the first two jobs a host does. This reading explains both
in full. It follows `basics-ping-traceroute`, and its labs are `basics-dhcp` and `basics-dns`.

## Before you start

This lesson assumes the ideas from three earlier lessons in this module:

- **Headers, encapsulation, ports and MTU:** a packet travels inside a frame, and User Datagram
  Protocol (UDP) and Transmission Control Protocol (TCP) ports tell programs apart.
- **IPv4 addressing, subnetting and ARP:** subnet masks, the default gateway, Media Access Control
  (MAC) addresses, broadcasts, and how a host asks for the MAC address behind an IP address.
- **Ping and traceroute:** an echo request tests whether an address answers.

## Dynamic Host Configuration Protocol (DHCP)

Typing an IP address, subnet mask, default gateway and DNS server by hand on every laptop, phone
and printer does not scale. And a single typo creates a duplicate IP or a broken mask. DHCP
automates all four settings.

It is defined in Request for Comments (RFC) 2131, one of the numbered
documents that define Internet protocols. DHCP lends each host an address for a limited time,
called a **lease**, so addresses return to the pool when devices leave.

DHCP evolved from the 1985 Bootstrap Protocol (BOOTP, RFC 951). It inherited BOOTP's User Datagram
Protocol (UDP) ports: **UDP port 67** for servers and relays (a relay carries requests between networks; it has its own
section below), and **UDP port 68** for clients.

```play
zoom: next
say: >-
  A host needs four settings before it can use a network: an IP address, a subnet mask, a default gateway,
  and a DNS server. Typing them by hand on every laptop, phone and printer doesn't scale, and one typo
  creates a duplicate IP or a broken mask. The Dynamic Host Configuration Protocol, DHCP, hands out all four.
  A DHCP server lends each host its address for a limited time, called a lease, so addresses return to the
  pool when devices leave. DHCP grew out of the older Bootstrap Protocol, BOOTP, and kept its ports: UDP port
  67 for servers and relays, and UDP port 68 for clients.
mark: [[IP address, subnet mask, default gateway, DNS server], (none), DHCP server, lends for a lease, [UDP port 67, UDP port 68]]
```

```mermaid
flowchart LR
  server["DHCP server · UDP port 67"] -- "lends for a lease" --> client["DHCP client · UDP port 68"]
  client --> ip["IP address"]
  client --> mask["subnet mask"]
  client --> gw["default gateway"]
  client --> dns["DNS server"]
```

Where did BOOTP come from, and why wasn't it enough? Picture a workstation with no disk of its own.
When it's switched on, the small program in its read-only memory must fetch the rest from a server.
But first it needs its own IP address, the server's address and the name of the file to load.

An earlier answer, the Reverse Address Resolution Protocol (RARP), worked at the link layer, so each
operating system needed special kernel changes to use it.

BOOTP runs over IP and UDP instead. The client broadcasts a request to `255.255.255.255`, and a
server replies with the client's IP
address, the server's address and the name of a boot file.

But the server finds the client's
address in a database that relates each hardware address to an IP address, and discards a request
it can't match. So every machine had to be listed in advance, with one fixed address each.

```play
zoom: next
say: >-
  Where did BOOTP come from, and why wasn't it enough? Picture a workstation with no disk of its own. When
  it's switched on, the small program in its read-only memory must fetch the rest from a server, but first
  it needs its own IP address, the server's address, and the name of the file to load. An earlier answer,
  the Reverse Address Resolution Protocol, RARP, worked at the link layer, so each operating system needed
  special kernel changes to use it. In September 1985, Bill Croft of Stanford University and John Gilmore
  of Sun Microsystems published BOOTP, which runs over IP and UDP instead. But BOOTP had a catch. The server
  finds the client's address in a table that relates each hardware address to an IP address, so every
  machine had to be listed in advance, with one fixed address each.
mark: ["(none)", "no disk: boot code in read-only memory", ~, "RARP: needed kernel changes",
  "BOOTP, 1985: ask a server over UDP", ~, "catch: a table listed in advance, one fixed address each"]
```

```mermaid
flowchart LR
  D["no disk: boot code in read-only memory"] --> B["BOOTP, 1985: ask a server over UDP"]
  R["RARP: needed kernel changes"] --> B
  B --> T["catch: a table listed in advance, one fixed address each"]
```

DHCP kept BOOTP's message format, so BOOTP clients still worked. The decision it added: **a
server lends addresses from a pool for a limited time, so clients need no manual
configuration, and an address no longer needed goes back for reuse.** That loan is the lease, and
the BOOTP format is why DHCP messages still carry fields like `yiaddr`, "your IP address". A fold below says who wrote each protocol, and when.

```play
show: next
say: >-
  Here's a diskless client, a new machine, and a boot server. The diskless client starts from its
  read-only memory, knowing only its hardware address. It broadcasts a BOOTP request, and the server finds
  that hardware address in its table, and replies with an IP address, the server's address, and the name of
  a boot file. Now a machine nobody listed asks too. Its hardware address isn't in the table, so the request
  is discarded. DHCP kept BOOTP's message format, but lends an address from a pool for a limited time. The
  new machine gets a lease, and nobody had to list it first.
card: [{still: 0}, 1, 2, 3, ~, 4, ~]
mark: [[diskless client, new machine, boot server], diskless client, boot server, new machine, new machine,
  boot server, new machine]
```

```show
title: From a fixed BOOTP table to a DHCP lease
text: Step through a diskless client booting with BOOTP, a machine BOOTP can't serve, and the DHCP lease that fixed it.
simplifies: One switch and one server; the boot file download and DHCP's four messages (next) are left out.
stage:
  nodes:
    dc: {at: [40, 60], kind: host, label: diskless client}
    nm: {at: [40, 260], kind: host, label: new machine}
    sw1: {at: [260, 160], kind: switch}
    srv: {at: [500, 160], kind: server, label: boot server}
  links: [dc-sw1, nm-sw1, sw1-srv]
tables:
  "server: address table":
    columns: [hardware address, IP address]
    rows:
      - [diskless client's MAC, one fixed address]
simulate:
  - caption: The diskless client starts from its read-only memory. It knows only its hardware address.
    ports: {dc:sw1: {text: no IP yet, tone: warn}}
  - caption: "BOOTP (1985): it broadcasts a request to 255.255.255.255. The server finds its hardware address in the table and replies: your IP, the server's address, the boot file."
    send:
      - {path: [dc, sw1, srv], label: BOOTREQUEST, color: "#e8590c"}
      - {path: [srv, sw1, dc], label: BOOTREPLY, color: "#2b8a3e", at: 1.4}
    ports: {dc:sw1: {text: fixed IP, tone: ok}}
  - caption: A machine nobody listed asks too. Its hardware address isn't in the table, so the request is discarded.
    send: [{path: [nm, sw1, srv], label: BOOTREQUEST, color: "#e8590c", drop: not in table}]
    ports: {nm:sw1: {text: no IP, tone: bad}}
  - caption: DHCP (RFC 1541, 1993; RFC 2131, 1997) keeps BOOTP's format but lends an address from a pool for a limited time. The new machine gets a lease with no one listing it first.
    send: [{path: [srv, sw1, nm], label: lease from pool, color: "#2b8a3e"}]
    ports: {nm:sw1: {text: leased IP, tone: ok}}
    tables: {"server: address table": {set: [[new machine's MAC, "pool address, leased"]]}}
```

<details class="deeper"><summary>Going deeper: who wrote BOOTP and DHCP, and when</summary>

In September 1985 Bill Croft of Stanford University and John Gilmore of Sun Microsystems published
BOOTP as [RFC 951](https://www.rfc-editor.org/rfc/rfc951.html). DHCP's October 1993 specification was
[RFC 1541](https://www.rfc-editor.org/rfc/rfc1541.html), by Ralph Droms of Bucknell University. It was
revised as [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html) in 1997.

</details>

### The four-step exchange: DORA

A newly connected client has no IP address and does not know where any DHCP server lives. Its only
identity is its 48-bit Media Access Control (MAC) address, the hardware address of its network
interface. So it shouts to the entire local area network (LAN), using:

- source IP `0.0.0.0` (it has no address yet);
- destination IP `255.255.255.255` and destination MAC `ff:ff:ff:ff:ff:ff` (everyone on this LAN).

The four-message conversation is remembered as **Discover, Offer, Request, Acknowledge (DORA)**:

```play
zoom: next
say: >-
  A new client has no IP address, and doesn't know where any DHCP server lives. Its only identity is its MAC
  address, the 48-bit hardware address of its network interface. So it shouts to the whole LAN, from source
  IP 0.0.0.0 to 255.255.255.255, which means everyone on this LAN. Four messages follow, remembered as DORA:
  Discover, Offer, Request, Acknowledge. One, the client broadcasts a Discover: are there any DHCP servers on
  this network? It carries the client's MAC address and a random transaction ID. Two, a server answers with
  an Offer: an available address for the client, a lease time, and configuration options. Three, the client
  picks one offer, for example the first it hears, and broadcasts a Request that names the winning server.
  Four, that server commits the lease with an ACK and confirms all the settings. If the address is no longer
  valid, the server sends a NAK instead, and the client starts again with a Discover.
mark:
  - "Client (UDP 68)"
  - ~
  - "1. DHCPDISCOVER (broadcast: 0.0.0.0 → 255.255.255.255)"
  - ["1. DHCPDISCOVER (broadcast: 0.0.0.0 → 255.255.255.255)", "2. DHCPOFFER (yiaddr = 192.168.20.140, options)", "3. DHCPREQUEST (broadcast: I choose server .20.5, .140)", "4. DHCPACK (lease 10m, T1 5m, T2 8m45s, mask, router, DNS)"]
  - "1. DHCPDISCOVER (broadcast: 0.0.0.0 → 255.255.255.255)"
  - ~
  - "2. DHCPOFFER (yiaddr = 192.168.20.140, options)"
  - "3. DHCPREQUEST (broadcast: I choose server .20.5, .140)"
  - "4. DHCPACK (lease 10m, T1 5m, T2 8m45s, mask, router, DNS)"
  - ~
```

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
3. **DHCPREQUEST (client → broadcast):** The client chooses one offer and **broadcasts** its choice,
   naming the winning server in Option 54 (Server Identifier; the next section explains options).
   - How it chooses is up to the implementation; RFC 2131 §4.4.1 gives "the first DHCPOFFER" as an
     example.
   - The request implicitly declines every other offer (RFC 2131 §3.1), so any *other* server that
     made one can free an address it held back.
4. **`DHCPACK` (server → client):** The chosen server commits the lease and confirms all parameters.
   If the address is no longer valid, the server sends **`DHCPNAK`** instead, forcing the client back
   to `DISCOVER`.

Three additional message types handle edge cases:

```play
zoom: next
say: >-
  Three more message types handle edge cases. A Decline: the client ran an ARP probe and found the offered
  address already in use. A Release: the client gives its address back before it shuts down. And an Inform:
  a host with a static IP asks only for options, like its DNS servers.
mark: [(none), DHCPDECLINE, DHCPRELEASE, DHCPINFORM]
```

| Message | When |
|---|---|
| **DHCPDECLINE** | The client ran an Address Resolution Protocol (ARP) probe and found the offered IP already in use. |
| **DHCPRELEASE** | The client voluntarily gives the address back before shutdown. |
| **DHCPINFORM** | A host with a static IP asks only for options, like DNS servers. |

```play
show: next
say: >-
  Now put two DHCP servers on one LAN. The client broadcasts its Discover, so both servers hear it. Each may
  hold an address back, and each sends an Offer: A offers 192.168.20.140, B offers 192.168.20.200, and A's
  arrives first. The Offer already told the client server A's address. So why is the Request still
  broadcast?
card: [{still: 0}, 1, 2, ~, ~]
mark: [[server A .20.5, server B .20.6], client, [server A .20.5, server B .20.6], server A .20.5, ~]
think: 4
wait: 1
```

```show
title: Two servers offer, the broadcast Request settles it
text: pc1 joins a LAN with two DHCP servers. Both offer; pc1 picks one and tells everyone.
simplifies: One LAN with no relay; options other than the address are left out.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: client}
    sw1: {at: [250, 130], kind: switch}
    dhcpA: {at: [460, 40], kind: host, label: server A .20.5}
    dhcpB: {at: [460, 220], kind: host, label: server B .20.6}
  links: [pc1-sw1, sw1-dhcpA, sw1-dhcpB]
tables:
  "the offers":
    columns: [server, offered, status]
    rows: []
simulate:
  - caption: "pc1 broadcasts DHCPDISCOVER: source 0.0.0.0, destination 255.255.255.255, its MAC in chaddr and a random xid. Both servers hear it."
    send:
      - {path: [pc1, sw1, dhcpA], label: DISCOVER, color: "#1c7ed6"}
      - {path: [pc1, sw1, dhcpB], label: DISCOVER, color: "#1c7ed6"}
  - caption: Both servers choose an address and send a DHCPOFFER with the same xid. Each may hold its address back, but RFC 2131 doesn't require it. A's arrives first.
    send:
      - {path: [dhcpA, sw1, pc1], label: OFFER .20.140, color: "#2b8a3e"}
      - {path: [dhcpB, sw1, pc1], label: OFFER .20.200, color: "#2b8a3e", at: 0.4}
    tables: {"the offers": {set: [[A, 192.168.20.140, offered], [B, 192.168.20.200, offered]]}}
  - caption: pc1 picks A's offer and broadcasts a DHCPREQUEST naming server A in option 54. B hears it too, sees it lost, and frees .200 if it was holding it.
    send:
      - {path: [pc1, sw1, dhcpA], label: "REQUEST (server A)", color: "#1c7ed6"}
      - {path: [pc1, sw1, dhcpB], label: "REQUEST (server A)", color: "#1c7ed6"}
    tables: {"the offers": {set: [[B, 192.168.20.200, back in pool]]}}
  - caption: A commits the lease with a DHCPACK. pc1 configures the address, mask, router and DNS server.
    send: [{path: [dhcpA, sw1, pc1], label: ACK, color: "#2b8a3e"}]
    tables: {"the offers": {set: [[A, 192.168.20.140, leased]]}}
    ports: {pc1:sw1: {text: .20.140, tone: ok}}
```

```play
show: Two servers offer, the broadcast Request settles it
say: >-
  So that every server hears the decision. The Request names server A in Option 54, the Server Identifier. B
  hears it too, sees that it lost, and frees its address if it was holding it. A unicast to A alone could leave B
  holding that address for nothing. Then A commits the lease with an ACK, and the client configures its
  address, mask, router and DNS server.
card: [{still: 2}, 3, ~, ~, 4]
mark: [(none), server A .20.5, server B .20.6, back in pool, client]
```

```quiz
question: "The DHCPOFFER told pc1 server A's address. Why is the DHCPREQUEST still broadcast?"
choices:
  - text: "So every server that made an offer hears which one won, and the losers can free their addresses at once"
    correct: true
    why: "Option 54 names the chosen server. A unicast to A alone could leave B holding .200 for nothing."
  - text: "pc1 has no IP address yet, so it can't send unicast"
    why: "Clients can send from 0.0.0.0 to a unicast address; the broadcast is chosen so all servers hear the decision."
  - text: "Routers need to see it"
    why: "Routers don't forward broadcasts; the reason is the other servers on the LAN."
```

### Inside a DHCP message

Every DHCP message has the same layout. A fixed header comes first. Then a 4-byte **magic cookie**
(`0x63825363`) marks where the options start. Then come variable-length **Type-Length-Value (TLV)
options** (RFC 2132), each one a setting such as the mask or the router:

```figure
type: header
title: A DHCP message
note: "Layout from RFC 2131 §2. The options are defined in RFC 2132."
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

```play
zoom: next
say: >-
  Every DHCP message has the same layout: a fixed header, then a 4-byte magic cookie that marks where the
  options start, then the options, each one a setting such as the mask or the router. The op field is 1 for a
  request from a client, and 2 for a reply from a server. Hops starts at 0, and each relay agent adds 1, to
  prevent relay loops. The transaction ID is the random number the client chooses, to match replies to its
  request. The highest bit of the flags is the Broadcast flag, for a client that can't receive unicast before
  it has an IP. The client IP address is filled in only when the client already holds a lease and is
  renewing. Your IP address is the address the server is offering or assigning. The gateway, or relay,
  address is 0.0.0.0 on a local LAN, or filled in by a DHCP relay. The client hardware address holds the
  client's MAC address in its first 6 bytes. And the options carry the message type, the subnet mask, the
  router, the DNS server, the lease time, and the T1 and T2 timers.
mark: [Options, op, hops, xid, flags, ciaddr, yiaddr, giaddr, chaddr, Options]
```

| Field | Size | Purpose |
|---|---|---|
| `op` | 1 byte | `1` = BOOTREQUEST (client → server), `2` = BOOTREPLY (server → client) |
| `hops` | 1 byte | Starts at `0`; incremented by each relay agent; a relay discards a request whose hops exceeds 16 (RFC 1542 §4.1.1) |
| `xid` | 4 bytes | Random Transaction ID chosen by the client to match replies to its request |
| `flags` | 2 bytes | Highest bit (`0x8000`) is the Broadcast flag. It asks the server to broadcast replies, for a client that cannot receive unicast before having an IP |
| `ciaddr` | 4 bytes | Client IP address (filled in only when the client already holds a lease and is renewing) |
| `yiaddr` | 4 bytes | "Your" IP address — the address the server is offering or assigning |
| `giaddr` | 4 bytes | Gateway (relay) IP address — `0.0.0.0` on a local LAN, or filled in by a DHCP relay |
| `chaddr` | 16 bytes | Client Hardware Address (first 6 bytes hold the Ethernet MAC) |
| Options | Variable | Option `53` = DHCP Message Type; `1` = Subnet Mask; `3` = Router; `6` = DNS Server; `51` = Lease Time; `54` = Server ID; `55` = Parameter Request List; `58` = T1; `59` = T2 |

<details class="deeper"><summary>Going deeper: options on the wire, and who sends to whom</summary>

Every option after the magic cookie is coded the same way: one byte of option code, one byte of
length, then that many bytes of value.

Two codes have no length byte at all: `0` is padding and
`255` marks the end of the options. So the subnet mask `255.255.255.0` travels as `01 04 ff ff ff
00`, and Option 53 for a `DHCPOFFER` is `35 01 02`.

| Option 53 value | Message |
|---|---|
| 1, 2, 3 | `DHCPDISCOVER`, `DHCPOFFER`, `DHCPREQUEST` |
| 4 | `DHCPDECLINE` |
| 5, 6 | `DHCPACK`, `DHCPNAK` |
| 7, 8 | `DHCPRELEASE`, `DHCPINFORM` |

A few more options you'll meet:

| Option | Name | What it does |
|---|---|---|
| `50` | Requested IP Address | the client names the address it wants |
| `61` | Client Identifier | an ID that can replace the MAC as the lease key |
| `12` | Host Name | the client's name |
| `82` | Relay Agent Information | added by relays (below) |
| `121` | Classless Static Routes (RFC 3442) | can hand a client routes beyond its default gateway |

The fixed header plus `sname` and `file` is 236 bytes. So even a tiny DHCP message is large: with
the cookie and a few options, around 300 bytes. RFC 2131 §2 says a client must accept a message of
at least 576 bytes.

How a reply is addressed depends on what the client can receive (RFC 2131 §4.1). With no relay and
a client that has no address yet:

| Message | Source IP | Destination IP | Destination MAC |
|---|---|---|---|
| `DHCPDISCOVER` | `0.0.0.0` | `255.255.255.255` | broadcast |
| `DHCPOFFER`, `DHCPACK` | the server | `yiaddr`, or `255.255.255.255` if the Broadcast flag is set | `chaddr`, or broadcast |
| `DHCPREQUEST` | `0.0.0.0` | `255.255.255.255` | broadcast |

A server may unicast a `DHCPOFFER` to an address the client doesn't hold yet. It then has to
deliver it without ARP, straight to `chaddr`. Some clients' network stacks drop unicast IP before
the address is configured. Those clients set the Broadcast flag to ask for broadcast replies
instead.

</details>

### The DHCP lease state machine

A lease is a temporary contract. RFC 2131 §4.4 defines the client's lifecycle, and §4.4.5 its two
renewal timers:

- **T1**, by default at 50% of the lease: time to renew with the same server;
- **T2**, by default at 87.5% of the lease: time to ask any server.

```play
zoom: next
say: >-
  A lease is a temporary contract, and RFC 2131 defines the client's lifecycle. The client starts in Init,
  broadcasts a Discover, and moves to Selecting. An Offer arrives, it sends a Request, and moves to
  Requesting. An ACK puts it in Bound, and a NAK sends it back to Init. Then two timers run. At T1, by
  default 50 percent of the lease, it moves to Renewing and sends a unicast Request to the same server. If
  that server never answers, then at T2, by default 87.5 percent of the lease, it moves to Rebinding and
  broadcasts its Request to any server. An ACK in either state puts it back in Bound. But if the lease
  expires, or a NAK comes, it's back to Init.
mark: [(none), [INIT, SELECTING], REQUESTING, BOUND, (none), [RENEWING, "T1 (50% lease)"], [REBINDING, "T2 (87.5% lease)"], BOUND, INIT]
```

```mermaid
stateDiagram-v2
  direction LR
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

Take a 10-minute (600-second) lease:

```play
zoom: next
say: >-
  Take a 10-minute lease, 600 seconds. At five minutes, T1, the client quietly asks its original server to
  extend the lease. If that server is unreachable, then at eight minutes forty-five, T2, the client
  broadcasts to any server that can extend it. And at ten minutes, with still no answer, it must drop the
  address and go back to Init. So if the server is down when T1 arrives, does the client lose its address?
mark: [(none), "5:00", "8:45", "10:00", ~]
think: 4
wait: 1
```

| Time | Timer | What the client does |
|---|---|---|
| **5:00** | T1 | Sends a quiet **unicast** `DHCPREQUEST` directly to the original server to extend the lease. |
| **8:45** | T2 | The original server was unreachable. The client enters `REBINDING` and **broadcasts** `DHCPREQUEST` to any server that can extend it. |
| **10:00** | lease ends | Still no answer: the client must drop the IP and return to `INIT`. |

```play
show: next
say: >-
  No: it keeps its address and keeps asking. Here's one real run of the course's DHCP lab. pc3 gets
  192.168.20.138 for 600 seconds, and then we switch the server off. At T1, exactly five minutes in, pc3 asks
  the server that gave it the lease, directly: may I keep it? Nobody answers, but the address still works.
  So pc3 waits half of the time left and asks again, at 7 minutes 31, and still nothing. We start the server
  again about 8 minutes in, and pc3 asks once more at 8 minutes 47, just past T2. This client still asks the
  same server directly, though RFC 2131 says a client past T2 should broadcast to any server. The server
  answers 5 milliseconds later: another 600 seconds. pc3 kept its address all along.
card: [{still: 0}, ~, 1, 2, ~, 3, 4, ~, 5, ~]
mark: [(none), ~, ["it's yours for 600 s (ACK)", switched off], "5:00", ~, "7:31", [running again, "8:47"], ~, "yes, 600 s more (ACK)", renewed]
```

```show
title: Renewing a 10-minute lease when the server goes away
text: "One real run of the course's basics-dhcp lab: pc3 takes a 600-second lease, then the server is switched off and pc3 tries to renew."
simplifies: "From a throwaway basics-dhcp run (tcpdump -tttt on pc3). Times are minutes:seconds after the lease was granted."
scene:
  type: ladder
  parties: [{pc3: "pc3 192.168.20.138"}, {dhcp: "dhcp 192.168.20.5"}]
  from: "basics-dhcp throwaway run: busybox udhcpc 1.36.1 on pc3, dnsmasq 2.90, tcpdump on pc3"
simulate:
  - caption: "pc3 gets 192.168.20.138 for 600 seconds. RFC 2131's default timers for this lease: T1 at half, 5:00, and T2 at seven-eighths, 8:45. Then the server is switched off (we stopped dnsmasq)."
    send:
      - {from: dhcp, to: pc3, label: "it's yours for 600 s (ACK)", time: "0:00"}
    mark: {dhcp: {text: switched off, tone: bad}}
  - caption: "At T1, exactly 5:00, pc3 asks the server that gave it the lease, directly (unicast): may I keep it? Nobody answers, but the address still works."
    send: [{from: pc3, to: dhcp, label: "keep .138? (REQUEST): no reply", time: "5:00"}]
  - caption: "No reply, so pc3 waits half of the time left and asks again: 7:31. Still nothing."
    send: [{from: pc3, to: dhcp, label: "keep .138? (REQUEST): no reply", time: "7:31"}]
  - caption: "We start the server again about 8 minutes in. pc3 halves the wait once more and asks at 8:47, just past T2. This busybox client still asks the same server directly; RFC 2131 says a client past T2 should broadcast to any server."
    mark: {dhcp: {text: running again, tone: ok}}
    send: [{from: pc3, to: dhcp, label: "may I keep .138? (REQUEST)", time: "8:47"}]
  - caption: "The server answers 5 ms later: another 600 seconds. pc3 kept its address all along. Had nobody answered by 10:00, it would have had to drop it and start again with a DISCOVER."
    send: [{from: dhcp, to: pc3, label: "yes, 600 s more (ACK)", time: "8:47"}]
    mark: {pc3: {text: renewed, tone: ok}}
```

```quiz
question: "A client's DHCP server is down when T1 arrives. What does the client do?"
choices:
  - text: "Keeps using its address and retries; at T2 it broadcasts to any server, and only at lease expiry does it give the address up"
    correct: true
    why: "T1 and T2 leave time for the server to come back or another to step in. The address stays valid until the lease ends."
  - text: "Drops its address straight away and sends a DISCOVER"
    why: "The lease is still valid; dropping it early would cut traffic for no reason."
  - text: "Picks a link-local 169.254 address"
    why: "That only happens when a client gets no address at all, not while it still holds a valid lease."
```

<details class="deeper"><summary>Going deeper: retransmission, reboot and renewal timing</summary>

DHCP runs over UDP, which never retransmits, so the client does it itself. RFC 2131 sets the pace:

- **Start-up.** A client should wait a random 1–10 seconds before its first `DHCPDISCOVER`
  (§4.4.1). Then a building full of PCs powering on after an outage doesn't hit the server at once.
- **Lost messages.** RFC 2131 §4.1 asks for randomized exponential backoff. Its example for 10 Mb/s
  Ethernet: about 4 seconds, then 8, doubling up to a 64-second maximum, each randomized by ±1 second.
- **Renewing and rebinding.** After T1 the client retries at half the time left until T2. After T2
  it retries at half the time left on the lease. Either way, never more often than every 60
  seconds (§4.4.5).

The diagram above leaves out one path. A client may remember its last address, after a reboot or
when a cable is plugged back in. It then starts in **`INIT-REBOOT`** and skips `DHCPDISCOVER` and
`DHCPOFFER`.

It broadcasts a `DHCPREQUEST` naming that address in Option 50, with `ciaddr` left as
`0.0.0.0`. A server that knows the address is wrong for this network answers `DHCPNAK`, and the
client starts again from `INIT`. That's why a laptop moved to another LAN sometimes pauses before
it gets a new address.

A server checks too. Before offering an address that might be in use, it should probe it, for
example with an Internet Control Message Protocol (ICMP) echo request (§2.2). Then, after the
`DHCPACK`, the client runs its own ARP Probe and sends `DHCPDECLINE` if anything answers.

</details>

### Crossing routers: the DHCP relay agent

Routers do not forward Layer 2 broadcasts or limited IP broadcasts (`255.255.255.255`, RFC 919 §7). Without
help, you would need a separate DHCP server on every single LAN. A **DHCP relay agent** running on
the router bridges that gap (RFC 1542, RFC 2131 §4.1):

1. The client broadcasts `DHCPDISCOVER` on LAN A (`192.168.10.0/24`).
2. The router hears it on its LAN A interface (`192.168.10.1`). It increments `hops` and writes
   `192.168.10.1` into the **`giaddr`** field. Then it forwards the message as a **unicast** UDP
   packet (to server port 67, RFC 1542 §4.1.1 lets the destination be configured) to the central DHCP server on LAN B (`192.168.20.5`).
3. The server reads `giaddr` (`192.168.10.1`). That tells it two things at once:
   - **which address pool** to allocate from (LAN A's pool, with LAN A's gateway option);
   - **where to send the unicast reply**.
4. The router receives the `DHCPOFFER` on UDP 67 and delivers it to the client on LAN A.

```play
zoom: next
say: >-
  Routers don't forward broadcasts, so without help you'd need a DHCP server on every single LAN. A DHCP
  relay agent, running on the router, bridges that gap. Here pc1, on LAN A, leases an address from a server
  on LAN B. pc1 broadcasts its Discover on LAN A, from 0.0.0.0. The router hears it on its LAN A interface,
  192.168.10.1. It adds 1 to hops, writes its own address, 192.168.10.1, into the gateway address field,
  and forwards the message as a unicast packet to the server at 192.168.20.5. That gateway address tells the
  server two things at once: which pool to use, LAN A's, and where to send its reply. So the server picks
  192.168.10.140 from LAN A's pool, and sends its Offer to the relay. The relay delivers it on LAN A,
  straight to pc1's MAC address. The Request is relayed exactly the same way. Then the ACK comes back, and
  pc1 configures 192.168.10.140, with its gateway and DNS server. One more tool: for printers and servers
  that need the same address every time, an administrator adds a DHCP reservation, which maps the device's
  MAC address to a fixed IP outside the dynamic pool.
mark:
  - (none)
  - "Relay agent 192.168.10.1"
  - ["pc1 (LAN A)", "DHCP server 192.168.20.5"]
  - "1. DISCOVER, broadcast from 0.0.0.0"
  - "Relay agent 192.168.10.1"
  - "2. DISCOVER relayed: unicast, giaddr 192.168.10.1"
  - ~
  - "3. OFFER 192.168.10.140, to 192.168.10.1"
  - "4. OFFER delivered to pc1's MAC (chaddr)"
  - "5. REQUEST, relayed the same way"
  - "6. ACK, relayed the same way"
  - (none)
```

```mermaid
sequenceDiagram
  participant C as pc1 (LAN A)
  participant R as Relay agent 192.168.10.1
  participant S as DHCP server 192.168.20.5
  C->>R: 1. DISCOVER, broadcast from 0.0.0.0
  R->>S: 2. DISCOVER relayed: unicast, giaddr 192.168.10.1
  S->>R: 3. OFFER 192.168.10.140, to 192.168.10.1
  R->>C: 4. OFFER delivered to pc1's MAC (chaddr)
  C->>S: 5. REQUEST, relayed the same way
  S->>C: 6. ACK, relayed the same way
```

```show
title: DORA through a relay agent
text: Step through pc1 leasing an address that a DHCP server on another LAN hands out, and watch the addresses change at the relay.
simplifies: One client, one relay and one server, and the client does not set the Broadcast flag. ARP, the lease timers and every option except the address are left out.
stage:
  nodes:
    pc1: {at: [40, 60], kind: host, label: client}
    r1: {at: [300, 60], label: relay agent}
    dhcp1: {at: [560, 60], kind: host, label: DHCP server}
  links: [{pc1-r1: LAN A}, {r1-dhcp1: LAN B}]
start:
  ports:
    pc1:r1: {text: no address, tone: muted}
    r1:pc1: 192.168.10.1
    r1:dhcp1: 192.168.20.1
    dhcp1:r1: 192.168.20.5
tables:
  "Each packet's addresses":
    columns: [packet, source IP, destination IP, giaddr]
    rows: []
simulate:
  - caption: pc1 has no address yet, so it broadcasts a DHCPDISCOVER on LAN A with source IP 0.0.0.0 (UDP port 68) and destination IP 255.255.255.255 (UDP port 67). Its MAC address rides in chaddr.
    send: [{from: pc1, to: r1, label: DISCOVER (broadcast), color: "#1c7ed6"}]
    tables: {"Each packet's addresses": {set: [[1 DISCOVER, "0.0.0.0", 255.255.255.255, "0.0.0.0"]]}}
  - caption: Routers don't forward broadcasts, but r1 is a relay agent. It writes the address of its ingress interface, 192.168.10.1, into giaddr, adds 1 to hops, and sends the message on as a unicast packet with destination IP 192.168.20.5.
    send: [{from: r1, to: dhcp1, label: DISCOVER (relayed), color: "#1c7ed6"}]
    tables: {"Each packet's addresses": {set: [[2 DISCOVER relayed, 192.168.20.1, 192.168.20.5, 192.168.10.1]]}}
  - caption: The server reads giaddr. It tells the server which pool to use (LAN A, 192.168.10.0/24) and where to send the answer. It picks 192.168.10.140 and sends a DHCPOFFER with destination IP 192.168.10.1, the relay.
    send: [{from: dhcp1, to: r1, label: OFFER .10.140, color: "#2b8a3e"}]
    tables: {"Each packet's addresses": {set: [[3 OFFER, 192.168.20.5, 192.168.10.1, 192.168.10.1]]}}
  - caption: r1 delivers the offer on LAN A. Its destination IP is the offered address and its destination MAC is pc1's chaddr, so the frame reaches pc1 even though pc1 has not configured that address yet.
    send: [{from: r1, to: pc1, label: OFFER .10.140, color: "#2b8a3e"}]
    tables: {"Each packet's addresses": {set: [[4 OFFER delivered, 192.168.10.1, 192.168.10.140, 192.168.10.1]]}}
  - caption: pc1 accepts by broadcasting a DHCPREQUEST that names the server (option 54) and the address. r1 relays it exactly as before, so the server sees giaddr again.
    send: [{path: [pc1, r1, dhcp1], label: REQUEST, color: "#1c7ed6"}]
    tables: {"Each packet's addresses": {set: [[5 REQUEST, "0.0.0.0", 255.255.255.255, "0.0.0.0"]]}}
  - caption: The server commits the lease and answers with a DHCPACK, relayed back the same way. pc1 now configures 192.168.10.140/24 with its gateway and DNS server, and starts its lease timers.
    send: [{path: [dhcp1, r1, pc1], label: ACK, color: "#2b8a3e"}]
    ports: {pc1:r1: {text: 192.168.10.140, tone: ok}}
    tables: {"Each packet's addresses": {set: [[6 ACK delivered, 192.168.10.1, 192.168.10.140, 192.168.10.1]]}}
```

Some printers and servers need the same IP every time, without manual configuration. For them an
administrator adds a **DHCP reservation**: it maps the device's MAC address (`chaddr`) to a fixed
IP outside the dynamic pool.

```quiz
question: "A DHCP relay forwards a Discover. Which field tells the central server which pool to use?"
choices:
  - text: "giaddr, filled in with the relay's ingress interface address"
    correct: true
    why: "The server matches giaddr (192.168.10.1 in the card above) to the subnet 192.168.10.0/24 and sends its reply there."
  - text: "chaddr, the client's MAC"
    why: "chaddr identifies the client (and reservations), but says nothing about which subnet it sits on."
  - text: "yiaddr"
    why: "yiaddr is filled in by the server with the address it offers."
```

<details class="deeper"><summary>Going deeper: relay agent information (Option 82)</summary>

`giaddr` tells the server which subnet a client is on, but not which switch port or which
customer line. RFC 3046 lets the relay add **Option 82, Relay Agent Information**, to the message it
forwards. It holds sub-options set by the relay:

- Circuit ID (sub-option 1), an agent-local identifier of the circuit the request arrived on, such as a
  switching hub port number (RFC 3046 §3.1);
- Remote ID (sub-option 2), an identifier for the remote end of the circuit, such as a cable modem ID
  or a user name (RFC 3046 §3.2).

The server echoes Option 82 back in its reply. The relay removes it before passing the reply to the
client, so clients never see it.

A server may use these values in its address-assignment policy, so it can pick an address
per circuit or per subscriber (RFC 3046 §3.1, §3.2). RFC 3046 was written for relays in circuit access units, such as DSL
and cable equipment.

A switch that inspects DHCP traffic as a security feature (DHCP snooping) can add Option 82
itself. On Cisco Catalyst 9000 switches that is the default.

An upstream device that can't verify
it has to drop the request when `giaddr` is empty: RFC 3046 §2.1 has a first-hop relay discard
such a packet from an untrusted circuit, and Cisco shows an upstream switch without snooping doing
so. That is one way "DHCP stopped after we turned on the switch feature" happens.

</details>

## Domain Name System (DNS)

IP addresses are built for routers, not people. **DNS** (RFC 1034, RFC 1035) is like a phone book
for the Internet, except that no one holds the whole book. It is a globally distributed,
hierarchical database. It maps names to IP addresses, mail servers, aliases and reverse pointers.

DNS replaced one shared file that every host had to copy, which stopped scaling as the number of
hosts grew. The fold below tells that story and lists the design goals.

<details class="deeper"><summary>Going deeper: from one shared file to DNS</summary>

Before DNS, the Network Information Center (NIC) kept every host's name and address in one file,
and every host copied it by File Transfer Protocol (FTP).

RFC 1034, by P. Mockapetris of
the Information Sciences Institute, November 1987, explains why that had to end ([RFC 1034
§2.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.1)). The bandwidth used to send out each new
version grew with the square of the number of hosts. Organizations running their own networks had to
wait for the NIC to publish their changes. And applications wanted a general name service, not just
addresses.

Several proposals followed. They differed, but shared one idea: a hierarchical name space, roughly
following the structure of organizations, with a dot marking each level. Mockapetris described a
distributed database in RFC 882 and RFC 883 (November 1983). Experience with several implementations
then reshaped it into RFC 1034 and RFC 1035 ([RFC 1034
§2.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.1)).

The design goals in RFC 1034 explain much of what this lesson shows ([RFC 1034
§2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)):

- **Names say nothing about the network.** Names shouldn't have to contain network identifiers,
  addresses or routes.
- **Distributed, with local caching.** The database is maintained in many places, with local
  caching, so no one has to collect a full consistent copy.
- **The source controls the trade-off.** Between the cost of fetching data, the speed of updates
  and the accuracy of caches, the data's source decides, which here means the zone owner through
  each record's TTL.
- **Not tied to one transport.** Some systems would use datagrams for queries, and others
  connections; DNS today runs over both UDP and TCP.

</details>

### Hierarchy, delegation and glue records

DNS is an upside-down tree:

- Every complete name, a **Fully Qualified Domain Name (FQDN)**, ends with a trailing dot. That dot
  represents the **root** (`.`).
- Below the root sit **Top-Level Domains (TLDs)** like `.com`, `.org` or `.lab`.
- Below those sit individual domains like `pyite.lab.`.

Each part between dots is a **label**. A label is up to 63 octets, and a whole name up to 255 octets in wire form (RFC 1035 §2.3.4), which is 253 characters written with dots.

No single server holds the whole tree. Instead, a parent zone **delegates** a branch to child name
servers, using **Name Server (`NS`)** records. (A **zone** is the part of the tree one set of
servers is responsible for. A record is one fact in a zone; "Resource records and reverse DNS"
below lists the types.)

Sometimes the child's name server lives *inside* the branch being
delegated: for example, `pyite.lab.` is served by `ns1.pyite.lab.`. To find ns1 you would have to
ask ns1, a chicken-and-egg loop. So the parent must also supply a **glue record**: an `A` (or
`AAAA`) record for `ns1.pyite.lab.` in the Additional section of its answer. An answer
that points to the child's servers instead of giving the final record is a **referral**.

The card below and the quizzes after it name a few header flags. The next two sections explain the
servers' roles and each flag.

```play
zoom: next
say: >-
  IP addresses are built for routers, not people. The Domain Name System, DNS, is like a phone book for the
  Internet, except that no one holds the whole book. It's a distributed database, shaped like an upside-down
  tree. At the top is the root, written as a single dot, and every complete name, a fully qualified domain
  name, ends with that dot. Below the root sit the top-level domains, like .com, .org or .lab. Below those
  sit individual domains, like pyite.lab. No single server holds the whole tree. Instead, a parent zone
  delegates a branch to the child's name servers, using NS records. But the name server for pyite.lab is
  ns1.pyite.lab., a name inside the branch being delegated. To find ns1, you'd have to ask ns1. So the parent
  also hands over ns1's address, a glue record, in the Additional section of its answer.
mark: [(none), ~, ~, "root .", [".com", ".org", ".lab"], "pyite.lab.", (none), "delegates with NS", "ns1.pyite.lab.", ~, ~]
```

```mermaid
flowchart LR
  root["root ."] --> com[".com"]
  root --> org[".org"]
  root --> lab[".lab"]
  lab -- "delegates with NS" --> pyite["pyite.lab."]
  pyite -- "served by" --> ns1["ns1.pyite.lab."]
```

```show
title: Iterative resolution and a glue record
text: "The walk for www.pyite.lab in the course's basics-dns lab, one server at a time, as dig +norec printed each answer."
simplifies: "From a throwaway basics-dns run; the stub's question and the resolver's own retries are drawn once each."
scene:
  type: ladder
  parties: [{stub: "client 10.0.0.10"}, {rec: "resolver 10.0.0.53"}, {root: "root 10.0.0.2"}, {tld: "lab. 10.0.0.3"}, {ns1: "ns1 10.0.0.4"}]
  from: "basics-dns throwaway run: dig 9.18.49 +norec to each server; unbound 1.20.0, NSD 4.9.1"
simulate:
  - caption: "The client asks one recursive question, recursion desired (rd): what is www.pyite.lab? Then it waits."
    send: [{from: stub, to: rec, label: "www.pyite.lab? (rd)"}]
  - caption: "The resolver asks the root. The root doesn't know, but points down the tree: lab. is served by ns.tld.lab., and here is its address, 10.0.0.3. That extra address is glue: the name ns.tld.lab. sits inside lab., so without it nobody could look it up."
    send:
      - {from: rec, to: root, label: "www.pyite.lab?"}
      - {from: root, to: rec, label: "ask ns.tld.lab. at 10.0.0.3", at: 0.8, time: "1 ms, 79 bytes", pdu: {proto: DNS referral, Authority: "lab. NS ns.tld.lab.", Additional: "ns.tld.lab. A 10.0.0.3", status: NOERROR, ANSWER: "0"}, tag: [Additional]}
  - caption: "The lab. server points one step further: pyite.lab. is served by ns1.pyite.lab. at 10.0.0.4. Again the server's name is inside the zone it serves, so the referral carries its address as glue."
    send:
      - {from: rec, to: tld, label: "www.pyite.lab?"}
      - {from: tld, to: rec, label: "ask ns1.pyite.lab. at 10.0.0.4", at: 0.8, time: "2 ms, 76 bytes", pdu: {proto: DNS referral, Authority: "pyite.lab. NS ns1.pyite.lab.", Additional: "ns1.pyite.lab. A 10.0.0.4"}, tag: [Additional]}
  - caption: "ns1 owns the zone, so it answers for real (authoritative): 10.0.0.80, keep it for 300 seconds."
    send:
      - {from: rec, to: ns1, label: "www.pyite.lab?"}
      - {from: ns1, to: rec, label: "10.0.0.80, TTL 300 (aa)", at: 0.8}
  - caption: "The resolver caches the answer and hands it to the client with recursion available (ra) and no aa: it didn't make the answer, it fetched it."
    send: [{from: rec, to: stub, label: "10.0.0.80 (ra)"}]
```

```quiz
question: "Why does a referral for pyite.lab. need a glue record when its name server is ns1.pyite.lab.?"
choices:
  - text: "To find ns1's address you would have to ask the pyite.lab. servers, which is ns1 itself; the glue A record breaks that loop"
    correct: true
    why: "The parent hands over ns1's address with the referral, so the resolver can contact ns1 without first resolving a name inside the zone it's trying to reach."
  - text: "Glue makes the answer authoritative"
    why: "Glue is only a helper copy in the Additional section; the authoritative answer comes from ns1."
  - text: "Every referral needs glue"
    why: "Only when the name server's name lies inside the delegated zone. ns1.other.net would be looked up normally."
```

```quiz
question: "Which server sets the aa flag in its answer?"
choices:
  - text: "The authoritative server for the zone, ns1.pyite.lab."
    correct: true
    why: "aa means the answer comes from the zone's owner, not a cache. The recursive resolver passes it on without aa."
  - text: "The recursive resolver"
    why: "It answers from cache or from what it fetched, so it sets ra, not aa."
  - text: "The root server"
    why: "The root only gives a referral for pyite.lab., not an answer."
```

### Three roles: stub, recursive and authoritative

DNS splits resolution across three distinct pieces of software (RFC 9499):

- **Stub resolver:** A resolver that depends on a recursive resolver to do the resolution; operating
  systems include one. It sends a single recursive query (`rd = 1`)
  to the configured resolver and waits for the final answer.
- **Recursive resolver:** Runs on your local network or at your Internet Service Provider (ISP). It
  starts from its built-in **root hints**: the root servers' addresses (on the public Internet,
  `a.root-servers.net` through `m.root-servers.net`). It walks down the tree with **iterative**
  queries: root → TLD → authoritative. Then it caches the result and returns the final answer to
  the stub.
- **Authoritative name server:** Holds the actual **zone file** for a domain and answers with the
  Authoritative Answer (`aa`) flag set.

```play
zoom: next
say: >-
  DNS splits the work across three kinds of software. The stub resolver depends on a recursive resolver: it
  sends it a single recursive query and waits for the final answer. The recursive resolver runs on your
  local network or at your Internet service provider. It starts from its built-in root hints, the root
  servers' addresses, and walks down the tree with iterative queries: root, then top-level domain, then
  authoritative. Then it caches the result and returns the final answer to the stub. The authoritative name
  server holds the actual zone file for a domain, and answers with the Authoritative Answer flag set.
mark:
  - [Stub (client), Recursive resolver, "Authoritative (pyite.lab.)"]
  - [Stub (client), "www.pyite.lab? (rd=1)"]
  - Recursive resolver
  - ["Root (.)", "TLD (lab.)", "Authoritative (pyite.lab.)"]
  - "10.0.0.80 (ra=1, TTL 300)"
  - ["Authoritative (pyite.lab.)", "10.0.0.80 (aa=1, TTL 300)"]
```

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

```play
zoom: same
say: >-
  Watch the course's DNS lab look up www.pyite.lab this way. The stub asks its resolver one question, with
  recursion desired: what is www.pyite.lab? Then it waits. The resolver asks the root. The root doesn't know,
  but refers it down the tree: ask the .lab server, ns.tld.lab., and here is its address, 10.0.0.3. That
  extra address is glue. The .lab server refers it one step further, to ns1.pyite.lab., at 10.0.0.4, again
  with glue. ns1 owns the zone, so it answers for real, with the authoritative flag: 10.0.0.80, keep it for
  300 seconds. The resolver caches the answer, and hands it to the stub with recursion available, but
  without the authoritative flag. It didn't make the answer, it fetched it.
mark: [(none), "www.pyite.lab? (rd=1)", ~, "Root (.)", "Referral: ask tld (NS + glue)", ~, "Referral: ask ns1 (NS + glue)", "10.0.0.80 (aa=1, TTL 300)", "10.0.0.80 (ra=1, TTL 300)", ~]
```

### DNS messages, flags and response codes

DNS normally runs over **UDP port 53** for speed. Sometimes an answer is too large to fit in one UDP
datagram. Then the server sets the **Truncated** flag (`tc`) in the header, and the client retries
over **Transmission Control Protocol (TCP) port 53**. TCP port 53 is also used for zone transfers
between authoritative servers.

```play
zoom: next
say: >-
  DNS normally runs over UDP port 53, for speed. Every message starts with a 12-byte header. The
  Identification is copied from the query to the answer, so the client can match them. QR says whether it's
  a query or a response. Then come four flags that appear in almost every lookup. Authoritative Answer: the
  server owns this zone, it's not a cached copy. Truncated: the answer didn't fit in UDP, so the client
  retries over TCP port 53. Recursion Desired is set by the stub, and Recursion Available by a resolver that
  supports it. The Response Code says how it went. And four counts say how many entries each section holds.
mark:
  - (none)
  - ~
  - [Identification, ID]
  - [Query/Response, QR, a]
  - [Authoritative Answer, AA, b, Truncated, TC, c, Recursion Desired, RD, d, Recursion Available, RA, e]
  - [Authoritative Answer, AA, b]
  - [Truncated, TC, c]
  - [Recursion Desired, RD, d, Recursion Available, RA, e]
  - [Response Code, RCODE]
  - [Question Count, Answer Count, Authority Count, Additional Count, QDCOUNT, ANCOUNT, NSCOUNT, ARCOUNT]
```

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

Every DNS reply contains a 12-byte header and up to four sections:

```play
zoom: next
say: >-
  After the header come up to four sections. The Question says what was asked. The Answer holds the records
  that answer it. Authority holds NS referrals, or Start of Authority records. And Additional holds glue
  records and extension options.
mark: [(none), QUESTION, ANSWER, AUTHORITY, ADDITIONAL]
```

| Section | Holds |
|---|---|
| **`QUESTION`** | what was asked |
| **`ANSWER`** | the records that answer it |
| **`AUTHORITY`** | NS referrals, or Start of Authority (SOA) records |
| **`ADDITIONAL`** | glue records and extension options |

Five header flags and four Response Codes (RCODEs) appear in almost every lookup:

```play
zoom: next
say: >-
  Four response codes come up again and again. NO ERROR means the query succeeded, though it can still
  return no answers, if the name exists but not that record type. NX DOMAIN, a non-existent domain, means the
  name doesn't exist. SERV FAIL, a server failure, means the resolver couldn't reach the authoritative server,
  or validation failed. And REFUSED means the server won't answer queries from this client.
mark: [(none), "NOERROR (0)", "NXDOMAIN (3)", "SERVFAIL (2)", "REFUSED (5)"]
```

| Header flag / code | Meaning |
|---|---|
| `qr` | Query (`0`) or Response (`1`) |
| `aa` | Authoritative Answer — the server owns this zone, not a cached copy |
| `tc` | Truncated — answer did not fit in UDP; retry over TCP |
| `rd` / `ra` | Recursion Desired (set by stub) / Recursion Available (supported by resolver) |
| `NOERROR` (0) | Query succeeded (note: can still return 0 answers if the name exists but not that record type) |
| `NXDOMAIN` (3) | Non-Existent Domain — the queried name does not exist |
| `SERVFAIL` (2) | Server Failure — the resolver could not reach the authoritative server or validation failed (the fold on keeping DNS honest, below, explains validation) |
| `REFUSED` (5) | Policy refusal — the server will not answer queries from this client |

```play
show: next
say: >-
  Here are the truncated flag and NX DOMAIN at work, in the lab. The client asks for big.pyite.lab's TXT records over UDP. The answer
  won't fit in the 1232 bytes the client offered, so the resolver sends back an empty reply with the
  truncated bit set. dig retries the same question over TCP port 53, and gets all 24 records, 2505 bytes.
  Then a typo, wwww.pyite.lab. The resolver answers at once with NX DOMAIN: the name doesn't exist. That is
  an answer, unlike a timeout, and it carries the zone's SOA record as proof.
card: [{still: 0}, 1, ~, 2, 3, ~, ~]
mark: [(none), "UDP: big.pyite.lab TXT?", "too big, truncated (TC)", "24 answers, 2505 bytes", "wwww.pyite.lab?", "NXDOMAIN + SOA", ~]
```

```show
title: Truncated over UDP, retried over TCP, and a name that doesn't exist
text: "A name with 24 long TXT records, too big for one UDP answer, and then a typo, captured on the resolver's link."
simplifies: "From a throwaway basics-dns run: a 24-record TXT name was added to ns1 for it. The TCP handshake and closing ACKs are grouped."
scene:
  type: ladder
  parties: [{client: "client 10.0.0.10"}, {rec: "resolver 10.0.0.53"}]
  from: "basics-dns throwaway run: tcpdump 4.99.4 on the resolver's eth1, dig 9.18.49 on client"
simulate:
  - caption: "The client asks for big.pyite.lab's TXT records over UDP port 53. The answer won't fit in the 1232 bytes the client offered, so the resolver sends an empty reply with the truncated (TC) bit set."
    send:
      - {from: client, to: rec, label: "UDP: big.pyite.lab TXT?", time: "0 ms", pdu: {proto: DNS query over UDP, Size: 54 bytes, "EDNS UDP size": "1232"}}
      - {from: rec, to: client, label: "too big, truncated (TC)", time: "+4.8 ms", at: 0.8, pdu: {proto: DNS reply over UDP, Size: 42 bytes, Answers: "0", TC: "1"}, tag: [TC]}
    mark: {client: {text: "truncated: retry in TCP", tone: warn}}
  - caption: "dig retries the same question over TCP port 53: a handshake, the question, and the answer in three segments, 2505 bytes with all 24 records."
    send:
      - {from: client, to: rec, label: "TCP: handshake + same question", time: "+5.3 ms"}
      - {from: rec, to: client, label: "24 answers, 2505 bytes", time: "+5.5 ms", at: 0.8}
    mark: {client: {text: NOERROR over TCP, tone: ok}}
  - caption: "A typo, wwww.pyite.lab. The resolver answers at once with status NXDOMAIN: the name doesn't exist. That is an answer, unlike a timeout, and it carries the zone's SOA record as proof."
    send:
      - {from: client, to: rec, label: "wwww.pyite.lab?"}
      - {from: rec, to: client, label: "NXDOMAIN + SOA", at: 0.8}
    mark: {client: {text: NXDOMAIN, tone: bad}}
```

```quiz
question: "A lookup returns SERVFAIL. What does that point to?"
choices:
  - text: "The resolver couldn't get an answer, for example it couldn't reach the authoritative server"
    correct: true
    why: "SERVFAIL (2) is the resolver saying it failed, not that the name is missing."
  - text: "The name doesn't exist"
    why: "That's NXDOMAIN (3), a definite answer from the zone."
  - text: "The client is using the wrong resolver address"
    why: "Then no answer would come back at all: a timeout, not SERVFAIL."
```

<details class="deeper"><summary>Going deeper: a DNS message, byte by byte</summary>

A query for `www.pyite.lab` with type `A` is small enough to read by hand. After the 12-byte header,
the Question section holds the name, the type and the class.

Names travel as **labels**, each prefixed by its length, ending with a zero byte for the root. No
dots are sent:

```text
03 77 77 77  05 70 79 69 74 65  03 6c 61 62  00    3 "www", 5 "pyite", 3 "lab", root
00 01  00 01                                       QTYPE 1 = A, QCLASS 1 = IN
```

That's 15 bytes of name and 4 of type and class. The answer repeats the name, but a reply
**compresses** it.

A byte whose top two bits are `11` is a pointer to an earlier position in the
message. The question starts at byte 12 of the message, so `c0 0c` means "the name at offset 12".

An `A` record in the Answer section then takes 16 bytes: `c0 0c`, type `00 01`, class `00 01`, a
4-byte TTL (how long the record may be cached, covered below), length `00 04`, and the 4-byte
address.

Classic DNS over UDP limits a message to 512 bytes (RFC 1035 §4.2.1). Extension Mechanisms for DNS
(`EDNS`, RFC 6891) raise that limit. The client adds a pseudo-record of type `OPT` to the
Additional section, saying how big a UDP reply it can take.

The DNS Flag Day of 2020 settled on
1232 bytes as a safe default, small enough to avoid IP fragmentation on almost any path. Anything
bigger sets `tc` and moves to TCP, which all general-purpose DNS implementations must support (RFC 7766 §3).

</details>

### Resource records and reverse DNS

Every fact in a zone is a **resource record** with five fields: `name`, Time to Live (TTL) in
seconds, `class` (`IN` for Internet), `type` and `value`.

```play
zoom: next
say: >-
  Every fact in a zone is a resource record, with five fields: a name, a time to live in seconds, a class,
  IN for Internet, a type, and a value. The A record maps a name to an IPv4 address, and AAAA, quad A, maps
  it to an IPv6 address. A CNAME makes an alias for a canonical name. MX names a domain's mail server, with a
  preference, and the lower one is tried first. NS names a zone's authoritative name server. SOA, the Start
  of Authority, holds the zone's primary server, admin email, serial, refresh, retry, expire and negative
  TTL. PTR maps an IP
  address back to a name. And TXT holds arbitrary text, like domain verification.
mark: [(none), [A, AAAA], CNAME, MX, NS, SOA, PTR, TXT]
```

| Type | Question it answers | Worked example |
|---|---|---|
| `A` | Name → IPv4 address | `www.example.com. 300 IN A 192.0.2.14` |
| `AAAA` | Name → IPv6 address | `www.example.com. 300 IN AAAA 2001:db8::14` |
| `CNAME` | Alias → canonical name (cannot coexist with other records on the same name, RFC 2181 §10.1) | `blog.example.com. 300 IN CNAME www.example.com.` |
| `MX` | Domain → mail server name + preference (lower tried first) | `example.com. 300 IN MX 10 mail.example.com.` |
| `NS` | Zone → authoritative name server | `example.com. 3600 IN NS ns1.example.com.` |
| `SOA` | Start of Authority: primary server, admin email, serial, refresh, retry, expire, negative TTL | `@ SOA ns1.example.com. admin.example.com. 2 3600 600 86400 300` |
| `PTR` | IP address → name (reverse lookup) | `80.0.0.10.in-addr.arpa. 300 IN PTR www.pyite.lab.` |
| `TXT` | Arbitrary text (RFC 1035 §3.3.14), for example an email Sender Policy Framework policy (RFC 7208 §3) | `example.com. 300 IN TXT "v=spf1 mx -all"` |

**Reverse DNS** maps an IPv4 address back to a name. It reverses the address's four octets and
puts them under the special domain `in-addr.arpa.`. So `10.0.0.80` becomes
`80.0.0.10.in-addr.arpa.`. IPv6 uses reversed hex nibbles under `ip6.arpa.`.

Reversing the octets
puts the most-specific part on the left, just like forward names. So address blocks can be
delegated cleanly down the tree.

```play
show: next
say: >-
  Reverse DNS maps an IPv4 address back to a name. It reverses the address's four octets and puts them
  under the special domain in-addr.arpa. So 10.0.0.80 becomes 80.0.0.10.in-addr.arpa. Reversing puts the
  most specific part on the left, just like forward names, so address blocks can be delegated cleanly down
  the tree. Here's the same server both ways. The forward lookup asks for the A record of www.pyite.lab.
  The answer is 10.0.0.80. The reverse lookup asks for the PTR record of 80.0.0.10.in-addr.arpa. The answer
  is the name, www.pyite.lab. And an alias: blog.pyite.lab is a CNAME. The resolver follows it to the
  canonical name, and returns both records.
card: [{still: 0}, ~, ~, ~, ~, 1, ~, 2, ~, 3, ~]
mark: [(none), ~, ~, ~, [stub, resolver], stub, "www.pyite.lab.", stub, "80.0.0.10.in-addr.arpa.", stub, "blog.pyite.lab."]
```

```show
title: Forward and reverse lookups for the same server
text: A forward A lookup and a reverse PTR lookup for www.pyite.lab and 10.0.0.80.
simplifies: The resolver's walk down the tree is left out; both answers come from the same authoritative data.
stage:
  nodes:
    client: {at: [60, 40], kind: host, label: stub}
    rec: {at: [440, 220], kind: host, label: resolver}
  links: [client-rec]
tables:
  "client: answers":
    columns: [question, type, answer]
    rows: []
simulate:
  - caption: Forward lookup. The A record maps the name to an IPv4 address.
    send:
      - {from: client, to: rec, label: "www.pyite.lab. A?", color: "#e8590c"}
      - {from: rec, to: client, label: "A 10.0.0.80", color: "#c2255c", at: 0.8}
    tables: {"client: answers": {set: [[www.pyite.lab., A, 10.0.0.80]]}}
  - caption: "Reverse lookup. The client reverses the octets of 10.0.0.80 and asks for the PTR record of 80.0.0.10.in-addr.arpa."
    send:
      - {from: client, to: rec, label: "80.0.0.10.in-addr.arpa. PTR?", color: "#e8590c"}
      - {from: rec, to: client, label: "PTR www.pyite.lab.", color: "#c2255c", at: 0.8}
    tables: {"client: answers": {set: [[80.0.0.10.in-addr.arpa., PTR, www.pyite.lab.]]}}
  - caption: An alias. blog.pyite.lab. is a CNAME, so the resolver follows it to the canonical name and returns both records.
    send:
      - {from: client, to: rec, label: "blog.pyite.lab. A?", color: "#e8590c"}
      - {from: rec, to: client, label: "CNAME www… + A 10.0.0.80", color: "#c2255c", at: 0.8}
    tables: {"client: answers": {set: [[blog.pyite.lab., CNAME → A, www.pyite.lab. → 10.0.0.80]]}}
```

```quiz
question: "Which record would let a log tool turn the address 10.0.0.80 into a name?"
choices:
  - text: "A PTR record at 80.0.0.10.in-addr.arpa."
    correct: true
    why: "Reverse lookups ask for PTR records under in-addr.arpa, with the octets reversed."
  - text: "The A record for www.pyite.lab."
    why: "An A record maps name to address; DNS can't search A records backwards."
  - text: "A CNAME"
    why: "A CNAME maps one name to another name, not an address to a name."
```

### Positive and negative caching

Every DNS record carries a **TTL** in seconds: how long others may keep a copy. A recursive
resolver stores the answer in its cache and counts the TTL down toward zero. Any client asking
during that window gets an instant cached reply, without the resolver asking the authoritative
server again.

Resolvers also cache *non-existence*: **negative caching** (RFC 2308 §5). Then repeated typos do
not hammer authoritative servers. The negative cache duration is the smaller of two values: the
zone's SOA `MINIMUM` field and the SOA record's own TTL.

RFC 2308 §5 also says a resolver should limit how long it caches a negative answer, preferably with a tunable limit.

```play
zoom: next
say: >-
  Every DNS record carries a TTL in seconds: how long others may keep a copy. A recursive resolver stores
  the answer in its cache and counts the TTL down toward zero, and any client asking in that window gets an
  instant reply from the cache. Here the client asks the course's resolver twice, 5 seconds apart. The first
  answer comes with the full 300 seconds ns1 gave it. 5 seconds later, the same answer comes from the cache,
  counted down to 295. Resolvers cache non-existence too, called negative caching, so repeated typos don't
  hammer the authoritative servers. For how long? The smaller of the zone's SOA minimum field and the SOA
  record's own TTL, capped by the resolver's configured maximum. Here the SOA's last number, 300, asks for 5
  minutes, but this resolver keeps a no for at most 10 seconds, and counts down from there, to 5.
mark: [(none), ~, [www.pyite.lab, nosuch.pyite.lab], "A 10.0.0.80, TTL 300", "A 10.0.0.80, TTL 295, from the cache", "nosuch.pyite.lab", ~, ~, ["NXDOMAIN, SOA TTL 10", "NXDOMAIN, SOA TTL 5, from the cache"]]
```

The run in the card below, in short:

| Question | First answer | 5 seconds later |
|---|---|---|
| `www.pyite.lab` | A 10.0.0.80, TTL 300 | A 10.0.0.80, TTL 295, from the cache |
| `nosuch.pyite.lab` | NXDOMAIN, SOA TTL 10 | NXDOMAIN, SOA TTL 5, from the cache |

```show
title: Positive and negative caching
text: "The client asks the course's resolver twice, 5 seconds apart: once for a name that exists, once for one that doesn't."
simplifies: "From a throwaway basics-dns run; the resolver's walk to ns1 is not drawn, only what it handed back."
scene:
  - {type: terminal, host: "root@client", prompt: "#", from: "basics-dns throwaway run: dig 9.18.49 on client, unbound 1.20.0"}
  - {type: table, from: "basics-dns throwaway run: the same answers as the resolver's cache"}
tables:
  "resolver: cache":
    columns: [name, answer, TTL left]
    rows: []
simulate:
  - caption: "The first question fills the cache: 10.0.0.80 with the full 300 seconds ns1 gave it. 5 seconds later the same answer comes from the cache, counted down to 295."
    run:
      cmd: dig +noall +answer www.pyite.lab; sleep 5; dig +noall +answer www.pyite.lab
      out: |
        www.pyite.lab.		300	IN	A	10.0.0.80
        www.pyite.lab.		295	IN	A	10.0.0.80
      hl: {"300": info, "295": ok}
    tables: {"resolver: cache": {set: [[www.pyite.lab., A 10.0.0.80, "295 s"]]}}
  - caption: "A name that doesn't exist is cached too. The SOA's last number, 300, asks for 5 minutes, but this resolver keeps a no for at most 10 seconds (cache-max-negative-ttl 10), and counts down from there."
    run:
      cmd: dig nosuch.pyite.lab | grep -E "status|SOA"; sleep 5; dig nosuch.pyite.lab | grep -E "status|SOA"
      out: |
        ;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 26661
        pyite.lab.		10	IN	SOA	ns1.pyite.lab. admin.pyite.lab. 3 3600 600 86400 300
        ;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 32719
        pyite.lab.		5	IN	SOA	ns1.pyite.lab. admin.pyite.lab. 3 3600 600 86400 300
      hl: {NXDOMAIN: bad, "86400 300": info}
    tables: {"resolver: cache": {set: [[nosuch.pyite.lab., NXDOMAIN, "5 s"]]}}
    mark: {"resolver: cache": {nosuch.pyite.lab.: {TTL left: warn}}}
```

```quiz
question: "You move www.pyite.lab to a new address. Its record had a TTL of 86,400 seconds. What do users see?"
choices:
  - text: "Many keep reaching the old address for up to a day, until their resolvers' cached copies expire"
    correct: true
    why: "A resolver may keep an answer for its full TTL. Lowering the TTL a day before a move shortens the wait."
  - text: "Everyone sees the new address at once"
    why: "Only resolvers without a cached copy ask again; the rest answer from cache."
  - text: "Lookups fail with NXDOMAIN until caches clear"
    why: "The name still exists; the cached answer is just old."
```

<details class="deeper"><summary>Going deeper: stub resolver settings, and keeping DNS honest</summary>

On Linux the stub resolver reads `/etc/resolv.conf`. Its defaults decide how long a broken DNS
setup takes to fail:

| Setting | Default | Effect |
|---|---|---|
| `nameserver` | up to 3 | tried in order (glibc); musl, used by Alpine, queries them all at once |
| `options timeout:` | 5 s | how long to wait for each server |
| `options attempts:` | 2 | how many rounds through the list |
| `search` | the local domain, taken from the host name | domains appended to short names |
| `options ndots:` | 1 | names with fewer dots than this try the search list first |

So with one unreachable name server, a glibc lookup waits 5 seconds, tries again, and gives up after
about 10. That's the long pause users describe as "the network is slow", when only DNS is broken.

DNS over UDP has no authentication. An attacker who guesses the 16-bit ID of an outstanding query
can slip in a forged answer and poison a resolver's cache. In 2008 Dan Kaminsky showed how to make
that practical. Resolvers now also pick a random source port for every query (RFC 5452), so a
forger has to guess up to about 32 bits instead of 16 (RFC 5452).

DNS Security Extensions (DNSSEC, RFC 4033–4035) go
further. Zones sign their records, and a validating resolver checks the signatures from the root
down. It answers `SERVFAIL` when they don't verify.

Two newer changes protect privacy rather than integrity:

- DNS over Transport Layer Security (TLS, RFC 7858, port 853) and DNS over HTTP Secure (HTTPS, RFC
  8484) encrypt the stub-to-resolver hop. HTTPS is the encrypted form of the web's Hypertext
  Transfer Protocol (HTTP).
- Query name minimization (RFC 9156) has a recursive resolver send each server only the labels it
  needs. So the root sees "something under `lab.`" rather than the full name.

</details>

## What goes wrong

- **Missing or misconfigured DHCP relay:** Clients on a remote LAN broadcast `DHCPDISCOVER` forever
  and time out without an IP address. The central DHCP server logs nothing, because the broadcasts
  never crossed the router.
- **Rogue DHCP server:** DHCP is unauthenticated, and RFC 2131 §7 warns that unauthorized servers are easy to set up. An unauthorized server on the same LAN can beat
  the real server's `DHCPOFFER` and hand out a bogus gateway or DNS server.
- **Wrong stub resolver address:** Every `dig` or browser lookup times out, even though pinging IP
  addresses works fine.
- **Stale cache:** Moving a server without lowering the TTL ahead of time leaves users hitting the
  old IP until caches expire.
- **Forgotten SOA serial:** Editing a zone without bumping the SOA serial (the zone's version number) stops secondary name servers from pulling the update: they poll the primary's serial and transfer the zone only when it has changed (RFC 1034 §4.3.5).
- **Missing trailing dot in a zone file:** Inside the `pyite.lab.` zone, writing `www.pyite.lab`
  without the final `.` makes it a relative name, which the zone's origin is appended to (RFC 1035 §5.1), giving `www.pyite.lab.pyite.lab.`.

```play
zoom: next
say: >-
  These faults cause most DHCP and DNS trouble. A missing or misconfigured DHCP relay: clients on a
  remote LAN broadcast Discovers forever and time out without an address, and the central server logs
  nothing, because the broadcasts never crossed the router. A rogue DHCP server: DHCP is unauthenticated, so
  an unauthorized server on the same LAN can beat the real server's Offer and hand out a bogus gateway or
  DNS server. A wrong stub resolver address: every lookup times out, even though pinging IP addresses works
  fine. A stale cache: move a server without lowering the TTL ahead of time, and users keep hitting the old
  address until caches expire. A forgotten SOA serial: edit a zone without bumping the serial, the zone's
  version number, and the secondary name servers never pull the update. And a missing trailing dot in a zone
  file: inside the zone for pyite.lab, www.pyite.lab without its final dot silently becomes
  www.pyite.lab.pyite.lab.
mark:
  - (none)
  - Missing DHCP relay
  - Rogue DHCP server
  - Wrong stub resolver address
  - Stale cache
  - Forgotten SOA serial
  - Missing trailing dot
```

| Fault | What you see |
|---|---|
| Missing DHCP relay | Discovers repeat, the server logs nothing |
| Rogue DHCP server | a bogus gateway or DNS server |
| Wrong stub resolver address | lookups time out, ping by IP works |
| Stale cache | users hit the old IP until caches expire |
| Forgotten SOA serial | secondaries don't pull the update |
| Missing trailing dot | `www.pyite.lab.pyite.lab.` |

Here is the rogue DHCP server from that list, step by step:

```play
show: next
say: >-
  Here's the rogue server at work. The client broadcasts a Discover, so both servers hear it. The rogue's
  Offer arrives first, with its own address as router and DNS server. DHCP has no authentication, so the
  client can't tell which offer is genuine, and here it takes the first one. Now the client's traffic for
  other networks goes to the rogue, which can read or redirect it. The switching module shows how DHCP
  snooping stops this.
card: [{still: 0}, 1, 2, ~, 3, ~]
mark: [(none), client, rogue server, "gw: rogue", rogue server, (none)]
```

```show
title: A rogue DHCP server wins the race
text: A device on the LAN runs its own DHCP server and answers faster than the real one.
simplifies: The Request and Ack are left out; the switching module shows how DHCP snooping stops this.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: client}
    sw1: {at: [250, 130], kind: switch}
    real: {at: [460, 40], kind: host, label: real server}
    rogue: {at: [460, 220], kind: host, label: rogue server}
  links: [pc1-sw1, sw1-real, sw1-rogue]
simulate:
  - caption: pc1 broadcasts a DHCPDISCOVER, so both servers hear it.
    send:
      - {path: [pc1, sw1, real], label: DISCOVER, color: "#1c7ed6"}
      - {path: [pc1, sw1, rogue], label: DISCOVER, color: "#1c7ed6"}
  - caption: The rogue's offer arrives first, with its own address as router and DNS server. DHCP has no authentication, so pc1 can't tell which offer is genuine, and here it takes the first one.
    send:
      - {path: [rogue, sw1, pc1], label: "OFFER, gw = rogue", color: "#c92a2a"}
      - {path: [real, sw1, pc1], label: OFFER, color: "#2b8a3e", at: 0.6}
    ports: {pc1:sw1: {text: "gw: rogue", tone: bad}}
  - caption: pc1's traffic for other networks now goes to the rogue, which can read or redirect it.
    send: [{path: [pc1, sw1, rogue], label: "dst: anywhere", color: "#e8590c"}]
```

```quiz
question: "Clients on a LAN behind a router never get an address, and the central DHCP server logs nothing. What's most likely missing?"
choices:
  - text: "The DHCP relay on that LAN's router interface"
    correct: true
    why: "Without a relay the Discover broadcast stops at the router, so the server never hears it and has nothing to log."
  - text: "A DNS server option"
    why: "A missing option would still give clients an address; here they get nothing."
  - text: "A reservation for each client"
    why: "Reservations only fix which address a known MAC gets; ordinary clients use the pool."
```

### Telling the faults apart

Each fault in that list leaves a different trace, and the trace is what tells you which one you
have. The quickest split is by the first step that fails:

- no address at all is a DHCP problem;
- an address but no names is a DNS problem;
- names that resolve to the wrong place are a records or caching problem.

```play
zoom: next
say: >-
  Each fault leaves a different trace, and the trace is what tells you which one you have. The quickest
  split is by the first step that fails. No address at all is a DHCP problem. An address but no names is a
  DNS problem. And names that resolve to the wrong place are a records or caching problem.
mark: [(none), "What fails first?", [no address at all, a DHCP problem], [an address but no names, a DNS problem], [names that resolve to the wrong place, a records or caching problem]]
```

```mermaid
flowchart LR
  q["What fails first?"] --> a["no address at all"] --> A["a DHCP problem"]
  q --> b["an address but no names"] --> B["a DNS problem"]
  q --> c["names that resolve to the wrong place"] --> C["a records or caching problem"]
```

```play
zoom: next
say: >-
  Then collect the first evidence for the symptom you see. No address, and the client keeps retrying:
  capture on the client's LAN, and read the server's log. If only Discovers repeat and the server logged
  nothing, the broadcast never reached a server: there's no relay. An address, but a strange gateway or name
  server: read the client's lease, starting with Option 54, the server identifier. If it isn't your server,
  another DHCP server answered first. Ping by address works, but every name lookup times out: check the
  stub resolver's configured server, then query it directly. No answer from that address at all means a
  wrong or unreachable resolver. Names resolve, but to an old address: compare the answer's remaining TTL
  with the same query to the authoritative server. If the authoritative server already has the new address,
  a cache still holds the old one until its TTL runs out. And a new name exists on one name server but not
  another: compare the SOA serial on each. If the serials differ, the secondary hasn't transferred the zone,
  often because the serial wasn't increased. The common thread: ask the system that should know, rather
  than the one that shows the symptom.
mark:
  - (none)
  - ["no address, the client keeps retrying", "a capture on the client's LAN, and the server's log"]
  - "only DHCPDISCOVER repeating, nothing in the server log: the broadcast never reached a server (no relay); DHCPOFFER arriving: the client or the later steps are the problem"
  - ["an address, but a strange gateway or name server", "the client's lease: Option 54 (server identifier), Option 3 (router), Option 6 (name servers)"]
  - "a server identifier that isn't your server: another DHCP server answered first"
  - ["ping by address works, every name lookup times out", "the stub resolver's configured server, then a query straight to it"]
  - "no answer from that address at all: wrong or unreachable resolver"
  - ["names resolve, but to an old address", "the answer's remaining TTL, and the same query to the authoritative server"]
  - "the authoritative server already has the new address: a cache still holds the old one until its TTL runs out"
  - [a new name exists on one name server but not another, the SOA serial on each server]
  - "the serials differ: the secondary hasn't transferred the zone, often because the serial wasn't increased"
  - (none)
```

| Symptom | First evidence to collect | What it shows for each cause |
|---|---|---|
| no address, the client keeps retrying | a capture on the client's LAN, and the server's log | only `DHCPDISCOVER` repeating, nothing in the server log: the broadcast never reached a server (no relay); `DHCPOFFER` arriving: the client or the later steps are the problem |
| an address, but a strange gateway or name server | the client's lease: Option 54 (server identifier), Option 3 (router), Option 6 (name servers) | a server identifier that isn't your server: another DHCP server answered first |
| ping by address works, every name lookup times out | the stub resolver's configured server, then a query straight to it | no answer from that address at all: wrong or unreachable resolver |
| names resolve, but to an old address | the answer's remaining TTL, and the same query to the authoritative server | the authoritative server already has the new address: a cache still holds the old one until its TTL runs out |
| a new name exists on one name server but not another | the SOA serial on each server | the serials differ: the secondary hasn't transferred the zone, often because the serial wasn't increased |

The common thread: ask the system that should know (the server's log, the authoritative server,
each name server's serial) rather than the one that shows the symptom.

## Seen in a running lab

In `basics-dhcp`, pc3 sits on the same LAN as the DHCP server, so its exchange needs no relay. The
server, dnsmasq, logs each of the four DORA messages:

```play
zoom: next
say: >-
  In the course's DHCP lab, pc3 sits on the same LAN as the DHCP server, so its exchange needs no relay. On
  pc3, udhcpc broadcasts its Discover twice here, because it was told to wait only two seconds per try. Then
  it broadcasts a select for 192.168.20.138, which is what udhcpc calls its Request, and it gets a lease
  from 192.168.20.5, for 600 seconds. The server, dnsmasq, logs all four DORA messages, each with pc3's MAC
  address. From the Offer on, they also carry the address on offer, 192.168.20.138. The options under the
  Offer are the lease's contents. Option 54 names the server, and Option 51 gives a 10-minute lease. T1,
  renew at half the lease, is 5 minutes, and T2, rebind at 87.5 percent, is 8 minutes 45. And Option 3 gives
  the router, 192.168.20.1.
mark:
  - (none)
  - broadcasting discover
  - ["broadcasting select for 192.168.20.138, server 192.168.20.5", "lease of 192.168.20.138 obtained from 192.168.20.5, lease time 600"]
  - ["DHCPDISCOVER(eth1)", "DHCPOFFER(eth1)", "DHCPREQUEST(eth1)", "DHCPACK(eth1)"]
  - "192.168.20.138 aa:c1:ab:7a:69:df"
  - [server-identifier, lease-time, "58 T1", "59 T2", "3 router"]
  - [server-identifier, lease-time]
  - ["58 T1", "59 T2"]
  - "3 router"
```

```text
pc3# udhcpc -i eth1 -n -q -t 3 -T 2
udhcpc: started, v1.36.1
udhcpc: broadcasting discover
udhcpc: broadcasting discover
udhcpc: broadcasting select for 192.168.20.138, server 192.168.20.5
udhcpc: lease of 192.168.20.138 obtained from 192.168.20.5, lease time 600
dhcp# tail -n 30 /var/log/dnsmasq.log
... DHCPDISCOVER(eth1) aa:c1:ab:7a:69:df
... DHCPOFFER(eth1) 192.168.20.138 aa:c1:ab:7a:69:df
...
... sent size:  4 option: 54 server-identifier  192.168.20.5
... sent size:  4 option: 51 lease-time  10m
... sent size:  4 option: 58 T1  5m
... sent size:  4 option: 59 T2  8m45s
... sent size:  4 option:  3 router  192.168.20.1
...
... DHCPREQUEST(eth1) 192.168.20.138 aa:c1:ab:7a:69:df
... DHCPACK(eth1) 192.168.20.138 aa:c1:ab:7a:69:df
```

The four DORA messages are the four capitalized lines in the server's log, each with pc3's MAC
(`aa:c1:ab:7a:69:df`). From the Offer on, they also carry the address on offer, `192.168.20.138`.

- udhcpc calls its Request a "select" and broadcasts it, as the protocol requires.
- Here it broadcast the Discover twice before the Offer came back. BusyBox documents the option `-T 2` as a time limit
  in seconds ([BusyBox applet documentation](https://busybox.net/downloads/BusyBox.html)).
- The options under the Offer are the lease's contents. Option 54 names the server and Option 51
  gives a 10-minute lease. T1 (renew at half the lease) and T2 (rebind at 87.5 %) follow from it.

The trimmed `...` at the start of each log line is the date and `dnsmasq-dhcp[57]: 1364762422`.
Those are the process ID and the DHCP transaction ID, which dnsmasq prints first when it logs the options
([dnsmasq source, log_packet in rfc2131.c](https://github.com/imp/dnsmasq/blob/master/src/rfc2131.c); a mirror of the official repository).

In `basics-dns`, `dig +trace` from the client starts at the root server. It performs the iterative
walk from the root (`10.0.0.2`) through the `.lab` server (`10.0.0.3`) to the authoritative server
(`10.0.0.4`). That is exactly what the resolver does on the client's behalf.

The output below was captured after the lab's Task 1, which points the client's stub resolver at
the lab's resolver. dig needs that to look up the root server's own name, `a.root.lab`:

```play
zoom: next
say: >-
  In the course's DNS lab, dig with the trace option starts at the root server, and does the same iterative
  walk that the resolver does on the client's behalf. Each block is one step, and its Received line names
  the server that answered. The first block lists the root servers. The root, 10.0.0.2, answers the real
  question with a referral, an NS record for the .lab zone. The .lab server, 10.0.0.3, refers on to
  ns1.pyite.lab. Only ns1, at 10.0.0.4, returns the A record: www.pyite.lab is 10.0.0.80. The number after
  each name is its TTL in seconds: the delegations may be cached for an hour, 3600, and the web server's
  address for five minutes, 300.
mark:
  - "dig +trace +nodnssec www.pyite.lab @10.0.0.2"
  - Received
  - "a.root.lab."
  - ["ns.tld.lab.", "from 10.0.0.2#53(a.root.lab)"]
  - ["3600\tIN\tNS\tns1.pyite.lab.", "from 10.0.0.3#53(ns.tld.lab)"]
  - ["10.0.0.80", "from 10.0.0.4#53(ns1.pyite.lab)"]
  - ["3600", "300"]
```

```text
client# dig +trace +nodnssec www.pyite.lab @10.0.0.2
.			3600	IN	NS	a.root.lab.
;; Received 67 bytes from 10.0.0.2#53(10.0.0.2) in 1 ms

lab.			3600	IN	NS	ns.tld.lab.
;; Received 79 bytes from 10.0.0.2#53(a.root.lab) in 1 ms

pyite.lab.		3600	IN	NS	ns1.pyite.lab.
;; Received 76 bytes from 10.0.0.3#53(ns.tld.lab) in 0 ms

www.pyite.lab.		300	IN	A	10.0.0.80
pyite.lab.		300	IN	NS	ns1.pyite.lab.
;; Received 92 bytes from 10.0.0.4#53(ns1.pyite.lab) in 0 ms
```

Each block is one step, and its `Received ... from` line names the server that answered:

1. The first block lists the root servers.
2. The root (`10.0.0.2`) answers the real question with a referral, an `NS` record for `lab.`.
3. The `.lab` server (`10.0.0.3`) refers on to `ns1.pyite.lab.`.
4. Only `ns1` (`10.0.0.4`) returns the `A` record.

The number after each name is its TTL in seconds. The delegations may be cached for an hour
(3600), the web server's address for five minutes (300).

## Summary

- DHCP lends a host an address, mask, gateway and name server for a limited time. Four messages do
  it: Discover, Offer, Request and Acknowledge.
- The client broadcasts its Request, naming the server it chose, so that every other server that
  made an offer hears the decision.
- A client asks its own server to renew at T1, half the lease by default, and any server at T2, 87.5
  percent. It keeps its address until the lease ends.
- Routers don't forward broadcasts, so a relay agent passes requests on as unicast. The address it
  writes into the giaddr field tells the server which pool to use and where to reply.
- DNS is a tree of zones. Each parent delegates a branch to the child's name servers, and adds a glue
  record when a server's name lies inside that branch.
- A stub resolver asks one question. A recursive resolver walks from the root to the authoritative
  server, caches the result and returns it.
- A cached record lives for its TTL, so users may see an old address until it runs out. Answers that
  a name does not exist are cached too.
- Look for the first step that fails. No address is a DHCP problem, an address without names is a DNS
  problem, and a name that leads to the wrong place is a records or caching problem.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Lease | The loan of an address to a host for a limited time | Dynamic Host Configuration Protocol (DHCP) |
| DORA | Discover, Offer, Request, Acknowledge: the four messages that grant a lease | The four-step exchange: DORA |
| DHCP option | A type, a length and a value that carry one setting, such as the mask or the router | Inside a DHCP message |
| T1 and T2 | The renewal timers: ask the same server at T1, then any server at T2 | The DHCP lease state machine |
| DHCP relay agent | A function on the router that forwards clients' broadcasts to a DHCP server on another LAN as unicast | Crossing routers: the DHCP relay agent |
| DHCP reservation | A mapping from a device's MAC address to a fixed IP address | Crossing routers: the DHCP relay agent |
| Zone | The part of the DNS tree that one set of servers is responsible for | Hierarchy, delegation and glue records |
| Glue record | The address of a child's name server, supplied by the parent because the server's name is inside the delegated branch | Hierarchy, delegation and glue records |
| Recursive resolver | The server that walks down the tree for a client, caches the result and returns the final answer | Three roles: stub, recursive and authoritative |
| Authoritative name server | The server that holds a domain's zone file | Three roles: stub, recursive and authoritative |
| PTR record | The record that maps an IP address back to a name | Resource records and reverse DNS |
| TTL (Time to Live) | How many seconds others may keep a copy of a record | Positive and negative caching |

## Check your understanding

1. Why does a DHCP client broadcast its `DHCPREQUEST` even after receiving a `DHCPOFFER` that tells
   it the server's IP address?

   <details class="deeper"><summary>Answer</summary>

   More than one DHCP server may have sent an offer. The broadcast `DHCPREQUEST` carries the chosen
   server's Option 54 Server Identifier. Every unchosen server hears that its offer was declined, so
   it can return that address to its pool immediately.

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
   that the name does not exist. A timeout means the client never received any reply at all. That
   points to a wrong resolver IP, a routing failure, or a dead or blocked DNS server.

   </details>

4. Why are the octets reversed in `80.0.0.10.in-addr.arpa.`?

   <details class="deeper"><summary>Answer</summary>

   DNS reads from most specific on the left to least specific (the root) on the right. Reversing the
   octets places the network prefix closer to the root. Then `10.in-addr.arpa.` can delegate
   `0.0.10.in-addr.arpa.` to the organization that owns `10.0.0.0/24`.

   </details>

## Where you'll see this

- `basics-dhcp`: capture DORA live, read DHCP options and timers, configure an SR Linux DHCP relay
  with `giaddr`, create a MAC reservation and test a rogue DHCP server.
- `basics-dns`: fix a broken stub resolver, walk a live delegation chain from root to authoritative,
  add `CNAME`, `MX`, `A` and `PTR` records, and watch resolver caching and `aa`/`ra` flags.
- `basics-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html): DHCP; §2.2 server address check, §4.1 retransmission and reply addressing, §4.4 client states, §4.4.5 T1 and T2
- [RFC 2132](https://www.rfc-editor.org/rfc/rfc2132.html): DHCP options and the magic cookie
- [RFC 951](https://www.rfc-editor.org/rfc/rfc951.html) and [RFC 1542](https://www.rfc-editor.org/rfc/rfc1542.html): BOOTP, ports 67/68 and relay agents
- Bill Croft and John Gilmore, ["Bootstrap Protocol (BOOTP)"](https://www.rfc-editor.org/rfc/rfc951.html), RFC 951, September 1985: authors and date, the diskless client discovering its IP address, server address and boot file, boot code in PROM, broadcast to 255.255.255.255, the hardware-to-IP database lookup that discards unmatched requests, and RARP needing kernel changes (sections 2, 3, 6, 7.3; DHCP fold).
- Ralph Droms, ["Dynamic Host Configuration Protocol"](https://www.rfc-editor.org/rfc/rfc1541.html), RFC 1541, October 1993: DHCP based on BOOTP, adding automatic allocation of reusable network addresses (abstract; DHCP fold).
- Ralph Droms, ["Dynamic Host Configuration Protocol"](https://www.rfc-editor.org/rfc/rfc2131.html), RFC 2131, March 1997: obsoletes RFC 1541, BOOTP-based message format, addresses for a limited time and their reuse, no manual configuration (section 1 and 1.6; DHCP fold).
- [RFC 3046](https://www.rfc-editor.org/rfc/rfc3046.html): Relay Agent Information, Option 82
- [RFC 3442](https://www.rfc-editor.org/rfc/rfc3442.html): Classless Static Routes, Option 121
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html) and [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html): DNS concepts, message format, name compression, the 512-byte UDP limit
- [RFC 919 §7](https://www.rfc-editor.org/rfc/rfc919.html#section-7): the limited broadcast address is never forwarded; [RFC 1542 §4.1.1](https://www.rfc-editor.org/rfc/rfc1542.html#section-4.1.1): relay agent behavior, giaddr, hops limit, configurable destination; [RFC 2131 §3.1, §4.4.1, §7](https://www.rfc-editor.org/rfc/rfc2131.html#section-3.1): the Request that implicitly declines other offers, offer selection, security considerations; [RFC 3046 §2.1, §3.1, §3.2](https://www.rfc-editor.org/rfc/rfc3046.html#section-2.1): Option 82 sub-options and relay behavior.
- [RFC 1035 §2.3.4, §3.3.14, §5.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-2.3.4): label and name limits, TXT, relative names in zone files; [RFC 1034 §4.3.5](https://www.rfc-editor.org/rfc/rfc1034.html#section-4.3.5): secondary servers polling the SOA serial; [RFC 7208](https://www.rfc-editor.org/rfc/rfc7208.html): Sender Policy Framework in a TXT record; [RFC 4035 §5.5](https://www.rfc-editor.org/rfc/rfc4035.html#section-5.5): SERVFAIL for validation failures.
- [BusyBox applet documentation](https://busybox.net/downloads/BusyBox.html): the udhcpc -T option; [dnsmasq manual](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): the address-in-use ping check (--no-ping) and the relay option; [dnsmasq source, rfc2131.c](https://github.com/imp/dnsmasq/blob/master/src/rfc2131.c): the logged transaction ID; [root-servers.org](https://root-servers.org/): the 13 root server identities A to M.
- [RFC 2181 §10.1](https://www.rfc-editor.org/rfc/rfc2181.html#section-10.1): CNAME rules
- [RFC 2308 §5](https://www.rfc-editor.org/rfc/rfc2308.html#section-5): negative caching and the SOA minimum
- [RFC 6891](https://www.rfc-editor.org/rfc/rfc6891.html): EDNS(0) and the `OPT` record
- [RFC 7766](https://www.rfc-editor.org/rfc/rfc7766.html): DNS over TCP
- [RFC 9499](https://www.rfc-editor.org/rfc/rfc9499.html): DNS terminology (stub, recursive, authoritative)
- [RFC 5452](https://www.rfc-editor.org/rfc/rfc5452.html): resolver defenses against forged answers
- [CERT/CC VU#800113, Multiple DNS implementations vulnerable to cache poisoning (2008)](https://www.kb.cert.org/vuls/id/800113): the Kaminsky attack and source-port randomization (stub resolver fold)
- [RFC 4033](https://www.rfc-editor.org/rfc/rfc4033.html): DNSSEC introduction
- [RFC 7858](https://www.rfc-editor.org/rfc/rfc7858.html), [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484.html), [RFC 9156](https://www.rfc-editor.org/rfc/rfc9156.html): DNS over TLS, DNS over HTTPS, query name minimization
- [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): stub resolver settings and defaults
- [musl, Functional differences from glibc](https://wiki.musl-libc.org/functional-differences-from-glibc.html): musl queries all name servers in parallel (stub resolver fold)
- [DNS Flag Day 2020](https://www.dnsflagday.net/2020/): 1232-byte EDNS buffer size to avoid fragmentation (DNS message fold)
- [Cisco, DHCP Snooping Interactions with giaddr (Catalyst 9000)](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9600-series-switches/225929-dhcp-snooping-interactions-with-giaddr.html): snooping inserts Option 82 by default; an upstream switch drops Option 82 with `giaddr` 0.0.0.0 (Option 82 fold)
- [RFC 2132 §9.6](https://www.rfc-editor.org/rfc/rfc2132.html#section-9.6): Option 53 message type values (options fold)
- P. Mockapetris, ["Domain Names - Concepts and Facilities"](https://www.rfc-editor.org/rfc/rfc1034.html), RFC 1034, November 1987: §2.1, the history of domain names (the single hosts file, the square-law bandwidth, hierarchical proposals, RFC 882 and RFC 883); §2.2, the design goals (Introduction, DNS fold)
