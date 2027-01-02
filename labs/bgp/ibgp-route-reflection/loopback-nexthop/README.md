# Loopback iBGP sessions and the NEXT_HOP preservation rule

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between
separately run networks, each an Autonomous System (AS). Routers in different ASes open sessions
and exchange routes, each route carrying the list of ASes it has crossed. The External BGP (eBGP) fundamentals
series, starting with `bgp-ebgp-fundamentals-fsm-session`, tells that story; this module moves
inside one AS.

**The problem: one AS, many borders.** A real network meets the outside world at many routers.
Each border router learns routes from its own neighbors, yet every router inside needs to know
about all of them, so that the whole AS forwards each packet to a sensible exit. **Internal BGP
(iBGP)** is BGP run between routers of the same AS to carry those external routes across it. The
first BGP already had it: Request for Comments (RFC) 1105 (June 1989) called these internal links, used to keep routing
information consistent within an AS that has several border gateways (§3.2).

**Why not the IGP?** Inside the AS, an Interior Gateway Protocol (IGP), here Intermediate System to Intermediate System (IS-IS), already carries the internal links and addresses.
Why not put the external prefixes into IS-IS? A link-state IGP, such as IS-IS or Open Shortest Path First (OSPF), floods every change to every router. Each router then reruns its Shortest Path First (SPF) calculation. Hundreds of thousands of Internet routes, each able to flap, would put heavy load on the routers' Central Processing Units (CPUs); that is the usual operational argument, not a rule in the standards. An IGP also can't carry BGP's policy attributes, such as `AS_PATH`, `LOCAL_PREF` or communities. A small IGP plus iBGP for the external prefixes solves both problems.

**The rule that shapes every iBGP network.** That first BGP also set a limit. A route learned over
an internal link isn't passed on over another internal link, because all BGP routers inside one AS
were expected to be connected to each other directly (RFC 1105 §5). Today's RFC 4271 keeps the rule (§9.2). So every router must peer with every other, a **full mesh**. For
*n* routers that is n(n-1)/2 sessions, and RFC 1966 (June 1996) said plainly that this doesn't
scale. Its answer, **route reflection**, is now RFC 4456 (§1), and it is where this module ends.

**Where it's used today.** iBGP also carries Virtual Private Network (VPN) routes: in a BGP/Multiprotocol Label Switching (MPLS)
Internet Protocol (IP) VPN, provider edge routers in one AS pass customers' routes to each other over iBGP (RFC 4364
§4.3.2).

**Where this lab fits.** This is the first of three labs in the iBGP and route reflection series.
You bring up iBGP sessions between loopback addresses, then see why a route that arrives is not yet
a route that can be used: BGP keeps the external next hop. `next-hop-self` fixes that, and then
hits the full-mesh rule; `route-reflection` answers it.

## Before you start

- `bgp-ebgp-fundamentals-import-rfc8212`: Border Gateway Protocol (BGP) sessions, Routing Information Bases (RIBs, the tables BGP keeps its routes in), and External BGP (eBGP) policies.
- `isis-fundamentals-wide-metrics-steering`: Intermediate System to Intermediate System (IS-IS) Level 2 reachability and metrics.

You should also know that a BGP route carries path attributes, such as the list of networks it has crossed, and that a routing table lookup uses the longest matching prefix.

## Scenario

You operate the transit backbone **Autonomous System (AS) 65000**. It runs FRRouting (FRR) 10.4 on three Provider Edge (PE) routers (`pe1`, `pe2`, `pe3`) and one dedicated Route Reflector (RR), `rr1`. (A reflector relays internal routes between routers. In this lab it doesn't do that yet; it is an ordinary internal peer.) The Customer Edge (CE) routers `ce1` (AS 65101) and `ce3` (AS 65103) already peer with the PEs over eBGP. Inside AS 65000, IS-IS Level 2 is converged: metric `10` on `pe1–pe2–pe3`, metric `100` to `rr1`.

There is no Internal BGP (iBGP), the BGP sessions between routers of one AS, yet. Your job is to bring up iBGP sessions between loopbacks, to `rr1`, and watch what happens to the eBGP `NEXT_HOP` addresses.

| Node | Role / AS | Loopback | Interfaces |
|---|---|---|---|
| `rr1` | Route reflector, AS 65000 | `10.255.0.10/32` | `eth1` `10.1.1.1/31` → `pe1`, `eth2` `10.1.2.1/31` → `pe2`, `eth3` `10.1.3.1/31` → `pe3` |
| `pe1` | West PE, AS 65000 | `10.255.0.1/32` | `eth1` `10.1.1.0/31` → `rr1`, `eth2` `10.1.12.0/31` → `pe2`, `eth3` `172.31.1.0/31` → `ce1` |
| `pe2` | Transit PE, AS 65000 | `10.255.0.2/32` | `eth1` `10.1.2.0/31` → `rr1`, `eth2` `10.1.12.1/31` → `pe1`, `eth3` `10.1.23.0/31` → `pe3` |
| `pe3` | East PE, AS 65000 | `10.255.0.3/32` | `eth1` `10.1.3.0/31` → `rr1`, `eth2` `10.1.23.1/31` → `pe2`, `eth3` `172.31.3.0/31` → `ce3` |
| `ce1`, `ce3` | Customers, AS 65101 / 65103 | `172.16.1.1/32`, `.3.1/32` | `eth1` `172.31.1.1/31` → `pe1`, `172.31.3.1/31` → `pe3` |

## Concepts for this lab

### Two layers of routing

Inside one AS, routing is split into two layers. The bottom layer is the Interior Gateway Protocol (IGP), here IS-IS. It knows only the inside of the network: the links and each router's `/32` **loopback**. It reacts fast when a link changes. The top layer is iBGP. It runs between those loopbacks and carries the outside world's prefixes, customer and Internet routes, across the AS.

### iBGP sessions run between loopbacks

Both kinds of BGP session run over Transmission Control Protocol (TCP) port `179`. An eBGP session normally crosses one physical link, so FRR sends its packets with an Internet Protocol (IP) Time to Live (TTL) of `1`. iBGP peers are often several hops apart, so FRR uses a TTL of `255` for iBGP by default (FRR source, bgpd.c). Request for Comments (RFC) 4271 doesn't set a TTL.

iBGP peers use their `/32` loopbacks as the session addresses. If a physical link fails, IS-IS reroutes the loopback packets over another path, and the TCP session stays up. The first card in the next section shows this on the lab's routers.

Each end must set `update-source lo` (on SR Linux, `transport local-address <lo-ip>`). Without it, `pe1` uses its outgoing interface address, `10.1.1.0`, as the TCP source when it connects to `10.255.0.10`. `rr1` expects `10.255.0.1`, so it refuses the connection: it comes from an address that isn't a configured neighbor.

One more difference from eBGP: RFC 8212 makes an eBGP session deny all routes until you configure a policy. iBGP doesn't enforce that default-deny, so iBGP peers exchange routes as soon as the session is up, with no policy.

### The surprise: the next hop doesn't change

Every BGP route carries a `NEXT_HOP`: the address to send the traffic to. The plain idea of this lab is that `pe1` doesn't change that address when it passes a customer route on to `rr1`. So `rr1` must find a route to an address it may never have heard of. Two RFC 4271 rules are at work:

- **Keep the next hop (RFC 4271 §5.1.3).** `pe1` learns `172.16.1.1/32` from `ce1` over eBGP, with `NEXT_HOP` `172.31.1.1`, the address of the external peer. When `pe1` advertises it to its iBGP peer `rr1`, it leaves `NEXT_HOP` at `172.31.1.1`. Two other things happen at the same time. The update stays inside AS `65000`, so `pe1` doesn't prepend `65000` to `AS_PATH`; it stays `[65101]`. And `pe1` attaches `LOCAL_PREF`, an iBGP-only attribute, with the default value `100`.
- **The next hop must be reachable (RFC 4271 §9.1.2.1).** In Phase 2 of the decision process, where BGP picks one path per prefix, a route competes for best path only if the receiving router has a route to its `NEXT_HOP`. If IS-IS doesn't carry `172.31.1.0/31`, `rr1` can't reach `172.31.1.1`. It marks the route **inaccessible** (`invalid`) and leaves it out of best-path selection.

```mermaid
sequenceDiagram
  participant ce1 as ce1 (AS 65101)
  participant pe1 as pe1 (AS 65000)
  participant rr1 as rr1 (AS 65000)
  ce1->>pe1: eBGP UPDATE 172.16.1.1/32<br/>AS=[65101] NH=172.31.1.1
  pe1->>rr1: iBGP UPDATE 172.16.1.1/32<br/>AS=[65101] LP=100 NH=172.31.1.1
  Note over rr1: Lookup 172.31.1.1 in IS-IS -> MISS<br/>Mark path inaccessible (no best path)
```

### Why RFC 4271 keeps the next hop

Picture an Internet Exchange Point (IXP): a shared Local Area Network (LAN) where an internal router and an external peer sit on the same subnet. If the internal router keeps the external peer's `NEXT_HOP`, it forwards packets **directly** to that peer, in one hop. It skips an extra detour through the border router that advertised the route.

On a point-to-point customer link like `pe1–ce1`, the rule doesn't help. No other router in AS `65000` sits on `172.31.1.0/31`, so internal peers can't resolve the next hop. There are two fixes: carry the `/31` in IS-IS as a passive interface (advertised, but with no IS-IS neighbor on it), or configure `next-hop-self`. The next lab does the second.

A router can also name somebody else's router as the next hop, and so point its external peer straight at a third router on the same shared network. RFC 4271 §5.1.3 calls that a *third-party* next hop, and says a router must also let you switch it off, because on some shared networks not every pair of members can reach each other. That is the same kind of failure you're about to see on the reflector: the address is correct, but the router that receives it has no way to get there.

### BGP names the target, IS-IS finds the wire

Even when a `NEXT_HOP` *is* reachable, BGP only provides a **recursive** target: a loopback or a peering address. The router then asks IS-IS for the real outgoing physical interface and the directly connected neighbor's address. It installs that resolved next hop in the Forwarding Information Base (FIB).

### One FRR detail

On FRR, Zebra Next-Hop Tracking (NHT) would normally resolve an unknown next hop through the container's default route (`0.0.0.0/0` on `eth0`). The starting configs include `no ip nht resolve-via-default`, so the lab behaves like a real backbone. For the complete iBGP and route-reflection model, see `bgp-reading-ibgp-and-best-path`.

## Loopback peering and `NEXT_HOP` preservation

Inside an AS, routers are often several hops apart, with redundant links between them. Suppose two iBGP routers peered over a physical interface address. One link flap would tear down their TCP session, even while another path stayed up.

So iBGP speakers peer between `/32` **loopbacks**, which the IGP (IS-IS here) keeps reachable. It's like calling a mobile number instead of one desk phone: if one line fails, the call routes around it. You must still set `update-source lo`. Without it, the router uses its physical interface's IP address as the TCP source, and the peer refuses the session.

Here is why the loopback helps, on this lab's routers. `pe1` normally reaches `rr1` on its direct link, and IS-IS also knows a longer way round through `pe2`:

```show
title: A loopback session rides out a link failure
text: Simulated. What would happen to the pe1–rr1 session if the direct link failed after Task 1.
start:
  ports: {pe1:eth1: {text: "iBGP lo→lo", tone: ok}}
simulate:
  - caption: pe1's KEEPALIVEs have source address 10.255.0.1 and destination 10.255.0.10, both loopbacks. IS-IS sends them on the direct pe1–rr1 link.
    send: [{from: pe1, to: rr1, label: "KEEPALIVE .1 → .10", color: "#1c7ed6"}]
  - caption: The pe1–rr1 link fails. Neither loopback lived on that link, so both addresses still exist.
    links: {pe1:eth1: down}
    ports: {pe1:eth1: null}
  - caption: IS-IS reconverges through pe2 before the BGP hold time runs out, and the next KEEPALIVE takes the new path. The TCP session, and every route it carries, stays up.
    send: [{path: [pe1, pe2, rr1], label: "KEEPALIVE .1 → .10", color: "#1c7ed6"}]
    ports: {pe1:eth2: {text: "iBGP still up", tone: ok}}
  - caption: Had the session been between interface addresses 10.1.1.0 and 10.1.1.1, those addresses would have gone with the link, and the session with them.
    links: {pe1:eth1: up}
```

Once the session is up, RFC 4271 §5.1.3 often surprises newcomers. When `pe1` passes an eBGP route (`172.16.1.1/32` from `ce1`) into iBGP, it **preserves `NEXT_HOP`** as `172.31.1.1`, `ce1`'s interface.

```mermaid
flowchart LR
  CE1["ce1<br/>172.31.1.1"] -->|"eBGP: NH=172.31.1.1"| PE1["pe1"]
  PE1 -->|"iBGP: NH stays 172.31.1.1"| RR1["rr1<br/>172.31.1.1 unknown<br/>in IS-IS → invalid"]
```

It's like a delivery slip saying "drop at Joe's loading dock". That's obvious to `pe1`, next door to Joe. It's useless to `rr1` across town, because `172.31.1.0/31` isn't in AS 65000's IS-IS table. `rr1` marks the route **inaccessible** and leaves it out of best-path selection (RFC 4271 §9.1.2.1).

First confirm the starting state on `pe1`. IS-IS reaches `pe3` via `pe2` (`10.1.12.1`), and `pe1` holds `ce1`'s prefixes:

```on:pe1
show ip route isis
show bgp ipv4 unicast
```

Step through what Task 1 will build: three loopback sessions to `rr1`, then the first UPDATE messages, with a `NEXT_HOP` that `rr1` can't reach:

```show
title: Loopback iBGP session setup and eBGP UPDATE to rr1
text: Simulated. pe1, pe2 and pe3 bring up loopback iBGP sessions to rr1, then pe1 sends 172.16.1.1/32 with NEXT_HOP 172.31.1.1.
live: {link: "pe1:eth1", filter: "tcp port 179", match: "OPEN|UPDATE|KEEPALIVE", label: "iBGP", color: "#1c7ed6"}
simulate:
  - caption: Each PE opens its session with source address on its own loopback (update-source lo) and destination address 10.255.0.10, rr1's loopback. IS-IS knows every loopback, so the OPENs reach rr1. All four routers are in AS 65000, so these are iBGP sessions.
    send:
      - {from: pe1, to: rr1, label: "iBGP OPEN (lo .1 → .10)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: 10.255.0.1, Destination IP: 10.255.0.10, My AS: "65000"}}
      - {from: pe2, to: rr1, label: "iBGP OPEN (lo .2 → .10)", color: "#1c7ed6", at: 0.2, pdu: {proto: BGP OPEN, Source IP: 10.255.0.2, Destination IP: 10.255.0.10, My AS: "65000"}}
      - {from: pe3, to: rr1, label: "iBGP OPEN (lo .3 → .10)", color: "#1c7ed6", at: 0.4, pdu: {proto: BGP OPEN, Source IP: 10.255.0.3, Destination IP: 10.255.0.10, My AS: "65000"}}
  - caption: pe1 passes ce1's route into iBGP. Request for Comments (RFC) 4271 says an iBGP speaker keeps NEXT_HOP as it is, so the UPDATE still names ce1's interface address 172.31.1.1.
    send:
      - {from: pe1, to: rr1, label: "UPDATE 172.16.1.1/32 NH=172.31.1.1", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 172.16.1.1/32, AS_PATH: "65101", NEXT_HOP: 172.31.1.1}, tag: [NLRI, NEXT_HOP]}
  - caption: pe3 does the same with ce3's route, NEXT_HOP 172.31.3.1.
    send:
      - {from: pe3, to: rr1, label: "UPDATE 172.16.3.1/32 NH=172.31.3.1", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 172.16.3.1/32, AS_PATH: "65103", NEXT_HOP: 172.31.3.1}, tag: [NLRI, NEXT_HOP]}
  - caption: rr1 looks each NEXT_HOP up in its routing table. The 172.31 links between PEs and CEs aren't in IS-IS, so both routes are marked inaccessible and can't be chosen as best.
    ports:
      rr1:eth1: {text: NH unreachable, tone: bad}
      rr1:eth3: {text: NH unreachable, tone: bad}
```

**Predict:** The card shows the route arriving at `rr1` with a next hop it can't use. Will `rr1`'s session summary still show all three sessions as `Established`? And which line of `show bgp ipv4 unicast 172.16.1.1/32` will mark the route as unusable?

**Task 1.** Configure loopback-sourced iBGP sessions (AS 65000, `update-source lo`) between `rr1` and all three PEs (`pe1`, `pe2`, `pe3`). Do **not** add `next-hop-self` or `route-reflector-client` yet. On `rr1`, a peer-group (one set of settings shared by several neighbors) called `CLIENTS` holds the three PEs:

```on:rr1
configure terminal
router bgp 65000
 neighbor CLIENTS peer-group
 neighbor CLIENTS remote-as 65000
 neighbor CLIENTS update-source lo
 neighbor 10.255.0.1 peer-group CLIENTS
 neighbor 10.255.0.2 peer-group CLIENTS
 neighbor 10.255.0.3 peer-group CLIENTS
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     neighbor 10.255.0.1 remote-as 65000
     neighbor 10.255.0.1 update-source Loopback0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
junos:
  cmd: |
    set protocols bgp group ibgp type internal
    set protocols bgp group ibgp local-address 10.255.0.10
    set protocols bgp group ibgp neighbor 10.255.0.1
    set protocols bgp group ibgp neighbor 10.255.0.2
    set protocols bgp group ibgp neighbor 10.255.0.3
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-rr.html
sros:
  cmd: |
    /configure router "Base" bgp group "ibgp" peer-as 65000
    /configure router "Base" bgp neighbor "10.255.0.1" group "ibgp"
    /configure router "Base" bgp neighbor "10.255.0.1" local-address 10.255.0.10
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```

Configure the matching `RR` peer-group on `pe1`, `pe2`, and `pe3`:

```on:pe1
configure terminal
router bgp 65000
 neighbor RR peer-group
 neighbor RR remote-as 65000
 neighbor RR update-source lo
 neighbor 10.255.0.10 peer-group RR
exit
end
```

```on:pe2
configure terminal
router bgp 65000
 neighbor RR peer-group
 neighbor RR remote-as 65000
 neighbor RR update-source lo
 neighbor 10.255.0.10 peer-group RR
exit
end
```

```on:pe3
configure terminal
router bgp 65000
 neighbor RR peer-group
 neighbor RR remote-as 65000
 neighbor RR update-source lo
 neighbor 10.255.0.10 peer-group RR
exit
end
```

Inspect the iBGP sessions and `172.16.1.1/32` on `rr1`:

```on:rr1
show bgp ipv4 unicast summary
show bgp ipv4 unicast 172.16.1.1/32
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 172.16.1.1/32
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 172.16.1.1/32 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-detail.html
```

All three sessions reach `Established`, yet `172.16.1.1/32` has **no best path**:

```text
BGP routing table entry for 172.16.1.1/32, version 1
Paths: (1 available, no best path)
  Not advertised to any peer
  65101
    172.31.1.1 (inaccessible, import-check enabled) from 10.255.0.1 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, invalid, internal
```

Read that FRR entry line by line:

| Line | What it tells you |
|---|---|
| `version 1` | the RIB generation counter |
| `Paths: (1 available, no best path)` | one path arrived, and zero candidates passed Phase 2 |
| `65101` | the `AS_PATH` |
| `172.31.1.1 (inaccessible, import-check enabled)` | the preserved eBGP `NEXT_HOP` failed the IGP lookup |
| `from 10.255.0.1 (10.255.0.1)` | the sending iBGP peer's IP address and router ID |
| `localpref 100, invalid, internal` | the route arrived over iBGP with the default `LOCAL_PREF` (`100`), but was disqualified as `invalid` |

Don't be misled by `import-check enabled`. It only reports that the instance's `bgp network import-check` setting is on. FRR prints it beside every inaccessible next hop; it isn't the cause.

### What happened

`pe1` advertised `172.16.1.1/32` to `rr1` without any explicit policy, because the RFC 8212 default-deny applies only to eBGP, never to iBGP. Per RFC 4271 §5.1.3, `pe1` left `NEXT_HOP` set to `172.31.1.1`.

When `rr1` looked up `172.31.1.1` in IS-IS (RFC 4271 §9.1.2.1), the lookup failed. So `rr1` flagged the path `invalid` and `inaccessible`. The route sits in `Adj-RIB-In`, the table of routes as received, waiting for `172.31.1.1` to become reachable, or for `pe1` to rewrite the next hop.

The address `rr1` couldn't reach travels as a 7-byte path attribute in `pe1`'s `UPDATE`:

```figure
type: header
title: The NEXT_HOP attribute pe1 sends to rr1 for 172.16.1.1/32, unchanged from ce1's
note: "Path attribute layout from RFC 4271 §4.3; NEXT_HOP from §5.1.3."
fields:
  - {name: Attribute Flags, short: Flags, bits: 8, value: "0x40", about: "well-known (Optional 0), Transitive 1, Partial 0, Extended Length 0"}
  - {name: Attribute Type Code, short: Type, bits: 8, value: "3 (NEXT_HOP)"}
  - {name: Attribute Length, short: Length, bits: 8, value: 4}
  - {name: Next hop address, bits: 32, value: 172.31.1.1, highlight: true, about: "ce1's interface: pe1 didn't touch it"}
```

`NEXT_HOP` is **well-known mandatory**. Every speaker must recognize it, and every `UPDATE` that carries Internet Protocol version 4 (IPv4) routes in its Network Layer Reachability Information (NLRI) field must include it (RFC 4271 §5).

Rule 1 of RFC 4271 §5.1.3 is the one at work here. Towards an internal peer, a route that isn't locally originated SHOULD keep its `NEXT_HOP` "unless it has been explicitly configured" otherwise. That explicit configuration is `next-hop-self`, in the next lab.

```show
title: Why rr1 has no best path for 172.16.1.1/32
text: Simulated, in the order this lab produced it.
tables:
  "rr1: 172.16.1.1/32":
    columns: [NEXT_HOP, IS-IS route, status]
    rows: []
simulate:
  - caption: ce1 announces 172.16.1.1/32 over eBGP. eBGP sets NEXT_HOP to ce1's own address, 172.31.1.1.
    send: [{from: ce1, to: pe1, label: "UPDATE NH 172.31.1.1", color: "#2b8a3e"}]
  - caption: pe1 passes it to rr1 over iBGP. No policy is needed on iBGP, and NEXT_HOP stays 172.31.1.1.
    send: [{from: pe1, to: rr1, label: "UPDATE NH 172.31.1.1", color: "#2b8a3e"}]
  - caption: rr1 looks up 172.31.1.1 in its routing table. IS-IS doesn't carry the ce1–pe1 link, so there's no route, and the path is marked inaccessible before best-path starts.
    ports: {rr1:eth1: {text: "NH inaccessible", tone: bad}}
    tables: {"rr1: 172.16.1.1/32": {set: [["172.31.1.1", "no", "invalid, no best path"]]}}
  - caption: With no best path, rr1 has nothing to advertise. pe2 and pe3 never hear of 172.16.1.1/32.
    send: [{from: rr1, to: pe3, label: "172.16.1.1/32", color: "#c92a2a", drop: "no best path"}]
```

The same diagnosis in the router's own words:

```show
title: "rr1's own words: one path, no best path"
text: FRR's entry for 172.16.1.1/32 on rr1, read from the top.
simplifies: The entry as printed in this lab; nothing is cut.
scene: {type: terminal, host: "rr1 (FRR 10.4)", prompt: "rr1#", from: "bgp-ibgp-route-reflection-loopback-nexthop, after Task 1 (this README)"}
simulate:
  - caption: "One path arrived, and it can't be used: no best path. With no best path there is nothing to pass on, so the route is not advertised to any peer."
    run:
      cmd: show bgp ipv4 unicast 172.16.1.1/32
      out: |
        BGP routing table entry for 172.16.1.1/32, version 1
        Paths: (1 available, no best path)
          Not advertised to any peer
      hl: {"(1 available, no best path)": bad, "Not advertised to any peer": warn}
  - caption: "The AS path is 65101, ce1's AS. The reason is on the next-hop line. pe1 kept ce1's address, 172.31.1.1, as the next hop, and rr1 has no route to it: inaccessible. import-check enabled is only a setting, not the cause."
    run:
      cmd: ""
      out: |
          65101
            172.31.1.1 (inaccessible, import-check enabled) from 10.255.0.1 (10.255.0.1)
      hl: {"172.31.1.1 (inaccessible": bad}
  - caption: "So the path is marked invalid before best-path selection even starts. It came over iBGP (internal), with the default local preference, 100."
    run:
      cmd: ""
      out: |
              Origin IGP, metric 0, localpref 100, invalid, internal
      hl: {"invalid": bad, "internal": info}
```

<details class="deeper"><summary>Going deeper: FRR Next-Hop Tracking and vendor syntax</summary>

**FRR `no ip nht resolve-via-default`:** FRR 10.4 with `frr defaults traditional` enables Zebra NHT resolution through a default route (`ip nht resolve-via-default`). Because containers receive a Docker management default route (`0.0.0.0/0 via eth0`), FRR would falsely resolve `172.31.1.1` out `eth0` unless `no ip nht resolve-via-default` is configured (included in the starting configs). SR Linux avoids this by isolating management into a separate `mgmt` network-instance.

**Loopback source syntax:** SR Linux uses `transport local-address <lo-ip>` instead of FRR's `update-source lo`.

</details>

<details class="deeper"><summary>Going deeper: how FRR tracks and resolves BGP next hops</summary>

FRR splits the work between two daemons. `bgpd` runs BGP; `zebra` owns the routing table and talks
to the Linux kernel. `bgpd` doesn't look next hops up itself:

1. **Register.** For every distinct `NEXT_HOP` it has received (`172.31.1.1`, later `10.255.0.1`),
   `bgpd` asks `zebra` to *track* it. Hundreds of thousands of prefixes usually share a handful of
   next hops, so this is a short list.
2. **Resolve.** `zebra` finds the longest-prefix match for that address among routes from other
   protocols (IS-IS, connected, static) and replies with the result: reachable or not, the IGP
   metric, and the real outgoing interfaces.
3. **Notify.** Whenever that answer changes (an IS-IS route appears, disappears, or its metric
   moves) `zebra` tells `bgpd`, which re-evaluates every path using that next hop at once: valid or
   `inaccessible`, and with which IGP cost for best-path step 7.

`show bgp nexthop` on FRR lists the tracked next hops with their state and resolving interface.

**Resolving through a default route.** By the RFC, any route that covers the next hop will do, a
default route included. That is dangerous in a backbone: a default route would make *every* next
hop look reachable, including ones that died, so traffic would be sent towards a dead exit. FRR
therefore lets you forbid it (`no ip nht resolve-via-default`, used in this lab's starting configs
because containers have a management default route).

**Never resolve a next hop through BGP itself.** If the only route to `10.255.0.1` were a BGP route
whose own next hop was `10.255.0.1`, resolution would chase its tail. That **recursive routing
loop** can happen when a loopback is advertised into BGP and the BGP copy wins over the IGP copy
in the routing table. Keep loopbacks in the IGP only.

</details>

<details class="deeper"><summary>Going deeper: what changes, and what doesn't, when a route crosses iBGP</summary>

When `pe1` passes `ce1`'s route to `rr1`, RFC 4271 fixes what happens to each attribute:

| Attribute | On iBGP | Why |
|---|---|---|
| `AS_PATH` | unchanged, `65101` | the route hasn't left AS 65000 |
| `NEXT_HOP` | unchanged, `172.31.1.1` | lets routers on a shared segment forward straight to the external router |
| `LOCAL_PREF` | added (FRR default `100`) | iBGP is where the AS-wide preference travels; eBGP never carries it |
| Multi-Exit Discriminator (MED) | passed on if received from `ce1` | so every router in the AS can compare the neighbor's request |
| `ORIGIN` | unchanged | it records how the route first entered BGP |

**Source address and TTL.** iBGP packets are sent with a normal TTL (FRR uses 255), since
the peer is several hops away; eBGP needs `ebgp-multihop` to do the same. `update-source lo` chooses
the source address of the TCP connection this router *opens*. A connection is accepted only if its
source matches a configured neighbor, so with `update-source` on one side only, only the connections
that side opens can succeed: the session comes up only when that side dials, and the other side's
attempts are refused. Configure it on both ends so either direction works.

**Third-party next hops came later.** Naming somebody else's router as the next hop wasn't always allowed. BGP version 2 (1990) required the next hop to belong to the same AS as the router advertising it. BGP version 3 dropped that restriction in 1991 ([RFC 1267, Appendix 2](https://www.rfc-editor.org/rfc/rfc1267.html)), so a router could point its external peer straight at a third router on the same shared network.

</details>

```quiz
question: "On `rr1`, `172.16.1.1/32` shows `172.31.1.1 (inaccessible)` and `no best path`. What exactly is missing?"
choices:
  - text: "An import policy on `rr1` for iBGP routes"
    why: "RFC 8212's default-deny applies only to eBGP. The route did arrive in `rr1`'s table; it's the next hop that fails."
  - text: "A route to `172.31.1.1` in `rr1`'s routing table"
    correct: true
    why: "`pe1` kept ce1's NEXT_HOP, and IS-IS doesn't carry the ce1–pe1 link, so `rr1` can't resolve it and the path is invalid."
  - text: "An eBGP session between `rr1` and `ce1`"
    why: "`rr1` never needs to talk to `ce1`. It needs a reachable NEXT_HOP, which `next-hop-self` on `pe1` provides in the next lab."
```

```quiz
question: "Why must each router set `update-source lo` for its loopback iBGP session?"
choices:
  - text: "Otherwise the TCP packets carry the egress interface's address, which doesn't match the neighbor address the peer expects"
    correct: true
    why: "`rr1` is configured with neighbor `10.255.0.1`. A connection whose source is `10.1.1.0` looks like a stranger, and `rr1` refuses it."
  - text: "Otherwise IS-IS won't carry the loopback"
    why: "IS-IS advertises the loopback regardless. update-source only chooses the source address of the BGP session's packets."
  - text: "Loopbacks are the only interfaces that can run TCP"
    why: "Any interface address can source TCP. The loopback is chosen because it doesn't depend on any one link."
```

```quiz
question: "If the `pe1–rr1` link failed, what would happen to their loopback iBGP session?"
choices:
  - text: "It would drop at once and only return when the link is repaired"
    why: "That's what happens to a session between interface addresses. Loopbacks don't belong to the failed link."
  - text: "It would stay up: IS-IS would reroute the session's packets through `pe2`"
    correct: true
    why: "As long as IS-IS moves the route to the loopback before the BGP hold time runs out, the session never notices."
  - text: "It would move to `pe2`'s session instead"
    why: "Sessions don't move between peers. The same TCP connection between `10.255.0.1` and `10.255.0.10` just takes a different path."
```

## Summary

- Inside an AS, the IGP carries loopbacks and internal links, and iBGP carries customer and Internet routes on top of it.
- iBGP sessions run between loopbacks. When a link fails, IS-IS reroutes the session's packets, and the TCP connection stays up.
- Both ends must use the loopback as the session's source address. A connection from any other address doesn't match a configured neighbor and is refused.
- iBGP has no default-deny. Routes flow as soon as the session is up, without a policy.
- A border router keeps the external next hop when it passes a route into iBGP. Every router that receives the route needs its own way to reach that address.
- You brought up three iBGP sessions to rr1. All reached Established, yet rr1 had no best path for ce1's prefix, because 172.31.1.1 was not in IS-IS.
- A session that is up and a route that is usable are two separate things. The next-hop line of the route's detail shows which one failed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| iBGP | BGP between routers of the same AS | Concepts for this lab |
| Loopback | A router's own address that belongs to no single link; the endpoint of an iBGP session | iBGP sessions run between loopbacks |
| update-source | The local address a router uses to open its BGP session | iBGP sessions run between loopbacks |
| NEXT_HOP | The attribute that names the address to send the traffic to | The surprise: the next hop doesn't change |
| Third-party next hop | A next hop that is another router on the same shared network | Why RFC 4271 keeps the next hop |
| Next-hop resolution | Finding the route to the next hop in the IGP to get the real interface and neighbor | BGP names the target, IS-IS finds the wire |
| Inaccessible | FRR's mark for a path whose next hop has no route; it can't be best | Loopback peering and NEXT_HOP preservation |
| Next-Hop Tracking | The FRR service that watches next hops and tells BGP when one changes | One FRR detail (Going deeper: how FRR tracks and resolves BGP next hops) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ibgp-route-reflection-loopback-nexthop
```

## Security lens

- iBGP sessions run across several internal hops. An attacker who compromises a transit link, or injects a rogue route into the IGP, can intercept or reset loopback-to-loopback TCP port 179 sessions.
- Without authentication on iBGP, a rogue router inside the AS can inject bogus internal routes with high `LOCAL_PREF` and hijack traffic across the entire backbone.
- Notice it: verify expected iBGP peers and uptime with `show bgp ipv4 unicast summary`.
- Stop it: authenticate iBGP sessions with TCP Message Digest 5 (TCP-MD5) or TCP Authentication Option (TCP-AO) and protect the IGP with IS-IS cryptographic authentication.

## Further consideration

1. Another way to make `172.31.1.1` reachable is to add `pe1`'s customer-facing link `172.31.1.0/31` as a passive IS-IS interface. Why do large Internet Service Providers (ISPs) prefer `next-hop-self` over carrying every customer peering `/31` in their IGP?
2. Why does RFC 8212 require explicit import and export policies on eBGP sessions but leave iBGP sessions open by default?

## Reference

- [RFC 1163 §5](https://www.rfc-editor.org/rfc/rfc1163.html#section-5) and [RFC 1267, Appendix 2](https://www.rfc-editor.org/rfc/rfc1267.html): the next hop limited to the advertiser's own AS in BGP-2 (June 1990), restriction dropped in BGP-3 (October 1991) (Going deeper: what changes when a route crosses iBGP)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989, §3.2 and §5: INTERNAL links keep routing information consistent in an AS with several border gateways; an update from an internal link isn't passed over another, since the AS's BGP routers form a completely connected graph (Introduction)
- [RFC 4271 §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2): routes from an internal peer aren't re-advertised to other internal peers unless the router is a route reflector (Introduction)
- T. Bates and R. Chandra, [RFC 1966](https://www.rfc-editor.org/rfc/rfc1966.html), June 1996, §1, and [RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456.html#section-1): the full mesh of n(n-1)/2 iBGP sessions doesn't scale; route reflection (Introduction)
- [RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): provider edge routers in one AS distribute VPN routes to each other over iBGP (Introduction)
- [RFC 4271 §4.3 and §5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5): attribute layout; well-known mandatory attributes in every UPDATE that contains NLRI (What happened)
- [RFC 4271 §5.1.3 & §9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.3): `NEXT_HOP` preservation across iBGP and route resolvability; third-party next hops and the option to disable them (Concepts)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `update-source`, `ip nht resolve-via-default`, and `bgp network import-check` (on by default since 7.4)
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `transport local-address`
- [FRR source, bgpd/bgp_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c): `(inaccessible, import-check enabled)` output
- [FRR source, bgpd/bgpd.c and bgpd/bgpd.h](https://github.com/FRRouting/frr/tree/stable/10.4/bgpd): iBGP TTL 255 (`MAXTTL`), `BGP_DEFAULT_LOCAL_PREF 100` (Going deeper)
- [FRR documentation: Next-Hop Tracking](https://docs.frrouting.org/en/latest/zebra.html): `ip nht resolve-via-default` and how zebra resolves next hops (Going deeper)
- [RFC 4271 §5.1.2–5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.2): attribute handling on iBGP (Going deeper)
