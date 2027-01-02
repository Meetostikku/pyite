# Route reflection, loop prevention, and out-of-band forwarding

## Introduction

**BGP and iBGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs
between separately run networks, each an Autonomous System (AS); `bgp-ebgp-fundamentals-fsm-session`
tells its story. Internal BGP (iBGP) carries the routes learned at the borders to every router
inside the AS, and it never passes a route from one internal peer to another. `loopback-nexthop`
tells why iBGP exists and where that rule came from.

**The problem: the full mesh.** Because nothing is relayed, every iBGP router needs a session to
every other one. For *n* routers that is n(n-1)/2 sessions, so each new router means a new session
on every existing one. Request for Comments (RFC) 1966 put it bluntly: with finite bandwidth and
router processing, this "clearly does not scale" (§1).

**Where it came from.** Tony Bates and Ravi Chandra of Cisco described **route reflection** in
RFC 1966 (June 1996), as an experimental alternative to the full mesh. It lets one router, the route
reflector, pass iBGP-learned routes on to chosen peers, and adds two optional attributes to prevent
loops. Its design criteria, the authors write, came from operating "a very large and topology-rich
network with many external connections". One criterion was an easy transition: no change of
topology or AS, unlike another proposal, AS confederations (RFC 4456 §1, §3). RFC 2796
(April 2000) made it a standards-track protocol, and RFC 4456 (April 2006) is today's version.

**Where it's used today.** Provider VPNs lean on it: for BGP/Multiprotocol Label Switching (MPLS)
Internet Protocol (IP) Virtual Private Networks (VPNs), RFC 4364 says route reflectors are better
for scaling than a complete iBGP mesh among the provider edge routers (§4.3.3).

**Where this lab fits.** This is the last of three labs in the iBGP and route reflection series.
`next-hop-self` made the routes usable on `rr1` and ran into the no-relay rule. Here you make `rr1` a
route reflector, read the loop-prevention attributes it adds, and check that customer traffic
still flows around it, not through it.

## Before you start

- `bgp-ibgp-route-reflection-next-hop-self`: `next-hop-self` and the iBGP split-horizon rule.

You should also know that Border Gateway Protocol (BGP) picks one best path per prefix and advertises only that one, and that a router finds the way to a next hop in its Interior Gateway Protocol (IGP).

## Scenario

`rr1` now holds valid, best Internal Border Gateway Protocol (iBGP) routes for `ce1` (`172.16.1.1/32`) and `ce3` (`172.16.3.1/32`). Their next hops are reachable Provider Edge (PE) loopbacks. Yet iBGP split horizon, the rule against passing a route from one iBGP peer to another, stops `rr1` from passing them to `pe2` or `pe3`. In this lab you turn `rr1` into a Route Reflector (RR) inside Autonomous System (AS) 65000, whose core runs Intermediate System to Intermediate System (IS-IS). You inspect its loop-prevention attributes, and verify that customer traffic bypasses `rr1` completely.

| Node | Role / AS | Loopback | IS-IS link metrics |
|---|---|---|---|
| `rr1` | Route reflector, AS 65000 | `10.255.0.10/32` | `eth1–eth3` metric `100` → `pe1`, `pe2`, `pe3` |
| `pe1`, `pe2`, `pe3` | PEs, AS 65000 | `10.255.0.1/32`, `.2/32`, `.3/32` | `pe1–pe2` and `pe2–pe3` metric `10` |
| `ce1`, `ce3` | Customers, AS 65101 / 65103 | `172.16.1.1/32`, `.3.1/32` | External Border Gateway Protocol (eBGP) to `pe1`, `pe3` |

## Concepts for this lab

In the previous lab (`bgp-ibgp-route-reflection-next-hop-self`), `next-hop-self` made `ce1`'s and `ce3`'s prefixes valid on `rr1`. Yet iBGP split horizon stopped `rr1` from passing them to `pe2` or `pe3`.

### Route reflection: one router allowed to relay

The plain idea: choose one router, and allow it to break split horizon for a chosen set of peers. **Route reflection** (Request for Comments (RFC) 4456) does exactly that. A designated route reflector selectively relaxes split horizon for its **clients**. That removes the `n(n-1)/2` full-mesh requirement. With `100` routers, `4,950` sessions shrink to `99`, or just under `200` with two redundant RRs. The clients themselves need zero extra configuration.

RFC 4456 §5 divides an RR's iBGP neighbors into **clients** and **non-clients**. Three rules decide who hears what (§6 gives the client and non-client rules; the eBGP rule is ordinary BGP behavior, RFC 4271 §9.2):

- A route from an eBGP peer goes to everyone.
- A route from a **client** is reflected to all other clients, all non-clients, and all eBGP peers.
- A route from a **non-client** is reflected only to clients and eBGP peers. It never goes from one non-client to another, so RRs and non-clients still form a small full mesh at the top.

**Why only the reflector is configured.** That was a design goal. Routers that don't support reflection had to be able to stay in the AS without losing any routes, so nothing about the scheme could depend on them.

The cost lands on you: BGP gives a client no way to tell the reflector that it is one, so the simplest method is to list the clients by hand ([RFC 4456 §11](https://www.rfc-editor.org/rfc/rfc4456.html#section-11)). Forget one, and nothing looks broken at first. Its session comes up as plain iBGP, and it still hears the clients' routes. What it never gets from that reflector is a route that came from another non-client.

### Loop prevention: two new attributes

Relaxing split horizon brings back a loop risk. RFC 4456 §8 says loops can form through misconfiguration, so it has the reflector add two path attributes, `ORIGINATOR_ID` and `CLUSTER_LIST`. Both are **optional and non-transitive**: they belong to this AS only. The next section shows what each one records and which loop it catches.

### The control plane and the data plane part ways

`rr1` is **out of band**: it exchanges routes with everyone, but customer packets don't cross it. It reflects routes, but it preserves `NEXT_HOP` (RFC 4456 §10). That separates the **control plane**, which router learns which route, from the **data plane**, where packets actually go. `pe3` resolves `pe1`'s `10.255.0.1` through IS-IS along `pe3–pe2–pe1`, at cost `10 + 10 + 10 = 30`. The path via `rr1` would cost `100 + 100 + 10 = 210`.

AS `65000` forwards plain Internet Protocol (IP) packets, without Multiprotocol Label Switching (MPLS) tunnels. So the transit router `pe2` must still be an RR client: its Forwarding Information Base (FIB) must know `172.16.1.1/32`. For the full reflection matrix and best-path tie-breakers, see `bgp-reading-ibgp-and-best-path`.

## Route reflection and out-of-band forwarding

**Route reflection** (RFC 4456) replaces an `n(n-1)/2` full mesh with a hub-and-spoke control plane. One router, `rr1`, marks its neighbors `pe1`, `pe2` and `pe3` as **clients**. Think of a central office noticeboard: each PE posts its routes once, and the board relays them to every other client. **Clients need zero extra config.** And `rr1` **never changes `NEXT_HOP`** when reflecting (RFC 4456 §10), so traffic still flows directly between edge routers.

| Route learned from | Reflected / advertised to (RFC 4456 §6) |
|---|---|
| **eBGP peer** | All clients, all non-clients, all eBGP peers |
| **RR client** | All **other** clients, all non-clients, all eBGP peers |
| **Non-client iBGP peer** | All **clients** and all eBGP peers (**never** another non-client) |

Breaking split horizon brings back a loop risk. RFC 4456 §8 detects loops inside the AS with two optional, non-transitive attributes. Reflectors add them during reflection, and as non-transitive attributes they do not cross eBGP borders:

- **`ORIGINATOR_ID` (attribute type `9`):** the 32-bit router ID of the router that injected the route into the AS (`10.255.0.1` for `pe1`). The **first** RR to reflect the route creates it; later RRs leave it untouched. If `pe1` ever receives an update carrying its own router ID here, it discards it.
- **`CLUSTER_LIST` (attribute type `10`):** every RR prepends its 4-byte `CLUSTER_ID` as the route passes through. `rr1`'s is `10.255.0.10`; by default it's the RR's router ID. If an RR sees its own `CLUSTER_ID` already in the list, it discards the update.

Step through what `rr1` adds when it reflects, and what each attribute would catch:

```show
title: Reflecting with ORIGINATOR_ID and CLUSTER_LIST
text: Simulated. rr1 reflects pe1's route once Task 1 makes the PEs clients.
tables:
  "172.16.1.1/32 as received":
    columns: [router, NEXT_HOP, ORIGINATOR_ID, CLUSTER_LIST]
    rows:
      - [rr1, "10.255.0.1", "-", "-"]
simulate:
  - caption: Client pe1 sends its customer route to rr1 with NEXT_HOP 10.255.0.1.
    send: [{from: pe1, to: rr1, label: "UPDATE NH .1", color: "#1c7ed6"}]
  - caption: rr1 reflects it to the other clients. It stamps ORIGINATOR_ID 10.255.0.1 (pe1, where the route entered the AS), puts its CLUSTER_ID 10.255.0.10 in the CLUSTER_LIST, and leaves NEXT_HOP alone.
    send:
      - {from: rr1, to: pe2, label: "ORIG .1 CL .10 NH .1", color: "#2b8a3e"}
      - {from: rr1, to: pe3, label: "ORIG .1 CL .10 NH .1", color: "#2b8a3e"}
    tables: {"172.16.1.1/32 as received": {set: [[pe2, "10.255.0.1", "10.255.0.1", "10.255.0.10"], [pe3, "10.255.0.1", "10.255.0.1", "10.255.0.10"]]}}
  - caption: pe3 passes the route to ce3 over eBGP. Both attributes are non-transitive and belong to AS 65000 only, so pe3 strips them; ce3 sees AS_PATH 65000 65101.
    send: [{from: pe3, to: ce3, label: "AS_PATH 65000 65101", color: "#2b8a3e"}]
    tables: {"172.16.1.1/32 as received": {set: [[ce3, "172.31.3.0", "-", "-"]]}}
```

Keeping `rr1` out of the data path relies on two things: the preserved `NEXT_HOP`, and Interior Gateway Protocol (IGP) metric engineering. IS-IS gives the `pe1–pe2–pe3` links metric `10` and the `rr1` links metric `100`. So `pe1` reaches `10.255.0.3` at cost `30` via `pe2`, rather than `210` via `rr1`. And `pe2` must still be an RR client, because AS 65000 runs pure hop-by-hop IP forwarding, with no MPLS tunnels yet.

```show
title: Two paths to pe3's loopback, and why packets skip rr1
text: Simulated. IS-IS costs on this lab's links decide the data path; BGP only supplies the next hop.
tables:
  "pe1: IS-IS paths to 10.255.0.3":
    columns: [via, cost, chosen]
    rows:
      - ["pe2", "10 + 10 + 10 = 30", "yes"]
      - ["rr1", "100 + 100 + 10 = 210", "no"]
start:
  ports:
    pe1:eth2: {text: metric 10, tone: ok}
    pe2:eth3: {text: metric 10, tone: ok}
    pe1:eth1: {text: metric 100, tone: muted}
    pe3:eth1: {text: metric 100, tone: muted}
simulate:
  - caption: rr1 reflected 172.16.3.1/32 with NEXT_HOP 10.255.0.3, pe3's loopback. pe1 looks that up in IS-IS, where the path through pe2 costs 30 and the one through rr1 costs 210.
  - caption: So a packet from ce1 for 172.16.3.1 crosses pe1, pe2 and pe3. rr1 handled the routes but never touches the packet.
    send: [{path: [ce1, pe1, pe2, pe3, ce3], label: "ICMP dst 172.16.3.1", color: "#e8590c"}]
```

```mermaid
flowchart TD
  RR["rr1 (control plane only)<br/>IS-IS links metric 100"]
  PE1["pe1"] -.->|iBGP| RR
  PE2["pe2"] -.->|iBGP| RR
  PE3["pe3"] -.->|iBGP| RR
  CE1["ce1"] --> PE1
  PE1 -->|"data (metric 10)"| PE2
  PE2 -->|"data (metric 10)"| PE3
  PE3 --> CE3["ce3"]
```

**Predict:** The rules table says a client's route is reflected to all **other** clients. Will `rr1` also send `pe3`'s own route, `172.16.3.1/32`, back to `pe3`? If it does, which attribute lets `pe3` recognize it, and what will `pe3` do with it?

**Task 1.** On `rr1`, set `bgp cluster-id 10.255.0.10` and designate the `CLIENTS` peer-group as `route-reflector-client`:

```on:rr1
configure terminal
router bgp 65000
 bgp cluster-id 10.255.0.10
 address-family ipv4 unicast
  neighbor CLIENTS route-reflector-client
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp cluster-id 10.255.0.10
     address-family ipv4 unicast
      neighbor CLIENTS route-reflector-client
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-int-features-0.html
junos:
  cmd: |
    # every neighbor in a group with cluster is a client
    set protocols bgp group rr-clients type internal
    set protocols bgp group rr-clients local-address 10.255.0.10
    set protocols bgp group rr-clients cluster 10.255.0.10
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-rr.html
sros:
  cmd: /configure router "Base" bgp group "rr-clients" cluster cluster-id 10.255.0.10
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1159-bgp-orr-non-hier-md-cli.html
```

Inspect the reflected route on `pe3` and `ce3`:

```on:pe3
show bgp ipv4 unicast 172.16.1.1/32
show ip route 172.16.1.1/32
```

```on:ce3
show bgp ipv4 unicast 172.16.1.1/32
```

On `pe3`, `172.16.1.1/32` arrives with `Next Hop 10.255.0.1 (metric 30)`, `Originator: 10.255.0.1`, and `Cluster list: 10.255.0.10`. `pe3` advertises it to `ce3` (`172.31.3.1`):

```text
BGP routing table entry for 172.16.1.1/32, version 3
Paths: (1 available, best #1, table default)
  Advertised to peers:
  172.31.3.1
  65101
    10.255.0.1 (metric 30) from 10.255.0.10 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Originator: 10.255.0.1, Cluster list: 10.255.0.10
```

Read `pe3`'s entry line by line:

| Line | What it tells you |
|---|---|
| `Advertised to peers: 172.31.3.1` | `pe3` passed the route to `ce3` |
| `10.255.0.1 (metric 30)` | `rr1` preserved `pe1`'s `NEXT_HOP`, and `pe3` reaches it via `pe2` at IS-IS cost `30` (`10 + 10 + 10`), not `210` via `rr1` |
| `from 10.255.0.10 (10.255.0.1)` | `rr1` sent the update on behalf of the originator, `pe1` |
| `Originator: 10.255.0.1, Cluster list: 10.255.0.10` | RFC 4456's loop-prevention tags |

#### The reflected `UPDATE` on the wire

To see the attributes as bytes, keep this card active and reset `pe3`'s session to `rr1` (`clear bgp 10.255.0.10` on `pe3`). The session comes back within a few seconds and `rr1` sends its routes again.

```show
title: BGP between rr1 and pe3
text: Live. Keep this card active, then run clear bgp 10.255.0.10 on pe3. Expect OPEN, KEEPALIVE, then rr1's UPDATE messages and End-of-RIB.
live: {link: "pe3:eth1", filter: "tcp port 179", label: "iBGP rr1–pe3", color: "#2b8a3e"}
```

This is the `UPDATE` we captured from `rr1` to `pe3` (`tcpdump -vv`, one value line per attribute kept):

```text
Update Message (2), length: 81
  Origin (1), length: 1, Flags [T]: IGP
  AS Path (2), length: 6, Flags [TE]: 65101
  Next Hop (3), length: 4, Flags [T]: 10.255.0.1
  Multi Exit Discriminator (4), length: 4, Flags [O]: 0
  Local Preference (5), length: 4, Flags [T]: 100
  Originator ID (9), length: 4, Flags [O]: 10.255.0.1
  Cluster List (10), length: 4, Flags [O]: 10.255.0.10
  Updated routes:
    172.16.1.1/32
    172.16.101.0/24
```

The 81 bytes add up:

| Bytes | Part of the message |
|---|---|
| 19 | the BGP header |
| 2 | withdrawn-routes length (zero) |
| 2 | path-attribute length (`0x0031`, 49) |
| 49 | the attributes |
| 9 | the prefixes: `172.16.1.1/32` takes 1 + 4 bytes, `172.16.101.0/24` takes 1 + 3 |

Each attribute starts with a flags byte, a type byte and a length. `AS_PATH` here has the Extended Length flag (`E`), so its length takes 2 bytes. The two reflection attributes are the last 14 bytes before the prefixes:

```figure
type: header
title: ORIGINATOR_ID and CLUSTER_LIST as captured (hex 80 09 04 0a ff 00 01 80 0a 04 0a ff 00 0a)
fields:
  - {name: Flags, bits: 8, value: "0x80", about: "Optional, non-transitive: only the Optional bit is set"}
  - {name: Type, bits: 8, value: 9, about: "ORIGINATOR_ID"}
  - {name: Length, bits: 8, value: 4, about: "One router ID"}
  - {name: Originator, bits: 32, value: 10.255.0.1, highlight: true, about: "pe1's router ID, where the route entered AS 65000"}
  - {name: Flags, bits: 8, value: "0x80", about: "Optional, non-transitive"}
  - {name: Type, bits: 8, value: 10, about: "CLUSTER_LIST"}
  - {name: Length, bits: 8, value: 4, about: "4 bytes per cluster ID; one reflector so far"}
  - {name: Cluster ID, bits: 32, value: 10.255.0.10, highlight: true, about: "rr1's bgp cluster-id from Task 1"}
```

`rr1` sends the Multi-Exit Discriminator (`MED`) and `LOCAL_PREF` exactly as `pe1` sent them, and `NEXT_HOP` is still `10.255.0.1`.

**The loop check, live.** In the same capture, `rr1` also sent `pe3`'s own routes back to `pe3`: `172.16.3.1/32` with `NEXT_HOP 10.255.0.3`, `Originator ID 10.255.0.3` and `Cluster List 10.255.0.10`. In FRRouting (FRR), update groups (sets of peers that get the same updates) send a reflected route to every client, including the one it came from. `pe3` sees its own router ID as the `ORIGINATOR_ID` and ignores the route, as RFC 4456 §8 says it should.

`show bgp ipv4 unicast 172.16.3.1/32` on `pe3` still lists one path, from `ce3`. And `show bgp summary` counts 2 prefixes received from `rr1`: `ce1`'s two.

**Across the eBGP border.** We also reset `pe3`'s session to `ce3` and captured what `pe3` sent:

```text
Update Message (2), length: 57
  Origin (1), length: 1, Flags [T]: IGP
  AS Path (2), length: 10, Flags [TE]: 65000 65101
  Next Hop (3), length: 4, Flags [T]: 172.31.3.0
    172.16.1.1/32
    172.16.101.0/24
```

Only three attributes cross. `ORIGINATOR_ID`, `CLUSTER_LIST`, `LOCAL_PREF` and `MED` are all gone. `AS_PATH` has `65000` in front, and `NEXT_HOP` is `pe3`'s own address on the link. RFC 4271 §5.1.5 forbids sending `LOCAL_PREF` to an external peer.

Step through the two captures side by side with what changed:

```show
title: "The two reflection tags, on the wire and gone at the border"
text: rr1's reflected UPDATE to pe3, then pe3's UPDATE to ce3, as tcpdump decoded them.
simplifies: One value line per attribute, as in this README; the TCP and BGP headers are cut.
scene: {type: terminal, host: "captures on rr1–pe3 and pe3–ce3", prompt: "$", from: "bgp-ibgp-route-reflection-route-reflection, tcpdump -vv after Task 1 (this README)"}
simulate:
  - caption: "rr1 reflects pe1's routes to pe3. The next hop is still pe1's loopback, 10.255.0.1: a reflector doesn't change it."
    run:
      cmd: tcpdump -vv tcp port 179
      out: |
        Update Message (2), length: 81
          Origin (1), length: 1, Flags [T]: IGP
          AS Path (2), length: 6, Flags [TE]: 65101
          Next Hop (3), length: 4, Flags [T]: 10.255.0.1
          Multi Exit Discriminator (4), length: 4, Flags [O]: 0
          Local Preference (5), length: 4, Flags [T]: 100
      hl: {"Next Hop (3), length: 4, Flags [T]: 10.255.0.1": ok}
  - caption: "The last two attributes are new. Originator ID names the router where the route entered the AS (pe1, 10.255.0.1); Cluster List names the reflector that passed it on (rr1's cluster ID, 10.255.0.10). Flags [O]: optional and not passed on outside the AS."
    run:
      cmd: ""
      out: |
          Originator ID (9), length: 4, Flags [O]: 10.255.0.1
          Cluster List (10), length: 4, Flags [O]: 10.255.0.10
          Updated routes:
            172.16.1.1/32
            172.16.101.0/24
      hl: {"Originator ID (9), length: 4, Flags [O]: 10.255.0.1": warn, "Cluster List (10), length: 4, Flags [O]: 10.255.0.10": warn}
  - caption: "pe3 passes the same two routes to ce3 over eBGP. Only three attributes cross: the AS path gets 65000 in front, the next hop becomes pe3's own address on the link, and both reflection tags are gone."
    run:
      cmd: tcpdump -vv tcp port 179
      out: |
        Update Message (2), length: 57
          Origin (1), length: 1, Flags [T]: IGP
          AS Path (2), length: 10, Flags [TE]: 65000 65101
          Next Hop (3), length: 4, Flags [T]: 172.31.3.0
            172.16.1.1/32
            172.16.101.0/24
      hl: {"65000 65101": ok, "172.31.3.0": ok}
```

Now run **Traceroute ce1 → ce3 (loopback)** and **Steady ping ce1 → ce3 (60 s)** in **Tests**, and watch **Flows**. Internet Control Message Protocol (ICMP) packets cross `ce1 → pe1 → pe2 → pe3 → ce3` (`172.31.1.0` → `10.1.12.1` → `10.1.23.1` → `172.16.3.1`) and never touch `rr1`.

Step through the reflection of `172.16.1.1/32`, from `pe1` all the way to `ce3`:

```show
title: Route reflection across AS65000 (preserving NEXT_HOP)
text: After Task 1, rr1 reflects pe1's route to pe2 and pe3 with ORIGINATOR_ID 10.255.0.1, CLUSTER_LIST 10.255.0.10, and NEXT_HOP still 10.255.0.1.
simulate:
  - caption: pe1 sends ce1's route to rr1 over iBGP, with next-hop-self setting NEXT_HOP to its loopback 10.255.0.1.
    send:
      - {from: pe1, to: rr1, label: "UPDATE 172.16.1.1/32 NH=.1", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 172.16.1.1/32, AS_PATH: "65101", NEXT_HOP: 10.255.0.1}, tag: [NLRI, NEXT_HOP]}
  - caption: pe1 is a route-reflector client, so split horizon no longer applies. rr1 reflects the route to its other clients, adding ORIGINATOR_ID (pe1's router-id) and its cluster-id to CLUSTER_LIST, and leaves NEXT_HOP alone.
    send:
      - {from: rr1, to: pe2, label: "Reflect NH=.1 ORIG=.1 CL=.10", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.1.1/32, NEXT_HOP: 10.255.0.1, ORIGINATOR_ID: 10.255.0.1, CLUSTER_LIST: 10.255.0.10}, new: [ORIGINATOR_ID, CLUSTER_LIST], tag: [ORIGINATOR_ID, CLUSTER_LIST]}
      - {from: rr1, to: pe3, label: "Reflect NH=.1 ORIG=.1 CL=.10", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.1.1/32, NEXT_HOP: 10.255.0.1, ORIGINATOR_ID: 10.255.0.1, CLUSTER_LIST: 10.255.0.10}, new: [ORIGINATOR_ID, CLUSTER_LIST], tag: [ORIGINATOR_ID, CLUSTER_LIST]}
  - caption: pe3 passes the route to ce3 over eBGP. It prepends its own AS 65000, sets NEXT_HOP to its own address on the link, and drops ORIGINATOR_ID and CLUSTER_LIST, which never leave the AS.
    send:
      - {from: pe3, to: ce3, label: "eBGP UPDATE (AS 65000 65101)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.1.1/32, AS_PATH: 65000 65101, NEXT_HOP: 172.31.3.0}, tag: [AS_PATH]}
  - caption: Packets don't follow the routes. pe3 resolves NEXT_HOP 10.255.0.1 through IS-IS via pe2 (cost 30, against 210 via rr1), so ce3's traffic for 172.16.1.1 crosses pe3, pe2 and pe1, and rr1 never sees it.
    send:
      - {path: [ce3, pe3, pe2, pe1, ce1], label: "ICMP dst 172.16.1.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 172.16.3.1, Destination IP: 172.16.1.1}}
```

### What happened

Marking `CLIENTS` as `route-reflector-client` lifted split horizon on `rr1`. So `rr1` reflected customer routes to all other clients, while preserving `NEXT_HOP` (`10.255.0.1` and `10.255.0.3`). `pe3` stripped `ORIGINATOR_ID` and `CLUSTER_LIST` at the eBGP border, so `ce3` never sees them. And the recursive IS-IS lookup steered customer packets over `pe1–pe2–pe3`: the control plane and the data plane took different paths.

<details class="deeper"><summary>Going deeper: RFC 4456 attribute codes, tie-breakers, and vendor syntax</summary>

RFC 4456 obsoletes RFC 2796 and RFC 1966. `ORIGINATOR_ID` (attribute type `9`) and `CLUSTER_LIST` (attribute type `10`) are optional, non-transitive attributes. RFC 4456 §9 also adds two steps near the end of BGP best-path selection (`bgp-best-path-decision-localpref`). `ORIGINATOR_ID` replaces the BGP router ID for reflected paths, and a shorter `CLUSTER_LIST` wins if still tied.

**Vendor syntax:** FRR configures `bgp cluster-id <id>` and `neighbor <peer> route-reflector-client` under `address-family ipv4 unicast`, for Internet Protocol version 4 (IPv4) routes. Nokia SR Linux uses `route-reflector { cluster-id <id>; client true; }` under the BGP group or neighbor.

</details>

<details class="deeper"><summary>Going deeper: what rr1 does with each update, step by step</summary>

When an `UPDATE` arrives at `rr1`, it runs through this sequence (RFC 4456 §6–§8):

1. **Loop checks on receipt.** If `CLUSTER_LIST` already contains `rr1`'s own cluster ID
   (`10.255.0.10`), the route has been through this cluster before: discard it. Every router, client
   or not, also discards a route whose `ORIGINATOR_ID` equals its own router ID.
2. **Best path, as usual.** `rr1` runs the normal decision process over every path it holds for the
   prefix. Only the winner is a candidate for reflection; a reflector never relays a path it didn't
   choose.
3. **Decide who gets it.** The client/non-client table above, applied to the peer the winning path
   came from.
4. **Stamp the attributes.** If the path has no `ORIGINATOR_ID` yet, `rr1` adds one set to the
   router ID of the iBGP peer it learned the path from (`pe1`, `10.255.0.1`). It then prepends its
   cluster ID to `CLUSTER_LIST`, creating the list if needed.
5. **Leave the rest alone.** `NEXT_HOP`, `AS_PATH`, `LOCAL_PREF` and `MED` go out exactly as
   received.

The client side needs nothing special, because a client receiving a reflected route sees ordinary
iBGP. That allows an easy, gradual migration from a full mesh, one cluster at a time (RFC 4456 §6).

**When clients are already meshed.** If a group of clients has iBGP sessions among themselves, the
reflector's copies are redundant. FRR lets you turn client-to-client reflection off (`no bgp
client-to-client reflection`) while still reflecting between clients and non-clients.

</details>

<details class="deeper"><summary>Going deeper: the price of reflection, path hiding</summary>

Because `rr1` reflects only its own best path, clients see the network through `rr1`'s eyes. In
this lab each customer prefix has one exit, so nothing is lost. Picture `ce1` dual-homed to both
`pe1` and `pe2` with the same attributes:

- `rr1` holds both paths and picks one, here by IGP cost from `rr1` itself: both PEs are
  `100 + 10` away, so the tie falls through to the router-ID step and `pe1` wins.
- `pe3` hears only the `pe1` path. Yet `pe2` is the nearer exit for `pe3` (IS-IS cost 20, against 30
  to `pe1`); `pe3` can't know, because it was never told about it. Hot-potato routing, leaving by the nearest exit, is decided at
  the reflector.
- If `pe1` fails, `pe3` has no backup in its table. It waits for `rr1` to notice, recompute, and
  reflect the `pe2` path.

Two standard answers are Advertisement of Multiple Paths (ADD-PATH, RFC 7911, several paths per prefix, `bgp-convergence-add-path`)
and Optimal Route Reflection (RFC 9107, choosing per client location).

**Where to put the reflector.** RFC 4456 §11 accepts that reflection may not pick the same routes as a
full mesh, and offers a layout that avoids most of the difference: follow the physical network. Each
Point of Presence (POP), a site where the network's routers sit together, gets its own reflectors
serving the clients in that POP, and IGP metrics inside a POP are kept better than those between
POPs.

The reflector then sees roughly the same distances as its clients. This lab does the opposite:
the reflector sits off to the side at metric 100 from everyone. RFC 9107 describes the industry
making the same move, from reflectors in the forwarding path to reflectors outside it
([§1](https://www.rfc-editor.org/rfc/rfc9107.html#section-1)). It frees the reflector from carrying traffic, and it makes the
choice of exit less likely to suit the client.

**Hierarchies.** A reflector can itself be a client of a higher-level reflector. Each level adds
its cluster ID, and the best-path tie-break "shortest `CLUSTER_LIST`" prefers the copy that went
through fewer reflectors.

</details>

```quiz
question: "On `pe3`, `172.16.1.1/32` shows `10.255.0.1 (metric 30) from 10.255.0.10`. What does each address tell you?"
choices:
  - text: "`10.255.0.1` is the NEXT_HOP `rr1` preserved from `pe1`; `10.255.0.10` is `rr1`, which sent the update"
    correct: true
    why: "A reflector never changes NEXT_HOP, so `pe3` forwards toward `pe1` (cost 30 via `pe2`) while learning the route from `rr1`."
  - text: "`10.255.0.1` is where `rr1` forwards the traffic; `10.255.0.10` is the next hop"
    why: "The next hop is the first address. If `rr1` were the next hop, packets would pass through it, which this design avoids."
  - text: "Both are BGP router IDs, used only for tie-breaking"
    why: "The first is a forwarding address that `pe3` resolves through IS-IS; that's why it has a metric."
```

```quiz
question: "Does `ce3` see `ORIGINATOR_ID` or `CLUSTER_LIST` on `172.16.1.1/32`?"
choices:
  - text: "Yes, so it can detect loops too"
    why: "Both attributes are non-transitive: they mean something only inside AS 65000. Between ASes, AS_PATH does the loop detection."
  - text: "No: `pe3` strips them at the eBGP border"
    correct: true
    why: "They describe reflection inside AS 65000 (RFC 4456 §8: the originator \"in the local AS\"). The captured UPDATE from `pe3` to `ce3` carries only ORIGIN, AS_PATH `65000 65101` and NEXT_HOP."
  - text: "Only `CLUSTER_LIST`, because it's a list of AS-wide IDs"
    why: "Neither crosses an eBGP border; `CLUSTER_LIST` holds cluster IDs, which mean nothing outside AS 65000."
```

```quiz
question: "Why must `pe2` also be a route-reflector client, even though no customer hangs off it?"
choices:
  - text: "It's the IS-IS path between `pe1` and `pe3`, and with plain IP forwarding every router on the path needs the customer routes"
    correct: true
    why: "`pe2` looks up each packet's destination itself. Without the BGP routes it would have no entry for `172.16.3.1` and drop the packet."
  - text: "A reflector needs at least three clients"
    why: "There's no minimum; a reflector can have a single client."
  - text: "So that `rr1` can use `pe2` as a backup reflector"
    why: "A client is not a reflector. Redundancy would need a second router configured as a reflector."
```

## Summary

- A route reflector may pass routes from one iBGP peer to another. Each other router then needs a session only to the reflector, not to every router.
- A client's route goes to all other clients, all non-clients and all eBGP peers. A non-client's route goes only to clients and eBGP peers.
- Only the reflector is configured. A client runs plain iBGP and doesn't know that it is a client.
- The reflector adds ORIGINATOR_ID and CLUSTER_LIST. A router drops a route that names itself as the originator, and a reflector drops one that already lists its own cluster.
- Both attributes stay inside the AS. In the capture, the update from pe3 to ce3 carried neither.
- The reflector leaves NEXT_HOP alone, so packets follow the IGP. You turned rr1 into a reflector, and traffic from ce1 to ce3 crossed pe1, pe2 and pe3 but never rr1.
- A reflector passes on only its own best path, so its clients may miss a nearer exit or a backup.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route reflector (RR) | An iBGP router allowed to relay routes between its iBGP peers | Route reflection: one router allowed to relay |
| Client | An iBGP neighbor the reflector is configured to reflect for | Route reflection: one router allowed to relay |
| Non-client | Any other iBGP neighbor of the reflector; non-clients still need a full mesh among themselves | Route reflection: one router allowed to relay |
| ORIGINATOR_ID | The router ID of the router that brought the route into the AS | Route reflection and out-of-band forwarding |
| CLUSTER_LIST | The list of cluster IDs of the reflectors the route has passed | Route reflection and out-of-band forwarding |
| Cluster ID | A reflector's own mark in CLUSTER_LIST; its router ID by default | Route reflection and out-of-band forwarding |
| Control plane | The exchange of routes between routers | The control plane and the data plane part ways |
| Data plane | The path packets actually take | The control plane and the data plane part ways |
| Path hiding | Clients never hear of the paths the reflector didn't choose | Going deeper: the price of reflection, path hiding |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ibgp-route-reflection-route-reflection
```

## Security lens

- A route reflector is a high-value central point. Compromising `rr1` lets an attacker inject or blackhole routes across the entire AS from one box.
- Misconfiguring `CLUSTER_ID` or reflecting routes without loop checks can form route re-distribution loops (RFC 4456 §8).
- Notice it: inspect `Originator` and `Cluster list` with `show bgp ipv4 unicast 172.16.1.1/32` on clients and monitor BGP update rates on `rr1`.
- Stop it: harden `rr1` management access, isolate it out-of-band with high IGP metrics (or no transit forwarding), and deploy redundant RRs with distinct `CLUSTER_ID`s.

## Further consideration

1. Production backbones deploy at least two RRs (`rr1`, `rr2`). Should they share the same `CLUSTER_ID` or use distinct `CLUSTER_ID`s (their own Router IDs)? Compare memory usage against blackholing risk during a single-link partition.
2. In this pure-IP lab, `pe2` had to learn the full BGP table just to transit packets. How do MPLS Label Distribution Protocol (LDP) (`mpls-ldp`), Segment Routing over MPLS (SR-MPLS) (`srmpls-segment-routing`), or Segment Routing over IPv6 (SRv6) (`srv6-locators-sids`) enable a **BGP-free core**?

## Reference

- [RFC 4456 §5, §6, §8–§10](https://www.rfc-editor.org/rfc/rfc4456.html#section-6): route reflection rules, gradual migration, `ORIGINATOR_ID`, `CLUSTER_LIST`, and `NEXT_HOP` preservation (main text and Going deeper); §3 design criteria and §11 manual client configuration, POP-based placement (Concepts, Going deeper)
- T. Bates and R. Chandra, ["BGP Route Reflection: An alternative to full mesh IBGP"](https://www.rfc-editor.org/rfc/rfc1966.html), RFC 1966, June 1996, §1: the n(n-1)/2 full mesh doesn't scale with finite bandwidth and router CPU (Introduction)
- [RFC 2796](https://www.rfc-editor.org/rfc/rfc2796.html), April 2000, and [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html), April 2006, §1 and §3: route reflection on the standards track; design criteria from a very large network, easy transition unlike confederations (RFC 3065) (Introduction)
- [RFC 4364 §4.3.3](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.3): route reflectors instead of a complete iBGP mesh among VPN provider edge routers (Introduction)
- [FRR source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `bgp client-to-client reflection` (Going deeper)
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html) and [RFC 9107](https://www.rfc-editor.org/rfc/rfc9107.html): ADD-PATH and Optimal Route Reflection; RFC 9107 §1, reflectors moving out of the forwarding path (Going deeper)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `route-reflector-client` and `bgp cluster-id`
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): SR Linux `route-reflector`
- [RFC 4271 §5.1.5, §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5): LOCAL_PREF is not sent to external peers; routes learned from eBGP go to all peers
- Live output from this lab (Dec 2026): `rr1`'s `UPDATE` to `pe3` with hex, the reflected-back `172.16.3.1/32`, `pe3`'s `UPDATE` to `ce3`, and the `ce1`→`ce3` traceroute
