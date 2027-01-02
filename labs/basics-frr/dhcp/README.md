# Getting an address: DHCP

## Introduction

**The problem.** Typing every address by hand doesn't scale to an office full of laptops that
come and go every day. A computer that has just joined a network has no Internet Protocol (IP)
address, no subnet mask and no default gateway, and it doesn't know where to ask for them. The
**Dynamic Host Configuration Protocol (DHCP)** lets it ask the network, and get all of them in one
exchange.

**Where it came from.** Request for Comments (RFC) 2131, the DHCP specification, was written by Ralph Droms and published in March 1997. DHCP's own
ancestor, the Bootstrap Protocol (BOOTP), is described in the fold at the end of "What happened" in Part 1. The reading `basics-reading-dhcp-dns` tells the whole story, from a
table of machines listed in advance to addresses lent for a limited time.

**Where this lab fits.** The module's first lesson, `basics-primer`, put getting an address first
among a host's jobs. This lab shows it on the wire, then across a router. It follows the reading
`basics-reading-dhcp-dns`, and `basics-dns` comes next.

## Before you start

- `basics-ipv4-addressing-frr`: address, prefix length, gateway, broadcast, Address Resolution Protocol (ARP).

On the PCs, `udhcpc -i eth1 -n -q` asks for an address once and stops: `-n` means give up if nobody
answers, `-q` means quit once the address is set. `eth0` is the lab's management network: ignore it.

## Scenario

In `basics-ipv4-addressing-frr` you typed every address by hand. That doesn't scale to an office of 500 laptops
that come and go every day. **DHCP** (Dynamic Host Configuration Protocol) lets a computer ask the
network for an address, and get its gateway and other settings with it.

This office has one DHCP server, `dhcp`, on local area network (LAN) B. LAN B's `pc3` can use it straight away. LAN A's
`pc1` and `pc2` are on the other side of a router, and that turns out to matter. You'll get all
three online, then give `pc2` an address of its own.

| Node | Role | Addresses |
|---|---|---|
| `pc1`, `pc2` | PCs on LAN A, behind the router | none yet: they'll ask |
| `sw1`, `sw2` | switches for LAN A and LAN B | none needed |
| `relay` | a small Linux box on LAN A, spare for now | `192.168.10.2/24`, gateway `192.168.10.1` |
| `r1` | router (FRR) | eth1 `192.168.10.1/24` (LAN A); eth2 `192.168.20.1/24` (LAN B) |
| `dhcp` | the DHCP server (dnsmasq) | `192.168.20.5/24` |
| `pc3` | a PC on LAN B, next to the server | none yet |

The server hands out `.100`–`.150` on each LAN, with a 10-minute lease.

## Concepts for this lab

This lab answers four questions. How does a host get an address without anyone typing it in? How
does its request cross a router? How does a server give one device the same address every time? And
why can a stranger on the LAN hijack all of this? For the full protocol story, alongside the Domain
Name System (DNS), read `basics-reading-dhcp-dns`.

### The four messages: Discover, Offer, Request, Acknowledge (DORA)

A device that has just plugged in knows almost nothing. It has no Internet Protocol (IP) address, no
subnet mask and no default gateway. It doesn't know where the DHCP server is either. All it has is
its own 48-bit Media Access Control (MAC) address.

DHCP (Request for Comments (RFC) 2131) solves this bootstrap problem. It runs over User Datagram
Protocol (UDP): servers and relays use **port 67**, clients use **port 68**. Those ports come from
DHCP's ancestor, the Bootstrap Protocol (BOOTP, RFC 951). The client has no address yet, so it sends
from `0.0.0.0:68` to the broadcast address `255.255.255.255:67`. The frame goes to the broadcast MAC,
`ff:ff:ff:ff:ff:ff`.

A first lease takes four messages:

1. **`DHCPDISCOVER`:** the client broadcasts, looking for any DHCP server on its LAN.
2. **`DHCPOFFER`:** each server that hears it proposes a free address, in the `yiaddr` field. The
   offer also carries the subnet mask, the router and the lease time.
3. **`DHCPREQUEST`:** the client picks one offer and **broadcasts** its choice. It names the chosen
   server in Option 54 (Server Identifier). The broadcast is deliberate: every *other* server hears
   that it wasn't picked, and frees its offered address if it was holding it.
4. **`DHCPACK`:** the chosen server commits the lease and confirms the settings. If the requested
   address is no longer valid, it sends **`DHCPNAK`** instead.

A client has three more messages for other moments:

| Message | The client sends it when |
|---|---|
| `DHCPDECLINE` | an ARP probe finds the offered address already in use |
| `DHCPRELEASE` | it gives a lease back early |
| `DHCPINFORM` | its address was set by hand, and it only wants the other settings |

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

Every DHCP message, whichever of the four it is, has the same fixed header, drawn above. Part 1 reads
it in a capture. The fields this lab uses:

| Field | What it holds |
|---|---|
| `op` | `1` for a request, `2` for a reply |
| `hops` | a count that each relay adds 1 to |
| `xid` | a random 32-bit transaction ID that matches replies to the client's request |
| `flags` | the broadcast bit (`0x8000`), set when the client can't receive unicast yet |
| `ciaddr` | the client's current address: `0.0.0.0` during the first DORA, filled in when renewing |
| `yiaddr` | "your" address: the one the server offers |
| `giaddr` | the relay's gateway address (Part 2) |
| `chaddr` | the client's MAC |

After the header comes a 4-byte magic cookie, `0x63825363`. Then the **options** (RFC 2132) carry
the actual settings. Each option is a Type-Length-Value (TLV): a number, a length, then the value.

| Option | Carries |
|---|---|
| 53 | Message Type: which DHCP message this is |
| 1 | Subnet Mask |
| 3 | Router |
| 6 | DNS server |
| 51 | Lease Time |
| 54 | Server ID |
| 55 | Parameter Request List: the options the client wants |
| 58 | T1, the renewal time |
| 59 | T2, the rebinding time |

### Leases, T1 and T2, and reservations

An address is **leased**, not given away for good. A device that unplugs without warning stops
renewing, and its address goes back to the pool when the lease runs out.

The server promises not to give the address to anyone else for the agreed time. Even an address
meant to be permanent may be given a long but finite lease, so that the server can notice when the
client has been retired ([RFC 2131
§2.2](https://www.rfc-editor.org/rfc/rfc2131.html#section-2.2)).

<details class="deeper"><summary>Going deeper: where the word lease comes from</summary>

The term lease comes from distributed computing: RFC 2131 takes it from a 1989 paper by C. Gray and
D. Cheriton on keeping file caches consistent ([RFC 2131
§2.2](https://www.rfc-editor.org/rfc/rfc2131.html#section-2.2)).

</details>

A client moves through six main states (RFC 2131 §4.4): `INIT` → `SELECTING` → `REQUESTING` →
`BOUND` → `RENEWING` → `REBINDING`. Two more, `INIT-REBOOT` and `REBOOTING`, are for a client that
restarts and asks for the address it had before. Here is what happens on this lab's 10-minute
(600 s) lease:

| Time | Timer | What the client does |
|---|---|---|
| 0:00 | the acknowledgment (ACK) arrives | stays `BOUND`, using the address |
| 5:00 | **T1** (50%) | unicasts a `DHCPREQUEST` straight to the server that gave the lease (`RENEWING`) |
| 8:45 | **T2** (87.5%) | that server still hasn't answered, so it broadcasts a `DHCPREQUEST` to any server (`REBINDING`) |
| 10:00 | the lease expires | no ACK came: it drops the address and goes back to `INIT` |

The 50% and 87.5% points are RFC 2131's defaults; a server can send other values in Option 58 (T1)
and Option 59 (T2). The RFC also asks clients to add some random "fuzz" around them, so that many clients don't all
try to renew at the same moment ([RFC 2131
§4.4.5](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.4.5)). The spec doesn't say why it chose
those two fractions.

```mermaid
stateDiagram-v2
  [*] --> INIT
  INIT --> SELECTING: send DISCOVER
  SELECTING --> REQUESTING: receive OFFER, send REQUEST
  REQUESTING --> BOUND: receive ACK
  REQUESTING --> INIT: receive NAK
  BOUND --> RENEWING: T1, unicast REQUEST
  RENEWING --> BOUND: receive ACK
  RENEWING --> REBINDING: T2, broadcast REQUEST
  REBINDING --> BOUND: receive ACK
  REBINDING --> INIT: lease expires or NAK
```

Some devices, like a printer or a server, need the same address every time. The administrator gives
them a **reservation**, keyed on the client's MAC (`chaddr`). Put reservations outside the dynamic
pool, and the pool can never hand them to someone else. The device still gets its mask, gateway and
DNS servers centrally, like everyone else. Part 3 sets one up.

### DHCP relays (`giaddr`) and rogue servers

Routers never forward `255.255.255.255` broadcasts. So a central DHCP server on LAN B can't hear the
clients on LAN A. The fix is a **DHCP relay agent** (RFC 1542). It listens on UDP port 67 on LAN A,
and for each request it hears it:

1. adds 1 to `hops`;
2. stamps its own LAN A interface address into **`giaddr`**;
3. unicasts the message to the server's UDP port 67 (in this lab's capture, the relay's source port is 67 too).

That one `giaddr` field tells the server two things: **which subnet's pool** to draw from, and
**which address** to send its unicast reply to. A relay doesn't have to be the router: RFC 1542 §4
allows any host on the client's LAN. In this lab the relay is
dnsmasq on `relay`, a Linux host on LAN A. Its log shows whether requests are leaving the relay and
whether replies are coming back.

Why relay at all, instead of a server on every LAN? It was a design goal from the start: to allow
for scale and economy, DHCP must not need a server on each subnet, and must work across routers
through BOOTP relay agents ([RFC 2131 §1.6](https://www.rfc-editor.org/rfc/rfc2131.html#section-1.6)).

The price is one more device in the path. If the relay, or its route to the server, breaks, clients
on that LAN get no address even though the server itself is healthy. That's why Part 2 checks both
directions at the relay.

Standard DHCP has no way to check who a server is. So any device on a LAN can run a **rogue DHCP
server**. A rogue on the client's own LAN can compete with the real server behind a relay.
It can hand out a malicious Option 3 (Router), and so intercept the client's traffic or blackhole it.
Switches defend against this with **DHCP snooping** (`switching-l2-security`).

Why was DHCP built with no check on who the server is? Its specification, RFC 2131, says so plainly. DHCP is built directly on UDP and IP, which are themselves insecure.
And it was meant to make looking after remote and diskless hosts easier, and giving such hosts
passwords or keys may be difficult and inconvenient.

So, the RFC concludes, DHCP as specified is
quite insecure. The same section warns that an unauthorized server can hand out wrong or duplicate
addresses, false routers and false name servers ([RFC 2131
§7](https://www.rfc-editor.org/rfc/rfc2131.html#section-7)).

## Part 1 — Asking for an address

### The idea

A computer that has just plugged in knows almost nothing about the network. It doesn't have an
address, a gateway, or the address of a DHCP server. The one thing it does know is its own MAC
address, which came with its network card.

That leaves it with a problem: it can't send to a server it doesn't know, from an
address it doesn't have. So it **broadcasts**: it shouts to everyone on its LAN, using `0.0.0.0` as
its own address and `255.255.255.255` as the destination. Any DHCP server that hears it can answer.

The conversation has four messages, known as **DORA** (Discover, Offer, Request, Acknowledge):

```mermaid
sequenceDiagram
  participant P as pc3
  participant S as dhcp
  P->>S: DISCOVER (broadcast): any servers?
  S->>P: OFFER: you could have .140
  P->>S: REQUEST (broadcast): I'll take .140
  S->>P: ACK: it's yours for 10 minutes
```

The `REQUEST` is broadcast too, even though `pc3` now knows the server. That way any *other* server
that made an offer hears that it wasn't picked, and frees its address if it was holding it.

It's like arriving at a hotel. You ask at the desk for a room (discover), you're offered one
(offer), you say yes (request), and you get the key card, valid until checkout (ack). The
analogy breaks in one place: you can renew a DHCP lease from your room, without going back to the
desk.

### See it

**Predict:** `pc3` has no IP address yet and doesn't know `dhcp`'s address. What source and
destination IP addresses will appear in its first `DISCOVER` packet?

Capture on the `dhcp`–`sw2` link with the filter `udp port 67 or udp port 68`, then:

```bash on:pc3
udhcpc -i eth1 -n -q
ip -br addr show eth1
ip route
```

```text
udhcpc: broadcasting discover
udhcpc: broadcasting select for 192.168.20.101, server 192.168.20.5
udhcpc: lease of 192.168.20.101 obtained from 192.168.20.5, lease time 600
```

**Task 1.** Give `pc3` a DHCP lease on LAN B, with `r1` as its gateway.

### What happened

`pc3` got more than an address. The server's log (**The server's log** in the Tests panel) lists
everything that came with it:

```text
DHCPACK(eth1) 192.168.20.101 aa:c1:ab:74:de:b7
sent option: 51 lease-time  10m
sent option: 58 T1  5m
sent option: 59 T2  8m45s
sent option:  1 netmask  255.255.255.0
sent option:  3 router  192.168.20.1
```

Every DHCP message has the same layout, whichever of the four it is. Open the ACK in your capture
and look for these fields:

| Field | Means | In the ACK to `pc3` |
|---|---|---|
| `xid` (transaction ID) | a random number the client picks, so it can match answers to its question | the same in all four messages |
| `chaddr` (client hardware address) | the client's MAC: who is asking | `pc3`'s MAC |
| `ciaddr` (client address) | the address the client already has, if any | `0.0.0.0` |
| `yiaddr` ("your" address) | the address the server is giving out | `192.168.20.101` |
| `giaddr` (gateway address) | filled in by a relay (Part 2) | `0.0.0.0`: no relay here |
| Message type, option 53 | which of the four messages this is | ACK |

The netmask and router are exactly the two settings you typed by hand in `basics-ipv4-addressing-frr`. **T1** is
when the client should quietly renew with the same server (half the lease). **T2** is when it gives
up on that server and asks anyone. A client that keeps renewing keeps its address indefinitely.

For a 10-minute lease the timeline looks like this. Most of the time, only the first renewal ever
happens:

```text
0:00  ACK: address is pc3's for 10 minutes
5:00  T1: pc3 asks the same server, by unicast, to extend it ("renew")
8:45  T2: no reply yet, so pc3 broadcasts to any server ("rebind")
10:00 lease ends: pc3 must stop using the address and start again with DISCOVER
```

A **lease** is what makes DHCP work for laptops that come and go. A laptop that leaves without
saying goodbye simply stops renewing, and its address goes back into the pool when the lease runs
out.

```show
title: pc3's DORA on LAN B, field by field
text: Step through Task 1's four messages. The table shows the addresses each one carried.
simplifies: The server's ARP check before offering, and every option except the address and gateway, are left out.
tables:
  "the four messages":
    columns: [message, source IP, destination IP, yiaddr]
    rows: []
simulate:
  - caption: "pc3 has no address and doesn't know where dhcp is, so it broadcasts a DISCOVER: source 0.0.0.0 port 68, destination 255.255.255.255 port 67, its MAC in chaddr and a random xid. sw2 floods it, so dhcp hears it."
    send: [{path: [pc3, sw2, dhcp], label: DISCOVER, color: "#1c7ed6"}]
    tables: {"the four messages": {set: [[DISCOVER, "0.0.0.0", 255.255.255.255, "-"]]}}
  - caption: dhcp picks a free address from LAN B's pool and offers it, with the same xid so pc3 knows the answer is for it.
    send: [{path: [dhcp, sw2, pc3], label: "OFFER .20.101", color: "#2b8a3e"}]
    tables: {"the four messages": {set: [[OFFER, 192.168.20.5, "pc3 (by MAC)", 192.168.20.101]]}}
  - caption: pc3 broadcasts a REQUEST for .101, naming dhcp as the server it chose. Any other server that had made an offer would hear it and free its address if it was holding it.
    send: [{path: [pc3, sw2, dhcp], label: "REQUEST .20.101", color: "#1c7ed6"}]
    tables: {"the four messages": {set: [[REQUEST, "0.0.0.0", 255.255.255.255, "-"]]}}
  - caption: dhcp commits the lease with an ACK carrying the mask, router 192.168.20.1, lease 10 minutes, T1 and T2. pc3 configures them and starts its timers.
    send: [{path: [dhcp, sw2, pc3], label: "ACK, router .20.1", color: "#2b8a3e"}]
    tables: {"the four messages": {set: [[ACK, 192.168.20.5, "pc3 (by MAC)", 192.168.20.101]]}}
    ports: {pc3:eth1: {text: 192.168.20.101/24, tone: ok}}
  - caption: At T1, 5 minutes in, pc3 now has an address and knows the server, so it renews with a quiet unicast REQUEST and gets a new ACK. Nobody else on LAN B is disturbed.
    send:
      - {path: [pc3, sw2, dhcp], label: "REQUEST (unicast renew)", color: "#1c7ed6"}
      - {path: [dhcp, sw2, pc3], label: ACK, color: "#2b8a3e", at: 1.4}
```

```quiz
question: "Why is pc3's REQUEST broadcast, even though the OFFER told it dhcp's address?"
choices:
  - text: "So every server that made an offer learns which one was chosen, and the others free any address they were holding"
    correct: true
    why: "The REQUEST names the chosen server. Broadcasting it lets every server hear the decision at once."
  - text: "Because pc3 must not use unicast until it has a lease"
    why: "pc3 could send unicast from 0.0.0.0; the broadcast is so that all servers hear the choice."
  - text: "So that r1 can forward it"
    why: "Routers never forward broadcasts; that's Part 2's problem."
```

```quiz
question: "pc3's lease is 10 minutes. dhcp is restarted at minute 4 and is back by minute 5. What happens to pc3?"
choices:
  - text: "Nothing visible: at T1 (5:00) it renews by unicast, dhcp answers, and pc3 keeps its address"
    correct: true
    why: "The lease is still valid until 10:00, and the first renewal attempt comes after the server is back."
  - text: "pc3 loses its address at minute 4"
    why: "A lease doesn't end when the server restarts; it ends when it expires without being renewed."
  - text: "pc3 sends a new DISCOVER at T1"
    why: "At T1 a client renews the lease it already has, by unicast REQUEST, not a fresh DISCOVER."
```

<details class="deeper"><summary>Going deeper: options, and where DHCP came from</summary>

DHCP carries settings as numbered **options**: 1 is the subnet mask, 3 the router, 6 the DNS
servers, 51 the lease time. A client lists the options it wants (option 55), and the server
answers the ones it knows. There are many, from Network Time Protocol (NTP) servers (42) to the file a
diskless machine should boot from.

DHCP grew out of BOOTP (RFC 951, September 1985), which is why its packets still use BOOTP's ports, 67 for servers and
68 for clients, and why captures label them `BOOTP/DHCP`.

</details>

<details class="deeper"><summary>Going deeper: one DHCPREQUEST, four meanings</summary>

`DHCPREQUEST` is used in four different situations, and the server tells them apart by which
fields are filled in. RFC 2131 §4.3.2 lists the rules:

| Client state | Option 54 (Server Identifier) | Option 50 (Requested IP) | `ciaddr` | Sent as |
|---|---|---|---|---|
| `SELECTING`: accepting an offer | the chosen server | the offered address | `0.0.0.0` | broadcast |
| `INIT-REBOOT`: rebooted, wants its old address back | absent | the old address | `0.0.0.0` | broadcast |
| `RENEWING`: at T1 | absent | absent | the leased address | unicast to the server |
| `REBINDING`: at T2 | absent | absent | the leased address | broadcast |

So a capture can tell you what a client is doing from one packet. A `DHCPREQUEST` with `ciaddr` filled in
is a renewal; one with Option 54 is a client accepting an offer. A server that sees an
`INIT-REBOOT` request for an address on the wrong subnet answers `DHCPNAK` at once, and the client
starts over with `DHCPDISCOVER`.

The client in this lab, BusyBox `udhcpc`, doesn't use the RFC's growing retry gaps. By default it
sends up to 3 discovers, 5 seconds apart (`-t 3 -T 5`; BusyBox 1.36 on these hosts), and with `-n` it gives up after that. Once
it has a lease it doesn't set the address itself: it runs a script (on Alpine,
`/usr/share/udhcpc/default.script`) that applies the address, the default route and the DNS
servers.

</details>

## Part 2 — Crossing a router: the relay

### The idea

Broadcasts stop at routers. That's deliberate: a broadcast that crossed every router would reach
every machine on the network. But it means `pc1`'s DISCOVER never leaves LAN A, and the server
never hears it.

**Predict:** run **pc1 asks for an address** from the Tests panel while capturing on the `r1`–`sw2`
link. What do you expect to see there?

The fix is a **DHCP relay agent** on LAN A: a program that listens for DHCP broadcasts on LAN A
and forwards each one as an ordinary unicast packet to the server's address. Before forwarding, it
writes its own LAN A address into the message's **giaddr** (gateway address) field. When the
server answers, the relay passes the answer back onto LAN A.

It's like a building's post room. You can't shout across town to the council, but you can hand a
note to the post room downstairs, which writes the building's return address on the envelope and
sends it on. The answer comes back to the post room, and they bring it up to you.

Request for Comments (RFC) 1542 (§4) says relay functionality is most conveniently located in the router,
but may instead be a host "directly connected to the client subnet". On Cisco routers the command is
`ip helper-address`. This lab uses a host.

On a Linux router the relay is a separate program that runs next to the routing daemons, such as
`dhcrelay` from the Internet Systems Consortium, or dnsmasq. This lab's FRR image doesn't include one, so the relay runs on `relay`,
the spare Linux box on LAN A, using dnsmasq's relay mode.

```mermaid
sequenceDiagram
  participant P as pc1
  participant R as relay
  participant S as dhcp
  P->>R: DISCOVER (broadcast)
  R->>S: DISCOVER (unicast, via r1)
  Note over R,S: giaddr 192.168.10.2
  Note over S: LAN A pool
  S->>R: OFFER .101
  R->>P: OFFER .101
```

The giaddr does two jobs. It tells the server **which pool** to use: `192.168.10.2` is inside LAN
A, so the request came from LAN A, not from the server's own LAN. And it tells the server **where
to send the answer**: back to the relay, which is the one machine on LAN A it can reach.

```show
title: Relayed DHCP through relay and r1
text: The broadcast DISCOVER stays on LAN A, where relay hears it. relay stamps giaddr 192.168.10.2 and unicasts it through r1 to dhcp, which picks from LAN A's pool.
simulate:
  - caption: "pc1 has no address yet, so it broadcasts a DISCOVER with source 0.0.0.0 and destination 255.255.255.255. The broadcast stays on LAN A, where relay, 192.168.10.2, hears it."
    send:
      - path: [pc1, sw1, relay]
        label: "DISCOVER (broadcast)"
        color: "#1c7ed6"
        pdu: {proto: DHCP DISCOVER, Source IP: 0.0.0.0, Destination IP: 255.255.255.255, Client MAC: pc1's MAC, "Relay (giaddr)": 0.0.0.0}
        tag: [Destination IP, "Relay (giaddr)"]
  - caption: "relay writes its own LAN A address, 192.168.10.2, into giaddr and sends the DISCOVER as an ordinary unicast to the DHCP server, 192.168.20.5. r1 routes it across to LAN B like any other packet."
    send:
      - path: [relay, sw1, r1, sw2, dhcp]
        label: "DISCOVER (unicast · giaddr .10.2)"
        color: "#1c7ed6"
        pdu: {proto: DHCP DISCOVER (relayed), Source IP: 192.168.10.2, Destination IP: 192.168.20.5, Client MAC: pc1's MAC, "Relay (giaddr)": 192.168.10.2, Hops: 1}
        new: [Source IP, Destination IP, "Relay (giaddr)", Hops]
        tag: [Destination IP, "Relay (giaddr)"]
  - caption: "dhcp sees giaddr 192.168.10.2, which is inside LAN A, so it picks from LAN A's pool and offers 192.168.10.101 with gateway 192.168.10.1. It sends the OFFER back to the relay's address, through r1."
    send:
      - path: [dhcp, sw2, r1, sw1, relay]
        label: "OFFER .10.101 (unicast)"
        color: "#2b8a3e"
        pdu: {proto: DHCP OFFER, Source IP: 192.168.20.5, Destination IP: 192.168.10.2, "Your IP (yiaddr)": 192.168.10.101, "Mask (opt 1)": 255.255.255.0, "Router (opt 3)": 192.168.10.1, "Lease (opt 51)": 600 s, "Server ID (54)": 192.168.20.5}
        tag: ["Your IP (yiaddr)", "Router (opt 3)", "Lease (opt 51)"]
  - caption: "relay passes the OFFER on to pc1 on LAN A. pc1 left the broadcast flag clear, so relay sends it as a unicast: to the offered address and pc1's MAC. The REQUEST and ACK that finish the lease take the same two legs through the relay."
    send:
      - path: [relay, sw1, pc1]
        label: "OFFER .10.101 (unicast)"
        color: "#2b8a3e"
        pdu: {proto: DHCP OFFER, Source IP: 192.168.10.2, Destination IP: 192.168.10.101, Destination MAC: pc1's MAC, "Your IP (yiaddr)": 192.168.10.101, "Mask (opt 1)": 255.255.255.0, "Router (opt 3)": 192.168.10.1, "Lease (opt 51)": 600 s, "Server ID (54)": 192.168.20.5}
        new: [Source IP, Destination IP, Destination MAC]
        tag: [Destination IP, "Your IP (yiaddr)"]
```

**Task 2.** Make `relay` a DHCP relay for LAN A, sending to `192.168.20.5`, then get `pc1` a lease
on LAN A. In dnsmasq, one line does it: `dhcp-relay=<my LAN A address>,<server address>`.
`port=0` turns off dnsmasq's DNS server, which a relay doesn't need:

```bash on:relay
cat > /etc/dnsmasq.conf <<'CONF'
port=0
dhcp-relay=192.168.10.2,192.168.20.5
log-dhcp
log-facility=/var/log/dnsmasq.log
CONF
dnsmasq --conf-file=/etc/dnsmasq.conf
```

```bash on:pc1
udhcpc -i eth1 -n -q
```

### What happened

The capture on the `r1`–`sw2` link was empty before the relay: the broadcast never crossed `r1`.
With the relay on, it shows the request traveling as unicast:

```text
IP 192.168.10.2.67 > 192.168.20.5.67: BOOTP/DHCP, Request from aa:c1:ab:24:11:87, length 300
IP 192.168.20.5.67 > 192.168.10.2.67: BOOTP/DHCP, Reply, length 300
```

The server picked an address from LAN A's pool and gave `pc1` the LAN A gateway, `192.168.10.1`,
all because of the giaddr. The relay's log (**The relay's log** in the Tests panel) shows what it
passed on:

```bash on:relay
tail -n 5 /var/log/dnsmasq.log
```

```text
dnsmasq-dhcp[59]: DHCP relay from 192.168.10.2 to 192.168.20.5
dnsmasq-dhcp[59]: DHCP relay at 192.168.10.2 -> 192.168.20.5
dnsmasq-dhcp[59]: DHCP relay at 192.168.10.2 -> 192.168.20.5
```

The first line is the relay starting up. Each later line is one message it passed on, so a
DISCOVER that never gets an offer back shows here too: the relay did its part, so look further on.

```show
title: Task 2, before and after the relay
text: pc1 asks for an address. First nobody relays; then relay does.
simplifies: The REQUEST and ACK are relayed exactly like the DISCOVER and OFFER, and aren't shown.
tables:
  "on the r1–sw2 link":
    columns: [message, source IP, destination IP, giaddr]
    rows: []
simulate:
  - caption: Before Task 2. pc1 broadcasts a DISCOVER; sw1 floods it to r1 and relay. r1 never forwards a broadcast and relay isn't relaying yet, so nothing crosses to LAN B. The capture there stays empty.
    send:
      - {path: [pc1, sw1, r1], label: "DISCOVER (broadcast)", color: "#1c7ed6", drop: broadcasts stop here}
      - {path: [pc1, sw1, relay], label: "DISCOVER (broadcast)", color: "#1c7ed6", drop: not relaying}
  - caption: After Task 2. relay hears the broadcast, writes its LAN A address 192.168.10.2 into giaddr, and sends it to 192.168.20.5 as an ordinary unicast, routed by r1.
    send:
      - {path: [pc1, sw1, relay], label: "DISCOVER (broadcast)", color: "#1c7ed6"}
      - {path: [relay, sw1, r1, sw2, dhcp], label: "DISCOVER giaddr .10.2", color: "#1c7ed6", at: 1.4}
    tables: {"on the r1–sw2 link": {set: [[DISCOVER, 192.168.10.2, 192.168.20.5, 192.168.10.2]]}}
  - caption: dhcp reads giaddr, sees it's inside 192.168.10.0/24, and offers from LAN A's pool with LAN A's gateway 192.168.10.1. The reply goes back to the relay, the one LAN A machine it can reach.
    send: [{path: [dhcp, sw2, r1, sw1, relay], label: "OFFER .10.101", color: "#2b8a3e"}]
    tables: {"on the r1–sw2 link": {set: [[OFFER, 192.168.20.5, 192.168.10.2, 192.168.10.2]]}}
  - caption: relay passes the OFFER onto LAN A for pc1.
    send: [{path: [relay, sw1, pc1], label: "OFFER .10.101", color: "#2b8a3e"}]
```

```quiz
question: "How does dhcp know to give pc1 a LAN A address rather than a LAN B one?"
choices:
  - text: "The relay wrote its LAN A address, 192.168.10.2, into giaddr, and the server picks the pool that contains it"
    correct: true
    why: "giaddr tells the server which subnet the client is on, and where to send the reply."
  - text: "From pc1's MAC address"
    why: "A MAC says nothing about which subnet the client is on; that's why giaddr exists."
  - text: "r1 rewrites the request for LAN A"
    why: "r1 only routes the relay's unicast packet. In this lab the relay is a separate host."
```

```quiz
question: "The relay's log shows 'DHCP relay at 192.168.10.2 -> 192.168.20.5' but pc1 gets no offer. Where do you look next?"
choices:
  - text: "Beyond the relay: the route through r1, or the server and its pool for LAN A"
    correct: true
    why: "The log proves the relay forwarded the request, so the problem is further on."
  - text: "At pc1's network card"
    why: "The relay heard pc1's broadcast and forwarded it, so pc1's side worked."
  - text: "At sw1"
    why: "sw1 delivered the broadcast to the relay, so LAN A switching worked."
```

<details class="deeper"><summary>Going deeper: the rules a relay follows</summary>

RFC 1542 §4.1 turns "pass it on" into a handful of precise rules:

- **Only requests, only on the client side.** The relay acts on BOOTREQUEST messages (`op` 1)
  arriving on the client's LAN, and on BOOTREPLY messages (`op` 2) addressed to its own giaddr.
- **giaddr is set once.** If `giaddr` is still `0.0.0.0`, the relay writes the address of the
  interface the request came in on. If a relay further back already set it, it's left alone, so the
  server always learns the client's own subnet.
- **hops counts relays.** Each relay adds 1, and a request whose `hops` exceeds 16 is discarded
  (RFC 1542 §4.1.1).
- **Several servers.** A relay configured with two servers sends a copy to each. Both may offer, and
  the client's broadcast `DHCPREQUEST` tells the loser to release its offer, exactly as on one LAN.
- **The reply.** The server sends its answer to `giaddr`. The relay then delivers it to the
  client on port 68: unicast to `yiaddr` and `chaddr`, or broadcast if the client set the Broadcast
  flag.

**What `hops` does on the way back, in this lab.** The rules above only say what a relay does with
`hops` on requests (RFC 1542 §4.1.1: increment it); §4.1.2, on replies, doesn't mention `hops` at all.
RFC 2131 §4.3 (Table 3) says a server's replies carry `hops` 0.

Captured in this lab after Task 2,
dnsmasq on `dhcp` copies the request's value into its reply instead, so the DHCPOFFER carries `hops 1`;
the dnsmasq relay passes it on unchanged, and pc1 receives `hops 1`. (The SR Linux version of this lab
shows `hops 2` there: SR Linux's relay adds 1 on replies too.)

Clients ignore `hops`, so nothing
breaks, but read it on requests only: on a reply it is not a count of relays.

The server uses `giaddr` to choose a pool, so the giaddr must sit inside the client subnet's range.
When a relay has to send from a different address, a sub-option of Option 82 called Link Selection
(RFC 3527) tells the server the client's subnet separately.

</details>

## Part 3 — The same address every time

### The idea

Leases come from a pool, so a machine may get a different address next week. That's fine for
laptops and bad for a printer or a server everyone needs to find. A **reservation** tells the
server: "when *this* machine asks, always give it *this* address".

The server has to recognize the machine before it has an address. It uses the **MAC address** in
the request (the client hardware address, `chaddr`), which stays the same from day to day.

```mermaid
flowchart TD
  A["DISCOVER arrives (chaddr = MAC)"] --> B{"MAC in reservation list?"}
  B -->|yes| C["Offer reserved IP (e.g. .50)"]
  B -->|no| D["Offer free IP from pool (.100–.150)"]
```

**Predict:** `192.168.10.50` is outside LAN A's `.100`–`.150` pool. Will `dhcp` still hand it out
to `pc2`, and why is keeping reservations outside the pool useful?

**Task 3.** Make `pc2` always get `192.168.10.50`. Find `pc2`'s MAC address, add a line to
`/etc/dnsmasq.conf` on `dhcp`, and restart the server:

```bash on:pc2
ip -br link show eth1
```

```bash on:dhcp
echo 'dhcp-host=<pc2 MAC>,192.168.10.50' >> /etc/dnsmasq.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq.conf
```

The loop waits, for up to 10 seconds, until the old dnsmasq has exited: until then it still holds the
DHCP and DNS ports, and a new one started too early fails with `Address in use`.

Then ask again from `pc2`:

```bash on:pc2
udhcpc -i eth1 -n -q
```

### What happened

`pc2` got `.50`, outside the `.100`–`.150` pool. A reservation doesn't need to be inside the pool,
and keeping reservations outside it means the pool can never hand them to anyone else.

```show
title: The server recognizes pc2 by its MAC
text: After Task 3, pc2 asks for an address. dhcp checks chaddr against its reservation list before touching the pool.
simplifies: Request and ACK are left out; the relay works exactly as in Part 2.
tables:
  "dhcp: decision":
    columns: [chaddr, reserved, offered]
    rows: []
simulate:
  - caption: pc2 broadcasts a DISCOVER with its own MAC in chaddr, and relay forwards it with giaddr 192.168.10.2.
    send:
      - {path: [pc2, sw1, relay], label: "DISCOVER chaddr pc2", color: "#1c7ed6"}
      - {path: [relay, sw1, r1, sw2, dhcp], label: "DISCOVER giaddr .10.2", color: "#1c7ed6", at: 1.4}
  - caption: dhcp finds pc2's MAC in its dhcp-host list, so it offers the reserved 192.168.10.50, even though that's outside the .100–.150 pool.
    tables: {"dhcp: decision": {set: [[pc2's MAC, "yes: .50", 192.168.10.50]]}}
    send: [{path: [dhcp, sw2, r1, sw1, relay, sw1, pc2], label: "OFFER .10.50", color: "#2b8a3e"}]
  - caption: pc1's MAC isn't on the list, so pc1 still gets whatever is free in the pool.
    tables: {"dhcp: decision": {set: [[pc1's MAC, "no", from .100–.150]]}}
```

```quiz
question: "Why keep pc2's reservation, .50, outside the .100–.150 pool?"
choices:
  - text: "So the pool can never hand .50 to another machine while pc2 is away"
    correct: true
    why: "Addresses inside the pool can be leased to anyone. Outside it, .50 is only ever given to the MAC that owns the reservation."
  - text: "Because reservations inside the pool don't work"
    why: "They can work inside the pool, but then the address could be handed out before pc2 asks."
  - text: "Because .50 is closer to the gateway"
    why: "The number has no effect on routing; it only matters that the pool won't hand it out."
```

<details class="deeper"><summary>Going deeper: how dnsmasq picks and remembers addresses</summary>

A pool is a range, but the server still has to choose one address from it. By default dnsmasq picks addresses using a hash of the client's MAC address, so a client usually
keeps the same address over time, even without a reservation, as long as nobody else took it
meanwhile (dnsmasq(8), --dhcp-sequential-ip).

Before offering an address, dnsmasq pings it and waits briefly for an echo reply (`--no-ping` turns
that off, as the impostor in this lab does). It stores its lease information in a lease file (--dhcp-leasefile). A `dhcp-host` line
overrides all of that: a client whose MAC matches always gets that address, inside the pool or out.

</details>

### What if someone else answers?

DHCP has no way to tell a real server from an impostor. In practice, clients like `udhcpc` take the
**first** offer they receive (RFC 2131 §4.4.1 lets a client collect offers and pick; udhcpc doesn't). Run a
second server on `pc2` that hands out a bad gateway, `192.168.10.66`. Being on LAN A, its offer
arrives before the relayed one:

```bash on:pc2
dnsmasq --port=0 --interface=eth1 --bind-interfaces --no-ping --dhcp-range=192.168.10.200,192.168.10.210,255.255.255.0,2m --dhcp-option=3,192.168.10.66 --pid-file=/tmp/rogue.pid
```

```bash on:pc1
ip addr flush dev eth1
udhcpc -i eth1 -n -q
ip route
ping -c2 192.168.20.5
```

```text
udhcpc: lease of 192.168.10.200 obtained from 192.168.10.50, lease time 120
default via 192.168.10.66 dev eth1 metric 22201
2 packets transmitted, 0 received, +2 errors, 100% packet loss, time 1038ms
```

`pc1` trusted the impostor and lost the network. A *malicious* rogue would name itself as the
gateway and quietly read everything passing through. Switches defend against this with **DHCP
snooping**: only ports you mark as trusted may send DHCP offers (`switching-l2-security`).

```show
title: The rogue on pc2 answers first
text: pc2 runs a second DHCP server that hands out gateway 192.168.10.66. pc1 asks for a lease.
simplifies: The Request and ACK are left out, and so is the real offer's trip back through r1 and relay.
simulate:
  - caption: pc1 broadcasts a DISCOVER. sw1 floods it, so the rogue on pc2 hears it directly, and relay forwards a copy toward the real server on LAN B.
    send:
      - {path: [pc1, sw1, pc2], label: DISCOVER, color: "#1c7ed6"}
      - {path: [pc1, sw1, relay], label: DISCOVER, color: "#1c7ed6"}
  - caption: The rogue is on LAN A, so its offer arrives first. udhcpc takes the first offer, so pc1 gets .200 with gateway .66, an address nobody owns.
    send: [{path: [pc2, sw1, pc1], label: "OFFER .200, gw .66", color: "#c92a2a"}]
    ports: {pc1:eth1: {text: "gw .66", tone: bad}}
  - caption: pc1 tries the server on LAN B through its new gateway. Nobody answers ARP for .66, so the packets never leave.
    send: [{path: [pc1, sw1, r1], label: "ARP who has .66?", color: "#1c7ed6", drop: nobody owns .66}]
```

```quiz
question: "Why did pc1 accept the rogue's offer instead of the real one?"
choices:
  - text: "DHCP has no authentication, and udhcpc takes the first offer; the rogue on LAN A answered before the relayed one arrived"
    correct: true
    why: "A server on the same LAN always beats one reached through a relay and a router."
  - text: "The rogue's offer had a longer lease"
    why: "udhcpc doesn't compare offers; it takes the first one."
  - text: "The real server was turned off"
    why: "The real server still answered; its offer just arrived second."
```

Clean up, and get the real lease back:

```bash on:pc2
kill $(cat /tmp/rogue.pid)
```

```bash on:pc1
ip addr flush dev eth1
udhcpc -i eth1 -n -q
```

<details class="deeper"><summary>Going deeper: how switches stop rogue servers</summary>

DHCP snooping, on the switches, is the standard defense. You mark the ports that lead to real DHCP
servers or relays as **trusted**. The switch then drops server messages (`DHCPOFFER`, `DHCPACK`,
`DHCPNAK`) arriving on any untrusted port, so a rogue on a desk port can't answer anyone.

While it watches the exchanges on trusted ports, the switch also builds a **binding table** of MAC,
IP address, Virtual LAN (VLAN), port and lease time for every client.

Two more features reuse that table. Dynamic
ARP Inspection drops ARP messages whose sender IP and MAC don't match a binding, which stops ARP
spoofing. IP Source Guard drops IP packets whose source address doesn't belong to that port.
On Cisco switches, snooping can also insert Option 82 into the requests it passes on, and it
is a separate setting that has to be enabled (Cisco, Operate and Troubleshoot DHCP Snooping).

</details>

## Explore: every DHCP exchange as a ladder

You followed DORA with `tcpdump`, one link at a time. The lab also records every link at once, and
the viewer draws each DHCP transaction as a ladder: one lane per device, one arrow per message. On the
lab page, click **⛶ Open the viewer**; it opens on its **Experiments** tab, with the newest transaction
picked.

1. Ask for an address on `pc3`, on the server's own LAN:

   ```bash on:pc3
   udhcpc -i eth1 -n -q
   ```

   The ladder has two lanes, `pc3` and `dhcp`, and four arrows: `DHCPDISCOVER`, `DHCPOFFER`, `DHCPREQUEST`, `DHCPACK`. Beside
   `pc3`'s lane are its client states from RFC 2131: `SELECTING`, `REQUESTING`, then `BOUND`.
   The pills say which address was bound and how long it took: 17 to 54 ms in our runs, when `pc3`
   already had a lease. The time varies from run to run.

2. Click the DISCOVER, then the ACK, and compare the links each was recorded on (below the fields on
   the right). The DISCOVER is a broadcast, flooded by `sw2` onto 3 links; the ACK went to `pc3` only.

3. Ask on `pc1`, across the relay:

   ```bash on:pc1
   udhcpc -i eth1 -n -q
   ```

   This ladder has three lanes, `pc1`, `relay` and `dhcp`, and a pill **through a relay
   (192.168.10.2)**. `relay` hears `pc1`'s broadcast and sends it on to the server as a unicast
   packet, with its own address in **Relay agent (giaddr)**;

   the server answers `relay`, and `relay`
   passes the answer on to `pc1`. The relayed messages were recorded on 4 links: they cross `r1`
   like any other unicast packet. In our runs the ACK reached `pc1` 13 to 18 ms after its DISCOVER.

## Implementation notes

- The DHCP server is dnsmasq, and the client is BusyBox `udhcpc`. Windows (`ipconfig /renew`) and
  macOS do the same exchange.
- The relay is a separate box because FRR has no DHCP relay and this lab's FRR image carries no
  relay program. On a router with a built-in relay (Cisco `ip helper-address`, Juniper
  `forwarding-options dhcp-relay`, Nokia SR Linux `dhcp-relay` under the subinterface), the relay
  uses the router's own LAN A address, `192.168.10.1`, as the giaddr. Everything else in Part 2
  works the same way.
- dnsmasq sends relayed requests from the giaddr address itself (`192.168.10.2.67` in the capture),
  so the server's answers come back to the box that sent them.
- The PCs have no default route on the management network (`eth0`), so the gateway that DHCP gives
  them is the only one.
- dnsmasq pings an address before offering it, to make sure nobody is already using it. That's why
  the real server can take a second or two to answer.

## Summary

- A new host gets its settings in four messages: Discover, Offer, Request, Acknowledge. It
  broadcasts because it has no address yet and does not know where the server is.
- The Request is broadcast too, so that any server that was not chosen hears it, and frees its
  offered address if it was holding it.
- An address is leased, not given away. A client renews with the same server at half the lease
  (T1), asks any server at 87.5% (T2), and drops the address when the lease expires.
- Routers do not forward broadcasts, so a client on another LAN needs a relay. The relay (a Linux
  host on LAN A here) sends the request on to the server as a unicast packet.
- The relay writes its own LAN address into giaddr. The server uses it to choose the pool and to
  know where to send the answer.
- A reservation ties an address to a client's MAC address. Keep it outside the pool, so the pool
  can never give it to another machine.
- DHCP has no way to check who a server is, so a rogue server can hand out a false gateway. DHCP
  snooping on switches defends against that.
- In this lab you gave pc3 a lease on the server's own LAN, set up a relay so that pc1 could get
  one across the router, and reserved an address for pc2.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DORA | The four messages of a first lease: Discover, Offer, Request, Acknowledge | The four messages: Discover, Offer, Request, Acknowledge (DORA) |
| Lease | An address lent to a client for an agreed time | Leases, T1 and T2, and reservations |
| T1 (renewal time) | Half the lease by default; the client asks its own server to renew | Leases, T1 and T2, and reservations |
| T2 (rebinding time) | 87.5% of the lease by default; the client asks any server | Leases, T1 and T2, and reservations |
| Option | A numbered setting after the DHCP header, such as the mask (1) or the router (3) | The four messages: Discover, Offer, Request, Acknowledge (DORA) |
| Pool | The range of addresses a server hands out on one subnet | Part 3 — The same address every time |
| Reservation | An address the server always gives to one client, recognized by its MAC address | Part 3 — The same address every time |
| Relay agent | Hears DHCP broadcasts on a LAN and forwards them to the server as unicast | DHCP relays (giaddr) and rogue servers |
| giaddr | The header field where the relay writes its own address on the client's LAN | DHCP relays (giaddr) and rogue servers |
| Rogue DHCP server | A server nobody authorized, which can hand out a false router or name server | DHCP relays (giaddr) and rogue servers |
| DHCP snooping | A switch feature that lets only trusted ports send server messages | What if someone else answers? |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-dhcp-frr
```

## Further consideration

1. A building has 40 LANs and two DHCP servers in a data center. How many relays do you configure,
   where, and what happens to every LAN if the link to the data center fails mid-lease?
2. Leases here last 10 minutes. What are the trade-offs between a short lease and a long one, for
   a guest Wi-Fi network and for an office of desktops?
3. Why might two DHCP servers on the same LAN be deliberate rather than a mistake, and what has to
   be true of their pools for it to work?
4. A reservation keys on the MAC address. Phones and laptops now randomize their MAC per network.
   What does that break, and what could a server use instead?

## Reference

- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html): DHCP, the DORA exchange, leases, T1 and T2, giaddr and relay agents (Parts 1 and 2). [§4.3.2](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.3.2): which fields a `DHCPREQUEST` carries in each client state (Part 1). [§4.3](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.3), Table 3: a server sets `hops` to 0 in DHCPOFFER, DHCPACK and DHCPNAK (Part 2, the hops note)
- [RFC 2132](https://www.rfc-editor.org/rfc/rfc2132.html): DHCP options, including mask (1), router (3) and lease time (51) (Part 1)
- [RFC 1542](https://www.rfc-editor.org/rfc/rfc1542.html): BOOTP relay agents (Part 2). [§4.1](https://www.rfc-editor.org/rfc/rfc1542.html#section-4.1): relay agent rules, giaddr and the hops limit (Part 2)
- [RFC 3046](https://www.rfc-editor.org/rfc/rfc3046.html) and [RFC 3527](https://www.rfc-editor.org/rfc/rfc3527.html): Relay Agent Information (Option 82) and Link Selection (Part 2)
- [RFC 951](https://www.rfc-editor.org/rfc/rfc951.html): BOOTP, September 1985, the UDP ports 67 and 68 (Part 1)
- [RFC 7844](https://www.rfc-editor.org/rfc/rfc7844.html): anonymity profiles for DHCP clients, MAC randomization (Further consideration)
- [dnsmasq(8) manual](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `dhcp-range`, `dhcp-host`, `dhcp-option`, `dhcp-relay` (Part 2); addresses chosen from a hash of the client's MAC, `--no-ping`, the lease file and `dhcp-host` (Part 3 fold)
- [BusyBox udhcpc](https://busybox.net/downloads/BusyBox.html#udhcpc): `-n`, `-q`, `-t`, `-T` (Part 1); `udhcpc --help` on the lab hosts shows the defaults, 3 discovers and 5 seconds
- [Cisco, Operate and Troubleshoot DHCP Snooping (Catalyst 9000)](https://www.cisco.com/c/en/us/support/docs/ip/dynamic-host-configuration-protocol-dhcp-dhcpv6/217055-operate-and-troubleshoot-dhcp-snooping.html): trusted ports, the binding table and Option 82 insertion (Part 3 fold)
- Ralph Droms, ["Dynamic Host Configuration Protocol"](https://www.rfc-editor.org/rfc/rfc2131.html), RFC 2131, March 1997: §1.6, the design goal of no server on each subnet; §2.2, leases and the Gray and Cheriton paper the term comes from (Concepts fold); the author and date (Introduction); §4.4.5, the T1 and T2 defaults and their random fuzz; §7, security considerations and unauthorized servers (Concepts)
