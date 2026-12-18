# Route Type 2 (MAC/IP) and VXLAN forwarding

## Before you start

- `dc-evpn-vxlan-l2-route-type-3-imet-frr`: Route Type 3, Inclusive Multicast Ethernet Tag (IMET), and ingress replication on `leaf1`.

## Scenario

`leaf1` is now advertising its Route Type 3 IMET route for Virtual Extensible LAN (VXLAN) Network Identifier (VNI) `10010`. It is waiting for `leaf2` to turn on Ethernet Virtual Private Network (EVPN) for the same VNI.

Once `leaf2` joins with the matching Route Target `65500:10010`, both leaves fill their flood lists. Each leaf is a VXLAN Tunnel Endpoint (VTEP) for this stretched Local Area Network (LAN). They can then advertise their hosts' Media Access Control (MAC) and Internet Protocol (IP) addresses in Border Gateway Protocol (BGP). In this lab you complete `leaf2`, and watch EVPN Route Type 2 drive VXLAN unicast forwarding between `h1` and `h2`. The switches run FRRouting (FRR).

| Node | Role | VTEP address | Host | Subnet (VNI `10010`) |
|------|------|---------|------|----------------------|
| `leaf1` | Leaf / VTEP | `10.255.0.11` | `h1` | `192.168.10.10/24` |
| `leaf2` | Leaf / VTEP | `10.255.0.12` | `h2` | `192.168.10.20/24` |

## Concepts for this lab

In the previous lab `leaf1` originated Route Type 3 (IMET) for VNI `10010` (`dc-reading-vxlan-evpn-l2` covers the full EVPN Layer 2 architecture). Here you complete `leaf2` and watch **EVPN Route Type 2 (MAC/IP Advertisement)** replace data-plane flooding with unicast VXLAN forwarding.

### EVPN Route Type 2 and control-plane MAC learning

`h1` sends an Address Resolution Protocol (ARP) frame, and `leaf1` hears it on `eth3`. The bridge `br10` learns `h1`'s MAC locally, by ordinary Ethernet source learning, with the normal 300-second ageing timer. `zebra` sees the new entry in the bridge's Forwarding Database (FDB) and reports it to `bgpd`. Straight away, `bgpd` originates an **EVPN Route Type 2 (MAC/IP Advertisement)** (Request for Comments (RFC) 7432 §7.2). Now every remote VTEP in VNI `10010` learns where `h1` lives, without waiting for unknown-unicast flooding.

Each Route Type 2 Network Layer Reachability Information (NLRI) carries these fields:

- the leaf's **Route Distinguisher (RD)**, `10.255.0.11:2`;
- a 10-byte **Ethernet Segment Identifier (ESI)**, all zeros (`00:00:...:00`) for a single-homed server;
- the **Ethernet Tag ID**, `0`;
- the 48-bit **MAC Address**;
- an optional **IP Address**, filled in when the leaf knows an IP that belongs to that MAC;
- a 24-bit **Multiprotocol Label Switching (MPLS) Label1** field, carrying the Layer 2 VNI `10010` (RFC 8365 §5.1.3).

The route's BGP next hop is `10.255.0.11`, preserved by the spine Route Reflector. It is tagged with `RT:65500:10010`, plus the VXLAN encapsulation extended community (Tunnel Type `8`, `ET:8`).

```figure
type: header
title: EVPN Route Type 2, MAC/IP Advertisement, from leaf1 for h1
note: "Layout from RFC 7432 §7.2."
fields:
  - {name: Route Type, bits: 8, value: 2, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.11:2", about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: "00:00:00:00:00:00:00:00:00:00", about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, value: 0, about: "Identifies a VLAN within the segment; 0 for a VLAN-based service"}
  - {name: MAC Address Length, bytes: 1, value: 48, about: "Length in bits of the MAC address that follows"}
  - {name: MAC Address, bytes: 6, highlight: true, about: "The host MAC address being advertised"}
  - {name: IP Address Length, bytes: 1, about: "Length in bits of the IP address that follows: 0, 32 (IPv4) or 128 (IPv6)"}
  - {name: IP Address, bytes: "0-16", about: "Optional host IP address: absent, 4 bytes (IPv4) or 16 bytes (IPv6)"}
  - {name: MPLS Label1, bytes: 3, value: 10010, highlight: true, about: "Carries the Layer 2 VNI of the MAC-VRF in EVPN over VXLAN"}
  - {name: MPLS Label2, bytes: "0-3", about: "Optional second label, used for Layer 3 (routed) forwarding"}
```

`leaf2` imports this route for VNI `10010`. `zebra` then installs `h1`'s MAC into the kernel twice over:

- in `br10`'s FDB, pointing at the port `vxlan10010`;
- in `vxlan10010`'s own table, with `dst 10.255.0.11`.

Both entries carry the `extern_learn` flag, which means "learned by a control plane, not by this bridge". The bridge never ages them out or overwrites them from traffic. They stay until `leaf1` withdraws the BGP route, after `h1` ages out locally or `eth3` goes down.

```show
title: A MAC learned on a port becomes a route on every leaf
text: Simulated. h1's MAC, from the bridge on leaf1 to an extern_learn entry on leaf2.
tables:
  "leaf1: show evpn mac vni 10010":
    columns: [MAC, type, intf/VTEP]
    rows: []
  "leaf2: show evpn mac vni 10010":
    columns: [MAC, type, intf/VTEP]
    rows: []
simulate:
  - caption: h1 sends its ARP request. br10 on leaf1 learns the source MAC on eth3, an ordinary entry with a 300-second ageing timer, and zebra reports it to bgpd.
    send: [{from: h1, to: leaf1, label: "src MAC h1", color: "#e8590c"}]
    tables: {"leaf1: show evpn mac vni 10010": {set: [["h1 MAC", local, eth3]]}}
  - caption: bgpd originates a Type 2 route, RD 10.255.0.11:2, ESI all zeros, h1's MAC, Label1 VNI 10010, next hop 10.255.0.11, RT 65500:10010.
    send: [{from: leaf1, to: spine1, label: "type 2 · h1 · VNI 10010", color: "#1c7ed6"}]
  - caption: spine1 reflects it; leaf2's zebra installs h1's MAC in br10's FDB on port vxlan10010 and in vxlan10010's table with dst 10.255.0.11, both flagged extern_learn, so the bridge never ages them.
    send: [{from: spine1, to: leaf2, label: "type 2 · NH 10.255.0.11", color: "#1c7ed6"}]
    tables: {"leaf2: show evpn mac vni 10010": {set: [["h1 MAC", remote, "10.255.0.11"]]}}
  - caption: Later h1 goes quiet for 300 seconds. The entry ages out on leaf1, leaf1 withdraws the route, and only then does leaf2 remove its remote entry.
    send: [{path: [leaf1, spine1, leaf2], label: "WITHDRAW type 2 · h1", color: "#c92a2a"}]
    tables: {"leaf1: show evpn mac vni 10010": {del: ["h1 MAC"]}, "leaf2: show evpn mac vni 10010": {del: ["h1 MAC"]}}
```

Suppose `h1` later migrates live from `leaf1` to `leaf2`, keeping the same MAC address. Which leaf owns the MAC now? EVPN settles it with the **MAC Mobility Extended Community** (RFC 7432 §15):

1. `leaf2` sees a MAC on a local port that it knew through EVPN.
2. It raises the mobility sequence number from `0` to `1`, and advertises a new Route Type 2.
3. `leaf1` sees the higher sequence number. It withdraws its older route and points its bridge table at `leaf2`, without transient loops.

FRR shows those numbers in the `Seq #'s` column of `show evpn mac vni 10010`.

The sequence number travels in an 8-byte extended community attached to the Type 2 route. This is the one `leaf2` would attach in the move above:

```figure
type: header
title: MAC Mobility extended community, sequence number 1
note: "Layout from RFC 7432 §7.7; the value is the first move in the card above."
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
- Every leaf keeps the route with the highest number, and the leaf with the older one withdraws it.

The sticky bit is for MACs an operator configures as static, which must never move. Such a MAC is advertised with the flag set and sequence `0`. A leaf that has received that route, and later learns the same MAC on a local port, must alert the operator (RFC 7432 §15.2).

Why is duplicate detection (next paragraph) needed? Two hosts misconfigured with the same MAC would otherwise make leaves raise the sequence number back and forth without end.

```show
title: MAC Mobility settles a live migration
text: Simulated. A virtual machine on h1's server moves to the server behind leaf2, keeping its MAC.
simplifies: h2's node stands in for the VM's new home; the migration itself is not shown.
tables:
  "Best Type 2 route for the VM's MAC":
    columns: [VTEP, "Seq #"]
    rows:
      - [10.255.0.11, "0"]
simulate:
  - caption: After the move the VM sends a frame on leaf2. leaf2 knew this MAC as remote behind leaf1, and now sees it on its local port eth3.
    send: [{from: h2, to: leaf2, label: "src MAC vm", color: "#e8590c"}]
  - caption: leaf2 advertises a new Type 2 route with the MAC Mobility extended community, sequence number 1.
    send: [{path: [leaf2, spine1, leaf1], label: "type 2 · vm · seq 1", color: "#1c7ed6"}]
    tables: {"Best Type 2 route for the VM's MAC": {set: [[10.255.0.12, "1"]]}}
  - caption: leaf1 sees a higher sequence than its own, withdraws its route, and points the MAC at vxlan10010 with dst 10.255.0.12.
    send: [{path: [leaf1, spine1, leaf2], label: "WITHDRAW · seq 0", color: "#c92a2a"}]
    tables: {"Best Type 2 route for the VM's MAC": {del: [10.255.0.11]}}
```

Two optional RFC 7432 extensions build directly on Route Type 2 in production fabrics:

- **ARP suppression** (RFC 7432 §10) uses the optional IP address inside Route Type 2. It fills a proxy-ARP cache on every remote leaf. Then `leaf1` can answer `h1`'s ARP request for `h2` locally, instead of flooding it via Route Type 3. On Linux it is `neigh_suppress on` on the VXLAN bridge port.
- **MAC duplication detection** (RFC 7432 §15.1) watches for a MAC that moves between leaves faster than a threshold. The RFC's defaults are 5 moves within a 180-second timer, both configurable. It then freezes the MAC, to protect the control plane from bridging loops or spoofing attacks. On FRR it is `dup-addr-detection` under `address-family l2vpn evpn`.

```show
title: ARP suppression answers locally
text: Simulated. Not configured in this lab (it would be neigh_suppress on vxlan10010). leaf1 already holds h2's MAC and IP.
simulate:
  - caption: leaf2's Type 2 route for h2 carried both its MAC and its IP, 192.168.10.20. leaf1 puts the pair in its proxy-ARP table.
    send: [{path: [leaf2, spine1, leaf1], label: "type 2 · h2 MAC + IP", color: "#1c7ed6"}]
  - caption: h1 broadcasts an ARP request for 192.168.10.20.
    send: [{from: h1, to: leaf1, label: "ARP who-has .20", color: "#e8590c"}]
  - caption: leaf1 answers it itself with h2's MAC. The broadcast is never replicated across the fabric.
    send: [{from: leaf1, to: h1, label: "ARP reply · h2 MAC", color: "#c2255c"}]
    ports: {leaf1:eth3: {text: proxy-ARP, tone: ok}}
```

<details class="deeper"><summary>Going deeper: the life of one MAC address in an EVPN fabric</summary>

Follow `h1`'s MAC from its first frame to the moment it disappears:

1. **Learned locally.** `h1` sends any frame. `leaf1`'s MAC-VRF learns the source MAC on its access port, exactly as a classic switch does, and starts its ageing timer (300 seconds by default).
2. **Advertised.** `leaf1` originates a Type 2 route: RD, ESI 0, Ethernet Tag 0, MAC, maybe IP, Label1 = VNI 10010, next hop `10.255.0.11`, RT and encapsulation communities.
3. **Reflected and installed.** The spines reflect it unchanged. `leaf2` imports it by RT and installs the MAC pointing at VTEP `10.255.0.11`. That remote entry has no timer of its own.
4. **Refreshed by traffic.** Each frame from `h1` resets the timer on `leaf1`. Traffic *to* `h1` doesn't, on any leaf: only the host's own frames prove it is still there.
5. **Aged and withdrawn.** If `h1` is silent for 300 seconds, `leaf1` deletes the entry and withdraws the Type 2 route; every other leaf removes its copy. Frames for `h1` are then unknown unicast again and get flooded to every VTEP on the flood list until `h1` speaks.

**The silent-host trap.** A server's ARP cache often outlives the switch's MAC table. Linux keeps a reachable neighbour for tens of seconds, but a *stale* one much longer, and some devices keep ARP entries for 4 hours. A host that only receives traffic (a backup target, a syslog collector) can age out of the fabric while senders still have its MAC cached. Then every packet to it is flooded. The usual fixes are to make the MAC timer longer than the ARP timer, or to let EVPN keep MAC+IP bindings alive with periodic ARP probes from the leaf. You can watch the timer and the entry types in `show evpn mac vni 10010`.

**Unknown unicast policy.** Because EVPN advertises every known MAC, a frame for an unknown MAC is often a sign of a silent host or of something wrong. Some fabrics stop flooding unknown unicast entirely once ARP suppression is on; others keep it for silent hosts. Both are valid; the choice decides whether the silent-host trap shows up as flooding or as loss.

</details>

### Reading the `show` output in this lab

`show evpn vni 10010` on `leaf1` ends with the flood list:

| Line | Meaning |
|---|---|
| `Remote VTEPs for this VNI:` | Every remote VTEP learned from a Route Type 3 IMET route |
| `10.255.0.12 flood: HER` | Send a copy of every broadcast, unknown-unicast and multicast (BUM) frame to `10.255.0.12` by head-end (ingress) replication |

`show evpn mac vni 10010` is `zebra`'s MAC table for the VNI:

| Column | Meaning |
|---|---|
| `MAC` | 48-bit host MAC address |
| `Type` | `local` (learned by the bridge on a local port) vs `remote` (installed from a BGP Route Type 2) |
| `Intf/Remote ES/VTEP` | Local access port (`eth3`) or the remote VTEP (`10.255.0.12`) |
| `Seq #'s` | MAC Mobility sequence numbers, local/remote (`0/0` until the MAC moves) |

`bridge fdb show dev vxlan10010` is what the kernel actually forwards with. `00:00:00:00:00:00 dst 10.255.0.12 self permanent` is the flood-list entry. `<h2 MAC> dst 10.255.0.12 self extern_learn` is the unicast entry from Route Type 2.

## How control-plane MAC learning replaces blind flooding

Once `leaf2` turns on EVPN for VNI `10010` with the matching Route Target `65500:10010`, both leaves exchange Route Type 3 IMET updates. Each adds the other to its ingress-replication flood list. Trace what happens the first time `h1` pings `h2`:

1. `h1` broadcasts an ARP request for `192.168.10.20` on `leaf1 eth3`.
2. `leaf1` learns `h1`'s MAC locally (`local`). It advertises the MAC in a **BGP EVPN Route Type 2** with VNI `10010` and next hop `10.255.0.11`. It also replicates the ARP broadcast inside VXLAN to `10.255.0.12`.
3. `leaf2` strips the VXLAN header and forwards the ARP to `h2`. It receives `h2`'s unicast ARP reply, learns `h2`'s MAC locally, and advertises `h2`'s **Route Type 2** back to `leaf1`.
4. Every Internet Control Message Protocol (ICMP) echo request and reply now travels as **unicast VXLAN**, over User Datagram Protocol (UDP) port 4789, straight between `10.255.0.11` and `10.255.0.12`. Nothing is flooded.

Step through the four numbered steps above, with what each leaf sends.

```show
title: EVPN Type 2 MAC learning and VXLAN unicast forwarding
text: "Step through the flood list, the first ARP, the two Type 2 routes and the unicast ping. After Task 1, run the test Ping h1 → h2 across VXLAN VNI 10010 from Tests, while Live animates real VXLAN UDP/4789 packets on leaf1–spine1."
live: {link: "leaf1:eth1", filter: "udp port 4789", label: "VXLAN VNI 10010", color: "#e8590c"}
simplifies: Routes are drawn through spine1 only; spine2 reflects the same routes. Which spine each VXLAN packet crosses depends on the underlay ECMP hash.
simulate:
  - caption: With Task 1 done, leaf2 advertises its own Type 3 route for VNI 10010. spine1 reflects it, and leaf1 adds 10.255.0.12 to the flood list for VNI 10010.
    send:
      - {path: [leaf2, spine1, leaf1], label: "EVPN Type 3 IMET (10.255.0.12)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 3 (IMET), Originator IP: 10.255.0.12, RT: "65500:10010", Next hop: 10.255.0.12}, tag: [Route type, Originator IP]}
  - caption: h1 broadcasts an ARP request for 192.168.10.20. leaf1's bridge learns h1's MAC on eth3, and vxlan10010 sends one unicast copy, wrapped in VXLAN with VNI 10010, to each VTEP on the flood list, here 10.255.0.12. leaf2 unwraps it for h2.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "VXLAN ARP Broadcast", color: "#2b8a3e", pdu: {proto: VXLAN + ARP, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, UDP dst port: "4789", VNI: "10010", Inner: "ARP who-has 192.168.10.20"}, tag: [VNI, Inner]}
  - caption: leaf1 advertises h1's MAC in a Type 2 route with next hop 10.255.0.11. zebra on leaf2 installs it in the kernel, in br10's FDB on port vxlan10010 with remote VTEP 10.255.0.11.
    send:
      - {path: [leaf1, spine1, leaf2], label: "EVPN Type 2 MAC (h1)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 2 (MAC/IP), MAC: h1's MAC, VNI: "10010", Next hop: 10.255.0.11}, tag: [Route type, MAC]}
  - caption: h2's ARP reply teaches leaf2 h2's MAC on its eth3, and leaf2 advertises it the same way. Now each leaf knows exactly which VTEP holds the other host.
    send:
      - {path: [leaf2, spine1, leaf1], label: "EVPN Type 2 MAC (h2)", color: "#1c7ed6", pdu: {proto: BGP UPDATE (EVPN), Route type: 2 (MAC/IP), MAC: h2's MAC, VNI: "10010", Next hop: 10.255.0.12}, tag: [Route type, MAC]}
  - caption: The echo request goes as unicast VXLAN straight to leaf2's VTEP. Nothing is flooded.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "VXLAN ICMP Echo", color: "#e8590c", pdu: {proto: VXLAN + ICMP, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, VNI: "10010", Inner: "192.168.10.10 > 192.168.10.20"}, tag: [Outer dst, VNI]}
  - caption: The reply is unicast VXLAN in the other direction.
    send:
      - {path: [h2, leaf2, spine1, leaf1, h1], label: "VXLAN ICMP Reply", color: "#c2255c", pdu: {proto: VXLAN + ICMP, Outer src: 10.255.0.12, Outer dst: 10.255.0.11, VNI: "10010", Inner: "192.168.10.20 > 192.168.10.10"}, tag: [Outer dst, VNI]}
```

**Predict.** After `leaf2` turns on EVPN for VNI `10010` and `h1` pings `h2`, what MAC `Type` will `leaf1` show for `h1` vs `h2`, and what will `h1`'s ARP table (`ip neigh`) show for `192.168.10.20`?

**Task 1.** On `leaf2`, turn on `advertise-all-vni` and give VNI `10010` the import and export Route Target `65500:10010`.

```on:leaf2
configure terminal
router bgp 65102
 address-family l2vpn evpn
  advertise-all-vni
  vni 10010
   route-target import 65500:10010
   route-target export 65500:10010
  exit-vni
 exit-address-family
end
```

Run **Ping h1 → h2 across VXLAN VNI 10010** from **Tests** (or below), then inspect the flood list, MAC table, and EVPN Type 2 routes on `leaf1`:

```bash on:h1
ping -c 3 -W 1 192.168.10.20
ip neigh show dev eth1
```

```text
64 bytes from 192.168.10.20: icmp_seq=1 ttl=64 time=0.088 ms
...
3 packets transmitted, 3 received, 0% packet loss, time 2064ms
192.168.10.20 lladdr aa:c1:ab:e4:2b:c4 REACHABLE
```

`ttl=64`: the reply crossed no router as far as `h1` can tell, and `h1` holds `h2`'s own MAC in its ARP table.

```on:leaf1
show evpn vni 10010
show evpn mac vni 10010
show bgp l2vpn evpn route type macip
```

```vendors
eos:
  cmd: |
    show mac address-table dynamic
    show bgp evpn route-type mac-ip
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

The flood list now names `leaf2`, and the MAC table holds one local and one remote host:

```text
 Remote VTEPs for this VNI:
  10.255.0.12 flood: HER

MAC               Type   Flags Intf/Remote ES/VTEP            VLAN  Seq #'s
aa:c1:ab:b1:8f:ff local        eth3                                 0/0
aa:c1:ab:e4:2b:c4 remote       10.255.0.12                          0/0
```

The Type 2 routes (trimmed to the MAC-only ones):

```text
Route Distinguisher: 10.255.0.11:2
 *>  [2]:[0]:[48]:[aa:c1:ab:b1:8f:ff]
                    10.255.0.11                        32768 i
                    ET:8 RT:65500:10010
Route Distinguisher: 10.255.0.12:2
 *>  [2]:[0]:[48]:[aa:c1:ab:e4:2b:c4]
                    10.255.0.12              0    100      0 i
                    RT:65500:10010 ET:8
 *=  [2]:[0]:[48]:[aa:c1:ab:e4:2b:c4]
                    10.255.0.12              0    100      0 i
                    RT:65500:10010 ET:8
```

`h1`'s MAC under `leaf1`'s own RD has weight `32768`, FRR's mark for a locally originated route. `h2`'s MAC arrived twice, once through each spine Route Reflector, with the next hop still `10.255.0.12`. The NLRI reads `[2]:[EthTag]:[MAC length]:[MAC]`.

The full output also shows a second Type 2 route per host, whose NLRI ends in `[128]:[fe80::…]`. It pairs the same MAC with the host's IPv6 link-local address. These are MAC+IP routes: the optional IP Address field is filled in.

Where does `zebra` get them? It takes MAC+IP bindings from the kernel's neighbor table on the bridge. The hosts' IPv6 Neighbor Discovery messages leave entries for their link-local addresses on `br10`. See them with `ip neigh show dev br10`, or FRR's view, `show evpn arp-cache vni 10010`. No IPv4 binding shows up there. `br10` has no IPv4 address in this lab, so the leaf takes no part in ARP and keeps no IPv4 neighbors. Integrated Routing and Bridging (IRB) and ARP suppression, in the next series, rely on these bindings.

Finally, look at what the kernel forwards with:

```bash on:leaf1
bridge fdb show dev vxlan10010
```

```text
aa:c1:ab:e4:2b:c4 vlan 1 extern_learn master br10
aa:c1:ab:e4:2b:c4 extern_learn master br10
00:00:00:00:00:00 dst 10.255.0.12 self permanent
aa:c1:ab:e4:2b:c4 dst 10.255.0.12 self extern_learn
```

The first two lines are `br10`'s entries: "`h2`'s MAC is behind port `vxlan10010`". The last two are the VXLAN device's own table. They hold the all-zeros flood entry from Route Type 3 and `h2`'s unicast entry from Route Type 2, both pointing at `10.255.0.12`.

Open **Capture** on `leaf1–spine1` with the **VXLAN** preset (`udp port 4789`). Then run **Ping h1 → h2 across VXLAN VNI 10010**. You'll see the outer IP header (`10.255.0.11 → 10.255.0.12`), UDP port `4789` and `VNI: 10010`. Inside sits the untouched inner Ethernet + ICMP frame:

```text
IP 10.255.0.11.48201 > 10.255.0.12.4789: VXLAN, flags [I] (0x08), vni 10010
IP 192.168.10.10 > 192.168.10.20: ICMP echo request, id 2690, seq 1, length 64
IP 10.255.0.12.48201 > 10.255.0.11.4789: VXLAN, flags [I] (0x08), vni 10010
IP 192.168.10.20 > 192.168.10.10: ICMP echo reply, id 2690, seq 1, length 64
```

`flags [I]` is the VXLAN `I` flag. `48201` is the outer source port, a hash of the inner flow. Both directions use the same source port. Linux hashes the inner flow symmetrically, with its addresses and ports in a fixed order.

If the replies don't show up, capture `leaf1–spine2` too. `leaf2` picks its own uplink by hashing the outer header. In one of our runs the requests crossed `spine1`, while the replies came back through `spine2`.

**Optional: entropy and Equal-Cost Multi-Path (ECMP).** Run **Multi-flow VXLAN test h1 → h2 (4 flows, 5 s)** while capturing on `leaf1–spine1`. Each of the four Transmission Control Protocol (TCP) flows gets its own outer source port. That is the entropy that spines and hardware VTEPs hash on.

You'll also notice that all four flows leave `leaf1` through `eth1`, even though `leaf1` has two ECMP routes to `10.255.0.12`. The Linux VXLAN driver looks up the route to each remote VTEP once, and caches it. So all of `leaf1`'s tunnel traffic toward one VTEP takes one uplink. Hardware VTEPs hash every packet; a Linux VTEP spreads load only across different remote VTEPs.

### What happened

When `leaf2` turned on EVPN, both leaves imported each other's Route Type 3 IMET routes into their flood lists. That turned on ingress replication for `h1`'s ARP broadcast. As soon as `h1` and `h2` spoke, each leaf learned two hosts in two ways:

- its local host by data-plane source MAC learning (`local`);
- the remote host from a BGP EVPN Route Type 2 (`remote`), installed in the kernel as `extern_learn` entries pointing at VTEP `10.255.0.12` or `10.255.0.11`.

As far as `h1` and `h2` can tell, `ip neigh` shows them on the same Layer 2 (L2) wire. They know nothing of the routed Layer 3 (L3) fabric underneath.

> **Think about it:** Suppose `h1` disconnects from `leaf1` and migrates live to a new port on `leaf2` while keeping the same MAC address. How does EVPN stop `leaf1` and `leaf2` from fighting over who owns that MAC (hint: RFC 7432 MAC Mobility extended community, and the `Seq #'s` column)?

```quiz
question: "After the ping, `show evpn mac vni 10010` on leaf1 lists h1 as `local` and h2 as `remote`. Why?"
choices:
  - text: "br10 learned h1 from frames on eth3, while h2 arrived as leaf2's Type 2 route"
    correct: true
    why: "Local hosts are learned from source MACs in the data plane; remote hosts come through BGP EVPN."
  - text: "h2 is in a different VNI"
    why: "Both are in VNI 10010; the type says how the MAC was learned."
  - text: "vxlan10010 learned h2 from the VXLAN packets"
    why: "Learning is off on vxlan10010; remote MACs come only from EVPN routes."
```

```quiz
question: "Why does h2's entry on leaf1 carry the `extern_learn` flag?"
choices:
  - text: "It was installed by a control plane (zebra, from BGP), so the bridge must not age it out or overwrite it from traffic"
    correct: true
    why: "The entry follows the BGP route and stays until leaf2 withdraws it."
  - text: "It was learned from an external network outside the fabric"
    why: "h2 is inside the fabric; `extern_learn` refers to who installed the entry, not where the host is."
  - text: "It marks a static MAC typed by the operator"
    why: "Nothing was typed by hand; zebra installed it from EVPN."
```

```quiz
question: "h1 pings h2 again a minute later. Does leaf1 flood anything to reach h2?"
choices:
  - text: "No; h2's MAC is already known, so the echo goes as unicast VXLAN to 10.255.0.12"
    correct: true
    why: "With both MACs known, every frame between h1 and h2 is a single unicast copy."
  - text: "Yes, every ping starts with a flooded ARP"
    why: "h1 still has h2 in its ARP cache, and leaf1 knows h2's location."
  - text: "Yes, ICMP is always flooded"
    why: "ICMP echo is unicast to h2's MAC; only broadcasts and unknown destinations are flooded."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-vxlan-l2-route-type-2-forwarding-frr
```

## Security lens

- A compromised host on `leaf2` may spoof another server's MAC address. That triggers a Route Type 2 update, which pulls traffic for that MAC away from `leaf1` (MAC hijacking) or causes rapid MAC-move churn across the control plane.
- Flooding the access port with thousands of random source MAC addresses generates thousands of EVPN Type 2 BGP updates, threatening control-plane memory on every leaf in the tenant.
- Notice it: `show evpn mac vni 10010` shows a MAC flipping between `local` and `remote` (with rising `Seq #'s`), or an unusually high MAC count. `show evpn mac vni 10010 duplicate` lists MACs FRR has frozen.
- Stop it: enable EVPN MAC duplication detection (RFC 7432 §15.1, `dup-addr-detection` on FRR) to freeze flapping MACs, set per-port MAC limits on host interfaces, and enable ARP inspection / static bindings for sensitive servers.

## Further consideration

1. Even with EVPN Route Type 2 advertising every MAC, why did `h1`'s first ARP request still have to flood across VXLAN via Route Type 3, and how does EVPN ARP suppression reduce that flooding?
2. Why do remote MAC entries carry `extern_learn` and never age out locally after 300 seconds, while local ones do?
3. All of `leaf1`'s VXLAN traffic to `leaf2` used one uplink. Would that still be true with a third leaf, and what would change if the spines were hardware switches hashing on the outer UDP source port?

## Reference

- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432): BGP MPLS-Based Ethernet VPN. §7.2: EVPN Route Type 2 (MAC/IP Advertisement); §7.7: MAC Mobility extended community layout (type 0x06, sub-type 0x00, sticky flag); §10: ARP suppression (proxy ARP from Route Type 2); §15–15.2: sequence-number rules, duplicate detection defaults M = 180 s and N = 5, sticky MACs (Concepts)
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365#section-5.1.3): VNI encoding in EVPN Route Type 2 for VXLAN
- [FRR EVPN documentation](https://docs.frrouting.org/en/latest/evpn.html): `show evpn mac`, `extern_learn` entries, and duplicate address detection
- [Linux `net/core/flow_dissector.c`, `__flow_hash_consistentify()`](https://github.com/torvalds/linux/blob/master/net/core/flow_dissector.c): orders addresses and ports before hashing, so a flow and its reply get the same hash (and the same VXLAN source port)
- Live capture from this lab (Dec 2026, FRR 10.4): VXLAN on `leaf1:eth1` and `leaf1:eth2` during **Ping h1 → h2 across VXLAN VNI 10010**
