# Instance IDs and broadcast segments

## Scenario

Area 1 and Area 0 are exchanging Internet Protocol version 6 (IPv6) prefixes between `r1`, `r2`, and `r3`, yet `r3` and `r4` (FRRouting (FRR)) have **no adjacency** on their shared Area 0 broadcast segment (`2001:db8:0:3::/64`), leaving `h2` (`2001:db8:2::10`) unreachable from `h1`. In this lab you diagnose an Open Shortest Path First version 3 (OSPFv3) **Instance ID** mismatch on `r3–r4`, inspect how the Designated Router (DR) separates broadcast topology from prefixes, and verify end-to-end IPv6 reachability.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `h1` | Host | Area 1 IPv6 client | — | `eth1` `2001:db8:1::10/64` (gw `2001:db8:1::1`) |
| `r3` | FRR | Area 0 router (DR on r3–r4) | `2001:db8:ffff::3/128` (`10.255.0.3`) | `eth1` → r2 (Instance ID `0`), `eth2` `2001:db8:0:3::3/64` → r4 |
| `r4` | FRR | Area 0 router | `2001:db8:ffff::4/128` (`10.255.0.4`) | `eth1` `2001:db8:0:3::4/64` → r3 (Instance ID `10`), `eth2` `2001:db8:2::1/64` → h2 |
| `h2` | Host | Area 0 IPv6 server | — | `eth1` `2001:db8:2::10/64` (gw `2001:db8:2::1`) |

## Concepts for this lab

In `ospf-ospfv3-link-local-frr` and `ospf-ospfv3-prefix-decoupling-frr` you saw link-local adjacencies and decoupled intra-area prefixes; for the full OSPFv3 overview, read `ospf-reading-ospfv3`. This lab adds the 8-bit **Instance ID** header field and shows how a broadcast **Designated Router (DR)** splits topology and prefixes across two Link-State Advertisements (LSAs).

### The 8-bit Instance ID (RFC 5340 §2.4 & RFC 5838)

OSPFv3 puts an 8-bit **Instance ID** (`0`–`255`) in every 16-byte common header (Request for Comments (RFC) 5340 §2.4). Think of it like a Virtual LAN (VLAN) tag on a Local Area Network (LAN) for Open Shortest Path First (OSPF) control packets: multiple independent OSPF topologies can share one physical link, each keeping its own neighbors, DR election, and Link-State Database (LSDB).

Because Instance ID is checked in the very first packet-receive filter — before Hello timers, Area ID, or options are even inspected — a mismatched Instance ID produces **silent drops** and zero neighbor entries (not even `Init`). Under **RFC 5838 §2.1**, Instance IDs `0`–`31` are reserved for IPv6 unicast (default `0`), and `64`–`95` for Internet Protocol version 4 (IPv4) unicast over OSPFv3. For example, one Ethernet cable can simultaneously carry IPv6 unicast on `Instance ID 0`, a separate IPv6 tenant on `Instance ID 10`, and IPv4 unicast on `Instance ID 64` without cross-talk. On FRR, Instance ID is configured per interface, so `r3` can run `instance-id 0` on `eth1` toward `r2` and `instance-id 10` on `eth2` toward `r4` inside one `ospf6d` process.

### How a broadcast DR represents a LAN in OSPFv3

Just like Router-LSAs, an OSPFv3 **Network-LSA (`0x2002`)** carries **zero IPv6 prefixes**. On a broadcast link (`r3–r4`), every attached router first advertises its own global link prefixes inside its link-local **`Link-LSA` (`0x0008`)**. Once elected, the DR (`r3`) merges those prefixes and originates **two** area-scoped LSAs linked by its interface ID (`LSId`, RFC 5340 §4.4.3.9):

- A **`Network-LSA` (`Net`, `0x2002`)** listing only the Router IDs of all `Full` attached routers (`10.255.0.3` and `10.255.0.4`).
- A DR **`Intra-Area-Prefix-LSA` (`INP`, `0x2009`)** with `Referenced LS Type = 0x2002` carrying the shared broadcast subnet (`2001:db8:0:3::/64`), so the subnet is advertised once for the whole LAN rather than duplicated by every router.

```mermaid
flowchart LR
  L3["r3 Link-LSA (0x0008)<br/>fe80:: + ::/64"] --> DR["DR r3 merges LAN"]
  L4["r4 Link-LSA (0x0008)<br/>fe80:: + ::/64"] --> DR
  DR --> NET["Network-LSA (0x2002)<br/>Attached: r3, r4"]
  DR --> INP["Intra-Area-Prefix (0x2009)<br/>2001:db8:0:3::/64"]
```

### Reading `show ipv6 ospf6 database` for broadcast segments

In `show ipv6 ospf6 database` on `r3`, match the `LSId` column (`r3`'s interface ID on `eth2`, such as `0.0.3.105`; it changes from run to run): the `Net` rows with that `LSId` list one attached Router ID each in `Payload`, while the `INP` row with the same `LSId` and `AdvRouter 10.255.0.3` lists `2001:db8:0:3::/64`. At the bottom, `I/F Scoped Link State Database` shows each interface's `Lnk` (`0x0008`) LSAs isolated strictly to their own wire. In `show ipv6 ospf6 interface eth2`, confirm `Instance ID 10` and `State DR`.

## Before you start

- `ospf-ospfv3-prefix-decoupling-frr`: OSPFv3 Router Link-State Advertisements (Router-LSAs) and Intra-Area-Prefix-LSAs.

## Instance IDs and broadcast segments

Inspect both ends of the `r3–r4` broadcast link right now:

```on:r3
show ipv6 ospf6 interface eth2
```

```on:r4
show ipv6 ospf6 interface eth1
```

Compare the `Instance ID` line on both interfaces (and confirm it inside **Capture** on `r3:eth2` with the **OSPF** preset): `r3 eth2` uses **`Instance ID 0`**, while `r4 eth1` uses **`Instance ID 10`**.

```show
title: "OSPFv3 Instance ID mismatch vs broadcast DR election on r3–r4"
text: "Before Task 1, r3 sends IID 0 while r4 sends IID 10 so both drop each other's Hellos. Simulate shows bring-up and broadcast Network + Intra-Area-Prefix LSAs after Task 1."
live: {link: "r3:eth2", filter: "proto 89", match: "Hello|LS Update", label: "OSPFv3 r3–r4", color: "#1c7ed6"}
simulate:
  - {from: r3, to: r4, label: "Hello (IID 10, pri 100)", at: 0, color: "#1c7ed6"}
  - {from: r4, to: r3, label: "Hello (IID 10, pri 50) → Full", at: 0.9, color: "#1c7ed6"}
  - {from: r3, to: r4, label: "Net-LSA (0x2002) + INP (::/64)", at: 1.9, color: "#2b8a3e"}
  - {path: [h1, r1, r2, r3, r4, h2], label: "ICMPv6 echo h1 → h2", at: 3.1, color: "#e8590c"}
```

**Predict.** Once `r3 eth2` matches `Instance ID 10`, which two separate LSAs will DR `r3` originate to represent the `2001:db8:0:3::/64` broadcast link?

**Task 1.** On `r3`, set `ipv6 ospf6 instance-id 10` on `eth2` to match `r4 eth1` (leaving `eth1` at the default `0`):

```on:r3
configure terminal
interface eth2
 ipv6 ospf6 instance-id 10
exit
end
```

Inspect `r3`'s neighbors and Area 0 Link-State Database (LSDB), then test end-to-end IPv6 reachability from `h1` to `h2` (or run **Ping6 h1 → h2** and **Traceroute6 h1 → h2** from the **Tests** panel):

```on:r3
show ipv6 ospf6 neighbor
show ipv6 ospf6 database
```

```vendors
junos:
  cmd: show ospf3 neighbor
  doc: https://www.juniper.net/documentation/us/en/software/junos/ospf/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: /configure router "Base" ospf3 10 area 0.0.0.0 interface "to-r4"
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```bash on:h1
ping -6 -c 3 2001:db8:2::10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```

Look at how the DR (`r3`) represents the broadcast link in its `Network-LSA` (`show ipv6 ospf6 database network detail`). The Link State ID is `r3`'s interface ID on `eth2` (it changes from run to run), and the LSA lists attached routers only, no prefixes:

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

### What happened

Setting `instance-id 10` on `r3 eth2` let `r3` and `r4` accept each other's Hellos while `r3 eth1` kept speaking `instance-id 0` to `r2`. Because `r3–r4` is a broadcast link, the DR (`r3`) originated a prefix-free `Network-LSA` (`Net`) listing attached routers plus a DR `Intra-Area-Prefix-LSA` (`INP`) carrying `2001:db8:0:3::/64`.

Check the `I/F Scoped Link State Database` sections at the bottom of `show ipv6 ospf6 database` on `r3` too: `r2`'s `Lnk` LSA appears only under `eth1`, never under `eth2`, proving link-local flooding scope. With Area 0 complete, `r4`'s `2001:db8:2::/64` reached Area Border Router (ABR) `r2`, crossed into Area 1 as an `Inter-Area-Prefix-LSA`, and `h1` reached `h2` over IPv6.

<details class="deeper"><summary>Going deeper: where the Instance ID is configured</summary>

FRR 10.4 (`ospf6d`) configures `ipv6 ospf6 instance-id` per interface, so one OSPF process can use different Instance IDs on different links. Some implementations set it per OSPF instance instead (Nokia SR Linux, for example), so every link of that instance uses the same ID.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-ospfv3-instance-id-frr
```

## Security lens

- Instance IDs are **not** a security boundary: they are an unauthenticated 8-bit header field visible in cleartext, so an attacker on a shared broadcast link can sniff the active Instance ID and peer into any tenant topology sharing that wire.
- Notice it: `show ipv6 ospf6 interface eth2` shows the configured `Instance ID`, and `show ipv6 ospf6 neighbor` reveals any unexpected peer joining that instance.
- Stop it: treat Instance IDs as logical separation only; enforce cryptographic authentication (RFC 7166 or RFC 4552) per instance or isolate tenants on separate VLANs / physical links.

## Further consideration

1. RFC 5838 uses Instance IDs `64`–`95` so one OSPFv3 protocol can route both IPv6 and IPv4 over link-local adjacencies. What operational advantages does a single OSPFv3 control plane offer over running `ospfd` and `ospf6d` side by side, and why do many enterprises still run both?
2. On a shared broadcast segment carrying two separate OSPFv3 instances (`Instance ID 0` and `Instance ID 10`), can different routers be elected DR for each instance?

## Reference

- [RFC 5340 §2.4](https://www.rfc-editor.org/rfc/rfc5340#section-2.4): OSPFv3 Instance ID
- [RFC 5838 §2.1](https://www.rfc-editor.org/rfc/rfc5838#section-2.1): Support of Address Families in OSPFv3 — Instance ID allocations
- [FRRouting 10.4 OSPFv3 (`ospf6d`) Documentation](https://docs.frrouting.org/en/latest/ospf6d.html): `ipv6 ospf6 instance-id` and `show ipv6 ospf6 database`
