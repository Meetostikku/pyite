# External eBGP and EVPN Type 5 re-origination

## Introduction

**The border leaf in brief.** A border leaf joins the tenants' routing tables in the fabric to the
routers of the Wide Area Network (WAN) outside. The first lab of this series,
`dc-border-leaf-vrf-lite-handoff`, tells where the design came from and gives Tenant A its table on
`border1`.

**The problem: two kinds of route.** The WAN router speaks plain External Border Gateway Protocol
(eBGP), one IPv4 route per prefix. Inside the fabric the same tenant's routes travel as Ethernet
Virtual Private Network (EVPN) Route Type 5. The border leaf has to turn one into the other, in both
directions, and decide which prefixes may cross at all.

**Where it came from.** Request for Comments (RFC) 9136 defined the Type 5 route in 2021. Rules for passing routes between EVPN and the older BGP Virtual Private Networks (VPNs) followed in September 2026 ([RFC 10039 §5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5)).

**Where this lab fits.** This is the second of three labs in the border leaf series of the data
center module. You bring up eBGP inside the tenant's Virtual Routing and Forwarding (VRF) table on `border1`, filter both directions, and
watch the WAN's prefix reach `h1` as a Type 5 route. The last lab,
`dc-border-leaf-default-route-injection`, adds a default route.

## Before you start

- `dc-border-leaf-vrf-lite-handoff-frr`: `border1` joins Tenant A's routing instance `tenant-a`. You should know how the leaves of one tenant exchange routes and routed traffic, and that the port toward the outside router belongs to the tenant and not to the underlay.
- `bgp-policy-communities-ingress-filters`: prefix lists and eBGP import and export policies. You should know that a routing policy can accept or reject a route in each direction, and what an Autonomous System (AS) path is.

## Scenario

`border1` now holds Tenant A's Virtual Routing and Forwarding (VRF) instance `tenant-a`, with `leaf1`'s subnet `192.168.10.0/24` in it. `wan1` (Autonomous System Number (ASN) `65200`) is waiting to peer with it over `10.0.100.0/31`. In this lab you bring up External Border Gateway Protocol (eBGP) inside `tenant-a` on `border1` and filter both directions. Then you watch `border1` re-originate `203.0.113.0/24` as an Ethernet Virtual Private Network (EVPN) Route Type 5, so `h1` reaches `ext1`.

| Node | VRF / ASN | External peer | Advertised prefix |
|------|-----------|---------------|-------------------|
| `border1` | `tenant-a` / `65102` | `10.0.100.1` (`wan1`) | `192.168.10.0/24` |
| `wan1` | default / `65200` | `10.0.100.0` (`border1`) | `203.0.113.0/24` (`ext1` is `.10`) |

Right now `wan1` keeps trying to connect, but `border1` has no neighbor in `tenant-a` to answer it. `show bgp summary` on `wan1` lists `10.0.100.0` in state `Active` with `Up/Down` `never`. `show bgp vrf tenant-a summary` on `border1` answers `% No BGP neighbors found in VRF tenant-a`.

And `h1`'s ping to `ext1` stops at `leaf1`, which has no route and hits the VRF's unreachable default:

```bash on:h1
ping -c2 -W1 203.0.113.10
```

```text
From 192.168.10.1 icmp_seq=1 Destination Host Unreachable
```

## Concepts for this lab

In lab 1 you built VRF `tenant-a` on `border1` (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you bring up **per-VRF external eBGP** toward the Wide Area Network (WAN) and observe **EVPN Route Type 5 re-origination**.

### Two BGP instances on `border1`

The tenant's routes reach the other leaves over Virtual Extensible LAN (VXLAN), but reach `wan1` as plain routing. So `border1` now runs two separate Border Gateway Protocol (BGP) instances inside one FRRouting (FRR) `bgpd`:

| Instance | FRR block | Sessions | Tables |
|---|---|---|---|
| Default | `router bgp 65102` | Underlay eBGP to both spines over `/31` links; overlay EVPN to both spines from the loopback | Main routing table; the EVPN table |
| Tenant | `router bgp 65102 vrf tenant-a` | Plain Internet Protocol version 4 (IPv4) eBGP to `wan1` (`10.0.100.1`) over `eth3` | VRF `tenant-a` (kernel table `1001`) |

Keeping the external peering inside the VRF instance means external prefixes never touch the underlay's main table. (The spines do hold them as EVPN routes, because they reflect those between the leaves ([Request for Comments (RFC) 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6)). They never forward by them.) It also gives each tenant its own neighbors, prefix filters and maximum-prefix limits. The session to `wan1` is sourced from `eth3`, which lives in `tenant-a`, so it can only be configured in the VRF instance: the default instance cannot even reach `10.0.100.1`.

### Default deny on eBGP

Request for Comments (RFC) 8212 says an eBGP speaker must not accept or send any route until a policy has been configured for the session. FRR enforces this by default with `bgp ebgp-requires-policy`, which is on with `frr defaults traditional`. A session with no route-map comes up `Established`, but `show bgp summary` shows `(Policy)` instead of a prefix count, and nothing moves. On `border1` you add two route-maps, built from prefix lists:

| Route-map | Direction | Prefix list | Allows |
|---|---|---|---|
| `import-wan` | `in` from `wan1` | `wan-prefixes` | `203.0.113.0/24` only |
| `export-tenant` | `out` to `wan1` | `tenant-prefixes` | `192.168.10.0/24` only |

An FRR route-map ends with an implicit deny, so anything the `permit` entry does not match is dropped. (`wan1` is the other organization's router: it runs `frr defaults datacenter`, which turns `ebgp-requires-policy` off.)

**Why deny by default?** Many older routers sent and accepted everything by default. As the Internet grew more tightly connected, one misbehaving router became a risk to everyone. So RFC 8212 turned the default around: no policy, no routes ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

<details class="deeper"><summary>Going deeper: when the default changed</summary>

BGP grew up trusting. In the early days of the Internet, operators passed routes on freely so that all networks could reach each other, and many routers were built to send and accept everything by default. In July 2017, Jared Mauch (Akamai), Job Snijders (NTT Communications) and Greg Hankins (Nokia) changed the default in RFC 8212 ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

</details>

The rule has limits. The RFC itself names one limit: it gives no protection against a malicious or incorrect explicit configuration ([§4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4)). The lesson's own reading of the price is an extra step on every new session, and a session that looks healthy while it carries nothing.

The RFC lets a router offer a setting that turns this off ([§3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3)), and that is what wan1's profile uses. FRR describes the datacenter profile as meant for links inside a single administrative domain ([FRR 10.4 user guide, basic setup](https://docs.frrouting.org/en/stable-10.4/basic.html)). A session to another organization isn't one of those, so border1 keeps the strict default.

The filters matter more than they look. `border1`'s `tenant-a` table holds more than `leaf1`'s `/24`. `h1`'s Type 2 route carries the route target of the Layer 3 VXLAN Network Identifier (L3 VNI), so FRR also installs `h1`'s host route `192.168.10.10/32` in the VRF. The list in `export-tenant` is what stops them. If its route-map permitted everything, `border1` would advertise every tenant host route to the WAN. (With no route-map at all it would send nothing, as above.)

```show
title: Default deny, and two policies that let exactly two prefixes cross
text: Simulated. The tenant-a session on border1 with and without policy.
tables:
  "border1: show bgp vrf tenant-a summary":
    columns: [neighbor, state, PfxRcd, PfxSnt]
    rows:
      - [10.0.100.1, Established, (Policy), (Policy)]
simulate:
  - caption: With no route-map on the session, it comes up Established, but FRR's ebgp-requires-policy accepts nothing and sends nothing. wan1's update is dropped at ingress.
    send:
      - from: wan1
        to: border1
        label: "UPDATE 203.0.113.0/24"
        color: "#1c7ed6"
        drop: "no inbound policy (RFC 8212)"
        pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS path: "65200", Next hop: 10.0.100.1}
        tag: [NLRI, AS path]
  - caption: import-wan permits wan-prefixes, so 203.0.113.0/24 is accepted into tenant-a. Anything else wan1 sends would hit the route-map's implicit deny.
    send:
      - from: wan1
        to: border1
        label: "UPDATE 203.0.113.0/24"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS path: "65200", Next hop: 10.0.100.1}
        tag: [NLRI, AS path]
    tables: {"border1: show bgp vrf tenant-a summary": {set: [[10.0.100.1, Established, "1", (Policy)]]}}
  - caption: tenant-a also holds h1's host route 192.168.10.10/32 (from its Type 2 route). export-tenant permits only 192.168.10.0/24, so only the /24 goes out on egress interface eth3.
    send:
      - from: border1
        to: wan1
        label: "UPDATE 192.168.10.0/24"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE, NLRI: 192.168.10.0/24, AS path: "65102", Next hop: 10.0.100.0, Origin: "? (incomplete)"}
        tag: [NLRI, Next hop]
    tables: {"border1: show bgp vrf tenant-a summary": {set: [[10.0.100.1, Established, "1", "1"]]}}
```

### Re-originating external routes into EVPN Route Type 5

`border1` translates between external IPv4 eBGP and internal EVPN, in both directions. To *re-originate* a route is to build a new one from it, with the border leaf's own attributes. RFC 9136, which defines the Type 5 route, only assumes that a data center gateway trades routes with the WAN. It doesn't say how ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)). A newer standard, RFC 10039, has rules for a gateway between EVPN and the older BGP Virtual Private Networks (VPNs) ([RFC 10039 §5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5)).

**Inbound.** `wan1` advertises `203.0.113.0/24` over IPv4 eBGP. `border1` accepts it through `import-wan` into the `tenant-a` instance. That instance has `advertise ipv4 unicast` under `address-family l2vpn evpn` (from lab 1). So FRR **re-originates** the best IPv4 routes in the VRF as **EVPN Route Type 5**. Routes that came from EVPN in the first place are left out, and so are routes an aggregate suppresses (read in the [FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c), not tested). The new route carries:

- route distinguisher `10.255.0.12:3`;
- route target `65500:50000`;
- L3 VNI `50000`, with `ET:8`, the VXLAN encapsulation community;
- `border1`'s Router's MAC (RMAC), its own Media Access Control (MAC) address;
- `border1`'s own VXLAN Tunnel Endpoint (VTEP) address `10.255.0.12` as next hop.

The external AS path `65200` travels along.

The route itself is one EVPN Network Layer Reachability Information (NLRI) entry inside an `MP_REACH_NLRI` attribute. For an IPv4 prefix it is always 34 bytes after the route-type and length bytes (RFC 9136 §3.1):

```figure
type: header
title: The EVPN Route Type 5 border1 originates for 203.0.113.0/24
note: "Layout from RFC 9136 §3.1; the VNI in the label field from RFC 8365 §5.1.3."
fields:
  - {name: Route Type, short: Type, bits: 8, value: 5, about: "IP Prefix route"}
  - {name: Length, bits: 8, value: 34, about: "bytes that follow, for IPv4"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:3", about: "makes the route unique per IP-VRF"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: 0, about: "all zero: not used as an overlay index"}
  - {name: Ethernet Tag ID, short: Eth Tag, bits: 32, value: 0}
  - {name: IP Prefix Length, short: Len, bits: 8, value: 24, highlight: true}
  - {name: IP Prefix, bits: 32, value: 203.0.113.0, highlight: true}
  - {name: Gateway IP Address, short: GW IP, bits: 32, value: 0.0.0.0, about: "all zero: not used as an overlay index"}
  - {name: Label, bits: 24, value: 50000, about: "for VXLAN, the whole 24 bits carry the L3 VNI"}
```

Only the RD, Ethernet Tag ID, prefix length and prefix form the route's key; BGP compares routes by those four (RFC 9136 §3.1). Everything that tells `leaf1` *how* to reach the prefix sits outside the key:

- the next hop `10.255.0.12`, in `MP_REACH_NLRI`;
- the VNI, in the label field;
- the route target (`RT:65500:50000`), an extended community that selects the importing VRF;
- the encapsulation (`ET:8`, VXLAN), another extended community;
- the Router's MAC (`Rmac`), the third one. It is `border1`'s MAC address, which `leaf1` writes as the inner destination MAC address when it sends traffic into VNI `50000` (RFC 9136 §2).

The split has a use. If border1's RMAC or VNI changes, border1 sends the same key with new details, and that replaces the old route everywhere without a withdrawal ([RFC 4271 §3.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.1)).

**Outbound.** `border1` already holds `192.168.10.0/24` in `tenant-a` from `leaf1`'s Type 5 route. `export-tenant` permits it, so `border1` sends it to `wan1` as an ordinary IPv4 route with next hop `10.0.100.0` and AS path `65102`, all EVPN and VXLAN attributes stripped. The route's origin code stays `?` (incomplete), because `leaf1` put it into BGP with `redistribute connected`.

**Why strip them?** They describe the tunnel inside the fabric, and wan1 isn't in it. RFC 10039 has a similar rule for a gateway between EVPN and an older VPN: by default it does not copy the encapsulation community or the EVPN-only communities, and it sets the route targets afresh. It also says what could go wrong otherwise. A router in the next network might read the label by the wrong encapsulation, and drop the route or program it wrongly ([RFC 10039 §5.2](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.2)).

```show
title: border1 translates between eBGP and EVPN Type 5
text: Simulated. The same prefix, in two protocols, on each side of border1.
tables:
  "leaf1: show ip route vrf tenant-a":
    columns: [prefix, code, via]
    rows:
      - [192.168.10.0/24, "C>*", br10]
simulate:
  - caption: wan1 advertises 203.0.113.0/24 in plain IPv4 eBGP, next hop 10.0.100.1. leaf1 could never reach that address, because the underlay carries only fabric links and loopbacks.
    send:
      - from: wan1
        to: border1
        label: "IPv4 UPDATE"
        color: "#1c7ed6"
        pdu: {proto: BGP UPDATE (IPv4), NLRI: 203.0.113.0/24, AS path: "65200", Next hop: 10.0.100.1}
        tag: [NLRI, Next hop]
  - caption: advertise ipv4 unicast turns the VRF's best route into a Type 5 route under RD 10.255.0.12:3. The next hop becomes border1's own VTEP, and the AS path 65200 travels along.
    send:
      - path: [border1, spine1, leaf1]
        label: "type 5 · 203.0.113.0/24"
        color: "#2b8a3e"
        pdu: {proto: EVPN Type 5 (IP prefix), RD: "10.255.0.12:3", Prefix: 203.0.113.0/24, Route target: "65500:50000", L3 VNI: 50000, RMAC: border1 br50000, Next hop: 10.255.0.12, AS path: "65200"}
        new: [RD, Next hop]
        tag: [Prefix, Next hop]
  - caption: leaf1 installs it in tenant-a via border1's VTEP over L3 VNI 50000. It never learns wan1's address; the AS number is only in the AS path.
    tables: {"leaf1: show ip route vrf tenant-a": {set: [[203.0.113.0/24, "B>*", "10.255.0.12, br50000 onlink"]]}}
```

Neither `leaf1` nor `wan1` knows the other's routing protocol. Notice why `leaf1` gets next hop `10.255.0.12` (`border1`'s VTEP) rather than `10.0.100.1` (`wan1`'s link address): the underlay carries only fabric links and loopbacks, never external subnets, and VXLAN needs a VTEP to tunnel to. `leaf1` reaches `10.255.0.12` over both spines with Equal-Cost Multi-Path (ECMP), as with any other VTEP.

This has a cost and a gain. The cost is that border1 sits in the path of every packet in and out. The gain is that the outside can change without the leaves noticing: renumber the link to wan1, and the next hop that leaf1 uses stays the same.

<details class="deeper"><summary>Going deeper: the two pipelines through border1, and the guard rails on the WAN session</summary>

A route never jumps straight from one protocol to the other: it lands in the tenant's VRF table first, and a separate step copies it out. Each step has its own filter, so a prefix can be stopped at either one.

| Step | Inbound (`203.0.113.0/24`) | Outbound (`192.168.10.0/24`) |
|---|---|---|
| 1. Arrives | eBGP UPDATE from `wan1`, next hop `10.0.100.1` | EVPN Type 5 from `leaf1`, next hop `10.255.0.11` |
| 2. Accepted into the VRF by | the eBGP import policy (`import-wan`) | the VRF's import route target `65500:50000` |
| 3. Best path in the VRF | via `10.0.100.1` on the handoff link | via `10.255.0.11` over L3 VNI `50000` |
| 4. Sent out by | the VRF's EVPN export: new RD, route target, RMAC, VNI, next hop `10.255.0.12` | the eBGP export policy (`export-tenant`), next hop `10.0.100.0` |

Re-origination means `border1` builds a *new* route in step 4: the EVPN-only attributes (RD, route targets, RMAC, encapsulation community, label) are created fresh on the way in and dropped on the way out, and the next hop always becomes `border1`'s own address on the side it sends to.

That is what lets each side resolve the next hop in its own table.

**Why keep the AS path?** It is the loop check. If the route ever comes back to a router whose own AS is already in the path, that router refuses to use it ([RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)). Keeping it isn't a given. RFC 10039 lets a gateway start all the attributes afresh, which is its default, or carry a chosen set along, AS path included ([RFC 10039 §5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5)). In this lab border1 carries it along, as the outputs show.

**RFC 8212 §3 in one sentence:** with no import policy configured, an eBGP speaker treats every received route as rejected, and with no export policy, it advertises nothing. The session itself still comes up, which is why "Established but no prefixes" is the classic symptom.

**Maximum-prefix.** With a loose import policy, a WAN peer that suddenly sends a full Internet table would be re-originated route by route into EVPN and installed on every leaf that imports the tenant's route target. A per-session maximum-prefix limit guards against that. BGP allows two reactions: discard the extra prefixes and keep the session, or close it ([RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7)). A router that closes it must say why, in a NOTIFICATION message with Cease subcode 1, "Maximum Number of Prefixes Reached" ([RFC 4486 §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-4)).

FRR closes the session too, and by default it counts only the prefixes your policy accepts. Its manual adds a warning. Where you can write a prefix list, prefer that, because closing a session is far more destructive than rejecting the routes you don't want ([FRR 10.4 user guide, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html)). In this lab import-wan accepts a single prefix, so the list already does the work. The limit is for sessions where you can't be that exact.

Lab 3 shows the other half of the answer, giving compute leaves a default route instead of every prefix.

**Common mistakes and how they show up.**
- Export policy too broad: the tenant's `/32` host routes, or the default route learned from the WAN, are sent back to the WAN. Look at what `wan1` receives.
- Import policy missing or not matching: the session is up, received routes are listed but not accepted, and leaves never see a Type 5 route for them.
- Same tenant route learned from two border leaves: each re-originates it with its own RD, so leaves see two Type 5 routes and can use both if the VRF allows multipath.

</details>

### Reading the output in this lab

| Where | Command | What to look for |
|---|---|---|
| `border1` | `show bgp vrf tenant-a summary` | `10.0.100.1` with `PfxRcd 1` and `PfxSnt 1`; `(Policy)` would mean a route-map is missing |
| `wan1` | `show bgp ipv4 unicast` | `192.168.10.0/24` via `10.0.100.0`, path `65102 ?`: ordinary IPv4 eBGP |
| `border1` | `show bgp l2vpn evpn route type prefix` | A new route distinguisher `10.255.0.12:3` holding `[5]:[0]:[24]:[203.0.113.0]`, path `65200 i` |
| `leaf1` | `show ip route vrf tenant-a` | `B>* 203.0.113.0/24 [200/0] via 10.255.0.12, br50000 onlink` |
| `h1` | `traceroute -n -q1 -w1 203.0.113.10` | Which routers answer; Task 1 explains the ones that don't |

## Part 1 — How a border leaf bridges IPv4 eBGP and EVPN

`border1` speaks plain IPv4 eBGP to `wan1` inside `tenant-a`, and EVPN to the rest of the fabric.

**Predict.** Once `border1` peers with `wan1` and accepts `203.0.113.0/24`, `leaf1` will reach it through `border1`'s VTEP. A packet from `h1` to `ext1` is then routed by `leaf1`, `border1` and `wan1`. How many hops do you expect `traceroute` from `h1` to show, and which routers?

Once you have your answer, watch how `border1` turns `wan1`'s IPv4 eBGP `UPDATE` into an EVPN Route Type 5 for `leaf1`, and exports `192.168.10.0/24` back out as IPv4 eBGP.

```show
title: Route exchange between wan1 (eBGP) and leaf1 (EVPN Type 5)
text: Step through external eBGP turning into EVPN Route Type 5 and back. After Task 1, Live animates BGP messages on border1–wan1.
live: {link: "border1:eth3", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "External eBGP", color: "#1c7ed6"}
simplifies: The Type 5 route is drawn through spine1 only. The reply to the ping is not shown.
simulate:
  - caption: wan1 advertises 203.0.113.0/24 to border1 over plain IPv4 eBGP in VRF tenant-a, with next hop 10.0.100.1. The import-wan route-map accepts it.
    send:
      - {from: wan1, to: border1, label: "eBGP UPDATE 203.0.113.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv4), NLRI: 203.0.113.0/24, AS_PATH: "65200", Next hop: 10.0.100.1}, tag: [NLRI, Next hop]}
  - caption: border1 re-originates it into EVPN as a Type 5 route with VNI 50000 and itself, 10.255.0.12, as next hop. leaf1 can't reach 10.0.100.1 through the underlay, but it can reach border1's VTEP.
    send:
      - {path: [border1, spine1, leaf1], label: "EVPN Type 5: 203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 5 (IP Prefix), Prefix: 203.0.113.0/24, VNI: "50000", RT: "65500:50000", Next hop: 10.255.0.12}, tag: [Prefix, Next hop]}
  - caption: In the other direction, border1 holds leaf1's Type 5 route for 192.168.10.0/24. export-tenant lets exactly that prefix out to wan1 as ordinary IPv4 eBGP.
    send:
      - {from: border1, to: wan1, label: "eBGP UPDATE 192.168.10.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv4), NLRI: 192.168.10.0/24, AS_PATH: "65102", Next hop: 10.0.100.0}, tag: [NLRI, AS_PATH]}
  - caption: h1 pings ext1. leaf1 routes it into VXLAN VNI 50000 toward border1; border1 decapsulates it and routes it as plain IPv4 out to wan1, which delivers it to ext1.
    send:
      - {path: [h1, leaf1, spine1, border1, wan1, ext1], label: "ICMP Echo, dst ext1", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.10.10, destination: 203.0.113.10}, tag: [destination]}
```

**Task 1.** On `border1`, create prefix lists `tenant-prefixes` (`192.168.10.0/24`) and `wan-prefixes` (`203.0.113.0/24`), route-maps `export-tenant` and `import-wan` that permit them, and an eBGP neighbor `10.0.100.1` (AS `65200`, description `wan1`) in the `tenant-a` BGP instance with `import-wan` inbound and `export-tenant` outbound.

```on:border1
configure terminal
ip prefix-list tenant-prefixes seq 10 permit 192.168.10.0/24
ip prefix-list wan-prefixes seq 10 permit 203.0.113.0/24
route-map export-tenant permit 10
 match ip address prefix-list tenant-prefixes
exit
route-map import-wan permit 10
 match ip address prefix-list wan-prefixes
exit
router bgp 65102 vrf tenant-a
 neighbor 10.0.100.1 remote-as 65200
 neighbor 10.0.100.1 description wan1
 address-family ipv4 unicast
  neighbor 10.0.100.1 activate
  neighbor 10.0.100.1 route-map import-wan in
  neighbor 10.0.100.1 route-map export-tenant out
 exit-address-family
exit
end
```

```vendors
eos:
  cmd: |
    router bgp 65102
     vrf tenant-a
      neighbor 10.0.100.1 remote-as 65200
      neighbor 10.0.100.1 route-map import-wan in
      neighbor 10.0.100.1 route-map export-tenant out
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Check the session from `border1`:

```on:border1
show bgp vrf tenant-a summary
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.100.1      4      65200        12        10        3    0    0 00:00:09            1        1 wan1
```

`border1`'s `tenant-a` BGP table now has routes from both worlds:

```on:border1
show bgp vrf tenant-a ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.10.0/24  10.255.0.11<             0    100      0 ?
 *=                   10.255.0.11<             0    100      0 ?
 *>  192.168.10.10/32 10.255.0.11<             0    100      0 i
 *=                   10.255.0.11<             0    100      0 i
 *>  203.0.113.0/24   10.0.100.1               0             0 65200 i
```

`192.168.10.10/32` is `h1`'s host route, imported from its Type 2 route. `export-tenant` keeps it away from `wan1`, which sees only the `/24`:

```on:wan1
show bgp ipv4 unicast
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.10.0/24  10.0.100.0(border1)
                                                           0 65102 ?
 *>  203.0.113.0/24   0.0.0.0(wan1)            0         32768 i
```

The re-originated Type 5 route, as `border1` sends it into the fabric:

```on:border1
show bgp l2vpn evpn route type prefix
```

```text
Route Distinguisher: 10.255.0.12:3
 *>  [5]:[0]:[24]:[203.0.113.0]
                    10.255.0.12              0             0 65200 i
                    ET:8 RT:65500:50000 Rmac:02:00:0a:ff:00:0c
```

(`leaf1`'s `192.168.10.0/24` under `10.255.0.11:3` is left out. The number after the colon in an automatic RD is an index FRR picks on each router, so yours may read `10.255.0.12:2`.) And `leaf1`'s tenant table:

```on:leaf1
show ip route vrf tenant-a
```

```text
IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:01:22
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:01:22
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:01:22
B>* 203.0.113.0/24 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:11
                           via 10.255.0.12, br50000 onlink, weight 1, 00:00:11
```

Finally, the data path from `h1`:

```bash on:h1
ping -c 4 -W 1 203.0.113.10
traceroute -n -q1 -w1 203.0.113.10
```

```text
traceroute to 203.0.113.10 (203.0.113.10), 30 hops max, 60 byte packets
 1  192.168.10.1  0.047 ms
 2  10.0.100.0  0.071 ms
 3  10.0.100.1  0.033 ms
 4  203.0.113.10  0.030 ms
```

Hop 1 is `leaf1`'s anycast gateway. Hop 2 is `border1`: the packet's Time to Live (TTL) runs out when `border1` routes it in `tenant-a`. `border1` answers from `10.0.100.0`, the only address it has in that VRF. Hop 3 is `wan1` and hop 4 is `ext1`. The spines never appear: they only forward the outer VXLAN packet and never see the inner TTL.

### What happened

`border1` joined two routing worlds: `wan1` received `192.168.10.0/24` as ordinary IPv4 eBGP (AS path `65102`), while `leaf1` received `203.0.113.0/24` as an EVPN Route Type 5 pointing at `border1`'s VTEP (`10.255.0.12`, L3 VNI `50000`). The route-maps decided exactly which prefixes crossed in each direction; `advertise ipv4 unicast` turned every external route `border1` accepted into a Type 5 route. `leaf1` never learns `wan1`'s address. It does see the ASN, 65200, in the route's AS path, but it doesn't need it to forward a packet.

```show
title: How many hops traceroute from h1 shows, and why
text: Simulated. traceroute -n -q1 -w1 203.0.113.10 on h1. Each router where the packet's TTL runs out answers once, and so does the destination.
tables:
  "h1: traceroute":
    columns: [hop, answers]
    rows: []
simulate:
  - caption: TTL 1 expires on leaf1, the gateway.
    send: [{from: h1, to: leaf1, label: "TTL 1", color: "#e8590c"}]
    tables: {"h1: traceroute": {set: [["1", leaf1 (192.168.10.1)]]}}
  - caption: TTL 2 rides the tunnel to border1. The spines route only the outer header and never touch the inner TTL, so they stay hidden.
    send: [{path: [h1, leaf1, spine1, border1], label: "TTL 2 · in VNI 50000", color: "#e8590c"}]
    tables: {"h1: traceroute": {set: [["2", border1]]}}
  - caption: TTL 3 and TTL 4 leave border1 as plain IPv4 and expire on wan1, then reach ext1, which answers.
    send: [{path: [h1, leaf1, spine2, border1, wan1, ext1], label: "TTL 4", color: "#e8590c"}]
    tables: {"h1: traceroute": {set: [["3", wan1 (10.0.100.1)], ["4", ext1 (203.0.113.10)]]}}
```

```show
title: The eBGP session on the handoff link
text: Live. Keep this card active, then reset the session on wan1 with clear bgp ipv4 unicast 10.0.100.0. The session setup and the UPDATEs in both directions cross here, then the KEEPALIVEs.
live:
  link: border1:eth3
  filter: tcp port 179
  label: eBGP
  color: "#1c7ed6"
```

<details class="deeper"><summary>Going deeper: how FRR and SR Linux decide what becomes a Type 5 route</summary>

FRR re-originates from the VRF's BGP table: `advertise ipv4 unicast` sends the best IPv4 routes in `router bgp ... vrf tenant-a` as Type 5, with two exceptions. An optional `route-map` on that line filters what goes out. The first exception is the routes that the VRF learned from EVPN. They are not sent back into EVPN, which is why `leaf1`'s `/24` does not reappear under `border1`'s route distinguisher. The second is a route that an aggregate suppresses.

SR Linux exports more by itself once `bgp-evpn` is enabled on the `ip-vrf`: connected and static routes go out too, without any policy ([Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). Toward an eBGP neighbor it is as strict as FRR, and by default needs explicit import and export policies. FRR expresses the same requirement as `ebgp-requires-policy`.

</details>

```quiz
question: "What next hop does leaf1 install for 203.0.113.0/24, and why?"
choices:
  - text: "10.255.0.12, border1's VTEP, because border1 re-originates the route as Type 5 with itself as next hop"
    correct: true
    why: "VXLAN needs a tunnel endpoint, and border1 is the one that terminates the tunnel and hands off to wan1."
  - text: "10.0.100.1, wan1's address, because BGP keeps the original next hop"
    why: "That address exists only on the eth3 link inside tenant-a; the underlay can't reach it, so border1 replaces it."
  - text: "10.255.0.1, the spine route reflector"
    why: "Route reflectors don't change the next hop; the spines only pass the Type 5 route along."
```

```quiz
question: "border1's tenant-a session to wan1 is Established but shows (Policy). What is missing?"
choices:
  - text: "A route-map on the session; FRR's ebgp-requires-policy accepts and sends nothing without one"
    correct: true
    why: "RFC 8212 default-deny: an eBGP session with no policy carries no routes in either direction."
  - text: "advertise ipv4 unicast under the VRF's l2vpn evpn"
    why: "That controls Type 5 re-origination toward the fabric, not what crosses the wan1 session."
  - text: "Nothing; (Policy) means the routes are being filtered as intended"
    why: "With working policy you'd see prefix counts; (Policy) means no policy at all."
```

```quiz
question: "Why is export-tenant needed even though wan1 should learn tenant-a's routes?"
choices:
  - text: "tenant-a also holds h1's host route 192.168.10.10/32, and only the /24 should reach the WAN"
    correct: true
    why: "The L3 VNI route target pulls host routes into the VRF; the export filter keeps them inside the data center."
  - text: "Without it border1 would send wan1 EVPN routes"
    why: "The wan1 session is plain IPv4; it never carries EVPN routes."
  - text: "It rewrites the next hop to 10.0.100.0"
    why: "eBGP sets its own address as next hop anyway; the route-map only filters."
```

## Summary

- The border leaf runs two BGP instances: one for the fabric, and one inside the tenant's VRF that peers with the outside router. External prefixes never touch the underlay's table.
- An external BGP session moves no routes until a policy allows them. The session can look healthy while it carries nothing.
- You wrote one policy for each direction, so the WAN learned only the tenant's subnet and the fabric learned only the external prefix.
- The border leaf doesn't pass the external route on as it came. It builds a new Type 5 route with its own route distinguisher, RMAC and VTEP address as next hop.
- In the other direction, all EVPN and VXLAN attributes are stripped, and the outside router sees an ordinary IPv4 route.
- The AS path stays on the route through the re-origination, because it is the loop check.
- The trace from the server showed four hops, the border leaf and the WAN router included.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-VRF external eBGP | An external BGP session that lives inside one tenant's VRF, apart from the fabric's own sessions | Two BGP instances on border1 |
| Default deny | No routes are accepted or sent on an external BGP session until a policy allows them | Default deny on eBGP |
| Import and export policy | The filters for routes that come in from the neighbor and for routes that go out to it | Default deny on eBGP |
| Re-origination | Building a new route from an accepted one, with the border leaf's own next hop and attributes | Re-originating external routes into EVPN Route Type 5 |
| Route distinguisher (RD) | The part of the Type 5 route key that differs per leaf, so copies from two border leaves stay apart | Re-originating external routes into EVPN Route Type 5 |
| Next hop | For the leaves, the border leaf's VTEP address and never the outside router's link address | Re-originating external routes into EVPN Route Type 5 |
| Router's MAC (RMAC) | The border leaf's MAC address, which the other leaf writes as the inner destination address | Re-originating external routes into EVPN Route Type 5 |
| Maximum-prefix limit | A cap on the routes that a neighbor may send; it can discard the rest or close the session | Re-originating external routes into EVPN Route Type 5 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-external-ebgp-type-5-frr
```

## Security lens

- Without a strict `import-wan` filter and a maximum-prefix limit, a misconfigured or compromised WAN peer could flood thousands of external prefixes, or a more-specific route inside `192.168.10.0/24`, straight into every compute leaf's EVPN table.
- Notice it: `show bgp vrf tenant-a summary` on `border1` shows an unexpected `PfxRcd` count from `10.0.100.1`. Or `show bgp vrf tenant-a neighbors 10.0.100.1 received-routes` (with soft reconfiguration inbound enabled) lists prefixes you never agreed to.
- Stop it: filter inbound WAN routes with explicit prefix lists (`import-wan`), add `neighbor 10.0.100.1 maximum-prefix` under the VRF's IPv4 address family, and never accept your own tenant prefixes from an external session.

  Why your own? A longer prefix wins everywhere. If wan1 offered 192.168.10.0/25 and border1 took it, border1 would send traffic for half of h1's subnet out to the WAN. The operators' guide to BGP security recommends both the limit ([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)) and the filter on your own prefixes ([§6.1.4](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.4)).

## Further consideration

1. Suppose two data centers both use private ASN `65102` on their border leaves and connect over a WAN (AS `65200`). Why will `border1` drop routes from the remote data center's border leaf, and how do `as-override` (on the WAN side) or `allowas-in` (on the border leaf) solve it? The operators' guide to BGP security says you shouldn't normally accept their own AS number in a path, and that any exception needs careful study ([RFC 7454 §9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9)). What protection do you give up?
2. Why does `leaf1` see `border1`'s loopback (`10.255.0.12`) rather than `wan1`'s link address (`10.0.100.1`) as the next hop for `203.0.113.0/24`?

## Reference

- [RFC 9136 §2, §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): EVPN IP Prefix route (Type 5) layout and route key; the Router's MAC as inner destination address
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): the 24-bit VNI carried in the EVPN label field
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): EVPN Route Type 5 and IP-VRF-to-IP-VRF forwarding
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default eBGP route propagation behavior without policies
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `bgp ebgp-requires-policy`, VRF instances, route-maps, and the limit on prefixes
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/stable-10.4/evpn.html): `advertise ipv4 unicast` and Type 5 routes
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Subcodes for BGP Cease Notification Message
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): Default External BGP Route Propagation Behavior without Policies (July 2017), why the default changed; [§4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4): what it doesn't protect against
- [RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): what the Type 5 standard assumes about the gateway to the WAN
- Rabadan et al., [Interconnecting EVPN and IPVPN Domains](https://www.rfc-editor.org/rfc/rfc10039.html), RFC 10039, September 2026: [§5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5), the two ways to treat attributes when a route is re-originated; [§5.2](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.2), what must not be carried along, and why
- [RFC 4271 §3.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.1): a new route for the same prefix replaces the old one; [§6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7): the two reactions to too many prefixes; [§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): the AS loop check
- [RFC 4486 §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-4): the Cease subcode a router must send when it closes the session over the limit
- [RFC 7454 §6.1.4](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.4), [§8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8) and [§9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9): BGP Operations and Security (February 2015), filtering your own prefixes, limiting the number of prefixes, and your own AS number in a path
- [RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6): BGP Route Reflection, what a route reflector passes on
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): the rule itself, and the option to switch it off
- [FRR 10.4 user guide: Basic Setup](https://docs.frrouting.org/en/stable-10.4/basic.html): what the traditional and datacenter profiles are for
- FRR 10.4.1 source: [bgpd/bgp_evpn.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_evpn.c), which routes of a VRF are exported
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): what SR Linux exports without a policy
