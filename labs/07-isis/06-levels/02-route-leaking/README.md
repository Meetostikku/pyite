# Fixing suboptimal exits with L2→L1 route leaking (RFC 5302)

## Scenario

`r2` and `r3` are now running as Level 1/Level 2 (L1/L2) border routers between Area `49.0001` and the Level 2 backbone (`49.0002`). Because `r1` only has an Attached (ATT) bit default route (`0.0.0.0/0`), outbound traffic `h1 → h2` takes the expensive north Wide Area Network (WAN) via `r2` (cost `120`), while return traffic `h2 → h1` uses `r3`'s fast fiber (cost `40`). In this lab you leak `192.168.2.0/24` and `10.255.0.4/32` from L2 into L1 on both borders so `r1` picks the true shortest path without creating an inter-level routing loop.

| Node | Platform | Role | L1 cost from `r1` | L2 cost to `192.168.2.0/24` |
|------|----------|------|-------------------|-----------------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | L1 (`49.0001`) | `0` | — |
| `r2` | SR Linux | L1/L2 border | `10` | `110` (`100 + 10`) |
| `r3` | SR Linux | L1/L2 border | `20` | `20` (`10 + 10`) |
| `r4` | FRRouting (FRR) | L2 (`49.0002`) | — | `10` (local `eth3`) |

## Concepts for this lab

In the previous lab (`isis-levels-levels-and-att-bit`, and reading lesson `isis-reading-levels-hierarchy`), both L1/L2 borders set `ATT = 1`, which caused `r1` to send outbound traffic over its nearest exit (`r2`, total cost `120`) instead of the fast fiber via `r3` (total cost `40`). This lab fixes that suboptimal exit with **Request for Comments (RFC) 5302 L2→L1 route leaking** and its **Up/Down bit** loop-prevention rule.

**L2→L1 route leaking with true cumulative metrics.** Before RFC 5302, multi-homed Level 1 areas had no way to avoid suboptimal exits whenever the nearest L1 border sat behind a slow backbone link. RFC 5302 solves this without flooding the entire backbone into Area `49.0001`: you select specific L2 prefixes (`192.168.2.0/24` and `10.255.0.4/32`) and leak them into Level 1 inside **Type-Length-Value (TLV) 135** carrying each border's true cumulative L2 cost:
- `r2` reaches `192.168.2.0/24` across its metric-100 WAN plus `r4`'s metric-10 Local Area Network (LAN), so `r2` leaks `192.168.2.0/24` into L1 at **metric `110`**.
- `r3` reaches `192.168.2.0/24` across its metric-10 fiber plus `r4`'s metric-10 LAN, so `r3` leaks `192.168.2.0/24` into L1 at **metric `20`**.

On `r1`, longest-prefix match prefers the leaked `/24` over the ATT-bit `0.0.0.0/0` (which remains in the table for any unleaked remote destinations). Level 1 Shortest Path First (SPF) then adds `r1`'s local L1 link cost to each border's advertised metric — `10 + 110 = 120` via `r2` vs `20 + 20 = 40` via `r3` — and installs `r3` as the best next hop.

**The Up/Down bit prevents inter-level loops.** Leaking routes downward introduces a subtle loop hazard whenever two borders share an L1 area. Because `r2` and `r3` are both in Area `49.0001`, `r2` hears `r3`'s leaked L1 route (`192.168.2.0/24` at metric `20`) through `r1` at a total L1 cost of `10 + 20 + 20 = 50` — cheaper than `r2`'s own L2 cost of `110`. Without loop prevention, automatic L1→L2 propagation would make `r2` re-advertise `r3`'s L1 route right back up into Level 2, telling `r4` that `r2` has a shorter path to `r4`'s own LAN!

**RFC 5302 §2–§3** blocks that loop with the **Up/Down bit** (bit 7, the top bit of TLV 135's control byte): any prefix leaked from L2 to L1 **MUST** carry `up-down = 1` (accompanied by RFC 7794's `readvertisement-flag` on SR Linux). Every L1/L2 router is strictly forbidden from advertising an `up-down = 1` prefix back up into Level 2. In `show` output on `r1`, `info from state ... level 1 link-state-database` prints `up-down true` alongside `metric 20` on `r3`'s leaked entry, while `show isis database detail` on `r4` confirms `192.168.2.0/24` never bounces back into `r2.00-00`.

```figure
type: header
title: "TLV 135 Extended IP Reachability (RFC 5305 §4), a prefix leaked from Level 2 into Level 1"
fields:
  - {name: "Type", bits: 8, value: "135"}
  - {name: "Length", bits: 8, about: "Bytes of value that follow; the prefix entry below can repeat"}
  - {name: "Metric", bits: 32, about: "Cost to reach the prefix"}
  - {name: "Up/Down", bits: 1, value: 1, highlight: true, about: "Set when the prefix was leaked down from Level 2 into Level 1"}
  - {name: "Sub-TLV Present", bits: 1, about: "Set when sub-TLVs follow the prefix"}
  - {name: "Prefix Length", bits: 6, about: "Number of bits in the prefix"}
  - {name: "Prefix", bytes: "0-4", about: "Just enough bytes to hold the prefix length"}
  - {name: "Sub-TLVs Length", bits: 8, about: "Present only when Sub-TLV Present is 1"}
  - {name: "Sub-TLVs", bytes: var, about: "Optional extra attributes of the prefix"}
```

## Before you start

- `isis-reading-levels-hierarchy`: RFC 5302 route leaking and the Up/Down bit.
- `isis-levels-levels-and-att-bit`: L1/L2 border routers, the ATT bit, and suboptimal exits.

## Configuring L2→L1 route leaking on r2 and r3

Here is the leaked TLV 135 entry you will verify inside `r3`'s Level 1 Link State Protocol Data Unit (LSP):

```text
prefix 192.168.2.0/24 {
    up-down true
    metric 20
}
```

<details class="deeper"><summary>Going deeper: SR Linux export-policy dual-direction rule and RFC 7794 R-flag</summary>

Once you attach an `export-policy` to an SR Linux Intermediate System to Intermediate System (IS-IS) instance, SR Linux evaluates that policy for **both** L2→L1 and L1→L2 propagation. A `default-action reject` policy with only an L2→L1 statement would accidentally stop automatic L1→L2 propagation!

Our `l2-to-l1` policy therefore uses two statements:
- `statement 10`: matches `isis level 2` + `prefix-set leak-l2` → `accept` into `isis level 1` (leaks with `up-down true` plus RFC 7794 `readvertisement-flag`).
- `statement 20`: matches `isis level 1` → `accept` into `isis level 2` (keeps normal L1→L2 working while SR Linux's RFC 5302 check still blocks any `up-down true` prefix from looping back to L2).

Note that FRR 10.4 sets `ATT = 1` on `level-1-2` routers, but lacks native L2→L1 leaking (`redistribute ipv4` does not include `isis`), which is why this lab places SR Linux on `r2` and `r3`.

</details>

```show
title: L2→L1 route leaking flips h1 → h2 onto the symmetric south path
text: After Task 1, r2 and r3 leak 192.168.2.0/24 into L1 with up-down=1 and true L2 metrics (110 vs 20), steering h1 → h2 symmetrically over r3.
simulate:
  - {from: r2, to: r1, label: "L1 LSP: 192.168.2.0/24 m110 (Down)", at: 0, color: "#2b8a3e"}
  - {from: r3, to: r1, label: "L1 LSP: 192.168.2.0/24 m20 (Down)", at: 0.1, color: "#2b8a3e"}
  - {path: [h1, r1, r3, r4, h2], label: "h1 → h2 optimal (cost 40)", at: 1.5, color: "#e8590c"}
  - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 symmetric (cost 40)", at: 2.9, color: "#c2255c"}
```

**Predict.** Before applying Task 1, predict the total metric `r1` will compute for `192.168.2.0/24` via `r2` versus `r3`, whether `0.0.0.0/0` will still point to `r2`, and whether `192.168.2.0/24` will bounce back into `r2.00-00` on `r4`.

**Task 1.** On **both** `r2` and `r3` (SR Linux), configure routing policy `l2-to-l1` to leak `192.168.2.0/24` and `10.255.0.4/32` from Level 2 into Level 1 while preserving L1→L2 propagation, and attach it as `export-policy` on IS-IS instance `core`:

```on:r2
enter candidate
set / routing-policy prefix-set leak-l2 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy prefix-set leak-l2 prefix 10.255.0.4/32 mask-length-range exact
set / routing-policy policy l2-to-l1 statement 10 match protocol isis
set / routing-policy policy l2-to-l1 statement 10 match isis level 2
set / routing-policy policy l2-to-l1 statement 10 match prefix prefix-set leak-l2
set / routing-policy policy l2-to-l1 statement 10 action policy-result accept
set / routing-policy policy l2-to-l1 statement 10 action isis level 1
set / routing-policy policy l2-to-l1 statement 20 match protocol isis
set / routing-policy policy l2-to-l1 statement 20 match isis level 1
set / routing-policy policy l2-to-l1 statement 20 action policy-result accept
set / routing-policy policy l2-to-l1 statement 20 action isis level 2
set / routing-policy policy l2-to-l1 default-action policy-result reject
set / network-instance default protocols isis instance core export-policy l2-to-l1
commit now
```

```vendors
ios-xe:
  cmd: |
    router isis core
     redistribute isis ip level-2 into level-1 route-map LEAK-L2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/configuration/xe-16/isis-xe-16-book.html
eos:
  cmd: |
    router isis core
     redistribute isis level-2 into level-1 route-map LEAK-L2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

```on:r3
enter candidate
set / routing-policy prefix-set leak-l2 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy prefix-set leak-l2 prefix 10.255.0.4/32 mask-length-range exact
set / routing-policy policy l2-to-l1 statement 10 match protocol isis
set / routing-policy policy l2-to-l1 statement 10 match isis level 2
set / routing-policy policy l2-to-l1 statement 10 match prefix prefix-set leak-l2
set / routing-policy policy l2-to-l1 statement 10 action policy-result accept
set / routing-policy policy l2-to-l1 statement 10 action isis level 1
set / routing-policy policy l2-to-l1 statement 20 match protocol isis
set / routing-policy policy l2-to-l1 statement 20 match isis level 1
set / routing-policy policy l2-to-l1 statement 20 action policy-result accept
set / routing-policy policy l2-to-l1 statement 20 action isis level 2
set / routing-policy policy l2-to-l1 default-action policy-result reject
set / network-instance default protocols isis instance core export-policy l2-to-l1
commit now
```

Inspect the leaked L1 LSPs and updated route table on `r1`, verify loop prevention on `r4`, and re-run **Traceroute h1 → h2**:

```on:r1
info from state network-instance default protocols isis instance core level 1 link-state-database lsp 0000.0000.0002.00-00
show network-instance default route-table ipv4-unicast summary
```

```on:r4
show isis database detail
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

Longest-prefix match on `r1` chose the leaked `/24` over the ATT-bit `/0`, and L1 Shortest Path First (SPF) picked `r3` (`20 + 20 = 40`) over `r2` (`10 + 110 = 120`), while `0.0.0.0/0` stayed pointing at `r2`. Because both borders stamped `up-down: true` in TLV 135, RFC 5302 stopped either border from reflecting `192.168.2.0/24` back up into Level 2 on `r4`, and **Traceroute h1 → h2** flipped onto the symmetric south path `r1–r3–r4`.

> **Think about it:** If `r3–r4` fails now, how does `r1` fail over for `192.168.2.0/24` — via `r2`'s leaked metric-110 entry or via `0.0.0.0/0`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-route-leaking
```

Then continue with **Next lab ▶**.

## Security lens

- A misconfigured or tampered route-leaking policy that leaks the entire L2 Link-State Database (LSDB) into a small L1 access router can exhaust its Forwarding Information Base (FIB) or Central Processing Unit (CPU).
- If a compromised L1 router injects a forged `/24` with `up-down: false` and a lower metric, it can hijack traffic inside Area `49.0001` and even propagate it up into Level 2.
- Notice it: `info from state network-instance default protocols isis instance core level 1 link-state-database` on SR Linux shows unexpected prefixes or `up-down false` on remote backbone subnets.
- Stop it: leak only explicit prefix sets (such as core loopbacks or key destinations), keep L1→L2 export policies strict, and authenticate LSPs (RFC 5304).

## Further consideration

1. Many Internet Service Providers (ISPs) run flat Level 2 across 500+ routers instead of L1/L2 plus RFC 5302 leaking. When does L1/L2 hierarchy still pay for itself, and why does Segment Routing require leaking loopback `/32`s with Prefix-SIDs across levels?
2. Why does RFC 5302 forbid re-advertising an `up-down = 1` prefix from L1 back to L2 even when the L1 path cost looks lower than the direct L2 path?

## Reference

- [RFC 5302 §2–§3](https://www.rfc-editor.org/rfc/rfc5302#section-2): Domain-wide prefix distribution (L2→L1 leaking), Up/Down bit semantics, and inter-level loop prevention
- [RFC 7794 §2.1](https://www.rfc-editor.org/rfc/rfc7794#section-2.1): IS-IS Prefix Attribute Flags sub-TLV (`readvertisement-flag` on leaked prefixes)
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `export-policy` for L2→L1 route leaking
