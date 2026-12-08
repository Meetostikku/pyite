# External eBGP and EVPN Type 5 re-origination

## Scenario

`border1` now terminates Tenant A's Internet Protocol Virtual Routing and Forwarding (`ip-vrf tenant-a`) table and holds `leaf1`'s subnet `192.168.10.0/24`, while `wan1` (Autonomous System Number (ASN) `65200`) is waiting to peer over `10.0.100.0/31`. In this lab you bring up External Border Gateway Protocol (eBGP) inside `tenant-a` on `border1`, filter both directions, and watch `border1` re-originate `203.0.113.0/24` into Ethernet Virtual Private Network (EVPN) Route Type 5 so `h1` reaches `ext1`.

| Node | VRF / ASN | External peer | Advertised prefix |
|------|-----------|---------------|-------------------|
| `border1` | `tenant-a` / `65102` | `10.0.100.1` (`wan1`) | `192.168.10.0/24` |
| `wan1` | Global / `65200` | `10.0.100.0` (`border1`) | `203.0.113.0/24` (`ext1` `.10`) |

## Concepts for this lab

In lab 1 you terminated `ip-vrf tenant-a` on `border1` (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you bring up **per-VRF external eBGP** and observe **EVPN Route Type 5 re-origination**.

### Two separate BGP instances on `border1`

`border1` runs two completely independent Border Gateway Protocol (BGP) instances in separate network instances. Inside `default`, fabric BGP maintains the `/31` eBGP underlay and the loopback Internal Border Gateway Protocol (iBGP) EVPN (`AFI 25 / SAFI 70`) sessions to `spine1` and `spine2`. Inside `network-instance tenant-a`, a second, tenant-scoped BGP instance runs plain Internet Protocol version 4 (IPv4) eBGP (`AS 65102`) over `ethernet-1/3.0` to `wan1` (`10.0.100.1`, `AS 65200`).

Keeping the external peering inside `network-instance tenant-a` ensures external prefixes never touch the underlay `default` table and lets each tenant enforce its own ASN, prefix filters, and maximum-prefix limits. Because Request for Comments (RFC) 8212 §3 enforces default-deny on eBGP sessions, `border1` requires explicit `import-wan` (matching `203.0.113.0/24`) and `export-tenant` (matching `192.168.10.0/24`) policies before a single prefix moves in either direction.

```show
title: Policies decide what crosses the VRF-lite session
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

`border1` acts as a two-way routing translator between external IPv4 eBGP and internal EVPN (RFC 9136 §4.4). In the inbound direction, `wan1` advertises `203.0.113.0/24` over IPv4 eBGP; `border1` accepts it via `import-wan` into `tenant-a`'s active route table, and `border1`'s `bgp-evpn` instance automatically **re-originates** it as an **EVPN Route Type 5** carrying Route Distinguisher `10.255.0.12:500`, Layer 3 Virtual Extensible LAN Network Identifier (L3 VNI) `50000`, Route Target `target:65500:50000`, `border1`'s Router's MAC (RMAC), and `border1`'s Virtual Extensible LAN Tunnel Endpoint (VTEP) loopback (`10.255.0.12`) as BGP next hop.

In the outbound direction, `border1` already holds `192.168.10.0/24` inside `tenant-a` from `leaf1`'s EVPN Route Type 5. Because `export-tenant` permits `192.168.10.0/24`, `border1` advertises it to `wan1` as a standard IPv4 eBGP prefix (`Next Hop 10.0.100.0`, AS path `65102 65000`) with all EVPN and VXLAN attributes stripped. Neither `leaf1` nor `wan1` needs to know the other's routing protocol or address space.

Notice why `leaf1` installs `203.0.113.0/24` with next hop `10.255.0.12` (`border1`'s VTEP loopback) instead of `10.0.100.1` (`wan1`'s link IP): the `default` underlay carries only fabric `/31` links and switch loopbacks, never external Wide Area Network (WAN) subnets. Rewriting the EVPN next hop to `10.255.0.12` lets `leaf1` resolve the route over its existing Equal-Cost Multi-Path (ECMP) underlay paths to `border1` cleanly.

```show
title: One router, two languages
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
  - caption: In the other direction, border1 turns leaf1's Type 5 for 192.168.10.0/24 into a plain eBGP route, next hop 10.0.100.0, AS path 65102 65000, EVPN attributes stripped.
    send: [{from: border1, to: wan1, label: "eBGP · 192.168.10.0/24", color: "#1c7ed6"}]
    tables: {"wan1: BGP table": {set: [[192.168.10.0/24, 10.0.100.0, "65102"]]}}
  - caption: h1 can now reach ext1, VXLAN as far as border1 and plain IPv4 after it.
    send: [{path: [h1, leaf1, spine2, border1, wan1, ext1], label: "echo · dst 203.0.113.10", color: "#e8590c"}]
```

<details class="deeper"><summary>Going deeper: the two pipelines through border1, and the guard rails on the WAN session</summary>

A route never jumps straight from one protocol to the other: it lands in the tenant's VRF table first, and a separate step copies it out. Each step has its own filter, so a prefix can be stopped at either one.

| Step | Inbound (`203.0.113.0/24`) | Outbound (`192.168.10.0/24`) |
|---|---|---|
| 1. Arrives | eBGP UPDATE from `wan1`, next hop `10.0.100.1` | EVPN Type 5 from `leaf1`, next hop `10.255.0.11` |
| 2. Accepted into the VRF by | the eBGP import policy (`import-wan`) | the VRF's import route target `65500:50000` |
| 3. Best path in the VRF | via `10.0.100.1` on the handoff link | via `10.255.0.11` over L3 VNI `50000` |
| 4. Sent out by | the VRF's EVPN export: new RD, route target, RMAC, VNI, next hop `10.255.0.12` | the eBGP export policy (`export-tenant`), next hop `10.0.100.0` |

Re-origination means `border1` builds a *new* route in step 4: the EVPN-only attributes (RD, route targets, RMAC, encapsulation community, label) are created fresh on the way in and dropped on the way out, and the next hop always becomes `border1`'s own address on the side it sends to. That is what lets each side resolve the next hop in its own table.

**RFC 8212 §3 in one sentence:** with no import policy configured, an eBGP speaker treats every received route as rejected, and with no export policy, it advertises nothing. The session itself still comes up, which is why "Established but no prefixes" is the classic symptom.

**Maximum-prefix.** A WAN peer that suddenly sends a full Internet table would be re-originated route by route into EVPN and installed on every leaf that imports the tenant's route target. A per-session maximum-prefix limit guards against that: an implementation that enforces the limit closes the session with a NOTIFICATION message, Cease subcode 1 "Maximum Number of Prefixes Reached" (RFC 4486 §3). Lab 3 shows the other half of the answer, giving compute leaves a default route instead of every prefix.

**Common mistakes and how they show up.**
- Export policy too broad: the tenant's `/32` host routes, or the default route learned from the WAN, are sent back to the WAN. Look at what `wan1` receives.
- Import policy missing or not matching: the session is up, received routes are listed but not accepted, and leaves never see a Type 5 route for them.
- Same tenant route learned from two border leaves: each re-originates it with its own RD, so leaves see two Type 5 routes and can use both if the VRF allows multipath.

</details>

### Reading the `show` output in this lab

On `wan1`, `show bgp ipv4 unicast` shows `*> 192.168.10.0/24` with `Next Hop 10.0.100.0` and `Path 65102 i`—ordinary IPv4 eBGP with no EVPN attributes exposed. On `leaf1`, `show network-instance tenant-a route-table ipv4-unicast summary` shows `203.0.113.0/24` with `Route Type: bgp-evpn` and `Next-hop (Type): 10.255.0.12/32 (indirect/vxlan)`. On `h1`, `traceroute -n -q1 -w1 203.0.113.10` shows `192.168.10.1` (`leaf1` Integrated Routing and Bridging (IRB)) → `10.0.100.1` (`wan1`) → `203.0.113.10` (`ext1`), while the spines remain invisible inside the VXLAN tunnel.

## Before you start

- `dc-border-leaf-vrf-lite-handoff`: `ip-vrf tenant-a` and L3 VNI `50000` on `border1`.
- `bgp-policy-communities-ingress-filters`: prefix lists and eBGP import/export policies.

## How a border leaf bridges IPv4 eBGP and EVPN

`border1` speaks plain IPv4 eBGP to `wan1` inside `tenant-a`, and EVPN to the rest of the fabric.

**Predict.** Once `border1` peers with `wan1` inside `tenant-a` and accepts `203.0.113.0/24`, what next hop will `leaf1` show for `203.0.113.0/24`—`wan1` (`10.0.100.1`) or `border1` (`10.255.0.12`)?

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
      - {from: border1, to: wan1, label: "eBGP UPDATE 192.168.10.0/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE (IPv4), NLRI: 192.168.10.0/24, AS_PATH: "65102 65000", Next hop: 10.0.100.0}, tag: [NLRI, AS_PATH]}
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

### What happened

`border1` bridged two routing worlds cleanly: `wan1` received `192.168.10.0/24` as ordinary IPv4 eBGP (AS path `65102 65000` in `wan1`'s table), while `leaf1` received `203.0.113.0/24` as an EVPN Route Type 5 pointing at `border1`'s VTEP (`10.255.0.12`, L3 VNI `50000`). Compute leaf `leaf1` never needs to know `wan1`'s IP address or ASN.

<details class="deeper"><summary>Going deeper: SR Linux vs FRRouting Type 5 re-origination</summary>

On SR Linux, active eBGP routes inside an `ip-vrf` are automatically re-originated into EVPN Route Type 5 when `bgp-evpn` is enabled on that `ip-vrf`, while explicit `import-policy` and `export-policy` are mandatory (RFC 8212 §3). On FRRouting, re-origination requires `advertise ipv4 unicast` under `address-family l2vpn evpn` inside `router bgp <as> vrf <name>`.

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
    why: "RFC 8212 default deny blocks every route on an eBGP session until an import policy accepts it."
  - text: "It is accepted, since tenant-a is a separate VRF"
    why: "Being in a VRF doesn't exempt the session from RFC 8212's default deny."
  - text: "It is accepted but not re-originated into EVPN"
    why: "It never gets as far as tenant-a's route table, so there's nothing to re-originate."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-external-ebgp-type-5
```

## Security lens

- Without a strict `import-wan` prefix filter and maximum-prefix limit, a misconfigured or compromised Wide Area Network (WAN) peer could flood thousands of external prefixes—or a more-specific route matching `192.168.10.0/24`—straight into every compute leaf's EVPN table.
- Notice it: `show network-instance tenant-a protocols bgp neighbor` on `border1` shows unexpected `received-routes` from `10.0.100.1`.
- Stop it: filter inbound WAN routes with explicit prefix-sets (`import-wan`), enforce `max-prefix` limits, and reject internal tenant prefixes on inbound external sessions.

## Further consideration

1. Suppose two data centers both use private ASN `65102` on their border leaves and connect over a WAN (`AS 65200`). Why will `border1` drop routes from the remote data center's border leaf, and how do `as-override` or `allow-own-as` solve it?
2. Why does `leaf1` see `border1`'s loopback (`10.255.0.12`) rather than `wan1`'s link IP (`10.0.100.1`) as the next hop for `203.0.113.0/24`?

## Reference

- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 re-origination from external IPv4 eBGP
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212#section-3): Default eBGP policy requirements
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): Per-VRF eBGP peering and routing policy
- [RFC 4486 §3](https://www.rfc-editor.org/rfc/rfc4486#section-3): Subcodes for BGP Cease Notification Message
