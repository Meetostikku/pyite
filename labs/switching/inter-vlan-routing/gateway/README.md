# A gateway for each VLAN

## Introduction

**The problem.** A virtual LAN (VLAN) keeps one group of hosts apart from another on the same
switch. Sooner or later, though, the groups need to reach each other.

**Why VLANs need a router.** Each VLAN is its own broadcast domain: a broadcast sent in it reaches
the ports of that VLAN and no others. Each VLAN also has its own Internet Protocol (IP) subnet. Here
VLAN 10 is `192.168.10.0/24` and VLAN 20 is `192.168.20.0/24`.

A host finds a neighbor's Media
Access Control (MAC) address with an Address Resolution Protocol (ARP) broadcast. That broadcast
never leaves the VLAN, so `pc1` can't ARP for `pc2`. And `sw1` never bridges a frame from `vlan10`
into `vlan20`.

To move packets between VLANs you need a **Layer 3 router**: a device with an
interface and an IP address inside *each* VLAN.

**Where it came from.** The rules this lab uses are older than the VLAN standard. How a host decides between
sending straight to a neighbor and sending to a gateway was written down in Request for Comments
(RFC) 1122, Requirements for Internet Hosts, in October 1989
([RFC 1122 §3.3.1.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1.1)). What a router
does to each packet on the way through is in RFC 1812, Requirements for IP Version 4 Routers, from
June 1995 ([RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html#section-1)). The story of VLANs
themselves is in `switching-vlans-access`.

**Where this lab fits.** This is the first of three labs on routing between VLANs, after the VLAN
series (`switching-vlans-access` to `switching-vlans-native`). Here a router has one cable into each
VLAN, and you find out why the PCs still can't use it. The next lab, `router-on-a-stick`, carries
both VLANs to the router on one cable, and `irb` moves the router into the switch.

## Before you start

- `switching-vlans-access`: a virtual LAN (VLAN) is a separate local area network (LAN) on the
  same switch, and an access port puts a host into one VLAN.
- The network basics module: Internet Protocol (IP) addresses with a subnet mask, Media Access
  Control (MAC) addresses, and how the Address Resolution Protocol (ARP) finds a neighbor's MAC
  address.

No routing knowledge is assumed.

## Scenario

Sales (VLAN 10) and Engineering (VLAN 20) are on separate VLANs on `sw1`. They are two LANs
sharing one switch, as you built in `switching-vlans-access`. Now Sales
needs Engineering's test server. A router, `r1`, already has one cable into each VLAN, but `pc1`
still can't reach `pc2`. Your job: find out why, and fix it on the PCs.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
<!-- only: srl -->
| `pc1` | Sales PC | 10 | `192.168.10.11/24` | sw1 e1-1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24` | sw1 e1-2 |
| `r1` | Linux router | 10 and 20 | eth1 `192.168.10.1/24`, eth2 `192.168.20.1/24` | sw1 e1-3, e1-4 |
| `sw1` | Nokia SR Linux switch | | no addresses | |
<!-- /only -->
<!-- only: frr -->
| `pc1` | Sales PC | 10 | `192.168.10.11/24` | sw1 eth1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24` | sw1 eth2 |
| `r1` | Linux router | 10 and 20 | eth1 `192.168.10.1/24`, eth2 `192.168.20.1/24` | sw1 eth3, eth4 |
| `sw1` | Linux bridge switch (on an FRR node) | | no addresses | |
<!-- /only -->

<!-- only: srl -->
`sw1` keeps each VLAN in its own bridge, a *mac-vrf* in SR Linux terms: `vlan10` holds e1-1 and
e1-3, `vlan20` holds e1-2 and e1-4.
<!-- /only -->
<!-- only: frr -->
`sw1` is one VLAN-aware Linux bridge, `br0`: `eth1` and `eth3` are access ports in VLAN 10, `eth2`
and `eth4` in VLAN 20.
<!-- /only -->

## Concepts for this lab

This lab rests on three ideas: why VLANs need a router (the Introduction), how a host decides where
to send a packet, and what a router changes on the way through. The two Parts below show each one on the running lab.
For the full picture, see `switching-reading-ethernet-vlans`.

**Near or far? The host decides.** Every time a host sends
an IP packet, it compares the destination address with its own address and subnet mask (Request for
Comments (RFC) [1122](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1.1) §3.3.1.1):

- **Near (same subnet):** the host ARPs for the destination itself and sends the Ethernet frame
  straight to that host's MAC address.
- **Far (another subnet):** the host uses its **default gateway**, the `default via ...` line in its
  routing table. It ARPs for the *gateway's* IP address on its own LAN and addresses the frame to
  the gateway's MAC. The remote host's IP address stays in the IP header.

A host with no default route has nowhere to send a far packet. **Near or far?** below lets you
predict what it does then.

**A router rewrites the frame, not the packet.** A router takes the packet out of
the Ethernet frame it arrived in, and sends it on in a new frame on the other LAN. It removes the received link layer header, modifies
the IP header, and adds a new link layer header
([RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html#section-1) §1).

The IP source and
destination addresses stay the same from end to end. MAC addresses are only good for one LAN hop.
**The router in the middle** walks through each step after you have seen it in a capture.

Routing must also work in **both directions**. `pc2` needs its own default gateway
(`192.168.20.1`), or it has no route for the Internet Control Message Protocol (ICMP) echo reply.

<!-- only: srl -->
**One bridge per VLAN in SR Linux.** A Linux bridge can put all VLANs into one VLAN-aware bridge.
Nokia SR Linux instead creates a separate `mac-vrf` network instance per VLAN (`vlan10`,
`vlan20`).
Each has its own MAC table and its own list of bridged subinterfaces (a subinterface is a slice of a
port; the fold below shows how the pieces fit).
<!-- /only -->
<!-- only: frr -->
**One bridge, many VLANs.** `sw1` puts every port into one VLAN-aware Linux bridge, `br0`, and
gives each port a VLAN membership; `bridge vlan show` lists them. The bridge keeps one MAC table,
and each entry carries its VLAN. So the same MAC address can be learned in VLAN 10 and in VLAN 20,
on different ports, without conflict.
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: how sw1 is built in SR Linux</summary>
<!-- /only -->
<!-- only: frr -->
Some switches, Nokia SR Linux for one, build each VLAN as a
separate bridge instead; the forwarding result is the same. FRR, the routing suite on this node,
isn't involved: the Linux kernel does the switching.
<!-- /only -->

<!-- only: srl -->
SR Linux describes a switch in three layers, and this lab's start-up config uses all three:
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: how sw1 is built as a Linux bridge</summary>
<!-- /only -->

<!-- only: srl -->
1. **Interface**: the physical port, `ethernet-1/1`. `vlan-tagging true` lets it hold
   subinterfaces that match on VLAN tags.
2. **Subinterface**: a slice of the port, `ethernet-1/1.0`. `type bridged` makes it a switch port
   (as opposed to `routed`, which would give it an IP address). `vlan encap untagged` says it takes
   the frames that arrive without a tag.
3. **Network instance**: a `mac-vrf` named `vlan10` that lists its member subinterfaces. Each
   mac-vrf has its own bridge table (MAC table) with learning and aging (300 s by default), so it
   behaves like a separate switch.
<!-- /only -->
<!-- only: frr -->
`sw1` is an FRR node, but switching is entirely the Linux kernel's job. Its bridge `br0` has VLAN
filtering on, and each port is a member of one VLAN with that VLAN as its Port VLAN ID (PVID) and
sent untagged: an access port in 802.1Q terms. Nothing in this lab sends a tag; the VLAN is simply
the PVID each port stamps on the frames it receives.
<!-- /only -->

<!-- only: srl -->
Notice that nothing in this lab sends a tag: every port is untagged, and the "VLAN" is simply
which mac-vrf a port's subinterface belongs to.
<!-- /only -->
<!-- only: frr -->
The bridge keeps one forwarding database (FDB) keyed by (MAC, VLAN), with learning and 300-second
aging by default. `bridge fdb show br br0` lists learned entries with `vlan 10` or `vlan 20` on
them; `r1`'s two MACs appear once each, in the VLAN of the port they were learned on.
<!-- /only -->

<!-- only: srl -->
On a Linux bridge, the same thing would be one
bridge with VLAN filtering and a Port VLAN ID (PVID) per port. Both are valid ways to build 802.1Q
VLANs: the standard describes behavior, not configuration.

You can read sw1's learned MACs per instance with
`show network-instance vlan10 bridge-table mac-table all`, the command the next labs use.

SR Linux also watches for MAC addresses that move between ports too often in a short window. This
**MAC duplication detection** is on by default: more than 5 moves in 3 minutes. By default it then
stops learning that address, so a MAC address that keeps moving, as in a loop, is no longer relearned.
<!-- /only -->
<!-- only: frr -->
On Nokia SR Linux the same switch would be two `mac-vrf` network instances, one per VLAN, each with
its own MAC table (the SR Linux version of this lab is built that way). The frames that leave each
port are identical; only the way the switch is described differs.
<!-- /only -->

</details>

## Near or far?

A VLAN is a separate LAN, and each LAN gets its own IP subnet. A switch only
forwards frames inside a VLAN, so nothing on `sw1` connects 10 to 20. Something has to *route*
between them: take a packet off one LAN and put it on another.

Before sending, every host asks one question: **is the destination on my own subnet?** It compares
the destination address with its own address and mask.

```mermaid
flowchart TD
  A[pc1 sends to 192.168.20.12] --> B{In 192.168.10.0/24?}
  B -- yes --> C[ARP for the destination itself]
  B -- no --> D{Default gateway?}
  D -- yes --> E[ARP for the gateway, send it there]
  D -- no --> F[Network unreachable]
```

If the destination is near, the host finds its MAC address with ARP and sends the frame straight
to it. If it's far, the host hands the frame
to its **default gateway**, a router on its own LAN. ARP is a broadcast, so it never leaves the VLAN.
That's why `pc1` can't simply ask for `pc2`'s MAC address.

**Predict.** `pc1` has no default gateway yet. What does a ping to `pc2` say: a timeout, or
something else?

```bash on:pc1
ip route
ping -c 2 -W 1 192.168.20.12
```

`pc1` doesn't even try: `ping: connect: Network unreachable`. Its only lab route is its own subnet
(`192.168.10.0/24 dev eth1`); the `172.20.20.0/24 dev eth0` line is the lab's management network,
which you can ignore. There is no default route, so it has nowhere to send the packet.

Here is the near-or-far question played out on the lab, once for a near address and once for a far
one.

<!-- only: srl -->
```show
title: pc1 asks "near or far?" before every packet
text: Simulated. pc1 has an address and mask but no default gateway yet.
start:
  ports:
    sw1:e1-1: "VLAN 10"
    sw1:e1-3: "VLAN 10"
    sw1:e1-2: {text: "VLAN 20", tone: warn}
    sw1:e1-4: {text: "VLAN 20", tone: warn}
simulate:
  - caption: pc1 pings 192.168.10.1. That's inside 192.168.10.0/24, so it's near, and pc1 broadcasts an ARP request for it. The broadcast stays in VLAN 10, so only r1's eth1 hears it.
    send:
      - {path: [pc1, sw1, r1], label: "ARP: who has .10.1?", color: "#1c7ed6"}
      - {from: sw1, to: pc2, label: "ARP broadcast", color: "#1c7ed6", at: 0.7, drop: "port in VLAN 20"}
  - caption: r1 answers with eth1's MAC, and pc1 sends the ping straight to it. A near destination needs no router.
    send:
      - {path: [r1, sw1, pc1], label: "ARP reply", color: "#2b8a3e"}
      - {path: [pc1, sw1, r1], label: "ICMP echo", color: "#e8590c", at: 1.6}
  - caption: Now pc1 pings 192.168.20.12. That's outside its subnet, so it's far, and the only way to reach a far address is a gateway. pc1 has none, so its kernel refuses at once with Network unreachable. Not one frame leaves pc1.
    ports: {pc1:eth1: {text: "no route", tone: bad}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: pc1 asks "near or far?" before every packet
text: Simulated. pc1 has an address and mask but no default gateway yet.
start:
  ports:
    sw1:eth1: "VLAN 10"
    sw1:eth3: "VLAN 10"
    sw1:eth2: {text: "VLAN 20", tone: warn}
    sw1:eth4: {text: "VLAN 20", tone: warn}
simulate:
  - caption: pc1 pings 192.168.10.1. That's inside 192.168.10.0/24, so it's near, and pc1 broadcasts an ARP request for it. The broadcast stays in VLAN 10, so only r1's eth1 hears it.
    send:
      - {path: [pc1, sw1, r1], label: "ARP: who has .10.1?", color: "#1c7ed6"}
      - {from: sw1, to: pc2, label: "ARP broadcast", color: "#1c7ed6", at: 0.7, drop: "port in VLAN 20"}
  - caption: r1 answers with eth1's MAC, and pc1 sends the ping straight to it. A near destination needs no router.
    send:
      - {path: [r1, sw1, pc1], label: "ARP reply", color: "#2b8a3e"}
      - {path: [pc1, sw1, r1], label: "ICMP echo", color: "#e8590c", at: 1.6}
  - caption: Now pc1 pings 192.168.20.12. That's outside its subnet, so it's far, and the only way to reach a far address is a gateway. pc1 has none, so its kernel refuses at once with Network unreachable. Not one frame leaves pc1.
    ports: {pc1:eth1: {text: "no route", tone: bad}}
```
<!-- /only -->

```quiz
question: "pc1 (192.168.10.11/24, no default gateway) pings 192.168.20.12. Why does it fail with 'Network unreachable' rather than a timeout?"
choices:
  - text: "pc1 has no route for a far address, so its kernel gives up before sending anything"
    correct: true
    why: "192.168.20.12 is outside 192.168.10.0/24, and pc1's only route is its own subnet. With no route there is no frame to send, so the error is immediate."
  - text: "pc1 sends an ARP request for 192.168.20.12, and nobody answers"
    why: "Then you'd see a timeout or 'Destination Host Unreachable' after a few seconds. pc1 only ARPs for near addresses, and this one is far."
  - text: "sw1 drops the packet because it's for another VLAN"
    why: "The packet never reaches sw1. The decision is made inside pc1, which has nowhere to send it."
```

## The router in the middle

`r1` has one address in each subnet, so it is on both LANs at once:

```bash on:r1
ip -br addr show eth1
ip -br addr show eth2
```

```vendors
junos:
  cmd: show interfaces terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

A packet from Sales to Engineering crosses the switch twice: up to `r1` in VLAN 10, back down in
VLAN 20.

<!-- only: srl -->
```show
title: Sales to Engineering through r1
text: The packet goes up to the router in VLAN 10 and comes back down in VLAN 20.
simulate:
  - caption: "pc1, 192.168.10.11, pings pc2, 192.168.20.12. pc2 is on another network, so pc1 addresses the frame to its gateway's MAC, r1's eth1 (192.168.10.1). The frame enters sw1 on e1-1, in VLAN 10."
    send:
      - from: pc1
        to: sw1
        label: "to r1's MAC · VLAN 10"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Destination MAC: r1 eth1, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 64}
        tag: [Destination MAC, Destination IP]
  - caption: "sw1 forwards it within VLAN 10, out of e1-3 to r1's eth1."
    send:
      - {from: sw1, to: r1, label: "VLAN 10", color: "#e8590c"}
  - caption: "r1 routes: 192.168.20.12 is on the network of its eth2. It builds a new frame with source MAC its eth2's and destination MAC pc2's, lowers the Time to Live (TTL) from 64 to 63, and sends it out of eth2 into VLAN 20."
    send:
      - from: r1
        to: sw1
        label: "from r1's MAC · VLAN 20"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: r1 eth2, Destination MAC: pc2's MAC, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 63}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Destination MAC, TTL]
  - caption: "sw1 forwards it within VLAN 20, out of e1-2 to pc2. The packet crossed sw1 twice: up to r1 in VLAN 10, back down in VLAN 20."
    send:
      - {from: sw1, to: pc2, label: "VLAN 20", color: "#e8590c"}
  - caption: "pc2's echo reply makes the same trip the other way: up to its gateway r1 (192.168.20.1) in VLAN 20, then back down to pc1 in VLAN 10."
    send:
      - path: [pc2, sw1, r1, sw1, pc1]
        label: "reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.20.12, Destination IP: 192.168.10.11}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Sales to Engineering through r1
text: The packet goes up to the router in VLAN 10 and comes back down in VLAN 20.
simulate:
  - caption: "pc1, 192.168.10.11, pings pc2, 192.168.20.12. pc2 is on another network, so pc1 addresses the frame to its gateway's MAC, r1's eth1 (192.168.10.1). The frame enters sw1 on eth1, in VLAN 10."
    send:
      - from: pc1
        to: sw1
        label: "to r1's MAC · VLAN 10"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Destination MAC: 02:00:00:00:01:01, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 64}
        tag: [Destination MAC, Destination IP]
  - caption: "sw1 forwards it within VLAN 10, out of eth3 to r1's eth1."
    send:
      - {from: sw1, to: r1, label: "VLAN 10", color: "#e8590c"}
  - caption: "r1 routes: 192.168.20.12 is on the network of its eth2. It builds a new frame with source MAC its eth2's and destination MAC pc2's, lowers the Time to Live (TTL) from 64 to 63, and sends it out of eth2 into VLAN 20."
    send:
      - from: r1
        to: sw1
        label: "from r1's MAC · VLAN 20"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source MAC: 02:00:00:00:01:02, Destination MAC: 02:00:00:00:00:12, Source IP: 192.168.10.11, Destination IP: 192.168.20.12, TTL: 63}
        new: [Source MAC, Destination MAC, TTL]
        tag: [Destination MAC, TTL]
  - caption: "sw1 forwards it within VLAN 20, out of eth2 to pc2. The packet crossed sw1 twice: up to r1 in VLAN 10, back down in VLAN 20."
    send:
      - {from: sw1, to: pc2, label: "VLAN 20", color: "#e8590c"}
  - caption: "pc2's echo reply makes the same trip the other way: up to its gateway r1 (192.168.20.1) in VLAN 20, then back down to pc1 in VLAN 10."
    send:
      - path: [pc2, sw1, r1, sw1, pc1]
        label: "reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.20.12, Destination IP: 192.168.10.11}
```
<!-- /only -->

**Task 1.** Give each PC its gateway: `192.168.10.1` for `pc1` and `192.168.20.1` for `pc2`. Both
need one, because the reply has to find its way back too.

```bash on:pc1
ip route replace default via 192.168.10.1
```

```bash on:pc2
ip route replace default via 192.168.20.1
```

**Predict.** When `pc1`'s ping reaches `pc2`, whose MAC address is the source of the frame, `pc1`'s
or `r1`'s? And the Time to Live (TTL) started at 64. What is it now?

Start a capture on `pc2`, then run **pc1 pings pc2 (Sales to Engineering)** in **Tests**:

```bash on:pc2
timeout 15 tcpdump -lnevi eth1 -c 1 icmp
```

```text
02:00:00:00:01:02 > 02:00:00:00:00:12, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 63, ...)
    192.168.10.11 > 192.168.20.12: ICMP echo request, id 274, seq 1, length 64
```

Read that `tcpdump` line field by field:

| Field | What it tells you |
|---|---|
| `02:00:00:00:01:02 > 02:00:00:00:00:12` | the rewritten Ethernet header: source `r1`'s `eth2` MAC, destination `pc2`'s MAC |
| `ethertype IPv4 (0x0800)` | the payload is IPv4 |
| `length 98` | 14-byte Ethernet header + 20-byte IP header + 64-byte ICMP message |
| `ttl 63` | one router lowered the original TTL of 64 |
| `192.168.10.11 > 192.168.20.12` | the end-to-end IP addresses, untouched |

Then run **pc1 traceroutes to pc2**. It shows one router on the way, `192.168.10.1`.

Traceroute
finds each router by sending probes with a TTL that starts at 1 and goes up by one each round. `r1`
lowers the first probe's TTL from 1 to 0, so it must drop it. It sends back an ICMP **Time
Exceeded** message from its own address: that's the `192.168.10.1` line. The next probe, with TTL
2, survives `r1` and reaches `pc2`. `pc2` answers, and traceroute stops.

### What happened

The IP addresses didn't change: the packet still says `192.168.10.11` to `192.168.20.12` from end to
end. The Ethernet header did. Here is what `r1` did, step by step ([RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1) §5.3.1 for the TTL):

1. It stripped the incoming Ethernet header. `pc1` had addressed it to `r1`'s MAC on VLAN 10,
   `02:00:00:00:01:01` (check `ip neigh` on `pc1`).
2. It looked up `192.168.20.12` in its routing table and picked the way out: `eth2`, in VLAN 20.
3. It lowered the TTL by 1, from `64` to `63`, and recalculated the IPv4 header checksum.
4. It wrapped the packet in a brand-new Ethernet header, from its eth2 MAC (`02:00:00:00:01:02`) to
   `pc2`'s MAC. It found `pc2`'s MAC with ARP, inside VLAN 20.

That rewrite is what routing is: the IP header travels, Ethernet headers are only for one hop.

```figure
type: stack
title: One packet from pc1 to pc2 through r1, hop by hop
layers:
  - {name: Ethernet, bytes: 14}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "pc1 → sw1 (VLAN 10)", values: {Ethernet: "pc1 → r1 eth1 MAC", IPv4: ".10.11→.20.12 · TTL 64"}}
  - {at: "sw1 → r1 (eth1)", values: {Ethernet: "pc1 → r1 eth1 MAC", IPv4: ".10.11→.20.12 · TTL 64"}}
  - {at: "r1 → sw1 (eth2)", values: {Ethernet: "r1 eth2 → pc2 MAC", IPv4: ".10.11→.20.12 · TTL 63"}}
  - {at: "sw1 → pc2 (VLAN 20)", values: {Ethernet: "r1 eth2 → pc2 MAC", IPv4: ".10.11→.20.12 · TTL 63"}}
```

Step through the whole ping with the headers in a table, including the two ARP exchanges that come
first, one in each VLAN.

<!-- only: srl -->
```show
title: One ping, two LANs, two Ethernet headers
text: Simulated. Both PCs now have gateways; the ARP caches start empty.
start:
  ports:
    sw1:e1-1: "VLAN 10"
    sw1:e1-3: "VLAN 10"
    sw1:e1-2: {text: "VLAN 20", tone: warn}
    sw1:e1-4: {text: "VLAN 20", tone: warn}
tables:
  "headers of the echo request":
    columns: [hop, Ethernet src · dst, IP src · dst, TTL]
    rows: []
simulate:
  - caption: 192.168.20.12 is far, so pc1 uses its gateway, 192.168.10.1. It ARPs for the gateway, not for pc2, inside VLAN 10, and r1's eth1 answers with 02:00:00:00:01:01.
    send:
      - {path: [pc1, sw1, r1], label: "ARP: who has .10.1?", color: "#1c7ed6"}
      - {path: [r1, sw1, pc1], label: "ARP reply", color: "#2b8a3e", at: 1.4}
  - caption: pc1 sends the echo request with the gateway's MAC as the Ethernet destination and pc2's address as the IP destination. sw1 bridges it inside VLAN 10, out of the port toward r1's eth1.
    send: [{path: [pc1, sw1, r1], label: "dst MAC r1 eth1", color: "#e8590c"}]
    tables: {"headers of the echo request": {set: [["pc1 · r1", "pc1 · r1 eth1", ".10.11 · .20.12", "64"]]}}
  - caption: r1 strips the Ethernet header, finds 192.168.20.0/24 on eth2, and lowers the TTL to 63. It doesn't know pc2's MAC yet, so it ARPs for 192.168.20.12 out of eth2, inside VLAN 20.
    send:
      - {path: [r1, sw1, pc2], label: "ARP: who has .20.12?", color: "#1c7ed6"}
      - {path: [pc2, sw1, r1], label: "ARP reply", color: "#2b8a3e", at: 1.4}
  - caption: r1 wraps the packet in a brand-new frame, source its eth2 MAC 02:00:00:00:01:02, destination pc2. That's the frame your tcpdump on pc2 showed, with ttl 63.
    send: [{path: [r1, sw1, pc2], label: "src MAC r1 eth2 · TTL 63", color: "#e8590c"}]
    tables: {"headers of the echo request": {set: [["r1 · pc2", "r1 eth2 · pc2", ".10.11 · .20.12", "63"]]}}
  - caption: pc2's reply is far too, so it goes to pc2's own gateway, 192.168.20.1, and back through r1 into VLAN 10. Without pc2's default route this is where the ping would fail.
    send: [{path: [pc2, sw1, r1, sw1, pc1], label: "echo reply", color: "#c2255c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: One ping, two LANs, two Ethernet headers
text: Simulated. Both PCs now have gateways; the ARP caches start empty.
start:
  ports:
    sw1:eth1: "VLAN 10"
    sw1:eth3: "VLAN 10"
    sw1:eth2: {text: "VLAN 20", tone: warn}
    sw1:eth4: {text: "VLAN 20", tone: warn}
tables:
  "headers of the echo request":
    columns: [hop, Ethernet src · dst, IP src · dst, TTL]
    rows: []
simulate:
  - caption: 192.168.20.12 is far, so pc1 uses its gateway, 192.168.10.1. It ARPs for the gateway, not for pc2, inside VLAN 10, and r1's eth1 answers with 02:00:00:00:01:01.
    send:
      - {path: [pc1, sw1, r1], label: "ARP: who has .10.1?", color: "#1c7ed6"}
      - {path: [r1, sw1, pc1], label: "ARP reply", color: "#2b8a3e", at: 1.4}
  - caption: pc1 sends the echo request with the gateway's MAC as the Ethernet destination and pc2's address as the IP destination. sw1 bridges it inside VLAN 10, out of the port toward r1's eth1.
    send: [{path: [pc1, sw1, r1], label: "dst MAC r1 eth1", color: "#e8590c"}]
    tables: {"headers of the echo request": {set: [["pc1 · r1", "pc1 · r1 eth1", ".10.11 · .20.12", "64"]]}}
  - caption: r1 strips the Ethernet header, finds 192.168.20.0/24 on eth2, and lowers the TTL to 63. It doesn't know pc2's MAC yet, so it ARPs for 192.168.20.12 out of eth2, inside VLAN 20.
    send:
      - {path: [r1, sw1, pc2], label: "ARP: who has .20.12?", color: "#1c7ed6"}
      - {path: [pc2, sw1, r1], label: "ARP reply", color: "#2b8a3e", at: 1.4}
  - caption: r1 wraps the packet in a brand-new frame, source its eth2 MAC 02:00:00:00:01:02, destination pc2. That's the frame your tcpdump on pc2 showed, with ttl 63.
    send: [{path: [r1, sw1, pc2], label: "src MAC r1 eth2 · TTL 63", color: "#e8590c"}]
    tables: {"headers of the echo request": {set: [["r1 · pc2", "r1 eth2 · pc2", ".10.11 · .20.12", "63"]]}}
  - caption: pc2's reply is far too, so it goes to pc2's own gateway, 192.168.20.1, and back through r1 into VLAN 10. Without pc2's default route this is where the ping would fail.
    send: [{path: [pc2, sw1, r1, sw1, pc1], label: "echo reply", color: "#c2255c"}]
```
<!-- /only -->

```quiz
question: "Only pc1 has a default gateway; pc2 has none. pc1 pings pc2. What happens?"
choices:
  - text: "The echo request reaches pc2, but pc2 has no route back to 192.168.10.11, so pc1 sees a timeout"
    correct: true
    why: "Routing has to work in both directions. pc2 receives the request, but the reply's destination is far and pc2 has no gateway, so its kernel can't send it."
  - text: "The echo request never leaves pc1"
    why: "pc1 has a gateway, so it sends the request to r1, which delivers it. The trouble is on the way back."
  - text: "It works, because r1 already knows the way back"
    why: "r1 does know the way, but pc2 has to hand the reply to r1 first, and without a default route pc2 doesn't know r1 is its gateway."
```

```quiz
question: "When pc1's echo request arrives at pc2, which fields are different from when it left pc1?"
choices:
  - text: "The Ethernet source and destination MACs, and the TTL (64 to 63)"
    correct: true
    why: "r1 builds a new Ethernet header for VLAN 20 and lowers the TTL as it routes. The IP source and destination addresses are untouched end to end."
  - text: "The IP source address, which becomes 192.168.20.1"
    why: "A router doesn't change IP addresses; that would be address translation. pc2 sees 192.168.10.11 as the source, as your tcpdump showed."
  - text: "Nothing: sw1 and r1 pass the frame on unchanged"
    why: "sw1 passes frames on unchanged, but r1 routes: it strips the old Ethernet header, writes a new one and decrements the TTL."
```

```quiz
question: "pc1 ARPs before sending the ping. Which IP address does its ARP request ask about?"
choices:
  - text: "192.168.10.1, its gateway"
    correct: true
    why: "For a far destination the frame goes to the gateway, so pc1 needs the gateway's MAC. ARP also can't leave VLAN 10, so asking for pc2 would never get an answer."
  - text: "192.168.20.12, pc2"
    why: "pc1 only ARPs for a destination that is near. pc2 is far, and an ARP broadcast for it would stay inside VLAN 10, where nobody owns that address."
  - text: "None: pc1 sends the ping to the broadcast MAC"
    why: "Unicast IP traffic is never sent to the broadcast MAC. pc1 needs one real MAC, the gateway's, and ARP gets it."
```

<details class="deeper"><summary>Going deeper: what Linux needs to be a router, and how ARP entries live</summary>

**Forwarding is off by default.** A Linux host does not forward packets by default (ip_forward is 0 in the kernel's
[ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html) documentation). `r1`'s start-up script turns routing on with the `net.ipv4.ip_forward=1` sysctl. Forget
it, and `r1` answers pings to its own addresses but silently drops everything it should forward:
a classic first-day fault.

**Which address does `r1` reply from?** RFC 1812 §4.3.2.4 requires an ICMP error's source to be an
address of the interface the error leaves by. By default Linux uses the primary address of the interface the error
leaves by (the icmp_errors_use_inbound_ifaddr sysctl is off). The route back to `pc1` leaves by
eth1, so the reply comes from `192.168.10.1`, the Sales side of `r1`. That's why traceroute shows that address and not `192.168.20.1`.

**ARP entries have states.** Linux keeps each ARP entry in a small state machine (ip-neighbour(8) names the states, arp(7) gives the timers):

| State | Meaning |
|---|---|
| `INCOMPLETE` | request sent, no reply yet; packets wait in a short queue |
| `REACHABLE` | confirmed recently; valid for a random time between 15 and 45 s (half to one and a half times 30 s) |
| `STALE` | not confirmed lately; still used, but due for a check |
| `DELAY` / `PROBE` | a packet used a stale entry; Linux sends a unicast ARP to confirm |
| `FAILED` | no reply; packets for that address are dropped with "host unreachable" |

So `ip neigh` on `pc1` shows `192.168.10.1 … REACHABLE` right after a ping, and `STALE` once the
reachable time has lapsed with no confirmation. When data is queued, Linux re-checks an entry whose
MAC address it already knows with unicast requests first and broadcasts only if those fail
(arp(7)).

A packet for a new neighbor waits in the `INCOMPLETE` queue (3 packets per unresolved
address by default) instead of being dropped at once: that is what happens to a first packet that `r1` forwards.

</details>

It works, but count the cables: `r1` needs one port and one switch port per VLAN. Ten departments
would need ten. The next lab carries them all on one.

## Summary

- Each VLAN is its own broadcast domain with its own IP subnet, and the switch never bridges a frame from one VLAN into another. Traffic between VLANs needs a router with an address in each.
- Before every packet, a host compares the destination with its own address and mask. A near destination gets the frame directly; a far one goes to the default gateway.
- For a far destination the host resolves the gateway's MAC address with ARP, never the remote host's, because an ARP broadcast does not leave the VLAN.
- A host with no route for a far address reports a network error at once and sends nothing.
- A router strips the Ethernet header, lowers the TTL by one and writes a new Ethernet header for the next LAN. The source and destination IP addresses stay the same from end to end.
- Routing has to work in both directions, so both PCs need a gateway.
- You gave both PCs their gateway, and your capture on the Engineering PC showed the router's MAC address as the source and a TTL of 63 instead of 64.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Broadcast domain | the ports a broadcast reaches; here, those of one VLAN | Concepts for this lab |
| Near destination | an address in the host's own subnet, reached directly | Near or far? |
| Far destination | an address in another subnet, reached through the gateway | Near or far? |
| Default gateway | the router on a host's own LAN that takes its far packets | Near or far? |
| Layer 3 router | a device with an interface and an IP address inside each VLAN | Concepts for this lab |
| Time to Live (TTL) | a counter in the IP header that every router lowers by one | What happened |
| ICMP Time Exceeded | the message a router sends back when it drops a packet whose TTL reached 0 | The router in the middle |
<!-- only: srl -->
| mac-vrf | SR Linux's bridge for one VLAN, with its own MAC table | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| VLAN-aware bridge | one Linux bridge that holds many VLANs, with the VLAN stored in each MAC table entry | Concepts for this lab |
<!-- /only -->

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check switching-inter-vlan-routing-gateway
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check switching-inter-vlan-routing-gateway-frr
```
<!-- /only -->

## Security lens

- A host finds its gateway by ARP, and ARP believes any answer. Anyone in VLAN 10 who replies "I am
  `192.168.10.1`" becomes Sales' gateway and sees all their traffic.
- Notice it: `ip neigh show 192.168.10.1` on a PC shows a MAC address that isn't the router's.
- Stop it: Dynamic ARP Inspection (DAI) on the switch, in `switching-l2-security-arp-inspection`.
- VLANs keep departments apart only until a router joins them. From now on, what crosses is decided
  by the router's filters, not by the switch.

## Further consideration

1. A PC with a wrong mask (`/16` instead of `/24`) thinks `192.168.20.12` is near. What does it do,
   and what would you see in a capture?
2. Why do networks give the gateway the same, predictable address in every subnet (`.1` here)?
   What breaks if one VLAN uses `.254`?

## Reference

- [RFC 1122](https://www.rfc-editor.org/rfc/rfc1122.html) and [RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html): Requirements for Internet Hosts, October 1989; Requirements for IP Version 4 Routers, June 1995 (Introduction)
- [RFC 1122 §3.3.1.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1.1): how a host chooses between
  sending directly and sending to a gateway (the address mask test)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP; the Security lens point that a host accepts any reply
- [RFC 1812 §1](https://www.rfc-editor.org/rfc/rfc1812.html#section-1): a router removes the link layer header and replaces it for retransmission
- [RFC 1812 §4.2.2.5](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.2.2.5): a router may update the IP header checksum incrementally when only the TTL changed
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): a router lowers the TTL
  of every packet it forwards and sends ICMP Time Exceeded at zero
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route replace default via`
<!-- only: srl -->
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): VLAN-aware Linux bridge, for the one-bridge-many-VLANs contrast (Concepts)
- [Nokia SR Linux YANG models 25.10, `srl_nokia-bridge-table-mac-learning.yang` and `srl_nokia-bridge-table-mac-duplication.yang`](https://github.com/nokia/srlinux-yang-models/tree/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance): mac-vrf age-time 300 s; MAC duplication enabled, 5 moves, 3-minute window, action stop-learning (Going deeper: sw1 in SR Linux)
<!-- /only -->
<!-- only: frr -->
- [Nokia SR Linux YANG models 25.10, srl_nokia-bridge-table-mac-learning.yang](https://github.com/nokia/srlinux-yang-models/tree/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance): SR Linux builds a bridge table per mac-vrf network instance (Concepts and Going deeper)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): VLAN membership on a Linux bridge, and VLAN-aware bridge ports with `pvid untagged` (Going deeper: sw1 as a Linux bridge)
- [ip-link(8), `vlan_filtering`](https://man7.org/linux/man-pages/man8/ip-link.8.html): a VLAN-aware bridge (Going deeper: sw1 as a Linux bridge)
- [Linux kernel `net/bridge/br_fdb.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c) and [br_private.h](https://github.com/torvalds/linux/blob/master/net/bridge/br_private.h): FDB keyed by (MAC, VLAN); BR_DEFAULT_AGEING_TIME is 300 s (Going deeper: sw1 as a Linux bridge)
<!-- /only -->
- [RFC 1812 §4.3.2.4](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.4): an ICMP error's source address (Going deeper: Linux as a router)
- [Linux ip-sysctl, `icmp_errors_use_inbound_ifaddr`](https://docs.kernel.org/networking/ip-sysctl.html): Linux sends ICMP errors from the exiting interface's address by default (Going deeper: Linux as a router)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): neighbor state names; [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html) and [Linux kernel `net/core/neighbour.c`](https://github.com/torvalds/linux/blob/master/net/core/neighbour.c): neighbor state updates; reachable time random between half and one and a half times 30 s, unicast re-probes before a broadcast, 3-packet queue per unresolved address (Going deeper: Linux as a router)
