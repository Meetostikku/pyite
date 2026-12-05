# Fast failure detection with BFD

## Scenario

Four Area 0 routers carry traffic between host `h1` and host `h2` across a redundant diamond, all running FRRouting (FRR). Every Open Shortest Path First (OSPF) adjacency is `Full`, and the primary north path (`r1–r2–r4`, total cost `20`) carries all traffic while the south path (`r1–r3–r4`, cost `40`) waits as a backup. In this lab you bind **Bidirectional Forwarding Detection (BFD)** to OSPF on the north path so link failures trigger failover in seconds or sub-second instead of waiting for OSPF's 40-second Dead timer.

| Node | Platform | Role | Loopback (Router ID) | Primary North Interfaces |
|------|----------|------|----------------------|--------------------------|
| `r1` | FRR | West edge | `10.255.0.1/32` | `eth2` `10.0.1.0/31` → r2 (cost 10) |
| `r2` | FRR | North primary transit | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r4` | FRR | East edge | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → r2 (cost 10) |

## Concepts for this lab

For the full breakdown of all five OSPF convergence stages — detection, Link-State Advertisement (LSA) origination, flooding, Shortest Path First (SPF), and Forwarding Information Base (FIB) update — read `ospf-reading-convergence-and-operations`. Everything you need for this lab is taught here.

### Why OSPF Dead timers are too slow — and why fast Hellos are risky

Total OSPF failover time is the sum of five stages: **failure detection + LSA origination + flooding + SPF calculation + FIB update**. When a router sits behind a Layer 2 switch or optical transport that drops frames while keeping Ethernet carrier up, OSPF waits for its **`RouterDeadInterval` (`40` seconds by default)** before declaring the neighbor down — dwarfing every other stage.

Cranking OSPF Hello timers down to `100 ms` is a classic operational trap: OSPF runs in the router's control-plane Central Processing Unit (CPU) alongside database flooding and SPF calculation. Under heavy CPU load, a single busy second drops Hellos and tears down healthy adjacencies, turning a minor hiccup into a full network flap.

### How BFD protects OSPF (RFC 5880 & RFC 5881)

**Bidirectional Forwarding Detection (BFD, Request for Comments (RFC) 5880)** separates fast liveness checking from routing. Think of a smoke detector wired into a building's sprinkler system: a tiny, dedicated protocol checks the wire continuously (often offloaded to line-card hardware on physical routers) and notifies OSPF, Border Gateway Protocol (BGP), or static routes the instant packets stop arriving.

```figure
type: header
title: BFD control packet (RFC 5880 §4.1), as sent on the r2–r4 session
fields:
  - {name: Version, short: Vers, bits: 3, value: 1, about: "BFD protocol version"}
  - {name: Diagnostic, short: Diag, bits: 5, about: "Why the sender last changed state"}
  - {name: State, short: Sta, bits: 2, about: "Sender's session state: Down, Init or Up"}
  - {name: Poll, short: P, bits: 1, about: "Sender asks the peer to confirm its parameters"}
  - {name: Final, short: F, bits: 1, about: "Answer to a Poll"}
  - {name: Control Plane Independent, short: C, bits: 1, about: "BFD keeps running if the control plane restarts"}
  - {name: Authentication Present, short: A, bits: 1, about: "An authentication section follows"}
  - {name: Demand, short: D, bits: 1, about: "Sender uses Demand mode instead of Asynchronous mode"}
  - {name: Multipoint, short: M, bits: 1, value: 0, about: "Reserved for point-to-multipoint BFD; zero here"}
  - {name: Detect Mult, bits: 8, value: 3, highlight: true, about: "Missed packets tolerated before the session is declared down"}
  - {name: Length, bits: 8, about: "Packet length in bytes"}
  - {name: My Discriminator, bits: 32, about: "The sender's ID for this session"}
  - {name: Your Discriminator, bits: 32, about: "The ID the sender has learned for the peer, or 0"}
  - {name: Desired Min TX Interval, short: Desired Min TX, bits: 32, value: "300000", highlight: true, about: "Fastest transmit interval the sender wants, in microseconds"}
  - {name: Required Min RX Interval, short: Required Min RX, bits: 32, value: "300000", about: "Fastest receive interval the sender can handle, in microseconds"}
  - {name: Required Min Echo RX Interval, short: Min Echo RX, bits: 32, about: "Echo receive interval in microseconds; 0 means no Echo support"}
```

- **Transport and anti-spoofing:** Single-hop BFD runs over **User Datagram Protocol (UDP) port `3784`** with **Time to Live (TTL) = 255** (RFC 5881 §5). Because any packet routed across even one hop arrives with `TTL <= 254`, requiring `TTL = 255` drops off-link spoofing in a single check.
- **Session states and discriminators:** Peers walk `Down → Init → Up` in Asynchronous Mode, tagging packets with 32-bit `My Discriminator` and `Your Discriminator` IDs so each side can demultiplex sessions cleanly.
- **Timer negotiation (RFC 5880 §6.8):** Each router advertises its `Desired Min TX` (Transmit), `Required Min RX` (Receive), and `Detect Multiplier`. The slower side always sets the pace so neither peer is overwhelmed: `Effective TX = max(local Desired Min TX, remote Required Min RX)`, and `Detection Time = Effective TX × Detect Multiplier`.

For example, if Router A requests `300 ms` transmit and receive intervals with multiplier `3` while Router B enforces a `1000 ms` software floor with multiplier `3`, Router A slows its transmit rate to `max(300 ms, 1000 ms) = 1000 ms`, giving a **`3 s`** detection time (`1000 ms × 3`). When both peers support `300 ms` × `3` (like `bfdd`'s defaults on both ends of `r2–r4`), detection drops to **`900 ms`** — over 40× faster than OSPF's 40-second Dead timer.

Because BFD acts as a shared client-server service, one BFD session per link can simultaneously protect OSPF, BGP, and static routes without duplicating keepalives. When three consecutive packets go missing, BFD alerts every registered client immediately so OSPF tears down the neighbor and floods a new Router Link-State Advertisement (Router-LSA). (By default, OSPF registers BFD only after reaching `Full`, unless RFC 9355 Strict-Mode is enabled to hold OSPF in `Init` until BFD is `Up` first.)

### Reading `show bfd peers` on FRR

In `show bfd peers`, `Status: up` confirms the session is active and `peer <ip> vrf default interface <if>` identifies the neighbor and link. `Peer Type: dynamic` means a client protocol (OSPF here) asked for the session rather than a static `peer` line under `bfd`. Compare `Local timers` (what this router asks for) against `Remote timers` (what the neighbor advertises): in this lab both north links negotiate `300 ms × 3 = 900 ms`. If one side raised its receive interval to `1000 ms`, the other would show `Remote timers` `Receive interval: 1000ms` and slow its transmissions to match, for `1000 ms × 3 = 3 s` detection (the "what if" after Task 1 tries exactly that). `show ip ospf interface eth2` adds a `BFD:` line showing that OSPF on that interface is a BFD client.

## Before you start

- `ospf-external-stub-nssa-nssa-frr`: OSPF databases, Router-LSAs, and SPF path selection.
- `routing-bfd-frr`: BFD timers and detection multipliers.

## Fast failure detection with BFD

```mermaid
sequenceDiagram
  participant R1 as r1
  participant R2 as r2
  R1->>R2: BFD Control (UDP 3784, Up)
  R2->>R1: BFD Control (UDP 3784, Up)
  Note over R1,R2: Link fails — 3 missed BFD packets
  R1->>R1: BFD tells OSPF: neighbor down!
  R1->>R1: Re-originate Router-LSA + run SPF → south path
```

```show
title: "BFD keepalives (UDP 3784) protecting the primary north path"
text: "After Task 1, Live mode animates real BFD UDP 3784 packets on r1:eth2. Simulate shows BFD detecting a failure on r1–r2 and failing traffic over to r3."
live: {link: "r1:eth2", filter: "udp port 3784", label: "BFD Up", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "BFD (UDP 3784)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "BFD (UDP 3784)", at: 0.4, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "Link failure → BFD Down!", at: 1.5, color: "#c92a2a"}
  - {path: [h1, r1, r3, r4, h2], label: "Traffic reroutes via r3", at: 2.5, color: "#2b8a3e"}
```

First confirm `h1 → h2` currently crosses the primary north path (`r1–r2–r4`) using **Traceroute h1 → h2** in **Tests**.

**Predict.** On `r1` you will write the timers out in a BFD profile (`300 ms` × multiplier `3`); `r2` and `r4` just enable `ip ospf bfd` and keep `bfdd`'s defaults. Will `r1–r2` and `r2–r4` end up with the same detection time, and what is it?

**Task 1.** Enable BFD for OSPF on the primary north path (`r1–r2` and `r2–r4`). On `r1`, create BFD profile `north` (`300 ms` transmit and receive, multiplier `3`) and bind OSPF on `eth2` to it; on `r2` and `r4`, enable `ip ospf bfd` with the defaults:

```on:r1
configure terminal
bfd
 profile north
  transmit-interval 300
  receive-interval 300
  detect-multiplier 3
 exit
exit
interface eth2
 ip ospf bfd
 ip ospf bfd profile north
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     bfd interval 300 min_rx 300 multiplier 3
     ip ospf bfd
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
junos:
  cmd: |
    set protocols ospf area 0.0.0.0 interface ge-0/0/0.0 bfd-liveness-detection minimum-interval 300 multiplier 3
  doc: https://juniper.net/documentation/us/en/software/junos/ospf/topics/ref/statement/interface-edit-protocols-ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r2" bfd-liveness ipv4
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r2
configure terminal
interface eth1
 ip ospf bfd
exit
interface eth2
 ip ospf bfd
exit
end
```

```on:r4
configure terminal
interface eth1
 ip ospf bfd
exit
end
```

Inspect the BFD sessions on `r2` and `r1`:

```on:r2
show bfd peers
```

```on:r1
show bfd peers
show ip ospf interface eth2
```

Look closely at the negotiated timers on `r2`:

```text
BFD Peers:
    peer 10.0.1.0 vrf default interface eth1
        ID: 74520799
        Remote ID: 2813664468
        Active mode
        Status: up
        Uptime: 9 second(s)
        Diagnostics: ok
        Remote diagnostics: ok
        Peer Type: dynamic
        RTT min/avg/max: 0/0/0 usec
        Local timers:
            Detect-multiplier: 3
            Receive interval: 300ms
            Transmission interval: 300ms
            Echo receive interval: 50ms
            Echo transmission interval: disabled
        Remote timers:
            Detect-multiplier: 3
            Receive interval: 300ms
            Transmission interval: 300ms
            Echo receive interval: 50ms
```

**Measure convergence (optional drill):** Start **Paced ping h1 → h2 (failover drill, 8 s)** from **Tests** (`10 packets/s`, so each dropped packet equals `100 ms` of outage). While it runs, right-click `r1–r2` on the topology and choose **Take link down (pull the cable)**, wait 3 seconds, then choose **Bring link up**. Open **Flows → History** afterwards to see the exact millisecond OSPF flooded its updated Router-LSA and shifted traffic to `r3`.

### What happened

BFD brought up sessions on both north links automatically: OSPF registered each neighbor with FRR's BFD daemon `bfdd`, which runs the sessions and calls OSPF back on a failure. Both links negotiated `300 ms × 3 = 900 ms` detection: `r1`'s profile spells out the same values that `bfdd` uses by default. That is about 44× faster than OSPF's 40-second Dead timer.

The numbers are negotiated, not simply configured (RFC 5880 §6.8.3): each side transmits no faster than the *slower* of its own `transmit-interval` and the peer's `receive-interval`, and detects a failure after the peer's interval × the peer's multiplier. So a router that can only receive every second slows its neighbor down too.

**Try a quick "what if":** on `r1`, raise the profile's `receive-interval` to `1000`, then look at `show bfd peers` on `r2` again:

```on:r1
configure terminal
bfd
 profile north
  receive-interval 1000
 exit
exit
end
```

`r2` now shows `r1`'s new value under **Remote timers**:

```text
BFD Peer:
    peer 10.0.1.0 vrf default interface eth1
        ID: 74520799
        Remote ID: 2813664468
        Active mode
        Status: up
        Uptime: 15 second(s)
        Diagnostics: ok
        Remote diagnostics: ok
        Peer Type: dynamic
        RTT min/avg/max: 0/0/0 usec
        Local timers:
            Detect-multiplier: 3
            Receive interval: 300ms
            Transmission interval: 300ms
            Echo receive interval: 50ms
            Echo transmission interval: disabled
        Remote timers:
            Detect-multiplier: 3
            Receive interval: 1000ms
            Transmission interval: 300ms
            Echo receive interval: 50ms
```

`show bfd peer` lists the values each side *configured*. The rate actually used comes from the pair (RFC 5880 §6.8.3): `r2` may not transmit faster than `r1` will receive, so it slows to one packet per `1000 ms`, and `r1` now detects a dead `r2` only after `1000 ms × 3 = 3 s`. In the other direction nothing changed: `r1` still sends every `300 ms`, so `r2` keeps its `900 ms` detection. One slow receiver is enough to slow down failure detection on its side of the link.

Put it back (`receive-interval 300`) before you move on. Hardware routers run BFD in an Application-Specific Integrated Circuit (ASIC) or Field-Programmable Gate Array (FPGA) and support far shorter intervals; software BFD like `bfdd` in a container is limited by the CPU scheduler, which is why sub-100 ms timers are rare in software.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-bfd-frr
```

## Security lens

- Because BFD runs over UDP port 3784 without authentication by default, an on-path attacker who injects a single spoofed BFD packet with `State: Down` can tear down an OSPF adjacency in milliseconds — far faster than attacking OSPF Hellos.
- Notice it: `show bfd peers` (and `show bfd peers counters`) shows unexpected session down counts or diagnostic `Neighbor Signaled Session Down`.
- Stop it: enforce Generalized Time to Live (TTL) Security Mechanism (`TTL = 255`, RFC 5881 §5, required by single-hop BFD) so off-link spoofing is dropped, and enable BFD authentication or hardware-level link encryption (MACsec) on untrusted transport.

## Further consideration

1. Standard BFD for OSPF waits until an adjacency is `Full` before registering BFD — so if a flapping link has broken forwarding, OSPF can still flap `Init → Full → Down` repeatedly. How does **RFC 9355 (OSPF BFD Strict-Mode)** hold OSPF in `Init` until BFD is `Up` first?
2. Why does single-hop BFD require `TTL = 255` on incoming packets, and what attack does that single check stop?

## Reference

- [RFC 5880 §4.1 & §6.8](https://www.rfc-editor.org/rfc/rfc5880#section-4.1): Bidirectional Forwarding Detection (BFD) timers and multiplier
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881#section-5): Single-hop BFD `TTL = 255` security check
- [RFC 9355](https://www.rfc-editor.org/rfc/rfc9355): OSPF BFD Strict-Mode
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `ip ospf bfd` and `ip ospf bfd profile`
- [FRRouting 10.4 BFD Documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd` profiles and `show bfd peers`
