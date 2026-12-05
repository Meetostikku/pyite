# A gateway for each VLAN

## Scenario

Sales (VLAN 10) and Engineering (VLAN 20) are on separate virtual LANs (VLANs) on `sw1`: two local area networks sharing one switch, as you
built in `switching-vlans`. Now Sales needs Engineering's test server. A router, `r1`, already has
one cable into each VLAN, but `pc1` still can't reach `pc2`. Your job: find out why, and fix it on
the PCs.

| Node | Role | VLAN | Address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales PC | 10 | `192.168.10.11/24` | sw1 eth1 |
| `pc2` | Engineering PC | 20 | `192.168.20.12/24` | sw1 eth2 |
| `r1` | Linux router | 10 and 20 | eth1 `192.168.10.1/24`, eth2 `192.168.20.1/24` | sw1 eth3, eth4 |
| `sw1` | Linux bridge switch (on an FRR node) | | no addresses | |

`sw1` is one VLAN-aware Linux bridge, `br0`: `eth1` and `eth3` are access ports in VLAN 10, `eth2`
and `eth4` in VLAN 20.

## Concepts for this lab

Before configuring gateways, understand why VLANs cannot talk at Layer 2 and what happens to a
packet at every hop when a router bridges the gap. For the full picture, see
`switching-reading-ethernet-vlans`.

**Why VLANs need a router.** Each VLAN is an isolated broadcast domain with its own Internet
Protocol (IP) subnet (here, VLAN 10 = `192.168.10.0/24` and VLAN 20 = `192.168.20.0/24`). Because
Address Resolution Protocol (ARP) broadcasts never leave a VLAN, `pc1` cannot ARP for `pc2`'s Media
Access Control (MAC) address, and `sw1` will never bridge a frame from `vlan10` to `vlan20`. Moving
packets between VLANs requires a **Layer 3 router** with an interface and IP address inside *each*
VLAN.

**The host's near-or-far decision (Request for Comments (RFC) 1122 §3.3.1).** Whenever a host sends an IP packet, its
network stack applies its own subnet mask to the destination IP address:

- **Near (same subnet):** the host ARPs directly for the destination IP and sends the Ethernet
  frame straight to that host's MAC address.
- **Far (different subnet):** the host looks up its **default gateway** (`default via ...` in its
  routing table), ARPs for the *gateway's* IP address on its own LAN, and addresses the Ethernet
  frame to the gateway's MAC while keeping the remote host's IP inside the IP header. Without a
  default route, the kernel fails immediately with `Network unreachable` before sending a single
  frame.

**What a router rewrites — and what it preserves (RFC 1812 §5.3.1).** When `r1` receives `pc1`'s
frame on `eth1` (VLAN 10), it executes four steps:

1. Strips the incoming Layer 2 Ethernet header (`pc1 MAC -> r1 eth1 MAC`).
2. Looks up destination IP `192.168.20.12` in its routing table and selects egress interface `eth2`
   (VLAN 20).
3. Decrements the IP **Time to Live (TTL)** by 1 (from `64` to `63`) and recalculates the IPv4
   header checksum.
4. Wraps the packet in a brand-new Ethernet header (`r1 eth2 MAC -> pc2 MAC`, resolving `pc2` via
   ARP in VLAN 20).

The IP source and destination addresses stay unchanged end to end; the Ethernet MAC addresses are
only valid for a single Layer 2 hop. Notice also that **routing must work in both directions**:
`pc2` needs its own default gateway (`192.168.20.1`) or it will have no route to return the
Internet Control Message Protocol (ICMP) echo reply.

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

**One bridge, many VLANs.** `sw1` puts every port into one VLAN-aware Linux bridge (`br0`) and
gives each port a VLAN membership: `bridge vlan show` lists them. The bridge keeps one MAC table
whose entries carry the VLAN, so the same MAC address can be learned in VLAN 10 and VLAN 20 on
different ports without conflict. (Some switches, Nokia SR Linux for one, model each VLAN as a
separate bridge instead; the forwarding result is the same.) FRR, the routing suite on this node,
isn't involved: the Linux kernel does the switching.

## Before you start

- `switching-vlans`: a VLAN is a separate LAN on the same switch.

## Near or far?

A VLAN is a separate LAN, and each LAN gets its own Internet Protocol (IP) subnet. A switch only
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

If the destination is near, the host finds its Media Access Control (MAC) address with the Address
Resolution Protocol (ARP) and sends the frame straight to it. If it's far, the host hands the frame
to its **default gateway**, a router on its own LAN. ARP is a broadcast, so it never leaves the VLAN.
That's why `pc1` can't simply ask for `pc2`'s MAC address.

**Predict.** `pc1` has no default gateway yet. What does a ping to `pc2` say: a timeout, or
something else?

```bash on:pc1
ip route
ping -c 2 -W 1 192.168.20.12
```

`pc1` doesn't even try: `ping: connect: Network unreachable`. Its only route is its own subnet
(`192.168.10.0/24 dev eth1`), so it has nowhere to send the packet.

## The router in the middle

`r1` has one address in each subnet, so it is on both LANs at once:

```bash on:r1
ip -br addr show eth1
ip -br addr show eth2
```

```vendors
junos:
  cmd: show interfaces terse
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

A packet from Sales to Engineering crosses the switch twice: up to `r1` in VLAN 10, back down in
VLAN 20.

```show
title: Sales to Engineering through r1
text: The packet goes up to the router in VLAN 10 and comes back down in VLAN 20.
simulate:
  - {from: pc1, to: sw1, label: "to r1's MAC · VLAN 10", color: "#e8590c", at: 0}
  - {from: sw1, to: r1, label: "VLAN 10", color: "#e8590c", at: 0.7}
  - {from: r1, to: sw1, label: "from r1's MAC · VLAN 20", color: "#e8590c", at: 1.6}
  - {from: sw1, to: pc2, label: "VLAN 20", color: "#e8590c", at: 2.3}
  - {path: [pc2, sw1, r1, sw1, pc1], label: "reply", color: "#c2255c", at: 3.6}
```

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

Read every field in that `tcpdump` line: `02:00:00:00:01:02 > 02:00:00:00:00:12` is the rewritten
Ethernet header (source = `r1`'s `eth2` MAC, destination = `pc2`'s MAC); `ethertype IPv4 (0x0800)`
identifies the IPv4 payload; `length 98` is the 14-byte Ethernet header + 20-byte IP header +
64-byte ICMP message; `ttl 63` proves one router decremented the original TTL of 64; and
`192.168.10.11 > 192.168.20.12` shows the end-to-end IP addresses were untouched.

Then run **pc1 traceroutes to pc2**: one router on the way, `192.168.10.1`.

### What happened

The IP addresses didn't change: the packet still says `192.168.10.11` to `192.168.20.12` from end to
end. The Ethernet header did. `pc1` addressed its frame to `r1`'s MAC on VLAN 10 (`02:00:00:00:01:01`,
check `ip neigh` on `pc1`). `r1` took the packet out, looked up `192.168.20.12`, lowered the TTL to
63, and wrapped it in a new frame from its eth2 MAC (`02:00:00:00:01:02`) to `pc2`. That rewrite is
what routing is: the IP header travels, Ethernet headers are only for one hop.

It works, but count the cables: `r1` needs one port and one switch port per VLAN. Ten departments
would need ten. The next lab carries them all on one.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-inter-vlan-routing-gateway-frr
```

## Security lens

- A host finds its gateway by ARP, and ARP believes any answer. Anyone in VLAN 10 who replies "I am
  `192.168.10.1`" becomes Sales' gateway and sees all their traffic.
- Notice it: `ip neigh show 192.168.10.1` on a PC shows a MAC address that isn't the router's.
- Stop it: Dynamic ARP Inspection (DAI) on the switch, in `switching-l2-security`.
- VLANs keep departments apart only until a router joins them. From now on, what crosses is decided
  by the router's filters, not by the switch.

## Further consideration

1. A PC with a wrong mask (`/16` instead of `/24`) thinks `192.168.20.12` is near. What does it do,
   and what would you see in a capture?
2. Why do networks give the gateway the same, predictable address in every subnet (`.1` here)?
   What breaks if one VLAN uses `.254`?

## Reference

- [RFC 1122 §3.3.1](https://www.rfc-editor.org/rfc/rfc1122#section-3.3.1): how a host chooses between
  sending directly and sending to a gateway
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812#section-5.3.1): a router lowers the TTL
  of every packet it forwards
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route replace default via`
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): VLAN membership on a Linux bridge
