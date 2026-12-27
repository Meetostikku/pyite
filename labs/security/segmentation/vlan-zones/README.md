# VLANs as zones: the inter-VLAN firewall

## Before you start

- `switching-vlans` and `switching-inter-vlan-routing`: access ports, trunks, and a router on a stick.
- `security-firewalls-zones`: zone pairs, verdict maps and default deny on nftables.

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
- [RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704#section-2.2): strict reverse path forwarding (Part 2)
- [Cisco: Inter-Switch Link and IEEE 802.1Q Frame Format (Document ID 17056)](https://www.cisco.com/c/en/us/support/docs/lan-switching/8021q/17056-741-4.pdf): the 802.1Q tag fields (Concepts fold)
- [Cisco Campus Wired LAN Design Guide (CVD, August 2013)](https://www.cisco.com/c/dam/en/us/td/docs/solutions/CVD/Aug2013/CVD-CampusWiredLANDesignGuide-AUG13.pdf): double-tagging VLAN hopping and the unused native VLAN (Concepts fold)
- [Cisco: Best practices for Catalyst 4500/4000, 5500/5000 and 6500/6000 switches (Document ID 13414)](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-4500-series-switches/13414-103.html): DTP modes, `nonegotiate`, trunking disabled on host ports (Concepts fold)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` (fold)
- [nft(8): FIB expressions](https://www.netfilter.org/projects/nftables/manpage.html): `fib` lookups and result types (fold)
- [NIST SP 800-215, Guide to a Secure Enterprise Network Landscape](https://csrc.nist.gov/pubs/sp/800/215/final): segmentation of IoT devices (Concepts)
