# Advertising locators, End, and End.X SIDs in IS-IS

## Scenario

All four routers (`r1`–`r4`) now have their Segment Routing over IPv6 (SRv6) locator `MAIN` configured in Zebra, but none of them know each other's `/48` prefixes yet. In this lab you bind Intermediate System to Intermediate System (IS-IS) to `MAIN` so every router floods its locator, allocates `End` and `End.X` Segment Identifiers (SIDs), and programs local forwarding instructions in Linux.

| Node | Role | SRv6 locator | Active IS-IS neighbor links |
|------|------|--------------|-----------------------------|
| `r1` | West edge | `fc00:0:1::/48` | `eth1` → `r2` (m10), `eth2` → `r3` (m20) |
| `r2` | North transit | `fc00:0:2::/48` | `eth1` → `r1` (m10), `eth2` → `r4` (m10), `eth3` → `r3` (m50) |
| `r3` | South transit | `fc00:0:3::/48` | `eth1` → `r1` (m20), `eth2` → `r4` (m20), `eth3` → `r2` (m50) |
| `r4` | East edge | `fc00:0:4::/48` | `eth1` → `r2` (m10), `eth2` → `r3` (m20) |

## Concepts for this lab

The previous lab carved out each router's `32/16/16/0` locator pool in Zebra (`fc00:0:<i>::/48`). This lab turns on the IS-IS control plane that floods those locators and programs local SID actions into the kernel; for the full wire-level walkthrough, see `srv6-reading-sids-and-srh`.

### IS-IS SRv6 advertisements (RFC 9352)

A plain Internet Protocol version 6 (IPv6) prefix in IS-IS — IPv6 Reachability Type-Length-Value (TLV) 236 — says only "this subnet lives on `r2`." Request for Comments (RFC) 9352 adds four advertisements inside each router's Link-State Packet (LSP):

- **SRv6 Capabilities (sub-TLV 25 in Router Capability TLV 242, RFC 9352 §2):** announces router-wide SRv6 support and capability flags (such as the O-flag for Operations, Administration, and Maintenance, OAM).
- **SRv6 Node Maximum SID Depth (MSD) (sub-TLV 23 in TLV 242, RFC 8491 / RFC 9352 §4):** advertises how deep a Segment Routing Header (SRH) the node can parse or push — types 41 (`SRH Max SL`), 42 (`SRH Max End Pop`), 44 (`SRH Max H.Encaps`), and 45 (`SRH Max End D`).
- **SRv6 Locator (TLV 27, RFC 9352 §7):** advertises the `/48` locator, metric, and algorithm (`0: SPF`, Shortest Path First). Nested inside it are the **SRv6 End SID sub-TLV (Type 5)** carrying the node SID (`fc00:0:2::`) and the **SID Structure sub-sub-TLV (Type 1)** announcing `32 / 16 / 16 / 0`.
- **SRv6 End.X SID (sub-TLV 43 in Extended IS Reachability TLV 22, RFC 9352 §8.1):** attached to each neighbor link, carrying one adjacency SID plus flags (`B` Backup, `S` Set, `P` Persistent), `Weight`, `Algorithm`, and SID Structure.

Every router also echoes its locator in standard **IPv6 Reachability TLV 236** (RFC 9352 §7.1), so even a legacy IPv6 router that ignores TLV 27 installs `fc00:0:2::/48` and forwards SRv6 packets toward `r2`.

```figure
type: header
title: IS-IS SRv6 Locator TLV, Type 27 (RFC 9352 §7.1), one locator entry
fields:
  - {name: Type, bits: 8, value: 27, about: "27 means SRv6 Locator"}
  - {name: Length, bits: 8, about: "Length of the rest of the TLV in bytes"}
  - {name: Reserved, bits: 4, about: "Sent as 0"}
  - {name: MT ID, bits: 12, about: "Multi-Topology Identifier"}
  - {name: Metric, bits: 32, about: "Cost to reach the locator"}
  - {name: D flag, short: D, bits: 1, about: "Set when the locator was leaked from Level 2 into Level 1"}
  - {name: Reserved flags, short: Rsv, bits: 7, about: "Sent as 0"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 means shortest path first"}
  - {name: Loc Size, bits: 8, value: 48, highlight: true, about: "Locator prefix length in bits"}
  - {name: Locator, bits: var, about: "The locator prefix, such as fc00:0:2::"}
  - {name: Sub-TLV-Len, bits: 8, about: "Length of the sub-TLVs in bytes"}
  - {name: Sub-TLVs, bits: var, about: "Such as the SRv6 End SID sub-TLV"}
```

```figure
type: header
title: SRv6 End SID sub-TLV, Type 5 (RFC 9352 §7.2)
fields:
  - {name: Type, bits: 8, value: 5, about: "5 means SRv6 End SID"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Flags, bits: 8, about: "Unused; sent as 0"}
  - {name: Endpoint Behavior, bits: 16, about: "Which behavior the SID runs, such as End"}
  - {name: SID, bits: 128, value: "fc00:0:2::", highlight: true, about: "The 128-bit End SID"}
  - {name: Sub-Sub-TLV-Len, bits: 8, about: "Length of the sub-sub-TLVs in bytes"}
  - {name: Sub-Sub-TLVs, bits: var, about: "Such as the SID Structure"}
```

```figure
type: header
title: SRv6 SID Structure sub-sub-TLV, Type 1 (RFC 9352 §9)
fields:
  - {name: Type, bits: 8, value: 1, about: "1 means SID Structure"}
  - {name: Length, bits: 8, value: 4, about: "Length of the rest in bytes"}
  - {name: Locator Block Length, short: LBL, bits: 8, value: 32, about: "Bits in the Locator Block"}
  - {name: Locator Node Length, short: LNL, bits: 8, value: 16, about: "Bits in the Locator Node"}
  - {name: Function Length, short: FL, bits: 8, value: 16, about: "Bits in the Function"}
  - {name: Argument Length, short: AL, bits: 8, value: 0, about: "Bits in the Argument"}
```

### `End` vs `End.X` and Linux `seg6local` routes

When IS-IS binds to `locator MAIN`, it requests two local SID types from Zebra and installs them into the Linux IPv6 Forwarding Information Base (FIB) as `seg6local` routes:

- **`End` (Endpoint, RFC 8986 §4.1):** bound to the router itself (`fc00:0:3::` on `r3`). When a packet hits it, the kernel decrements `Segments Left`, copies the next SID into the IPv6 destination address, and forwards using the normal IPv6 FIB — the SRv6 counterpart of a Node-SID.
- **`End.X` (Endpoint with Layer 3 cross-connect, RFC 8986 §4.2):** bound to one specific active neighbor link (such as `fc00:0:2:2::` on `r2` out `eth3` to `r3`). Matching a packet advances the SID and forces it out that link, **bypassing the IPv6 FIB** — the counterpart of an Adjacency-SID.

### Reading the `show` output in this lab

- **`show segment-routing srv6 sid`:** lists every local SID (`SID`), its RFC 8986 opcode (`Behavior`), which link or table it binds to (`Context`), the requesting daemon (`Daemon/Instance`: `isis(0)`), its `Locator` (`MAIN`), and `AllocationType` (`dynamic` vs `explicit`).
- **`ip -6 route show` (Linux kernel FIB):** remote locators appear as plain `/48` IPv6 routes (`via fe80::... dev eth1 proto isis`), while your own `End` SID appears as a `/128` `encap seg6local action End dev lo proto isis` entry (`nhid` is Linux's internal nexthop object ID).

## Before you start

- `srv6-locators-sids-locator`: SRv6 locator `MAIN` (`fc00:0:<i>::/48`, 32/16/16) configured in Zebra on `r1`–`r4`.

## How IS-IS floods SRv6 locators and SIDs

In FRRouting (FRR), you must set `interface lo` under `router isis ... segment-routing srv6`. Without it, FRR tries to attach the local `End` `seg6local` route to a dummy interface named `sr0` that does not exist, and the kernel silently skips installing it.

```show
title: IS-IS floods SRv6 Locator TLV 27 and End.X sub-TLV 43
text: Simulate shows each router flooding its updated LSP with TLV 27. After Task 1, Live mode animates real IS-IS LSP and CSNP traffic on r1–r2.
live: {link: "r1:eth1", filter: "isis", match: "LSP|CSNP|PSNP", label: "IS-IS LSP/CSNP", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "LSP (TLV 27 fc00:0:1::/48)", at: 0, color: "#2b8a3e"}
  - {from: r1, to: r3, label: "LSP (TLV 27 fc00:0:1::/48)", at: 0.1, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "LSP (TLV 27 + 3x End.X)", at: 1.0, color: "#1c7ed6"}
  - {from: r2, to: r4, label: "LSP (TLV 27 + 3x End.X)", at: 1.1, color: "#1c7ed6"}
  - {from: r3, to: r1, label: "LSP (TLV 27 + 3x End.X)", at: 1.8, color: "#1c7ed6"}
  - {from: r4, to: r2, label: "LSP (TLV 27 fc00:0:4::/48)", at: 2.5, color: "#2b8a3e"}
```

**Predict.** Once IS-IS SRv6 is enabled on all four routers, how many `End.X` SIDs will `r1` allocate versus `r2`? (Count each router's active IS-IS neighbor links.)

**Task 1.** Enable `segment-routing srv6` with `locator MAIN` and `interface lo` under `router isis core` on `r1`, `r2`, `r3`, and `r4`.

```on:r1
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     address-family ipv6 unicast
      segment-routing srv6
       locator MAIN
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

Repeat the exact same block on `r2`, `r3`, and `r4`:

```on:r2
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```on:r3
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```on:r4
configure terminal
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

Inspect the IS-IS SRv6 node table, `r2`'s LSP and local SIDs, and `r3`'s Linux kernel FIB:

```on:r1
show isis segment-routing srv6 node
show ipv6 route isis
```

```on:r2
show segment-routing srv6 sid
show isis database detail r2.00-00
```

```vendors
ios-xr:
  cmd: |
    show segment-routing srv6 sid
    show isis database verbose r2.00-00
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
junos:
  cmd: show isis database r2.00-00 extensive
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
```

```bash on:r3
ip -6 route show | grep -E "fc00|seg6"
```

On `r2`, you will see one `End` SID (`fc00:0:2::`) and three dynamic `End.X` SIDs:

```text
 SID           Behavior    Context             Daemon/Instance    Locator    AllocationType
 ------------------------  ------------------  -----------------  ---------  ----------------
 fc00:0:2::    End         -                   isis(0)            MAIN       dynamic
 fc00:0:2:1::  End.X       Interface 'eth2'    isis(0)            MAIN       dynamic
 fc00:0:2:2::  End.X       Interface 'eth3'    isis(0)            MAIN       dynamic
 fc00:0:2:3::  End.X       Interface 'eth1'    isis(0)            MAIN       dynamic
```

Inside `r2.00-00` from `show isis database detail r2.00-00`:

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 50)
    SRv6 End.X SID: fc00:0:2:2::, Algorithm: SPF, Weight: 0, Endpoint Behavior: End.X, Flags: B:0, S:0, P:0
        SRv6 SID Structure Locator Block length: 32, Locator Node length: 16, Function length: 16, Argument length: 0,
  SRv6 Locator: fc00:0:2::/48 (Metric: 0) standard
    Sub-TLVs:
      SRv6 End SID Endpoint Behavior: End, SID value: fc00:0:2::
```

And in `r3`'s Linux kernel, remote locators are plain `/48` IPv6 routes while `r3`'s own `End` SID is a `/128` `seg6local` instruction:

```text
fc00:0:1::/48 nhid 24 via fe80::... dev eth1 proto isis metric 20 pref medium
fc00:0:3:: nhid 38  encap seg6local action End dev lo proto isis metric 20 pref medium
fc00:0:4::/48 nhid 25 via fe80::... dev eth2 proto isis metric 20 pref medium
```

### What happened

`r1` allocated two `End.X` SIDs (for `eth1` and `eth2`, since `eth3` to `h1` is passive) while `r2` allocated three (including the metric-50 `r2–r3` cross-link on `eth3`). Every router flooded TLV 27 and TLV 236, so `r1` installed ordinary `/48` IPv6 routes for `fc00:0:2::/48`, `fc00:0:3::/48`, and `fc00:0:4::/48` with zero Multiprotocol Label Switching (MPLS) tables anywhere. On `r3`, `interface lo` allowed Zebra to install `fc00:0:3::` as a kernel `seg6local action End` entry.

<details class="deeper"><summary>Going deeper: FRR 10.4 and Linux 6.8 implementation notes</summary>

- **IS-IS `End` kernel interface:** FRR requires explicit `interface lo` under `router isis ... segment-routing srv6`. Without it, FRR tries to install `seg6local action End` on dummy device `sr0` and silently fails if `sr0` does not exist.
- **Dynamic `End.X` with link-local `nh6`:** FRR IS-IS advertises `End.X` in TLV 22 sub-TLV 43 and installs `seg6local action End.X nh6 fe80::... dev ethX`. In Linux 6.8, `seg6_local` looks up `nh6` with `oif = 0`, so link-local `fe80::` next hops fail lookup and drop packets; global `nh6` addresses work.
- **Dual TLV 27 + TLV 236 advertisement:** FRR advertises each locator in both TLV 27 and IPv6 Reachability TLV 236 (metric 0), matching RFC 9352 §7.1 for mixed SRv6/legacy IPv6 cores.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-locators-sids-isis-sids
```

## Security lens

- An attacker who joins an unauthenticated IS-IS link can inject a forged TLV 27 for another router's locator (`fc00:0:3::/48`) and attract SRv6 traffic toward themselves.
- Notice it: `show isis database detail` shows two routers originating the same locator prefix, or `show ipv6 route fc00:0:3::/48` points out an unexpected interface.
- Stop it: authenticate IS-IS adjacencies (RFC 5310 HMAC-SHA, covered in the IS-IS security labs) and mark host-facing interfaces `passive` so hosts cannot form adjacencies.

## Further consideration

1. Suppose `r2` hosts 1,000 service SIDs inside `fc00:0:2::/48`. How many IPv6 routes does `r1` need to reach all 1,000 of them, and how does that compare to Label Distribution Protocol (LDP) label state?
2. Why does RFC 9352 §7.1 advertise an SRv6 locator in standard IPv6 Reachability TLV 236 alongside TLV 27, and how does that let an operator deploy SRv6 edge-to-edge across legacy IPv6 core routers?

## Reference

- [RFC 8491](https://www.rfc-editor.org/rfc/rfc8491): Signaling Maximum SID Depth (MSD) using IS-IS (Node MSD sub-TLV 23)
- [RFC 8986 §4.1–§4.2](https://www.rfc-editor.org/rfc/rfc8986#section-4.1): `End` and `End.X` endpoint behaviors
- [RFC 9352 §2, §4, §7–§9](https://www.rfc-editor.org/rfc/rfc9352#section-7): IS-IS extensions for SRv6 — Capabilities sub-TLV 25, SRv6 MSD types 41/42/44/45, Locator TLV 27, End SID sub-TLV 5, End.X SID sub-TLV 43, and SID Structure sub-sub-TLV 1
- [FRRouting 10.4 IS-IS SRv6 Documentation](https://docs.frrouting.org/en/latest/isisd.html): `segment-routing srv6`, `locator`, and `interface lo`
