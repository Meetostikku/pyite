# Controlling Penultimate-Hop Popping: P and E flags

## Scenario

End-to-end forwarding between Site A (`h1`) and Site B (`h2`) now works over Segment Routing over Multiprotocol Label Switching (SR-MPLS) Node Segment Identifiers (Node-SIDs) `16005` and `16001`. With the default Intermediate System to Intermediate System (IS-IS) flags, the penultimate routers (`r3` and `r2`) strip the Multiprotocol Label Switching (MPLS) header one hop early. In this lab you override that behavior on both edges — using Explicit-Null (`label 0`) toward `r5` and Ultimate-Hop Popping (UHP) toward `r1` — and watch both on the wire.

| Node | Role | Loopback | Node-SID | Target final-hop behavior |
|------|------|----------|----------|---------------------------|
| `r1` | Provider Edge (PE) | 10.255.0.1/32 | `16001` | `no-php-flag` (`P=1, E=0`): `r2` keeps `16001`, `r1` pops locally |
| `r2` | Core (P, penultimate for `r1`) | 10.255.0.2/32 | `16002` | Swaps `16001 → 16001` toward `r1` |
| `r3` | Core (P, penultimate for `r5`) | 10.255.0.3/32 | `16003` | Swaps `16005 → 0` (Explicit-Null) toward `r5` |
| `r5` | Provider Edge (PE) | 10.255.0.5/32 | `16005` | `explicit-null` (`P=1, E=1`): receives label `0` |

## Before you start

- `srmpls-reading-sids-and-igp`: MPLS shim header Traffic Class bits, reserved labels (`0`, `2`, `3`), and Prefix-SID `P`/`E` flags.
- `srmpls-segment-routing-prefix-node-sids`: Node-SIDs `16001–16005` and global label switching across the core.

## Concepts for this lab

In the previous lab every router advertised its loopback with default Prefix-SID flags (`P=0, E=0`), so penultimate routers `r3` and `r2` popped the label (`implicit-null`) one hop before the egress router (`srmpls-reading-sids-and-igp` covers all Prefix-SID flags in full). This lab teaches how the prefix originator overrides that default to keep an MPLS header intact on the final link.

**Why PHP exists — and why popping early can hurt.** Penultimate Hop Popping (PHP) was invented to save the egress router a double lookup: if `r3` removes label `16005` before sending the packet to `r5`, `r5` receives bare Internet Protocol (IP) and performs only one IP Forwarding Information Base (FIB) lookup. The cost is losing the 4-byte MPLS shim header on the final link (`r3–r5`), which erases its 3-bit **Traffic Class (TC)** field (shown as `Exp` in Wireshark). In networks running Differentiated Services (DiffServ) Pipe or Uniform tunneling (Request for Comments, RFC 3270), Quality of Service (QoS) queues on `r3–r5` classify packets by MPLS TC bits rather than inner IP Differentiated Services Code Point (DSCP) bits. Early popping strips those markings and prevents egress per-label accounting and Operations, Administration, and Maintenance (OAM) checks.

**Reserved MPLS labels and the `P` / `E` flags.** RFC 3032 §2.1 reserves special-purpose labels `0` (IPv4 Explicit-Null), `2` (IPv6 Explicit-Null), and `3` (Implicit-Null, a control-plane signal that means "pop" and never appears on the wire). RFC 8667 §2.1.1.3 and RFC 8660 §2.10.2 let the prefix originator instruct every penultimate router which action to take using two bits in Prefix-SID sub-Type-Length-Value (sub-TLV) 3:

```mermaid
flowchart TD
  CheckP{"Originator P flag<br/>(No-PHP)"}
  CheckP -->|"P = 0 (E ignored)"| PHP["Penultimate POP<br/>(implicit-null, bare IP on wire)"]
  CheckP -->|"P = 1"| CheckE{"Originator E flag<br/>(Explicit-Null)"}
  CheckE -->|"E = 1"| ExpNull["Penultimate SWAP -> Label 0<br/>(IPv4 Explicit-Null, TC preserved)"]
  CheckE -->|"E = 0"| UHP["Penultimate SWAP -> Node-SID<br/>(UHP: egress pops via lo)"]
```

| `P` (No-PHP) | `E` (Explicit-Null) | Free Range Routing (FRR) keyword | Penultimate hop (`r3` / `r2`) action | Egress Label Forwarding Information Base (LFIB) |
|--------------|---------------------|----------------------------------|--------------------------------------|-------------------------------------------------|
| `0` | `0` (or `1`, ignored) | *(default)* | **Pop** (`implicit-null`, reserved label `3`, never sent on wire) | None needed — receives bare IP |
| `1` | `1` | `explicit-null` | **Swap** Node-SID → label **`0`** (IPv4 Explicit-Null, RFC 3032 §2.1; label `2` for IPv6) | None needed — kernel pops label `0` automatically |
| `1` | `0` | `no-php-flag` | **Swap** Node-SID → **Node-SID** (Ultimate-Hop Popping, UHP) | Local **Pop** entry (`16001 → lo`) |

**Comparing Explicit-Null vs No-PHP in `show` output.** Two rules govern these flags. First, when `P=0`, the `E` flag is **ignored** per RFC 8667 §2.1.1.3, so Explicit-Null always sets both `P=1` and `E=1` (`Flags: NODE NO-PHP EXPLICIT-NULL` in `show isis database detail`). Second, the two non-PHP modes trade egress state for label identity:

- **`explicit-null` (`r5`):** `r3`'s LFIB changes `16005` from `implicit-null` to `IPv4 Explicit Null`. Packets cross `r3–r5` carrying `Label: 0` with TC bits intact, and `r5` needs no extra LFIB entry because the Linux MPLS stack pops label `0` automatically.
- **`no-php-flag` (`r1`):** `r2`'s LFIB changes `16001` from `implicit-null` to `16001`, delivering the original Node-SID all the way to `r1`. In return, `r1` installs a local pop entry (`Inbound Label: 16001`, `Nexthop: lo`, `Outbound Label: -`) and performs one extra MPLS lookup (decrementing Time to Live, TTL, by one more) so it can identify the exact SID that delivered the packet.

## Why keep a label on the final hop?

In this lab you test both non-PHP modes side by side: `explicit-null` on `r5` so forward `h1 → h2` packets cross `r3–r5` carrying label `0`, and `no-php-flag` on `r1` so return `h2 → h1` packets arrive at `r1` still carrying `16001`.

```show
title: Explicit-Null (label 0) on r3–r5 and No-PHP (label 16001) on r2–r1
text: After Tasks 1 and 2, forward traffic crosses r3–r5 with MPLS label 0 while return traffic reaches r1 still carrying label 16001. Live mode captures MPLS frames on r3–r5 during Steady ping h1 → h2.
live: {link: "r3:eth2", filter: "mpls", match: "Echo", label: "MPLS 0 / 16001", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "PUSH 16005", at: 0, color: "#e8590c"}
  - {from: r2, to: r3, label: "SWAP 16005→16005", at: 0.7, color: "#e8590c"}
  - {from: r3, to: r5, label: "SWAP 16005→0 (Exp-Null)", at: 1.4, color: "#2b8a3e"}
  - {from: r5, to: r3, label: "PUSH 16001", at: 2.5, color: "#c2255c"}
  - {from: r3, to: r2, label: "SWAP 16001→16001", at: 3.2, color: "#c2255c"}
  - {from: r2, to: r1, label: "KEEP 16001 (No-PHP)", at: 3.9, color: "#2b8a3e"}
```

**Predict.** After you add `explicit-null` on `r5` and `no-php-flag` on `r1`, which router's LFIB will show `IPv4 Explicit Null`, which router will gain a new local LFIB entry pointing to `lo`, and will `r3–r5` now show MPLS frames in **Capture** for `h1 → h2` echo requests?

**Task 1.** On `r5`, add `explicit-null` to its Node-SID advertisement:

```on:r5
configure terminal
router isis core
 segment-routing prefix 10.255.0.5/32 index 5 explicit-null
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface Loopback0
      address-family ipv4 unicast
       prefix-sid index 5 explicit-null
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
junos:
  cmd: |
    set protocols isis source-packet-routing explicit-null
  doc: https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis
```

**Task 2.** On `r1`, add `no-php-flag` to its Node-SID advertisement:

```on:r1
configure terminal
router isis core
 segment-routing prefix 10.255.0.1/32 index 1 no-php-flag
exit
end
```

Inspect the updated Prefix-SID flags in the Link-State Database (LSDB) and the resulting LFIB changes on `r3`, `r2`, and `r1`:

```on:r3
show isis database detail r5.00-00
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show isis database verbose r5.00-00
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r2
show mpls table
```

```on:r1
show mpls table
```

On `r3`, `r5.00-00` now advertises `Flags: NODE NO-PHP EXPLICIT-NULL`, and `16005` swaps to `IPv4 Explicit Null` (label `0`):

```text
--- r3 ---
 Inbound Label  Type        Nexthop   Outbound Label
 ---------------------------------------------------------
 16005          SR (IS-IS)  10.0.4.1  IPv4 Explicit Null

--- r2 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 16001          SR (IS-IS)  10.0.1.0  16001

--- r1 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 16001          SR (IS-IS)  lo        -
```

Start **Steady ping h1 → h2 (30 s)** from **Tests**, open **Capture** on `r3–r5` with the **MPLS** preset, and expand an echo request (`192.168.1.10 → 192.168.2.10`):

```text
MultiProtocol Label Switching Header, Label: 0 (IPv4 Explicit-Null), Exp: 0, S: 1, TTL: 61
    0000 0000 0000 0000 0000 .... .... .... = MPLS Label: IPv4 Explicit-Null (0)
```

On `r1–r2`, expand an echo reply (`192.168.2.10 → 192.168.1.10`) and confirm `MPLS Label: 16001` arrives intact at `r1` before `r1` pops it via `lo`.

### What happened

Setting `explicit-null` on `r5` flipped both `P` and `E` in `r5.00-00`'s Prefix-SID sub-TLV, so `r3`'s LFIB changed `16005` from `implicit-null` to `IPv4 Explicit Null` (label `0`). In the packet capture on `r3–r5`, `Label: 0` confirms the shim survived the last hop, `Exp: 0` carries the 3-bit TC field, `S: 1` marks Bottom of Stack (IPv4 follows immediately), and `TTL: 61` shows three hops decremented (`r1`, `r2`, `r3`).

Setting `no-php-flag` on `r1` flipped only `P` (`P=1, E=0`), so `r2` kept `16001` intact (`16001 → 16001`) on `r2–r1`, while `r1` installed `16001` with **`Nexthop: lo`** and **`Outbound Label: -`** (local termination: pop the label and deliver the inner IPv4 packet to `r1`'s routing table).

<details class="deeper"><summary>Going deeper: egress TTL decrement and multi-algorithm visibility</summary>

Notice that `h1`'s ping replies drop from `ttl=60` to `ttl=59`: the extra local MPLS pop lookup on `r1` decrements Time to Live (TTL) once more than PHP did. Keeping the actual Node-SID (`no-php-flag`) also matters when one router advertises multiple Prefix-SIDs (for example, Algorithm 0 shortest path plus a low-latency Flexible Algorithm): `explicit-null` collapses both into label `0` on the last link, whereas `no-php-flag` preserves which SID delivered the packet for egress accounting.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-segment-routing-php-flags
```

## Security lens

- Under PHP, QoS and DiffServ markings carried in MPLS TC bits disappear on the last hop, letting high-priority traffic lose protection or untrusted IP Differentiated Services Code Point (DSCP) markings bleed into egress queues.
- Under `no-php-flag`, an egress router installs a local pop entry for its own Node-SID; if an untrusted interface accepts labeled MPLS frames, an attacker can send packets with label `16001` directly to `r1` to reach internal routes.
- Notice it: `show isis database detail` shows unexpected `NO-PHP` or `EXPLICIT-NULL` flags, and `show mpls table` on the egress router lists `lo` pop entries.
- Stop it: standardize `explicit-null` or `no-php-flag` across the domain where Pipe-model QoS or egress accounting is required, and disable MPLS ingress on all edge/customer interfaces.

## Further consideration

1. **Multi-algorithm visibility:** Suppose `r5` advertises two different Prefix-SIDs (one for Algorithm 0 shortest path and another for a low-latency Flexible Algorithm). Why does `no-php-flag` preserve information on `r5` that `explicit-null` loses?
2. **Hardware cost of UHP vs PHP:** Why did early MPLS routers invent Penultimate-Hop Popping in the first place, and why do modern carrier networks increasingly turn on `explicit-null` or `no-php-flag` anyway?

## Reference

- [RFC 8667 §2.1.1.3](https://www.rfc-editor.org/rfc/rfc8667#section-2.1.1.3): IS-IS Prefix-SID `P` (No-PHP) and `E` (Explicit-Null) flags
- [RFC 8660 §2.10.2](https://www.rfc-editor.org/rfc/rfc8660#section-2.10.2): Outgoing label for the NEXT operation on Global SIDs (PHP, Explicit-Null, and Ultimate-Hop Popping)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): IPv4 Explicit-Null reserved label `0`
- [RFC 3270](https://www.rfc-editor.org/rfc/rfc3270): MPLS support of Differentiated Services (Pipe and Uniform models)
- [FRR IS-IS Segment Routing documentation](https://docs.frrouting.org/en/latest/isisd.html#segment-routing): `explicit-null` and `no-php-flag`
