# VLANs as zones: the inter-VLAN firewall

## Introduction

**What segmentation is and the problem it solves.** **Segmentation** splits a network into parts,
so that a problem in one part can't reach the others freely. Virtual Local Area Networks (VLANs)
split the switching, but the moment a router joins them, every VLAN can reach every other through
it. So segmentation is two things: separate networks *and* a policy where they meet. Concepts draws
it.

**Where it came from.** A policy between zones is only as good as the source addresses it trusts,
and the Internet learned about forged sources the hard way. In May 2000, Paul Ferguson (Cisco) and
Daniel Senie (Amaranth Networks) wrote Request for Comments (RFC) 2827, Best Current Practice (BCP)
38, after a resurgence of denial-of-service attacks
([RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1)). It asks networks to drop
packets whose source address can't have come from where they arrived. RFC 3704, BCP 84 (March 2004,
Fred Baker of Cisco and Pekka Savola), followed with the ways to drive that filter from the routing
table ([RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)). Part 2 uses one.

**Where this lab fits.** The first of three labs in the segmentation series of the Network security
module, after the firewall series (`security-firewalls-stateful` to `security-firewalls-logging`).
You make each VLAN a zone with a default deny between them, then stop a camera from forging a staff
address. `security-segmentation-vrf` gives the cameras a routing table of their own, and
`security-segmentation-microsegmentation` separates two servers on the same VLAN.

## Before you start

- `switching-vlans` and `switching-inter-vlan-routing`: access ports, trunks, and a router on a stick.
- `security-firewalls-zones`: zone pairs, verdict maps and default deny on nftables.

Part 2 also assumes you know what a connection tracking (conntrack) entry is, from the first lab of
the firewall series.

## Scenario

A small office put its staff, its servers and its new security cameras on three Virtual Local Area
Networks (VLANs). The router `r1` routes between them. Everyone feels safer. But `r1` routes
*everything*: a camera, a device nobody patches, can open Secure Shell (SSH) on the servers. In this
lab you make each VLAN a zone with a default-deny policy between them, then watch the camera forge a
staff address to get around it, and close that too.

| Node | VLAN | sw1 port | Address | Role |
|---|---|---|---|---|
| `r1` | trunk | eth1 | `192.168.10.1`, `192.168.20.1`, `192.168.30.1` on eth1.10/.20/.30 | router and firewall (FRRouting (FRR), nftables) |
| `pc1` | 10 staff | eth2 | `192.168.10.10/24` | staff PC |
| `srv1` | 20 servers | eth3 | `192.168.20.10/24` | web and Domain Name System (DNS) server |
| `srv2` | 20 servers | eth4 | `192.168.20.11/24` | application server |
| `cam1` | 30 cameras | eth5 | `192.168.30.10/24` | a camera, Internet of Things (IoT); you play it hijacked |

Every host listens on Transmission Control Protocol (TCP) 22, 80 and 443 and User Datagram Protocol
(UDP) 53.

## Concepts for this lab

### Segmentation, and why VLANs alone aren't it

**Segmentation** splits a network into parts, so that a problem in one part can't reach the others
freely. The problem might be a compromised camera, a broadcast storm or a curious guest.

VLANs split the *switching*. A broadcast in VLAN 30 never reaches VLAN 10, and a camera can't send a
frame straight to a staff PC. But the moment a router joins the VLANs, every one of them can reach
every other through it, one routing hop away. VLANs give you separate rooms; the router is a
corridor with every door open.

```mermaid
flowchart LR
  pc1["pc1 · VLAN 10"] --- r1((r1))
  srv1["srv1 · VLAN 20"] --- r1
  cam1["cam1 · VLAN 30"] --- r1
  r1 -.-|"no policy: all to all"| r1
```

So segmentation is two things: separate networks *and* a policy where they meet. Here the meeting
point is `r1`, so `r1` is the inter-VLAN firewall.

```show
title: VLANs without a policy
text: "Separate VLANs, one router that routes between all of them. Run cam1 tries the servers to watch the real frames climb the trunk tagged 30 and come back down tagged 20."
live: {link: "r1:eth1", filter: "802.1Q"}
simulate:
  - caption: cam1, in VLAN 30, sends to srv1 in VLAN 20. sw1 keeps the VLANs apart, so the frame goes up the trunk to r1, tagged 30.
    send:
      - {path: [cam1, sw1, r1], label: "VLAN 30", color: "#c92a2a"}
  - caption: r1 routes it, because routing between subnets is its job, and sends it back down the trunk tagged 20 to srv1. The VLANs separated the broadcast domains, not the traffic.
    send:
      - {path: [r1, sw1, srv1], label: "VLAN 20", color: "#c92a2a"}
```

### The policy for this office

| From \ to | staff (10) | servers (20) | cameras (30) |
|---|---|---|---|
| **staff** | — | SSH, web, ping | camera web page, ping |
| **servers** | none | — | none |
| **cameras** | **none** | DNS on srv1 only | — |

The interfaces are VLAN subinterfaces (`eth1.10`, `eth1.20`, `eth1.30`), one per VLAN on the trunk
to sw1, so the zone keys in the verdict map are those names.

<details class="deeper"><summary>Going deeper: the 802.1Q tag, and attacks on the VLAN boundary itself</summary>

On the trunk between sw1 and r1 every frame carries a 4-byte Institute of Electrical and
Electronics Engineers (IEEE) 802.1Q tag between the source Media Access Control (MAC) address and
the original EtherType (Cisco's 802.1Q frame format note):

| Field | Bits | Meaning |
|---|---|---|
| Tag Protocol Identifier (TPID) | 16 | `0x8100`: "an 802.1Q tag follows" |
| user priority | 3 | class of service |
| Canonical Format Indicator, now Drop Eligible Indicator (DEI) | 1 | |
| VLAN Identifier (VID) | 12 | which VLAN the frame belongs to |

Because the frame changes, the switch recomputes the Ethernet frame check sequence. Linux's
`eth1.20` is a subinterface for VLAN 20 on eth1, so r1's routing and nftables see each VLAN as its
own interface.

The VLAN boundary itself can be attacked from an access port, and Cisco's documentation covers two
ways:

- **Switch spoofing.** Some switch ports still run automatic trunk negotiation, Cisco's Dynamic
  Trunking Protocol (DTP). A host that brings up a trunk with such a port can then send frames for
  any VLAN. Cisco's Catalyst best-practices guide disables trunking on all host ports. Where a trunk
  is configured by hand, it uses `nonegotiate`, which "prevents the port from generating DTP frames".
- **Double tagging.** The attacker sends a frame with two tags, the outer one matching the trunk's
  native (untagged) VLAN. The frame loses its outer tag on the trunk and arrives in the inner tag's
  VLAN. Cisco's campus design guide notes it is one-way only and needs the attacker to know the
  native VLAN. Its fix is an unused, non-default native VLAN on switch-to-switch trunks.

Neither attack gets past r1's policy if r1 is the only way between VLANs, but both bypass it if the
frame lands in the target VLAN directly.
</details>

### Trusting a source address

Every rule that says "from the staff network" trusts the source address in the packet's Internet
Protocol (IP) header. The sender writes that field. A hijacked camera can write `192.168.10.10` as
easily as its own address. If a rule allows anything based on the source alone, a forged packet
gets the same treatment.

The defense is a **reverse-path check**, called unicast Reverse Path Forwarding (uRPF) on routers:
for each arriving packet, ask "if I sent a packet *to* this source address, would it leave by the
interface this one came in on?" A packet claiming to be from `192.168.10.10` should arrive on
eth1.10. One arriving on eth1.30 is lying. In nftables this is the `fib` expression:

```text
fib saddr . iif oif missing drop
```

Read it as: look up the source address (`saddr`) in the routing table, restricted to the input
interface (`iif`). If there's no output interface (`oif missing`), the source isn't reachable via
the interface it arrived on, so drop it.

The same idea protects the Internet. Best Current Practice (BCP) 38, Request for Comments (RFC)
2827, urges every provider of Internet connectivity to drop packets whose source lies outside the
range of prefixes legitimately advertised from behind it. It is candid about the limit: the filter
does nothing against a flood from valid addresses, but it stops forged ones, and it makes the sender
traceable to its true source ([RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1)).

r1 does the same job at a smaller scale. It can't stop the camera from attacking with its own
address, but it can stop it from borrowing a staff one.

RFC 3704 describes ways to drive that filter from the routing table instead of hand-written lists.
It calls the strict check used here a simple, cheap, fast and dynamic filter, since it reads the
routing table and needs no second list to keep in step. Its catch is that it only works where
routing is symmetric, with replies following the same path back
([RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)). The fold after Part 2
shows the asymmetric-routing trap.

## Part 1 — A default deny between VLANs

In this Part `r1` routes between the VLANs and filters every pair of them. Step through three connections meeting the policy you are about to build:

```show
title: The inter-VLAN policy
text: "See it before you build it in Task 1. Run pc1 reaches the servers and cam1 tries the servers to watch the real tagged frames on the trunk."
live: {link: "r1:eth1", filter: "802.1Q"}
start:
  ports:
    sw1:eth1: {text: "trunk 10,20,30", tone: info}
simulate:
  - caption: pc1 opens srv1's web page. The frame goes up the trunk tagged 10; r1 routes it from eth1.10 to eth1.20; the pair staff → servers accepts TCP 80.
    send:
      - {path: [pc1, sw1, r1, sw1, srv1], label: "SYN :80", color: "#e8590c"}
  - caption: cam1 asks srv1 for a DNS name. The pair cameras → servers accepts UDP 53 to srv1 only.
    send:
      - {path: [cam1, sw1, r1, sw1, srv1], label: "DNS query", color: "#e8590c"}
  - caption: cam1 tries SSH on srv1. Same pair, but no rule accepts TCP 22, so r1's drop policy takes it.
    send:
      - {path: [cam1, sw1, r1], label: "SYN :22", color: "#c92a2a", drop: "policy drop"}
```

**Predict.** Run **cam1 tries the servers** in **Tests** now. What happens, and which device would
have to change to stop it?

Both SSH ports answer: nothing on the path says no.

**Task 1.** Load an inter-VLAN policy on r1, one chain per allowed zone pair, picked by a verdict map
on the VLAN interfaces:

```bash on:r1
nft -f - <<'NFT'
table inet seg
delete table inet seg
table inet seg {
  chain staff_to_servers {
    tcp dport { 22, 80, 443 } accept
    icmp type echo-request accept
  }
  chain staff_to_cameras {
    tcp dport 80 accept
    icmp type echo-request accept
  }
  chain cameras_to_servers {
    ip daddr 192.168.20.10 udp dport 53 accept
  }
  map zones {
    type ifname . ifname : verdict
    elements = {
      "eth1.10" . "eth1.20" : jump staff_to_servers,
      "eth1.10" . "eth1.30" : jump staff_to_cameras,
      "eth1.30" . "eth1.20" : jump cameras_to_servers
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid drop
    ct state established,related accept
    iifname . oifname vmap @zones
  }
}
NFT
```

```vendors
junos:
  cmd: show security policies
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.1x46/topics/reference/command-summary/show-security-policies.html
```

Run **cam1 tries the servers** and **pc1 reaches the servers** again. Then, on cam1, send a test
packet to srv1's DNS port, UDP 53, with `echo q | socat -T2 - UDP:192.168.20.10:53`.

**cam1 tries the servers** now gets no answer from either SSH port:

```text
srv1 tcp/22: no answer
pc1 tcp/22: no answer
```

The `socat` query to srv1's port 53 still gets its answer:

```text
srv1 udp/53
```

### What happened

The camera's SSH attempts enter on eth1.30 and would leave on eth1.20 (srv1) or eth1.10 (pc1). The
first pair jumps to `cameras_to_servers`, which accepts only UDP 53 to srv1. The second pair isn't
in the map at all. Either way the forward policy drops them.

The DNS query matches its one rule, and the answer comes back as `established`. Nothing changed on
the switch: the VLANs were always separate, and now the one place they meet has a policy.

```quiz
question: "Before Task 1, why could cam1 open SSH on srv1 although they are in different VLANs?"
choices:
  - text: "r1 routes between the VLANs and had no policy, so every VLAN reached every other one through it"
    correct: true
    why: "VLANs separate switching; once a router joins them, only a policy at the router separates them."
  - text: "The camera hopped VLANs with a double-tagged frame"
    why: "No tagging trick was needed: the traffic went up the trunk to r1 and was routed normally."
  - text: "sw1 forwards frames between VLANs"
    why: "A VLAN-aware bridge never forwards a frame from one VLAN into another."
```

## Part 2 — A forged staff address

### The problem

`cameras_to_servers` is fine. But imagine a rule elsewhere that trusts the staff network by
address, like srv1 accepting anything from `192.168.10.0/24`. You'll write exactly such a host rule
in `security-segmentation-microsegmentation`. The camera can claim to be pc1. Replies go to the
real pc1, so the attacker never sees them. But a one-way packet still lands: a UDP query, a log
message, a single crafted request.

```show
title: A packet that lies about where it came from
text: "Before Task 2 the forged packet is routed; after it, r1 drops it at the door. Run Test your defense: Spoofed staff packet from cam1 to watch the real forged query on the trunk."
live: {link: "r1:eth1", filter: "vlan and udp port 53", color: "#c92a2a"}
start:
  ports:
    r1:eth1: {text: "no RPF check", tone: warn}
simulate:
  - caption: cam1 sends UDP to srv1 port 53 with source 192.168.10.10, pc1's address. It arrives on eth1.30.
    send:
      - {path: [cam1, sw1, r1], label: "src 192.168.10.10", color: "#c92a2a"}
  - caption: Without a reverse-path check, r1 routes it to srv1. srv1 answers pc1, which never asked.
    send:
      - {path: [r1, sw1, srv1], label: "src 192.168.10.10", color: "#c92a2a"}
      - {path: [srv1, sw1, r1, sw1, pc1], label: "reply to pc1", color: "#c2255c", at: 1.4}
  - caption: With fib saddr . iif oif missing drop, r1 asks where 192.168.10.10 lives. The answer is eth1.10, not eth1.30, so the packet is dropped and counted.
    ports: {r1:eth1: {text: "strict RPF", tone: ok}}
    send:
      - {path: [cam1, sw1, r1], label: "src 192.168.10.10", color: "#c92a2a", drop: "fib: wrong interface"}
```

Run **Test your defense: Spoofed staff packet from cam1** (an attack test), then look at r1's connection table:

```bash on:r1
conntrack -L -p udp
```

```text
udp      17 29 src=192.168.10.10 dst=192.168.20.10 sport=5353 dport=53 src=192.168.20.10 dst=192.168.10.10 sport=53 dport=5353 mark=0 use=1
```

The forged flow went through: original direction "from pc1", reply sent to pc1. There is no
`[UNREPLIED]` flag, so srv1 did answer. If you ran the DNS query from cam1 above, its own entry is
listed too.

**Predict.** Where should the reverse-path check run: before or after connection tracking? What
would a forged packet cost r1 if it ran after?

**Task 2.** Add a strict reverse-path check in its own table, at the `raw` priority of the prerouting
hook, so forged packets are dropped before conntrack even makes an entry for them:

```bash on:r1
nft -f - <<'NFT'
table inet antispoof
delete table inet antispoof
table inet antispoof {
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    fib saddr . iif oif missing counter drop
  }
}
NFT
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/1
     ip verify unicast source reachable-via rx
  doc: https://www.cisco.com/c/en/us/td/docs/routers/asr920/configuration/guide/sec-data-urpf/17-1-1/b-sec-data-urpf-xe-17-1-asr920/b-sec-data-urpf-xe-17-1-asr920_chapter_00.html
junos:
  cmd: set interfaces ge-0/0/1 unit 30 family inet rpf-check
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-services/topics/topic-map/interfaces-configuring-unicast-rpf.html
sros:
  cmd: |
    # MD-CLI; strict is the default mode once urpf-check is set
    configure router interface "to-cameras" ipv4 urpf-check mode strict
  doc: https://documentation.nokia.com/sr/25-3/7750-sr/books/md-cli-command-reference/router-router_0.html
```

Run the attack again, then read the counter:

```bash on:r1
nft list table inet antispoof
```

```text
table inet antispoof {
	chain prerouting {
		type filter hook prerouting priority raw; policy accept;
		fib saddr . iif oif missing counter packets 3 bytes 105 drop
	}
}
```

### What happened

For each of the three forged packets, the `fib` lookup asked the routing table for `192.168.10.10`
restricted to eth1.30. It found no route and dropped the packet: `packets 3`.

The `raw` priority (−300) runs before conntrack (−200), so the drops cost no table entries. That
matters when the forgery is a flood. Genuine traffic is unaffected: pc1's packets arrive on
eth1.10, exactly where the route to pc1 points.

<details class="deeper"><summary>Going deeper: strict, loose, and the asymmetric-routing trap</summary>

Strict mode (`iif` in the lookup) fails on networks where traffic legitimately comes back by another
path: two uplinks, or Equal-Cost Multi-Path (ECMP). Loose mode, `fib saddr oif missing drop`, only
checks that the source is routable at all. It stops bogus and unallocated sources, but not a camera
pretending to be pc1. Use strict at the edge of a zone, where there is only one way in.

The same idea at the Internet edge is `inet-anti-spoofing`, from Best Current Practice (BCP) 38 and
Request for Comments (RFC) 3704.

</details>

<details class="deeper"><summary>Going deeper: what the fib expression looks up</summary>

`fib` asks the kernel's routing table a question built from the packet's fields, the same lookup the
kernel would make to forward a packet:

- `fib saddr . iif oif` looks up a route *to* the source address, as if r1 were going to reply,
  limited to routes through the input interface, and returns the output interface. `missing` means
  the lookup found nothing.
- `fib saddr oif` drops the `iif` restriction (loose mode).
- `fib daddr type` returns the address type of the destination (`local`, `broadcast`,
  `multicast`, `unicast`), used for rules such as `fib daddr type local` in a prerouting chain.

In an `inet` table the same rule checks IPv4 and IPv6. The kernel's sysctl for this,
`net.ipv4.conf.<if>.rp_filter` (1 strict, 2 loose), covers IPv4 only; the nftables rule works for
both, can carry a counter or a log statement, and sits at the priority you choose.

The check is only as good as the routing table: a default route through eth1.30 would make every
source look legitimate there.
</details>

```quiz
question: "What does fib saddr . iif oif missing drop check?"
choices:
  - text: "Whether a route to the packet's source address would leave by the ingress interface it arrived on"
    correct: true
    why: "If not, the source address is forged (or the routing is asymmetric) and the packet is dropped."
  - text: "Whether the destination address is reachable"
    why: "That's a lookup on the destination (daddr); this rule looks up the source."
  - text: "Whether the source Media Access Control (MAC) address matches the source IP address"
    why: "fib consults the routing table; it knows nothing about MAC addresses."
```

## Summary

- VLANs separate broadcast domains. Once a router joins them, every VLAN can reach every other one
  through it until a policy says no.
- Segmentation is two things: separate networks, and a policy where they meet. Here they meet at r1.
- You built that policy with one chain per allowed zone pair and default deny. The camera kept its DNS
  and lost everything else.
- The sender writes the source address, so a rule based on the source alone trusts whoever writes
  it.
- A strict reverse-path check asks whether the route back to the source leaves by the interface the
  packet came in on. You used it to drop and count a forged staff address.
- Run before connection tracking, the check costs no table entries when the forgery is a flood.
- Strict mode needs symmetric routing. Loose mode asks only whether the source is routable, so it
  doesn't stop a camera pretending to be a staff PC.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segmentation | splitting a network so a problem in one part can't reach the others freely | Segmentation, and why VLANs alone aren't it |
| Inter-VLAN firewall | the policy at the router where the VLANs meet | Segmentation, and why VLANs alone aren't it |
| VLAN subinterface | r1's own interface for one VLAN on the trunk, used as a zone key | The policy for this office |
| Double tagging | a frame with two VLAN tags that loses the outer one and lands in another VLAN | The 802.1Q tag, and attacks on the VLAN boundary itself (fold) |
| Reverse-path check (uRPF) | tests whether a packet's source would be reached through the interface it arrived on | Trusting a source address |
| Strict and loose mode | the route must leave by the arrival interface; or any route to the source is enough | Strict, loose, and the asymmetric-routing trap (fold) |
| Ingress filtering | a provider drops packets whose source doesn't belong to the network behind it | Trusting a source address |
| Spoofed packet | a packet with a forged source address | Part 2 — A forged staff address |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-segmentation-vlan-zones
```

## Security lens

- A VLAN with a router and no policy is a single network with extra steps. Audit by asking
  "which VLAN pairs can reach which ports" (here: `nft list map inet seg zones`).
- A hijacked camera's first move is usually a scan of its neighbors; the policy drops it at r1, and
  logging the drops (`security-firewalls-logging`) turns it into an alert.
- Forged sources defeat every address-based rule further in; check the source at the first router.

## Further consideration

1. Cameras often need to reach a cloud service on the Internet. How would you allow that without
   letting them reach the staff network, and where would the rule go?
2. Is the inter-VLAN firewall a bottleneck? What changes when the "router" is a Layer 3 switch that
   forwards in hardware and has only stateless access lists?

## Reference

- [nftables wiki: Matching routing information (fib)](https://wiki.nftables.org/wiki-nftables/index.php/Matching_routing_information): `fib saddr . iif oif missing` (Part 2)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): priorities `raw` (−300) and conntrack (−200) (Part 2)
- [RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2): strict reverse path forwarding (Part 2); a simple, cheap, fast and dynamic filter that needs symmetric routing, Baker and Savola, March 2004 (Concepts, Introduction)
- [RFC 2827 §1: Network Ingress Filtering (BCP 38)](https://www.rfc-editor.org/rfc/rfc2827.html#section-1), Ferguson and Senie, May 2000: why ingress filtering against forged sources, and its limits (Concepts, Introduction)
- [Cisco: Inter-Switch Link and IEEE 802.1Q Frame Format (Document ID 17056)](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.pdf): the 802.1Q tag fields (Concepts fold)
- [Cisco Campus Wired LAN Design Guide (CVD, August 2013)](https://www.cisco.com/c/dam/en/us/td/docs/solutions/CVD/Aug2013/CVD-CampusWiredLANDesignGuide-AUG13.pdf): double-tagging VLAN hopping and the unused native VLAN (Concepts fold)
- [Cisco: Best practices for Catalyst 4500/4000, 5500/5000 and 6500/6000 switches (Document ID 13414)](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-4500-series-switches/13414-103.html): DTP modes, `nonegotiate`, trunking disabled on host ports (Concepts fold)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` (fold)
- [nft(8): FIB expressions](https://www.netfilter.org/projects/nftables/manpage.html): `fib` lookups and result types (fold)
- [NIST SP 800-215, Guide to a Secure Enterprise Network Landscape](https://csrc.nist.gov/pubs/sp/800/215/final): segmentation of IoT devices (Concepts)
