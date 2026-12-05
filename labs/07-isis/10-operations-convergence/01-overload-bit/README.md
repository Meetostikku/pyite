# Maintenance and reload safety: the Overload Bit (OL)

## Scenario

A four-router Level 2 Intermediate System to Intermediate System (IS-IS) diamond (`r1–r4`) connects hosts `h1` (`192.168.1.10/24`) and `h2` (`192.168.2.10/24`) across Nokia Service Router Linux (SR Linux) and FRRouting (FRR). At startup, the north path (`r1–r2–r4`, metric `20`) carries active traffic while the south path (`r1–r3–r4`, metric `40`) is backup. In this lab you drain transit traffic cleanly off `r2` using the IS-IS overload bit without losing management access to `r2`, and configure reload protection on `r1`.

| Node | Platform | Role | Loopback | Transit interfaces |
|------|----------|------|----------|--------------------|
| `r1` | SR Linux | West edge | `10.255.0.1/32` | `e1-1` → r2 (m10), `e1-2` → r3 (m30) |
| `r2` | FRR | North transit (draining) | `10.255.0.2/32` | `eth1` → r1 (m10), `eth2` → r4 (m10) |
| `r3` | SR Linux | South transit (backup) | `10.255.0.3/32` | `e1-1` → r1 (m30), `e1-2` → r4 (m10) |
| `r4` | FRR | East edge | `10.255.0.4/32` | `eth1` → r2 (m10), `eth2` → r3 (m10) |

## Concepts for this lab

This is the first lab in the IS-IS operations, convergence, and security series. For the complete deep dive on all five mechanisms, see the reading lesson `isis-reading-operations-security`; everything you need for this lab is taught below.

**Why maintenance and reboots need the Overload (OL) bit.** Taking a core router (`r2`) down for an Operating System (OS) upgrade without dropping customer traffic is harder than it looks:
- **Shutting interfaces** causes hard packet loss and cuts off Secure Shell (SSH) access to `r2`'s loopback (`10.255.0.2/32`).
- **Raising metrics** requires editing *both* ends of every attached link across neighboring routers (`r1` and `r4`), which is slow and error-prone on a router with dozens of peers.
- **Post-reboot blackholes (Request for Comments, RFC 3277):** When a router reloads, IS-IS converges in milliseconds while Border Gateway Protocol (BGP) or Label Distribution Protocol (LDP) may take 30–180 seconds to rebuild full tables. Without reload protection, neighbors immediately forward transit traffic into the rebooted router, which drops every BGP destination until its table finishes loading.

**How `OL = 1` works in Shortest Path First (SPF).** International Organization for Standardization (ISO) standard ISO/IEC 10589 §9.8 places the **Overload (OL) bit** (bit 2, mask `0x04`) in the 8-bit flags byte of every non-pseudonode Link State Protocol Data Unit (LSP) header (`ATT/P/OL = 0/0/1` on FRR; `overload` flag on SR Linux). Think of it as closing a highway through-lane for roadwork while keeping the local town exit open: through-traffic detours around the town, yet service crews can still drive straight in.

```figure
type: header
title: "LSP flags byte (ISO/IEC 10589), with the overload bit set on r2"
width: 8
fields:
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, value: 1, highlight: true, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

Walk through what happens step by step when `r2` runs `set-overload-bit` (RFC 3787 §4):
1. `r2` increments its LSP sequence number and floods `r2.00-00` with `OL = 1` to `r1` and `r4`.
2. Both `r1` and `r4` rerun SPF. When Dijkstra visits vertex `r2` and sees `OL = 1`, it **refuses to traverse `r2`'s outgoing Type-Length-Value (TLV) 22 neighbor links**, shifting all `h1 ↔ h2` transit traffic symmetrically onto the south backup path (`r1–r3–r4`, metric `50`).
3. Crucially, SPF **still installs `r2`'s own directly attached TLV 135 prefixes** (`10.255.0.2/32`), so management pings and SSH to `r2` keep working with zero interruption.

Unlike Open Shortest Path First (OSPF) Stub Router Advertisement (RFC 6987 `max-metric 65535`) — which still transits the router as a last resort if no alternate path exists — IS-IS `OL = 1` is a strict transit exclusion. If `r1–r3` were down so `r2` were the *only* path to `r4`, IS-IS would refuse to transit `r2` rather than risk forwarding packets into a router whose tables are incomplete.

**Manual maintenance vs `on-boot` reload protection.** You use `OL = 1` in two complementary ways in production:
- **Manual drain (`set-overload-bit` on `r2`):** set before an upgrade to shift transit traffic off `r2` symmetrically in one command, then cleared (`no set-overload-bit`) once the upgrade finishes.
- **Automatic reload guard (`overload on-boot timeout 180` on `r1`):** holds `OL = 1` automatically for `180 s` whenever `r1` boots, giving BGP or LDP time to converge before neighbors send transit traffic through `r1`.

**What you see in `show` output.** On `r2`, `show isis database` flips `ATT/P/OL` on `r2.00-00` from `0/0/0` to `0/0/1` and increments `SeqNumber` by `1`. On `r1`, `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` shifts its next hop from `r2` (`10.0.1.1`, metric `30`) to `r3` (`10.0.2.1`, metric `50`), and **Traceroute h1 → h2** moves cleanly to `r1–r3–r4`.

Meanwhile, `ping 10.255.0.2` from `h1` still succeeds with `0% packet loss` because `r2`'s loopback remains installed as a leaf route, confirming you can still manage and upgrade `r2` while zero customer transit traffic crosses it. On `r1`, `overload on-boot timeout 180` stores the reload guard in configuration so any future reboot automatically holds `OL = 1` until BGP or LDP settles.

## Before you start

- `isis-reading-operations-security`: the Overload bit, LSP lifetimes, SPF backoff, BFD, and authentication.
- `isis-levels-area-summarization` and `routing-bfd`: Level 2 IS-IS Link-State Databases (LSDBs), wide metrics, and Bidirectional Forwarding Detection (BFD).

## Draining transit traffic with the Overload Bit

<details class="deeper"><summary>Going deeper: SR Linux overload on-boot timer vs FRR on-startup</summary>

SR Linux evaluates `overload on-boot timeout` against current system uptime, so configuring `timeout 180` on a freshly booted node activates `OL = 1` immediately for the remaining window. FRR's `set-overload-bit on-startup <N>` triggers on process startup. Setting `on-boot` on edge router `r1` (rather than backup transit `r3`) avoids overloading both transit paths simultaneously right after lab startup.

</details>

```show
title: Overload bit drains h1 ↔ h2 off r2 while keeping r2's loopback reachable
text: After Task 1, r2 floods r2.00-00 with OL=1. Transit traffic shifts cleanly to r3 while management traffic still reaches r2 (10.255.0.2).
simulate:
  - {from: r2, to: r1, label: "L2 LSP r2.00-00 (OL=1)", at: 0, color: "#c92a2a"}
  - {from: r2, to: r4, label: "L2 LSP r2.00-00 (OL=1)", at: 0.1, color: "#c92a2a"}
  - {path: [h1, r1, r3, r4, h2], label: "Transit h1→h2 via r3", at: 1.5, color: "#e8590c"}
  - {path: [h1, r1, r2], label: "Mgmt ping 10.255.0.2 (ok!)", at: 2.8, color: "#2b8a3e"}
```

**Predict.** Run **Traceroute h1 → h2** first (confirm it crosses `r2`). Then predict what `ATT/P/OL` will show on `r2.00-00`, which path `h1 → h2` will take after Task 1, and whether `h1` can still ping `10.255.0.2`.

**Task 1.** Place `r2` (FRR) into immediate maintenance with `set-overload-bit`, and configure `on-boot` overload protection (`timeout 180` seconds) on `r1` (SR Linux):

```on:r2
configure terminal
router isis core
 set-overload-bit
exit
end
```

```on:r1
enter candidate
set / network-instance default protocols isis instance core overload on-boot set-bit true
set / network-instance default protocols isis instance core overload on-boot timeout 180
commit now
```

```vendors
ios-xe:
  cmd: |
    router isis core
     set-overload-bit
     set-overload-bit on-startup 180
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-book/irs_s1.html
eos:
  cmd: |
    router isis core
     set-overload-bit
     set-overload-bit on-startup 180
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Inspect `r2`'s LSDB flag, `r1`'s route to `192.168.2.0/24`, and run both **Traceroute h1 → h2** and **Ping overloaded r2 loopback from h1**:

```on:r2
show isis database
```

```on:r1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c 3 10.255.0.2
```

In `show isis database` on `r2`, `r2.00-00` displays `0/0/1` under `ATT/P/OL`. On `r1`, `192.168.2.0/24` shifted to `10.0.2.1` (`r3`, metric `50`), `traceroute` crosses `r3`, and `ping 10.255.0.2` still gets `0% packet loss`.

### What happened

One command on `r2` flooded `r2.00-00` with `OL = 1`. Both `r1` and `r4` kept `r2` as a leaf vertex (preserving `10.255.0.2/32`) while removing `r2` from transit paths — draining `h1 ↔ h2` symmetrically onto `r3` without bouncing links or editing metrics on neighbors.

> **Think about it:** Compare the IS-IS `OL` bit with Open Shortest Path First (OSPF)'s Stub Router Advertisement (RFC 6987, `max-metric router-lsa 65535`). If `r1–r3` were down so `r2` was the *only* path to `r4`, why does OSPF still forward through `r2` as a last resort while IS-IS drops transit traffic?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-operations-convergence-overload-bit
```

Then continue with **Next lab ▶**.

## Security lens

- An attacker who injects a forged LSP with `OL = 1` for a backbone router can force all transit traffic off that node — causing congestion on backup links or blackholing traffic if no alternate path exists.
- Leaving `set-overload-bit` forgotten on a router after maintenance silently halves backbone capacity until the backup path fails.
- Notice it: `show isis database` on FRR shows `ATT/P/OL` as `0/0/1`, or `show network-instance default protocols isis database` on SR Linux flags `overload`.
- Stop it: authenticate LSPs (RFC 5304, Lab 5 of this series) and alert on any router advertising `OL = 1` outside a scheduled maintenance window.

## Further consideration

1. Setting a fixed `on-boot timeout 180` is a guess — if BGP converges in 25 seconds you wasted 155 seconds of capacity; if BGP takes 240 seconds you still blackhole traffic for 60 seconds. How do event-driven triggers (like `on-startup wait-for-bgp`) interact with BGP End-of-RIB markers (RFC 4724), and what failsafe timeout must you still keep?
2. Why does IS-IS still allow packets destined to an overloaded router's *own* prefixes (`10.255.0.2/32`) while excluding it from transit paths?

## Reference

- [RFC 3277](https://www.rfc-editor.org/rfc/rfc3277): IS-IS Transient Blackhole Avoidance — overload bit on startup
- [RFC 3787 §4](https://www.rfc-editor.org/rfc/rfc3787#section-4): Operational recommendations for the overload bit
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `overload on-boot`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `set-overload-bit`
