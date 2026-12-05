# The Backbone Rule and Virtual Links

## Scenario

Area 1 and Area 2 now exchange summarized routes across Area 0, yet host `h1` (`192.168.1.10` in Area 1) still cannot reach host `h2` (`192.168.2.10` in **Area 3**). `r4` connects Area 2 to Area 3 with no direct link to Area 0, so it refuses to relay Area 3's routes. In this lab you stretch Area 0 across transit Area 2 with an Open Shortest Path First (OSPF) **Virtual Link** between `r3` and `r4` and restore end-to-end reachability.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `h1` | Host | Area 1 client | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r3` | FRRouting (FRR) | ABR (Area 0 ↔ Area 2) | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r2 (Area 0), `eth2` `10.0.3.0/31` → r4 (Area 2) |
| `r4` | FRR | Area 2 ↔ Area 3 border | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r3 (Area 2), `eth2` `192.168.2.1/24` → h2 (Area 3) |
| `h2` | Host | Area 3 server | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |

## Concepts for this lab

In `ospf-multi-area-abr-summary-frr` and `ospf-multi-area-summarization-frr` you saw how Area Border Routers (ABRs) connect non-backbone areas through Area 0; for the full theory, read `ospf-reading-areas-external-and-stubs`. This lab adds the **RFC 3509 active-Area-0 ABR requirement** and **OSPF Virtual Links (RFC 2328 §15)**.

### Why a router touching Area 2 and Area 3 is not an ABR

Under Request for Comments (RFC) 3509 (the ABR model FRR uses by default, and most vendors with it), a router is only an active ABR if it has an **active attachment to Area `0.0.0.0`**. Without Area 0, `r4` sits on Area 2 and Area 3 yet refuses to originate Type 3 Summary Link-State Advertisements (Summary-LSAs) between them, stranding `h2` (`192.168.2.0/24`). The same rule breaks a partitioned Area 0 if a backbone link fails and splits Area 0 into two islands.

### How an OSPF Virtual Link works step by step

**RFC 2328 §15** lets two routers stretch Area 0 across a normal (non-stub) **transit area** (Area 2 here) using an **OSPF Virtual Link**, which behaves like a logical unnumbered point-to-point Area `0.0.0.0` interface (`VLINK0` in FRR):

1. **Transit-area SPF lookup:** You configure only the peer's **Router ID** (`10.255.0.3` ↔ `10.255.0.4`) and the transit area (`0.0.0.2`). Each endpoint runs normal Shortest Path First (SPF) inside Area 2 to discover the peer's closest interface Internet Protocol (IP) address and the cumulative transit-area cost.
2. **Unicast Area 0 peering:** Using those discovered IP addresses (`10.0.3.0 ↔ 10.0.3.1`), both routers exchange **unicast** OSPF Hellos, Database Description (DD) packets, and LSAs carrying **`Area ID = 0.0.0.0`** in the common header — routed across any intermediate transit routers by normal IP forwarding rather than sent to multicast `224.0.0.5`.
3. **Dynamic cost and LSA flags:** The virtual link's Area 0 metric is never statically configured; it automatically equals the transit-area SPF cost. For example, if two hops across transit Area 2 cost `10 + 15 = 25`, the virtual link appears in Area 0 as a single **Link Type 4 (Virtual Link)** edge of cost `25` inside both routers' Area 0 Router-LSAs. Both endpoints also set the **`V`-bit** (`0x4`, `VL-endpoint`) in their transit-area Router-LSAs so transit routers know Area 0 traffic crosses here (RFC 2328 §16.3).

```mermaid
flowchart LR
  A1["Area 1"] --- A0["Area 0"]
  A0 --- R3["r3 (ABR)"]
  R3 -- "Area 2 (transit)" --- R4["r4 (ABR via VLINK0)"]
  R3 -. "VLINK0 (unicast Area 0)" .- R4
  R4 --- A3["Area 3 (h2)"]
```

### Reading `show ip ospf database router` for Virtual Links

In `show ip ospf database router 10.255.0.3`, look at two sections: under `Area 0.0.0.0`, `Link connected to: a Virtual Link` lists `r4`'s Router ID (`10.255.0.4`), the outgoing IP interface address (`10.0.3.0`), and the dynamic transit-area SPF cost (`TOS 0 Metric: 10`); under `Area 0.0.0.2`, `Flags: 0x5 : ABR VL-endpoint` confirms both the `B`-bit (`0x1`) and `V`-bit (`0x4`) are set. In `show ip ospf interface VLINK0`, `State Point-To-Point` and `Area 0.0.0.0 (BACKBONE)` verify the logical backbone adjacency.

## Before you start

- `ospf-multi-area-summarization-frr`: ABR summarization and multi-area Link-State Databases (LSDBs).

## The Backbone Rule and Virtual Links

Inspect `r4` right now:

```on:r4
show ip ospf
show ip ospf database
```

`r4` sits on **two** areas (`Area 2` and `Area 3`), yet it does **not** advertise `192.168.2.0/24` into Area 2 because it lacks an active Area `0.0.0.0` attachment. Now you bridge that gap with `VLINK0`.

<details class="deeper"><summary>Going deeper: DoNotAge LSAs, virtual links in practice, and FRR commands</summary>

- **DoNotAge (DNA) LSAs (RFC 1793):** Because a virtual link tunnels across a transit area, RFC 1793 treats it as a demand circuit and sets the `DNA` bit on LSAs flooded across it to avoid periodic 30-minute refreshes. Virtual links cannot traverse a Stub or Not-So-Stubby Area (NSSA).
- **Virtual links in practice:** they are a repair, not a design. Some modern platforms (Nokia SR Linux, for one) do not terminate virtual links at all, and operators prefer to redesign Area 0 or run a Generic Routing Encapsulation (GRE) tunnel. A router that only sits in Area 0 (`r2` here) needs no support: its Shortest Path First (SPF) run simply walks the Type 4 Virtual Link records in `r3`'s and `r4`'s Router-LSAs.
- **FRR show commands:** FRR 10.4 has no `show ip ospf virtual-links`; inspect virtual links as `VLINK0` under `show ip ospf interface` and `show ip ospf neighbor`.

</details>

```show
title: "Virtual link (Area 0) tunneling unicast OSPF across transit Area 2"
text: "Simulate shows unicast Area 0 Hellos and Type 3 LSAs for 192.168.2.0/24 crossing VLINK0 between r4 and r3, then propagating to r2 and r1. After Task 1, Live mode captures unicast OSPF packets on r3:eth2."
live: {link: "r3:eth2", filter: "proto 89 and host 10.0.3.0 and host 10.0.3.1", match: "Hello|LS Update", label: "VLINK0 (unicast)", color: "#2b8a3e"}
simulate:
  - {from: r4, to: r3, label: "VLINK0 Hello (unicast, Area 0)", at: 0, color: "#1c7ed6"}
  - {from: r3, to: r4, label: "VLINK0 Hello (unicast, Area 0)", at: 0.7, color: "#1c7ed6"}
  - {from: r4, to: r3, label: "Area 0 Type 3 (192.168.2.0/24)", at: 1.6, color: "#2b8a3e"}
  - {from: r3, to: r2, label: "Area 0 flood (192.168.2.0/24)", at: 2.4, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "Area 1 Type 3 (Adv=r2, metric 30)", at: 3.2, color: "#e8590c"}
  - {path: [h1, r1, r2, r3, r4, h2], label: "ICMP echo h1 → h2", at: 4.3, color: "#e8590c"}
```

**Predict.** Once `r3` and `r4` bring up `VLINK0` across Area 2, will their virtual-link Hellos use multicast `224.0.0.5` or unicast, and which Area ID will appear inside those Hellos?

**Task 1.** Configure an OSPF virtual link across transit Area `0.0.0.2` between `r3` (`10.255.0.3`) and `r4` (`10.255.0.4`):

```on:r3
configure terminal
router ospf
 area 0.0.0.2 virtual-link 10.255.0.4
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 2 virtual-link 10.255.0.4
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: /configure router "Base" ospf 0 area 0.0.0.0 virtual-link 10.255.0.4 transit-area 0.0.0.2
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r4
configure terminal
router ospf
 area 0.0.0.2 virtual-link 10.255.0.3
exit
end
```

Verify `VLINK0`, the Type 4 Virtual Link record in `r3`'s Router-LSA, and end-to-end reachability from `h1` to `h2`:

```on:r3
show ip ospf neighbor
show ip ospf interface VLINK0
show ip ospf database router 10.255.0.3
```

```on:r1
show ip route 192.168.2.0/24
```

```bash on:h1
ping -c 3 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

In `show ip ospf database router 10.255.0.3`, confirm both the Area 0 Virtual Link entry and the Area 2 `VL-endpoint` (`V`-bit) flag:

```text
                Router Link States (Area 0.0.0.0)
  Flags: 0x1 : ABR
    Link connected to: a Virtual Link
     (Link ID) Neighboring Router ID: 10.255.0.4
     (Link Data) Router Interface address: 10.0.3.0
       TOS 0 Metric: 10

                Router Link States (Area 0.0.0.2)
  Flags: 0x5 : ABR VL-endpoint
```

Open **Capture** on `r3:eth2` (**OSPF** preset) to see **unicast** `10.0.3.1 ↔ 10.0.3.0` OSPF Hellos carrying `Area ID: 0.0.0.0` alongside the multicast `224.0.0.5` Area 2 Hellos, and run **Ping h1 → h2** in **Tests**.

### What happened

Bringing up `VLINK0` gave `r4` an active Area `0.0.0.0` adjacency, promoting `r4` into a true RFC 3509 ABR. `r4` immediately originated a Type 3 Summary-LSA for Area 3 (`192.168.2.0/24`) into Area 0 over the virtual link.

`r2` received `r3`'s Type 4 Virtual Link record and `r4`'s Area 0 Router-LSA, computed a path to `r4` across Area 0 (cost `20`), and injected `192.168.2.0/24` into Area 1 (`r1` total cost `40`). `r2` has no virtual link of its own: to its Area 0 SPF, the virtual link is just another point-to-point edge whose cost is the transit-area path cost.

> **Think about it:** Why can a virtual link never traverse a Stub area?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-multi-area-virtual-links-frr
```

## Security lens

- Virtual-link packets are unicast Internet Protocol (IP) protocol 89 routed across multiple hops of a transit area, so they do not have Time to Live (TTL) 1 protection — an attacker anywhere in the transit area can spoof or intercept Area 0 packets unless authenticated.
- Notice it: `show ip ospf interface VLINK0` on `r3` or `r4` shows active virtual links and their peer IP addresses.
- Stop it: configure cryptographic authentication specifically on the virtual link (`area 0.0.0.2 virtual-link ... authentication`), and treat virtual links as temporary repairs until Area 0 is physically extended.

## Further consideration

1. Why do RFC 2328 §15 and modern designs treat virtual links as temporary band-aids? Consider Maximum Transmission Unit (MTU), multi-hop transit failure modes, and RFC 2328 §16.3 transit shortcutting.
2. How does FRR's `ospf abr-type shortcut` mode relax the strict Backbone Rule, and what loop risk does it introduce?

## Reference

- [RFC 2328 §15 & §16.3](https://www.rfc-editor.org/rfc/rfc2328#section-15): Virtual Links — unicast transport, Area 0 membership, Type 4 link, `V`-bit, and transit shortcutting
- [RFC 3509](https://www.rfc-editor.org/rfc/rfc3509): Alternative Implementations of OSPF Area Border Routers
- [RFC 1793](https://www.rfc-editor.org/rfc/rfc1793): Extending OSPF to Support Demand Circuits (`DNA` LSAs)
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area virtual-link` and `VLINK0`
