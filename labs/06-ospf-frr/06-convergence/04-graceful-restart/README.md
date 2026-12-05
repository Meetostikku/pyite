# Graceful Restart and Helper Mode (RFC 3623)

## Scenario

In the last lab you drained transit traffic off `r2` with `max-metric` for a full router reboot. Sometimes, however, only the Open Shortest Path First (OSPF) software process (`ospfd`) needs to reload while the forwarding plane keeps passing packets untouched. In this lab you enable Request for Comments (RFC) 3623 **Graceful Restart** and **Helper Mode** with strict Link-State Advertisement (LSA) checking on all four FRRouting (FRR) routers: `r1` and `r3` only help, while `r2` and `r4` can also restart gracefully themselves.

| Node | Platform | Graceful Restart Role |
|------|----------|-----------------------|
| `r1`, `r3` | FRR | Helper Mode + strict LSA checking |
| `r2`, `r4` | FRR | Restarting Router + Helper Mode + strict LSA checking + Opaque capability |

## Concepts for this lab

In `ospf-convergence-max-metric-frr` you drained transit traffic off `r2` for hardware maintenance; for the full convergence and operations overview, read `ospf-reading-convergence-and-operations`. This lab adds **RFC 3623 Graceful Restart**, **Type 9 Opaque Grace-LSAs**, **Helper Mode**, and **Strict LSA Checking**.

### Control plane vs forwarding plane during a reload

Modern routers separate the **control plane** (the `ospfd` software daemon that exchanges Hellos and runs Shortest Path First (SPF)) from the **forwarding plane** (the kernel or hardware Forwarding Information Base (FIB) that forwards packets). If `ospfd` restarts cleanly during a minor software patch while the FIB keeps forwarding packets (**Non-Stop Forwarding**), normal OSPF would tear down adjacencies and trigger unnecessary reconvergence across the whole network.

Whereas RFC 6987 `max-metric` moves traffic *off* a router before hardware work, **OSPF Graceful Restart (RFC 3623)** keeps traffic *on* the restarting router's live FIB by coordinating two roles — the **Restarting Router** and its neighboring **Helpers**:

1. **Grace-LSA (`Type 9 Opaque LSA`, link-local scope):** Before restarting (a **planned** restart) — or immediately upon waking up (an **unplanned** restart) — the restarting router sends a link-local Type 9 Grace-LSA (`Opaque Type = 3`, requiring **Opaque LSA capability**, RFC 5250). Its body carries three Type-Length-Value (TLV) fields: **Grace Period** (`1`–`1800` seconds), **Graceful Restart Reason** (`0` unknown, `1` software restart, `2` software reload/upgrade, `3` switch to redundant control processor), and on multi-access links its **Internet Protocol (IP) Interface Address**.
2. **Helper Mode:** Neighbors with Helper Mode enabled validate the Grace-LSA (they must already be `Full`, and the requested grace period must fit within their supported cap) and keep advertising the restarting router as `Full` in their Router-LSAs and Network-LSAs while it reloads. The rest of the area sees zero topology change.
3. **Clean exit vs Strict LSA Checking (RFC 3623 §3.2):** Once `ospfd` comes back, resynchronizes its Link-State Database (LSDB) to `Full`, and flushes its Grace-LSA with `MaxAge = 3600`, Helpers exit Helper Mode cleanly. However, if any *other* link in the area fails while the restarting router's FIB is frozen — for example, `r3–r4` drops 10 seconds into `r2`'s 120-second reload — forwarding through `r2`'s stale FIB could form a routing loop. With **strict LSA checking** enabled, every Helper immediately aborts Helper Mode on any topology LSA change and removes `r2` from its Router-LSA so the network reconverges safely.

Each of those three TLVs has the same layout: a type, a length, then a value padded to a multiple of four bytes.

```figure
type: header
title: One TLV inside the Grace-LSA body (RFC 3623 Appendix A)
fields:
  - {name: Type, bits: 16, highlight: true, about: "Which TLV: 1 Grace Period, 2 Restart Reason, 3 IP Interface Address"}
  - {name: Length, bits: 16, about: "Bytes in the Value, not counting padding"}
  - {name: Value, bits: var, about: "Grace period in seconds (4 bytes), reason code (1 byte), or interface address (4 bytes), padded to 4 bytes"}
```

### Reading `show ip ospf graceful-restart helper detail` on FRR

In `show ip ospf graceful-restart helper detail`, `Graceful restart helper support enabled` confirms Helper Mode is active, `Strict LSA check is enabled` confirms loop protection, `Helper supported for Planned and Unplanned Restarts` lists accepted restart triggers, and `Supported Graceful restart interval: 1800` shows the maximum grace period the Helper will honour. On a restarting-capable router (`r2`, `r4`), `show running-config` shows `graceful-restart` (the default grace period of `120` seconds is not printed) and `capability opaque` under `router ospf`; without `capability opaque` the router could not originate the Type 9 Grace-LSA at all.

## Before you start

- `ospf-convergence-max-metric-frr`: RFC 6987 stub-router `max-metric` maintenance draining.

## Graceful Restart and Helper Mode

```mermaid
sequenceDiagram
  participant R2 as r2 (Restarting)
  participant R1 as r1 (Helper)
  R2->>R1: Type 9 Grace-LSA (Grace Period 120 s)
  Note over R2: ospfd restarts (FIB keeps forwarding!)
  Note over R1: Keeps r2 as Full in Router-LSA
  R2->>R1: Resync LSDB → flush Grace-LSA
  Note over R1: Exits Helper Mode cleanly
```

**Predict.** If `r2` enters Graceful Restart and another link (`r3–r4`) goes down 10 seconds later, what will Helper `r1` do with `strict-lsa-checking` enabled — and why?

**Task 1.** Enable RFC 3623 Graceful Restart Helper Mode with strict LSA checking on `r1` and `r3`, and enable Opaque LSA capability, Graceful Restart, and Helper Mode with strict LSA checking on `r2` and `r4`:

```on:r1
configure terminal
router ospf
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

```on:r3
configure terminal
router ospf
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

```on:r2
configure terminal
router ospf
 capability opaque
 graceful-restart
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     nsf ietf
     nsf ietf helper
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: /configure router "Base" ospf 0 graceful-restart helper-disable false
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
configure terminal
router ospf
 capability opaque
 graceful-restart
 graceful-restart helper enable
 graceful-restart helper strict-lsa-checking
exit
end
```

Verify Graceful Restart state on a helper (`r1`) and a restart-capable router (`r4`):

```on:r1
show ip ospf graceful-restart helper detail
```

```on:r4
show ip ospf graceful-restart helper detail
```

Before Task 1, `r4` reports `Graceful restart helper support disabled.` Notice that its second line already says `Strict LSA check is enabled.`: FRR turns strict checking on by default, so the `strict-lsa-checking` line in Task 1 states the default explicitly. After Task 1, `r4` shows:

```text
 Graceful restart helper support enabled.
 Strict LSA check is enabled.
 Helper supported for Planned and Unplanned Restarts.
 Supported Graceful restart interval: 1800(in seconds).
```

### What happened

Every router in the diamond can now act as an RFC 3623 Helper with strict LSA checking, and `r2` and `r4` also have both Opaque LSA capability and Graceful Restart enabled so they can originate Type 9 Grace-LSAs on a planned restart. Notice how Graceful Restart and RFC 6987 `max-metric` serve complementary goals: `max-metric` moves traffic *off* a router cleanly before touching hardware, whereas Graceful Restart keeps traffic *on* a router while only its control-plane daemon reloads.

<details class="deeper"><summary>Going deeper: restarting router versus helper</summary>

RFC 3623 gives a router two separate roles. A **restarting router** (`graceful-restart` in FRR) announces its restart with a Type 9 Grace-LSA, an opaque LSA, so it needs `capability opaque`. A **helper** (`graceful-restart helper enable`) keeps advertising the restarting neighbor as if nothing happened for the grace period. FRR 10.4 can do both; some platforms only help (Nokia SR Linux 25.10 implements Helper Mode only). This lab mirrors such a mixed network: `r1` and `r3` are configured as helpers only. With strict LSA checking, a helper aborts the grace period as soon as a topology change would change what it floods to the restarting router, because the restarting router's frozen forwarding table may then be wrong.

</details>

> **Think about it:** What happens if a router restarts **with Bidirectional Forwarding Detection (BFD) enabled** on its OSPF links? Look up the BFD **Control Plane Independent (`C`) bit** in RFC 5880 §4.1 and how software vs hardware BFD interacts with OSPF Graceful Restart.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-graceful-restart-frr
```

## Security lens

- Without authentication, an attacker on a link can send a forged Type 9 Grace-LSA with a 1800-second grace period right before killing a router, tricking Helpers into keeping a dead router in their Router-LSAs and black-holing traffic for up to 30 minutes.
- Notice it: `show ip ospf graceful-restart helper detail` (FRR) shows active helper sessions, their remaining grace time, and exit reasons.
- Stop it: authenticate OSPF packets, always keep `strict-lsa-checking` enabled, and cap the supported grace period to the shortest time your control plane actually needs to restart.

## Further consideration

1. Many large operators disable OSPF Graceful Restart on core routers and rely exclusively on **RFC 6987 `max-metric` + redundant paths** for maintenance. Why? Compare the blast radius of a stale FIB during an unplanned crash against a clean `max-metric` drain.
2. Why does RFC 3623 require `capability opaque` (RFC 5250) on both the restarting router and its helpers before a Grace-LSA can be exchanged?

## Reference

- [RFC 3623 §2–§3](https://www.rfc-editor.org/rfc/rfc3623#section-2): Graceful OSPF Restart — Grace-LSA (Type 9 Opaque), Helper Mode, and Strict LSA Checking
- [RFC 5250](https://www.rfc-editor.org/rfc/rfc5250): The OSPF Opaque LSA Option
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880#section-4.1): BFD Control Plane Independent (`C`) bit
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `graceful-restart` and `capability opaque`
