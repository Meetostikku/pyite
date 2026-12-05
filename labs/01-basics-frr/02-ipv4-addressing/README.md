# IPv4 addresses, subnets and gateways

## Scenario

A small office has one local area network (LAN), LAN A, with three PCs, a switch (`sw1`) and a router (`r1`). The
router connects LAN A to the server's LAN, and to a new LAN C that has just been cabled.

Three things are wrong today. `pc3` is brand new and has no address. `pc1` and `pc2` can talk to
each other, but neither reaches the server. And nobody has worked out the addressing for LAN C.
You'll fix all of it, and learn how a computer decides where to send every packet.

| Node | Role | Addresses |
|---|---|---|
| `pc1`, `pc2`, `pc3` | PCs on LAN A | `192.168.10.11`, `.12`, `.13` (pc3 not set up yet) |
| `sw1` | a switch: connects LAN A's four cables into one LAN | none needed |
| `r1` | router (FRR) | eth1 `192.168.10.1/24` (LAN A); eth2 `192.168.20.1/24` (server LAN); eth3 `192.168.30.1/26` (LAN C) |
| `server` | a server on its own LAN | `192.168.20.10/24` |
| `labc` | the first host on LAN C | not set up yet |

## Concepts for this lab

Every task in this lab comes back to three mechanisms: how a prefix length splits an Internet
Protocol version 4 (IPv4) address into a network part and a host part, how a host uses its routing
table to decide whether a destination is local or remote, and how the Address Resolution Protocol
(ARP) finds the next-hop Media Access Control (MAC) address. For the full background and binary
walkthroughs, see `basics-reading-addressing-arp`.

### CIDR prefixes, subnet masks and reserved addresses

An IPv4 address is 32 bits written as four 8-bit decimal octets (`0`–`255`). Under Classless
Inter-Domain Routing (CIDR, Request for Comments, RFC, 4632), a **prefix length** like `/26` marks
how many leading bits identify the **network**; the remaining $32 - p$ bits identify individual
**hosts** on that network. The **subnet mask** writes the same split as `1`s for network bits and
`0`s for host bits (`/24` = `255.255.255.0`, `/26` = `255.255.255.192`, `/27` = `255.255.255.224`).

A host finds its own subnet by computing a **bitwise AND** of its IPv4 address and its subnet mask:
every network bit is kept and every host bit becomes `0`. Two addresses belong to the same subnet
if and only if their masked network addresses match. For example, with a `/26` mask (block size
$2^{32 - 26} = 64$), `10.5.0.70` and `10.5.0.120` both land in `10.5.0.64/26` (`.64` to `.127`),
whereas `10.5.0.130` lands in `10.5.0.128/26` and requires a router.

Every ordinary subnet reserves two addresses: all-zeros host bits for the **network address**
(identifying the subnet itself), and all-ones host bits for the **directed broadcast** address
(reaching every host on that subnet). That leaves $2^{32 - p} - 2$ usable host addresses—so a `/24`
holds 254 hosts and a `/26` holds 62. The only exception is a `/31` point-to-point router link,
where RFC 3021 allows both addresses to be assigned because neither network nor broadcast addresses
are needed between two routers.

All addresses in this lab come from **RFC 1918 private space** (`10.0.0.0/8`, `172.16.0.0/12`,
`192.168.0.0/16`). These blocks were reserved so organizations could number internal networks
freely without exhausting public IPv4 addresses; Internet routers drop them, so reaching the public
Internet requires Network Address Translation (NAT).

### Host routing: connected routes vs the default gateway

Configuring an IPv4 address and prefix on a Linux interface (`ip addr add`) automatically installs
a **connected** (on-link) route in the kernel routing table for that subnet. In `ip route` output,
that line looks like `192.168.10.0/24 dev eth1 proto kernel scope link src 192.168.10.13`: `proto
kernel` means the operating system created it from the interface address, `scope link` means
destinations in that range sit directly on `eth1`, and `src` is the source IP stamped on outbound
packets.

Configuring a **default gateway** (`ip route replace default via <gw>`) adds a `0.0.0.0/0`
catch-all route pointing to a router on that same subnet (RFC 1122 §3.3.1). Whenever the host sends
a packet, it compares the destination IP against every route in its table and picks the **longest
matching prefix** (most specific mask):

- **Matches the connected subnet ("near"):** the destination is on the same LAN. The host resolves
  the destination's own IPv4 address with ARP and sends the Ethernet frame directly to its MAC.
- **Falls through to `default` ("far"):** the destination is on another network. The host leaves
  the IPv4 destination untouched, resolves the **default gateway's** IPv4 address with ARP, and
  sends the Ethernet frame to the router's MAC.

Because the host must ARP for its gateway, the gateway IP **must** lie inside the host's own
subnet; a gateway on another subnet is unreachable. Equally, the host's own prefix length defines
what counts as "near". If a host is mistakenly given `/16` instead of `/24`, its connected route
expands to cover neighbouring subnets, so it treats remote servers as local and broadcasts ARP
requests that never cross the router.

### ARP, neighbour states and Address Conflict Detection

**ARP** (RFC 826) translates an IPv4 address on the local LAN into a 48-bit MAC address. The sender
broadcasts an ARP Request to Ethernet destination `ff:ff:ff:ff:ff:ff` ("who has IP X? tell IP Y"),
and only the owner replies with a unicast ARP Reply carrying its MAC.

Linux caches answers in its neighbour table (`ip neigh`): a confirmed entry is `REACHABLE` and
later ages to `STALE`. If nobody answers—for instance, because the gateway IP does not exist or the
host is ARPing for an off-subnet server—the entry stays `INCOMPLETE` and then becomes `FAILED`,
which immediately tells you that Layer 2 resolution broke before the packet ever left the host.

Before assigning a new IPv4 address, a host can run **IPv4 Address Conflict Detection (ACD, RFC
5227)** by broadcasting an **ARP Probe** (`arping -D`) with its Sender Protocol Address set to
`0.0.0.0` and Target Protocol Address set to the candidate IP. Using `0.0.0.0` ensures other hosts do
not overwrite their ARP caches if the address is already in use; any reply proves a conflict.

## Before you start

- `basics-packets-frr`: the layers of a packet, Media Access Control (MAC) and Internet Protocol (IP) addresses, reading a capture.

You'll configure the hosts with three Linux commands:

| To | Command |
|---|---|
| see addresses | `ip addr` (or `ip -br addr` for one line each) |
| add or remove an address | `ip addr add 192.168.10.13/24 dev eth1`, `ip addr del … dev eth1` |
| see and set the gateway | `ip route`, `ip route replace default via <gateway>` |

Every host also has an `eth0` with a `172.20.20.x` address. That's the lab's management network,
which lets the interface talk to the nodes. Ignore it: the lab's traffic all uses `eth1`.

## Part 1 — What an address and a prefix say

### The idea

An IPv4 address is 32 bits. Nobody wants to read 32 ones and zeros, so they're written as four
groups of 8 bits, each turned into an ordinary number. Eight bits can count from 0 to 255, which is
why no part of an address is ever bigger than 255.

An address has two parts: the first
part names the **network**, and the rest names one **host** on it. The **prefix length** after the
slash says where the split is.

It's like a street address. `192.168.10.12/24` means "the first 24 bits are the street, the last 8
are the house number". Everyone whose first 24 bits match lives on the same street, and they can
knock on each other's doors directly.

| | `192.168.10.12/24` |
|---|---|
| Network (street) | `192.168.10` → the subnet `192.168.10.0/24` |
| Host (house) | `.12` |
| First and last addresses | `192.168.10.0` names the network itself; `192.168.10.255` is **broadcast**, "everyone on the street" |
| Usable for hosts | `.1` to `.254`, 254 addresses |
| The same thing as a mask | `/24` = `255.255.255.0` |

```mermaid
block-beta
  columns 4
  A["192"] B["168"] C["10"] D["12"]
  N["network: 24 bits"]:3 H["host: 8"]:1
```

### Seeing the split in binary

Computers don't see dots, only bits. Here's `192.168.10.12/24` the way the computer holds it, with
the `/24` marking where the network part ends:

```text
address   192      .168      .10       .12
          11000000  10101000  00001010 | 00001100
          <------ network: 24 bits ----> <host: 8>
mask      11111111  11111111  11111111 | 00000000   = 255.255.255.0
```

The **mask** is the prefix length written another way: one bit for each network bit, then zeros.
`/24` is 24 ones, which comes out as `255.255.255.0`. You'll see both forms: Linux and most routers
show `/24`, Windows shows `255.255.255.0`.

To find which network an address is on, keep the network bits and set every host bit to zero.
Two addresses are on the same subnet if that gives the same answer for both. A worked example,
with addresses that aren't in this lab:

| Hosts | With `/24` | With `/16` |
|---|---|---|
| `10.1.5.9` | network `10.1.5.0` | network `10.1.0.0` |
| `10.1.7.20` | network `10.1.7.0` | network `10.1.0.0` |
| Same subnet? | **no**: they need a router between them | **yes**: they can talk directly |

The same two addresses are neighbours or strangers depending only on the prefix length. Keep that
in mind for Part 3.


<details class="deeper"><summary>Going deeper: private addresses</summary>

Every address in this lab is **private** (Request for Comments (RFC) 1918): `10.0.0.0/8`, `172.16.0.0/12` and
`192.168.0.0/16` are set aside for anyone to use inside their own networks, and are never routed on
the public Internet. That's why your home router can use `192.168.1.x` and so can your neighbour's.
To reach the Internet, a router translates them to a public address (Network Address Translation (NAT), in `services-nat`).

</details>

**Predict:** once you give `pc3` the address `192.168.10.13/24`, can it ping `pc1` (`192.168.10.11`)
straight away? What about `server` (`192.168.20.10`) before you add the gateway?

**Task 1.** Give `pc3` the address `192.168.10.13/24` and `r1` as its gateway, then ping the
server:

```bash on:pc3
ip addr add 192.168.10.13/24 dev eth1
ip route replace default via 192.168.10.1
ping -c3 192.168.20.10
```

### What happened

`ip route` on `pc3` now shows two routes:

```text
default via 192.168.10.1 dev eth1
192.168.10.0/24 dev eth1 proto kernel scope link src 192.168.10.13
```

Adding the address created the second route by itself: "the whole of `192.168.10.0/24` is right
here on `eth1`". Read its fields left to right: `dev eth1` is the outgoing interface, `proto kernel`
means the Linux kernel installed it automatically from the interface address, `scope link` means
those destinations are directly reachable on this wire (no router needed), and `src 192.168.10.13`
is the source IP `pc3` stamps on packets using this route. The first line (`default via
192.168.10.1 dev eth1`) is the one you added: "for anything else, hand it to `192.168.10.1`". Every
host decision in this lab comes down to these two lines.

## Part 2 — Near or far?

### The idea

Before sending anything, a host asks one question: **is the destination on my own subnet?**

- **Yes, it's near:** send it straight to the destination.
- **No, it's far:** send it to the **gateway**, the router, and let it deal with the rest.

For example, `pc1` is `192.168.10.11/24`. A packet for `pc2`, `192.168.10.12`, starts with the same
24 bits, so it's near. A packet for the server, `192.168.20.10`, differs in the third number, so
it's far and goes to the gateway. A host never needs to know where the server is. It only needs to
know that the server is *not here*, and who to hand the packet to.

The **gateway** (or default gateway) is a router on the host's own subnet. It's the way out, like
the front door of a house: everything that leaves goes through it. That's why a gateway address
must always be on the host's own subnet. A host can't use a door it can't reach.

```mermaid
flowchart TD
  A["Packet for 192.168.20.10"] --> B{"Same subnet as me?<br/>(compare using my prefix length)"}
  B -- "yes: near" --> C["ARP for the destination itself"]
  B -- "no: far" --> D["ARP for my gateway"]
  C --> E["Send the frame to the destination's MAC"]
  D --> F["Send the frame to the gateway's MAC"]
```

Either way, the frame needs a MAC address (`basics-packets-frr`). To find it, the host uses **Address Resolution Protocol (ARP)**: it
broadcasts "who has 192.168.10.12? tell 192.168.10.11", and the owner replies with its MAC. The
host remembers the answer for a few minutes.

```show
title: ARP, then the ping
text: pc1 broadcasts its question to the whole LAN. Only pc2 answers, and only then can the ping go.
simulate:
  - {from: pc1, to: sw1, label: "ARP: who has .12?", color: "#1c7ed6"}
  - {from: sw1, to: pc2, label: "who has .12?", at: 0.7, color: "#1c7ed6"}
  - {from: sw1, to: pc3, label: "who has .12?", at: 0.7, color: "#1c7ed6"}
  - {from: sw1, to: r1, label: "who has .12?", at: 0.7, color: "#1c7ed6"}
  - {path: [pc2, sw1, pc1], label: "ARP: .12 is at aa:c1:…", at: 1.6, color: "#2b8a3e"}
  - {path: [pc1, sw1, pc2], label: "ICMP echo", at: 3, color: "#e8590c"}
```

### See it

`pc1` reaches `pc2` fine, but not the server. Run **pc1 pings pc2** and **pc1 pings the server**
from the **Tests** panel, or:

```bash on:pc1
ping -c2 192.168.10.12
ping -c2 192.168.20.10
ip route
ip neigh
```

**Predict:** `pc1` reaches its neighbour but nothing beyond LAN A. Which of the two decisions
above is going wrong?

Now capture on the `pc1`–`sw1` link with the filter `arp` and ping the server again.

**Task 2.** Make `pc1` reach the server.

### What happened

The capture showed `pc1` asking the same question again and again, with no answer:

```text
aa:c1:ab:5e:37:36 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 192.168.10.254 tell 192.168.10.11
aa:c1:ab:5e:37:36 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 192.168.10.254 tell 192.168.10.11
```

`pc1`'s gateway was `192.168.10.254`, an address nobody on LAN A owns, and `ip neigh` showed it
`INCOMPLETE`. The near traffic worked because it never needs the gateway. So "my neighbours work
but nothing else does" points straight at the gateway.

## Part 3 — When the mask is wrong

### The idea

The prefix length is how a host decides near or far. Get it wrong and the host makes the wrong
decision, even with a perfect gateway.

**Predict:** `pc2` has the right gateway (`192.168.10.1`), but it can't reach the server either.
Compare its address with `pc1`'s:

```bash on:pc2
ip -br addr show eth1
ip route
```

```text
eth1   UP   192.168.10.12/16
192.168.0.0/16 dev eth1 proto kernel scope link src 192.168.10.12
```

Capture `arp` on the `pc2`–`sw1` link and run **pc2 pings the server** from the Tests panel.

**Task 3.** Make `pc2` reach the server, with a subnet that matches the rest of LAN A.

### What happened

With `/16`, `pc2` believed every `192.168.x.x` address was on its own LAN. The server,
`192.168.20.10`, fitted, so `pc2` treated it as *near* and broadcast ARP for the server itself:

```text
aa:c1:ab:c3:30:e1 > ff:ff:ff:ff:ff:ff, ARP, Request who-has 192.168.20.10 tell 192.168.10.12
```

The server is on a different LAN, so it never heard the question. Compare the two captures: `pc1`
asked for its **gateway** and got no answer, `pc2` asked for the **server** and got no answer.
That one difference tells you which setting is wrong.

```mermaid
sequenceDiagram
  participant P as pc2 (/16)
  participant S as sw1
  participant R as r1
  Note over P: thinks .20.10 is near
  P->>S: ARP: who has .20.10?
  S->>R: ARP: who has .20.10?
  Note over R: not my address — silent
```

## Part 4 — Subnetting by hand

### The idea

Subnetting means cutting a block of addresses into smaller subnets. A longer prefix leaves fewer
host bits, so a smaller block:

| Prefix | Mask | Addresses in the block | Usable hosts |
|---|---|---|---|
| /24 | 255.255.255.0 | 256 | 254 |
| /25 | 255.255.255.128 | 128 | 126 |
| /26 | 255.255.255.192 | 64 | 62 |
| /27 | 255.255.255.224 | 32 | 30 |
| /30 | 255.255.255.252 | 4 | 2 |

Here is one `/24` cut into four `/26` blocks of equal size. LAN C is the first:

```mermaid
block-beta
  columns 4
  A["1st /26<br/>LAN C"] B["2nd /26"] C["3rd /26"] D["4th /26"]
  N["192.168.30.0/24"]:4
```

Each block starts at a multiple of its size. The first address names the network, the last is the
broadcast, and everything between is usable. Two are always lost, which is why a `/26` holds 62
hosts, not 64.

### Working out a subnet, step by step

Subnetting questions all come down to the same four steps. Here they are for `10.1.1.70/27`, an
address from no particular network:

1. **Block size.** A `/27` leaves 32 − 27 = 5 host bits, and 5 bits count 2 × 2 × 2 × 2 × 2 = 32
   addresses. Or use the table above: a `/27` is 32 addresses.
2. **Where blocks start.** Blocks start at multiples of the block size in the last number: `.0`,
   `.32`, `.64`, `.96`, `.128` and so on.
3. **Which block holds the address.** `70` lies between `64` and `96`, so the network is
   `10.1.1.64/27`.
4. **The ends.** The broadcast is the last address before the next block: `.96` − 1 = `.95`.
   Hosts are everything between: `10.1.1.65` to `10.1.1.94`.

The same steps work for any prefix. Once the block size is bigger than 256 (shorter than `/24`),
the same counting happens in the third number instead of the fourth.

**Predict:** LAN C is `192.168.30.0/26`. Before you look anything up, what is its broadcast
address, and what is its last usable address?

**Task 4.** Configure `labc` with **the last usable address** of LAN C, the right prefix length,
and `r1` (`192.168.30.1`) as its gateway. Then ping the server from `labc`.

### What happened

A `/26` block holds 64 addresses, so LAN C runs from `192.168.30.0` to `192.168.30.63`. The network
is `.0`, the broadcast is `.63`, and the hosts are `.1` to `.62`. `r1` took the first usable address,
`labc` the last.

The next `/26`, `192.168.30.64/26`, starts right after. Laying subnets end to end like this is how a
network plan fits many LANs into one block without overlap.

### What if two hosts use the same address?

Someone typing an address by hand can pick one that's already taken. Then both hosts answer ARP,
and traffic goes to whichever answered last. Before using an address, you can ask the LAN whether
it's free:

```bash on:pc3
arping -D -c2 -I eth1 192.168.10.11
arping -D -c2 -I eth1 192.168.10.99
```

```text
Unicast reply from 192.168.10.11 [AA:C1:AB:5E:37:36]  0.550ms
Received 1 response(s)
...
Received 0 response(s)
```

`.11` answered, so it's in use (by `pc1`), while `.99` is free. That's **duplicate address
detection** (RFC 5227 ARP Probe, sent from `0.0.0.0` so it doesn't disturb existing caches), and
Dynamic Host Configuration Protocol (DHCP) servers and clients do the same check before handing out
or using an address. The next lab (`basics-ethernet-arp-frr`) looks inside Ethernet frames and ARP in
detail, and `basics-dhcp-frr` hands out addresses automatically.

## Implementation notes

- `sw1` is a Linux bridge: one virtual switch joining four cables. It needs no addresses, because
  a switch forwards frames by MAC address and never looks at IP. The switching module explains how
  it learns where each MAC lives.
- The hosts are Linux, so the commands are `ip addr` and `ip route`. Windows (`ipconfig`, `route
  print`) and macOS (`ifconfig`, `netstat -rn`) show the same two facts: address with prefix, and
  default gateway.
- `r1` replies to ARP only for its own addresses. Some routers can answer for addresses behind
  them ("proxy ARP"), which can hide a wrong mask. `r1` runs FRR, which leaves ARP to the Linux
  kernel, and the kernel only does that when `net.ipv4.conf.<interface>.proxy_arp` is `1`. It's `0`
  here, the default.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-ipv4-addressing-frr
```

## Further consideration

1. `pc2`'s `/16` mask broke its traffic to the server. What would the same mistake do to traffic
   from the server *to* `pc2`, and why is the failure one-sided?
2. A router with proxy ARP turned on would have "fixed" `pc2` without anyone noticing. Why might
   that be a bad thing in a real network?
3. You're given `10.20.0.0/22` for four LANs of 200 hosts each. Lay out the subnets. What's left
   for point-to-point links between routers, which need only two addresses?
4. Why does every subnet "waste" two addresses, and why does a `/31` (RFC 3021) get away without
   doing so on a link between two routers?

## Reference

- [RFC 791 §2.3](https://www.rfc-editor.org/rfc/rfc791#section-2.3): IPv4 addresses (Part 1)
- [RFC 4632](https://www.rfc-editor.org/rfc/rfc4632): CIDR, prefix lengths and aggregation (Parts 1 and 4)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): private address space (Part 1)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP (Parts 2 and 3)
- [RFC 1122 §3.3.1](https://www.rfc-editor.org/rfc/rfc1122#section-3.3.1): how a host chooses between direct delivery and a gateway (Parts 2 and 3)
- [RFC 5227](https://www.rfc-editor.org/rfc/rfc5227): IPv4 address conflict detection (Part 4)
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): /31 prefixes on point-to-point links (Discussion)
