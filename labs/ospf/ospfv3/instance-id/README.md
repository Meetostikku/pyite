# Instance IDs and broadcast segments

## Introduction

**OSPFv3 in brief.** Open Shortest Path First version 3 (OSPFv3) is OSPF redesigned for Internet
Protocol version 6 (IPv6). The first lab of this series, `ospf-ospfv3-link-local`, tells its story.

**The problem: more than one OSPF on one wire.** Sometimes several separate OSPF networks share one
segment, and each must ignore the others' packets. OSPFv3 gives this job a field of its own in every
packet header: the 8-bit **Instance ID**.

**Where it came from: the case the Instance ID was made for.** Request for Comments (RFC) 5340's example is a network access point, a place where several providers share one segment and each wants its own separate OSPF. With IPv4, they could manage it only "in a haphazard fashion", by using the header's authentication fields to tell the groups apart ([RFC 5340 §2.4](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.4)). Using the Instance ID to carry IPv4 as well came later. RFC 5838 chose this route because it needs no new mechanism, and because a separate database for each is easier to debug and operate ([RFC 5838 §1.1](https://www.rfc-editor.org/rfc/rfc5838.html#section-1.1)).

**Where this lab fits.** This is the last of three labs in the OSPFv3 series, after `link-local` and
`prefix-decoupling`. It works on the broadcast segment between `r3` and `r4`. After it, the reading
`ospf-reading-convergence-and-operations` and the `ospf-convergence-*` labs are about how fast OSPF
reacts.

## Before you start

<!-- only: srl -->
- `ospf-ospfv3-prefix-decoupling`: why Open Shortest Path First version 3 (OSPFv3) Router Link-State Advertisements
<!-- /only -->
<!-- only: frr -->
- `ospf-ospfv3-prefix-decoupling-frr`: why Open Shortest Path First version 3 (OSPFv3) Router Link-State Advertisements
<!-- /only -->
  (Router-LSAs) hold no prefixes, and how Intra-Area-Prefix-LSAs carry them instead.

## Scenario

<!-- only: srl -->
Area 1 and Area 0 exchange Internet Protocol version 6 (IPv6) prefixes between `r1`, `r2` and `r3`. But `r3` and `r4`, both running FRRouting (FRR), have **no adjacency** on their shared Area 0 broadcast segment, `2001:db8:0:3::/64`. So `h2` (`2001:db8:2::10`) is unreachable from `h1`. In this lab you find and fix an OSPFv3 **Instance ID** mismatch on `r3–r4`. Then you see how the Designated Router (DR) keeps a broadcast segment's topology apart from its prefix, and you verify end-to-end IPv6 reachability.
<!-- /only -->
<!-- only: frr -->
Area 1 and Area 0 exchange Internet Protocol version 6 (IPv6) prefixes between `r1`, `r2` and `r3`, all running FRRouting (FRR). But `r3` and `r4` have **no adjacency** on their shared Area 0 broadcast segment, `2001:db8:0:3::/64`. So `h2` (`2001:db8:2::10`) is unreachable from `h1`. In this lab you find and fix an OSPFv3 **Instance ID** mismatch on `r3–r4`. Then you see how the Designated Router (DR) keeps a broadcast segment's topology apart from its prefix, and you verify end-to-end IPv6 reachability.
<!-- /only -->

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `h1` | Host | Area 1 IPv6 client | — | `eth1` `2001:db8:1::10/64` (gw `2001:db8:1::1`) |
<!-- only: srl -->
| `r1` | SR Linux | Area 1 internal | `2001:db8:ffff::1/128` (`10.255.0.1`) | `e1-1` `2001:db8:1::1/64` → h1, `e1-2` `2001:db8:0:1::0/127` → r2 |
| `r2` | SR Linux | Area Border Router (ABR) (Area 1 ↔ Area 0) | `2001:db8:ffff::2/128` (`10.255.0.2`) | `e1-1` `2001:db8:0:1::1/127` → r1, `e1-2` `2001:db8:0:2::0/127` → r3 |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Area 1 internal | `2001:db8:ffff::1/128` (`10.255.0.1`) | `eth1` `2001:db8:1::1/64` → h1, `eth2` `2001:db8:0:1::0/127` → r2 |
| `r2` | FRR | Area Border Router (ABR) (Area 1 ↔ Area 0) | `2001:db8:ffff::2/128` (`10.255.0.2`) | `eth1` `2001:db8:0:1::1/127` → r1, `eth2` `2001:db8:0:2::0/127` → r3 |
<!-- /only -->
| `r3` | FRR | Area 0 router (DR on r3–r4) | `2001:db8:ffff::3/128` (`10.255.0.3`) | `eth1` `2001:db8:0:2::1/127` → r2 (Instance ID `0`), `eth2` `2001:db8:0:3::3/64` → r4 |
| `r4` | FRR | Area 0 router | `2001:db8:ffff::4/128` (`10.255.0.4`) | `eth1` `2001:db8:0:3::4/64` → r3 (Instance ID `10`), `eth2` `2001:db8:2::1/64` → h2 |
| `h2` | Host | Area 0 IPv6 server | — | `eth1` `2001:db8:2::10/64` (gw `2001:db8:2::1`) |

## Concepts for this lab

<!-- only: srl -->
In `ospf-ospfv3-link-local` and `ospf-ospfv3-prefix-decoupling` you saw link-local adjacencies and prefixes kept apart from topology. (For the full OSPFv3 overview, read `ospf-reading-ospfv3`.) This lab adds the 8-bit **Instance ID** header field. It also shows how a broadcast segment's **DR** splits topology and prefixes across two LSAs.
<!-- /only -->
<!-- only: frr -->
In `ospf-ospfv3-link-local-frr` and `ospf-ospfv3-prefix-decoupling-frr` you saw link-local adjacencies and prefixes kept apart from topology. (For the full OSPFv3 overview, read `ospf-reading-ospfv3`.) This lab adds the 8-bit **Instance ID** header field. It also shows how a broadcast segment's **DR** splits topology and prefixes across two LSAs.
<!-- /only -->

### The 8-bit Instance ID (RFC 5340 §2.4 & RFC 5838)

**The idea.** Sometimes you want several separate Open Shortest Path First (OSPF) topologies on one wire. OSPFv3 marks every packet with which one it belongs to: an 8-bit **Instance ID** (`0`–`255`) in every 16-byte common header (Request for Comments (RFC) 5340 §2.4).

Think of it like a Virtual Local Area Network (VLAN) tag, but for OSPF control packets. Several independent OSPF topologies can share one physical link. Each keeps its own neighbors, its own DR election and its own Link-State Database (LSDB). Where the analogy stops: the Instance ID separates only OSPF's own packets, not the traffic they route. RFC 5340's own example is several providers sharing one segment, each with its own OSPF (see Introduction).

**Why a mismatch is silent.** The Instance ID is checked with the header, together with the Area ID. That happens before anyone looks at the Hello's timers or options. So a mismatched Instance ID produces **silent drops** and no neighbor entry at all, not even `Init`.

**Which numbers mean what.** RFC 5838 §2.1 reserves Instance IDs `0`–`31` for IPv6 unicast (default `0`) and `64`–`95` for Internet Protocol version 4 (IPv4) unicast over OSPFv3. For example, one Ethernet cable can carry three instances at once, without cross-talk:

| Instance ID | Carries |
|-------------|---------|
| `0` | IPv6 unicast |
| `10` | a separate IPv6 tenant |
| `64` | IPv4 unicast |

On FRR, the Instance ID is configured per interface. So `r3` can run `instance-id 0` on `eth1` toward `r2` and `instance-id 10` on `eth2` toward `r4`, inside one `ospf6d` process.

Step through `r3`'s two interfaces with different Instance IDs, as the lab starts:

<!-- only: srl -->
```show
title: Instance ID is checked before anything else
text: r3 eth1 (Instance ID 0) faces r2; r3 eth2 (Instance ID 0) faces r4, whose eth1 uses Instance ID 10.
simplifies: One Hello each way per link; the r2–r3 adjacency is already Full.
start:
  ports:
    r3:eth1: {text: IID 0, tone: info}
    r2:e1-2: {text: IID 0, tone: info}
    r3:eth2: {text: IID 0, tone: info}
    r4:eth1: {text: IID 10, tone: warn}
simulate:
  - caption: On r2–r3 both ends use Instance ID 0, so Hellos are accepted and the adjacency stays Full.
    send:
      - {from: r2, to: r3, label: "Hello · IID 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.2, Instance ID: 0, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6"}
      - {from: r3, to: r2, label: "Hello · IID 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 0, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6", at: 0.3}
  - caption: On r3–r4, r3's Hello carries Instance ID 0 and r4's interface expects 10. r4 drops it during the header checks, before it ever looks at the Hello's timers or options.
    send: [{from: r3, to: r4, label: "Hello · IID 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 0, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6", drop: "IID 0 ≠ 10"}]
  - caption: r4's Hello with Instance ID 10 meets the same fate at r3. Neither router lists the other at all, not even in Init.
    send: [{from: r4, to: r3, label: "Hello · IID 10", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.4, Instance ID: 10, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6", drop: "IID 10 ≠ 0"}]
    ports: {r3:eth2: {text: IID 0 · no nbr, tone: bad}, r4:eth1: {text: IID 10 · no nbr, tone: bad}}
  - caption: Because FRR sets the Instance ID per interface, r3 can match r4 on eth2 while keeping Instance ID 0 towards r2 on eth1. That is the Task below.
```
<!-- /only -->
<!-- only: frr -->
```show
title: Instance ID is checked before anything else
text: r3 eth1 (Instance ID 0) faces r2; r3 eth2 (Instance ID 0) faces r4, whose eth1 uses Instance ID 10.
simplifies: One Hello each way per link; the r2–r3 adjacency is already Full.
start:
  ports:
    r3:eth1: {text: IID 0, tone: info}
    r2:eth2: {text: IID 0, tone: info}
    r3:eth2: {text: IID 0, tone: info}
    r4:eth1: {text: IID 10, tone: warn}
simulate:
  - caption: On r2–r3 both ends use Instance ID 0, so Hellos are accepted and the adjacency stays Full.
    send:
      - {from: r2, to: r3, label: "Hello · IID 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.2, Instance ID: 0, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6"}
      - {from: r3, to: r2, label: "Hello · IID 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 0, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6", at: 0.3}
  - caption: On r3–r4, r3's Hello carries Instance ID 0 and r4's interface expects 10. r4 drops it during the header checks, before it ever looks at the Hello's timers or options.
    send: [{from: r3, to: r4, label: "Hello · IID 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 0, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6", drop: "IID 0 ≠ 10"}]
  - caption: r4's Hello with Instance ID 10 meets the same fate at r3. Neither router lists the other at all, not even in Init.
    send: [{from: r4, to: r3, label: "Hello · IID 10", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.4, Instance ID: 10, Area: 0.0.0.0}, tag: [Instance ID], color: "#1c7ed6", drop: "IID 10 ≠ 0"}]
    ports: {r3:eth2: {text: IID 0 · no nbr, tone: bad}, r4:eth1: {text: IID 10 · no nbr, tone: bad}}
  - caption: Because FRR sets the Instance ID per interface, r3 can match r4 on eth2 while keeping Instance ID 0 towards r2 on eth1. That is the Task below.
```
<!-- /only -->

### How a broadcast DR represents a LAN in OSPFv3

**The idea.** On a broadcast segment, one router, the DR, speaks for the whole segment. In OSPFv3 it describes the segment twice: once as a point in the topology, once as a prefix.

**How.** Just like Router-LSAs, an OSPFv3 **Network-LSA (`0x2002`)** carries **no IPv6 prefixes**. On a broadcast link such as `r3–r4`, every attached router first advertises its own global link prefixes in its link-local **`Link-LSA` (`0x0008`)**. Once elected, the DR (`r3`) merges those prefixes. It originates **two** area-scoped LSAs, tied together by its interface ID (`LSId`, RFC 5340 §4.4.3.9):

- A **`Network-LSA` (`Net`, `0x2002`)** listing only the Router IDs of all `Full` attached routers (`10.255.0.3` and `10.255.0.4`).
- A DR **`Intra-Area-Prefix-LSA` (`INP`, `0x2009`)** with `Referenced LS Type = 0x2002` carrying the shared broadcast subnet (`2001:db8:0:3::/64`), so the subnet is advertised once for the whole LAN rather than duplicated by every router.

```mermaid
flowchart LR
  L3["r3 Link-LSA (0x0008)<br/>fe80:: + ::/64"] --> DR["DR r3 merges LAN"]
  L4["r4 Link-LSA (0x0008)<br/>fe80:: + ::/64"] --> DR
  DR --> NET["Network-LSA (0x2002)<br/>Attached: r3, r4"]
  DR --> INP["Intra-Area-Prefix (0x2009)<br/>2001:db8:0:3::/64"]
```

<details class="deeper"><summary>Going deeper: the receive checks, the OSPFv3 Network-LSA, and what happens when the DR changes</summary>

**The receive checks (RFC 5340 §4.2.2).** A router checks an incoming OSPFv3 packet in this order:

1. The IPv6 destination address (its own address, `ff02::5` or `ff02::6`) and Next Header `89`.
2. In the OSPF header, version `3` and the checksum.
3. The Area ID and Instance ID together, which must match the receiving interface (or a configured virtual link).

Only a packet that passes all of these reaches Hello processing, where the timers and options are compared. That is why an Instance ID mismatch leaves no trace in the neighbor table: the Hello is thrown away before OSPF learns anything about its sender, whereas a timer mismatch is found by Hello processing itself.

**The Network-LSA (RFC 5340 §4.4.3.3, Appendix A.4.4).** Its Link State ID is the DR's Interface ID on the LAN, so it changes if the interface is re-created. The body is 4 bytes of Options, the logical OR of the Options in every attached router's Link-LSA, then one 4-byte Router ID per `Full` router, the DR included. With two routers that is 20 + 4 + 8 = 32 bytes, the `Length: 32` you will see on FRR.

**The DR's prefix LSA (§4.4.3.9).** The DR collects the prefixes in the Link-LSAs of every router it is `Full` with, plus its own, drops any marked `NU` or `LA`, and lists each distinct prefix once in an Intra-Area-Prefix-LSA that references the Network-LSA. A prefix configured on only one router of the LAN still appears, because it arrives in that router's Link-LSA.

**When the DR changes.** The new DR originates a Network-LSA and prefix LSA under its own Router ID and Interface ID; the old DR flushes its copies by setting them to MaxAge. Until SPF runs with the new pair, the LAN's prefix can briefly disappear, one more reason to give the DR role to a stable router with a higher priority.

</details>

### Reading `show ipv6 ospf6 database` for broadcast segments

<!-- only: srl -->
In `show ipv6 ospf6 database` on `r3`, look for the rows that share one `LSId`. That `LSId` is `r3`'s interface ID on `eth2`: `0.0.9.90` in the sample below, and yours will differ. It is the `Interface ID` that `show ipv6 ospf6 interface eth2` prints, written as four bytes: `Interface ID: 9813` reads as `0.0.38.85`.
<!-- /only -->
<!-- only: frr -->
In `show ipv6 ospf6 database` on `r3`, look for the rows that share one `LSId`. That `LSId` is `r3`'s interface ID on `eth2`, such as `0.0.3.105`; it changes from run to run.
<!-- /only -->

<!-- only: srl -->
- Both `Net` rows with that `LSId` list attached Router IDs.
<!-- /only -->
<!-- only: frr -->
- The `Net` rows with that `LSId` list one attached Router ID each in `Payload`.
<!-- /only -->
- The `INP` row with the same `LSId` and `AdvRouter 10.255.0.3` lists `2001:db8:0:3::/64`.
- At the bottom, `I/F Scoped Link State Database` shows each interface's `Lnk` (`0x0008`) LSAs, kept strictly to their own wire.

In `show ipv6 ospf6 interface eth2`, confirm `Instance ID 10` and `State DR`.

## Match the Instance ID and watch the DR

Inspect both ends of the `r3–r4` broadcast link right now:

```on:r3
show ipv6 ospf6 interface eth2
```

```on:r4
show ipv6 ospf6 interface eth1
```

Compare the `Instance ID` line on both interfaces (and confirm it inside **Capture** on `r3:eth2` with the **OSPF** preset): `r3 eth2` uses **`Instance ID 0`**, while `r4 eth1` uses **`Instance ID 10`**.

Step through what those two numbers do to the Hellos on `r3`–`r4`:

```show
title: "OSPFv3 Instance ID mismatch vs broadcast DR election on r3–r4"
text: "Live mode on r3:eth2 shows the real Hellos: before Task 1, r3 sends Instance ID 0 and r4 sends 10. Simulate steps through why neither accepts the other, and what changes once they match."
live: {link: "r3:eth2", filter: "proto 89", match: "Hello|LS Update", label: "OSPFv3 r3–r4", color: "#1c7ed6"}
start:
  ports:
    r3:eth2: {text: "IID 0", tone: warn}
    r4:eth1: {text: "IID 10", tone: info}
simulate:
  - caption: "r3's Hello on eth2 carries Instance ID 0. r4's eth1 runs Instance ID 10, so r4 drops the Hello during the header checks, before it looks at timers or priority."
    send:
      - {from: r3, to: r4, label: "Hello (IID 0, pri 100)", color: "#c92a2a", drop: "IID 0 ≠ 10", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 0, Priority: 100, Neighbors: none}, tag: [Instance ID]}
  - caption: "r4's Hello with Instance ID 10 is dropped by r3 the same way. Neither router ever lists the other, so the r3–r4 segment never forms an adjacency and r4's 2001:db8:2::/64 never reaches the rest of Area 0."
    send:
      - {from: r4, to: r3, label: "Hello (IID 10, pri 50)", color: "#c92a2a", drop: "IID 10 ≠ 0", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.4, Instance ID: 10, Priority: 50, Neighbors: none}, tag: [Instance ID]}
  - caption: "After Task 1, r3's eth2 also uses Instance ID 10 (its eth1 towards r2 stays at 0). The Hellos are accepted, r4 lists 10.255.0.3, and the two routers go on to elect a DR and reach Full. The card after Task 1 shows what the DR builds."
    send:
      - {from: r3, to: r4, label: "Hello (IID 10, pri 100)", color: "#1c7ed6", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 10, Priority: 100}, new: [Instance ID], tag: [Instance ID, Priority]}
      - {from: r4, to: r3, label: "Hello (IID 10, pri 50) → Full", color: "#1c7ed6", at: 0.6, pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.4, Instance ID: 10, Priority: 50, Neighbors: 10.255.0.3}, tag: [Instance ID, Neighbors]}
    ports: {r3:eth2: {text: "IID 10", tone: ok}, r4:eth1: {text: "IID 10", tone: ok}}
```

**Predict.** Right now `r3` and `r4` each list `2001:db8:0:3::/64` in their own router Intra-Area-Prefix-LSA, as a stub link (measured below). Concepts says which two LSAs DR `r3` will originate for the segment once `r3 eth2` matches `Instance ID 10`. What happens to the `/64` in `r3`'s and `r4`'s own Intra-Area-Prefix-LSAs then?

**Task 1.** On `r3`, set `ipv6 ospf6 instance-id 10` on `eth2` to match `r4 eth1` (leaving `eth1` at the default `0`):

```on:r3
configure terminal
interface eth2
 ipv6 ospf6 instance-id 10
exit
end
```

Inspect `r3`'s neighbors and Area 0 LSDB, then test end-to-end IPv6 reachability from `h1` to `h2` (or run **Ping6 h1 → h2** and **Traceroute6 h1 → h2** from the **Tests** panel):

```on:r3
show ipv6 ospf6 neighbor
show ipv6 ospf6 database
```

```vendors
junos:
  cmd: show ospf3 neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: /configure router "Base" ospf3 10 area 0.0.0.0 interface "to-r4"
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```bash on:h1
ping -6 -c 3 2001:db8:2::10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```

<!-- only: srl -->
Look at how the DR (`r3`) represents the broadcast link `2001:db8:0:3::/64` in two separate LSAs sharing its interface ID (`LSId 0.0.9.90`):
<!-- /only -->
<!-- only: frr -->
Look at how the DR (`r3`) represents the broadcast link in its `Network-LSA` (`show ipv6 ospf6 database network detail`). The Link State ID is `r3`'s interface ID on `eth2` (it changes from run to run), and the LSA lists attached routers only, no prefixes:
<!-- /only -->

<!-- only: srl -->
```text
Net  0.0.9.90       10.255.0.3        7 80000001                     10.255.0.3
Net  0.0.9.90       10.255.0.3        7 80000001                     10.255.0.4
...
INP  0.0.9.90       10.255.0.3        7 80000001              2001:db8:0:3::/64
```
<!-- /only -->
<!-- only: frr -->
```text
        Area Scoped Link State Database (Area 0.0.0.0)

Age:   44 Type: Network
Link State ID: 0.0.3.105
Advertising Router: 10.255.0.3
LS Sequence Number: 0x80000001
CheckSum: 0x8f05 Length: 32
Duration: 00:00:43
     Options: --|-|--|-|-|--|R|-|--|E|V6
     Attached Router: 10.255.0.3
     Attached Router: 10.255.0.4
```
<!-- /only -->

### Measured: the mismatch and the fix on the wire

<!-- only: srl -->
In this lab's run (Dec 2026), before Task 1, a capture on `r3:eth2` showed both routers sending Hellos every 10 s to `ff02::5` with an IPv6 Hop Limit of 1. `r4`'s Hello, from the IPv6 header's end onwards:

```text
fe80::a8c1:abff:fec9:4537 > ff02::5: OSPFv3, Hello, length 36
	Router-ID 10.255.0.4, Backbone Area, Instance 10
	Options [V6, External, Router]
	  Hello Timer 10s, Dead Timer 40s, Interface-ID 0.0.103.182, Priority 50
0x0030:                 0301 0024 0aff 0004 0000
0x0040:  0000 b713 0a00 0000 67b6 3200 0013 000a
0x0050:  0028 0000 0000 0000 0000
```

```figure
type: header
title: "OSPFv3 header and Hello body, r4 eth1 before Task 1 (36 bytes)"
fields:
  - {name: Version, bits: 8, value: 3}
  - {name: Type, bits: 8, value: 1, about: "Hello"}
  - {name: Packet Length, bits: 16, value: 36}
  - {name: Router ID, bits: 32, value: "10.255.0.4"}
  - {name: Area ID, bits: 32, value: "0.0.0.0"}
  - {name: Checksum, bits: 16, value: "0xb713"}
  - {name: Instance ID, bits: 8, value: 10, highlight: true, about: "0x0a; r3's Hellos carry 0x00 here"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: Interface ID, bits: 32, value: 26550, about: "0x000067b6, shown as 0.0.103.182"}
  - {name: Rtr Priority, bits: 8, value: 50}
  - {name: Options, bits: 24, value: "0x000013", about: "V6, E and R bits"}
  - {name: HelloInterval, bits: 16, value: 10}
  - {name: RouterDeadInterval, bits: 16, value: 40}
  - {name: Designated Router, bits: 32, value: "0.0.0.0"}
  - {name: Backup Designated Router, bits: 32, value: "0.0.0.0"}
```

The OSPFv3 header is 16 bytes and the Hello body 20, with no Neighbor ID yet, so 36 bytes. `r3`'s Hello was the same shape with `0a` replaced by `00` and Priority `0x64` (100). Each router heard the other's Hellos and threw every one away. With a log file configured, `r3`'s `ospf6d` wrote, every 10 s:
<!-- /only -->
<!-- only: frr -->
In this lab's run (Dec 2026), before Task 1, a capture on `r3:eth2` showed both routers sending Hellos every 10 s to `ff02::5` with an IPv6 Hop Limit of 1: `r3`'s said `Backbone Area` with no instance (tcpdump prints none for 0), `r4`'s said `Backbone Area, Instance 10`. Each router heard the other's Hellos and threw every one away. With a log file configured, `r3`'s `ospf6d` wrote, every 10 s:
<!-- /only -->

```text
OSPF6: [JEH45-H937H] VRF default: I/F eth2 (null, Router-ID: 10.255.0.4) Instance-ID mismatch (my 0, rcvd 10)
```

`null` is the neighbor name: `r3` has no neighbor entry for `10.255.0.4`. In FRR's source this is a warning, not a debug message, raised in `ospf6_rxpacket_examin()` right after the Area ID check and before the duplicate Router ID check. You see it only if logging goes somewhere: the lab's routers have no log target, which is why the mismatch is silent.

<!-- only: srl -->
Neither router waited forever. After the 40 s Wait timer each one elected itself DR of a segment with nobody else on it: the Hellos changed to `Designated Router 10.255.0.4` and `Designated Router 10.255.0.3`.
<!-- /only -->
<!-- only: frr -->
Neither router waited forever. After the 40 s Wait timer each one elected itself DR of a segment with nobody else on it (`r4`'s Hellos said `Designated Router 10.255.0.4`, `show ipv6 ospf6 interface eth1` said `State DR`).
<!-- /only -->

<!-- only: srl -->
With no `Full` neighbor there was no Network-LSA, so each router treated `2001:db8:0:3::/64` as a stub link and listed it in its own Intra-Area-Prefix-LSA (Link State ID `0.0.0.0`, referencing its Router-LSA), as RFC 5340 §4.4.3.9 describes for stub links. `r3`'s routing table had no route to `2001:db8:2::/64`, and `r4`'s held only its connected prefixes.
<!-- /only -->
<!-- only: frr -->
With no `Full` neighbor there was no Network-LSA, so each router treated `2001:db8:0:3::/64` as a stub link and listed it in its own Intra-Area-Prefix-LSA (Link State ID `0.0.0.0`, referencing its Router-LSA), as RFC 5340 §4.4.3.9 describes for stub links. `show ipv6 route 2001:db8:2::/64` on `r3` answered `% Network not in table`, and `ping -6` from `h1` to `h2` lost every packet.
<!-- /only -->

<!-- only: srl -->
Step through the mismatch the way you would find it, from the wire to the log:

```show
title: Finding a silent Instance ID mismatch on r3
text: "r3–r4 before Task 1: same area, same timers, and no neighbor. The outputs are the measured run above."
simplifies: "The commands are one way to take these outputs; the tcpdump lines stop before the hex, and the one-line log message is wrapped in two. The lab's routers log nowhere until you configure a log file."
scene: {type: terminal, host: "r3 (FRR 10.4.1)", prompt: "r3:~#", from: "ospf-ospfv3-instance-id before Task 1, capture and log on r3 eth2 (README output)"}
simulate:
  - caption: "The capture on r3's eth2 shows r4's Hellos arriving every 10 s, to ff02::5, in the same Backbone Area with the same 10 s / 40 s timers. Nothing looks wrong yet."
    run:
      cmd: tcpdump -lni eth2 -vv ip6 proto 89
      out: |
        fe80::a8c1:abff:fec9:4537 > ff02::5: OSPFv3, Hello, length 36
        	Router-ID 10.255.0.4, Backbone Area, Instance 10
        	Options [V6, External, Router]
        	  Hello Timer 10s, Dead Timer 40s, Interface-ID 0.0.103.182, Priority 50
      hl: {"Backbone Area": ok, "Hello Timer 10s, Dead Timer 40s": ok}
  - caption: "Except one field: Instance 10. r3's own eth2 still speaks Instance 0, and the Instance ID is checked before anything else in the packet is used."
    run: {hl: {"Instance 10": bad}}
  - caption: "With a log file set, r3's ospf6d says so every 10 s: a mismatch, my 0 against the 10 received. null means r3 has no neighbor entry for 10.255.0.4 at all."
    run:
      cmd: tail -1 ospf6d.log
      out: |
        OSPF6: [JEH45-H937H] VRF default: I/F eth2 (null, Router-ID: 10.255.0.4)
          Instance-ID mismatch (my 0, rcvd 10)
      hl: {"Instance-ID mismatch (my 0, rcvd 10)": bad, "null": warn}
```

**After Task 1.** The command took effect at once, but `r3` sent no extra Hello; it waited for its next scheduled one, 7.6 s later. The timeline on `r3:eth2`:
<!-- /only -->
<!-- only: frr -->
**After Task 1.** The command took effect at once, but `r3` sent no extra Hello; it waited for its next scheduled one, 1.9 s later in this run (anything up to 10 s). The timeline on `r3:eth2`:
<!-- /only -->

| Time | Packet |
|---|---|
<!-- only: srl -->
| 0 s | `r4` Hello, Instance 10, DR `10.255.0.4`, no neighbors (36 bytes). `r3` now accepts it |
| +0.38 s | `r3` Hello, Instance 10, DR `10.255.0.3`, Neighbor `10.255.0.4` (40 bytes: one Neighbor ID added) |
| +0.38 s | Database Description (DD) exchange, unicast between the link-local addresses (Hop Limit 64). `r4` became Master because its Router ID is larger (RFC 2328 §10.6, which RFC 5340 Appendix A.3.3 reuses) |
| +0.38 s | LS Requests and LS Updates both ways, all within 1 ms |
<!-- /only -->
<!-- only: frr -->
| 0 s | `r3` Hello, Instance 10, no neighbors (36 bytes). `r4` now accepts it |
| +0.2 s | `r4` Hello listing `10.255.0.3` (40 bytes: one Neighbor ID added) |
| +0.2 s | Database Description (DD) exchange, unicast between the link-local addresses, then LS Requests and LS Updates both ways, all within 2 ms |
<!-- /only -->
| +3 s | LS Acknowledgments |
| +10 s | Hellos from both list DR `10.255.0.3` and Backup Designated Router (BDR) `10.255.0.4` |

<!-- only: srl -->
There was no second 40 s wait, because both interfaces had already left the Waiting state. Two routers that each thought they were DR met, and the election went to `r3` on priority (100 against 50). `show ipv6 ospf6 neighbor` on `r3` then showed `10.255.0.4  50 ... Full/BDR ... eth2[DR]`.
<!-- /only -->
<!-- only: frr -->
There was no second 40 s wait, because both interfaces had already left the Waiting state. Two routers that each thought they were DR met, and the election went to `r3` on priority (100 against 50). In the database exchange `r4` is Master because its Router ID is larger (RFC 2328 §10.6, which RFC 5340 Appendix A.3.3 reuses). `show ipv6 ospf6 neighbor` on `r3` then showed `10.255.0.4  50 ... Full/BDR ... eth2[DR]`. `r4`'s next Hello, from the IPv6 header's end onwards:

```text
fe80::a8c1:abff:fe70:cf67 > ff02::5: OSPFv3, Hello, length 40
	Router-ID 10.255.0.4, Backbone Area, Instance 10
	Options [V6, External, Router]
	  Hello Timer 10s, Dead Timer 40s, Interface-ID 0.0.103.254, Priority 50
	  Designated Router 10.255.0.3, Backup Designated Router 10.255.0.4
0x0030:                 0301 0028 0aff 0004 0000
0x0040:  0000 0be5 0a00 0000 67fe 3200 0013 000a
0x0050:  0028 0aff 0003 0aff 0004 0aff 0003
```

```figure
type: header
title: "OSPFv3 header and Hello body, r4 eth1 after Task 1 (40 bytes)"
fields:
  - {name: Version, bits: 8, value: 3}
  - {name: Type, bits: 8, value: 1, about: "Hello"}
  - {name: Packet Length, bits: 16, value: 40}
  - {name: Router ID, bits: 32, value: "10.255.0.4"}
  - {name: Area ID, bits: 32, value: "0.0.0.0"}
  - {name: Checksum, bits: 16, value: "0x0be5"}
  - {name: Instance ID, bits: 8, value: 10, highlight: true, about: "0x0a; before Task 1 r3's Hellos carried 0x00 here"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: Interface ID, bits: 32, value: 26622, about: "0x000067fe, shown as 0.0.103.254"}
  - {name: Rtr Priority, bits: 8, value: 50}
  - {name: Options, bits: 24, value: "0x000013", about: "V6, E and R bits"}
  - {name: HelloInterval, bits: 16, value: 10}
  - {name: RouterDeadInterval, bits: 16, value: 40}
  - {name: Designated Router, bits: 32, value: "10.255.0.3"}
  - {name: Backup Designated Router, bits: 32, value: "10.255.0.4"}
  - {name: Neighbor ID, bits: 32, value: "10.255.0.3", about: "One per neighbor heard on the link"}
```

The OSPFv3 header is 16 bytes and the Hello body 20 plus 4 per neighbor, so 40 bytes with one neighbor.
<!-- /only -->

The database changed in exactly the way the DR section above describes:

| LSA | Before Task 1 | After Task 1 |
|---|---|---|
| `r3` Intra-Area-Prefix-LSA `0.0.0.0` (references its Router-LSA) | 4 prefixes, including `2001:db8:0:3::/64` | 3 prefixes: the `/64` is gone |
| `r4` Intra-Area-Prefix-LSA `0.0.0.0` | 3 prefixes, including `2001:db8:0:3::/64` | 2 prefixes: the `/64` is gone |
<!-- only: srl -->
| `r3` Network-LSA `0.0.103.181` | none | Attached Router `10.255.0.3`, `10.255.0.4`, Length 32 |
| `r3` Intra-Area-Prefix-LSA `0.0.103.181` (references the Network-LSA) | none | `2001:db8:0:3::/64`, Metric 0, Length 44 |
<!-- /only -->
<!-- only: frr -->
| `r3` Network-LSA `0.0.103.255` | none | Attached Router `10.255.0.3`, `10.255.0.4`, Length 32 |
| `r3` Intra-Area-Prefix-LSA `0.0.103.255` (references the Network-LSA) | none | `2001:db8:0:3::/64`, Metric 0, Length 44 |
<!-- /only -->

<!-- only: srl -->
Both new LSAs take their Link State ID from `r3`'s Interface ID on `eth2`, which is an interface index, so yours will likely differ (`0.0.0.3` in another run).
<!-- /only -->
<!-- only: frr -->
The DR's prefix LSA is 44 bytes: the 20-byte LSA header, 12 bytes naming the referenced LSA (prefix count, Referenced LS Type, Link State ID and Advertising Router), then 4 bytes of prefix length, options and metric and 8 bytes for the 64-bit prefix (RFC 5340 Appendix A.4.10).
<!-- /only -->

<!-- only: srl -->
The new prefix LSA is 44 bytes: the 20-byte LSA header, 12 bytes naming the referenced LSA (prefix count, Referenced LS Type, Link State ID and Advertising Router), then 4 bytes of prefix length, options and metric and 8 bytes for the 64-bit prefix (RFC 5340 Appendix A.4.10).

The DR sets the metric to 0, as §4.4.3.9 requires; the cost to reach the segment comes from the Router-LSA links to the Network-LSA. `r3`'s Router-LSA gained a transit link to `10.255.0.3/0.0.103.181`, the DR's Router ID and Interface ID. `h1` then pinged `h2` with no loss, and the traceroute went `2001:db8:1::1`, `2001:db8:0:1::1`, `2001:db8:0:2::1`, `2001:db8:0:3::4`, `2001:db8:2::10`.
<!-- /only -->
<!-- only: frr -->
The DR sets the metric to 0, as §4.4.3.9 requires; the cost to reach the segment comes from the Router-LSA links to the Network-LSA. `r3`'s Router-LSA gained a transit link to `10.255.0.3/0.0.103.255`, the DR's Router ID and Interface ID. The traceroute from `h1` then went `2001:db8:1::1`, `2001:db8:0:1::1`, `2001:db8:0:2::1`, `2001:db8:0:3::4`, `2001:db8:2::10`.
<!-- /only -->

### What happened

Setting `instance-id 10` on `r3 eth2` let `r3` and `r4` accept each other's Hellos while `r3 eth1` kept speaking `instance-id 0` to `r2`. Because `r3–r4` is a broadcast link, the DR (`r3`) originated a prefix-free `Network-LSA` (`Net`) listing attached routers plus a DR `Intra-Area-Prefix-LSA` (`INP`) carrying `2001:db8:0:3::/64`.

<!-- only: srl -->
Check the `I/F Scoped Link State Database` sections at the bottom of `r3`'s database output too: `r2`'s `Lnk` LSA appears only on `eth1` and `r4`'s `Lnk` LSA appears only on `eth2`, proving link-local flooding scope. With Area 0 complete, `r4`'s `2001:db8:2::/64` reached ABR `r2`, crossed into Area 1 as an `Inter-Area-Prefix-LSA`, and `h1` reached `h2` over IPv6.
<!-- /only -->
<!-- only: frr -->
Check the `I/F Scoped Link State Database` sections at the bottom of `show ipv6 ospf6 database` on `r3` too: `r2`'s `Lnk` LSA appears only under `eth1`, never under `eth2`, proving link-local flooding scope. With Area 0 complete, `r4`'s `2001:db8:2::/64` reached ABR `r2`, crossed into Area 1 as an `Inter-Area-Prefix-LSA`, and `h1` reached `h2` over IPv6.
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: Instance ID scope on FRR vs SR Linux</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: where the Instance ID is configured</summary>
<!-- /only -->

<!-- only: srl -->
FRR 10.4 (`ospf6d`) configures `ipv6 ospf6 instance-id` per interface, so one OSPF process can use different Instance IDs on different links. Nokia SR Linux 25.10 configures `instance-id` per OSPF instance (`network-instance default protocols ospf instance <name> instance-id <id>`, defaulting to `0` for `ipv6-unicast` and `64` for `ipv4-unicast`).
<!-- /only -->
<!-- only: frr -->
FRR 10.4 (`ospf6d`) configures `ipv6 ospf6 instance-id` per interface, so one OSPF process can use different Instance IDs on different links. Some implementations set it per OSPF instance instead (Nokia SR Linux, for example), so every link of that instance uses the same ID.
<!-- /only -->

</details>

Step through how DR `r3` built the two LSAs for the `r3`–`r4` segment:

<!-- only: srl -->
```show
title: The DR moves the LAN's prefix onto a Network-LSA
text: "The r3–r4 LAN's LSAs before and after Task 1, from the measured run above. The arrows are the references each prefix LSA carries."
simplifies: "Only the LSAs that changed; the Link-LSAs r3 read the LAN's prefix from, and the LSA ages and sequence numbers, are left out. Link State ID 0.0.103.181 is r3's Interface ID in that run."
scene:
  type: table
  from: "ospf-ospfv3-instance-id, r3's database before and after Task 1 (README Measured table)"
  refs: {"prefix LSAs (0x2009)": {hangs on: "topology LSAs"}}
tables:
  "topology LSAs":
    columns: [vertex, type, Link State ID, lists]
    rows:
      - [r3, Router-LSA, 0.0.0.0, "links, no prefixes"]
      - [r4, Router-LSA, 0.0.0.0, "links, no prefixes"]
  "prefix LSAs (0x2009)":
    columns: [from, Link State ID, hangs on, prefixes]
    rows:
      - [r3's own, 0.0.0.0, r3, "4, incl. 2001:db8:0:3::/64"]
      - [r4's own, 0.0.0.0, r4, "3, incl. 2001:db8:0:3::/64"]
simulate:
  - caption: "Before Task 1 there is no neighbor on the LAN, so each router counts 2001:db8:0:3::/64 as a stub of its own and lists it in its own prefix LSA, the one that hangs on its Router-LSA."
    mark: {"prefix LSAs (0x2009)": {r3's own: {prefixes: warn}, r4's own: {prefixes: warn}}}
  - caption: "Task 1 matches the Instance IDs; r3 and r4 go Full and r3, priority 100, is DR. The DR originates a Network-LSA for the LAN, named by its Interface ID 0.0.103.181. It lists the attached routers and no prefix (Length 32)."
    tables: {"topology LSAs": {set: [[LAN, Network-LSA, 0.0.103.181, "attached 10.255.0.3, 10.255.0.4"]]}}
    mark: {"topology LSAs": {LAN: ok}}
  - caption: "The DR also originates a prefix LSA with the same Link State ID. It hangs on the Network-LSA and carries the /64 once for the whole LAN, at metric 0 (Length 44)."
    tables: {"prefix LSAs (0x2009)": {set: [[the LAN's, 0.0.103.181, LAN, "2001:db8:0:3::/64, metric 0"]]}}
    mark: {"prefix LSAs (0x2009)": {the LAN's: ok}}
  - caption: "So the /64 leaves the routers' own prefix LSAs: r3's drops from 4 prefixes to 3, r4's from 3 to 2. r3's Router-LSA gains a transit link to the LAN (10.255.0.3/0.0.103.181)."
    tables: {"prefix LSAs (0x2009)": {set: [[r3's own, 0.0.0.0, r3, "3: the /64 is gone"], [r4's own, 0.0.0.0, r4, "2: the /64 is gone"]]}, "topology LSAs": {set: [[r3, Router-LSA, 0.0.0.0, "+ transit link to the LAN"]]}}
    mark: {"prefix LSAs (0x2009)": {r3's own: info, r4's own: info}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The DR turns two Link-LSAs into a Network-LSA and a prefix LSA
text: r3 (priority 100) is DR on the 2001:db8:0:3::/64 segment; r4 (priority 50) is BDR.
simplifies: The election and database exchange are compressed into the first step; LSIds are shown as r3's interface ID 0.0.3.105 from the output above.
simulate:
  - caption: With Instance IDs matching, r3 and r4 go Full and elect r3 DR, the higher priority.
    send:
      - {from: r3, to: r4, label: "Hello · IID 10 · pri 100", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.3, Instance ID: 10, Priority: 100, DR: 10.255.0.3}, tag: [Instance ID, Priority], color: "#1c7ed6"}
      - {from: r4, to: r3, label: "Hello · IID 10 · pri 50", pdu: {proto: OSPFv3 Hello, Router ID: 10.255.0.4, Instance ID: 10, Priority: 50, Neighbors: 10.255.0.3}, tag: [Instance ID, Priority], color: "#1c7ed6", at: 0.3}
    ports: {r3:eth2: {text: DR, tone: ok}, r4:eth1: {text: BDR, tone: info}}
  - caption: "Each router sends a Link-LSA (0x0008) on the segment with its fe80:: address and the segment's prefix 2001:db8:0:3::/64. These never leave the wire."
    send:
      - {from: r4, to: r3, label: "Link-LSA · ::/64", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.4, LSA: Link-LSA (0x0008), Link-local addr: "r4's fe80:: address", Prefix: "2001:db8:0:3::/64"}, tag: [LSA, Prefix], color: "#1c7ed6"}
      - {from: r3, to: r4, label: "Link-LSA · ::/64", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.3, LSA: Link-LSA (0x0008), Link-local addr: "r3's fe80:: address", Prefix: "2001:db8:0:3::/64"}, tag: [LSA, Prefix], color: "#1c7ed6", at: 0.3}
  - caption: The DR originates a Network-LSA (0x2002, LSId 0.0.3.105) listing only the attached routers, 10.255.0.3 and 10.255.0.4. No prefix in it.
    send: [{from: r3, to: r2, label: "0x2002 Net · r3, r4", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.3, LSA: Network-LSA (0x2002), Link State ID: 0.0.3.105, Attached: "10.255.0.3, 10.255.0.4", Prefixes: none}, tag: [LSA, Attached], color: "#2b8a3e"}]
  - caption: It also originates an Intra-Area-Prefix-LSA (0x2009) with Referenced LS Type 0x2002 and the same LSId, carrying 2001:db8:0:3::/64 once for the whole segment.
    send: [{from: r3, to: r2, label: "0x2009 INP · ref Net", pdu: {proto: OSPFv3 LS Update, Router ID: 10.255.0.3, LSA: Intra-Area-Prefix (0x2009), Ref LS Type: 0x2002, Ref LS ID: 0.0.3.105, Prefix: "2001:db8:0:3::/64"}, tag: [Ref LS Type, Prefix], color: "#2b8a3e"}]
  - caption: r2 hangs the /64 on the segment's vertex in its SPF tree, and h1 can now reach h2.
    send: [{path: [h1, r1, r2, r3, r4, h2], label: "dst 2001:db8:2::10", color: "#e8590c"}]
```
<!-- /only -->

```quiz
question: "Before Task 1, what did `r3`'s neighbor table show for `r4`?"
choices:
  - text: "r4 in Init, because only one side's Hellos got through"
    why: "Neither side's Hellos got through: each dropped the other's at the Instance ID check."
  - text: "No entry at all"
    correct: true
    why: "An Instance ID mismatch is filtered before the Hello is processed, so the neighbor never appears, not even in Init."
  - text: "r4 in ExStart, stuck on the database exchange"
    why: "That would need accepted Hellos and 2-Way first; the mismatch stops everything before that."
```

```quiz
question: "Why does the DR advertise `2001:db8:0:3::/64` in its own Intra-Area-Prefix-LSA instead of each router listing it?"
choices:
  - text: "So the segment's prefix is advertised once, attached to the segment's Network-LSA vertex"
    correct: true
    why: "The prefix belongs to the LAN, not to one router, so it hangs off the Network-LSA (Referenced LS Type 0x2002) once."
  - text: "Because BDRs and DROthers aren't allowed to send prefixes"
    why: "Every router sends its own prefixes in its own Intra-Area-Prefix-LSA. Only the shared segment prefix goes through the DR."
  - text: "Because the Network-LSA ran out of space"
    why: "OSPFv3 Network-LSAs carry no prefixes by design; size has nothing to do with it."
```

<!-- only: srl -->
```quiz
question: "`r2`'s Link-LSA for its `e1-2` interface shows up in `r3`'s database. Under which part?"
choices:
  - text: "The Area 0 scoped section, because r2 is in Area 0"
    why: "Link-LSAs are link-scoped, not area-scoped; they are listed per interface."
  - text: "The I/F scoped section for eth1 only"
    correct: true
    why: "r3 receives r2's Link-LSA on eth1, its link to r2, and never floods it out eth2. That's link-local flooding scope."
  - text: "Both eth1 and eth2, because r3 floods it on"
    why: "A router never floods a Link-LSA beyond the link it came from."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "`r2`'s Link-LSA for its `eth2` interface shows up in `r3`'s database. Under which part?"
choices:
  - text: "The Area 0 scoped section, because r2 is in Area 0"
    why: "Link-LSAs are link-scoped, not area-scoped; they are listed per interface."
  - text: "The I/F scoped section for eth1 only"
    correct: true
    why: "r3 receives r2's Link-LSA on eth1, its link to r2, and never floods it out eth2. That's link-local flooding scope."
  - text: "Both eth1 and eth2, because r3 floods it on"
    why: "A router never floods a Link-LSA beyond the link it came from."
```
<!-- /only -->

## Summary

- The Instance ID is an 8-bit field in every OSPFv3 header. It lets several separate OSPF topologies share one link,
  each with its own neighbors, Designated Router (DR) and database.
- The Instance ID separates only OSPF's own packets, not the traffic they route. It is not a security boundary.
- Both ends of a link must use the same Instance ID. The router checks it before it reads the Hello, so a mismatch
  leaves no neighbor entry at all, not even Init.
- On a broadcast segment the DR describes the segment twice: a Network-LSA lists the attached routers, and an
  Intra-Area-Prefix-LSA carries the shared prefix.
- Link-LSAs stay on the link they came from.
- You set the Instance ID on r3's eth2 to 10 to match r4. The two routers reached Full after r3's next Hello, and h1
  could reach h2.
- Once the segment had a DR with a Full neighbor, the shared prefix left r3's and r4's own prefix LSAs and appeared
  once, in the DR's.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Instance ID | The 8-bit header field that says which OSPF topology a packet belongs to | The 8-bit Instance ID (RFC 5340 §2.4 & RFC 5838) |
| Silent drop | A discarded packet that leaves no neighbor entry | The 8-bit Instance ID (RFC 5340 §2.4 & RFC 5838) |
| Designated Router (DR) | The one router that speaks for a whole broadcast segment | How a broadcast DR represents a LAN in OSPFv3 |
| Network-LSA | The DR's list of the Router IDs attached to the segment, with no prefixes | How a broadcast DR represents a LAN in OSPFv3 |
| Link-LSA | A router's advertisement of its own prefixes on one link, never sent beyond that link | How a broadcast DR represents a LAN in OSPFv3 |
| Intra-Area-Prefix-LSA | The LSA that carries prefixes; the DR's copy holds the shared subnet once for the whole LAN | How a broadcast DR represents a LAN in OSPFv3 |
| Interface ID | The number of the DR's interface, used as the Link State ID of both its LSAs | How a broadcast DR represents a LAN in OSPFv3 |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check ospf-ospfv3-instance-id
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check ospf-ospfv3-instance-id-frr
```
<!-- /only -->

## Security lens

- Instance IDs are **not** a security boundary. They are an unauthenticated 8-bit header field, visible in cleartext. An attacker on a shared broadcast link can sniff the active Instance ID and peer into any tenant topology sharing that wire.
- Notice it: `show ipv6 ospf6 interface eth2` shows the configured `Instance ID`, and `show ipv6 ospf6 neighbor` reveals any unexpected peer joining that instance.
- Stop it: treat Instance IDs as logical separation only; enforce cryptographic authentication (RFC 7166 or RFC 4552) per instance or isolate tenants on separate VLANs / physical links.

## Further consideration

1. RFC 5838 uses Instance IDs `64`–`95` so one OSPFv3 protocol can route both IPv6 and IPv4 over link-local adjacencies. What operational advantages does a single OSPFv3 control plane offer over running `ospfd` and `ospf6d` side by side, and why might an operator still run both?
2. On a shared broadcast segment carrying two separate OSPFv3 instances (`Instance ID 0` and `Instance ID 10`), can different routers be elected DR for each instance?

## Reference

- [RFC 5340 §2.4](https://www.rfc-editor.org/rfc/rfc5340.html#section-2.4): OSPFv3 Instance ID
- [RFC 5340 §4.2.2](https://www.rfc-editor.org/rfc/rfc5340.html#section-4.2.2): Receiving protocol packets: the Area ID and Instance ID checks
- [RFC 5340 §4.4.3.3 and §4.4.3.9](https://www.rfc-editor.org/rfc/rfc5340.html#section-4.4.3.3): Network-LSAs and the DR's Intra-Area-Prefix-LSA
<!-- only: srl -->
- [Nokia SR Linux 25.10 YANG, srl_nokia-ospf.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-ospf.yang): instance-id ranges and defaults (0 for IPv6 unicast, 64 for IPv4 unicast)
<!-- /only -->
- [RFC 5838 §2.1](https://www.rfc-editor.org/rfc/rfc5838.html#section-2.1): Support of Address Families in OSPFv3 — Instance ID allocations
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `ipv6 ospf6 instance-id` and `show ipv6 ospf6 database`
- [RFC 5340 Appendix A.3.1, A.3.2 and A.4.10](https://www.rfc-editor.org/rfc/rfc5340.html#appendix-A.3.1): OSPFv3 packet header, Hello packet and Intra-Area-Prefix-LSA formats (field sizes in the figure and the 44-byte LSA)
- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): the neighbor with the larger Router ID becomes Master in the database exchange (RFC 5340 Appendix A.3.3 points here)
- [FRR ospf6d source, ospf6_message.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ospf6d/ospf6_message.c): `ospf6_rxpacket_examin()` checks Area ID, then Instance ID (warning `Instance-ID mismatch (my N, rcvd M)`), then duplicate Router ID
<!-- only: srl -->
- Live output from this lab (Dec 2026): capture on `r3:eth2`, `ospf6d` log on `r3`, `show ipv6 ospf6 neighbor`/`database`/`interface` on `r3` and `r4`, ping and traceroute from `h1`
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (Dec 2026): capture on `r3:eth2`, `ospf6d` log on `r3`, `show ipv6 ospf6 neighbor`/`database`/`interface` on `r3` and `r4`, `show ipv6 route` on `r3`, ping and traceroute from `h1`
<!-- /only -->
- R. Coltun, D. Ferguson, J. Moy and A. Lindem, ["OSPF for IPv6"](https://www.rfc-editor.org/rfc/rfc5340.html), RFC 5340, July 2008: several providers on one segment, and how IPv4 OSPF coped (§2.4) (Introduction)
- A. Lindem (editor) and others, ["Support of Address Families in OSPFv3"](https://www.rfc-editor.org/rfc/rfc5838.html), RFC 5838, April 2010: why each address family gets its own instance (§1.1) (Introduction)
