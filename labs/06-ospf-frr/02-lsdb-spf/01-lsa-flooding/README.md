# LSA headers, Router/Network LSAs, and reliable flooding

## Scenario

Four FRRouting (FRR) routers form an Area 0 diamond. Every Open Shortest Path First version 2 (OSPFv2) adjacency is already `Full`. Three links are point-to-point `/31` links, while `r3–r4` (`10.0.4.0/30`) stays `broadcast` (`r3` is Designated Router (DR)) so Area 0 carries both **Type 1 Router** and **Type 2 Network** advertisements. In this lab you dissect the synchronized Link-State Database (LSDB) and watch reliable flooding carry a new prefix around the diamond.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `r1` | FRR | West edge | `10.255.0.1/32` (`lo`) | `eth1` `10.0.1.0/31` → r2, `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | North transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r3` | FRR | South transit (DR on r3–r4) | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.1/30` → r4 (broadcast) |
| `r4` | FRR | East edge (Backup Designated Router (BDR) on r3–r4) | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.2/30` → r3 (broadcast) |

## Concepts for this lab

For the full background on Link-State Advertisement (LSA) headers, freshness comparison, flooding, and Dijkstra's Shortest Path First (SPF), read `ospf-reading-lsas-lsdb-and-spf`. Everything you need for this lab is taught here.

### The 20-byte LSA header and freshness rules

Distance-vector protocols trade secondhand routing rumors ("I can reach X in 3 hops"). Link-state routing flips that: every router writes a short fact sheet about **only its own local links** — a **Link-State Advertisement (LSA)** — and floods it unchanged to every router in the area so all routers hold the exact same Link-State Database (LSDB).

Every LSA begins with a **20-byte header** (Request for Comments (RFC) 2328 §12.1). Three fields uniquely identify **which** LSA it is — **`LS Type`**, **`Link State ID`**, and **`Advertising Router`** — and three decide **which copy is newest** when two copies arrive (RFC 2328 §12.1.6, §13.1):

```figure
type: header
title: OSPFv2 LSA header (RFC 2328 Appendix A.4.1)
fields:
  - {name: LS Age, bits: 16, about: "Seconds since the LSA was originated"}
  - {name: "DN", bits: 1, about: "Down bit: loop prevention for VPN routes"}
  - {name: "O", bits: 1, about: "Opaque LSAs supported"}
  - {name: "DC", bits: 1, about: "Demand circuits supported"}
  - {name: "L", bits: 1, about: "Link-local signalling data follows"}
  - {name: "N/P", bits: 1, about: "NSSA: this LSA is a Type 7 to translate"}
  - {name: "MC", bits: 1, about: "Multicast extensions supported"}
  - {name: "E", bits: 1, about: "External routing capable"}
  - {name: "MT", bits: 1, about: "Multi-topology routing supported"}
  - {name: LS Type, bits: 8, value: 1, about: "LSA format: 1 Router, 2 Network, 3 Summary, 4 ASBR-Summary, 5 External, 7 NSSA"}
  - {name: Link State ID, bits: 32, value: "10.255.0.4", about: "What the LSA describes; for a Router-LSA, the Router ID"}
  - {name: Advertising Router, short: Adv. Router, bits: 32, value: "10.255.0.4", about: "Router ID of the router that originated the LSA"}
  - {name: LS Sequence Number, short: LS Seq, bits: 32, value: "0x80000009", highlight: true, about: "Version number; the higher one is newer"}
  - {name: LS Checksum, bits: 16, about: "Fletcher checksum of the LSA except LS Age"}
  - {name: Length, bits: 16, about: "LSA length in bytes, including this header"}
```

- **LS Sequence Number** (signed 32-bit, starting at `0x80000001` up to `0x7fffffff`): increments by `1` on every topology change or 30-minute refresh (`LSRefreshTime = 1800 s`). Higher wins.
- **LS Checksum** (16-bit Fletcher checksum over the entire LSA except `LS Age`, because `LS Age` ticks up every second): breaks sequence-number ties.
- **LS Age** (`0` to `MaxAge = 3600 s`): ticks up every second on every router. An LSA with `LS Age = 3600` always wins over a non-MaxAge copy so the originator can prematurely flush (withdraw) it across the area (RFC 2328 §14.1). Otherwise, if two copies have the same sequence number and checksum, OSPF treats them as identical unless their ages differ by more than `MaxAgeDiff` (`900 s`), in which case the younger copy wins.

For example, suppose a router holds `Router-LSA 10.255.0.4` with `Seq 0x80000008, Age 120 s` and receives a copy with `Seq 0x80000009, Age 1 s`: the higher sequence number wins immediately. If a second copy of `Seq 0x80000009, Age 2 s` arrives milliseconds later around the opposite side of a ring, both sequence number and checksum match and the age difference (`1 s`) is well under `900 s`, so the router treats it as a duplicate.

### Type 1 Router-LSAs and Type 2 Network-LSAs

Two LSA types build an entire single-area graph:

- **Type 1 Router-LSA (RFC 2328 §12.4.1):** Originated by every router (`Link State ID = Advertising Router = Router ID`). A numbered point-to-point link appears as **two** records: a Type 1 Point-to-Point link naming the neighbor Router ID, plus a Type 3 Stub link carrying the `/31` Internet Protocol (IP) subnet. Loopbacks and passive host Local Area Networks (LANs) also appear as Type 3 Stub links.
- **Type 2 Network-LSA (RFC 2328 §12.4.2):** Originated **only by the Designated Router (DR)** (`r3`, `Link State ID = 10.0.4.1`) for a broadcast LAN. It lists all `Full` attached Router IDs, and its return cost to every attached router is always **`0`**.

### Reliable hop-by-hop flooding without TCP

Because OSPF runs directly over IP protocol 89 without Transmission Control Protocol (TCP), **RFC 2328 §13** builds reliability and loop prevention into flooding itself:

1. **Re-originate:** When a router adds or removes a prefix, it increments `LS Sequence Number + 1`, resets `LS Age = 0`, recomputes the checksum, and sends a **Link State Update (LSU)** out every `Full` interface. To prevent flapping links from overwhelming the area, RFC 2328 Appendix B spaces re-originations by `MinLSInterval` (`5 s`) and drops updates for the same LSA arriving faster than `MinLSArrival` (`1 s`).
2. **Hop-by-hop Ack:** Neighbors install the newer LSA, flood it out all other `Full` interfaces, and return a **delayed Link State Acknowledgment (LSAck)** about `1 s` later (RFC 2328 §13.5) so multiple updates can be acknowledged in one packet. Unacknowledged LSAs sit on the neighbor's retransmission list and resend every `5 s` (`RxmtInterval`).
3. **Stop loops on rings:** When a router receives the same LSA over a second path, the duplicate has an **equal** sequence number and checksum, so the router acknowledges it and does **not** re-flood it.

```mermaid
sequenceDiagram
  participant S as Originator (r4)
  participant N as North (r2)
  participant W as West (r1)
  S->>N: LSU (Seq+1, Age 0)
  N->>W: LSU (Seq+1, Age 1)
  N->>S: LSAck (~1 s delayed)
  Note over W: Same Seq+1 arrives from r3 -> dup, do not re-flood
  W->>N: LSAck (~1 s delayed)
```

### Reading `show ip ospf database` output

FRR prints one header summary line per LSA, grouped under a heading per LSA type (`Router Link States (Area 0.0.0.0)`, `Net Link States (Area 0.0.0.0)`). Each line is the LSA header from the figure above:

- `Link ID`: the `Link State ID` (for a Router-LSA, the originator's Router ID; for a Network-LSA, the DR's interface address).
- `ADV Router`: the `Advertising Router`.
- `Age`: `LS Age` in seconds since origination or the last refresh.
- `Seq#` and `CkSum`: the `LS Sequence Number` and `LS Checksum`, the two fields that decide which copy is newest.
- `Link count`: the number of link records inside a Router-LSA.

Matching `Seq#` and `CkSum` on every line across `r1` and `r4` prove their LSDBs are identical (only `Age` may differ by a second or two).

## Before you start

- `ospf-adjacencies-mtu-exstart-frr`: Open Shortest Path First (OSPF) neighbor states (`Down → Full`), DR/Backup Designated Router (BDR) election, and point-to-point links.

## LSAs and reliable flooding

Think of building a subway map: every station posts its own list of direct connections, everyone copies all lists into the same LSDB, and each router plots its own shortest route.

<details class="deeper"><summary>Going deeper: the 20-byte LSA header layout and inspecting LSA bodies in FRR</summary>

```text
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|            LS age             |    Options    |    LS type    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                        Link State ID                          |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                     Advertising Router                        |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                     LS sequence number                        |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|         LS checksum           |             length            |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

Sequence numbers run linearly from `0x80000001` through `0x7fffffff`. Because `LS Age` ticks up every second, it is excluded from the Fletcher-16 checksum.

**Inspecting LSAs in FRR:** `show ip ospf database` prints one header summary line per LSA; `show ip ospf database router` and `show ip ospf database network` decode the bodies (each link, its type and metric). Add `self-originate` to see only the LSAs this router wrote, or `json` for machine-readable output.

</details>

```show
title: "Reliable flooding of r4's updated Router-LSA around the diamond"
text: "Simulate shows r4 originating Seq+1, flooding both paths to r1, and each hop returning a delayed LS Ack. Start Live mode on r1:eth1 before Task 1 to watch the real LSU and LSAck arrive."
live: {link: "r1:eth1", filter: "proto 89", match: "LS Update|LS Acknowledge", label: "LSU / LSAck", color: "#2b8a3e"}
simulate:
  - {from: r4, to: r2, label: "LSU (r4 Seq+1, Age 0)", at: 0, color: "#2b8a3e"}
  - {from: r4, to: r3, label: "LSU (r4 Seq+1, Age 0)", at: 0.05, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "LSU (r4 Seq+1)", at: 0.8, color: "#2b8a3e"}
  - {from: r3, to: r1, label: "LSU (r4 Seq+1, dup)", at: 0.9, color: "#2b8a3e"}
  - {from: r2, to: r4, label: "LSAck (delayed ~1 s)", at: 1.4, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "LSAck (delayed ~1 s)", at: 1.9, color: "#1c7ed6"}
  - {from: r1, to: r3, label: "LSAck (dup ack)", at: 2.0, color: "#1c7ed6"}
```

First inspect the synchronized 5-LSA database (4 Router-LSAs + 1 Network-LSA) on `r1` and `r4`, note `r4`'s current `Seq#`, and open **Capture** on `r1:eth1` (**OSPF** preset):

```on:r1
show ip ospf database
```

```vendors
ios-xe:
  cmd: show ip ospf database
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
sros:
  cmd: show router ospf database
  doc: https://infocenter.nokia.com/public/7750SR160R4A/topic/com.sr.unicast/html/ospf_show_cli.html
```

```on:r4
show ip ospf database
show ip ospf database network
```

**Predict.** When you add `10.255.104.4/32` to `r4`'s loopback, what happens to `r4`'s Router-LSA sequence number, age, and checksum — and roughly how long after the `LS Update` will `r1` send its `LS Acknowledge`?

**Task 1.** On `r4`, add secondary stub prefix `10.255.104.4/32` to `lo` (already passive in Area 0) to trigger Router-LSA re-origination and flooding:

```on:r4
configure terminal
interface lo
 ip address 10.255.104.4/32
exit
end
```

Inspect the capture on `r1:eth1` (or replay it in **Flows → History**) and verify `r1`'s LSDB and route table:

```on:r1
show ip ospf database router 10.255.0.4
show ip route 10.255.104.4/32
```

In **Capture** on `r1:eth1`, notice `r1`'s delayed `LS Acknowledge` leaving about one second after the `LS Update` (here from `tcpdump -ni eth1 -ttt proto 89` in `r1`'s shell; `-ttt` prints the gap since the previous packet):

```text
 00:00:00.000000 IP 10.0.1.1 > 224.0.0.5: OSPFv2, LS-Update, length 112
 00:00:01.004642 IP 10.0.1.0 > 224.0.0.5: OSPFv2, LS-Ack, length 44
```

`r4`'s Router-LSA on `r1` now carries five links and a sequence number one higher than before (`80000006` → `80000007` in this run):

```text
  LS Type: router-LSA
  Link State ID: 10.255.0.4 
  Advertising Router: 10.255.0.4
  LS Seq Number: 80000007
  Checksum: 0xbd4e
  Length: 84

   Number of Links: 5
...
    Link connected to: Stub Network
     (Link ID) Net: 10.255.104.4
     (Link Data) Network Mask: 255.255.255.255
      Number of TOS metrics: 0
       TOS 0 Metric: 0
```

### What happened

`r1` and `r4` held the exact same 5 LSAs with identical sequence numbers and checksums: that is what a synchronized LSDB means. Adding `10.255.104.4/32` inserted a new Type 3 Stub link into `r4`'s Type 1 Router-LSA, bumped `LS Sequence Number` by 1, reset `LS Age` to `0`, and flooded the update around both halves of the diamond. `r1` installed the newer LSA, returned a delayed LSAck ~1 second later (RFC 2328 §13.5), ignored the duplicate from `r3`, and ran Shortest Path First (SPF) to install `10.255.104.4/32`.

> **Think about it:** If `r4` added and removed a prefix 10 times in 2 seconds, why wouldn't it flood 10 separate Router-LSAs immediately? Check `MinLSInterval` (`5 s`) and `MinLSArrival` (`1 s`) in RFC 2328 Appendix B (we tune modern throttling in `ospf-convergence-throttling-frr`).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-lsdb-spf-lsa-flooding-frr
```

## Security lens

- Any router in the area can flood a forged LSA with a higher sequence number or `LS Age = 3600` (`MaxAge`) to overwrite or prematurely flush a neighbor's routes (the RFC 2328 "MaxAge attack").
- A compromised router can also flood thousands of fake LSAs to exhaust LSDB memory and trigger nonstop SPF recalculations across the entire area.
- Notice it: `show ip ospf database` shows unexpected `Advertising Router` entries or rapidly climbing sequence numbers.
- Stop it: enforce cryptographic OSPF authentication on every link, enable `max-lsa` / overflow limits (RFC 1765), and segment large networks into multiple areas.

## Further consideration

1. Even if you block `10.255.104.4/32` from `r2`'s local Routing Information Base (RIB), why must `r2` still store and flood `r4`'s unchanged Type 1 Router-LSA — and what happens to packets `r1` sends through `r2`?
2. What does RFC 2328 §12.1.6 require before an LSA's sequence number wraps from `0x7fffffff` back to `0x80000001`, and why must it be flushed with `MaxAge` first?

## Reference

- [RFC 2328 §12.1 & §12.4](https://www.rfc-editor.org/rfc/rfc2328#section-12.1): LSA header fields, freshness comparison (§12.1.6), Type 1 Router-LSAs (§12.4.1), and Type 2 Network-LSAs (§12.4.2)
- [RFC 2328 §13](https://www.rfc-editor.org/rfc/rfc2328#section-13): Reliable flooding, duplicate handling, and delayed LS Acknowledgments (§13.5)
- [RFC 2328 §14.1](https://www.rfc-editor.org/rfc/rfc2328#section-14.1): Premature aging (`MaxAge = 3600 s`)
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `show ip ospf database`
