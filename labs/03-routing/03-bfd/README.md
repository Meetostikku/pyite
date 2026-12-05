# BFD: fast failure detection

## Before you start

- `routing-static`: static routes, floating backups, Routing Information Base (RIB) vs Forwarding Information Base (FIB), and SR Linux next-hop groups.

## Scenario

Two hosts — **h1** (`192.168.1.10`) on the west Local Area Network (LAN) and **h2** (`192.168.2.10`) on the east LAN — already reach each other across a four-router diamond. Traffic normally flows across the north transit router **r2** (`h1 → r1 → r2 → r4 → h2`).

Both edge routers already have backup paths via the south transit router **r3**: **r1** (SR Linux) has `backup-next-hop-group to-r3`, and **r4** (FRRouting (FRR)) has a floating static route with Administrative Distance (AD) `50`.

The problem is failure detection. Static routes have no hello protocol at all: if **r2** stops forwarding while the Ethernet link stays up (for example across a switch or optical transport), traffic blackholes forever. Your job is to add **Bidirectional Forwarding Detection (BFD)** across both links of the north path, verify asymmetric timers and sub-second failover, and compare Asynchronous mode with Echo mode.

| Node | Platform | Role | Loopback | Interfaces |
|------|----------|------|----------|------------|
| h1 | Alpine host | West client | — | `eth1` `192.168.1.10/24` → r1 |
| r1 | SR Linux | West edge | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3, `e1-3` `192.168.1.1/24` → h1 |
| r2 | FRR | Primary transit | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| r3 | FRR | Backup transit | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r1, `eth2` `10.0.4.0/31` → r4 |
| r4 | FRR | East edge | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r2, `eth2` `10.0.4.1/31` → r3, `eth3` `192.168.2.1/24` → h2 |
| h2 | Alpine host | East server | — | `eth1` `192.168.2.10/24` → r4 |

Connect with `labctl connect routing-bfd r1`, or click any node in the topology.

## Concepts for this lab

If you want the full background on Internet Protocol (IP) forwarding and fast liveness detection, read `routing-reading-forwarding-and-liveness`. Everything you need to build and inspect Bidirectional Forwarding Detection (BFD) in this lab is taught here.

### Why routing protocols need an external heartbeat

When a cable is unplugged directly from a router, the physical Ethernet carrier drops and the router withdraws routes immediately. Behind an Ethernet switch, media converter, or optical transport network, however, a remote router can freeze or drop forwarding while the local port stays **up**.

Static routes have no keepalive mechanism at all, so a frozen next hop blackholes traffic indefinitely. Dynamic routing protocols do send hellos, but their defaults wait tens of seconds (40 s for Open Shortest Path First (OSPF), 90–180 s for Border Gateway Protocol (BGP)) because their control planes are built for stability rather than millisecond polling. **BFD** (Request for Comments (RFC) 5880) decouples liveness from routing: one lightweight, hardware-friendly heartbeat runs in milliseconds and notifies every subscribed routing client (`staticd`, `ospfd`, `bgpd`, or SR Linux's `static_route_mgr`) the instant a neighbor stops answering.

### Single-hop BFD packet format and security

Single-hop BFD for Internet Protocol (IP) (RFC 5881) carries a fixed 24-byte Control packet inside User Datagram Protocol (UDP) destination port **3784** (with an ephemeral source port in `49152–65535`). Every single-hop BFD packet is transmitted with **Time to Live (TTL) = 255** and receivers discard any packet whose TTL is less than 255—the Generalized TTL Security Mechanism (GTSM, RFC 5082). Because any off-link attacker's packet crosses at least one router and arrives with TTL `≤ 254`, remote spoofing cannot tear down a single-hop BFD session.

```figure
type: header
title: BFD Control packet (RFC 5880 §4.1)
fields:
  - {name: Version, short: Vers, bits: 3, value: 1, about: "BFD version"}
  - {name: Diagnostic, short: Diag, bits: 5, highlight: true, about: "Why the session last left Up"}
  - {name: State, short: Sta, bits: 2, highlight: true, about: "Session state: 0 AdminDown, 1 Down, 2 Init, 3 Up"}
  - {name: P, bits: 1, about: "Poll: sender asks for a reply carrying Final"}
  - {name: F, bits: 1, about: "Final: reply to a Poll"}
  - {name: C, bits: 1, about: "Control Plane Independent: BFD keeps running if the control plane restarts"}
  - {name: A, bits: 1, about: "Authentication Present: an auth section follows"}
  - {name: D, bits: 1, about: "Demand mode: sender relies on demand mode instead of periodic packets"}
  - {name: M, bits: 1, about: "Multipoint: reserved for point-to-multipoint BFD, must be 0"}
  - {name: Detect Mult, bits: 8, about: "Detection Multiplier: missed packets tolerated before declaring the session down"}
  - {name: Length, bits: 8, about: "Length of the whole BFD packet in bytes (24 with no authentication)"}
  - {name: My Discriminator, short: My Disc, bits: 32, about: "Sender's non-zero session ID"}
  - {name: Your Discriminator, short: Your Disc, bits: 32, about: "Session ID learned from the peer (0 until heard)"}
  - {name: Desired Min TX Interval, short: Min TX, bits: 32, about: "Fastest rate the sender wants to transmit, in microseconds"}
  - {name: Required Min RX Interval, short: Min RX, bits: 32, about: "Fastest rate the sender can receive, in microseconds"}
  - {name: Required Min Echo RX Interval, short: Echo RX, bits: 32, about: "Fastest echo rate the sender supports (0 = no echo)"}
```

Inside the 24-byte header, each side picks a non-zero 32-bit **My Discriminator** to identify the session and echoes the peer's value back in **Your Discriminator** (`0` until the peer is heard). The 2-bit **Sta** field encodes the session state (`0 = AdminDown`, `1 = Down`, `2 = Init`, `3 = Up`, RFC 5880 §4.1), and the 5-bit **Diag** field records why the session last went down (`1 = Control Detection Time Expired`, `3 = Neighbor Signaled Session Down`, `7 = Administratively Down`).

### Three-way handshake and unidirectional failure protection

A BFD session progresses through **Down → Init → Up** (RFC 5880 §6.2). Neither router declares `Up` until it sees its own discriminator echoed back, which guarantees both directions of the link work.

**Worked example.** Suppose Router A picks `My Disc = 0x11111111` and sends `Sta=Down, Your Disc=0`. Router B receives it, learns A's discriminator, and replies with `Sta=Init, My Disc=0x22222222, Your Disc=0x11111111`. When A sees its own discriminator echoed in B's `Init`, A knows both directions are live and sends `Sta=Up, Your Disc=0x22222222`, which moves B to `Up`. If the fiber from B to A were cut, B would stay stuck in `Init` and A in `Down`, preventing a one-way blackhole.

### Asymmetric timer negotiation, Poll/Final, and Echo mode

Unlike OSPF hellos, BFD timers do not have to match (RFC 5880 §6.8.3–§6.8.4). Each router advertises its **Desired Min TX Interval** (fastest it wants to send), **Required Min RX Interval** (fastest it can receive), and **Detect Mult** (missed packets before declaring failure). For each direction, the slower side sets the pace:

- **Actual send interval:** `max(local Desired Min TX, remote Required Min RX)`.
- **Detection time (noticing the peer died):** `remote Detect Mult × remote actual send interval`.

**Worked example.** If Router A advertises `TX = 50 ms, RX = 50 ms, Mult = 3` and Router B advertises `TX = 200 ms, RX = 150 ms, Mult = 5`, A sends every `max(50, 150) = 150 ms` and B sends every `max(200, 50) = 200 ms`. B detects A dead after `3 × 150 ms = 450 ms`, while A detects B dead after `5 × 200 ms = 1,000 ms`. When timers change on an `Up` session, the initiator sets the **Poll (`P`)** bit and the peer replies with **Final (`F`)**, applying the new rate without dropping the session. RFC 5880 §6.8.7 also subtracts 0–25% random jitter from each transmit interval so hundreds of sessions do not fire in synchronized bursts.

Finally, **Asynchronous mode** sends Control packets (UDP `3784`) between both routers' BFD daemons, whereas **Echo mode** (RFC 5880 §3.2, RFC 5881 §4) adds fast UDP `3785` packets addressed to the sender's *own* IP with the neighbor's Media Access Control (MAC) address. The neighbor's forwarding plane loops Echo packets straight back without waking its BFD daemon, testing the neighbor's actual Forwarding Information Base (FIB) at millisecond speed while Control packets continue on UDP `3784`.

### Reading the `show` output in this lab

| Output / field | Meaning |
|---|---|
| `Status: up` / `session-state up` | Both peers completed the three-way handshake |
| `Local timers` / `Remote timers` (FRR) | Configured TX, RX, and multiplier on this router versus what the peer advertised |
| `active-transmit-interval` / `active-receive-interval` (SR Linux) | Negotiated intervals in microseconds (`1000000` = 1,000 ms floor on virtual SR Linux) |
| `remote-multiplier` (SR Linux) | The peer's `Detect Mult`, which `r1` multiplies by `r2`'s transmit interval to compute detection time |
| `Echo mode: enabled` / `Echo transmit interval` (FRR) | Confirms UDP `3785` data-plane echo packets are running alongside UDP `3784` control packets |

## Part 1 — Why BFD exists and the three-way handshake

### The idea

Routing protocols like Open Shortest Path First (OSPF) and Border Gateway Protocol (BGP) carry their own keepalives, but they are built for control-plane stability, not millisecond speed. Default timers wait 40 seconds (OSPF) or 90–180 seconds (BGP) before declaring a neighbor dead — an eternity for voice, video, or financial traffic. Static routes have no keepalives at all.

**BFD** (Request for Comments (RFC) 5880) solves this by separating *liveness detection* from routing. It is a tiny, stripped-down heartbeat that runs in milliseconds, often offloaded to hardware. Think of a hospital heart monitor: instead of each specialist (OSPF, BGP, static routing) checking the patient's pulse on their own schedule, one dedicated monitor watches continuously and alerts every subscriber the instant the pulse stops.

### How it works

Single-hop BFD for Internet Protocol (IP) (RFC 5881) rides over User Datagram Protocol (UDP) destination port **3784** with Time to Live (TTL) set to **255** — the Generalized TTL Security Mechanism (GTSM) check, so packets from more than one hop away are dropped. Each router picks a random 32-bit **My Discriminator** to identify the session and echoes the peer's discriminator back as **Your Discriminator**.

To prevent one side from declaring a broken one-way link healthy, BFD uses a three-way handshake across four states (RFC 5880 §4.1, §6.2):

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Hear peer Down
  Down --> Up: Hear peer Init
  Init --> Up: Hear peer Init or Up
  Up --> Down: Detect timer expires or peer Down
```

1. Both sides start in **Down** (`Your Discriminator = 0`) and send `Down` packets.
2. When `r2` hears `r1`'s `Down`, `r2` learns `r1`'s discriminator and moves to **Init**.
3. When `r1` hears `r2`'s `Init` echoing `r1`'s own discriminator, `r1` knows both directions work and moves to **Up**.
4. When `r2` hears `r1`'s `Up`, `r2` moves to **Up** too.

<details class="deeper"><summary>Going deeper: AdminDown and diagnostic codes</summary>

A fourth state, **AdminDown**, signals a planned shutdown so the remote router knows the session was disabled intentionally rather than lost to a link fault. Every BFD Control packet also carries a 5-bit **Diagnostic** code (such as `1 = Control Detection Time Expired`, `3 = Neighbor Signaled Session Down`, `7 = Administratively Down`) that `show bfd` prints as the reason for the last state change.

</details>

```show
title: BFD three-way handshake on r1–r2
text: Run Task 1 with Live mode active to capture real UDP/3784 BFD packets on r1–r2, or press Simulate to step through Down → Init → Up.
live:
  link: r1:e1-1
  filter: udp port 3784
  color: "#1c7ed6"
simulate:
  - {from: r1, to: r2, label: "BFD Down (YourDisc=0)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "BFD Init (echo r1 disc)", at: 0.7, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "BFD Up", at: 1.4, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "BFD Up", at: 2.1, color: "#2b8a3e"}
```

**Predict:** If you enable BFD on `r1` first — before configuring BFD on `r2` — what state will `r1`'s BFD session sit in, and will `r1`'s static route `192.168.2.0/24` stay on `r2` or fail over to `r3`?

**Task 1.** Enable BFD on `r1` `ethernet-1/1.0` with 100 ms transmit, 100 ms receive (SR Linux configures timers in **microseconds**: `100000`), and multiplier `3`, and bind BFD to `next-hop-groups group to-r2 nexthop 1`. Then enable BFD on `r2`'s static route toward `192.168.1.0/24`:

```on:r1
enter candidate
set / bfd subinterface ethernet-1/1.0 admin-state enable
set / bfd subinterface ethernet-1/1.0 desired-minimum-transmit-interval 100000
set / bfd subinterface ethernet-1/1.0 required-minimum-receive 100000
set / bfd subinterface ethernet-1/1.0 detection-multiplier 3
set / network-instance default next-hop-groups group to-r2 nexthop 1 failure-detection enable-bfd local-address 10.0.1.0
commit now
```

```on:r2
configure terminal
no ip route 192.168.1.0/24 10.0.1.0
ip route 192.168.1.0/24 10.0.1.0 bfd
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/1
     bfd interval 100 min_rx 100 multiplier 3
    ip route static bfd GigabitEthernet0/1 10.0.1.0
    ip route 192.168.1.0 255.255.255.0 GigabitEthernet0/1 10.0.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irb-bfd-15-e-book/irb-bfd-static-route.html
junos:
  cmd: |
    set routing-options static route 192.168.1.0/24 next-hop 10.0.1.0
    set routing-options static route 192.168.1.0/24 bfd-liveness-detection minimum-interval 100
    set routing-options static route 192.168.1.0/24 bfd-liveness-detection multiplier 3
  doc: https://www.juniper.net/documentation/us/en/software/junos/static-routing/topics/ref/statement/bfd-liveness-detection-routing-options-static-route.html
```

Verify the BFD session on both `r1` and `r2`:

```on:r1
info from state / bfd network-instance default
```

```on:r2
show bfd peers
```

```vendors
ios-xe:
  cmd: show bfd neighbors details
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irb-bfd-15-e-book/irb-bfd-static-route.html
```

Open **Capture** on `r1–r2` with the **BFD** preset (`udp port 3784`). You will see steady BFD Control packets with `State: Up (3)` and `TTL: 255`.

### What happened

While only `r1` had BFD enabled, `r1` sent `Down` packets and received no reply, so `r1` considered `to-r2` down and shifted traffic to `to-r3`. Once `r2` enabled BFD on `192.168.1.0/24`, `r2` answered `r1`'s `Down` with `Init`, both sides completed the three-way handshake to `Up`, and `r1` restored `to-r2` as active.

> **Think about it:** Why does RFC 5881 require `TTL = 255` on single-hop BFD packets? What attack would become possible if routers accepted BFD Control packets with any TTL?

## Part 2 — Asymmetric timer negotiation

### The idea

Unlike OSPF — where mismatched hello or dead timers prevent an adjacency from forming at all — BFD lets each router pick its own speed. A high-capacity core router and a modest branch router do not need identical timers; they negotiate the fastest rate both sides can safely handle, independently in each direction.

Even better, you can change BFD timers on a live link without dropping the session.

### How it works

Every BFD Control packet carries three timer parameters (RFC 5880 §6.8.3–§6.8.4):

- **Desired Min Transmit (TX) Interval:** the fastest interval this router *wants* to send packets.
- **Required Min Receive (RX) Interval:** the fastest interval this router can *receive* packets.
- **Detect Mult:** how many consecutive missed packets from the remote side trigger a failure.

For each direction, the slower side sets the pace:

| Value | Formula |
|---|---|
| `r1` actual send interval | `max(r1 Desired TX, r2 Required RX)` |
| `r2` actual send interval | `max(r2 Desired TX, r1 Required RX)` |
| `r2` detection time (noticing `r1` died) | `r1 Detect Mult × r1 actual send interval` |
| `r1` detection time (noticing `r2` died) | `r2 Detect Mult × r2 actual send interval` |

Notice the subtlety in RFC 5880 §6.8.4: each router uses the **remote** router's `Detect Mult` to compute its own detection time. When one side changes timers on an `Up` session, it sends a packet with the **Poll (`P`)** bit set; the neighbor replies with the **Final (`F`)** bit set, and the new rate takes effect seamlessly:

```mermaid
sequenceDiagram
  participant r1 as r1 (1000ms floor, Mult 3)
  participant r2 as r2 (300/200ms, Mult 4)
  r2->>r1: Control [P=1] TX=300ms, RX=200ms, Mult=4
  r1->>r2: Control [F=1] TX=1000ms, RX=1000ms, Mult=3
  Note over r1,r2: Both send every 1000ms, detect is 3s (r2) vs 4s (r1)
```

**Predict:** Virtual SR Linux enforces a 1,000 ms floor on BFD TX/RX intervals even when you configure `100000` µs (you saw `active-transmit-interval 1000000` in Task 1). When you configure `r2` with `TX=300 ms, RX=200 ms, Mult=4`, calculate (1) how often `r2` will actually send to `r1`, (2) `r2`'s detection time for `r1`, and (3) `r1`'s detection time for `r2`.

**Task 2.** On `r2` (FRR), create BFD profile `asym-srl` (`transmit-interval 300`, `receive-interval 200`, `detect-multiplier 4`) and apply it to the static route toward `r1`:

```on:r2
configure terminal
bfd
 profile asym-srl
  transmit-interval 300
  receive-interval 200
  detect-multiplier 4
 exit
exit
no ip route 192.168.1.0/24 10.0.1.0 bfd
ip route 192.168.1.0/24 10.0.1.0 bfd profile asym-srl
end
```

Inspect the negotiated session details on both `r2` and `r1`:

```on:r2
show bfd peer 10.0.1.0
```

```on:r1
info from state / bfd network-instance default
```

Check `r2`'s output (`Local timers` vs `Remote timers`) and `r1`'s `active-transmit-interval`, `active-receive-interval`, and `remote-multiplier`.

### What happened

Because virtual SR Linux floors its Required Min RX to `1000 ms`, `r2` slowed its actual transmit rate from `300 ms` to `max(300, 1000) = 1000 ms`. Even though both sides send once per second, their detection times are still asymmetric because of their multipliers: `r2` detects `r1` dead in `3 × 1000 ms = 3000 ms`, while `r1` detects `r2` dead in `4 × 1000 ms = 4000 ms`.

On hardware routers without a virtual timer floor, the exact same formula would yield `max(100, 200) = 200 ms` from `r1` (`600 ms` detect) and `max(300, 100) = 300 ms` from `r2` (`1200 ms` detect). In both cases, the session stays `Up` throughout the change via the Poll/Final handshake.

> **Think about it:** Why does RFC 5880 §6.8.7 apply up to 25% random jitter (subtracting 0–25% from each transmit interval) when sending BFD packets? What happens on a router with 500 BFD sessions if every session fires on the exact same millisecond?

## Part 3 — Sub-second failover for static routes

### The idea

Right now, `r1–r2` is protected by BFD, but `r2–r4` is not. If `r2` stops forwarding toward `r4`, `r4` still believes its primary route (`192.168.1.0/24` via `10.0.3.0`) is healthy because `r4 eth1` is still up. Return traffic from `h2` to `h1` gets blackholed at `r2`.

Binding BFD to `r4`'s primary static route closes the gap. The moment `bfdd` declares `10.0.3.0` down, it notifies `zebra`, which withdraws the primary route from the FIB and promotes the AD `50` floating backup via `r3` in under a second.

### How it works

BFD itself never touches the routing table; it acts as a fast event source for routing clients (`staticd` on FRR, `static_route_mgr` on SR Linux):

```mermaid
flowchart TD
  A[BFD session to 10.0.3.0 goes Down] --> B[bfdd notifies staticd / zebra]
  B --> C[Primary route AD 1 via r2 withdrawn from FIB]
  C --> D[Floating backup AD 50 via r3 promoted into FIB]
```

```show
title: BFD-triggered failover from r2 to r3
text: When r2 stops answering BFD, both r1 and r4 withdraw their primary routes and shift h1–h2 traffic onto r3 within a second.
simulate:
  - {path: [h1, r1, r2, r4, h2], label: "Normal traffic via r2", at: 0, color: "#2b8a3e"}
  - {from: r4, to: r2, label: "BFD timeout (Down)", at: 1.5, color: "#c92a2a"}
  - {path: [h1, r1, r3, r4, h2], label: "Failover traffic via r3", at: 2.6, color: "#e8590c"}
```

**Predict:** Once `r2–r4` runs BFD and you take `r2–r4` down while `h1` is pinging `h2` at 5 packets/second, roughly how many pings will be lost before traffic switches to `r3`?

**Task 3.** Enable BFD on the `r2–r4` static routes on both `r2` and `r4`:

```on:r2
configure terminal
no ip route 192.168.2.0/24 10.0.3.1
ip route 192.168.2.0/24 10.0.3.1 bfd
end
```

```on:r4
configure terminal
no ip route 192.168.1.0/24 10.0.3.0
ip route 192.168.1.0/24 10.0.3.0 bfd
end
```

Verify the new `r2–r4` BFD session on `r4`:

```on:r4
show bfd peers
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: |
    show bfd neighbors
    show ip route 192.168.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bfd/configuration/15-e/irb-bfd-15-e-book/irb-bfd-static-route.html
junos:
  cmd: show route 192.168.1.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```

**What if the primary path fails?** Start **Steady ping h1 → h2 (30 s)** from the **Tests** panel. While it runs, right-click the `r2–r4` link and choose **Take link down** (or run `labctl link routing-bfd r2:eth2 down`). Watch `show ip route 192.168.1.0/24` on `r4` flip to `10.0.4.0` (distance `50`) and run **Traceroute h1 → h2** to confirm traffic flows via `r3`. Bring `r2–r4` back up when done and watch traffic return to `r2`.

### What happened

The instant `r2–r4` stopped delivering BFD packets, `r4`'s BFD session transitioned `Up → Down`, `zebra` removed `10.0.3.0` from the kernel FIB, and the floating backup via `10.0.4.0` (`r3`) became active. With FRR's default 300 ms × 3 = 900 ms detection time (or carrier-down notification), only a handful of pings dropped before `h1 ↔ h2` recovered.

## Part 4 — Asynchronous mode vs Echo mode

### The idea

In Asynchronous mode (Parts 1–3), every BFD packet travels up to the neighbor's BFD daemon (control plane) to be processed. Running 50 ms timers across dozens of links can burn control-plane processor time on the neighbor.

**BFD Echo mode** (RFC 5880 §3.2, RFC 5881 §4) shifts the fast heartbeat into the neighbor's **forwarding plane**. Router A sends a UDP port **3785** packet addressed to *its own* IP address (with B's Ethernet Media Access Control (MAC) address). Router B does not hand it to `bfdd` at all — its normal IP forwarding table simply routes the packet straight back to A!

### How it works

Echo mode does not replace Asynchronous Control packets; it runs alongside them. Control packets on UDP **3784** still maintain the session and negotiate parameters, while fast Echo packets on UDP **3785** handle sub-second liveness:

```mermaid
sequenceDiagram
  participant r2 as r2 (FRR)
  participant r4 as r4 (FRR)
  Note over r2,r4: Async mode (UDP 3784): control plane to control plane
  r2->>r4: BFD Control (UDP 3784)
  r4->>r2: BFD Control (UDP 3784)
  Note over r2,r4: Echo mode (UDP 3785): looped by neighbor FIB
  r4->>r2: Echo (dst=10.0.3.1, UDP 3785)
  r2-->>r4: Looped by r2 FIB back to 10.0.3.1
```

Because Echo packets rely on the neighbor looping a packet straight back to the sender's IP on the same link, Echo mode only works on **single-hop** links (and fails if strict unicast Reverse Path Filtering drops packets whose source and destination belong to the same neighbor).

```show
title: BFD Echo mode (UDP 3785) alongside Control (UDP 3784)
text: After Task 4, Live mode on r2–r4 shows fast 50 ms Echo loops on UDP 3785 alongside Control packets on UDP 3784.
live:
  link: r2:eth2
  filter: udp port 3785 or udp port 3784
  color: "#2b8a3e"
simulate:
  - {from: r4, to: r2, label: "Echo dst=10.0.3.1 (UDP 3785)", at: 0, color: "#e8590c"}
  - {from: r2, to: r4, label: "Echo looped by FIB", at: 0.4, color: "#c2255c"}
  - {from: r2, to: r4, label: "Control (UDP 3784)", at: 1.2, color: "#1c7ed6"}
```

**Predict:** When you open **Capture** on `r2–r4` after enabling Echo mode with a 50 ms echo interval, what destination IP address and UDP port will you see inside the Echo packets sent by `r4` (`10.0.3.1`)?

**Task 4.** On both `r2` and `r4` (FRR), create BFD profile `fast-echo` (`transmit-interval 100`, `receive-interval 100`, `detect-multiplier 3`, `echo-mode`, `echo transmit-interval 50`, `echo receive-interval 50`) and bind it to the `r2–r4` static routes:

```on:r2
configure terminal
bfd
 profile fast-echo
  transmit-interval 100
  receive-interval 100
  detect-multiplier 3
  echo-mode
  echo transmit-interval 50
  echo receive-interval 50
 exit
exit
no ip route 192.168.2.0/24 10.0.3.1 bfd
ip route 192.168.2.0/24 10.0.3.1 bfd profile fast-echo
end
```

```on:r4
configure terminal
bfd
 profile fast-echo
  transmit-interval 100
  receive-interval 100
  detect-multiplier 3
  echo-mode
  echo transmit-interval 50
  echo receive-interval 50
 exit
exit
no ip route 192.168.1.0/24 10.0.3.0 bfd
ip route 192.168.1.0/24 10.0.3.0 bfd profile fast-echo
end
```

Verify Echo mode on `r4`, and capture `udp port 3785 or udp port 3784` on `r2–r4`:

```on:r4
show bfd peer 10.0.3.0
```

Look for `Echo mode: enabled` and `Echo transmit interval: 50` in `show bfd peer 10.0.3.0`, and watch UDP `3785` packets with `src=10.0.3.1, dst=10.0.3.1` looping every 50 ms in **Capture**.

### What happened

With Echo mode active, `r4` sends UDP `3785` packets addressed to itself (`10.0.3.1`) with `r2`'s Ethernet MAC. `r2`'s Linux FIB looks up `10.0.3.1`, finds it directly connected out `eth2`, and forwards the packet straight back without touching `r2`'s BFD daemon — testing `r2`'s actual forwarding path every 50 ms while control packets continue on UDP `3784`.

> **Think about it:** Why can't Echo mode work on a multi-hop BFD session (say, between two loopbacks three routers apart)?

## Implementation notes

| Behaviour | Nokia SR Linux 25.10 | FRRouting 10.4 | Standard / RFC note |
|---|---|---|---|
| **Timer units & floor** | Microseconds (`100000` = 100 ms); virtual SR Linux 25.10 overrides TX/RX below `1000000` µs (1 s) to `1000000` µs | Milliseconds (`100` = 100 ms); no 1 s floor | RFC 5880 encodes all intervals on the wire in microseconds; negotiation (`max(TX, remote RX)`) adapts automatically to the slower side. |
| **Static route binding** | Enabled per `nexthop` inside a `next-hop-group` (`failure-detection enable-bfd local-address <ip>`) | Inline on `ip route <prefix> <nh> bfd [profile <name>]` | Both keep BFD decoupled from route installation; SR Linux groups many routes onto one next-hop group session. |
| **Echo mode** | Not used on the `r1–r2` session (Asynchronous mode only) | Supported via `echo-mode` on single-hop peers (UDP 3785) | RFC 5880 §3.2 makes Echo mode optional; if a peer advertises `Required Min Echo RX = 0`, Echo is not used. |
| **Default timers** | Interface BFD timers configured explicitly | Default `transmit-interval 300`, `receive-interval 300`, `detect-multiplier 3` | Asymmetric negotiation (RFC 5880 §6.8.3) lets SR Linux and FRR interoperate without matching defaults. |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-bfd
```

## Further consideration

1. **False positives vs fast failover:** Setting BFD to `10 ms × 3 = 30 ms` catches real faults almost instantly, but a brief processor pause or microburst can flap the session and trigger an unnecessary routing storm. How do you choose BFD timers for a software router versus a hardware-offloaded core router?
2. **BFD damping and hold-down:** If a flaky optical link flaps ten times a second, sub-second BFD makes routing protocols reconverge ten times a second. How do BFD hold-down timers and interface carrier-delay protect the control plane?
3. **Single-hop vs multi-hop BFD:** Multi-hop BFD uses UDP port **4784** (RFC 5883) instead of 3784 and drops the `TTL = 255` requirement. Why would you run multi-hop BFD between BGP loopbacks, and what happens if an intermediate Equal-Cost Multi-Path (ECMP) link fails?
4. **Fate sharing with hardware offload:** Modern routers run BFD on line-card processors rather than the main route processor. What failure mode happens if the main control plane hangs while the line-card BFD engine keeps answering hellos?

## Reference

- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880): Bidirectional Forwarding Detection (BFD) — §3.2 Asynchronous vs Echo mode, §6.2 state machine, §6.8.3–§6.8.4 timer negotiation and detection time, §6.8.7 jitter (Parts 1–4)
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881): BFD for IPv4 and IPv6 (Single Hop) — UDP port 3784, Echo port 3785, and TTL = 255 GTSM check (Parts 1, 4)
- [RFC 5883](https://www.rfc-editor.org/rfc/rfc5883): BFD for Multihop Paths — UDP port 4784 (Further consideration)
- [Nokia SR Linux 25.10 BFD Configuration](https://documentation.nokia.com/srlinux/): `/bfd subinterface` timers in microseconds and `next-hop-groups` `enable-bfd` (Parts 1–2, Implementation notes)
- [FRRouting 10.4 BFD (`bfdd`)](https://docs.frrouting.org/en/latest/bfd.html): BFD profiles, `ip route ... bfd`, `echo-mode`, and `show bfd peer` (Parts 1–4, Implementation notes)
