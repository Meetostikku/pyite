# Segments: a guest network apart from staff

## Introduction

**Where the series stands.** The `wan-overlay-mesh` series builds a Software-Defined Wide Area
Network (SD-WAN) overlay on six sites; its first lab, `wan-overlay-mesh-hub-spoke`, tells the
series' story. Since `wan-overlay-mesh-controller` a controller writes every edge's tunnels and
routing from one intent file.

**The problem segments solve.** Staff and guests share the same edges and WAN links, yet guests must
never reach a staff machine. Firewall rules alone make that separation depend on every rule being
right. A segment separates them at the routing layer instead: each group of networks gets a
routing table of its own that sees no other, so a packet with no route in its table is simply
dropped.

**Where it came from.** The idea began with carriers, which keep their customers apart the same way
on a shared backbone, each with its own virtual routing and forwarding (VRF) table inside carrier
virtual private networks (VPNs). That story is in `wan-reading-overlay-scale`, in a "Going deeper"
fold of its part on segments. How Linux got the same tool, and the story of the tunnel format
products use to share one tunnel between segments, are in "Going deeper" folds in Concepts.

**Where this lab fits.** This is the sixth lab of the series, after `wan-overlay-mesh-ztp`. You add
a guest segment to the intent, prove the separation, then send guests through head office. The last
lab of the series, `wan-overlay-mesh-mtu`, turns to the cost in packet size of all these tunnels.

## Before you start

- The controller lab of this series: the intent file, publishing it, and the agents that apply it on each edge.
- Hub and spoke against full mesh, from the earlier labs: here each segment gets one of the two shapes.
- A routing table: a router drops a packet when the table it consults has no route for the destination.

## Scenario

Branches 1 and 2 offer guest Wi-Fi. Its Local Area Network (LAN) is cabled to each edge's `eth4`, with a
guest laptop on each: `g1` (`10.101.0.10`) at `br1`, `g2` (`10.102.0.10`) at `br2`. Guests should reach each
other's sites for a shared event app, and never reach a staff machine, though they cross the same Wide Area
Network (WAN) links. In this lab you add a guest **segment** to the intent, prove the separation, then route
guests through head office.

`eth4` already has its address on both branches; nothing routes it yet.

## Concepts for this lab

### A segment is a routing table of its own

Keeping guests off staff machines with firewall rules alone puts the whole separation on every rule being
right: one misordered rule or one forgotten subnet opens a path between them.

A **segment** (products also say virtual
private network (VPN), virtual routing and forwarding (VRF) instance or virtual network) isolates traffic
at the routing layer instead, giving each group of LANs a routing table of its own that sees no other.

On Linux each segment is a VRF device, `guest` here, with its own table number. An interface enslaved to
the VRF (`ip link set eth4 master guest`) has its routes in that table only; a packet that arrives on it is
looked up in that table only. A guest packet to `10.2.0.10` finds no route there and is dropped on `br1`:
it never reaches a tunnel that leads to staff, failing closed by design.

The segment idea is the same as
the VRFs of a Multiprotocol Label Switching (MPLS) VPN, described in Request for Comments (RFC) 4364,
without the labels. As there, the Border Gateway Protocol (BGP) carries the routes.

<details class="deeper"><summary>Going deeper: how Linux got VRFs</summary>

Linux gained its VRF device long after the carriers' VRFs (see `wan-reading-overlay-scale`),
in Linux 4.3, released on 1 November 2015 ([Kernel Newbies: Linux 4.3](https://kernelnewbies.org/Linux_4.3)).
The driver's copyright lines name Cumulus Networks, Shrijeet Mukherjee and David Ahern, all 2015
([drivers/net/vrf.c](https://github.com/torvalds/linux/blob/master/drivers/net/vrf.c)). The kernel's
documentation names the use it was for: tenants that each need their own routing table and default
gateway ([Linux kernel: VRF](https://docs.kernel.org/networking/vrf.html)).

</details>

```figure
type: stack
title: The same guest packet at each hop, carried on the guest segment's own tunnel
note: "WireGuard transport data message from wireguard.com/protocol: the header, the encrypted packet padded to 16 bytes, and the tag."
layers:
  - {name: Outer IPv4, bytes: 20}
  - {name: UDP, bytes: 8}
  - {name: WireGuard header, bytes: 16}
  - {name: Inner IPv4, bytes: 20, group: the guest's packet}
  - {name: Inner payload, bytes: var, group: the guest's packet}
  - {name: Padding, bytes: "0-15", about: "Zeros up to a multiple of 16 bytes, encrypted with the packet"}
  - {name: Poly1305 tag, bytes: 16, about: "Authentication tag: proves nobody changed the packet"}
hops:
  - {at: "g1 → br1", values: {Inner IPv4: "10.101.0.10 → 10.102.0.10"}, drop: [Outer IPv4, UDP, WireGuard header, Padding, Poly1305 tag]}
  - {at: "br1 → inet", values: {Outer IPv4: "203.0.113.2 → 203.0.113.6", UDP: "dst port 62001", WireGuard header: "gui-br2's session", Inner IPv4: "10.101.0.10 → 10.102.0.10"}}
```

### Its own tunnels, its own BGP

Once traffic leaves a branch, the receiving edge has to know which VRF a packet belongs to. In an MPLS VPN
the answer is a label: RFC 4364 describes the egress router looking up a packet in the VRF its label
names, and RFC 4023 lets MPLS labels ride inside IP or Generic Routing Encapsulation (GRE). A design like
that can share one tunnel between segments, at the cost of the label bytes on every packet.

<details class="deeper"><summary>Going deeper: where GRE came from</summary>

Generic Routing Encapsulation (GRE) goes back to
October 1994, when Hanks of NetSmiths and Li, Farinacci and Traina of Cisco published it
([RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html)).

</details>

WireGuard has no field that says which segment a packet belongs to, so this lab uses the other design: each
segment gets its own tunnels:

- **Names and numbers.** The controller names the guest tunnels `gu<t>-<peer>` (`gui-hq` is guest over
  the Internet to `hq`), numbers them from `10.21<t>.0.0/16` and listens on ports `6<t>000` plus the peer's
  index.
- **Table.** Each guest tunnel is enslaved to the `guest` VRF too.
- **Routing.** A separate BGP instance, `router bgp 65101 vrf
guest`, runs over the guest tunnels and announces the guest LAN.

That needs no segment label in the packet, at
the trade-off of multiplying tunnels and BGP sessions as you add segments. Two segments, two sets of tunnels,
two BGP tables: nothing to leak between them unless someone configures a leak.

| | Staff (the default segment) | Guest |
|---|---|---|
| table | main | VRF `guest`, table 101 |
| tunnels | `wgm-*`, `wgi-*` | `gui-*` (Internet only) |
| BGP | `router bgp 65101` | `router bgp 65101 vrf guest` |
| topology | hub and spoke (the intent's `topology`) | its own `topology:` line |

### A segment's topology is a policy

A segment can have a topology of its own. Staff traffic can go branch to branch; guest traffic can be made to
pass head office, where a firewall or a log sees all of it. That costs a longer path for guests and buys one
place to inspect and switch off guest traffic.

## Part 1: add the guest segment

```show
title: The guest segment on br1
text: Step through what br1's agent builds for the new segment.
simulate:
  - caption: The agent creates VRF guest with table 101 and moves eth4, the guest LAN, into it.
    ports: {br1:eth4: {text: "VRF guest", tone: info}}
  - caption: It builds the guest tunnels over the Internet and puts them in VRF guest too.
    ports: {br1:eth3: {text: "+ gui tunnels", tone: info}}
  - caption: BGP in VRF guest announces 10.101.0.0/24 to the other guest sites, and learns 10.102.0.0/24.
    send:
      - {path: [br1, inet, br2], label: "UPDATE 10.101.0.0/24 (guest)", color: "#2b8a3e"}
  - caption: A guest packet to a staff address finds no route in table 101 and stops at br1.
    send:
      - {from: g1, to: br1, label: "→ 10.2.0.10", color: "#e8590c", drop: "no route in VRF guest"}
```

**Predict.** After the task, which of `g2` and `pc2` will `g1` be able to ping, and why?

**Task 1.** On `ctl`, add the guest segment to the intent and publish it:

```bash on:ctl
cat >> /etc/sdwan/intent.yaml <<'EOF'
segments:
  guest:
    topology: full-mesh
    transports: [inet]
    sites: [hq, br1, br2]
    lan_if: {br1: eth4, br2: eth4}
    lans: {br1: 10.101.0.0/24, br2: 10.102.0.0/24}
EOF
sdwan-ctl render br1
sdwan-ctl publish
```

| Key | Meaning |
|---|---|
| `topology` | how the segment's sites are joined, as for the whole overlay |
| `transports` | which transports carry it: guests only on broadband |
| `sites` | the sites in the segment; `hq` is in it with no guest LAN, as a hub |
| `lan_if` | the port each site moves into the segment |
| `lans` | the prefix each site announces in the segment |

After ten seconds, look on `br1` and test from `g1`:

```bash on:br1
ip -br link show type vrf
ip route show vrf guest
```

```bash on:g1
ping -c2 10.102.0.10
ping -c2 10.2.0.10
```

### What happened

`br1` has a VRF `guest`, and `ip route show vrf guest` lists only guest prefixes: its own `10.101.0.0/24` on
`eth4`, `10.102.0.0/24` learned over a guest tunnel, and the tunnels' own /31s. No `10.1`, no `10.2`, no `10.0`. `g1` reaches `g2`; the ping to
`pc2` gets no answer, because `br1` drops it before it reaches any tunnel. The staff table on `br1` didn't
change at all: `ip route` (the main table) still has the staff LANs and no guest prefix. Separation here is not
a firewall rule that could be forgotten, it is the absence of a route.

```quiz
question: "A guest packet from g1 to 10.0.0.10 (srv at head office) arrives on br1's eth4. What does br1 do?"
choices:
  - text: "Looks it up in VRF guest's table, finds no route and drops it"
    correct: true
    why: "eth4 is in VRF guest, so every packet arriving on it is routed with table 101, which has only guest prefixes."
  - text: "Sends it to hq over a staff tunnel, where hq drops it"
    why: "br1 never consults the main table for a packet that arrived in VRF guest, so no staff tunnel is ever chosen."
  - text: "Sends it to the Internet, because guests have a default route"
    why: "The guest table has no default route in this lab, so it has nowhere to send it."
```

## Part 2: send guests through head office

```show
title: Guest traffic before and after the topology change
text: Step through where g1's packet to g2 goes in each guest topology.
simulate:
  - caption: With guest as a full mesh, br1 has a guest tunnel straight to br2. hq never sees guest traffic between branches.
    send:
      - {path: [g1, br1, inet, br2, g2], label: "→ 10.102.0.10", color: "#e8590c"}
  - caption: With guest as hub and spoke, br1's only guest tunnel goes to hq. The packet is routed in hq's guest VRF, where a firewall could inspect it.
    send:
      - {path: [g1, br1, inet, hq, inet, br2, g2], label: "→ 10.102.0.10", color: "#e8590c"}
    ports: {hq:eth3: {text: "guest via hq", tone: ok}}
```

**Task 2.** The security team wants all guest traffic to pass head office. On `ctl`, change the guest
segment's topology to hub and spoke and publish:

```bash on:ctl
sed -i 's/^    topology: full-mesh/    topology: hub-spoke/' /etc/sdwan/intent.yaml
sdwan-ctl render br1
sdwan-ctl publish
```

Then trace from `g1` to `g2`:

```bash on:g1
traceroute -n 10.102.0.10
```

Expect four hops: `br1`'s guest side (`10.101.0.1`), `hq`'s end of `br1`'s guest tunnel (`10.212.0.2`), `br2`'s
end of `hq`'s guest tunnel (`10.212.0.5`), and `g2`.

### What happened

`br1` lost its guest tunnel to `br2` and kept `gui-hq`. The traceroute now shows `hq`'s end of the guest
tunnel (`10.212.0.2`) at hop 2, then `br2`'s end of `hq`'s guest tunnel. Staff traffic was untouched: the
staff segment kept its own topology, and `wg show interfaces` on `br1` still lists `wgm-hq` and `wgi-hq`
beside `gui-hq`. On `hq`, guest packets are routed in VRF `guest`; `ip route show vrf guest` on `hq` lists both
guest LANs and nothing else. One segment, one policy, chosen in one line.

```quiz
question: "Why does hq need to be in the guest segment, even though it has no guest LAN?"
choices:
  - text: "In hub and spoke it is the hub: guest tunnels from both branches end there, and it routes between them in VRF guest"
    correct: true
    why: "A hub is a transit site for the segment; without it, hub-and-spoke guest traffic would have nowhere to turn around."
  - text: "Because every segment must include head office"
    why: "Nothing requires that; a segment between two branches only could leave hq out."
  - text: "So that guests can reach srv"
    why: "hq's guest VRF has no route to srv's LAN, which stays in the staff segment."
```

## Summary

- You added a guest segment to the intent, and the agents built a VRF, guest tunnels and a separate BGP instance for it on each edge.
- A segment is a routing table of its own. A packet that arrives on a port in the VRF is looked up in that table only.
- A guest packet to a staff address was dropped on the first edge, because the guest table has no route for it.
- The separation is the absence of a route, not a firewall rule that someone could forget.
- WireGuard has no field for a segment, so the tunnel a packet arrives on says which segment it belongs to.
- A set of tunnels per segment needs no label in the packet, at the price of more tunnels and more BGP sessions.
- A segment can have a topology of its own. You moved guests to hub and spoke in one line, and staff traffic was untouched.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment | A group of LANs with a routing table of its own that sees no other | A segment is a routing table of its own |
| VRF device | Linux's form of a segment: a device with its own table number | A segment is a routing table of its own |
| Enslaved interface | An interface placed in a VRF, so its packets are looked up in that table only | A segment is a routing table of its own |
| Failing closed | With no route, the packet is dropped instead of let through | A segment is a routing table of its own |
| Per-VRF BGP | A separate BGP instance that runs over one segment's tunnels and announces its LANs | Its own tunnels, its own BGP |
| Segment label | A field in the packet that names the segment, so that one tunnel can carry several | Its own tunnels, its own BGP |
| Route leak | A route that joins two tables that should stay apart | Its own tunnels, its own BGP |
| Segment topology | How one segment's sites are joined, chosen apart from the other segments | A segment's topology is a policy |

## Verify

```console
labctl check wan-overlay-mesh-segments
```

## Security lens

- Separation holds only as long as nothing leaks routes between VRFs. A static route with `nexthop-vrf` or a
  BGP `import vrf` on any edge joins them; `show running-config` on every edge, searched for `vrf`, is the
  review.
- A guest who reaches a staff address, or a staff address in the guest table (`ip route show vrf guest`), is
  an incident: check from both sides, as in the troubleshooting lab.
- Guests still share the broadband links with staff. A guest flood can fill a link that staff calls need;
  shaping the guest segment's tunnels (`qos-policing-shaping`) protects the staff traffic.

## Further consideration

1. Guests here reach nothing outside their segment, not even the Internet. Where would you give them
   Internet access: at each branch, at head office, or at a security service in the cloud (`sase-sse`)?
2. A printer at branch 2 should be reachable from both segments. How would you do that without joining them?

## Reference

- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `type vrf`, `master` (Concepts)
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, tables, enslaved interfaces; the multi-tenancy use case (Concepts, Part 1, Going deeper: how Linux got VRFs)
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html): VRFs in BGP/MPLS IP VPNs, the idea segments reuse; the egress router uses a label to pick the VRF (Section 4.3.2) (Concepts)
- Kernel Newbies, [Linux 4.3](https://kernelnewbies.org/Linux_4.3): released 1 Nov 2015, §1.9 "Virtual Routing and Forwarding (Lite) support" (Going deeper: how Linux got VRFs)
- Linux [drivers/net/vrf.c](https://github.com/torvalds/linux/blob/master/drivers/net/vrf.c): header, copyright 2015 Cumulus Networks, Shrijeet Mukherjee, David Ahern (Going deeper: how Linux got VRFs)
- [RFC 1701](https://www.rfc-editor.org/rfc/rfc1701.html): Generic Routing Encapsulation, S. Hanks (NetSmiths), T. Li, D. Farinacci, P. Traina (cisco Systems), October 1994 (Going deeper: where GRE came from)
- [RFC 4023](https://www.rfc-editor.org/rfc/rfc4023.html): encapsulating MPLS in IP or GRE (Abstract) (Concepts)
- [FRR BGP: VRF](https://docs.frrouting.org/en/latest/bgp.html): `router bgp ASN vrf NAME` (Concepts)
- [WireGuard protocol](https://www.wireguard.com/protocol/): the transport data message, with no field for a segment (Concepts)
- Lab runs on Dec 23: the routing tables and the traceroute above
