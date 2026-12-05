# Why point-to-point beats broadcast on two-router links

## Scenario

The shared three-router Local Area Network (LAN) `10.0.10.0/24` is now cleanly managed by `r2` as Designated Intermediate System (DIS) with a 5-second Complete Sequence Numbers Protocol Data Unit (CSNP) roll call. However, the direct Ethernet cable between `r1` (`eth2`) and `r3` (`eth2`, `10.0.2.0/31`, metric `20`) is still running in default `broadcast` mode, creating a second unnecessary pseudonode. In this lab you convert `r1–r3` to point-to-point (P2P) and verify both pseudonode elimination and host forwarding between `h1` and `h2`.

| Node | Platform | Direct link (`r1–r3`) | Host access LAN |
|------|----------|-----------------------|-----------------|
| `r1` | FRRouting (FRR) | `eth2` `10.0.2.0/31` (metric `20`) | `eth3` `192.168.1.1/24` → `h1` (`.10`) |
| `r3` | FRRouting (FRR) | `eth2` `10.0.2.1/31` (metric `20`) | `eth3` `192.168.2.1/24` → `h2` (`.10`) |

## Concepts for this lab

In the first three labs of this series (`isis-broadcast-dis-dis-csnp-sync-frr`, and reading lesson `isis-reading-broadcast-dis`), you saw how broadcast mode models a multi-router switch with a Designated Intermediate System (DIS), a pseudonode Link State Protocol Data Unit (LSP), and periodic Complete Sequence Numbers PDUs (CSNPs). This final lab explains why operators explicitly turn broadcast mode **off** on every two-router Ethernet link.

**Point-to-point over Ethernet (Request for Comments, RFC 5309).** FRR, like most implementations, defaults every Ethernet interface to the `broadcast` circuit type because an Ethernet Network Interface Card (NIC) cannot tell whether it is plugged into a multi-router switch or a single cable to one neighbor. On the two-router `r1–r3` cable, that default forced Intermediate System to Intermediate System (IS-IS) to elect a second DIS and originate a **second pseudonode LSP** (`r1.93-00` in this lab's runs) just for one `/31` cable.

**RFC 5309** recommends configuring `point-to-point` on every two-router Ethernet link for three concrete reasons:
- **Smaller Link-State Database (LSDB) and faster Shortest Path First (SPF):** eliminates the fake pseudonode vertex and cuts LSP count cleanly — before conversion, `r1.00-00` points to the pseudonode, which points to `r3.00-00`; after conversion, `r1.00-00` lists `0000.0000.0003.00` directly at metric `20` and the redundant pseudonode LSP is purged.
- **Instant reliable flooding:** replaces periodic DIS CSNPs (up to `10 s` recovery lag on a dropped frame) with immediate per-LSP Partial Sequence Numbers PDU (PSNP) acknowledgments.
- **No DIS churn and RFC 5303 protection:** removes pre-emption and pseudonode purges on point-to-point trunks, and restores the RFC 5303 three-way handshake (Type-Length-Value, TLV 240) to catch unidirectional fiber cuts.

**Both ends must match on the wire.** A `broadcast` interface sends Level 2 LAN Hellos (PDU Type 16) to `01:80:c2:00:00:15` carrying TLV 6 neighbor Media Access Control (MAC) addresses and a `LAN ID`. A `point-to-point` interface sends P2P Hellos (PDU Type 17) to `09:00:2b:00:00:05` carrying RFC 5303 TLV 240 three-way state and no `LAN ID`. Because a broadcast circuit ignores P2P Hellos and a P2P circuit ignores LAN Hellos, converting only one end tears down the adjacency until the far end matches.

**Never use P2P on a multi-router switch.** RFC 5303 TLV 240 only tracks one neighbor's System ID and Extended Local Circuit ID per interface. If you mistakenly configure `point-to-point` on a real three-router LAN like `sw1`, `r1` and `r3` both reply to `r2` on the same interface, causing `r2`'s single P2P adjacency slot to bounce back and forth continuously. In `show` output after Task 1, `show isis database detail` on `r2` shows only one active pseudonode (`r2.<cid>-00`), and **Capture** on `r1–r3` switches from `L2 HELLO` to `P2P HELLO`.

```mermaid
flowchart TD
  E["Ethernet link between IS-IS routers"] --> Q{"How many routers on the link?"}
  Q -->|2| P["Point-to-point<br/>no DIS<br/>TLV 240 handshake<br/>PSNP acknowledges each LSP"]
  Q -->|"3 or more"| L["Broadcast<br/>DIS elected<br/>pseudonode LSP<br/>periodic CSNP"]
```

## Before you start

- `isis-reading-broadcast-dis`: why RFC 5309 recommends point-to-point over two-router Ethernet links.
- `isis-broadcast-dis-dis-csnp-sync-frr`: DIS-driven periodic CSNPs on broadcast LANs.

## Converting r1–r3 to point-to-point

```show
title: Converting r1–r3 from broadcast to point-to-point
text: After Task 1, Live mode shows P2P Hellos (09:00:2b:00:00:05) replacing L2 LAN Hellos (01:80:c2:00:00:15) on r1–r3.
live: {link: "r1:eth2", filter: "isis", match: "P2P HELLO", label: "P2P HELLO", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r3, label: "P2P IIH (TLV 240: Up)", at: 0, color: "#1c7ed6"}
  - {from: r3, to: r1, label: "P2P IIH (TLV 240: Up)", at: 0.9, color: "#1c7ed6"}
  - {from: r1, to: r3, label: "Purge r1–r3 pseudonode", at: 1.8, color: "#c92a2a"}
  - {path: [h1, r1, sw1, r3, h2], label: "h1 → h2 via LAN (metric 10)", at: 2.8, color: "#e8590c"}
```

**Predict.** Before switching `r1–r3` to `point-to-point`, predict how many active (not purged) pseudonode LSPs will remain in the LSDB, and which path `h1 → h2` will take — the shared LAN (`sw1`) or the direct `r1–r3` cable.

**Task 1.** Convert the direct `r1–r3` link to `point-to-point` on **both** `r1` and `r3` (`eth2` on each):

```on:r1
configure terminal
interface eth2
 isis network point-to-point
exit
end
```

```on:r3
configure terminal
interface eth2
 isis network point-to-point
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     isis network point-to-point
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet2
     isis network point-to-point
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect the LSDB on `r2` and `r1`, and test reachability and path selection from `h1`:

```on:r2
show isis database detail
```

```on:r1
show isis database
show ip route 192.168.2.0/24
```

```bash on:h1
ping -c 3 10.255.0.2
traceroute -n -q1 -w1 192.168.2.10
```

On `r1`, the old `r1–r3` pseudonode is now a purged 27-byte header, and only the LAN's pseudonode is active:

```text
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00             *    119   0x00000006  0x0926    1164    0/0/0
r1.91-00             *     27   0x00000003  0xf96d    (899)   0/0/0
r1.93-00             *     27   0x00000001  0xef77   (1170)   0/0/0
r2.00-00                   91   0x00000005  0x40e8     936    0/0/0
r2.99-00                   62   0x00000001  0xd052     887    0/0/0
r3.00-00                  119   0x00000006  0x76ad    1176    0/0/0
    6 LSPs
```

`r1` now reaches `r3` over two adjacencies of different kinds, and `show isis neighbor` shows both:

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r3                  eth1        2  Up            27       aac1.abf3.8854
 r2                  eth1        2  Up            28       aac1.ab66.c262
 r3                  eth2        2  Up            27       2020.2020.2020
```

On the LAN (`eth1`) `r3` is listed by its MAC address; on the converted cable (`eth2`) by the point-to-point placeholder `2020.2020.2020`. The route to `h2`'s subnet picks the LAN:

```text
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 20, best
  Last update 00:01:04 ago
  * 10.0.10.3, via eth1, weight 1
```

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.038 ms
 2  10.0.10.3  0.095 ms
 3  192.168.2.10  0.037 ms
```

Run **Traceroute h1 → h2** from **Tests** and open **Capture** on `r1–r3` with the **IS-IS** preset: frames on `r1–r3` are now `P2P HELLO` (`09:00:2b:00:00:05`) instead of `L2 HELLO` (`01:80:c2:00:00:15`).

### What happened

Converting `r1–r3` to `point-to-point` purged its redundant pseudonode LSP (the `r1.93-00` header with a countdown) and replaced it with a direct TLV 22 neighbor link (`0000.0000.0001.00 ↔ 0000.0000.0003.00`, metric `20`). Only one active pseudonode LSP remains — `r2.<cid>-00` for the true three-router LAN.

`h1 → h2` still crossed the shared LAN (`10.0.10.3`, metric `20`) because `r1` pays `10` to reach the pseudonode, `0` from the pseudonode to `r3`, and `10` for `192.168.2.0/24` — totalling `20`, beating the direct `r1–r3` link (`20 + 10 = 30`). That proves the pseudonode's zero-cost return edge in live forwarding.

> **Think about it:** What would happen if you accidentally configured `circuit-type point-to-point` on a real three-router broadcast switch (`sw1`)? How would RFC 5303's TLV 240 react when two different neighbors reply on the same interface?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-broadcast-dis-p2p-over-lan-frr
```

## Security lens

- Leaving two-router Ethernet links in `broadcast` mode exposes them to DIS hijacking if an unauthorized tap or switch port is ever inserted on the segment, and disables RFC 5303's three-way protection against unidirectional link attacks.
- Conversely, misconfiguring one end as `point-to-point` while the other stays `broadcast` silently tears down the adjacency because P2P Hellos (`09:00:2b:00:00:05`) and L2 LAN Hellos (`01:80:c2:00:00:15`) never interoperate.
- Notice it: `show isis interface` shows `broadcast` on a `/31` transit link or an unexpected extra pseudonode LSP in the LSDB.
- Stop it: enforce `point-to-point` via configuration templates on every two-router transit link and verify zero unexpected pseudonode LSPs in monitoring.

## Further consideration

1. Almost every inter-router optical link is physically point-to-point, yet Ethernet defaults to `broadcast`. What LSDB, SPF, and convergence penalties hit a 200-router backbone if `point-to-point` is forgotten on 300 transit links?
2. Why does a circuit-type mismatch (`point-to-point` vs `broadcast`) prevent an IS-IS adjacency from forming at all, even though both routers are on the same Ethernet cable and Internet Protocol (IP) subnet?

## Reference

- [RFC 5309 §3–§4](https://www.rfc-editor.org/rfc/rfc5309#section-3): Point-to-point operation over LAN — eliminating DIS and pseudonode LSPs
- [RFC 5303 §3](https://www.rfc-editor.org/rfc/rfc5303#section-3): Three-way handshake TLV 240 on point-to-point links
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis network point-to-point`
