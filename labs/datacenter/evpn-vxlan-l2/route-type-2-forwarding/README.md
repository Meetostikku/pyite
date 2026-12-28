# Route Type 2 (MAC/IP) and VXLAN forwarding

## Before you start

- `dc-evpn-vxlan-l2-route-type-3-imet`: Route Type 3, Inclusive Multicast Ethernet Tag (IMET), and ingress replication on `leaf1`.
- From the earlier labs in this series: Route Distinguishers and Route Targets, Route Reflectors, and what a flood list does.
- From switching: how a bridge learns a Media Access Control (MAC) address from a frame's source and lets it age out, and how a host uses the Address Resolution Protocol (ARP).

## Scenario

`leaf1` is now advertising its Route Type 3 IMET route for `tenant-a`. It is waiting for `leaf2` to join the same Ethernet Virtual Private Network (EVPN) instance, `evi 10`, for Virtual Extensible LAN (VXLAN) Network Identifier (VNI) `10010`.

Once `leaf2` joins with the matching Route Target `target:65500:10010`, both leaves fill their flood lists. Each leaf is a VXLAN Tunnel Endpoint (VTEP) for this stretched Local Area Network (LAN). They can then advertise their hosts' Media Access Control (MAC) and Internet Protocol (IP) addresses in Border Gateway Protocol (BGP). In this lab you complete `leaf2`, and watch EVPN Route Type 2 drive VXLAN unicast forwarding between `h1` and `h2`.

| Node | Role | VTEP address | Host | Subnet (VNI `10010`) |
|------|------|---------|------|----------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `h1` | `192.168.10.10/24` |
| `leaf2` | Leaf / VTEP | `10.255.0.12` | `h2` | `192.168.10.20/24` |

## Concepts for this lab

In the previous lab `leaf1` originated Route Type 3 (IMET) for `tenant-a` (`dc-reading-vxlan-evpn-l2` covers the full EVPN Layer 2 architecture). Here you complete `leaf2` and watch **EVPN Route Type 2 (MAC/IP Advertisement)** replace data-plane flooding with unicast VXLAN forwarding.

### EVPN Route Type 2 and control-plane MAC learning

The flood list from the last lab answers one question: who is in this LAN? It doesn't say where a given host is. Without that answer, every frame to that host would be copied to every leaf. Plain VXLAN finds out by watching traffic. It notes which VTEP each source MAC came from ([Request for Comments (RFC) 7348 §4.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.1)). So a leaf learns about a host only after a frame from it has arrived. EVPN lets the host's own leaf announce it instead.

`h1` sends an Address Resolution Protocol (ARP) frame, and `leaf1` hears it on `ethernet-1/3.0`. `leaf1` learns `h1`'s MAC locally, by ordinary Ethernet source learning. The entry shows `Type: learnt`, with the normal 300-second local MAC aging timer ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-learning.yang)). Straight away, `leaf1`'s BGP process originates an **EVPN Route Type 2 (MAC/IP Advertisement)** (RFC 7432 §7.2). Now every remote VTEP in `tenant-a` learns where `h1` lives, without waiting for unknown-unicast flooding.

Learning therefore happens in two halves. Toward its own servers, a leaf must support ordinary Ethernet learning, so the servers behave as on any LAN. Between leaves, RFC 7432 requires learning through BGP ([RFC 7432 §9](https://www.rfc-editor.org/rfc/rfc7432.html#section-9)).

A remote leaf needs to know which host this is, which LAN it is in, and how to reach it. Each Route Type 2 Network Layer Reachability Information (NLRI), the part of the update that names the route, answers with these fields:

- the leaf's **Route Distinguisher (RD)**, `10.255.0.11:10`;
- a 10-byte **Ethernet Segment Identifier (ESI)**, all zeros (`00:00:...:00`) for a server connected to one leaf only (single-homed);
- the **Ethernet Tag ID**, `0`;
- the 48-bit **MAC Address**;
- an optional **IP Address**, filled in when the leaf reads hosts' ARP or Neighbor Discovery (ND) messages (snooping);
- a 24-bit **Multiprotocol Label Switching (MPLS) Label1** field, carrying the Layer 2 VNI `10010` (RFC 8365 §5.1.3).

Not all of these identify the route. For route key processing, RFC 7432 counts only the Ethernet Tag, the MAC, the IP and the two lengths as the prefix. The ESI and the labels are attributes ([RFC 7432 §7.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.2)). So when a leaf changes the VNI it advertises for a MAC, that replaces the old route and doesn't add a second one.

Because the IP address is part of the key, a host with two IP addresses gets a route for each. A leaf may also send a MAC-only route beside them. RFC 7432 gives the reason: when an ARP entry times out, its MAC and IP route is withdrawn, but the MAC itself isn't lost ([RFC 7432 §10](https://www.rfc-editor.org/rfc/rfc7432.html#section-10)).

On SR Linux, a purely bridged MAC Virtual Routing and Forwarding (MAC-VRF) instance needs proxy-ARP or proxy-ND turned on before it learns IP addresses to advertise ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). This lab leaves both off, so its routes carry only MACs.

The route's BGP next hop is `10.255.0.11`, preserved by the spine Route Reflector. It is tagged with `target:65500:10010`, plus the VXLAN encapsulation extended community (Tunnel Type `8`; [RFC 9012 §4.1](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.1) defines the community and [§3.2.1](https://www.rfc-editor.org/rfc/rfc9012.html#section-3.2.1) the VXLAN type).

```figure
type: header
title: EVPN Route Type 2, MAC/IP Advertisement, from leaf1 for h1
note: "Layout from RFC 7432 §7.2."
fields:
  - {name: Route Type, bits: 8, value: 2, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:10", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: MAC Address Length, bytes: 1, value: 48, about: "Length in bits of the MAC address that follows"}
  - {name: MAC Address, bytes: 6, highlight: true, about: "The host MAC address being advertised"}
  - {name: IP Address Length, bytes: 1, about: "Length in bits of the IP address that follows: 0, 32 (IPv4) or 128 (IPv6)"}
  - {name: IP Address, bytes: "0-16", about: "Optional host IP address: absent, 4 bytes (IPv4) or 16 bytes (IPv6)"}
  - {name: MPLS Label1, bytes: 3, value: 10010, highlight: true, about: "Carries the Layer 2 VNI of the MAC-VRF in EVPN over VXLAN"}
  - {name: MPLS Label2, bytes: "0-3", about: "Optional second label, used for Layer 3 (routed) forwarding"}
```

`leaf2` imports this route into `tenant-a`'s bridge table. It installs `h1`'s MAC pointing at `vxlan1.10` (`vtep: 10.255.0.11`, `vni: 10010`), with `Type: evpn` and `Aging: N/A`. Remote EVPN MAC entries never age out on their own. They stay until `leaf1` withdraws the route, after `h1` goes silent locally or `ethernet-1/3` goes down.

```show
title: A MAC learned on a port becomes a route on every leaf
text: Simulated. h1's MAC, from local learning on leaf1 to an evpn entry on leaf2.
tables:
  "leaf1: tenant-a MAC table":
    columns: [MAC, destination, type, aging]
    rows: []
  "leaf2: tenant-a MAC table":
    columns: [MAC, destination, type, aging]
    rows: []
simulate:
  - caption: h1 sends any frame, here its ARP request. leaf1 learns the source MAC on ethernet-1/3.0, an ordinary learned entry with a 300-second aging timer.
    send: [{from: h1, to: leaf1, label: "src MAC h1", color: "#e8590c"}]
    tables: {"leaf1: tenant-a MAC table": {set: [["h1 MAC", ethernet-1/3.0, learned, "300"]]}}
  - caption: leaf1 originates a type 2 route, RD 10.255.0.11:10, ESI all zeros, h1's MAC, Label1 VNI 10010, next hop 10.255.0.11, RT target:65500:10010.
    send: [{from: leaf1, to: spine1, label: "type 2 · h1 · VNI 10010", color: "#1c7ed6"}]
  - caption: spine1 reflects it unchanged; leaf2 imports it into tenant-a as an evpn entry pointing at the tunnel, with no aging.
    send: [{from: spine1, to: leaf2, label: "type 2 · NH 10.255.0.11", color: "#1c7ed6"}]
    tables: {"leaf2: tenant-a MAC table": {set: [["h1 MAC", "vxlan1.10 vtep .11", evpn, "N/A"]]}}
  - caption: h1 goes silent for 300 seconds. leaf1's local entry ages out, leaf1 withdraws the route, and only then does leaf2's evpn entry disappear.
    send: [{path: [leaf1, spine1, leaf2], label: "WITHDRAW type 2 · h1", color: "#c92a2a"}]
    tables: {"leaf1: tenant-a MAC table": {del: ["h1 MAC"]}, "leaf2: tenant-a MAC table": {del: ["h1 MAC"]}}
```

The price of all this is a route per host. Every new host, move and timeout becomes a BGP update that reaches each leaf in the LAN. A leaf also knows only what BGP has told it, so a route that is late or missing means flooding, or traffic sent to the wrong place.

Suppose `h1` later migrates live from `leaf1` to `leaf2`, keeping the same MAC address. Which leaf owns the MAC now? EVPN settles it with the **MAC Mobility Extended Community** (RFC 7432 §15):

1. `leaf2` sees a MAC on a local port that it knew through EVPN.
2. It raises the mobility sequence number from `0` to `1`, and advertises a new Route Type 2.
3. `leaf1` sees the higher sequence number. It withdraws its older route and points its bridge table at `leaf2`.

The old leaf can't detect the move by itself. It learned the MAC from traffic, and all it notices is silence. The new route is its signal to withdraw. And why a number? A MAC can move several times, so several withdrawals and new routes may be on their way through BGP at once. The number lets every leaf settle on the latest one ([RFC 7432 §15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15)). Until the new route arrives, the other leaves keep sending to the old place.

The sequence number travels in an 8-byte extended community attached to the Type 2 route. This is the one `leaf2` would attach in the move above:

```figure
type: header
title: MAC Mobility extended community, sequence number 1
note: "Layout from RFC 7432 §7.7; the value is the first move in the card below."
fields:
  - {name: Type, bits: 8, value: "0x06", about: "EVPN extended community, transitive"}
  - {name: Sub-Type, bits: 8, value: "0x00", about: "MAC Mobility"}
  - {name: Flags, bits: 8, value: 0, about: "lowest bit is Sticky/static: 1 means this MAC may never move"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: Sequence Number, bits: 32, value: 1, highlight: true, about: "the higher number wins; the RFC requires handling wraparound"}
```

The bytes are `06 00 00 00 00 00 00 01`. RFC 7432 §15 sets the rules for the number:

- A leaf that advertises a MAC for the first time sends **no** MAC Mobility community at all. A route without one counts as sequence `0`.
- A leaf may see on a local port a MAC it had learned through EVPN from a different Ethernet segment. It advertises that MAC with the received sequence number plus one. Here `leaf1`'s route had no community, so `leaf2` sends `1`; a move back would carry `2`.
- Every leaf keeps the route with the highest number, and the leaf with the older one withdraws it. If two leaves advertise the same number, the one with the lowest IP address wins.

The sticky bit is for MACs an operator configures as static, which must never move. Such a MAC is advertised with the flag set and sequence `0`. A leaf that has received that route, and later learns the same MAC on a local port, must alert the operator (RFC 7432 §15.2). The aim is to limit spoofed MAC addresses ([RFC 7209 §11](https://www.rfc-editor.org/rfc/rfc7209.html#section-11)).

Why is duplicate detection, described after the next card, needed? Two hosts misconfigured with the same MAC would otherwise make leaves raise the sequence number back and forth without end.

```show
title: MAC Mobility settles a live migration
text: Simulated. A virtual machine on h1's server moves to the server behind leaf2, keeping its MAC.
simplifies: h2's node stands in for the VM's new home; the migration itself is not shown.
tables:
  "Best type 2 route for the VM's MAC":
    columns: [VTEP, sequence]
    rows:
      - [10.255.0.11, "0"]
simulate:
  - caption: After the move the VM sends a frame on leaf2. leaf2 knew this MAC as an evpn entry behind leaf1, and now sees it on a local port.
    send: [{from: h2, to: leaf2, label: "src MAC vm", color: "#e8590c"}]
  - caption: leaf2 advertises a new type 2 route carrying the MAC Mobility extended community with sequence number 1.
    send: [{path: [leaf2, spine1, leaf1], label: "type 2 · vm · seq 1", color: "#1c7ed6"}]
    tables: {"Best type 2 route for the VM's MAC": {set: [[10.255.0.12, "1"]]}}
  - caption: leaf1 sees a higher sequence than its own route, withdraws it, and points the MAC at vxlan1.10 toward 10.255.0.12.
    send: [{path: [leaf1, spine1, leaf2], label: "WITHDRAW · seq 0", color: "#c92a2a"}]
    tables: {"Best type 2 route for the VM's MAC": {del: [10.255.0.11]}}
```

Two more RFC 7432 features build directly on Route Type 2:

- **ARP suppression** (RFC 7432 §10) uses the optional IP address inside Route Type 2. It fills a proxy-ARP cache on every remote leaf, a table from which the leaf answers in the host's place. Then `leaf1` can answer `h1`'s ARP request for `h2` locally, instead of flooding it via Route Type 3. In a large LAN each ARP broadcast lands on every host, and most of them aren't the one being asked for ([RFC 9161 §1.1](https://www.rfc-editor.org/rfc/rfc9161.html#section-1.1)).
- **MAC duplication detection** (RFC 7432 §15.1) watches for a MAC that keeps moving between leaves. The RFC's defaults are 5 moves within a 180-second timer, both configurable. The leaf must then alert the operator, and stop sending and processing routes for that MAC until someone steps in. SR Linux 25.10 has it on by default, with 5 moves in a 3-minute window. It keeps the MAC where it was, drops frames from it on other ports, and starts over after 9 minutes ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang)).

```show
title: ARP suppression answers locally
text: Simulated. Not configured in this lab, whose routes carry only MACs. Here leaf2's route carries h2's IP too.
simulate:
  - caption: Suppose leaf2's type 2 route for h2 carries both its MAC and its IP, 192.168.10.20. leaf1 puts the pair in its proxy-ARP cache.
    send: [{path: [leaf2, spine1, leaf1], label: "type 2 · h2 MAC + IP", color: "#1c7ed6"}]
  - caption: h1 broadcasts an ARP request for 192.168.10.20.
    send: [{from: h1, to: leaf1, label: "ARP who-has .20", color: "#e8590c"}]
  - caption: leaf1 answers it itself with h2's MAC. The broadcast is never replicated across the fabric.
    send: [{from: leaf1, to: h1, label: "ARP reply · h2 MAC", color: "#c2255c"}]
    ports: {leaf1:e1-3: {text: proxy-ARP, tone: ok}}
```

<details class="deeper"><summary>Going deeper: the life of one MAC address in an EVPN fabric</summary>

Follow `h1`'s MAC from its first frame to the moment it disappears:

1. **Learned locally.** `h1` sends any frame. `leaf1`'s MAC-VRF learns the source MAC on its access port, exactly as a classic switch does, and starts its aging timer (300 seconds by default).
2. **Advertised.** `leaf1` originates a Type 2 route: RD, ESI 0, Ethernet Tag 0, MAC, maybe IP, Label1 = VNI 10010, next hop `10.255.0.11`, Route Target (RT) and encapsulation communities.
3. **Reflected and installed.** The spines reflect it unchanged. `leaf2` imports it by RT and installs the MAC pointing at VTEP `10.255.0.11`. That remote entry has no timer of its own.
4. **Refreshed by traffic.** Each frame from `h1` resets the timer on `leaf1`. Traffic *to* `h1` doesn't, on any leaf: only the host's own frames prove it is still there.
5. **Aged and withdrawn.** If `h1` is silent for 300 seconds, `leaf1` deletes the entry and withdraws the Type 2 route; every other leaf removes its copy. Frames for `h1` are then unknown unicast again and get flooded to every VTEP on the flood list until `h1` speaks.

**The silent-host trap.** A server's ARP cache can outlive the switch's MAC table. Linux treats a neighbor as reachable for about 30 seconds by default, but a stale entry stays in the cache until garbage collection removes it, and the collector doesn't run while the cache holds fewer than 128 entries by default ([arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html)).

A host that only receives traffic (a backup target, a syslog collector) can age out of the fabric while senders still have its MAC cached. Then every packet to it is flooded.

Two fixes are to make the MAC timer longer than the ARP timer, or to let the leaf keep MAC+IP bindings alive with periodic ARP probes. SR Linux can send such probes for its proxy-ARP entries, but the refresh timer is off by default ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)). You can watch the timer and the entry types in `show network-instance tenant-a bridge-table mac-table all`.

**Unknown unicast policy.** Because EVPN advertises every known MAC, a frame for an unknown MAC can be a sign of a silent host or of something wrong. RFC 7432 leaves flooding such frames as "an administrative choice" ([RFC 7432 §12](https://www.rfc-editor.org/rfc/rfc7432.html#section-12)). Turning it off saves copies; keeping it on still reaches silent hosts. The choice decides whether the silent-host trap shows up as flooding or as loss.

</details>

### Reading the `show` output in this lab

In `show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination`:

| Column | Meaning |
|---|---|
| `VTEP Address` | Remote VTEP loopback (`10.255.0.12`) learned from Route Type 3 IMET |
| `Egress VNI` | VNI (`10010`) stamped into VXLAN headers replicated to that VTEP |
| `Multicast-forwarding` | `BUM` — used for Broadcast, Unknown Unicast, and Multicast ingress replication |
| `NextHop Oper-State` | `up` confirms the underlay has a valid route to `10.255.0.12/32` |

In `show network-instance tenant-a bridge-table mac-table all`:

| Column | Meaning |
|---|---|
| `Address` | 48-bit host MAC address |
| `Destination` | Local access port (`ethernet-1/3.0`) or remote VXLAN tunnel (`vxlan1.10 vtep:10.255.0.12 vni:10010`) |
| `Type` | `learnt` (data-plane source learning on a local port) vs `evpn` (control-plane BGP Route Type 2) |
| `Aging` | Seconds remaining before local aging (`285`) vs `N/A` (BGP-controlled, withdrawn only by the remote leaf) |

## How control-plane MAC learning replaces blind flooding

Once `leaf2` joins `evi 10` with the matching Route Target `target:65500:10010`, both leaves exchange Route Type 3 IMET updates. Each adds the other to its ingress-replication flood list. Trace what happens the first time `h1` pings `h2`:

1. `h1` broadcasts an ARP request for `192.168.10.20` on `leaf1 e1-3`.
2. `leaf1` learns `h1`'s MAC locally (`type: learnt`). It advertises the MAC in a **BGP EVPN Route Type 2** with VNI `10010` and next hop `10.255.0.11`. It also replicates the ARP broadcast inside VXLAN to `10.255.0.12`.
3. `leaf2` strips the VXLAN header and forwards the ARP to `h2`. It receives `h2`'s unicast ARP reply, learns `h2`'s MAC locally, and advertises `h2`'s **Route Type 2** back to `leaf1`.
4. Every Internet Control Message Protocol (ICMP) echo request and reply now travels as **unicast VXLAN**, over User Datagram Protocol (UDP) port 4789, straight between `10.255.0.11` and `10.255.0.12`. Nothing is flooded.

Step through the four numbered steps above, with what each leaf sends.

```show
title: EVPN Type 2 MAC learning and VXLAN unicast forwarding
text: "Step through the flood list, the first ARP, the two Type 2 routes and the unicast ping. After Task 1, run the test Ping h1 → h2 across VXLAN VNI 10010 from Tests, while Live animates real VXLAN UDP/4789 packets on leaf1–spine1."
live: {link: "leaf1:e1-1", filter: "udp port 4789", label: "VXLAN VNI 10010", color: "#e8590c"}
simplifies: Routes are drawn through spine1 only; spine2 reflects the same routes. The ECMP hash that picks a spine for each VXLAN packet is an example.
simulate:
  - caption: With Task 1 done, leaf2 advertises its own Type 3 route. spine1 reflects it, and leaf1 adds 10.255.0.12 to the flood list for VNI 10010.
    send:
      - {path: [leaf2, spine1, leaf1], label: "EVPN Type 3 IMET (10.255.0.12)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 3 (IMET), Originator IP: 10.255.0.12, RT: "target:65500:10010", Next hop: 10.255.0.12}, tag: [Route type, Originator IP]}
  - caption: h1 broadcasts an ARP request for 192.168.10.20. leaf1 learns h1's MAC on e1-3, wraps the broadcast in VXLAN with VNI 10010 and sends one unicast copy to each VTEP on the flood list, here 10.255.0.12. leaf2 unwraps it for h2.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "VXLAN ARP Broadcast", color: "#2b8a3e", pdu: {proto: VXLAN + ARP, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, UDP dst port: "4789", VNI: "10010", Inner: "ARP who-has 192.168.10.20"}, tag: [VNI, Inner]}
  - caption: leaf1 advertises h1's MAC in a Type 2 route with next hop 10.255.0.11. leaf2 installs it as type evpn, with no aging timer.
    send:
      - {path: [leaf1, spine1, leaf2], label: "EVPN Type 2 MAC (h1)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 2 (MAC/IP), MAC: h1's MAC, VNI: "10010", Next hop: 10.255.0.11}, tag: [Route type, MAC]}
  - caption: h2's ARP reply teaches leaf2 h2's MAC on its e1-3, and leaf2 advertises it the same way. Now each leaf knows exactly which VTEP holds the other host.
    send:
      - {path: [leaf2, spine1, leaf1], label: "EVPN Type 2 MAC (h2)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 2 (MAC/IP), MAC: h2's MAC, VNI: "10010", Next hop: 10.255.0.12}, tag: [Route type, MAC]}
  - caption: The echo request goes as unicast VXLAN straight to leaf2's VTEP. The underlay hashes the outer UDP header onto either spine; this one crosses spine2.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "VXLAN ICMP Echo", color: "#e8590c", pdu: {proto: VXLAN + ICMP, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, VNI: "10010", Inner: "192.168.10.10 > 192.168.10.20"}, tag: [Outer dst, VNI]}
  - caption: The reply is unicast VXLAN in the other direction, hashed on its own, here via spine1. Nothing is flooded any more.
    send:
      - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN ICMP Reply", color: "#c2255c", pdu: {proto: VXLAN + ICMP, Outer src: 10.255.0.12, Outer dst: 10.255.0.11, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst, VNI]}
```

**Predict.** After `leaf2` joins `evi 10` and `h1` pings `h2`, what MAC entry `type` will `leaf1` show for `h1` vs `h2`, and what will `h1`'s ARP table (`ip neigh`) show for `192.168.10.20`?

**Task 1.** On `leaf2`, bind two protocols to `tenant-a`:

- `bgp-evpn`, with `evi 10` and `vxlan-interface vxlan1.10`;
- `bgp-vpn`, with `export-rt` and `import-rt` both set to `target:65500:10010`.

```on:leaf2
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 admin-state enable
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 vxlan-interface vxlan1.10
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 evi 10
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target export-rt target:65500:10010
set / network-instance tenant-a protocols bgp-vpn bgp-instance 1 route-target import-rt target:65500:10010
commit now
```

Run **Ping h1 → h2 across VXLAN VNI 10010** from **Tests** (or below), then inspect the flood list, MAC table, and EVPN Type 2 routes on `leaf1`:

```bash on:h1
ping -c 4 -W 1 192.168.10.20
ip neigh show dev eth1
```

```on:leaf1
show tunnel-interface vxlan1 vxlan-interface bridge-table multicast-destinations destination
show network-instance tenant-a bridge-table mac-table all
show network-instance default protocols bgp routes evpn route-type 2 summary
```

```vendors
eos:
  cmd: |
    show mac address-table dynamic
    show bgp evpn route-type mac-ip
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Look at the flood list and MAC table (notice remote `evpn` MACs have `Aging: N/A`, because they remain until the remote leaf withdraws them):

```text
| VTEP Address | Egress VNI | Multicast-forwarding | NextHop Oper-State |
| 10.255.0.12  | 10010      | BUM                  | up                 |

| Address           | Destination                                       | Type   | Aging |
| AA:C1:AB:6F:30:AA | vxlan-interface:vxlan1.10 vtep:10.255.0.12 vni:10010 | evpn | N/A |
| AA:C1:AB:D7:75:B9 | ethernet-1/3.0                                    | learnt | 285   |
```

Open **Capture** on `leaf1–spine1` or `leaf1–spine2` with the **VXLAN** preset (`udp port 4789`). Then run **Ping h1 → h2 across VXLAN VNI 10010**. You'll see the outer IP header (`10.255.0.11 → 10.255.0.12`), UDP port `4789` and `VNI: 10010`. Inside sits the untouched inner Ethernet + ICMP frame.

### What happened

When `leaf2` committed `bgp-evpn`, both leaves imported each other's Route Type 3 IMET routes into `multicast-destinations`. That turned on ingress replication for `h1`'s ARP broadcast. As soon as `h1` and `h2` spoke, each leaf learned two hosts in two ways:

- its local host by data-plane source MAC learning (`learnt`);
- the remote host from a BGP EVPN Route Type 2 (`evpn`), pointing at `vxlan1.10` with VTEP `10.255.0.12` or `10.255.0.11`.

As far as `h1` and `h2` can tell, `ip neigh` shows them on the same Layer 2 (L2) wire. They know nothing of the routed Layer 3 (L3) fabric underneath.

> **Think about it:** Suppose `h1` disconnects from `leaf1` and migrates live to a new port on `leaf2` while keeping the same MAC address. How does EVPN stop `leaf1` and `leaf2` from fighting over who owns that MAC (hint: RFC 7432 MAC Mobility extended community)?

```quiz
question: "After the ping, leaf1 lists h1's MAC as `learnt` and h2's as `evpn`. Why the difference?"
choices:
  - text: "leaf1 saw h1's frames on its own port, but learned h2 only from leaf2's type 2 route"
    correct: true
    why: "Local hosts are learned from source MACs in the data plane; remote hosts arrive through BGP EVPN."
  - text: "h2 is on a different VNI"
    why: "Both hosts are in VNI 10010; the type reflects how the MAC was learned, not which VNI."
  - text: "leaf1 learned h2 from the VXLAN packets' inner source MAC"
    why: "That's flood-and-learn. With EVPN, remote MACs come from the control plane, which is why they show `evpn`."
```

```quiz
question: "Why does the evpn entry for h2 on leaf1 show `Aging: N/A`?"
choices:
  - text: "It stays until leaf2 withdraws the type 2 route; leaf1 never ages it on its own"
    correct: true
    why: "leaf2 owns the MAC and ages it locally; its BGP withdrawal is what removes the remote copies."
  - text: "It is a static MAC configured by the operator"
    why: "Nothing was configured by hand; it was learned through BGP EVPN."
  - text: "Aging is disabled on every MAC once EVPN is enabled"
    why: "Local learned entries still age, as h1's `285` shows."
```

```quiz
question: "After the first ping, h1 pings h2 again a minute later. Does leaf1 flood anything to reach h2?"
choices:
  - text: "No; it already has h2's MAC from a type 2 route, so the echo goes as unicast VXLAN"
    correct: true
    why: "Once both MACs are known, every frame between h1 and h2 is single-copy unicast to the other VTEP."
  - text: "Yes, each ping starts with a flooded ARP"
    why: "h1's ARP cache still holds h2's MAC, and leaf1 knows h2's location; nothing unknown needs flooding."
  - text: "Yes, ICMP is always sent as BUM traffic"
    why: "ICMP echo is unicast to h2's MAC; only broadcasts and unknown destinations are flooded."
```

## Summary

- A flood list says who is in a LAN, but not where a host is. Route Type 2 lets the host's own leaf announce it, so other leaves don't have to wait for a frame.
- Toward its servers a leaf learns MACs from traffic. Between leaves it learns them through BGP.
- A remote entry has no aging timer. It goes when the other leaf withdraws the route, after the host has been silent there.
- The price is one route per host, and every new host, move and timeout becomes a BGP update to each leaf in the LAN.
- When a host moves, the new leaf advertises its MAC with a higher sequence number. That tells the old leaf to withdraw its route.
- Duplicate detection stops leaves from raising that number without end when two hosts share one MAC.
- You joined the second leaf, and both flood lists filled. After the ping, each leaf showed its local host as learned by source MAC and the remote one as coming from BGP, and the pings crossed as unicast VXLAN.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route Type 2 | The EVPN route that announces a host's MAC address, and optionally its IP address | EVPN Route Type 2 and control-plane MAC learning |
| Local learning | Reading a host's MAC from the source of a frame on an access port | EVPN Route Type 2 and control-plane MAC learning |
| Label1 | The field of the route that carries the Layer 2 VNI | EVPN Route Type 2 and control-plane MAC learning |
| MAC Mobility community | The sequence number that settles which leaf owns a MAC after a move | EVPN Route Type 2 and control-plane MAC learning |
| Sticky MAC | A MAC configured as static, which must never move | EVPN Route Type 2 and control-plane MAC learning |
| ARP suppression | A leaf answering an ARP request itself from the addresses in Type 2 routes | EVPN Route Type 2 and control-plane MAC learning |
| MAC duplication detection | Watching for a MAC that keeps moving between leaves | EVPN Route Type 2 and control-plane MAC learning |
| Evpn entry | A MAC table entry that came from BGP, with no aging timer | Reading the show output in this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-2-forwarding
```

## Security lens

- A compromised host on `leaf2` may spoof another server's MAC address. That triggers a Route Type 2 update, which pulls traffic for that MAC away from `leaf1` (MAC hijacking) or causes rapid MAC-move churn across the control plane.
- Flooding the access port with thousands of random source MAC addresses generates thousands of EVPN Type 2 BGP updates, threatening control-plane memory on every leaf in the tenant.
- Notice it: `show network-instance tenant-a bridge-table mac-table all` shows a MAC flapping between `learnt` and `evpn`, or an unusually high MAC count.
- Stop it: keep EVPN MAC duplication detection on (RFC 7432 §15.1), as it is by default, to contain flapping MACs, set per-port MAC limits on host interfaces, and enable ARP inspection / static bindings for sensitive servers.

## Further consideration

1. Even with EVPN Route Type 2 advertising every MAC, why did `h1`'s first ARP request still have to flood across VXLAN via Route Type 3, and how does EVPN ARP suppression reduce that flooding?
2. Why do remote `evpn` MAC entries show `Aging: N/A` instead of aging out locally after 300 seconds?

## Background

**What EVPN was asked to do.** The 2014 requirements for EVPN asked for sticky MACs, to limit spoofed MAC addresses. They also asked that a MAC appearing in two places be detected, "whether inadvertently or maliciously" ([RFC 7209 §11](https://www.rfc-editor.org/rfc/rfc7209.html#section-11)).

They also asked that flooding unknown frames be a choice, not a rule ([RFC 7209 §9](https://www.rfc-editor.org/rfc/rfc7209.html#section-9)).

## Reference

- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): BGP MPLS-Based Ethernet VPN. §7.2: EVPN Route Type 2 (MAC/IP Advertisement); §7.7: MAC Mobility extended community layout (type 0x06, sub-type 0x00, sticky flag); §10: ARP suppression (proxy ARP from Route Type 2); §15–15.2: sequence-number rules, duplicate detection defaults M = 180 s and N = 5, sticky MACs (Concepts)
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): VNI encoding in EVPN Route Type 2 for VXLAN
- [RFC 7348 §4.1](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.1): VXLAN learning from the source addresses of received frames
- [RFC 7432 §7.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-7.2): which Type 2 fields form the key; [§9](https://www.rfc-editor.org/rfc/rfc7432.html#section-9): local and remote learning; [§10](https://www.rfc-editor.org/rfc/rfc7432.html#section-10): one route per IP address, and MAC-only routes; [§12](https://www.rfc-editor.org/rfc/rfc7432.html#section-12): flooding unknown unicast is a choice; [§15](https://www.rfc-editor.org/rfc/rfc7432.html#section-15): why a sequence number, and the tie-break
- [RFC 7209 §9](https://www.rfc-editor.org/rfc/rfc7209.html#section-9) and [§11](https://www.rfc-editor.org/rfc/rfc7209.html#section-11): Requirements for EVPN (May 2014): flooding choice, duplicate and sticky MACs
- [RFC 9161 §1.1](https://www.rfc-editor.org/rfc/rfc9161.html#section-1.1): Operational Aspects of Proxy ARP/ND in EVPN: ARP broadcasts in a large data center LAN
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): proxy-ARP/ND learning, advertising and refresh
- [RFC 9012 §4.1](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.1) and [§3.2.1](https://www.rfc-editor.org/rfc/rfc9012.html#section-3.2.1): Border Gateway Protocol Tunnel Encapsulation Attribute, the encapsulation extended community and Tunnel Type 8 for VXLAN
- [Nokia SR Linux 25.10 data model, srl_nokia-bridge-table-mac-learning.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-learning.yang): the default aging time of 300 seconds for learned MACs
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): Linux neighbor reachable time and stale-entry garbage collection defaults
- [Nokia SR Linux 25.10 data model, srl_nokia-bridge-table-mac-duplication.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bridge-table-mac-duplication.yang): MAC duplication defaults
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html): `bridge-table mac-table` state and how EVPN fills it
