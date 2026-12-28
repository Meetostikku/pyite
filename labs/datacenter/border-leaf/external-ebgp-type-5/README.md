# External eBGP and EVPN Type 5 re-origination

## Before you start

- `dc-border-leaf-vrf-lite-handoff`: `border1` joins Tenant A's routing instance `ip-vrf tenant-a`. You should know how the leaves of one tenant exchange routes and routed traffic, and that the port toward the outside router belongs to the tenant and not to the underlay.
- `bgp-policy-communities-ingress-filters`: prefix lists and eBGP import/export policies. You should know that a routing policy can accept or reject a route in each direction, and what an Autonomous System (AS) path is.

## Scenario

`border1` now holds Tenant A's routing table, the Internet Protocol Virtual Routing and Forwarding (IP-VRF) instance `ip-vrf tenant-a`, with `leaf1`'s subnet `192.168.10.0/24` in it. `wan1` (Autonomous System Number (ASN) `65200`) is waiting to peer with it over `10.0.100.0/31`. In this lab you bring up External Border Gateway Protocol (eBGP) inside `tenant-a` on `border1` and filter both directions. Then you watch `border1` re-originate `203.0.113.0/24` as an Ethernet Virtual Private Network (EVPN) Route Type 5, so `h1` reaches `ext1`.

| Node | VRF / ASN | External peer | Advertised prefix |
|------|-----------|---------------|-------------------|
| `border1` | `tenant-a` / `65102` | `10.0.100.1` (`wan1`) | `192.168.10.0/24` |
| `wan1` | Global / `65200` | `10.0.100.0` (`border1`) | `203.0.113.0/24` (`ext1` `.10`) |

## Concepts for this lab

In lab 1 you built `ip-vrf tenant-a` on `border1` (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you bring up **per-VRF external eBGP** toward the Wide Area Network (WAN) and observe **EVPN Route Type 5 re-origination**.

### Two BGP instances on `border1`

The tenant's routes reach the other leaves over Virtual Extensible LAN (VXLAN), but reach `wan1` as plain routing. So `border1` now runs two separate Border Gateway Protocol (BGP) instances, one per network instance:

| Network instance | Sessions | Tables |
|---|---|---|
| `default` | Underlay eBGP to both spines over `/31` links; overlay Internal BGP (iBGP) EVPN sessions to both spines from the loopback | The underlay route table; the EVPN routes |
| `tenant-a` | Plain Internet Protocol version 4 (IPv4) eBGP (AS `65102`) to `wan1` (`10.0.100.1`, AS `65200`) over `ethernet-1/3.0` | The `tenant-a` route table |

Keeping the external peering inside `tenant-a` means external prefixes never touch the underlay's `default` table. (The spines do hold them as EVPN routes, because they reflect those between the leaves ([Request for Comments (RFC) 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6)). They never forward by them.) It also lets each tenant have its own ASN, prefix filters and maximum-prefix limits.

### Default deny on eBGP

Request for Comments (RFC) 8212 §3 says an eBGP session moves no routes until a policy allows them. So `border1` needs two explicit policies before a single prefix moves in either direction: `import-wan` (matching `203.0.113.0/24`) and `export-tenant` (matching `192.168.10.0/24`).

**Why deny by default?** Many older routers sent and accepted everything by default. As the Internet grew more tightly connected, one misbehaving router became a risk to everyone. So RFC 8212 turned the default around: no policy, no routes ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

The rule has limits. The RFC itself names one limit: it gives no protection against a malicious or incorrect explicit configuration ([§4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4)). The lesson's own reading of the price is an extra step on every new session, and a session that looks healthy while it carries nothing.

The RFC lets a router offer a setting that turns this off ([§3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3)). SR Linux has one, and its default is the safe value ([Nokia SR Linux 25.10, BGP](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html)).

```show
title: Default deny, and two policies that let exactly two prefixes cross
text: Simulated. border1's tenant-a eBGP session with wan1, with import-wan and export-tenant attached.
start:
  ports: {border1:e1-3: {text: "eBGP · tenant-a", tone: info}}
simulate:
  - caption: wan1 offers 203.0.113.0/24. import-wan matches it, so border1 accepts it into tenant-a.
    send: [{from: wan1, to: border1, label: "UPDATE 203.0.113.0/24", color: "#2b8a3e"}]
  - caption: Suppose wan1 also offered some other prefix, say 198.51.100.0/24. Nothing in import-wan matches, and under RFC 8212 default deny it is rejected.
    send: [{from: wan1, to: border1, label: "UPDATE 198.51.100.0/24", color: "#c92a2a", drop: "import-wan rejects"}]
  - caption: Outbound, export-tenant lets only 192.168.10.0/24 out to wan1. The fabric's loopbacks and links live in default and are never even candidates.
    send: [{from: border1, to: wan1, label: "UPDATE 192.168.10.0/24", color: "#2b8a3e"}]
```

### Re-originating external eBGP into EVPN Route Type 5

`border1` translates between external IPv4 eBGP and internal EVPN, in both directions. To *re-originate* a route is to build a new one from it, with the border leaf's own attributes. RFC 9136, which defines the Type 5 route, only assumes that a data center gateway trades routes with the WAN. It doesn't say how ([RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1)). A newer standard, RFC 10039, has rules for a gateway between EVPN and the older BGP Virtual Private Networks (VPNs) ([RFC 10039 §5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5)).

**Inbound.** `wan1` advertises `203.0.113.0/24` over IPv4 eBGP. `border1` accepts it through `import-wan` into `tenant-a`'s route table. Because `bgp-evpn` is enabled on the IP-VRF, `border1` then **re-originates** it as an **EVPN Route Type 5**. The new route carries:

- route distinguisher `10.255.0.12:500`;
- Layer 3 VXLAN Network Identifier (L3 VNI) `50000`;
- route target `target:65500:50000`;
- `border1`'s Router's MAC (RMAC);
- `border1`'s own VXLAN Tunnel Endpoint (VTEP) loopback `10.255.0.12` as BGP next hop.

**Outbound.** `border1` already holds `192.168.10.0/24` in `tenant-a`, from `leaf1`'s Type 5 route. `export-tenant` permits it, so `border1` sends it to `wan1` as an ordinary IPv4 route, with next hop `10.0.100.0` and AS path `65102`. All EVPN and VXLAN attributes are stripped. Neither `leaf1` nor `wan1` needs to know the other's routing protocol or addresses.

**Why strip them?** They describe the tunnel inside the fabric, and wan1 isn't in it. RFC 10039 has a similar rule for a gateway between EVPN and an older VPN: by default it does not copy the encapsulation community or the EVPN-only communities, and it sets the route targets afresh. It also says what could go wrong otherwise. A router in the next network might read the label by the wrong encapsulation, and drop the route or program it wrongly ([RFC 10039 §5.2](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.2)).

Why does `leaf1` get next hop `10.255.0.12` (`border1`'s VTEP) rather than `10.0.100.1` (`wan1`'s link address)? The `default` underlay carries only fabric `/31` links and switch loopbacks, never external subnets. `leaf1` can't reach `10.0.100.1`, but it reaches `10.255.0.12` over both spines with Equal-Cost Multi-Path (ECMP), as with any other VTEP.

This has a cost and a gain. The cost is that border1 sits in the path of every packet in and out. The gain is that the outside can change without the leaves noticing: renumber the link to wan1, and the next hop that leaf1 uses stays the same.

```show
title: border1 translates between eBGP and EVPN Type 5
text: Simulated. border1 translating in both directions once Task 1 is done.
tables:
  "leaf1: tenant-a":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local]
  "wan1: BGP table":
    columns: [prefix, next hop, AS path]
    rows: []
simulate:
  - caption: wan1 advertises 203.0.113.0/24 in plain IPv4 eBGP, next hop 10.0.100.1.
    send: [{from: wan1, to: border1, label: "eBGP · 203.0.113.0/24", color: "#1c7ed6"}]
  - caption: border1 re-originates it as an EVPN Type 5, next hop its own VTEP 10.255.0.12, L3 VNI 50000, its RMAC. leaf1 can't reach 10.0.100.1 in the underlay, but it can reach 10.255.0.12.
    send: [{path: [border1, spine1, leaf1], label: "type 5 · NH 10.255.0.12", color: "#1c7ed6"}]
    tables: {"leaf1: tenant-a": {set: [[203.0.113.0/24, "10.255.0.12 · VNI 50000"]]}}
  - caption: In the other direction, border1 turns leaf1's Type 5 for 192.168.10.0/24 into a plain eBGP route, next hop 10.0.100.0, AS path 65102, EVPN attributes stripped.
    send: [{from: border1, to: wan1, label: "eBGP · 192.168.10.0/24", color: "#1c7ed6"}]
    tables: {"wan1: BGP table": {set: [[192.168.10.0/24, 10.0.100.0, "65102"]]}}
  - caption: h1 can now reach ext1, VXLAN as far as border1 and plain IPv4 after it.
    send: [{path: [h1, leaf1, spine2, border1, wan1, ext1], label: "echo · dst 203.0.113.10", color: "#e8590c"}]
```

The same translation as the tables held it in a run of this lab, about 45 s after Task 1:

```show
title: One route per table, linked across protocols
text: border1's IPv4 BGP table in tenant-a, the EVPN Type 5 routes, and wan1's BGP table, after Task 1 in a run of this lab.
simplifies: Each Type 5 route arrives twice, once from each spine; one copy is drawn. Status codes and the /31 transfer link are left out.
scene:
  type: table
  from: "dc-border-leaf-external-ebgp-type-5 after Task 1, bgp routes on border1 and leaf1, wan1"
  refs: {"border1: IPv4 BGP, tenant-a": {sent on as: "EVPN Type 5 routes"}, "wan1: BGP table": {came from: "EVPN Type 5 routes"}}
tables:
  "border1: IPv4 BGP, tenant-a":
    columns: [prefix, next hop, AS path, sent on as]
    rows:
      - [203.0.113.0/24, "10.0.100.1 (wan1)", "65200", ""]
  "EVPN Type 5 routes":
    columns: [route, RD, next hop, VNI]
    rows: []
  "wan1: BGP table":
    columns: [prefix, next hop, AS path, came from]
    rows:
      - [203.0.113.0/24, "0.0.0.0 (own)", "i", ""]
simulate:
  - caption: "wan1 originates 203.0.113.0/24. border1 learns it over plain IPv4 eBGP into tenant-a: next hop 10.0.100.1, AS path 65200."
    mark: {"border1: IPv4 BGP, tenant-a": {203.0.113.0/24: info}}
  - caption: "border1 re-originates it as an EVPN Type 5 route: RD 10.255.0.12:500, next hop its own VTEP 10.255.0.12, VNI 50000. leaf1 installs 203.0.113.0/24 in tenant-a as bgp-evpn via 10.255.0.12 over VXLAN."
    tables:
      "EVPN Type 5 routes": {set: [["T5 203.0.113.0/24", "10.255.0.12:500", "10.255.0.12 (border1)", "50000"]]}
      "border1: IPv4 BGP, tenant-a": {set: [[203.0.113.0/24, "10.0.100.1 (wan1)", "65200", "T5 203.0.113.0/24"]]}
    mark: {"EVPN Type 5 routes": {"T5 203.0.113.0/24": ok}}
  - caption: "The other way: leaf1 advertises h1's subnet as Type 5, RD 10.255.0.11:500, with target:65500:50000 and mac-nh 1a:d2:03:ff:00:00, leaf1's Router's MAC. border1 imports it into tenant-a."
    tables:
      "EVPN Type 5 routes": {set: [["T5 192.168.10.0/24", "10.255.0.11:500", "10.255.0.11 (leaf1)", "50000"]]}
    mark: {"EVPN Type 5 routes": {"T5 192.168.10.0/24": info}}
  - caption: "border1 sends it to wan1 as plain IPv4: wan1 sees 192.168.10.0/24 with next hop 10.0.100.0 and AS path 65102. No RD, no VNI, no Router's MAC: the EVPN parts stay inside the fabric."
    tables:
      "wan1: BGP table": {set: [[192.168.10.0/24, "10.0.100.0 (border1)", "65102", "T5 192.168.10.0/24"]]}
    mark: {"wan1: BGP table": {192.168.10.0/24: ok}}
  - caption: "Both directions are in place, and h1's ping to ext1 at 203.0.113.10 gets 2 of 2 replies."
    mark: {"border1: IPv4 BGP, tenant-a": {203.0.113.0/24: ok}, "wan1: BGP table": {192.168.10.0/24: ok}}
```

<details class="deeper"><summary>Going deeper: the two pipelines through border1, and the guard rails on the WAN session</summary>

A route never jumps straight from one protocol to the other: it lands in the tenant's VRF table first, and a separate step copies it out. Each step has its own filter, so a prefix can be stopped at either one.

| Step | Inbound (`203.0.113.0/24`) | Outbound (`192.168.10.0/24`) |
|---|---|---|
| 1. Arrives | eBGP UPDATE from `wan1`, next hop `10.0.100.1` | EVPN Type 5 from `leaf1`, next hop `10.255.0.11` |
| 2. Accepted into the VRF by | the eBGP import policy (`import-wan`) | the VRF's import route target `65500:50000` |
| 3. Best path in the VRF | via `10.0.100.1` on the handoff link | via `10.255.0.11` over L3 VNI `50000` |
| 4. Sent out by | the VRF's EVPN export: new RD, route target, RMAC, VNI, next hop `10.255.0.12` | the eBGP export policy (`export-tenant`), next hop `10.0.100.0` |

Re-origination means `border1` builds a *new* route in step 4: the EVPN-only attributes (RD, route targets, RMAC, encapsulation community, label) are created fresh on the way in and dropped on the way out, and the next hop always becomes `border1`'s own address on the side it sends to.

That is what lets each side resolve the next hop in its own table. The AS path is not reset, though: `leaf1` sees `203.0.113.0/24` with AS path `[65200]`, `wan1`'s AS still in it, and `wan1` sees `192.168.10.0/24` with `65102`, the AS of `border1`, the router that sent it over eBGP. Nothing inside the fabric adds to it: the overlay is iBGP in AS `65500`, and the spines reflect routes without changing their AS path (RFC 4456 §10; the overlay groups set `local-as prepend-global-as false`, see `dc-evpn-vxlan-l2-evpn-overlay`).

**Why keep the AS path?** It is the loop check. If the route ever comes back to a router whose own AS is already in the path, that router refuses to use it ([RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2)). Keeping it isn't a given. RFC 10039 lets a gateway start all the attributes afresh, which is its default, or carry a chosen set along, AS path included ([RFC 10039 §5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5)). In this lab border1 carries it along, as the outputs show.

**RFC 8212 §3 in one sentence:** with no import policy configured, an eBGP speaker treats every received route as rejected, and with no export policy, it advertises nothing. The session itself still comes up, which is why "Established but no prefixes" is the classic symptom.

**Maximum-prefix.** With a loose import policy, a WAN peer that suddenly sends a full Internet table would be re-originated route by route into EVPN and installed on every leaf that imports the tenant's route target. A per-session maximum-prefix limit guards against that. BGP allows two reactions: discard the extra prefixes and keep the session, or close it ([RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7)). A router that closes it must say why, in a NOTIFICATION message with Cease subcode 1, "Maximum Number of Prefixes Reached" ([RFC 4486 §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-4)).

SR Linux closes the session, unless you tell it only to warn. You choose whether it counts every route received or only those your policy accepts. Then there is a catch: by default it opens the session again at once. If the neighbor still sends too much, the session goes up and down until you set a restart timer ([Nokia SR Linux 25.10, BGP](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html)).

Lab 3 shows the other half of the answer, giving compute leaves a default route instead of every prefix.

**Common mistakes and how they show up.**
- Export policy too broad: routes the WAN shouldn't see are sent out. In a fabric that turns host routes on, that includes the tenant's `/32` host routes; on SR Linux they are off by default ([Nokia SR Linux 25.10, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html)). With a second border leaf, a default route that one learned could leave here too. Look at what `wan1` receives.
- Import policy missing or not matching: the session is up, received routes are listed but not accepted, and leaves never see a Type 5 route for them.
- Same tenant route learned from two border leaves: each re-originates it with its own RD, so leaves see two Type 5 routes and can use both if the VRF allows multipath.

</details>

### Reading the `show` output in this lab

| Where | Command | What to look for |
|---|---|---|
| `wan1` | `show bgp ipv4 unicast` | `*>  192.168.10.0/24  10.0.100.0 ... 65102 i`: ordinary IPv4 eBGP, no EVPN attributes |
| `leaf1` | `show network-instance tenant-a route-table ipv4-unicast summary` | `203.0.113.0/24` with `Route Type: bgp-evpn` and `Next-hop (Type): 10.255.0.12/32 (indirect/vxlan)` |
| `h1` | `traceroute -n -q1 -w1 203.0.113.10` | Which routers answer; Task 1 explains the ones that don't |

In `wan1`'s line, the next hop is `border1`'s handoff address. The AS path `65102` is `border1`'s tenant AS, added as the route leaves over eBGP. (`border1` itself sees `leaf1`'s Type 5 with an empty AS path, because it never left the overlay AS.) The origin `i`, Interior Gateway Protocol (IGP), is carried over from `leaf1`'s route. The first hop of the traceroute is `192.168.10.1`, `leaf1`'s Integrated Routing and Bridging (IRB) interface.

## Part 1 — How a border leaf bridges IPv4 eBGP and EVPN

`border1` speaks plain IPv4 eBGP to `wan1` inside `tenant-a`, and EVPN to the rest of the fabric.

**Predict.** Once `border1` peers with `wan1` and accepts `203.0.113.0/24`, `leaf1` will reach it through `border1`'s VTEP. A packet from `h1` to `ext1` is then routed by `leaf1`, `border1` and `wan1`. How many hops do you expect `traceroute` from `h1` to show, and which routers?

Once you have your answer, watch how `border1` translates `wan1`'s IPv4 eBGP `UPDATE` into an EVPN Route Type 5 for `leaf1`, and exports `192.168.10.0/24` back out as IPv4 eBGP.

```show
title: Route exchange between wan1 (eBGP) and leaf1 (EVPN Type 5)
text: Step through external eBGP turning into EVPN Route Type 5 and back. After Task 1, Live animates BGP messages on border1–wan1.
live: {link: "border1:e1-3", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "External eBGP", color: "#1c7ed6"}
simplifies: The Type 5 route is drawn through spine1 only. The reply to the ping is not shown.
simulate:
  - caption: wan1 advertises 203.0.113.0/24 to border1 over plain IPv4 eBGP in tenant-a, with next hop 10.0.100.1. import-wan accepts it.
    send:
      - {from: wan1, to: border1, label: "eBGP UPDATE 203.0.113.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv4), NLRI: 203.0.113.0/24, AS_PATH: "65200", Next hop: 10.0.100.1}, tag: [NLRI, Next hop]}
  - caption: border1 re-originates it into EVPN as a Type 5 route with VNI 50000 and itself, 10.255.0.12, as next hop. leaf1 can't reach 10.0.100.1 through the underlay, but it can reach border1's VTEP.
    send:
      - {path: [border1, spine1, leaf1], label: "EVPN Type 5: 203.0.113.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE (EVPN), Route type: 5 (IP Prefix), Prefix: 203.0.113.0/24, VNI: "50000", RT: "target:65500:50000", Next hop: 10.255.0.12}, tag: [Prefix, Next hop]}
  - caption: In the other direction, border1 holds leaf1's Type 5 route for 192.168.10.0/24. export-tenant lets exactly that prefix out to wan1 as ordinary IPv4 eBGP.
    send:
      - {from: border1, to: wan1, label: "eBGP UPDATE 192.168.10.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv4), NLRI: 192.168.10.0/24, AS_PATH: "65102", Next hop: 10.0.100.0}, tag: [NLRI, AS_PATH]}
  - caption: h1 pings ext1. leaf1 routes it into VXLAN VNI 50000 toward border1; border1 decapsulates it and routes it as plain IPv4 out to wan1, which delivers it to ext1.
    send:
      - {path: [h1, leaf1, spine1, border1, wan1, ext1], label: "ICMP Echo, dst ext1", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.10.10, destination: 203.0.113.10}, tag: [destination]}
```

**Task 1.** On `border1`, create scoped policies `export-tenant` (`192.168.10.0/24`) and `import-wan` (`203.0.113.0/24`), and configure eBGP inside `network-instance tenant-a` (AS `65102`) peering with `wan1` (`10.0.100.1`, AS `65200`).

```on:border1
enter candidate
set / routing-policy prefix-set tenant-prefixes prefix 192.168.10.0/24 mask-length-range exact
set / routing-policy prefix-set wan-prefixes prefix 203.0.113.0/24 mask-length-range exact
set / routing-policy policy export-tenant statement 10 match prefix prefix-set tenant-prefixes
set / routing-policy policy export-tenant statement 10 action policy-result accept
set / routing-policy policy export-tenant default-action policy-result reject
set / routing-policy policy import-wan statement 10 match prefix prefix-set wan-prefixes
set / routing-policy policy import-wan statement 10 action policy-result accept
set / routing-policy policy import-wan default-action policy-result reject
set / network-instance tenant-a protocols bgp autonomous-system 65102
set / network-instance tenant-a protocols bgp router-id 10.255.0.12
set / network-instance tenant-a protocols bgp afi-safi ipv4-unicast admin-state enable
set / network-instance tenant-a protocols bgp group external peer-as 65200
set / network-instance tenant-a protocols bgp group external import-policy [ import-wan ]
set / network-instance tenant-a protocols bgp group external export-policy [ export-tenant ]
set / network-instance tenant-a protocols bgp neighbor 10.0.100.1 peer-group external
commit now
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

Verify the routes on `wan1` and `leaf1`, then ping and traceroute `ext1` from `h1`:

```on:wan1
show bgp ipv4 unicast
```

```on:leaf1
show network-instance tenant-a route-table ipv4-unicast summary
```

```bash on:h1
ping -c 4 -W 1 203.0.113.10
traceroute -n -q1 -w1 203.0.113.10
```

```text
traceroute to 203.0.113.10 (203.0.113.10), 30 hops max, 60 byte packets
 1  192.168.10.1  1.325 ms
 2  203.0.113.10  1.046 ms
```

Two hops, although the packet is routed by `leaf1`, `border1` and `wan1`. The Time to Live (TTL)
shows why. We sent `ping -c 1 -t 5 203.0.113.10` from `h1` and captured it on the way (`tcpdump -v`):

| Where | Outer (VXLAN) TTL | Inner TTL |
|---|---|---|
| leaves `h1` | — | `5` |
| `leaf1` → `spine2` | `255` | `4` (`leaf1` routed it) |
| `spine2` → `border1` | `254` | `4` |
| `border1` → `wan1` | — | `253` |
| `wan1` → `ext1` | — | `252` |

`leaf1` decrements the inner TTL as a router should. Then it encapsulates the packet with a fresh
outer TTL of `255`. When `border1` decapsulates, the routed packet carries on with a TTL taken from
the outer header: `254`, minus one for `border1`'s own routing. The `4` that `h1` and `leaf1` left in
it is gone.

So any probe that gets past `leaf1` reaches `wan1` with TTL `253`, whatever `h1` set. A probe sent
with TTL 2 arrives at `wan1` with `253` too. `border1` and `wan1` never see a TTL run out, never send
"time exceeded", and never appear in the trace. The same happens on the way back: `h1`'s ping
replies arrive with `ttl=253`.

This is SR Linux 25.10's behavior in this lab, measured, not a standard. RFC 7348 doesn't say how a
VTEP sets the TTL of a packet it routes out of a tunnel. RFC 9135, on routing between leaves, expects
something else: the leaf at the far end lowers the packet's own TTL by one ([RFC 9135
§5.5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.5)). In the FRRouting (FRR) version of this lab,
which forwards in the Linux kernel, the same trace shows four hops, `border1` (`10.0.100.0`) and
`wan1` (`10.0.100.1`) included.

Does it matter beyond a short trace? The TTL is there to stop a routing mistake from melting the
network: a packet caught in a loop dies when the count runs out ([RFC 1812
§5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)).

With the numbers above, each trip through the
tunnel hands the packet a fresh count. So a loop that passes through the fabric would not end that
way. (This follows from the measurements; we didn't build such a loop.) It is one more reason to
filter carefully on the WAN session.

```show
title: How many hops traceroute from h1 shows, and why
text: Simulated. traceroute -n -q1 -w1 203.0.113.10 on h1, with the TTLs measured above. Only a router where the TTL runs out answers, and so does the destination.
tables:
  "h1: traceroute":
    columns: [hop, answers]
    rows: []
simulate:
  - caption: TTL 1 runs out on leaf1, the gateway, which answers from 192.168.10.1.
    send: [{from: h1, to: leaf1, label: "TTL 1", color: "#e8590c"}]
    tables: {"h1: traceroute": {set: [["1", leaf1 (192.168.10.1)]]}}
  - caption: TTL 2. leaf1 lowers the inner TTL to 1 and wraps the packet in VXLAN with outer TTL 255. The spines route only the outer header.
    send: [{path: [h1, leaf1, spine2, border1], label: "TTL 2 · outer 255", color: "#e8590c"}]
  - caption: border1 decapsulates and routes the packet on with TTL 253, taken from the outer header. wan1 lowers it to 252, so nothing runs out until ext1, which answers.
    send: [{path: [border1, wan1, ext1], label: "TTL 253", color: "#e8590c"}]
    tables: {"h1: traceroute": {set: [["2", ext1 (203.0.113.10)]]}}
```

### What happened

`border1` bridged two routing worlds cleanly: `wan1` received `192.168.10.0/24` as ordinary IPv4 eBGP (AS path `65102` in `wan1`'s table), while `leaf1` received `203.0.113.0/24` as an EVPN Route Type 5 pointing at `border1`'s VTEP (`10.255.0.12`, L3 VNI `50000`). Compute leaf `leaf1` never needs to know `wan1`'s IP address or ASN.

**First the session, then the policies (measured).** We tried Task 1 in two steps. First we configured the session with no `import-policy` or `export-policy`. It reached `established` and `wan1`'s route arrived. But `info from state network-instance tenant-a protocols bgp neighbor 10.0.100.1 afi-safi ipv4-unicast` read `received-routes 1`, `active-routes 0`, `rejected-routes 1`. That is SR Linux's RFC 8212 setting: its `ebgp-default-policy` has `import-reject-all true` and `export-reject-all true` by default.

Then we committed the two policies while capturing on `wan1`'s `eth1`. Only 19-byte KEEPALIVE messages crossed: no UPDATE and no route refresh request. `border1` had kept the rejected route and simply evaluated it again under `import-wan`. Seconds later `203.0.113.0/24` was active in `tenant-a` and present on `leaf1`.

**The UPDATEs on the wire.** To see the routes themselves cross, we reset the session from `wan1` (`clear bgp ipv4 unicast 10.0.100.0`) and captured again. Once the session was back up, `wan1` sent one UPDATE: origin IGP, AS_PATH `65200`, NEXT_HOP `10.0.100.1`, MULTI_EXIT_DISC `0`, prefix `203.0.113.0/24`.

An End-of-RIB marker followed, which is an UPDATE with nothing in it. It tells the other side that the first full set of routes is complete. It was made for graceful restart, but is recommended for every session, because knowing that helps convergence ([RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2)). Here is `border1`'s UPDATE, 47 bytes:

```figure
type: header
title: "border1's UPDATE to wan1, as captured on wan1's eth1"
note: "Layout from RFC 4271 §4.3."
fields:
  - {name: Marker, bits: 128, value: "all ones"}
  - {name: Length, bits: 16, value: 47}
  - {name: Type, bits: 8, value: "2 (UPDATE)"}
  - {name: Withdrawn Routes Length, short: Withdrawn Len, bits: 16, value: 0}
  - {name: Total Path Attribute Length, short: Attr Len, bits: 16, value: 20}
  - {name: "ORIGIN (flags 0x40, type 1, length 1)", short: ORIGIN, bits: 32, value: "0 (IGP)"}
  - {name: "AS_PATH (flags 0x40, type 2, length 6)", short: AS_PATH, bits: 72, value: "AS_SEQUENCE: 65102", highlight: true, about: "Segment type, count, then four bytes per AS: only border1's tenant AS 65102"}
  - {name: "NEXT_HOP (flags 0x40, type 3, length 4)", short: NEXT_HOP, bits: 56, value: 10.0.100.0, highlight: true, about: "border1's own handoff address, not leaf1's VTEP"}
  - {name: NLRI, bits: 32, value: "/24 192.168.10", about: "One length byte, then only the 3 prefix bytes"}
```

No MP_REACH_NLRI, no extended communities, no label: nothing in it tells `wan1` that EVPN exists.

Then `wan1` did something worth knowing: it advertised `192.168.10.0/24` straight back to `border1`, with AS_PATH `65200 65102`. FRR (`wan1`'s software) does not withhold a route from a peer whose AS is already in the path. It has a check for that, but it is off by default ([FRR 10.4 user guide, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html)).

So the receiver has to sort it out (RFC 4271 §9.1.2). `border1` lists it in `tenant-a`'s BGP table, unused. It counts it in `rejected-routes 1` (with `received-routes 2`, `active-routes 1`, `sent-routes 1`): `import-wan` doesn't match it, and its AS path holds `border1`'s own AS.

**The Type 5 that leaf1 receives.** `show network-instance default protocols bgp routes evpn route-type 5 prefix 203.0.113.0/24 detail` on `leaf1` lists the route twice, once via each spine. Each copy shows:

- route distinguisher `10.255.0.12:500` and label `50000` (the L3 VNI);
- BGP next hop `10.255.0.12` and AS path `[65200]`;
- communities `target:65500:50000`, `mac-nh:1a:2b:00:ff:00:00` (`border1`'s RMAC) and `bgp-tunnel-encap:VXLAN`;
- `Originator-ID 10.255.0.12`, with a cluster list of the spine it came through (the spines are route reflectors).

The path via `spine1` is best; the other loses the tie-break on `peer-ip`.

Laid out from RFC 9136 §3.1, the route key and label of that Type 5 look like this. The next hop and the three communities travel outside it, in `MP_REACH_NLRI` and the extended communities attribute:

```figure
type: header
title: The EVPN Route Type 5 border1 originates for 203.0.113.0/24
note: "Layout from RFC 9136 §3.1; the VNI in the label field from RFC 8365 §5.1.3."
fields:
  - {name: Route Type, short: Type, bits: 8, value: 5, about: "IP Prefix route"}
  - {name: Length, bits: 8, value: 34, about: "bytes that follow, for IPv4"}
  - {name: Route Distinguisher, short: RD, bytes: 8, value: "10.255.0.12:500", about: "makes the route unique per IP-VRF"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, value: 0, about: "all zero: not used as an overlay index"}
  - {name: Ethernet Tag ID, short: Eth Tag, bits: 32, value: 0}
  - {name: IP Prefix Length, short: Len, bits: 8, value: 24, highlight: true}
  - {name: IP Prefix, bits: 32, value: 203.0.113.0, highlight: true}
  - {name: Gateway IP Address, short: GW IP, bits: 32, value: 0.0.0.0, about: "all zero: not used as an overlay index"}
  - {name: Label, bits: 24, value: 50000, about: "for VXLAN, the whole 24 bits carry the L3 VNI"}
```

Only the RD, Ethernet Tag ID, prefix length and prefix form the route's key; BGP compares routes by those four (RFC 9136 §3.1).

The split has a use. If border1's RMAC or VNI changes, border1 sends the same key with new details, and that replaces the old route everywhere without a withdrawal ([RFC 4271 §3.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.1)). The label field holds the whole 24-bit VNI `50000` (RFC 8365 §5.1.3). `mac-nh` is the Router's MAC: `border1`'s Media Access Control (MAC) address. `leaf1` writes it as the inner destination address when it sends traffic toward `border1` (RFC 9136 §2).

```show
title: The eBGP session on the handoff link
text: Live. Keep this card active, then reset the session on wan1 with clear bgp ipv4 unicast 10.0.100.0. The session setup, both UPDATEs, both End-of-RIB markers and wan1's echo of 192.168.10.0/24 cross here, then KEEPALIVEs every 3 seconds.
live:
  link: border1:e1-3
  filter: tcp port 179
  label: eBGP
  color: "#1c7ed6"
```

<details class="deeper"><summary>Going deeper: SR Linux vs FRRouting Type 5 re-origination</summary>

On SR Linux, active eBGP routes inside an `ip-vrf` are re-originated into EVPN Route Type 5 automatically, once `bgp-evpn` is enabled on that `ip-vrf`. Explicit `import-policy` and `export-policy` are still mandatory (RFC 8212 §3). On FRR, re-origination needs `advertise ipv4 unicast` under `address-family l2vpn evpn` inside `router bgp <as> vrf <name>`.

</details>

```quiz
question: "After Task 1, what next hop does leaf1 show for 203.0.113.0/24?"
choices:
  - text: "10.255.0.12, border1's VTEP loopback"
    correct: true
    why: "border1 re-originates the route as a Type 5 with itself as next hop, because leaf1's underlay can't reach wan1's link address."
  - text: "10.0.100.1, wan1's address"
    why: "That address lives only in border1's tenant-a; the fabric underlay doesn't carry it, so leaf1 couldn't resolve it."
  - text: "spine1, which forwards the traffic"
    why: "Spines only route the outer packet; the EVPN next hop is the VTEP that decapsulates it."
```

```quiz
question: "border1 brings up the eBGP session with wan1 but has not attached import-wan yet. What happens to 203.0.113.0/24?"
choices:
  - text: "It is rejected, so leaf1 never gets a Type 5 for it"
    correct: true
    why: "RFC 8212 default deny blocks every route on an eBGP session until an import policy accepts it. Measured on border1: received-routes 1, active-routes 0, rejected-routes 1."
  - text: "It is accepted, since tenant-a is a separate VRF"
    why: "Being in a VRF doesn't exempt the session from RFC 8212's default deny."
  - text: "It is accepted but not re-originated into EVPN"
    why: "It never gets as far as tenant-a's route table, so there's nothing to re-originate."
```

## Summary

- The border leaf runs two BGP instances: one for the fabric, and one inside the tenant's VRF that peers with the outside router. External prefixes never touch the underlay's table.
- An external BGP session moves no routes until a policy allows them. The session can look healthy while it carries nothing.
- You wrote one policy for each direction, so the WAN learned only the tenant's subnet and the fabric learned only the external prefix.
- The border leaf doesn't pass the external route on as it came. It builds a new Type 5 route with its own route distinguisher, RMAC and VTEP address as next hop.
- In the other direction, all EVPN and VXLAN attributes are stripped, and the outside router sees an ordinary IPv4 route.
- The AS path stays on the route through the re-origination, because it is the loop check.
- The trace from the server showed two hops although three routers route the packet, because border1 takes the packet's new TTL from the outer header.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-VRF external eBGP | An external BGP session that lives inside one tenant's VRF, apart from the fabric's own sessions | Two BGP instances on border1 |
| Default deny | No routes are accepted or sent on an external BGP session until a policy allows them | Default deny on eBGP |
| Import and export policy | The filters for routes that come in from the neighbor and for routes that go out to it | Default deny on eBGP |
| Re-origination | Building a new route from an accepted one, with the border leaf's own next hop and attributes | Re-originating external eBGP into EVPN Route Type 5 |
| Route distinguisher (RD) | The part of the Type 5 route key that differs per leaf, so copies from two border leaves stay apart | Re-originating external eBGP into EVPN Route Type 5 |
| Next hop | For the leaves, the border leaf's VTEP address and never the outside router's link address | Re-originating external eBGP into EVPN Route Type 5 |
| Router's MAC (RMAC) | The border leaf's MAC address, which the other leaf writes as the inner destination address | What happened |
| Maximum-prefix limit | A cap on the routes that a neighbor may send; it can discard the rest or close the session | Re-originating external eBGP into EVPN Route Type 5 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-external-ebgp-type-5
```

## Security lens

- Without a strict `import-wan` prefix filter and a maximum-prefix limit, a misconfigured or compromised WAN peer could flood thousands of external prefixes, or a more-specific route inside `192.168.10.0/24`, straight into every compute leaf's EVPN table.
- Notice it: `show network-instance tenant-a protocols bgp neighbor` on `border1` shows unexpected `received-routes` from `10.0.100.1`.
- Stop it: filter inbound WAN routes with explicit prefix-sets (`import-wan`) and enforce a maximum-prefix limit. In this lab `max-received-routes` reads `4294967295` on the `wan1` session, which is no limit at all. Also reject your own tenant prefixes on inbound external sessions.

  Why your own? A longer prefix wins everywhere. If wan1 offered 192.168.10.0/25 and border1 took it, border1 would send traffic for half of h1's subnet out to the WAN. The operators' guide to BGP security recommends both the limit ([RFC 7454 §8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8)) and the filter on your own prefixes ([§6.1.4](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.4)).

## Further consideration

1. Suppose two data centers both use private ASN `65102` on their border leaves and connect over a WAN (`AS 65200`). Why will `border1` drop routes from the remote data center's border leaf, and how do `as-override` or `allow-own-as` solve it? The operators' guide to BGP security says you shouldn't normally accept their own AS number in a path, and that any exception needs careful study ([RFC 7454 §9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9)). What protection do you give up?
2. Why does `leaf1` see `border1`'s loopback (`10.255.0.12`) rather than `wan1`'s link IP (`10.0.100.1`) as the next hop for `203.0.113.0/24`?

## Background

This section is history. The lab doesn't depend on it.

**Default deny.** BGP grew up trusting. In the early days of the Internet, operators passed routes on freely so that all networks could reach each other, and many routers were built to send and accept everything by default. In July 2017, Jared Mauch (Akamai), Job Snijders (NTT Communications) and Greg Hankins (Nokia) changed the default in RFC 8212 ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

**EVPN gateways.** RFC 9136 defined the Type 5 route in 2021. Rules for passing routes between EVPN and the older BGP Virtual Private Networks (VPNs) followed in September 2026 ([RFC 10039 §5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5)).

## Reference

- [RFC 9136 §2, §3.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-3.1): EVPN IP Prefix route (Type 5) layout and route key; the Router's MAC as inner destination address
- [RFC 8365 §5.1.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-5.1.3): the 24-bit VNI carried in the EVPN label field
- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4): the models for joining tenant tables with Type 5 routes
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default eBGP policy requirements
- [RFC 4271 §4.3, §5.1, §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): UPDATE format and path attributes (the figure), and the receiver's AS-loop check
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): the End-of-RIB marker, an UPDATE with no routes
- [RFC 4456 §10](https://www.rfc-editor.org/rfc/rfc4456.html#section-10): route reflectors don't change the AS path (Concepts fold)
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html): VXLAN; it doesn't say how a VTEP sets the TTL of a packet routed out of a tunnel
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): the two-hop traceroute and the inner and outer TTLs captured on `leaf1`, `border1` and `wan1`; neighbor counters before and after the policies, `ebgp-default-policy`, BGP captures on `wan1` `eth1` during the policy commit and a session reset, `tenant-a`'s BGP table on `border1`, and the Type 5 detail on `leaf1`
- [Nokia SR Linux 25.10 Routing Protocols Guide, BGP](https://documentation.nokia.com/srlinux/25-10/books/routing-protocols/bgp.html): BGP peering and routing policy, what happens without a policy, and prefix limits
- [Nokia SR Linux 25.10 VPN Services Guide, EVPN for Layer 3](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-3.html): host routes being off by default
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): the sender's AS loop check, off by default
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486.html#section-3): Subcodes for BGP Cease Notification Message
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): Default External BGP Route Propagation Behavior without Policies (July 2017), why the default changed; [§4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4): what it doesn't protect against
- [RFC 9136 §4.4.1](https://www.rfc-editor.org/rfc/rfc9136.html#section-4.4.1): what the Type 5 standard assumes about the gateway to the WAN
- Rabadan et al., [Interconnecting EVPN and IPVPN Domains](https://www.rfc-editor.org/rfc/rfc10039.html), RFC 10039, September 2026: [§5](https://www.rfc-editor.org/rfc/rfc10039.html#section-5), the two ways to treat attributes when a route is re-originated; [§5.2](https://www.rfc-editor.org/rfc/rfc10039.html#section-5.2), what must not be carried along, and why
- [RFC 4271 §3.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.1): a new route for the same prefix replaces the old one; [§6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7): the two reactions to too many prefixes; [§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): the AS loop check
- [RFC 4486 §4](https://www.rfc-editor.org/rfc/rfc4486.html#section-4): the Cease subcode a router must send when it closes the session over the limit
- [RFC 7454 §6.1.4](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.4), [§8](https://www.rfc-editor.org/rfc/rfc7454.html#section-8) and [§9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9): BGP Operations and Security (February 2015), filtering your own prefixes, limiting the number of prefixes, and your own AS number in a path
- [RFC 4456 §6](https://www.rfc-editor.org/rfc/rfc4456.html#section-6): BGP Route Reflection, what a route reflector passes on
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): the rule itself, and the option to switch it off
- [RFC 4724 §2](https://www.rfc-editor.org/rfc/rfc4724.html#section-2): why the End-of-RIB marker is recommended on every session
- [RFC 9135 §5.5](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.5): the egress leaf lowers the TTL
- [RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1): what the TTL protects against
