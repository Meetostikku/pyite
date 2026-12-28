# MPLS L3VPN architecture: VRFs, MP-BGP VPNv4, and the two-label stack

Picture an enterprise with branch offices that it wants to connect over a provider's shared backbone. Before Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Networks (L3VPNs) (Request for Comments (RFC) 4364), that meant an overlay between every pair of sites. The overlay was built from Layer 2 circuits, Frame Relay or Asynchronous Transfer Mode (ATM) Permanent Virtual Circuits (PVCs), or from Generic Routing Encapsulation (GRE) tunnels. Adding a twentieth branch meant configuring nineteen new tunnels.

RFC 4364 replaced that `N × (N − 1) / 2` mesh with a **peer-to-peer Virtual Private Network (VPN)**. Each Customer Edge (CE) router peers only with its local Provider Edge (PE) router. The PEs exchange customer routes across the backbone using Multiprotocol Border Gateway Protocol (MP-BGP). The core Label Switching Routers (LSRs), the **P** routers, forward only on MPLS labels and never run Border Gateway Protocol (BGP) at all.

This lesson walks through every piece of that architecture:

- the BGP-free core;
- Virtual Routing and Forwarding (VRF) isolation;
- Route Distinguishers (RDs) versus Route Targets (RTs);
- VPN service labels and the two-label data plane;
- routing between customer sites that share one Autonomous System Number (ASN).

## Before you start

This lesson assumes the first ideas of the module and a working knowledge of BGP:

- **MPLS basics:** push, swap and pop, label switched paths, LDP, and penultimate hop popping, where the
  router before the last one removes the top label.
- **BGP basics:** internal and external sessions, next hops, the AS path, best-path selection, and what a
  route reflector does.
- **Routing basics:** a loopback address, longest-prefix match, and an interior routing protocol such as
  IS-IS or OSPF.

## The BGP-free core and next-hop recursion

Take a provider backbone with 200 PEs and 50,000 customer prefixes. Only the PEs attach to customers. The P routers in the middle only need to know how to reach the **200 PE loopback `/32` addresses**. Here's how the pieces fit:

1. The Interior Gateway Protocol (IGP), such as Intermediate System to Intermediate System (IS-IS), advertises only core links and the PE and P `/32` loopbacks.
2. The Label Distribution Protocol (LDP) hands out transport labels.
   - This module's routers are configured with `label local allocate host-routes`, so they allocate labels **only for `/32` host routes** (loopbacks). That keeps every P router's Label Forwarding Information Base (LFIB) tiny.
   - It is a choice, not a default: the FRRouting (FRR) command's own help text reads "allocate local label for host routes only".
   - In the `mpls-l3vpn` labs, `p1`'s whole LFIB is two entries, labels `16` and `17`, one per PE loopback.
3. The PEs open internal BGP (iBGP) sessions between their `/32` loopbacks: directly in small networks, or through a **Route Reflector (RR)** at scale. When `pe2` advertises a customer prefix such as `192.168.2.0/24`, it sets the BGP next hop to its own loopback (`10.255.0.3`).
4. When `pe1` receives that route, it resolves `10.255.0.3` recursively, through its global routing table and its LDP table. That gives it the outer transport label towards `p1`. `p1` never hears of `192.168.2.0/24` and has no BGP configuration.

What makes step 4 possible is the **second label**. If a packet carried only the customer's IP address, every router on its path would need the customer's route. Instead the packet is tunneled from PE to PE, and the customer's address stays out of sight until the far end. RFC 4364 says that tunneling packets with VPN route labels is what keeps all the VPN routes out of the P routers, and calls this "crucial" to the scalability of the scheme ([RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5)).

The price is a dependency. Each PE must put a host route for itself into the IGP, so that every core router can hand out a label that means "this PE" ([RFC 4364 §5](https://www.rfc-editor.org/rfc/rfc4364.html#section-5)). The lesson's own reasoning follows. Hide a PE's loopback inside a summary route, and there is no longer a label that stands for that one PE. Break the label path between two PEs, and their VPN traffic stops, even while plain IP between them may still work.

### Where the design came from

The design first became an RFC in March 1999, as RFC 2547, and was later revised into the RFC 4364 standard. Its aim was a VPN service that was simple for the enterprise and still scalable for the provider. The customer would have no backbone to run, not even a virtual one built of tunnels.

RFC 2547 put two existing parts together: labels to carry the packets, and BGP, recently extended to carry more than IPv4 routes, to carry the routes.

Two facts stood in the way. First, enterprises numbered their networks from the private blocks that RFC 1918 set aside, such as `10.0.0.0/8`. Any enterprise may use them, so they are unique only inside one enterprise, and two customers of one provider can easily both use `10.1.1.0/24`. Second, a backbone where every router held every VPN's routes would, RFC 2547 says, have "severe scalability problems".

RFC 2547 answered both at once: **keep each VPN's routes apart on the PEs, make identical customer prefixes distinct in BGP with a Route Distinguisher, and arrange things so that no single router in the provider's network holds all the routes of all the VPNs.** The P routers hold only the PE loopbacks, as in the list above. The rest of this lesson takes those pieces one at a time.

### The other designs on the table

RFC 2547 was not the only proposal. The rival idea was the **virtual router**: give each customer what looks like a private router inside the provider's box, running its own ordinary routing protocols across the backbone. RFC 2917 describes one. Its authors point out that, unlike RFC 2547, they "overloaded" no routing protocol to carry VPN routes ([RFC 2917 §2](https://www.rfc-editor.org/rfc/rfc2917.html#section-2)).

The difference shows in the number of conversations between PEs. With virtual routers, each VPN brings its own routing between the PEs that serve it. With RFC 2547, one BGP carries every VPN's routes at once. The framework document of the Internet Engineering Task Force (IETF) calls this **aggregated routing**. It notes that a PE then needs only one routing adjacency to another PE, however many VPNs they share, and with route reflectors not even that ([RFC 4110 §4.4.4](https://www.rfc-editor.org/rfc/rfc4110.html#section-4.4.4)).

Why BGP for that job, and not the IGP that every router already runs? Open Shortest Path First (OSPF) and IS-IS flood: all the routers taking part must end up with the same information, so nothing can be held back from a PE that doesn't need it. BGP sends routes to chosen peers and can filter them by their attributes. So each PE can be given only the VPNs it serves ([RFC 4110 §4.4.4.1](https://www.rfc-editor.org/rfc/rfc4110.html#section-4.4.4.1) for the link-state side, [§4.4.4.2](https://www.rfc-editor.org/rfc/rfc4110.html#section-4.4.4.2) for BGP).

### What the customer gives up

The simplicity has a price: the provider now runs the customer's inter-site routing. RFC 4365, a companion document on where this kind of VPN fits, is frank about who shouldn't buy it. A customer who wants full control of the routing between sites won't want a service that "hides all details of the backbone routing and topology". A customer who wants to buy access from whichever Internet provider is cheapest at each site needs secure tunnels across the Internet instead ([RFC 4365 §1](https://www.rfc-editor.org/rfc/rfc4365.html#section-1)).

<details class="deeper"><summary>Going deeper: from RFC 2547 to RFC 4364</summary>

If you read the 1999 document today, the vocabulary looks slightly off. What we call a Route Target was the "Target VPN" attribute, and a VRF was a "per-site forwarding table". The mechanisms are the ones in this lesson.

The seven years in between turned one company's design into an industry's. RFC 4364 has the same two authors, but Rekhter had moved to Juniper Networks by then, and its list of contributors includes engineers from AT&T, BT, Swisscom and Worldcom ([RFC 4364 §18](https://www.rfc-editor.org/rfc/rfc4364.html#section-18)).

One trace of the early days is still on the wire. The number 128, which marks a labeled VPN route, comes from a range that was set aside for private use. For the standard, the Internet Assigned Numbers Authority (IANA) changed that entry to "MPLS-labeled VPN address" rather than handing out a new number ([RFC 4364 §16](https://www.rfc-editor.org/rfc/rfc4364.html#section-16)).

</details>

```show
title: "Two customers, one prefix, one core"
text: Step through two customers that both number a site 10.1.1.0/24, and what RFC 2547 does with their routes.
simplifies: "Two customers and two PEs; the Route Distinguishers 65000:1 and 65000:2 are examples. The BGP session between the PEs is drawn as if it ran through p1, which only forwards its packets."
stage:
  nodes:
    a1: {at: [40, 50], label: "customer A site"}
    b1: {at: [40, 210], label: "customer B site"}
    pe1: {at: [230, 130], label: "pe1"}
    p1: {at: [430, 130], label: "p1"}
    pe2: {at: [630, 130], label: "pe2"}
  links: [a1-pe1, b1-pe1, pe1-p1, p1-pe2]
tables:
  "routes for 10.1.1.0/24":
    columns: [where, held as]
    rows: []
simulate:
  - caption: "Both customers numbered a site 10.1.1.0/24 from the RFC 1918 private blocks, and both sites attach to pe1."
    send:
      - {from: a1, to: pe1, label: "10.1.1.0/24", color: "#e8590c"}
      - {from: b1, to: pe1, label: "10.1.1.0/24", color: "#7048e8"}
  - caption: "In one shared table the two routes are the same prefix: one would overwrite the other, and traffic could cross between companies."
    tables: {"routes for 10.1.1.0/24": {set: [["one shared table", "10.1.1.0/24 (A or B?)"]]}}
    ports: {pe1:p1: {text: "collision", tone: bad}}
  - caption: "RFC 2547's answer. pe1 keeps each customer's routes apart and adds a Route Distinguisher before sending them to pe2 in BGP, so the two are different routes."
    send: [{path: [pe1, p1, pe2], label: "65000:1:10.1.1.0/24 and 65000:2:10.1.1.0/24", color: "#2b8a3e"}]
    tables: {"routes for 10.1.1.0/24": {del: ["one shared table"], set: [["pe1 and pe2", "65000:1:10.1.1.0/24 (A), 65000:2:10.1.1.0/24 (B)"], ["p1", "nothing: only PE loopbacks"]]}}
    ports: {pe1:p1: {text: "kept apart", tone: ok}}
  - caption: "In the end p1 holds no customer route at all, so no single router holds every VPN's routes. RFC 4364 made this the standard in 2006."
    ports: {p1:pe2: {text: "p1: PE loopbacks only", tone: ok}}
```

## Virtual Routing and Forwarding (VRF) isolation

A single PE serves many independent customers at once. Many enterprises use the same private Internet Protocol version 4 (IPv4) subnets (`10.0.0.0/8`, `192.168.1.0/24`). If all customer routes went into one shared Routing Information Base (RIB), they would overwrite each other, and packets would leak across company boundaries.

A **VRF** (RFC 4364 §3) gives each customer its own isolated RIB and Forwarding Information Base (FIB) inside the PE. In the usual case each CE-facing interface is bound to exactly one VRF (§3.1 also allows a set of them). Inside that VRF, the PE runs a separate PE–CE routing instance: external BGP (eBGP), Open Shortest Path First (OSPF), or static routes.

Think of a multi-tenant office building where every company has its own locked mailroom and its own internal directory. Two companies can both have a "Suite 101" without mail ever crossing between them.

Notice what picks the table: in the usual case, the port (attachment circuit) a packet arrives on, not anything the customer can set freely in the packet. RFC 4364 insists on this. It must be impossible for a customer, by setting header fields, to make the provider believe a packet came in over somebody else's connection ([RFC 4364 §3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.2)). In the office building, the mailroom is chosen by which door the courier came through, not by what the envelope claims.

The gain is one shared box where there might have been a router per customer. The cost is that everything is kept per customer: another table, another routing instance, another set of interfaces to bind correctly. One interface left out of its VRF doesn't cause an error. Its packets are simply looked up in the provider's default table ([RFC 4364 §3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-3.1)).

On Linux-based routers such as FRR, a VRF is a lightweight Layer 3 master device linked to its own kernel routing table (for example, table `100`).

One Linux detail matters. Say a lookup finds no route in a VRF's table. The kernel's policy routing then moves on to the next rule, and eventually to the `main` (global) table (`net/core/fib_rules.c`). To seal the VRF, the kernel's VRF documentation adds an **unreachable default route** with a high metric to each VRF table; the high metric lets a routing protocol override it. A miss then drops with an Internet Control Message Protocol (ICMP) unreachable instead of leaking into the provider's core table. This module's labs add one to every VRF table when the routers start.

## MP-BGP VPNv4: carrying VPN routes across the core

Plain BGP-4 (RFC 4271) only carries 4-byte IPv4 unicast prefixes. **Multiprotocol BGP (MP-BGP)** (RFC 4760) extends it with two path attributes, `MP_REACH_NLRI` and `MP_UNREACH_NLRI`. Each is tagged with an **Address Family Identifier (AFI)** and a **Subsequent Address Family Identifier (SAFI)** that say what kind of route it carries. For IPv4 L3VPNs, PEs negotiate **AFI 1 (IPv4) / SAFI 128 (MPLS-labeled VPN)**, called **VPNv4**. They agree on it in the Multiprotocol Extensions capability of their BGP `OPEN` messages (RFC 4760 §8).

Why could BGP be stretched this way? The designers of the extension noticed that only three pieces of BGP-4 were tied to IPv4: the next hop, the aggregator's address and the prefixes themselves. So they needed to add only two abilities, tagging a next hop and tagging a set of prefixes with an address family. They put both in new optional, non-transitive attributes. A router that doesn't know them ignores them and doesn't pass them on, so old and new routers could share a network ([RFC 2283 §3](https://www.rfc-editor.org/rfc/rfc2283.html#section-3)).

VPN routes then became just one more address family. That solves a specific problem. BGP compares two routes to the same prefix and may keep only the better one, which would be a disaster if the "same" prefix belongs to two companies. VPN routes and ordinary IPv4 routes are in different families, so BGP never compares them with each other. The Route Distinguisher, below, keeps the customers apart inside the VPN family ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)).

Every VPNv4 route a PE exports carries three pieces of metadata alongside the customer IPv4 prefix: a **Route Distinguisher**, one or more **Route Targets**, and a **VPN service label**.

```figure
type: header
title: "VPNv4 route in MP_REACH_NLRI, as pe2 sent 192.168.2.0/24 in the mpls-l3vpn lab"
note: "Layout from RFC 4364 §4.3.4 and RFC 8277 §2."
fields:
  - {name: "Length", bits: 8, value: 112, about: "length of everything after this byte, in bits: 24 label + 64 RD + prefix length"}
  - {name: "Label", bits: 20, value: 144, highlight: true, about: "VPN service label the egress PE uses to pick the VRF"}
  - {name: "Reserved", bits: 3, value: 1, short: Rsv, about: "RFC 8277 says to send zero and ignore on receipt; FRR 10.4 sends 001, its internal valid-label bit"}
  - {name: "Bottom of Stack", bits: 1, value: 1, short: S, about: "1 because this is the last label"}
  - {name: "RD Type", bits: 16, value: 1, short: Type, about: "Route Distinguisher format; 1 means IPv4 address plus number"}
  - {name: "RD Value", bits: 48, value: "10.255.0.3:100", highlight: true, about: "Route Distinguisher: makes identical customer prefixes unique in BGP"}
  - {name: "IPv4 Prefix", bits: "0-32", value: "192.168.2.0/24", about: "customer prefix; only as many bits as the prefix length"}
```

```mermaid
block-beta
  columns 3
  a["VPN Label (24 bits)<br/>20-bit label + 3b reserved + 1b S"] b["Route Distinguisher (64 bits)<br/>e.g. 10.255.0.3:100"] c["IPv4 Prefix (0–32 bits)<br/>e.g. 192.168.2.0/24"]
  d["BGP Extended Community: Route Target (64 bits, e.g. RT:65000:100)"]:3
```

### One VPNv4 advertisement, as captured

A capture of the `pe1`–`pe2` session in the `mpls-l3vpn` lab shows all of it in one message. Both `OPEN` messages list a single Multiprotocol Extensions capability, `AFI IPv4 (1), SAFI labeled VPN Unicast (128)`: these two PEs exchange only VPNv4. Here is `pe2`'s `UPDATE`, decoded by `tcpdump -vvv`:

```text
Update Message (2), length: 114
  Multi-Protocol Reach NLRI (14), length: 48, Flags [OE]:
    AFI: IPv4 (1), SAFI: labeled VPN Unicast (128)
    nexthop: RD: 0:0 (= 0.0.0.0), 10.255.0.3, nh-length: 12, no SNPA
      RD: 10.255.0.3:100, 10.255.0.5/32, label:144 (bottom)
      RD: 10.255.0.3:100, 192.168.2.0/24, label:144 (bottom)
  Origin (1), length: 1, Flags [T]: IGP
  AS Path (2), length: 6, Flags [TE]: 65100
  Multi Exit Discriminator (4), length: 4, Flags [O]: 0
  Local Preference (5), length: 4, Flags [T]: 100
  Extended Community (16), length: 8, Flags [OT]:
    target (0x0002), Flags [none]: 65000:100 (= 0.0.0.100)
```

Read it top to bottom:

- There is no ordinary `NEXT_HOP` attribute, and no plain Network Layer Reachability Information (NLRI) at the end of the message. Everything about the routes, their NLRI, is inside `MP_REACH_NLRI` (type 14). That attribute is optional (`O`) and non-transitive.
- The next hop is 12 bytes: an all-zero RD and `pe2`'s loopback, as RFC 4364 §4.3.2 requires.
- The attribute is 48 bytes, 17 + 16 + 15:
  - The fixed part is 17: 2 (AFI) + 1 (SAFI) + 1 (next-hop length) + 12 (next hop) + 1 (reserved). RFC 2858 used that reserved byte for the number of Subnetwork Points of Attachment, hence `no SNPA`; RFC 4760 §3 sets it to 0.
  - `10.255.0.5/32` takes 1 (length) + 3 (label) + 8 (RD) + 4 (prefix) = 16 bytes.
  - `192.168.2.0/24` needs only 3 prefix bytes, so 15.
- Both routes carry the same label, `144`: FRR's default `per-vrf` allocation mode gives every route a VRF exports one label.
- The RT rides in the `EXTENDED_COMMUNITIES` attribute (type 16), shared by every route in the message. `0x0002` is the Two-Octet AS Specific type with the Route Target sub-type.

```show
title: "The pe1–pe2 session restarting, as captured"
text: "A throwaway run of mpls-l3vpn-rd-rt-labels: tcpdump on pe1's eth1 while the BGP session to pe2 was cleared and came back. Step through what the two PEs sent each other."
scene:
  type: ladder
  parties: [{pe1: "pe1 (10.255.0.1)"}, {pe2: "pe2 (10.255.0.3)"}]
  from: "throwaway run of mpls-l3vpn-rd-rt-labels, tcpdump -vvv on pe1:eth1, tcp port 179"
simplifies: "TCP set-up and ACKs are left out, and the OPENs' other capabilities too. pe1's own UPDATE (RD 10.255.0.1:100, label 144) is one arrow."
simulate:
  - caption: "Each PE sends an OPEN: AS 65000, hold time 180 s, its router ID, and one Multiprotocol capability, AFI 1 / SAFI 128. These two will talk only VPNv4."
    send:
      - {from: pe2, to: pe1, label: "OPEN (VPNv4 only)", color: "#1c7ed6", pdu: {proto: BGP OPEN, my AS: 65000, hold time: 180 s, BGP ID: 10.255.0.3, capability: "AFI 1, SAFI 128"}, tag: [capability]}
      - {from: pe1, to: pe2, label: "OPEN (VPNv4 only)", at: 0.4, color: "#1c7ed6", pdu: {proto: BGP OPEN, my AS: 65000, hold time: 180 s, BGP ID: 10.255.0.1, capability: "AFI 1, SAFI 128"}}
  - caption: "KeepAlives both ways: the session is Established."
    send:
      - {from: pe1, to: pe2, label: "KEEPALIVE", color: "#868e96"}
      - {from: pe2, to: pe1, label: "KEEPALIVE", at: 0.4, color: "#868e96"}
  - caption: "About a second later the UPDATEs. pe2's carries its two routes inside MP_REACH_NLRI, each with RD 10.255.0.3:100 and label 144, the next hop pe2's loopback, and one RT for both."
    send:
      - {from: pe1, to: pe2, label: "UPDATE (RD 10.255.0.1:100)", color: "#e8590c"}
      - {from: pe2, to: pe1, label: "UPDATE 192.168.2.0/24, label 144", at: 0.4, color: "#e8590c", pdu: {proto: BGP UPDATE (VPNv4), next hop: 10.255.0.3, RD: "10.255.0.3:100", NLRI: 192.168.2.0/24, label: 144, RT: "65000:100", AS path: 65100}, tag: [RD, label, RT]}
  - caption: "Last, each sends a short UPDATE with an empty MP_UNREACH_NLRI for VPNv4: the End-of-RIB marker (RFC 4724 §2), meaning 'that was everything'."
    send:
      - {from: pe1, to: pe2, label: "End-of-RIB", color: "#868e96"}
      - {from: pe2, to: pe1, label: "End-of-RIB", at: 0.4, color: "#868e96"}
```

```figure
type: header
title: "Route Target 65000:100 as pe2 sent it"
note: "Layout from RFC 4360 §3.1, §4."
fields:
  - {name: Type, bits: 8, value: "0x00", about: "Two-Octet AS Specific, transitive"}
  - {name: Sub-Type, bits: 8, value: "0x02", highlight: true, about: "Route Target (0x03 would be Route Origin, used for Site of Origin)"}
  - {name: Global Administrator, bits: 16, value: 65000, about: "an AS number"}
  - {name: Local Administrator, bits: 32, value: 100, highlight: true, about: "a number the AS assigns: here, the VPN"}
```

### Route Distinguisher (RD): uniqueness only

The **Route Distinguisher (RD)** (RFC 4364 §4.2) is an **8-byte (64-bit)** number put in front of a 4-byte IPv4 prefix. Together they form a **12-byte (96-bit) VPN-IPv4 NLRI** prefix. The RD's only job is to make identical customer prefixes look like **different** routes inside BGP.

RFC 4364 §4.2 defines three RD encodings, identified by a 2-byte Type field:

| RD Type | Format | Example | Typical use |
|---|---|---|---|
| **Type 0** | 2-byte ASN : 4-byte assigned number | `65000:100` | Simple per-VPN RD (can hide a dual-homed site's second path at a route reflector, as explained below) |
| **Type 1** | 4-byte IPv4 address : 2-byte assigned number | `10.255.0.3:100` | **Best practice:** unique per PE per VRF (`<PE-loopback>:<vrf-id>`) |
| **Type 2** | 4-byte ASN : 2-byte assigned number | `4200000001:100` | Networks using 4-byte ASNs |

The type field looks like bureaucracy, but it answers a practical question: how can many providers invent RDs without ever picking the same one? Each RD starts with a number its owner already holds, an AS number or an IP address, followed by a number the owner assigns. BGP itself ignores that structure and compares all 8 bytes as one value ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)). For the same reason the RFC strongly discourages private AS numbers and private addresses in an RD ([RFC 4364 §4.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.2)). The labs use private ones only because they are never connected to another provider.

Why is **unique per PE per VRF** (`10.255.0.1:100` on `pe1`, `10.255.0.3:100` on `pe2`) better than sharing `65000:100` on both PEs? Suppose a customer site is dual-homed to `pe1` and `pe3`, and both PEs advertise `192.168.1.0/24` to a Route Reflector.

- With a shared RD, both advertisements have exactly the same 12-byte VPNv4 prefix. The RR runs best-path selection and reflects **only one** path. That hides the backup PE and breaks fast failover.
- With unique per-PE RDs, the RR treats them as two distinct prefixes and reflects both.

RFC 4364 leaves the choice open ([RFC 4364 §4.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.1)); the advice comes from vendors. Juniper recommends a unique RD per PE for this kind of VPN ([Juniper, route-distinguisher](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/route-distinguisher-edit-routing-instances-vp.html)). Cisco's IOS XR guide requires it where a dual-homed customer needs fast reroute, and highly recommends it elsewhere. The cost is table space: the reflector and the PEs now hold two routes for that site where they held one.

Remember: **an RD never controls which VRF imports a route.** It is stripped the moment a route enters a VRF's IPv4 table.

### Why the RD and the RT are separate

Couldn't one tag do both jobs? RFC 4364 notes that one could drop the Route Target by creating more routes with more RDs, but that the scaling would be less favorable. An RD is part of the prefix, so a route has exactly one.

The lesson's own example: if RDs also decided who may import, a server shared by five VPNs would have to be advertised five times, once per RD. A Route Target is an attribute *attached* to a route, and a route can have many. One route with several attributes scales better in BGP than several routes ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)).

So the split is between identity and policy. The RD says which route this is. The RT says who should have it, and you can change that without the route becoming a different route.

### Route Target (RT): import and export policy

The **Route Target (RT)** (RFC 4360 §4, RFC 4364 §4.3.1) answers the question *"which VRFs should receive this route?"* It is an **8-byte BGP Extended Community** attached to the VPNv4 update. Its type is `0x0002` for a Two-Octet AS-Specific RT, `0x0102` for IPv4-Specific, or `0x0202` for Four-Octet AS-Specific (RFC 5668).

BGP already had a tag for policy, the ordinary community. RFC 4364 says its job is similar, but its format is inadequate here, because it leaves only a 2-byte numbering space ([RFC 4364 §4.3.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.1)). The extended version adds a longer range, so that values can be assigned without fear of overlap, and a type field, so that a router can filter all communities of one kind ([RFC 4360 §1](https://www.rfc-editor.org/rfc/rfc4360.html#section-1)).

Every VRF has two independent lists:

- **Export RT list:** every RT stamped onto routes leaving this VRF into MP-BGP VPNv4.
- **Import RT list:** a route from MP-BGP VPNv4 is copied into this VRF if **at least one** of its attached RTs matches an entry on this VRF's import list.

<details class="deeper"><summary>Going deeper: what a PE does with a VPNv4 route it receives</summary>

Follow `192.168.2.0/24` from `pe2` arriving at `pe1`:

1. **Filter.** `pe1` checks the route's RTs against the import lists of *all* its VRFs. If none match, no local customer wants the route, and RFC 4364 §4.3.2 says a PE should discard it (automatic RT filtering). Route reflectors and inter-AS border routers are the exception: they have no VRFs and must keep every VPNv4 route to pass it on. FRR doesn't filter by default. `bgp retain route-target all` is on unless you turn it off, so an FRR PE keeps routes no VRF imports.
2. **Best path.** Among all copies of `10.255.0.3:100:192.168.2.0/24` (the full VPNv4 prefix, RD included), ordinary BGP best-path selection picks one.
3. **Next hop.** The next hop, `10.255.0.3`, must be reachable *through a label-switched path*. VPN traffic can't travel as plain IP across a BGP-free core. So a next hop with an IGP route but no LDP label is unusable for VPN traffic (FRR checks this, `bgpd/bgp_nht.c`). On the wire, MP-BGP encodes this next hop as a 12-byte VPN-IPv4 address with an all-zero RD (RFC 4364 §4.3.2).
4. **Import.** The route is copied into every VRF whose import list matches one of its RTs. In the VRF it becomes a plain IPv4 route, `192.168.2.0/24`, with the RD gone and a forwarding instruction: push VPN label `144`, then push the transport label for `10.255.0.3`.
5. **Advertise to the CE.** The VRF's PE–CE protocol (eBGP here) sends `192.168.2.0/24` on to `ce1`.

If step 3 or 4 fails, the route sits in the VPNv4 table but never appears in the VRF. That's the first thing to compare when a customer route is "missing".

</details>

The import and export lists are where isolation is really decided, and nothing double-checks them. In the lesson's own reasoning, if you mistype an RT as another customer's, no session drops and no error appears; the routes simply arrive in the wrong VRF. The security analysis of this architecture says it plainly: it assumes the core is configured correctly, and a misconfiguration "may result in severe security leaks" ([RFC 4381 §5.1](https://www.rfc-editor.org/rfc/rfc4381.html#section-5.1)). A mistyped import RT that matches nothing is the milder version. The route is in the VPNv4 table, and the customer's table stays empty.

<details class="deeper"><summary>Going deeper: keeping one route reflector from holding everything</summary>

A PE holds only the VPNs it serves, but a route reflector serves all the PEs. Doesn't the scaling problem just move there? RFC 4364 answers that the reflectors can be divided up too, each one handling a different set of Route Targets. Then no single device has to hold every VPN's routes ([RFC 4364 §4.3.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.3)).

A second improvement came in November 2006. Without help, a reflector may send a PE every VPN route, including those that no VRF there wants. With **Route Target Constrain**, each PE advertises, in BGP itself, which RTs it wants. The reflector then sends only matching routes. The authors reused ordinary BGP updates for this because BGP already knows how to spread information without loops, inside one AS and across several ([RFC 4684 §1](https://www.rfc-editor.org/rfc/rfc4684.html#section-1)).

The reflector also doesn't have to carry customer traffic. The labels travel inside the routes it reflects, so a reflector outside the forwarding path need not even be able to forward MPLS packets ([RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2)).

</details>

In a simple any-to-any VPN, every PE uses the same RT for both export and import (for example, `65000:100`). But a route can carry several RTs, and the import and export lists can differ. So RTs can also build hub-and-spoke and multi-tenant shared-services topologies, the focus of the next concept lesson.

### VPN service labels and allocation modes

Alongside the RD and RT, the exporting PE allocates a **20-bit MPLS VPN service label**. It encodes it in the 24-bit label field of the VPNv4 NLRI (RFC 8277 §2, which obsoleted RFC 3107). The label tells the egress PE **which VRF (or CE)** an arriving packet belongs to.

Why carry the label inside the BGP route, when LDP already exists to hand out labels? RFC 3107, which standardized it in May 2001, gives the reason. If the edge routers send each other a label along with each route, the interior routers need none of those routes, as long as they support MPLS. The route and its label also arrive together, through the same route reflectors ([RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2)).

How many different labels to use is left "entirely at the discretion of the egress PE" ([RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2)). The ingress PE just pushes the label it was given. So two PEs in one VPN can use different modes, and the table below is a local trade-off, not something the network has to agree on.

Routers allocate VPN labels in one of three granularities:

| Allocation mode | How many labels | Egress PE data-plane action | Trade-off |
|---|---|---|---|
| **Per-VRF** (FRR default) | One label per VRF | Pop label, then perform an IPv4 lookup in that VRF's FIB. | Minimal LFIB state (1 entry per VRF); extra IP lookup at egress. |
| **Per-CE (per-next-hop)** | One label per CE neighbor | Pop label and forward directly to that CE's adjacency. | Avoids the egress IP lookup; moderate LFIB size. Can't serve routes that need a lookup, such as an aggregate or the PE's own connected subnet, which still get a per-VRF label. |
| **Per-prefix** | One label per customer prefix | Pop label and forward directly to the prefix's next hop. | Also avoids the egress IP lookup, and a route that can be reached over more than one attachment circuit can switch circuits without a new label being distributed (RFC 4364 §4.3.2). Consumes one LFIB entry per customer route. |

## The two-label MPLS data plane

Put the control plane and data plane together. Trace a packet from `h1` (`192.168.1.10`) behind `pe1` to `h2` (`192.168.2.10`) behind `pe2`, across the BGP-free core router `p1`:

```mermaid
sequenceDiagram
  participant PE1 as pe1 (Ingress PE)
  participant P1 as p1 (BGP-free P)
  participant PE2 as pe2 (Egress PE)
  Note over PE1,PE2: Control plane (right to left)
  PE2->>P1: LDP: 10.255.0.3/32 → imp-null (3)
  P1->>PE1: LDP: 10.255.0.3/32 → Label 17
  PE2->>PE1: MP-BGP VPNv4: 192.168.2.0/24, NH 10.255.0.3, RT 65000:100, VPN Label 144
  Note over PE1,PE2: Data plane (left to right)
  PE1->>P1: MPLS [Outer 17 (S=0) | Inner 144 (S=1)] + IPv4 192.168.2.10 (106 B)
  P1->>PE2: PHP pops 17 → MPLS [Inner 144 (S=1)] + IPv4 192.168.2.10 (102 B)
  PE2->>PE2: Pops 144 → lookup in VRF cust-a → forward IPv4 to ce2
```

The labels and sizes are the ones captured on `p1` in the `mpls-l3vpn` series after `mpls-l3vpn-as-override-dataplane` (FRR 10.4.1). Both labels are allocated when the routers start, so yours may differ. In our runs the VPN label of VRF `cust-a` was `144` on both PEs.

Notice how **Penultimate Hop Popping (PHP)** works safely in L3VPNs. `p1` pops **only the outer LDP transport label** (`17`, which had `S=0`). The inner VPN label (`144`, with `S=1`) stays untouched on the wire between `p1` and `pe2`. `pe2` receives a single-label frame and uses label `144` to select VRF `cust-a`. It pops `144` and does one IPv4 lookup in VRF `cust-a`, so Customer A's packets never mix with any other tenant's table.

On the wire, the PE–P link carries **two** 4-byte labels (**+8 bytes** of overhead). The P–PE link after PHP carries **one** (**+4 bytes**). `tcpdump` on `p1` shows exactly that for an 84-byte IPv4 ping: `length 106` arriving on `eth1` (14 bytes of Ethernet, two labels, 84 bytes of IPv4) and `length 102` leaving on `eth2`.

Those extra bytes are the running cost of the design, paid on every packet that crosses the core. What they buy is a core that never looks at a customer address.

Now say a core link's Maximum Transmission Unit (MTU) is 1,500 bytes. A 1,500-byte IPv4 customer Transmission Control Protocol (TCP) segment needs 1,508 bytes at `pe1` and can't cross, while the small pings pass cleanly. Where it is dropped decides whether the sender is ever told: `mpls-ldp-mtu-label-stack` measures both cases.

Each label also carries its own Time to Live (TTL). In the capture both labels read `ttl 62`. `h1` sent the ping with IP TTL 64, `ce1` and `pe1` each took one off, and `pe1` copied the result into both labels it pushed. That's the RFC 3443 uniform model, Linux's default (`net.mpls.ip_ttl_propagate = 1`).

```show
title: "One ping from h1 to h2, label by label"
text: Step through the echo request with the labels and sizes captured in the mpls-l3vpn lab.
simplifies: The CE routers and the return packet are left out; the LDP and BGP sessions that built these labels are not drawn.
stage:
  nodes:
    h1: {at: [40, 120], kind: host, label: 192.168.1.10}
    pe1: {at: [200, 120], label: "pe1 (cust-a)"}
    p1: {at: [400, 120], label: "p1 (no BGP)"}
    pe2: {at: [600, 120], label: "pe2 (cust-a)"}
    h2: {at: [760, 120], kind: host, label: 192.168.2.10}
  links:
    - h1-pe1
    - pe1-p1
    - p1-pe2
    - pe2-h2
tables:
  "what each router does":
    columns: [router, looks at, action]
    rows:
      - [pe1, "—", "—"]
simulate:
  - caption: "The ping arrives at pe1 on a port in VRF cust-a, so pe1 looks up 192.168.2.10 in table 100. The route was imported from pe2's VPNv4 advertisement: next hop 10.255.0.3, VPN label 144."
    send:
      - {from: h1, to: pe1, label: "IPv4 → 192.168.2.10", color: "#1c7ed6", pdu: {proto: IPv4, source: 192.168.1.10, destination: 192.168.2.10, length: 84 bytes}}
    tables: {"what each router does": {set: [[pe1, "IPv4 192.168.2.10 in cust-a", "push 144, then 17"]]}}
  - caption: "pe1 pushes the VPN label 144 (bottom of stack, S=1), then the LDP label 17 that p1 advertised for 10.255.0.3. The frame is 106 bytes."
    send:
      - {from: pe1, to: p1, label: "[17 | 144] IPv4", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, outer label: "17 (S=0, TTL 62)", VPN label: "144 (S=1, TTL 62)", frame: 106 bytes}, tag: [outer label, VPN label]}
  - caption: "p1 reads only the top label. Its LFIB says 17 → implicit-null towards pe2, so it pops 17 (Penultimate Hop Popping) and leaves 144 alone. The frame is 102 bytes."
    send:
      - {from: p1, to: pe2, label: "[144] IPv4", color: "#1c7ed6", pdu: {proto: MPLS + IPv4, VPN label: "144 (S=1)", frame: 102 bytes}, tag: [VPN label]}
    tables: {"what each router does": {set: [[p1, "label 17", "pop (implicit-null)"]]}}
  - caption: "pe2's LFIB maps 144 to VRF cust-a. It pops the label and looks up 192.168.2.10 in cust-a's table: one label per VRF means one IP lookup at the egress."
    send:
      - {from: pe2, to: h2, label: "IPv4 → 192.168.2.10", color: "#2b8a3e"}
    tables: {"what each router does": {set: [[pe2, "label 144", "pop, IPv4 lookup in cust-a"]]}}
```

### What keeps the customers apart, and what doesn't

The designers set themselves a clear target: without any encryption, a VPN customer should be as safe as on a Layer 2 backbone such as Frame Relay ([RFC 4364 §1.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.6)). The RFC's conditions for this (§13.1) add that data plane security is then virtually identical to Frame Relay or ATM backbones, provided the control plane is not successfully attacked ([RFC 4364 §13.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.1)).

Two rules carry most of the weight. The first is that a PE refuses labeled packets from a customer. A label *is* the choice of VRF, so a CE that could write its own label could choose somebody else's table. The simplest safe policy is to accept no labels at all from outside the backbone ([RFC 4364 §6](https://www.rfc-editor.org/rfc/rfc4364.html#section-6)). The second is that BGP and LDP sessions are made only with trusted, authenticated peers, because the data plane is only as honest as the control plane that programs it ([RFC 4364 §13.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.2)).

What you don't get is secrecy. The packets cross the provider's links unencrypted, and "private" here means separated, not hidden. A customer who needs confidentiality adds encryption between its own CEs, which the architecture allows ([RFC 4364 §13.1](https://www.rfc-editor.org/rfc/rfc4364.html#section-13.1)).

## Same-ASN customer sites: `as-override`, `allowas-in`, and SoO

Most multi-site enterprises give every branch CE router the same private BGP ASN, such as `AS 65100`. Follow one route. `ce2` advertises `192.168.2.0/24` to `pe2` with the `AS_PATH` `65100`. `pe2` carries it across the provider's AS `65000` to `pe1`. `pe1` advertises it over eBGP to `ce1` with `AS_PATH: 65000 65100`.

Standard eBGP loop prevention (RFC 4271 §9.1.2) scans every received `AS_PATH`. A route that contains the receiver's own ASN is excluded from route selection. `ce1` is also `AS 65100`, so it drops `192.168.2.0/24` without any error message. The only trace is a counter (`AS-PATH loop:` in `show bgp neighbors` on FRR). The VPN stays dark even though the MPLS control plane is completely up.

RFC 4364 §7 allows sites to share an ASN. Every site that isn't a transit network may use the same private ASN, which "will be stripped out by the PE", with Site of Origin (SoO) preventing loops. The RFC doesn't say how the PE does it. Implementations offer two features (in FRR, `neighbor as-override` and `neighbor allowas-in`), and SoO adds the safeguard a dual-homed site needs:

- **`as-override` (PE-side, provider-managed):** before advertising an eBGP update to a CE in ASN `X`, the PE replaces every `X` in the `AS_PATH` with the provider's own ASN (`65000`). `65000 65100` becomes `65000 65000`. The customer CE needs no special configuration.
- **`allowas-in` (CE-side, customer-managed):** the CE relaxes its own loop check to accept routes containing its own ASN up to `N` times. Providers generally prefer `as-override` because they control the PE.
- **SoO (RFC 4364 §7, RFC 4360 §5):** a safeguard for a site that is **dual-homed** to two PEs (`pe1` and `pe3`), when both run `as-override`.
  - *The problem:* `pe1` learns `192.168.1.0/24` from `ce1` and sends it to `pe3`. `pe3` rewrites `65100 → 65000` and advertises it right back into `ce1`, defeating AS-path loop prevention.
  - *The fix:* tag every route learned from Site 1 with a **Route Origin (SoO)** Extended Community (sub-type `0x03`, such as `SoO:65000:1`). `pe3` then never advertises a route tagged `SoO:65000:1` back to any CE interface configured with `SoO:65000:1`.

Both features have the same cost. The AS path is BGP's own record of where a route has been, and each of them stops a router from acting on part of that record. That is where SoO earns its place: it uniquely identifies the set of routes learned from one site, so a PE can recognize them even when the AS path no longer helps ([RFC 4364 §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-7)). FRR's manual makes the same point, saying its per-neighbor SoO setting is especially needed with either feature.

```show
title: "The AS-PATH loop counter, before and after as-override"
text: "A throwaway run of mpls-l3vpn-as-override-dataplane, both sites in AS 65100, on ce1."
scene:
  type: terminal
  host: "ce1 (vtysh)"
  prompt: "ce1#"
  from: "throwaway run of mpls-l3vpn-as-override-dataplane, ce1 before and after Task 1"
simplifies: "Table headers, ce1's own routes and most neighbor output are trimmed."
simulate:
  - caption: "Before as-override: ce1 accepted none of pe1's routes. The only trace is the counter: 4 dropped for an AS-PATH loop."
    run:
      cmd: show bgp neighbors 10.0.11.0
      out: |2
          Prefix statistics:
            AS-PATH loop: 4
          0 accepted, 2 sent prefixes
      hl: {"AS-PATH loop: 4": bad}
  - caption: "After as-override on pe1, the remote site's routes arrive with the path 65000 65000, and ce1 keeps them."
    run:
      cmd: show bgp ipv4 unicast
      out: |2
             Network          Next Hop            Metric LocPrf Weight Path
         *>  10.255.0.5/32    10.0.11.0                0             0 65000 65000 i
         *>  192.168.2.0/24   10.0.11.0                0             0 65000 65000 i
      hl: {"65000 65000": ok}
```

## Seen in a running lab

In `mpls-l3vpn-rd-rt-labels`, `pe1` holds VPNv4 routes for VRF `cust-a`: its own site's, learned
from `ce1`, and the far site's, learned from `pe2` over iBGP (header lines trimmed):

```text
pe1# show bgp ipv4 vpn
...
     Network          Next Hop            Metric LocPrf Weight Path
Route Distinguisher: 10.255.0.1:100
 *>  10.255.0.4/32    10.0.11.1@2<             0             0 65100 i
    UN=10.0.11.1 EC{65000:100} label=80 type=bgp, subtype=5
 *>  192.168.1.0/24   10.0.11.1@2<             0             0 65100 i
    UN=10.0.11.1 EC{65000:100} label=80 type=bgp, subtype=5
Route Distinguisher: 10.255.0.3:100
 *>i 10.255.0.5/32    10.255.0.3               0    100      0 65100 i
    UN=10.255.0.3 EC{65000:100} label=80 type=bgp, subtype=0
 *>i 192.168.2.0/24   10.255.0.3               0    100      0 65100 i
    UN=10.255.0.3 EC{65000:100} label=80 type=bgp, subtype=0
```

Routes are grouped by RD: `10.255.0.1:100` is `pe1`'s own, `10.255.0.3:100` is `pe2`'s, so the
same prefix from two PEs could never collide. `EC{65000:100}` is the Route Target that both export
and import, and `label=80` is the VPN label. Both PEs happen to pick `80` for `cust-a`, not the `144` of the capture above:
labels depend on allocation order, and each is only meaningful to the PE that chose it. In the legend, `@2` means the next hop (`ce1`) sits in VRF id 2, and `<` means `pe1` announces
itself as next hop when it sends these routes to `pe2`.

The far route in the VRF, and the label tables on `p1` and `pe2`:

```text
pe1# show ip route vrf cust-a 192.168.2.0/24
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 200, metric 0, vrf cust-a, best
...
    10.255.0.3(vrf default) (recursive), label 80, weight 1
  *   10.0.1.1, via eth1(vrf default), label 17/80, weight 1

p1# show mpls table
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
 16             LDP   10.0.1.0  implicit-null
 17             LDP   10.0.2.1  implicit-null

pe2# show mpls table
 Inbound Label  Type  Nexthop   Outbound Label
 -----------------------------------------------
...
 80             BGP   cust-a    -
```

This is the two-label stack. The BGP next hop `10.255.0.3` resolves in the global table through
LDP, giving `p1`'s label for `pe2`'s loopback, `17`, on top; the VPN label `80` goes underneath.
`p1`, the only P router, never sees the customer route: it pops `17` (penultimate hop popping,
since `pe2` advertised implicit null for its loopback), and `pe2` receives just `80`. Its entry
`80 → cust-a` means "look the inner packet up in `cust-a`", the per-VRF allocation mode.

## Reference

- [RFC 4364 §3–§4, §7](https://www.rfc-editor.org/rfc/rfc4364.html#section-4): February 2006, obsoletes RFC 2547; VRFs, VPN-IPv4 addresses (§4.1), RD encoding (§4.2), Route Targets (§4.3.1), next hop with RD 0 and automatic RT filtering with the route reflector exception (§4.3.2, §4.3.3), NLRI (§4.3.4); Site of Origin (§7)
- [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html): BGP/MPLS VPNs, Rosen and Rekhter, March 1999, informational: simple for the enterprise and scalable for the provider, no backbone for the VPN owner, overlapping address spaces made distinct by the Route Distinguisher, "severe scalability problems" if a backbone router held every VPN's routes, no single component maintains all VPN routes
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private address blocks, February 1996: usable by many enterprises, unique only within an enterprise
- [RFC 4760 §3, §8](https://www.rfc-editor.org/rfc/rfc4760.html#section-3): Multiprotocol Extensions for BGP-4; MP_REACH_NLRI layout, Reserved byte (was the SNPA count in RFC 2858)
- [RFC 8277 §2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2): carrying labels in BGP NLRI; [§2.2](https://www.rfc-editor.org/rfc/rfc8277.html#section-2.2), the three reserved bits, which should be sent as zero and are ignored on receipt
- [FRR source bgpd/bgp_label.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_label.h): bgp_set_valid_label, which sets the last reserved bit in FRR's own copy of a label
- [RFC 4360 §3.1, §4, §5](https://www.rfc-editor.org/rfc/rfc4360.html#section-4): extended community layout, Route Target sub-type 0x02, Route Origin 0x03
- [RFC 5668](https://www.rfc-editor.org/rfc/rfc5668.html): Four-Octet AS Specific extended communities
- [Linux kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): VRF devices and tables, the l3mdev rule, the unreachable default route in a VRF table with metric 4278198272
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor as-override`, `neighbor allowas-in`; [L3VPN VRFs](https://docs.frrouting.org/en/latest/bgp.html#l3vpn-vrfs): `bgp retain route-target all`, on by default; the per-neighbor Site of Origin setting, said to be especially needed with as-override or allowas-in
- [Linux net/core/fib_rules.c, net/ipv4/fib_rules.c](https://github.com/torvalds/linux/blob/v6.8/net/core/fib_rules.c): a table lookup with no match returns `-EAGAIN` and the next rule is tried
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): a route whose AS_PATH contains the local AS is excluded from route selection
- [RFC 3443](https://www.rfc-editor.org/rfc/rfc3443.html): TTL processing in MPLS networks (uniform model)
- [Linux mpls-sysctl.rst (v6.8)](https://docs.kernel.org/networking/mpls-sysctl.html): `ip_ttl_propagate`, 1 = RFC 3443 Uniform Model, the default
- [FRR source ldpd/ldp_vty_cmds.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/ldp_vty_cmds.c): `label local allocate host-routes`, "allocate local label for host routes only"
- [FRR 10.4 user docs, bgp.rst](https://github.com/FRRouting/frr/blob/stable/10.4/doc/user/bgp.rst): `label vpn export allocation-mode`, `per-vrf` by default
- Live output from the `mpls-l3vpn` lab (FRR 10.4.1, kernel 6.8), after `mpls-l3vpn-as-override-dataplane`: `show mpls table` on `pe1`, `p1` and `pe2`, `show bgp ipv4 vpn` on `pe1`, `tcpdump` of an `h1`→`h2` ping on `p1` (`eth1`, `eth2`), and of the VPNv4 `OPEN` and `UPDATE` messages on `pe1:eth1`
- [FRR source bgpd/bgp_nht.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_nht.c): VPN next hops must resolve over a labeled path
- [RFC 4364 §1, §3.1–§3.2, §5, §6, §13, §16, §18](https://www.rfc-editor.org/rfc/rfc4364.html#section-1): security goal (§1.6), and security virtually identical to Frame Relay or ATM backbones under stated conditions (§13.1); the interface picks the VRF (§3.1, §3.2); PE host routes in the IGP and tunneling as the key to scale (§5); refusing labels from outside (§6); authenticated peers, no encryption (§13); SAFI 128 (§16); contributors (§18)
- [draft-rosen-vpn-mpls-00](https://www.ietf.org/archive/id/draft-rosen-vpn-mpls-00.txt): the first Internet-Draft of the design, Rosen and Rekhter, Cisco, November 1998
- [RFC 2105 §1](https://www.rfc-editor.org/rfc/rfc2105.html#section-1): Cisco Systems' Tag Switching Architecture Overview, Rekhter, Davie, Katz, Rosen and Swallow, February 1997
- [RFC 2283 §3](https://www.rfc-editor.org/rfc/rfc2283.html#section-3): Multiprotocol Extensions for BGP-4, Bates, Chandra, Katz and Rekhter, February 1998: the IPv4-specific parts of BGP-4 and the reasons for two new optional attributes
- [RFC 2917 §2](https://www.rfc-editor.org/rfc/rfc2917.html#section-2): A Core MPLS IP VPN Architecture, Muthukrishnan (Lucent) and Malis (Vivace Networks), September 2000: the virtual router approach
- [RFC 4110 §4.4.4](https://www.rfc-editor.org/rfc/rfc4110.html#section-4.4.4): A Framework for Layer 3 Provider-Provisioned VPNs, Callon and Suzuki, July 2005: aggregated routing, and BGP compared with OSPF and IS-IS for it
- [RFC 4365 §1](https://www.rfc-editor.org/rfc/rfc4365.html#section-1): Applicability Statement for BGP/MPLS IP VPNs: which customers the service suits
- [RFC 4381 §5.1](https://www.rfc-editor.org/rfc/rfc4381.html#section-5.1): Analysis of the Security of BGP/MPLS IP VPNs, M. Behringer, February 2006: what a core misconfiguration can do
- [RFC 4360 §1](https://www.rfc-editor.org/rfc/rfc4360.html#section-1): what extended communities add over ordinary communities
- [RFC 3107 §2](https://www.rfc-editor.org/rfc/rfc3107.html#section-2): Carrying Label Information in BGP-4, Rekhter and Rosen, May 2001: why the label travels with the route, and route reflectors outside the forwarding path
- [RFC 4684 §1](https://www.rfc-editor.org/rfc/rfc4684.html#section-1): Constrained Route Distribution, November 2006: Route Target Constrain
- [Juniper Junos CLI reference, route-distinguisher](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/route-distinguisher-edit-routing-instances-vp.html): a unique RD per PE is recommended
- [Cisco IOS XR BGP guide (Cisco 8000), BGP Route Distinguisher](https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/bgp/bgp-config-cisco8000/r-wrapper-bgp-routing-optimisation-and-convergence-techniques/c-bgp-route-distinguisher.html): a unique RD per PE is required for dual-homed fast reroute, highly recommended otherwise

## Background

**The design.** The design is the work of Eric Rosen and Yakov Rekhter, both at Cisco at the time. They posted it as an Internet-Draft in November 1998 ([draft-rosen-vpn-mpls-00](https://www.ietf.org/archive/id/draft-rosen-vpn-mpls-00.txt)) and published it as RFC 2547, "BGP/MPLS VPNs", in March 1999. It was an informational document, later revised into the RFC 4364 standard of February 2006.

The authors already had most of the parts. In February 1997 both had signed Cisco's overview of tag switching, a label-swapping scheme that its authors said could carry many different routing functions over one simple way of forwarding ([RFC 2105 §1](https://www.rfc-editor.org/rfc/rfc2105.html#section-1)). In February 1998 Rekhter, with Tony Bates, Ravi Chandra and Dave Katz, taught BGP to carry more than IPv4 routes ([RFC 2283](https://www.rfc-editor.org/rfc/rfc2283.html)). RFC 2547 put the two together: labels to carry the packets, BGP to carry the routes.

The private address blocks of RFC 1918 date from February 1996. The fold on RFC 2547 and RFC 4364 in the first Part tells how the document became a standard.

**The rival design.** RFC 2917, which describes virtual routers, came from Lucent and Vivace Networks in September 2000 ([RFC 2917](https://www.rfc-editor.org/rfc/rfc2917.html)).

**Extended communities.** S. Sangli, D. Tappan and Y. Rekhter wrote the extended version of the BGP community ([RFC 4360](https://www.rfc-editor.org/rfc/rfc4360.html)).

## Summary

- The core routers hold only routes and labels for the PE loopbacks. They carry no customer routes and
  run no BGP, which is what lets the service grow.
- A VRF gives each customer its own routing table on the PE. In the usual case the interface a packet
  arrives on picks the table, not anything in the packet.
- PEs exchange VPNv4 routes over MP-BGP. Each one carries a Route Distinguisher, one or more Route
  Targets and a VPN label.
- The Route Distinguisher only makes prefixes unique in BGP. The Route Target decides which VRFs import a
  route, and a mistyped one can put a route in the wrong VRF without any error.
- A different Route Distinguisher on each PE lets a route reflector pass on both paths to a dual-homed site.
- The ingress PE pushes the VPN label, then the transport label. The core pops only the transport label,
  so the egress PE still sees the VPN label and picks the VRF.
- The service separates customers but doesn't encrypt. It relies on a PE refusing labeled packets from
  customers, and on a correctly configured core.
- Sites that share one AS number reject each other's routes as loops. AS override on the PE or a relaxed
  check on the CE fixes that, and Site of Origin protects dual-homed sites.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VRF (Virtual Routing and Forwarding) | A customer's own routing and forwarding tables inside the PE | Virtual Routing and Forwarding (VRF) isolation |
| BGP-free core | A core whose P routers forward on labels and never run BGP | The BGP-free core and next-hop recursion |
| MP-BGP | BGP extended to carry routes of other address families, each tagged with an AFI and a SAFI | MP-BGP VPNv4: carrying VPN routes across the core |
| VPNv4 | The address family for IPv4 VPN routes: AFI 1, SAFI 128 | MP-BGP VPNv4: carrying VPN routes across the core |
| Route Distinguisher (RD) | An 8-byte number in front of an IPv4 prefix that makes it unique in BGP | Route Distinguisher (RD): uniqueness only |
| Route Target (RT) | An extended community that decides which VRFs import a route | Route Target (RT): import and export policy |
| VPN label | The inner label, chosen by the egress PE, that tells it which VRF (or CE) a packet is for | VPN service labels and allocation modes |
| Per-VRF allocation | One VPN label for all routes a VRF exports; FRR's default | VPN service labels and allocation modes |
| AS override | The PE replaces the customer's AS number in the path with its own before it advertises to the CE | Same-ASN customer sites: as-override, allowas-in, and SoO |
| Allow-AS-in | The CE accepts routes that contain its own AS number, up to a set number of times | Same-ASN customer sites: as-override, allowas-in, and SoO |
| Site of Origin (SoO) | A tag on every route learned from one site, so it is never advertised back to that site | Same-ASN customer sites: as-override, allowas-in, and SoO |

## Check your understanding

1. Two customers on the same PE both use `192.168.1.0/24`. Which field keeps their routes distinct inside MP-BGP VPNv4, and which field decides which remote VRFs import each route?

   <details class="deeper"><summary>Answer</summary>

   The 8-byte Route Distinguisher (RD) makes them two separate 12-byte VPNv4 prefixes inside MP-BGP. The 8-byte Route Target (RT) Extended Community controls which VRFs import each route.

   </details>

2. Why is a unique per-PE, per-VRF RD (`<PE-loopback>:<vrf-id>`) preferred over sharing one RD across all PEs in the same VPN?

   <details class="deeper"><summary>Answer</summary>

   If a customer site is dual-homed to two PEs that share the same RD, a VPNv4 Route Reflector sees identical 12-byte prefixes, runs best-path selection, and reflects only one path — hiding the backup PE. Unique per-PE RDs make the two advertisements distinct prefixes so the RR reflects both.

   </details>

3. When PHP runs on `p1` between `pe1` and `pe2` in an L3VPN, does `p1` expose the customer's plain IPv4 packet on the `p1–pe2` link?

   <details class="deeper"><summary>Answer</summary>

   No. `p1` pops only the outer LDP transport label (`S=0`), leaving the inner VPN service label (`S=1`) intact. `pe2` uses that remaining VPN label to identify the destination VRF before popping it and doing an IPv4 lookup.

   </details>

4. Both `ce1` and `ce2` run `AS 65100`, and `pe1` and `pe2` have installed each other's VPNv4 routes in VRF `cust-a`, yet `ce1` has no route to `ce2`'s Local Area Network (LAN). What happened, and how does `as-override` fix it?

   <details class="deeper"><summary>Answer</summary>

   `pe1` advertised `ce2`'s prefix to `ce1` with `AS_PATH: 65000 65100`, and `ce1` rejected it under eBGP AS-path loop prevention because it saw its own ASN (`65100`). `as-override` on the PE rewrites `65100` to the provider's ASN (`65000`), sending `65000 65000` so `ce1` accepts it.

   </details>

## Where you'll see this

- `mpls-l3vpn-bgp-free-core` (and the `mpls-l3vpn` series): building MP-BGP VPNv4, VRF isolation, RD/RT export and import, `as-override`, per-nexthop labels, PE–CE OSPF, local VRF leaking, and MPLS TC bits.
- `mpls-l3vpn-topologies-overlapping-prefixes` (and the `mpls-l3vpn-topologies` series): combining multiple VRFs, overlapping IP spaces, and asymmetric RTs on the same backbone.
- `mpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `srv6-l3vpn-mpbgp-locator`: carrying the same BGP L3VPN service over SRv6 instead of an MPLS two-label stack.
