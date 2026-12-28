# Fast failure detection with BFD

## Before you start

- `ospf-external-stub-nssa-nssa`: the Open Shortest Path First (OSPF) database, the Router-LSA in which each router describes its own links, and how Shortest Path First (SPF) picks the path with the lowest total cost.
- `routing-bfd`: what a Bidirectional Forwarding Detection (BFD) session is, and how its timers and detection multiplier work.

## Scenario

Four Area 0 routers carry traffic between host `h1` and host `h2` across a redundant diamond. `r1` and `r3` run Nokia SR Linux; `r2` and `r4` run FRRouting (FRR). Every OSPF adjacency is `Full`. The primary north path (`r1–r2–r4`, total cost `20`) carries all traffic. The south path (`r1–r3–r4`, cost `40`) waits as a backup.

In this lab you bind **BFD** to OSPF on the north path. Then a link failure triggers failover in seconds or less, instead of waiting for OSPF's 40-second Dead timer.

| Node | Platform | Role | Loopback (Router ID) | Primary North Interfaces |
|------|----------|------|----------------------|--------------------------|
| `r1` | SR Linux | West edge | `10.255.0.1/32` | `e1-2` `10.0.1.0/31` → r2 (cost 10) |
| `r2` | FRR | North primary transit | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |
| `r4` | FRR | East edge | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → r2 (cost 10) |

## Concepts for this lab

Everything you need for this lab is taught here. For the full story of OSPF convergence, read `ospf-reading-convergence-and-operations`.

### Why OSPF's Dead timer is too slow, and why fast Hellos are risky

When a link breaks, traffic is lost until every router has moved to a new path. That time is the sum of five stages:

1. **Failure detection:** a router notices the neighbor is gone.
2. **Link-State Advertisement (LSA) origination:** it builds a new LSA without the link.
3. **Flooding:** the LSA reaches every router in the area.
4. **SPF calculation:** each router recomputes its paths.
5. **Forwarding Information Base (FIB) update:** the new routes reach the forwarding tables.

A pulled cable is the easy case: the interface goes down, and OSPF knows at once. The hard case is a *silent* failure. A Layer 2 switch or optical box in the middle drops frames but keeps the Ethernet carrier up. Now OSPF only notices when Hellos stop arriving. It waits for its **`RouterDeadInterval` (`40` seconds by default)** before it declares the neighbor down. That one wait dwarfs every other stage.

Why not simply send OSPF Hellos every `100 ms`? OSPF's Hello timers count whole seconds (Request for Comments (RFC) 2328 Appendix C), and OSPF runs in the router's routing process, which sits on the control plane next to flooding and SPF. RFC 5880 warns that very short packet intervals can make a system CPU-bound, and that this has been seen repeatedly in other periodic Hello-based protocols ([RFC 5880 §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-7)). BFD's own design puts the detector in the forwarding engine ([RFC 5880 §2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)).

### How BFD protects OSPF (RFC 5880 and RFC 5881)

**BFD (Request for Comments (RFC) 5880)** splits one question, "is my neighbor still there?", away from routing. Think of a smoke detector wired to a building's sprinklers. A tiny, dedicated device watches all the time, and the moment it trips, the bigger system acts.

BFD is that detector. It sends small packets across the wire continuously. RFC 5880 §2 designs it to run in the forwarding engine where forwarding and control are separate, though it may also run in the control engine. The instant packets stop arriving, it tells OSPF, Border Gateway Protocol (BGP) or static routes.

```figure
type: header
title: BFD control packet, as sent on the r2–r4 session
note: "Layout from RFC 5880 §4.1."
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

The fields that matter in this lab:

- **Transport and anti-spoofing.** Single-hop BFD runs over **User Datagram Protocol (UDP) port `3784`** (RFC 5881 §4), sent with **Time to Live (TTL) = 255** (RFC 5881 §5). Every routed hop lowers the TTL, so a packet from even one hop away arrives with `TTL <= 254`. Accepting only `TTL = 255` drops off-link spoofing in a single check.
- **Session states and discriminators.** Peers walk `Down → Init → Up` in Asynchronous Mode. Each packet carries two 32-bit IDs, `My Discriminator` and `Your Discriminator`, so each side can tell its sessions apart.
- **Timer negotiation (RFC 5880 §6.8).** Each router advertises its `Desired Min TX` (Transmit), `Required Min RX` (Receive) and `Detect Multiplier`. The slower side always sets the pace, so neither peer is overwhelmed:
  - `Effective TX = max(local Desired Min TX, remote Required Min RX)`
  - `Detection Time = Effective TX × Detect Multiplier` (the sender's multiplier, RFC 5880 §6.8.4)

An example. Router A asks for `300 ms` transmit and receive intervals, multiplier `3`. Router B has a `1000 ms` software floor, multiplier `3`. Router A must slow down to `max(300 ms, 1000 ms) = 1000 ms`. Detection then takes **`3 s`** (`1000 ms × 3`). When both peers can do `300 ms` × `3`, detection drops to **`900 ms`**. That is over 40× faster than OSPF's 40-second Dead timer.

One BFD session per link can serve several clients at once: OSPF, BGP and static routes. None of them needs its own keepalives. When three packets in a row go missing (multiplier `3`), BFD alerts every registered client at once. OSPF then tears down the neighbor and floods a new Router-LSA.

Sharing one session is what BFD's authors intended: several sessions to the same endpoint have no additional value. BFD's role is advisory: it reports the change, and each protocol then uses its own mechanisms to act on it ([RFC 5882 §2](https://www.rfc-editor.org/rfc/rfc5882.html#section-2)). The smoke detector raises the alarm; it doesn't choose which way people leave the building.

When does OSPF ask BFD for a session? Without strict mode, RFC 9355 §4 says an implementation should start BFD only in `2-Way` or greater. FRR, for example, starts a neighbor's BFD session when the neighbor reaches 2-Way (`ospf_bfd_trigger_event()` in `ospfd/ospf_bfd.c`). RFC 9355 Strict-Mode works the other way round: it holds OSPF in `Init` until BFD is `Up` first.

Step through a BFD session coming up on `r1`–`r2` once OSPF asks for it:

```show
title: BFD goes Down, Init, Up with discriminators
text: "A real capture on r2's eth1 as Task 1 turns BFD on for OSPF. Every packet is UDP to port 3784 with TTL 255. Times count from r1's first packet."
simplifies: "The first seven packets of the session; after them each side keeps sending one Up packet at the agreed pace."
scene:
  type: ladder
  from: "ospf-convergence-bfd, capture on r2 eth1 during Task 1 (throwaway run, Dec 21)"
  parties: [{r1: "r1 (SR Linux)"}, {r2: "r2 (FRR)"}]
start: {mark: {r1: {text: "Down", tone: muted}, r2: {text: "Down", tone: muted}}}
simulate:
  - caption: "r1 starts the session. It is Down, names itself with My Discriminator 16385, and doesn't know r2's number yet, so Your Discriminator is 0. It asks for 1000 ms both ways, with multiplier 3."
    send:
      - {from: r1, to: r2, label: "Down, mine 16385, yours 0", time: "0 s", pdu: {proto: BFD Control, State: Down, My Discr: "16385", Your Discr: "0", Desired Min TX: 1000 ms, Required Min RX: 1000 ms, Detect Mult: "3", TTL: "255"}, tag: [State, My Discr, Your Discr]}
  - caption: "No answer yet, so r1 sends the same again 0.78 s later."
    send:
      - {from: r1, to: r2, label: "Down, mine 16385, yours 0", time: "+0.777 s", pdu: {proto: BFD Control, State: Down, My Discr: "16385", Your Discr: "0", Desired Min TX: 1000 ms, Required Min RX: 1000 ms, Detect Mult: "3", TTL: "255"}, tag: [State]}
  - caption: "r2 hears a Down peer, moves to Init and answers with its own number, 2047654582, echoing r1's 16385 so r1 knows the reply belongs to this session. Not yet Up, r2 also sends no faster than 1000 ms (RFC 5880 §6.8.3)."
    send:
      - {from: r2, to: r1, label: "Init, mine 2047654582, yours 16385", time: "+1.100 s", pdu: {proto: BFD Control, State: Init, My Discr: "2047654582", Your Discr: "16385", Desired Min TX: 1000 ms, Required Min RX: 1000 ms, Detect Mult: "3", TTL: "255"}, new: [State, My Discr, Your Discr], tag: [State, Your Discr]}
    mark: {r2: {text: "heard r1 (Init)", tone: warn}}
  - caption: "r1 sees Init from a peer that knows its number, so it goes Up and says so, now naming r2's number. r2 goes Up in turn."
    send:
      - {from: r1, to: r2, label: "Up, yours 2047654582", time: "+1.104 s", pdu: {proto: BFD Control, State: Up, My Discr: "16385", Your Discr: "2047654582", Desired Min TX: 1000 ms, Required Min RX: 1000 ms, Detect Mult: "3"}, new: [State, Your Discr], tag: [State, Your Discr]}
    mark: {r1: {text: "Up", tone: ok}, r2: {text: "Up", tone: ok}}
  - caption: "Once Up, r2 asks for its configured 300 ms. A change of timers needs the Poll flag, which says: confirm you've seen this."
    send:
      - {from: r2, to: r1, label: "Up + Poll: 300 ms", time: "+1.104 s", pdu: {proto: BFD Control, State: Up, Flags: Poll, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: "3"}, new: [Flags, Desired Min TX, Required Min RX], tag: [Flags, Desired Min TX]}
  - caption: "r1 confirms with the Final flag, but its own values stay at 1000 ms: it won't receive faster than once a second."
    send:
      - {from: r1, to: r2, label: "Up + Final, still 1000 ms", time: "+1.106 s", pdu: {proto: BFD Control, State: Up, Flags: Final, Desired Min TX: 1000 ms, Required Min RX: 1000 ms, Detect Mult: "3"}, new: [Flags], tag: [Flags, Required Min RX]}
  - caption: "The slower side sets the pace. r2 wants 300 ms but r1 receives every 1000 ms at most, so both send about once a second (0.8 to 1.0 s apart in the capture: RFC 5880 §6.8.7 has senders trim each gap at random by up to 25%). Each side declares the link dead after 3 missed packets: 3 × 1000 ms = 3 s."
    send:
      - {from: r2, to: r1, label: "Up, every ~1 s", time: "+2.096 s", pdu: {proto: BFD Control, State: Up, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: "3"}, tag: [State]}
    mark: {r1: {text: "Up, 1 s pace", tone: ok}, r2: {text: "Up, 1 s pace", tone: ok}}
```

<details class="deeper"><summary>Going deeper: what happens between "BFD Down" and the new route (RFC 5880, RFC 5882)</summary>

When the detection time passes with nothing received, the router sets its session to Down with **Diagnostic 1** (Control Detection Time Expired) and tells every client that registered that neighbor. Other diagnostics tell a different story: `3` means the peer itself said Down, `7` means someone shut the session administratively. Read the diagnostic before you blame the link.

RFC 5882 §4.2.1 says what a client such as OSPF should do with the news: signal the lack of connectivity, and if there is no explicit mechanism for that, emulate a control protocol timeout for the neighbor. OSPF tears down the neighbor ([RFC 5882 §10.1.2](https://www.rfc-editor.org/rfc/rfc5882.html#section-10.1.2)). From there it is the ordinary path: the neighbor leaves the table, the router re-originates its Router-LSA without the link, floods it, and every router runs SPF after its throttle delay.

Two things BFD does **not** do. It does not bring an adjacency back: once the link works again, OSPF must re-form the adjacency through Hellos and a database exchange, and only then does BFD start a new session for it. And it adds nothing when the interface itself goes down: a pulled cable is reported by the interface at once, and OSPF reacts to that without BFD. BFD earns its keep on **silent** failures, where frames stop but the carrier stays up.

A flapping BFD session can make OSPF flap with it. RFC 5882 §3.1 lets an implementation hide rapid Up/Down/Up transitions from its clients; without such hysteresis, OSPF's LSA and SPF throttles (next lab) are what protect the rest of the area.

Timer values are platform-dependent. Where BFD runs in software on the control-plane processor, the smallest interval it will negotiate depends on the platform, its processor and its load; where the forwarding hardware generates and checks the packets, much shorter intervals are possible. This lab measures what its own routers accept (the `1000 ms` in `r2`'s remote timers); for a real network, use the vendor's documented minimum for the exact model and software release.

</details>

### Reading `show bfd peers` on FRR

Look for three things in `show bfd peers`:

- `Status: up` means the session is active.
- `peer <ip> vrf default interface <if>` names the neighbor and the link.
- `Local timers` are what this router asks for; `Remote timers` are what the peer advertises. Apply the slower-side rule to the two, and you have the link's real pace and detection time.

On SR Linux, `info from state bfd network-instance default peer *` reports the same session state (`up`). It shows the negotiated transmit and receive intervals in microseconds.

```show
title: Reading r2's show bfd peers, local against remote
text: "r2 has two BFD sessions after Task 1: one to r1 (SR Linux) on eth1 and one to r4 (FRR) on eth2. The slower-side rule shows up in the timer blocks."
simplifies: "The RTT and echo lines are left out of each peer block."
scene: {type: terminal, host: "r2 (FRR 10.4.1), then r1", prompt: "#", from: "ospf-convergence-bfd, r2 and r1 20 s after Task 1 (throwaway run, Dec 21)"}
simulate:
  - caption: "The session to r1. Status up; ID is r2's own discriminator and Remote ID is r1's, the two numbers every packet carries. Peer Type dynamic: OSPF asked for this session."
    run:
      cmd: show bfd peers
      out: |
        BFD Peers:
        	peer 10.0.1.0 vrf default interface eth1
        		ID: 2047654582
        		Remote ID: 16385
        		Status: up
        		Uptime: 21 second(s)
        		Peer Type: dynamic
      hl: {"Status: up": ok, "ID: 2047654582": info, "Remote ID: 16385": info}
  - caption: "Local timers: r2 asks for 300 ms. Remote timers: r1 advertises 1000 ms. The slower one wins, so this session runs at 1000 ms, and a loss is noticed after 3 × 1000 ms = 3 s."
    run:
      cmd: ""
      out: |
        		Local timers:
        			Detect-multiplier: 3
        			Receive interval: 300ms
        			Transmission interval: 300ms
        		Remote timers:
        			Detect-multiplier: 3
        			Receive interval: 1000ms
        			Transmission interval: 1000ms
      hl: {"Receive interval: 300ms": info, "Receive interval: 1000ms": warn}
  - caption: "The session to r4, FRR on both ends: 300 ms each way, so nothing slows it down. A loss there is noticed after 3 × 300 ms = 900 ms."
    run:
      cmd: ""
      out: |
        	peer 10.0.3.1 vrf default interface eth2
        		Status: up
        		Local timers:
        			Receive interval: 300ms
        			Transmission interval: 300ms
        		Remote timers:
        			Receive interval: 300ms
        			Transmission interval: 300ms
      hl: {"peer 10.0.3.1": info, "300ms": ok}
  - caption: "On r1, the same session in SR Linux's state tree, in microseconds: r1 has heard r2 offer to receive every 300000 µs, yet r1 transmits and receives every 1000000 µs, 1 s."
    run:
      cmd: info from state bfd network-instance default peer *
      out: |
            peer 16385 {
                remote-discriminator 2047654582
                session-state UP
                remote-minimum-receive-interval 300000
                active-transmit-interval 1000000
                active-receive-interval 1000000
                remote-multiplier 3
      hl: {"session-state UP": ok, "300000": info, "active-transmit-interval 1000000": warn}
```

## Turn on BFD for OSPF on the north path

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

First, run **Traceroute h1 → h2** from **Tests**. It should show `h1 → h2` crossing the primary north path (`r1–r2–r4`).

**Predict.** You will configure `300 ms` × multiplier `3` on SR Linux `r1` and enable `ip ospf bfd` on FRR `r2` and `r4`. Will `r1–r2` and `r2–r4` negotiate the same detection time? Or will containerized SR Linux enforce a higher software timer floor? Use the slower-side rule from the Concepts to work out each link's detection time before you look.

**Task 1.** Enable BFD for OSPF on the primary north path (`r1–r2` and `r2–r4`). On SR Linux `r1`, enable BFD on `ethernet-1/2.0` (`300000` microseconds = `300 ms`, multiplier `3`) and bind OSPF to it. On FRR `r2` and `r4`, enable `ip ospf bfd`:

```on:r1
enter candidate
set / bfd subinterface ethernet-1/2.0 admin-state enable
set / bfd subinterface ethernet-1/2.0 desired-minimum-transmit-interval 300000
set / bfd subinterface ethernet-1/2.0 required-minimum-receive 300000
set / bfd subinterface ethernet-1/2.0 detection-multiplier 3
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 failure-detection enable-bfd true
commit now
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
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/interface-edit-protocols-ospf.html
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

Inspect both BFD sessions on `r2` and `r1`:

```on:r2
show bfd peers
```

```on:r1
info from state bfd network-instance default peer *
```

Look closely at the negotiated timers on `r2`. Compare the `Remote timers` line of each peer:

```text
peer 10.0.1.0 vrf default interface eth1
    Status: up
    Local timers:  Receive interval: 300ms   Transmission interval: 300ms  Detect-multiplier: 3
    Remote timers: Receive interval: 1000ms  Transmission interval: 1000ms Detect-multiplier: 3

peer 10.0.3.1 vrf default interface eth2
    Status: up
    Local timers:  Receive interval: 300ms   Transmission interval: 300ms  Detect-multiplier: 3
    Remote timers: Receive interval: 300ms   Transmission interval: 300ms  Detect-multiplier: 3
```

**Measure convergence (optional drill).** Start **Paced ping h1 → h2 (failover drill, 8 s)** from **Tests**. It sends `10 packets/s`, so each dropped packet equals `100 ms` of outage. While it runs:

1. Right-click `r1–r2` on the topology and choose **Take link down (pull the cable)**.
2. Wait 3 seconds, then choose **Bring link up**.
3. Open **Flows → History**. It shows the exact millisecond OSPF flooded its updated Router-LSA and shifted traffic to `r3`.

Step through what BFD does in that drill, packet by packet:

```show
title: "BFD keepalives (UDP 3784) protecting the primary north path"
text: "After Task 1, Live mode animates real BFD UDP 3784 packets on r1:e1-2. Simulate steps through BFD on r1–r2 detecting a failure and OSPF moving h1's traffic to r3."
live: {link: "r1:e1-2", filter: "udp port 3784", label: "BFD Up", color: "#1c7ed6"}
simulate:
  - caption: "BFD runs beside OSPF on r1–r2, Control packets with UDP destination port 3784 and TTL 255. r1 advertises 1000 ms, its software floor, and r2 asks for 300 ms; the slower side wins, so both send every 1000 ms with multiplier 3."
    send:
      - {from: r1, to: r2, label: "BFD (UDP 3784)", color: "#1c7ed6", pdu: {proto: BFD Control, Dst port: UDP 3784, State: Up, Desired Min TX: 1000 ms (SR Linux floor), Detect Mult: 3, TTL: 255}, tag: [State, Desired Min TX]}
      - {from: r2, to: r1, label: "BFD (UDP 3784)", color: "#1c7ed6", at: 0.4, pdu: {proto: BFD Control, Dst port: UDP 3784, State: Up, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: 3, TTL: 255}, tag: [State, Desired Min TX]}
  - caption: "h1's traffic with destination address h2 crosses the north path, r1–r2–r4, the lowest-cost path."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "h1 → h2 (north)", color: "#e8590c"}
  - caption: "The r1–r2 link stops carrying packets. After three missed intervals, 3 s, r1's BFD session expires with Diagnostic 1 (detection time expired). Its Down packet can't cross the dead link, but BFD tells OSPF on r1 at once, instead of OSPF waiting out its 40-second dead interval."
    links: {r1:e1-2: down}
    send:
      - {from: r1, to: r2, label: "Link failure → BFD Down!", color: "#c92a2a", drop: "link down", pdu: {proto: BFD Control, State: Down, Diag: 1 (detection time expired)}, new: [State, Diag], tag: [State, Diag]}
    ports: {r1:e1-2: {text: "BFD down", tone: bad}}
  - caption: "OSPF on r1 drops r2 as a neighbor, re-originates its Router-LSA without the r1–r2 link and runs SPF. The south path via r3 is now best, and h1's traffic reroutes."
    send:
      - {path: [h1, r1, r3, r4, h2], label: "Traffic reroutes via r3", color: "#2b8a3e"}
```

### What happened

BFD brought up sessions on both north links by itself. You never named a peer: OSPF registered its neighbors with `bfdd` (FRR) and with SR Linux BFD. FRR ↔ FRR (`r2–r4`) negotiated `300 ms × 3 = 900 ms` detection. Containerized SR Linux (`r1`) enforces a `1000 ms` software BFD floor, so `r1–r2` detects in `1000 ms × 3 = 3 s`. That is still more than 13× faster than OSPF's 40-second Dead timer.

<details class="deeper"><summary>Going deeper: SR Linux software BFD floor and inspection</summary>

Even when you configure `300000` us (`300 ms`) on `r1`, containerized SR Linux (`ixr-d2l`) advertises a `1000 ms` software BFD floor (`3 s` detection at multiplier `3`). That is this lab's measurement for the virtual router.

RFC 5880 §2 designs BFD to run in the forwarding engine where forwarding and control are separate, so on a physical platform the minimum interval depends on the model and release. Check Nokia's documentation for it.

SR Linux 25.10 has no top-level `show bfd` command. Inspect live sessions with `info from state bfd network-instance default peer *`.

</details>

Step through what each north link negotiated in Task 1:

```show
title: The slower side sets the pace on r1–r2
text: r1 (SR Linux) asks for 300 ms but advertises its 1000 ms software floor; r2 and r4 (FRR) run 300 ms × 3.
simplifies: One packet each way per link; the session is already Up.
simulate:
  - caption: r1's packets say it can't receive faster than 1000 ms. r2 may not send faster than r1 will receive, so r2 slows to 1000 ms on that link.
    send:
      - {from: r1, to: r2, label: "BFD · RX 1000", color: "#1c7ed6", pdu: {proto: BFD Control, State: Up, Desired Min TX: 1000 ms, Required Min RX: 1000 ms, Detect Mult: 3}, tag: [Required Min RX]}
      - {from: r2, to: r1, label: "BFD · every 1000 ms", color: "#1c7ed6", at: 0.4, pdu: {proto: BFD Control, State: Up, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: 3}, tag: [Desired Min TX]}
    ports: {r1:e1-2: {text: detect 3 s, tone: warn}, r2:eth1: {text: detect 3 s, tone: warn}}
  - caption: Both sides of r1–r2 send every 1000 ms, so each needs 1000 ms × 3 = 3 s of silence to declare the other dead.
  - caption: On r2–r4 both ends are FRR at 300 ms, so detection there is 300 ms × 3 = 900 ms.
    send:
      - {from: r2, to: r4, label: "BFD · 300 ms", color: "#1c7ed6", pdu: {proto: BFD Control, State: Up, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: 3}, tag: [Desired Min TX]}
      - {from: r4, to: r2, label: "BFD · 300 ms", color: "#1c7ed6", at: 0.4, pdu: {proto: BFD Control, State: Up, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: 3}, tag: [Desired Min TX]}
    ports: {r2:eth2: {text: detect 900 ms, tone: ok}, r4:eth1: {text: detect 900 ms, tone: ok}}
```

```quiz
question: "You configured `300 ms` × 3 on `r1`, but `r1`–`r2` detects failures in 3 s. Why?"
choices:
  - text: "Containerized SR Linux advertises a 1000 ms floor, and the slower side sets the pace"
    correct: true
    why: "Each side sends no faster than the peer's Required Min RX, so the link runs at 1000 ms and detection is 1000 ms × 3."
  - text: "FRR on r2 rounds every BFD timer up to one second"
    why: "r2 runs 300 ms on r2–r4 and detects in 900 ms there. Only the SR Linux side is slower."
  - text: "BFD always uses the OSPF Hello interval divided by 10"
    why: "BFD timers are separate from OSPF's; that independence is the point of BFD."
```

```quiz
question: "Why use BFD instead of setting OSPF Hellos to 100 ms?"
choices:
  - text: "BFD packets are smaller, so they use less bandwidth"
    why: "Size isn't the issue. The risk is that a busy routing process misses its own fast Hellos."
  - text: "BFD is a tiny dedicated check that can run outside the routing process, so a busy CPU doesn't drop adjacencies"
    correct: true
    why: "Fast Hellos run inside OSPF next to flooding and SPF; one busy second can tear down healthy neighbors."
  - text: "OSPF can't send Hellos faster than once a second"
    why: "FRR, for one, allows sub-second Hellos. They are just risky, for the CPU reason above."
```

```quiz
question: "Why does single-hop BFD insist on TTL 255?"
choices:
  - text: "So the packet can cross up to 255 routers"
    why: "Single-hop BFD never crosses a router. 255 is a check, not a budget."
  - text: "A packet with TTL 255 can only have come from a directly connected sender"
    correct: true
    why: "Every router hop lowers the TTL, so anything below 255 was routed from elsewhere and is dropped (RFC 5881 §5)."
  - text: "It makes BFD packets higher priority"
    why: "TTL has nothing to do with queuing priority; it is purely an anti-spoofing check here."
```

## Explore: break r1–r2 and measure it

### Change one thing, run, compare

You enabled BFD by hand. Now measure what it buys. Open the **Viewer** and its **Experiments** tab. Along
the top is a strip of levers for this lab:

| Lever | What it sets | The commands it types |
|---|---|---|
| **Failure** | What breaks a second into the run: `r1–r2` *goes silent* (every frame dropped, both interfaces stay up, as when a switch or optical box in the middle fails), or the cable is pulled (both interfaces go down) | nothing: the run puts it in and repairs it |
| **BFD on r1–r2–r4** | Task 1's BFD for OSPF, on or off | `r1`: `... failure-detection enable-bfd true`; `r2`, `r4`: `ip ospf bfd` (or `no ip ospf bfd`) |
| **Hello / dead on r1–r2** | OSPF's own timers on both ends of `r1–r2`: 10 s / 40 s (the default), 3 s / 12 s or 1 s / 4 s | `r1`: `... hello-interval 1`, `... dead-interval 4`; `r2`: `ip ospf hello-interval 1`, `ip ospf dead-interval 4` |

**▶ Run** sets the levers, waits until the `r1–r2` adjacency and its BFD session are up again, then
starts a probe: `h1` pings `h2` about 100 times a second. A second later the failure goes in, and the run
follows OSPF until traffic is back, then repairs the link. **Commands run** shows every line it typed.
**Reset** puts back Task 1's design: BFD on, 10 s / 40 s.

A run gives four tiles: **Downtime** (from the last answer before the gap to the first one after it),
**Detected in** (from the failure to the first router declaring its neighbor down), **Flooded to all**
(from the first copy of the new Router-LSA on any link to the last router receiving it, matched by its
sequence number) and **Probes lost**. Under them is a verdict in plain words (open **Why**).

Then comes the **event strip**: one lane for the probe and one per router, on a time axis that grows by tens (1 ms,
10 ms, 100 ms, 1 s, 10 s) so a 2 ms flood and a 40 s timer fit on one line. ■ is an adjacency going down,
▲ a new LSA sent, ● a router receiving it, Σ an SPF run, ➜ a route changing, ✔ traffic back.

The list
under the strip gives each event's time and where it was measured: `r2`'s and `r4`'s FRR logs, SPF
counters and routes, and the recorder's captures on every link. **▶ Replay** walks through them in order.
**Pin this run** keeps a run: the next one is drawn gray under it, and every tile says "pinned: …".

```show
title: BFD against the dead interval, on a silent failure
text: "Simulated, with the numbers of runs 1 and 2 below: r1–r2 stops carrying frames while both interfaces stay up."
start:
  ports:
    r1:e1-2: {text: "BFD up", tone: ok}
    r2:eth1: {text: "BFD up", tone: ok}
tables:
  "Runs":
    columns: [run, detected in, downtime, probes lost]
    rows:
      - [BFD on, "–", "–", "–"]
      - [BFD off, "–", "–", "–"]
simulate:
  - caption: h1's probe crosses the north path, r1–r2–r4. BFD packets cross r1–r2 every second in each direction (r1, SR Linux, will not go faster), and OSPF Hellos every 10 seconds.
    send:
      - {path: [h1, r1, r2, r4, h2], label: "probe", color: "#e8590c"}
      - {from: r1, to: r2, label: "BFD Up", pdu: {proto: BFD Control, State: Up, Desired Min TX: 1000 ms, Detect Mult: 3}, tag: [State, Desired Min TX], color: "#1c7ed6", at: 0.3}
      - {from: r2, to: r1, label: "BFD Up", pdu: {proto: BFD Control, State: Up, Desired Min TX: 300 ms, Required Min RX: 300 ms, Detect Mult: 3}, tag: [State, Desired Min TX], color: "#1c7ed6", at: 0.6}
  - caption: Something between r1 and r2 starts dropping every frame. Both interfaces stay up, so neither router is told; the probe's packets are lost.
    links: {r1:e1-2: blocked}
    send:
      - {path: [h1, r1, r2], label: "probe", color: "#e8590c", drop: "silent link"}
      - {from: r2, to: r1, label: "BFD Up", pdu: {proto: BFD Control, State: Up, Desired Min TX: 300 ms, Detect Mult: 3}, tag: [State], color: "#1c7ed6", at: 0.4, drop: "silent link"}
  - caption: Three BFD packets in a row never arrive. BFD declares the session down and tells OSPF at once, which deletes the neighbor. In run 1 the first router noticed 2.51 s after the failure.
    ports: {r1:e1-2: {text: "BFD down", tone: bad}, r2:eth1: {text: "BFD down", tone: bad}}
    tables: {"Runs": {set: [[BFD on, "2.51 s", "…", "…"]]}}
  - caption: r1 and r2 each flood a new Router-LSA without the r1–r2 link. It reaches every router in about 2 ms.
    send:
      - {from: r1, to: r3, label: "LSU r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Adv Router: 10.255.0.1, Removed: r2 link}, tag: [LSA, Removed], color: "#1c7ed6"}
      - {from: r3, to: r4, label: "LSU r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Adv Router: 10.255.0.1, Removed: r2 link}, tag: [LSA, Removed], color: "#1c7ed6", at: 0.4}
      - {from: r4, to: r2, label: "LSU r1", pdu: {proto: OSPF LS Update, LSA: Router-LSA 10.255.0.1, Adv Router: 10.255.0.1, Removed: r2 link}, tag: [LSA, Removed], color: "#1c7ed6", at: 0.8}
  - caption: The routers run SPF and move to the south path. r4's route back toward h1 changes 12 ms later; r1 (SR Linux) waits about a second before its SPF. Traffic is back 3.35 s after the failure.
    send:
      - {path: [h1, r1, r3, r4, h2], label: "probe", color: "#2b8a3e"}
    tables: {"Runs": {set: [[BFD on, "2.51 s", "3.35 s", "295"]]}}
  - caption: Run 2, BFD off. Now only the Hellos can tell. r2 waits its whole 40 s dead interval from the last Hello it heard, 31.9 s after the failure, and only then floods and reroutes.
    ports: {r1:e1-2: {text: "dead 40 s", tone: warn}, r2:eth1: {text: "dead 40 s", tone: warn}}
    tables: {"Runs": {set: [[BFD off, "31.9 s", "33.0 s", "2,925"]]}}
```

**Predict:** the card showed a silent failure with BFD on and off. Can 1 s Hellos come close to BFD? And when the cable is
pulled instead, does BFD matter at all?

1. **Reset**, then **▶ Run**: the finished design on a silent failure. **Pin this run**.
2. **BFD on r1–r2–r4** Off, **▶ Run**. (It takes about 40 seconds.)
3. Still with BFD off, **Hello / dead on r1–r2** 1 s / 4 s, **▶ Run**.
4. **BFD on r1–r2–r4** On, **Hello / dead on r1–r2** 10 s / 40 s, **Failure** Pull the r1–r2 cable, **▶ Run**.

Pick any earlier run from the list to read it again, and pin a different one to compare against.
**Reset** when you're done, so the checks see the finished design.

### What happened

| Run | Levers | Detected in | Flooded to all | Downtime | Probes lost |
|---|---|---|---|---|---|
| 1 | Silent, BFD on, 10 s / 40 s | 2.51 s (BFD; `r1`'s new LSA shows it) | 2.0 ms | 3.35 s | 295 |
| 2 | Silent, BFD off | 31.9 s (dead interval, `r2`) | 5.3 ms | 33.0 s | 2,925 |
| 3 | Silent, BFD off, 1 s / 4 s | 3.15 s (dead interval, `r2`) | 1.8 ms | 4.19 s | 372 |
| 4 | Cable pulled, BFD on | 4.8 ms (interface down, `r2`) | 1.3 ms | 1.04 s | 92 |

Run 1 against run 2 is this lab in one line: "BFD noticed the failure in 2.51 s; without it the dead
interval took 31.9 s." Three more silent-failure runs with BFD on, made with a drop filter on `r2`'s `eth1`, lost traffic for 3.39–3.59 s.

Why 31.9 s and not 40? The dead interval counts from the last Hello heard. The last Hello had come about 8 s before
the failure, so the timer ran out 31.9 s after it.

`r1` noticed first in run 1: its new
Router-LSA left at 2.51 s, and `r2` logged the neighbor down at 2.99 s. Each declares the session down
after three missed packets at the other side's pace, so neither can take more than 3 s.

Run 3 shows the other way to detect faster: 1 s Hellos and a 4 s dead interval came close to BFD
(3.15 s). It costs a Hello every second on every link, handled by the routing process itself, which is
why the Concepts call fast Hellos risky.

Run 4 is the cable pull. Both interfaces lost carrier, so `r2` knew in 4.8 ms whatever BFD was doing.
Yet traffic was lost for 1.04 s. The new LSAs reached every router in 1.3 ms. The rest was the
waiting before SPF, chiefly on `r1` (SR Linux waits 1 s by default). The next lab tunes those waits.

In every run the flood took a few milliseconds. Detection is what BFD changes; flooding was never
the slow part.

```quiz
question: "In run 4 the cable was pulled with BFD on. `r2` knew in 4.8 ms, yet traffic was lost for 1.04 s. Where did the time go?"
choices:
  - text: "Waiting before SPF, chiefly on r1, where SR Linux waits about 1 s by default"
    correct: true
    why: "The flood took 1.3 ms. Detection and flooding were fast; the SPF delay dominated, which the next lab tunes."
  - text: "BFD's 3 s detection on r1–r2"
    why: "With the cable pulled, both interfaces lost carrier at once, so BFD wasn't needed to notice."
  - text: "Flooding the new Router-LSA across the area"
    why: "The flood took 1.3 ms in this run, and no more than 5.3 ms in any of the four."
```

```quiz
question: "Run 2 (BFD off, silent failure) detected in 31.9 s, not 40 s. Why?"
choices:
  - text: "The dead interval counts from the last Hello heard, which arrived about 8 s before the failure"
    correct: true
    why: "Hellos come every 10 s, so when the failure hits, part of the 40 s dead interval has already passed."
  - text: "FRR shortens the dead interval when a link looks idle"
    why: "The dead interval is fixed at 40 s here; only its starting point varies."
  - text: "r1 noticed first and told r2"
    why: "Nothing crosses a silent link. Each side waits out its own timer."
```

## Summary

- Failover time is the sum of five stages: detecting the failure, building a new LSA, flooding it, running SPF and
  updating the forwarding table. After a silent failure, OSPF's 40-second dead interval dwarfs the rest.
- A pulled cable takes the interface down, and OSPF knows at once. BFD earns its keep on silent failures, where frames
  stop but the carrier stays up.
- BFD sends small packets all the time and tells OSPF when they stop arriving. Its role is advisory: OSPF still drops
  the neighbor and finds the new path itself.
- The slower side sets the pace. Detection time is the negotiated interval times the multiplier, so 300 ms and 3 give
  900 ms.
- Single-hop BFD accepts only packets with a Time to Live (TTL) of 255, so a packet from off the link is dropped.
- You turned on BFD for OSPF on both north links. r2–r4 detects a failure in 900 ms, but r1–r2 needs 3 s, because the
  containerized SR Linux won't go faster than 1000 ms.
- In the measured runs a silent failure cost 3.35 s of traffic with BFD and 33.0 s without it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Silent failure | A break that drops frames while the Ethernet carrier stays up | Why OSPF's Dead timer is too slow, and why fast Hellos are risky |
| RouterDeadInterval | How long OSPF waits without a Hello before it declares a neighbor down; 40 seconds by default | Why OSPF's Dead timer is too slow, and why fast Hellos are risky |
| Forwarding Information Base (FIB) | The forwarding table that new routes must reach before traffic moves | Why OSPF's Dead timer is too slow, and why fast Hellos are risky |
| Bidirectional Forwarding Detection (BFD) | A small, dedicated check that a neighbor is still there, separate from routing | How BFD protects OSPF (RFC 5880 and RFC 5881) |
| Discriminator | A 32-bit ID that lets each side tell its BFD sessions apart | How BFD protects OSPF (RFC 5880 and RFC 5881) |
| Desired Min TX | The fastest interval at which a router wants to send | How BFD protects OSPF (RFC 5880 and RFC 5881) |
| Required Min RX | The fastest interval at which a router can receive | How BFD protects OSPF (RFC 5880 and RFC 5881) |
| Detect Multiplier | How many packets in a row may go missing before the session is declared down | How BFD protects OSPF (RFC 5880 and RFC 5881) |
| Detection Time | The effective transmit interval times the sender's multiplier | How BFD protects OSPF (RFC 5880 and RFC 5881) |
| Strict-Mode | The RFC 9355 option that holds OSPF in Init until BFD is Up | How BFD protects OSPF (RFC 5880 and RFC 5881) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-convergence-bfd
```

## Security lens

- BFD runs over UDP port 3784 without authentication by default. An attacker who can inject a spoofed BFD packet with `State: Down` that passes the receiver's checks can tear the session down, and with it the OSPF adjacency, without waiting for any timer.
- Notice it: `show bfd peers` (FRR) or `info from state bfd network-instance default peer *` (SR Linux) shows unexpected session down counts or diagnostic `Neighbor Signaled Session Down`.
- Stop it: enforce the Generalized TTL Security Mechanism (GTSM): `TTL = 255`, which single-hop BFD requires (RFC 5881 §5), so off-link spoofing is dropped. On untrusted transport, also enable BFD authentication or hardware link encryption, Media Access Control Security (MACsec).

## Further consideration

1. Without strict mode, OSPF starts BFD only once the neighbor reaches 2-Way (RFC 9355 §4) — so if a flapping link has broken forwarding, OSPF can still bring an adjacency up (`Init → Full → Down`) only for BFD to bring it down again. How does **RFC 9355 (OSPF BFD Strict-Mode)** hold OSPF in `Init`, short of `Full`, until BFD is `Up` first?
2. Why does single-hop BFD require `TTL = 255` on incoming packets, and what attack does that single check stop?

## Background

**Who wrote the advice.** Dave Katz and Dave Ward wrote both the BFD specification ([RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html)) and the document on how other protocols should use it, which covers sharing one session and BFD's advisory role ([RFC 5882 §2](https://www.rfc-editor.org/rfc/rfc5882.html#section-2)).

## Reference

- [RFC 5880 §2, §4.1, §6.8 to §6.8.4, §7](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): where BFD is meant to run (§2), packet layout and diagnostic codes (§4.1), timer negotiation, the one-second minimum while not Up, and the Detection Time (§6.8 to §6.8.4), and the CPU-bound warning (§7)
- [RFC 5881 §4 and §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5): single-hop BFD uses UDP port 3784 (§4) and the `TTL = 255` security check (§5)
- [RFC 9355 §4](https://www.rfc-editor.org/rfc/rfc9355.html): OSPF BFD Strict-Mode: BFD starts in 2-Way or greater without it; Init waits for BFD with it
- [Nokia SR Linux 25.10 OSPF & BFD Guides](https://documentation.nokia.com/srlinux/): `bfd subinterface` and `enable-bfd`
- [FRRouting 10.4 BFD Documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html): `ip ospf bfd`, `show bfd peers`, and the defaults (300 ms intervals, multiplier 3)
- [RFC 5882](https://www.rfc-editor.org/rfc/rfc5882.html): Generic application of BFD: one session per path and BFD's advisory role (§2), hiding rapid Up/Down/Up transitions (§3.1), emulating a timeout when BFD goes Down (§4.2.1), and tearing down the OSPF neighbor (§10.1.2); §10.1 gives OSPF's two-second minimum detection time
- [FRR `ospfd/ospf_bfd.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_bfd.c): `ospf_bfd_trigger_event()` installs the BFD session when the neighbor reaches 2-Way
