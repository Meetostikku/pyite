# Why a shared LAN needs a DIS and a pseudonode

## Scenario

Three Level 2 routers share one Ethernet Local Area Network (LAN), `10.0.10.0/24`, through a Layer 2 bridge (`sw1`); all three run FRRouting (FRR). At startup, `r1` and `r3` already run Intermediate System to Intermediate System (IS-IS) on `10.0.10.0/24` and on a direct cable (`10.0.2.0/31`), both still at the Ethernet default of `broadcast`. `r2` has an Internet Protocol (IP) address on the LAN but does not run IS-IS yet; in this lab you join `r2` to the LAN and inspect the resulting full-mesh adjacencies and pseudonode.

| Node | Platform | Loopback | Network Entity Title (NET) | Shared LAN interface |
|------|----------|----------|-----|----------------------|
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.10.1/24` → sw1 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | `10.255.0.3/32` (`lo`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.10.3/24` → sw1 |
| `sw1` | Host (bridge) | — | — | `br0` bridging `eth1` (r1), `eth2` (r2), `eth3` (r3) |

## Concepts for this lab

This is the first lab in the broadcast LAN and Designated Intermediate System (DIS) series. For the full walkthrough, see the reading lesson `isis-reading-broadcast-dis`; everything you need for this lab is taught below.

**Why a shared LAN needs a pseudonode.** Picture ten routers plugged into one Ethernet switch. If every router advertised a separate link to all nine neighbors, the Link-State Database (LSDB) would hold `10 × 9 = 90` directed neighbor links for a single switch — growing quadratically as `N × (N − 1)` whenever routers join. IS-IS solves this by pretending the switch itself is a virtual router called a **pseudonode** (Request for Comments, RFC 1142 §3.6.7). One real router on the LAN — the **DIS** (§3.6.6) — speaks on the switch's behalf and originates one **pseudonode Link State Protocol Data Unit (LSP)** named `<DIS-SysID>.<Circuit-ID>-00` (a non-zero middle byte such as `.91` marks a pseudonode, whereas `.00` is always a real router LSP).

The pseudonode LSP lists every attached router at **metric `0`**, collapsing `N × (N − 1)` links into `2N` edges (`20` instead of `90` for ten routers). Each real router advertises its interface cost (`10`) *into* the pseudonode, and the pseudonode advertises `0` *back out*, so crossing from `r1` to `r3` costs `10 + 0 = 10` rather than `20`. During Shortest Path First (SPF), a router only trusts an edge if **both** sides list each other: `r1.00-00` must point to the pseudonode *and* the pseudonode LSP must list `r1.00`.

**LAN Hellos and TLV 6 neighbor verification.** On a broadcast LAN, routers do not send point-to-point (P2P) Hellos or RFC 5303 Type-Length-Value (TLV) 240. Instead, they multicast **LAN Intermediate System Hellos (LAN IIHs)** — PDU Type 15 to `01:80:c2:00:00:14` (*AllL1IS*) for Level 1, and PDU Type 16 to `01:80:c2:00:00:15` (*AllL2IS*) for Level 2.

Every LAN IIH carries two key fields: a `LAN ID` naming the `<DIS-SysID>.<Circuit-ID>` of the router the sender believes is DIS, and **TLV 6 (*IS Neighbors*)** listing the 6-byte Media Access Control (MAC) address — called the **Subnetwork Point of Attachment (SNPA)** — of every neighbor it has heard. Bring-up follows three quick states: `r2` starts in `Down`, moves to `Initializing` upon hearing `r1` and `r3`, and transitions to `Up` as soon as it sees its own MAC echoed inside each peer's TLV 6.

```figure
type: header
title: "Level 2 LAN Hello (IIH), carrying TLV 6"
fields:
  - {name: "Common Header", bytes: 8, about: "The 8 fixed bytes that start every IS-IS PDU: protocol discriminator 0x83, version, ID length, PDU type"}
  - {name: "Reserved", bits: 6, value: 0, about: "Unused, sent as zero"}
  - {name: "Circuit Type", bits: 2, about: "Levels the sender runs on this link: 1 Level 1, 2 Level 2, 3 both"}
  - {name: "Source ID", bits: 48, about: "System ID of the router sending this Hello"}
  - {name: "Holding Time", bits: 16, about: "Seconds a neighbor waits for the next Hello before declaring this router down"}
  - {name: "PDU Length", bits: 16, about: "Size of the whole PDU in bytes"}
  - {name: "Reserved ", bits: 1, value: 0, about: "Unused, sent as zero"}
  - {name: "Priority", bits: 7, about: "DIS election priority, 0 to 127; highest wins"}
  - {name: "LAN ID", bits: 56, highlight: true, about: "System ID of the DIS plus its circuit ID byte, as the sender sees it"}
  - {name: "TLVs", bytes: var, about: "Includes TLV 6, IS Neighbors: the MAC addresses this router has heard"}
```

**DIS election vs Open Shortest Path First (OSPF) DR/BDR.** Three design choices separate IS-IS from OSPF Designated Router (DR) / Backup Designated Router (BDR) election:

- **No backup DIS:** Every router on an IS-IS LAN forms a **full mesh of `Up` adjacencies** with every other router rather than stopping at `2-Way`. If the DIS dies, the remaining routers already have `Up` adjacencies with each other and simply elect a new DIS once the old one's holdtime expires.
- **Strictly pre-emptive:** Whichever router advertises the highest 7-bit priority (`0–127`, default `64`) takes over immediately; ties break on the highest 6-byte MAC address (SNPA), and even `priority 0` remains eligible if no higher router exists.
- **What you see in `show` output:** `show isis neighbor` lists every LAN peer in state `Up` with its MAC address under `SNPA`, `show isis interface` says whether this router `is DIS` on the LAN, and `show isis database detail` displays the pseudonode LSP with every attached router at `Metric: 0`.

**Why even two-router Ethernet links start in broadcast mode.** FRR, like most routers, defaults every Ethernet interface to `broadcast`, because an Ethernet port cannot tell whether a switch or a single cable is attached. That is why at startup the LSDB holds *two* pseudonode LSPs: one for the three-router switch `sw1` (`10.0.10.0/24`), and a second unnecessary one for the direct `r1–r3` cable (`10.0.2.0/31`). You will watch `r2` join the shared switch here, and later convert the direct cable to point-to-point.

## Before you start

- `isis-reading-broadcast-dis`: pseudonodes, TLV 6 LAN Hellos, DIS election, and periodic Complete Sequence Numbers PDUs (CSNPs).
- `isis-fundamentals-wide-metrics-steering-frr`: IS-IS Network Entity Titles (NETs), Level 2 LSPs, wide metrics, and hello padding.

## Joining the shared LAN and inspecting the pseudonode

```mermaid
flowchart TD
  r1 -->|metric 10| PN(("Pseudonode<br/>DIS.XX-00"))
  r2 -->|metric 10| PN
  r3 -->|metric 10| PN
  PN -.->|metric 0| r1
  PN -.->|metric 0| r2
  PN -.->|metric 0| r3
```

Look at `r3`'s starting LSDB before touching `r2`:

```on:r3
show isis database detail
```

Even with only `r1` and `r3` running IS-IS, you see **two** pseudonode LSPs, one for `10.0.10.0/24` and one for `10.0.2.0/31`, because both links are currently `broadcast`. Both are named after the router that won DIS on that link (with equal priorities, the one with the higher MAC address; in this run `r1`), plus a circuit ID byte. Each lists `r1` and `r3` at `Metric: 0`:

```text
r1.91-00                   51   0x00000001  0xb187    1153    0/0/0
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
r1.93-00                   51   0x00000001  0xa393    1129    0/0/0
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
```

In each header, `r1.91-00` identifies a **pseudonode** because the middle octet (`91`, the DIS's local Circuit ID for that interface) is non-zero (`00` would be `r1`'s own router LSP). There is no `*`, because `r1` originated it, not `r3`. `51` is the PDU length in bytes, `0x00000001` is the sequence number, `0xb187` is the checksum, `1153` is the remaining lifetime counting down from `1200 s`, and `0/0/0` is `ATT/P/OL`. Each `Extended Reachability` line is a TLV 22 return edge at `Metric: 0`. Containerlab gives every interface a random MAC address at deploy time, so your DIS (and the names) may differ.

<details class="deeper"><summary>Going deeper: OSPF DR/BDR vs IS-IS DIS and Linux bridge forwarding</summary>

| Property | OSPF DR / BDR | IS-IS DIS |
|---|---|---|
| **Backup coordinator** | Yes (BDR) | None |
| **Pre-emption** | Non-preemptive | Preemptive |
| **Priority 0** | Ineligible | Still eligible |
| **Tie-breaker** | Highest IPv4 Router ID | Highest MAC address (SNPA) |
| **Non-DR/DIS peering** | Stops at `2-Way` | Full mesh of `Up` adjacencies |
| **Network representation** | Type 2 Network Link State Advertisement (LSA) | Pseudonode LSP `<DIS>.<cid>-00` |

Institute of Electrical and Electronics Engineers (IEEE) 802.1D reserves `01:80:c2:00:00:00–0f` as non-forwarded link-local multicast. Because IS-IS LAN multicast addresses (`01:80:c2:00:00:14` for L1 and `01:80:c2:00:00:15` for L2) lie outside that range, standard Ethernet bridges such as `sw1` forward IS-IS LAN frames natively.

</details>

```show
title: LAN L2 Hellos across the shared broadcast segment (sw1)
text: After Task 1, Live mode animates real L2 LAN Hellos on r2–sw1. Simulate shows r2 joining the LAN and forming Up adjacencies with both r1 and r3.
live: {link: "r2:eth1", filter: "isis", match: "L2 HELLO", label: "L2 LAN IIH", color: "#1c7ed6"}
simulate:
  - {path: [r2, sw1, r1], label: "L2 LAN IIH (prio 64)", at: 0, color: "#1c7ed6"}
  - {path: [r2, sw1, r3], label: "L2 LAN IIH (prio 64)", at: 0.1, color: "#1c7ed6"}
  - {path: [r1, sw1, r2], label: "L2 LAN IIH (TLV 6: r2 MAC)", at: 1.0, color: "#2b8a3e"}
  - {path: [r3, sw1, r2], label: "L2 LAN IIH (TLV 6: r2 MAC)", at: 1.1, color: "#2b8a3e"}
```

**Predict.** Before configuring `r2`, predict how many `Up` adjacencies `r2` will form on `eth1`, what will change inside the shared LAN's pseudonode LSP, and what decides whether `r2` wins DIS at default priority `64`.

**Task 1.** On `r2` (FRR), enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, and `eth1` left at its default **broadcast** type with `no isis hello padding`:

```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 no isis hello padding
exit
router isis core
 net 49.0001.0000.0000.0002.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```

Inspect `r2`'s neighbors, `eth1` state, and the updated pseudonode LSP:

```on:r2
show isis neighbor
show isis interface eth1
show isis database detail
```

```vendors
ios-xe:
  cmd: |
    show isis neighbors
    show isis database detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-book/irs_s1.html
junos:
  cmd: show isis database detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
eos:
  cmd: |
    show isis neighbors
    show isis interface Ethernet1
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r1                  eth1        2  Up            28       aac1.abd6.f64b
 r3                  eth1        2  Up            28       aac1.abae.2977
```

`show isis neighbor` lists **both** `r1` and `r3` in state `Up` on `eth1`. On a broadcast circuit the `SNPA` column is the neighbor's real MAC address (`aac1.abd6.f64b`), learned from the source of its LAN Hellos: compare the `2020.2020.2020` placeholder FRR prints on point-to-point links. In `show isis database detail`, the shared LAN's pseudonode LSP now lists all three routers at `Metric: 0`:

```text
r1.91-00                   62   0x00000002  0x0f1c    1115    0/0/0
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
  Extended Reachability: 0000.0000.0002.00 (Metric: 0)
```

`show isis interface eth1` on `r2` ends its Level 2 block with `LAN Priority: 64, is not DIS` in this run: `r2` tied on priority and lost on MAC address.

### What happened

Because `eth1` stayed in `broadcast` mode, `r2` sent L2 LAN IIHs to `01:80:c2:00:00:15`. Both `r1` and `r3` echoed `r2`'s MAC in TLV 6, building a full mesh of `Up` adjacencies across all three routers. The elected DIS updated (or originated) the LAN's pseudonode LSP so Shortest Path First (SPF) sees a clean star of three `metric 10` edges into the pseudonode and three `metric 0` edges back out.

> **Think about it:** Because IS-IS already maintains a full mesh of `Up` adjacencies on a LAN, what happens to `r1–r3` peering if the DIS (`r2`) suddenly crashes?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-broadcast-dis-lan-dis-pseudonode-frr
```

Then continue with **Next lab ▶**.

## Security lens

- On a shared broadcast LAN, any host plugged into the switch can send unauthenticated L2 LAN IIHs to `01:80:c2:00:00:15` and join the IS-IS full mesh without needing an IP address.
- Because `priority 127` pre-empts immediately, a rogue device can hijack the DIS role and originate a malicious pseudonode LSP that drops legitimate neighbors from the LAN graph.
- Notice it: `show isis neighbor` or `show isis database detail` shows an unknown System ID or unexpected MAC address (`SNPA`) in the pseudonode LSP.
- Stop it: authenticate IS-IS Hellos and LSPs (RFC 5304), isolate router-to-router Virtual LANs (VLANs) from host ports, and use point-to-point links wherever only two routers meet.

## Further consideration

1. IS-IS chose a single pre-emptive DIS with no backup, whereas OSPF chose a non-preemptive DR plus a standby BDR. Compare failure recovery and transient churn when (a) the current DIS/DR crashes, and (b) a higher-priority router boots back up.
2. In OSPF, `priority 0` disqualifies a router from ever becoming DR, whereas in IS-IS `priority 0` still wins if every neighbor is down or also `priority 0`. How do operators keep an edge router from becoming DIS on a shared Internet Exchange Point (IXP) VLAN?

## Reference

- [RFC 1142 §3.6.6–§3.6.7](https://www.rfc-editor.org/rfc/rfc1142#section-3.6.6): Definitions of Designated Intermediate System (DIS) and Pseudonode
- [RFC 1142 §8.4](https://www.rfc-editor.org/rfc/rfc1142#section-8.4): Broadcast LAN IIH procedures and TLV 6 neighbor verification
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): Broadcast circuit defaults and `show isis interface`
