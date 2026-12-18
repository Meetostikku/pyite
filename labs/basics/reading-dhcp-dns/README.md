# DHCP and DNS: how hosts bootstrap and find names

Before a laptop can open a single web page, two services have to work behind the scenes:

1. The **Dynamic Host Configuration Protocol (DHCP)** hands the host its settings: its Internet
   Protocol (IP) address, subnet mask, default gateway and name server address.
2. The **Domain Name System (DNS)** turns human-readable names like `www.pyite.lab` into IP
   addresses that packets can carry.

This lesson explains both protocols end to end: their messages, headers, state machines,
hierarchies and common failure modes.

## Dynamic Host Configuration Protocol (DHCP)

Typing an IP address, subnet mask, default gateway and DNS server by hand on every laptop, phone
and printer does not scale. And a single typo creates a duplicate IP or a broken mask. DHCP
automates all four settings. It is defined in Request for Comments (RFC) 2131, one of the numbered
documents that define Internet protocols. DHCP lends each host an address for a limited time,
called a **lease**, so addresses return to the pool when devices leave.

DHCP evolved from the 1985 Bootstrap Protocol (BOOTP, RFC 951). It inherited BOOTP's User Datagram
Protocol (UDP) ports: **UDP port 67** for servers and relays, and **UDP port 68** for clients.

### The four-step exchange: DORA

A newly connected client has no IP address and does not know where any DHCP server lives. Its only
identity is its 48-bit Media Access Control (MAC) address, the hardware address of its network
interface. So it shouts to the entire local area network (LAN), using:

- source IP `0.0.0.0` (it has no address yet);
- destination IP `255.255.255.255` and destination MAC `ff:ff:ff:ff:ff:ff` (everyone on this LAN).

The four-message conversation is remembered as **Discover, Offer, Request, Acknowledge (DORA)**:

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
3. **DHCPREQUEST (client → broadcast):** The client chooses one offer (usually the first it hears).
   It **broadcasts** its choice, naming the winning server in Option 54 (Server Identifier).
   Broadcasting lets any *other* server that made an offer immediately reclaim its unchosen address.
4. **`DHCPACK` (server → client):** The chosen server commits the lease and confirms all parameters.
   If the address is no longer valid, the server sends **`DHCPNAK`** instead, forcing the client back
   to `DISCOVER`.

Three additional message types handle edge cases:

| Message | When |
|---|---|
| **DHCPDECLINE** | The client ran an Address Resolution Protocol (ARP) probe and found the offered IP already in use. |
| **DHCPRELEASE** | The client voluntarily gives the address back before shutdown. |
| **DHCPINFORM** | A host with a static IP asks only for options, like DNS servers. |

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
  - caption: Both servers set aside an address and send a DHCPOFFER with the same xid. A's arrives first.
    send:
      - {path: [dhcpA, sw1, pc1], label: OFFER .20.140, color: "#2b8a3e"}
      - {path: [dhcpB, sw1, pc1], label: OFFER .20.200, color: "#2b8a3e", at: 0.4}
    tables: {"the offers": {set: [[A, 192.168.20.140, held], [B, 192.168.20.200, held]]}}
  - caption: pc1 picks A's offer and broadcasts a DHCPREQUEST naming server A in option 54. B hears it too, sees it lost, and puts .200 back in its pool.
    send:
      - {path: [pc1, sw1, dhcpA], label: "REQUEST (server A)", color: "#1c7ed6"}
      - {path: [pc1, sw1, dhcpB], label: "REQUEST (server A)", color: "#1c7ed6"}
    tables: {"the offers": {set: [[B, 192.168.20.200, back in pool]]}}
  - caption: A commits the lease with a DHCPACK. pc1 configures the address, mask, router and DNS server.
    send: [{path: [dhcpA, sw1, pc1], label: ACK, color: "#2b8a3e"}]
    tables: {"the offers": {set: [[A, 192.168.20.140, leased]]}}
    ports: {pc1:sw1: {text: .20.140, tone: ok}}
```

```quiz
question: "The DHCPOFFER told pc1 server A's address. Why is the DHCPREQUEST still broadcast?"
choices:
  - text: "So every server that made an offer hears which one won, and the losers can free their addresses at once"
    correct: true
    why: "Option 54 names the chosen server. A unicast to A alone would leave B holding .200 for nothing."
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

| Field | Size | Purpose |
|---|---|---|
| `op` | 1 byte | `1` = BOOTREQUEST (client → server), `2` = BOOTREPLY (server → client) |
| `hops` | 1 byte | Starts at `0`; incremented by each relay agent to prevent relay loops |
| `xid` | 4 bytes | Random Transaction ID chosen by the client to match replies to its request |
| `flags` | 2 bytes | Highest bit (`0x8000`) is the Broadcast flag. It asks the server to broadcast replies, for a client that cannot receive unicast before having an IP |
| `ciaddr` | 4 bytes | Client IP address (filled in only when the client already holds a lease and is renewing) |
| `yiaddr` | 4 bytes | "Your" IP address — the address the server is offering or assigning |
| `giaddr` | 4 bytes | Gateway (relay) IP address — `0.0.0.0` on a local LAN, or filled in by a DHCP relay |
| `chaddr` | 16 bytes | Client Hardware Address (first 6 bytes hold the Ethernet MAC) |
| Options | Variable | Option `53` = DHCP Message Type; `1` = Subnet Mask; `3` = Router; `6` = DNS Server; `51` = Lease Time; `54` = Server ID; `55` = Parameter Request List; `58` = T1; `59` = T2 |

<details class="deeper"><summary>Going deeper: options on the wire, and who sends to whom</summary>

Every option after the magic cookie is coded the same way: one byte of option code, one byte of
length, then that many bytes of value. Two codes have no length byte at all: `0` is padding and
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

Take a 10-minute (600-second) lease:

| Time | Timer | What the client does |
|---|---|---|
| **5:00** | T1 | Sends a quiet **unicast** `DHCPREQUEST` directly to the original server to extend the lease. |
| **8:45** | T2 | The original server was unreachable. The client enters `REBINDING` and **broadcasts** `DHCPREQUEST` to any server that can extend it. |
| **10:00** | lease ends | Still no answer: the client must drop the IP and return to `INIT`. |

```show
title: Renewing a 10-minute lease when the server goes away
text: pc1 holds 192.168.20.140 for 600 seconds. Server A goes offline halfway through.
simplifies: The timeline is squeezed into steps; server B here can extend leases A handed out (for example, two servers sharing one pool).
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: client}
    sw1: {at: [250, 130], kind: switch}
    dhcpA: {at: [460, 40], kind: host, label: server A}
    dhcpB: {at: [460, 220], kind: host, label: server B}
  links: [pc1-sw1, sw1-dhcpA, sw1-dhcpB]
tables:
  "pc1: lease":
    columns: [time, state, action]
    rows: [["0:00", BOUND, lease 600 s from A]]
simulate:
  - caption: "At T1 (5:00, half the lease) pc1 enters RENEWING and sends a quiet unicast DHCPREQUEST straight to server A. A is offline, so no answer."
    links: {sw1:dhcpA: down}
    send: [{path: [pc1, sw1, dhcpA], label: REQUEST (unicast), color: "#1c7ed6", drop: server down}]
    tables: {"pc1: lease": {set: [["5:00", RENEWING, unicast to A]]}}
  - caption: "At T2 (8:45, 87.5%) pc1 enters REBINDING and broadcasts its DHCPREQUEST to any server that can extend the lease."
    send:
      - {path: [pc1, sw1, dhcpB], label: REQUEST (broadcast), color: "#1c7ed6"}
    tables: {"pc1: lease": {set: [["8:45", REBINDING, broadcast]]}}
  - caption: Server B answers with a DHCPACK. pc1 is BOUND again and keeps its address; had nobody answered by 10:00, it would have had to drop the address and start over.
    send: [{path: [dhcpB, sw1, pc1], label: ACK, color: "#2b8a3e"}]
    tables: {"pc1: lease": {set: [["8:46", BOUND, extended by B]]}}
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
- **Lost messages.** The first retransmission comes after about 4 seconds, then 8, 16, 32 and 64,
  each randomised by ±1 second (§4.1).
- **Renewing and rebinding.** After T1 the client retries at half the time left until T2. After T2
  it retries at half the time left on the lease. Either way, never more often than every 60
  seconds (§4.4.5).

The diagram above leaves out one path. A client may remember its last address, after a reboot or
when a cable is plugged back in. It then starts in **`INIT-REBOOT`** and skips `DHCPDISCOVER` and
`DHCPOFFER`. It broadcasts a `DHCPREQUEST` naming that address in Option 50, with `ciaddr` left as
`0.0.0.0`. A server that knows the address is wrong for this network answers `DHCPNAK`, and the
client starts again from `INIT`. That's why a laptop moved to another LAN sometimes pauses before
it gets a new address.

A server checks too. Before offering an address that might be in use, it should probe it, for
example with an Internet Control Message Protocol (ICMP) echo request (§2.2). Then, after the
`DHCPACK`, the client runs its own ARP Probe and sends `DHCPDECLINE` if anything answers.

</details>

### Crossing routers: the DHCP relay agent

Routers do not forward Layer 2 broadcasts or limited IP broadcasts (`255.255.255.255`). Without
help, you would need a separate DHCP server on every single LAN. A **DHCP relay agent** running on
the router bridges that gap (RFC 1542, RFC 2131 §4.1):

1. The client broadcasts `DHCPDISCOVER` on LAN A (`192.168.10.0/24`).
2. The router hears it on its LAN A interface (`192.168.10.1`). It increments `hops` and writes
   `192.168.10.1` into the **`giaddr`** field. Then it forwards the message as a **unicast** UDP
   packet (port 67 → port 67) to the central DHCP server on LAN B (`192.168.20.5`).
3. The server reads `giaddr` (`192.168.10.1`). That tells it two things at once:
   - **which address pool** to allocate from (LAN A's pool, with LAN A's gateway option);
   - **where to send the unicast reply**.
4. The router receives the `DHCPOFFER` on UDP 67 and delivers it to the client on LAN A.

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

- Circuit ID (sub-option 1), often the switch and port the request came in on;
- Remote ID (sub-option 2), often the relay's own identity.

The server echoes Option 82 back in its reply. The relay removes it before passing the reply to the
client, so clients never see it. Servers use it to pick an address per port or per subscriber. That
is how many broadband networks tie one address to one customer line.

Switches that inspect DHCP traffic as a security feature (DHCP snooping) often add Option 82
themselves. On Cisco Catalyst switches that is the default. A Cisco router or switch further up then
drops the request, because Option 82 with an empty `giaddr` looks like a spoofing attempt. It is a
classic cause of "DHCP stopped after we turned on the switch feature".

</details>

## Domain Name System (DNS)

IP addresses are built for routers, not people. **DNS** (RFC 1034, RFC 1035) is like a phone book
for the Internet, except that no one holds the whole book. It is a globally distributed,
hierarchical database. It maps names to IP addresses, mail servers, aliases and reverse pointers.

### Hierarchy, delegation and glue records

DNS is an upside-down tree:

- Every complete name, a **Fully Qualified Domain Name (FQDN)**, ends with a trailing dot. That dot
  represents the **root** (`.`).
- Below the root sit **Top-Level Domains (TLDs)** like `.com`, `.org` or `.lab`.
- Below those sit individual domains like `pyite.lab.`.

Each part between dots is a **label**. A label is up to 63 characters, and a whole name up to 253.

No single server holds the whole tree. Instead, a parent zone **delegates** a branch to child name
servers, using **Name Server (`NS`)** records. (A **zone** is the part of the tree one set of
servers is responsible for.) Sometimes the child's name server lives *inside* the branch being
delegated: for example, `pyite.lab.` is served by `ns1.pyite.lab.`. To find ns1 you would have to
ask ns1, a chicken-and-egg loop. So the parent must also supply a **glue record**: an `A` (or
`AAAA`) record for `ns1.pyite.lab.` in the Additional section of its answer.

```show
title: Iterative resolution and a glue record
text: The recursive resolver starts empty and walks the tree for www.pyite.lab.
simplifies: The root and .lab servers are one box each, and every answer is drawn as one message. Real lookups take milliseconds.
stage:
  nodes:
    stub: {at: [40, 130], kind: host, label: stub (client)}
    rec: {at: [240, 130], kind: host, label: recursive resolver}
    root: {at: [460, 30], kind: host, label: "root (.)"}
    tld: {at: [460, 130], kind: host, label: "lab."}
    ns1: {at: [460, 230], kind: host, label: ns1.pyite.lab.}
  links: [stub-rec, rec-root, rec-tld, rec-ns1]
tables:
  "recursive resolver: what it knows":
    columns: [name, record]
    rows: [[root servers, root hints]]
simulate:
  - caption: "The stub asks one recursive question (rd=1): www.pyite.lab? Then it waits."
    send: [{from: stub, to: rec, label: "www.pyite.lab? rd=1", color: "#e8590c"}]
  - caption: The resolver asks a root server. The root doesn't know the answer, but returns a referral to the lab. servers, with their addresses as glue.
    send:
      - {from: rec, to: root, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: root, to: rec, label: "referral: NS for lab.", color: "#c2255c", at: 0.8}
    tables: {"recursive resolver: what it knows": {set: [[lab., NS + glue A]]}}
  - caption: The lab. server refers it on to ns1.pyite.lab. Because ns1 is inside the zone it serves, the referral must carry ns1's A record as glue, or the resolver could never find it.
    send:
      - {from: rec, to: tld, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: tld, to: rec, label: "NS ns1 + glue A", color: "#c2255c", at: 0.8}
    tables: {"recursive resolver: what it knows": {set: [[pyite.lab., "NS ns1.pyite.lab. + glue A"]]}}
  - caption: ns1 is authoritative. It answers with aa=1 and a TTL of 300 seconds.
    send:
      - {from: rec, to: ns1, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: ns1, to: rec, label: "A 10.0.0.80 aa=1", color: "#c2255c", at: 0.8}
    tables: {"recursive resolver: what it knows": {set: [[www.pyite.lab., "A 10.0.0.80, TTL 300"]]}}
  - caption: The resolver caches the answer and returns it to the stub with ra=1 (recursion available) and no aa flag, because it isn't the owner.
    send: [{from: rec, to: stub, label: "10.0.0.80 ra=1", color: "#c2255c"}]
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

- **Stub resolver:** Built into every operating system. It sends a single recursive query (`rd = 1`)
  to the configured resolver and waits for the final answer.
- **Recursive resolver:** Runs on your local network or at your Internet Service Provider (ISP). It
  starts from its built-in **root hints**: the root servers' addresses (on the public Internet,
  `a.root-servers.net` through `m.root-servers.net`). It walks down the tree with **iterative**
  queries: root → TLD → authoritative. Then it caches the result and returns the final answer to
  the stub.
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

DNS normally runs over **UDP port 53** for speed. Sometimes an answer is too large to fit in one UDP
datagram. Then the server sets the **Truncated** flag (`tc`) in the header, and the client retries
over **Transmission Control Protocol (TCP) port 53**. TCP port 53 is also used for zone transfers
between authoritative servers.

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

| Section | Holds |
|---|---|
| **`QUESTION`** | what was asked |
| **`ANSWER`** | the records that answer it |
| **`AUTHORITY`** | NS referrals, or Start of Authority (SOA) records |
| **`ADDITIONAL`** | glue records and extension options |

Five header flags and four Response Codes (RCODEs) appear in almost every lookup:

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

```show
title: Truncated over UDP, retried over TCP, and a name that doesn't exist
text: The client asks a resolver two questions.
simplifies: TCP's handshake is shown as one step; the second question's answer is a cached negative one in real life after the first time.
stage:
  nodes:
    client: {at: [60, 130], kind: host, label: stub}
    rec: {at: [440, 130], kind: host, label: resolver}
  links: [client-rec]
tables:
  "client: results":
    columns: [question, transport, flags or RCODE]
    rows: []
simulate:
  - caption: The client asks for a name with many records over UDP port 53. The answer is too big for one datagram, so the resolver sends what fits with tc=1.
    send:
      - {from: client, to: rec, label: "UDP 53: big.pyite.lab TXT?", color: "#e8590c"}
      - {from: rec, to: client, label: "tc=1 (truncated)", color: "#c2255c", at: 0.8}
    tables: {"client: results": {set: [[big.pyite.lab TXT, UDP, "tc=1"]]}}
  - caption: The client retries the same question over TCP port 53 and gets the whole answer.
    send:
      - {from: client, to: rec, label: "TCP 53: same question", color: "#1c7ed6"}
      - {from: rec, to: client, label: "full answer, NOERROR", color: "#c2255c", at: 0.8}
    tables: {"client: results": {set: [[big.pyite.lab TXT, TCP, NOERROR]]}}
  - caption: A typo, wwww.pyite.lab. The resolver answers quickly with RCODE 3, NXDOMAIN; the name doesn't exist. That's an answer, unlike a timeout.
    send:
      - {from: client, to: rec, label: "wwww.pyite.lab?", color: "#e8590c"}
      - {from: rec, to: client, label: NXDOMAIN, color: "#c92a2a", at: 0.8}
    tables: {"client: results": {set: [[wwww.pyite.lab A, UDP, NXDOMAIN]]}}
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
**compresses** it. A byte whose top two bits are `11` is a pointer to an earlier position in the
message. The question starts at byte 12 of the message, so `c0 0c` means "the name at offset 12".
An `A` record in the Answer section then takes 16 bytes: `c0 0c`, type `00 01`, class `00 01`, a
4-byte TTL (how long the record may be cached, covered below), length `00 04`, and the 4-byte
address.

Classic DNS over UDP limits a message to 512 bytes (RFC 1035 §4.2.1). Extension Mechanisms for DNS
(`EDNS`, RFC 6891) raise that limit. The client adds a pseudo-record of type `OPT` to the
Additional section, saying how big a UDP reply it can take. The DNS Flag Day of 2020 settled on
1232 bytes as a safe default, small enough to avoid IP fragmentation on almost any path. Anything
bigger sets `tc` and moves to TCP, which every DNS implementation must support (RFC 7766).

</details>

### Resource records and reverse DNS

Every fact in a zone is a **resource record** with five fields: `name`, Time to Live (TTL) in
seconds, `class` (`IN` for Internet), `type` and `value`.

| Type | Question it answers | Worked example |
|---|---|---|
| `A` | Name → IPv4 address | `www.example.com. 300 IN A 192.0.2.14` |
| `AAAA` | Name → IPv6 address | `www.example.com. 300 IN AAAA 2001:db8::14` |
| `CNAME` | Alias → canonical name (cannot coexist with other records on the same name, RFC 2181 §10.1) | `blog.example.com. 300 IN CNAME www.example.com.` |
| `MX` | Domain → mail server name + preference (lower tried first) | `example.com. 300 IN MX 10 mail.example.com.` |
| `NS` | Zone → authoritative name server | `example.com. 3600 IN NS ns1.example.com.` |
| `SOA` | Start of Authority: primary server, admin email, serial, refresh, retry, expire, negative TTL | `@ SOA ns1.example.com. admin.example.com. 2 3600 600 86400 300` |
| `PTR` | IP address → name (reverse lookup) | `80.0.0.10.in-addr.arpa. 300 IN PTR www.pyite.lab.` |
| `TXT` | Arbitrary text (domain verification, email Sender Policy Framework) | `example.com. 300 IN TXT "v=spf1 mx -all"` |

**Reverse DNS** maps an IPv4 address back to a name. It reverses the address's four octets and
puts them under the special domain `in-addr.arpa.`. So `10.0.0.80` becomes
`80.0.0.10.in-addr.arpa.`. IPv6 uses reversed hex nibbles under `ip6.arpa.`. Reversing the octets
puts the most-specific part on the left, just like forward names. So address blocks can be
delegated cleanly down the tree.

```show
title: Forward and reverse lookups for the same server
text: A forward A lookup and a reverse PTR lookup for www.pyite.lab and 10.0.0.80.
simplifies: The resolver's walk down the tree is left out; both answers come from the same authoritative data.
stage:
  nodes:
    client: {at: [60, 130], kind: host, label: stub}
    rec: {at: [440, 130], kind: host, label: resolver}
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
zone's SOA `MINIMUM` field and the SOA record's own TTL. The resolver's configured maximum caps it.

```show
title: Positive and negative caching
text: Two clients ask the same resolver the same questions a minute apart.
simplifies: The authoritative server stands in for the whole walk down the tree. TTLs are counted in whole steps.
stage:
  nodes:
    c1: {at: [40, 40], kind: host, label: client 1}
    c2: {at: [40, 220], kind: host, label: client 2}
    rec: {at: [250, 130], kind: host, label: resolver}
    auth: {at: [460, 130], kind: host, label: ns1.pyite.lab.}
  links: [c1-rec, c2-rec, rec-auth]
tables:
  "resolver: cache":
    columns: [name, answer, TTL left]
    rows: []
simulate:
  - caption: Client 1 asks for www.pyite.lab. The cache is empty, so the resolver fetches it and caches it for its TTL, 300 seconds.
    send:
      - {from: c1, to: rec, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: rec, to: auth, label: "www.pyite.lab?", color: "#e8590c", at: 0.6}
      - {from: auth, to: rec, label: "A 10.0.0.80 TTL 300", color: "#c2255c", at: 1.2}
      - {from: rec, to: c1, label: "10.0.0.80", color: "#c2255c", at: 1.8}
    tables: {"resolver: cache": {set: [[www.pyite.lab., A 10.0.0.80, 300 s]]}}
  - caption: A minute later client 2 asks the same. The resolver answers from its cache at once, with the TTL counted down to 240.
    send:
      - {from: c2, to: rec, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: rec, to: c2, label: "10.0.0.80 TTL 240", color: "#c2255c", at: 0.6}
    tables: {"resolver: cache": {set: [[www.pyite.lab., A 10.0.0.80, 240 s]]}}
  - caption: Client 1 mistypes wwww.pyite.lab. The authoritative answer is NXDOMAIN with the zone's SOA, and the resolver caches the non-existence too.
    send:
      - {from: c1, to: rec, label: "wwww.pyite.lab?", color: "#e8590c"}
      - {from: rec, to: auth, label: "wwww.pyite.lab?", color: "#e8590c", at: 0.6}
      - {from: auth, to: rec, label: "NXDOMAIN + SOA", color: "#c92a2a", at: 1.2}
      - {from: rec, to: c1, label: NXDOMAIN, color: "#c92a2a", at: 1.8}
    tables: {"resolver: cache": {set: [[wwww.pyite.lab., NXDOMAIN, "SOA minimum"]]}}
  - caption: Client 2 makes the same typo and gets NXDOMAIN straight from the cache; the authoritative server isn't asked again.
    send:
      - {from: c2, to: rec, label: "wwww.pyite.lab?", color: "#e8590c"}
      - {from: rec, to: c2, label: NXDOMAIN (cached), color: "#c92a2a", at: 0.6}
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
forger has to guess about 32 bits instead of 16. DNS Security Extensions (DNSSEC, RFC 4033–4035) go
further. Zones sign their records, and a validating resolver checks the signatures from the root
down. It answers `SERVFAIL` when they don't verify.

Two newer changes protect privacy rather than integrity:

- DNS over Transport Layer Security (TLS, RFC 7858, port 853) and DNS over HTTP Secure (HTTPS, RFC
  8484) encrypt the stub-to-resolver hop. HTTPS is the encrypted form of the web's Hypertext
  Transfer Protocol (HTTP).
- Query name minimisation (RFC 9156) has a recursive resolver send each server only the labels it
  needs. So the root sees "something under `lab.`" rather than the full name.

</details>

## What goes wrong

- **Missing or misconfigured DHCP relay:** Clients on a remote LAN broadcast `DHCPDISCOVER` forever
  and time out without an IP address. The central DHCP server logs nothing, because the broadcasts
  never crossed the router.
- **Rogue DHCP server:** DHCP is unauthenticated. An unauthorised server on the same LAN can beat
  the real server's `DHCPOFFER` and hand out a bogus gateway or DNS server.
- **Wrong stub resolver address:** Every `dig` or browser lookup times out, even though pinging IP
  addresses works fine.
- **Stale cache or forgotten SOA serial:** Moving a server without lowering the TTL ahead of time
  leaves users hitting the old IP until caches expire. Editing a zone without bumping the SOA serial
  (the zone's version number) stops secondary name servers from pulling the update.
- **Missing trailing dot in a zone file:** Inside the `pyite.lab.` zone, writing `www.pyite.lab`
  without the final `.` silently expands it to `www.pyite.lab.pyite.lab.`.

Here is the rogue DHCP server from that list, step by step:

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
  - caption: The rogue's offer arrives first, with its own address as router and DNS server. DHCP has no authentication, so pc1 takes the first offer.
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

The four DORA messages are the four capitalised lines in the server's log, each with pc3's MAC
(`aa:c1:ab:7a:69:df`). From the Offer on, they also carry the address on offer, `192.168.20.138`.

- udhcpc calls its Request a "select" and broadcasts it, as the protocol requires.
- Here it broadcast the Discover twice before the Offer came back, because `-T 2` makes it wait
  only two seconds per try.
- The options under the Offer are the lease's contents. Option 54 names the server and Option 51
  gives a 10-minute lease. T1 (renew at half the lease) and T2 (rebind at 87.5 %) follow from it.

The trimmed `...` at the start of each log line is the date and `dnsmasq-dhcp[57]: 1364762422`.
Those are the process ID and the transaction ID that ties all four messages together.

In `basics-dns`, `dig +trace` from the client starts at the root server. It performs the iterative
walk from the root (`10.0.0.2`) through the `.lab` server (`10.0.0.3`) to the authoritative server
(`10.0.0.4`). That is exactly what the resolver does on the client's behalf.

The output below was captured after the lab's Task 1, which points the client's stub resolver at
the lab's resolver. dig needs that to look up the root server's own name, `a.root.lab`:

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
   `0.0.10.in-addr.arpa.` to the organisation that owns `10.0.0.0/24`.

   </details>

## Where you'll see this

- `basics-dhcp`: capture DORA live, read DHCP options and timers, configure an SR Linux DHCP relay
  with `giaddr`, create a MAC reservation and test a rogue DHCP server.
- `basics-dns`: fix a broken stub resolver, walk a live delegation chain from root to authoritative,
  add `CNAME`, `MX`, `A` and `PTR` records, and watch resolver caching and `aa`/`ra` flags.
- `basics-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131): DHCP; §2.2 server address check, §4.1 retransmission and reply addressing, §4.4 client states, §4.4.5 T1 and T2
- [RFC 2132](https://www.rfc-editor.org/rfc/rfc2132): DHCP options and the magic cookie
- [RFC 951](https://www.rfc-editor.org/rfc/rfc951) and [RFC 1542](https://www.rfc-editor.org/rfc/rfc1542): BOOTP, ports 67/68 and relay agents
- [RFC 3046](https://www.rfc-editor.org/rfc/rfc3046): Relay Agent Information, Option 82
- [RFC 3442](https://www.rfc-editor.org/rfc/rfc3442): Classless Static Routes, Option 121
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034) and [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035): DNS concepts, message format, name compression, the 512-byte UDP limit
- [RFC 2181 §10.1](https://www.rfc-editor.org/rfc/rfc2181#section-10.1): CNAME rules
- [RFC 2308 §5](https://www.rfc-editor.org/rfc/rfc2308#section-5): negative caching and the SOA minimum
- [RFC 6891](https://www.rfc-editor.org/rfc/rfc6891): EDNS(0) and the `OPT` record
- [RFC 7766](https://www.rfc-editor.org/rfc/rfc7766): DNS over TCP
- [RFC 9499](https://www.rfc-editor.org/rfc/rfc9499): DNS terminology (stub, recursive, authoritative)
- [RFC 5452](https://www.rfc-editor.org/rfc/rfc5452): resolver defences against forged answers
- [CERT/CC VU#800113, Multiple DNS implementations vulnerable to cache poisoning (2008)](https://www.kb.cert.org/vuls/id/800113): the Kaminsky attack and source-port randomisation (stub resolver fold)
- [RFC 4033](https://www.rfc-editor.org/rfc/rfc4033): DNSSEC introduction
- [RFC 7858](https://www.rfc-editor.org/rfc/rfc7858), [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484), [RFC 9156](https://www.rfc-editor.org/rfc/rfc9156): DNS over TLS, DNS over HTTPS, query name minimisation
- [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): stub resolver settings and defaults
- [musl, Functional differences from glibc](https://wiki.musl-libc.org/functional-differences-from-glibc.html): musl queries all name servers in parallel (stub resolver fold)
- [DNS Flag Day 2020](https://www.dnsflagday.net/2020/): 1232-byte EDNS buffer size to avoid fragmentation (DNS message fold)
- [Cisco, DHCP Snooping Interactions with giaddr (Catalyst 9000)](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9600-series-switches/225929-dhcp-snooping-interactions-with-giaddr.html): snooping inserts Option 82 by default; an upstream switch drops Option 82 with `giaddr` 0.0.0.0 (Option 82 fold)
- [RFC 2132 §9.6](https://www.rfc-editor.org/rfc/rfc2132#section-9.6): Option 53 message type values (options fold)
