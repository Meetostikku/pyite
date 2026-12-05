# Hello packets and the neighbor state machine

## Scenario

Four FRRouting (FRR) routers share one Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`) bridged by Layer 2 switch `sw1`. `r2` and `r4` already have Open Shortest Path First version 2 (OSPFv2) enabled on the LAN, yet they have **no neighbor adjacency**. In this lab you find why they refuse to peer and watch the neighbor state machine bring them to `Full`.

| Node | Platform | Role | Loopback (Router ID) | LAN Interface |
|------|----------|------|----------------------|---------------|
| `r2` | FRR | Area 0 router | `10.255.0.2/32` (`lo`) | `eth1` `10.0.10.2/24` → sw1 |
| `r4` | FRR | Area 0 router | `10.255.0.4/32` (`lo`) | `eth1` `10.0.10.4/24` → sw1 |
| `sw1` | Host (bridge) | Layer 2 switch (`br0`) | — | bridges `r1`–`r4` |

`r1` and `r3` (also FRR) are connected to `sw1` but do not run OSPF yet; you will add them in the next lab.

## Concepts for this lab

For the full background on OSPF packet headers, all eight neighbor states, and network types, read `ospf-reading-adjacencies-and-network-types`. Everything you need for this lab is taught here.

### How OSPF rides on the wire

Open Shortest Path First version 2 (OSPFv2) does not run over Transmission Control Protocol (TCP) or User Datagram Protocol (UDP). It rides directly inside Internet Protocol version 4 (IPv4) packets with **IP protocol number 89** and **Time to Live (TTL) = 1**, so packets stay strictly on the local link (Request for Comments (RFC) 2328 §8.1). On broadcast and point-to-point links, routers send **Hello** packets to the link-local multicast address **`224.0.0.5` (AllSPFRouters)**, which every OSPF router listens to.

Every OSPF packet starts with a **24-byte common header** carrying Version (`2`), Type (`1` Hello, `2` Database Description, `3` Link State Request, `4` Link State Update, `5` Link State Acknowledgment), Packet Length, the sender's 32-bit **Router ID**, the 32-bit **Area ID**, Checksum, and Authentication fields (RFC 2328 Appendix A.3.1).

```figure
type: header
title: OSPFv2 Hello packet (RFC 2328 Appendix A.3.1 and A.3.2), common header then Hello body
fields:
  - {name: Version, bits: 8, value: 2, about: "OSPF version"}
  - {name: Type, bits: 8, value: 1, about: "Packet type: 1 is Hello"}
  - {name: Packet Length, short: Length, bits: 16, about: "Whole OSPF packet in bytes"}
  - {name: Router ID, bits: 32, about: "The sender's unique 32-bit identity"}
  - {name: Area ID, bits: 32, value: "0.0.0.0", highlight: true, about: "The area this link belongs to; must match"}
  - {name: Checksum, bits: 16, about: "Internet checksum over the packet"}
  - {name: AuType, bits: 16, about: "Authentication type: 0 none, 1 simple, 2 cryptographic"}
  - {name: Authentication, bits: 64, about: "Password or cryptographic data"}
  - {name: Network Mask, bits: 32, about: "The interface's subnet mask"}
  - {name: HelloInterval, short: Hello Int., bits: 16, highlight: true, about: "Seconds between Hellos; must match"}
  - {name: DN, bits: 1, about: "Down bit: loop prevention for VPN routes"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signalling data follows"}
  - {name: "N/P", bits: 1, about: "N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, about: "External routing capable; 0 in a stub area or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported"}
  - {name: Router Priority, short: Priority, bits: 8, about: "DR election priority; 0 means ineligible"}
  - {name: RouterDeadInterval, short: Dead Interval, bits: 32, highlight: true, about: "Seconds of silence before a neighbor is declared dead; must match"}
  - {name: Designated Router, bits: 32, about: "Interface address of the current DR, or 0.0.0.0"}
  - {name: Backup Designated Router, short: Backup DR, bits: 32, about: "Interface address of the current BDR, or 0.0.0.0"}
  - {name: Neighbor, bits: var, about: "Router IDs heard recently, 32 bits each (zero or more)"}
```

### What must match in a Hello packet

Before two routers trade network maps, **RFC 2328 §10.5** requires every incoming Hello to pass a strict parameter check. If any required field disagrees with the receiving interface, the router silently drops the Hello before the neighbor state machine even starts:

- **Area ID** (e.g., `0.0.0.0`): both ends must belong to the same OSPF area, or they would merge separate routing maps.
- **HelloInterval and RouterDeadInterval** (defaults `10 s` / `40 s` on Ethernet): how often a router speaks and how long it waits without a Hello before declaring a peer dead. Both sides must agree exactly so one never times out the other early.
- **Network Mask** (e.g., `255.255.255.0`): checked on multi-access LANs so routers agree on subnet boundaries; skipped on point-to-point links.
- **Options `E`-bit and `N`-bit** (e.g., `External Routing: Capable`): both sides must agree on whether the area is normal, stub, or Not-So-Stubby Area (NSSA).
- **Authentication** type and key (if configured), and a **unique Router ID** (a router ignores a Hello carrying its own Router ID).

### The neighbor state machine (Down to Full)

Once Hellos match, OSPF walks each neighbor through a finite state machine (RFC 2328 §10.1–§10.3):

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Hello received
  Init --> TwoWay: Own RID seen in Hello
  TwoWay --> ExStart: AdjOK? (DR/BDR or P2P)
  ExStart --> Exchange: Leader/Follower + MTU OK
  Exchange --> Loading: LSA header lists swapped
  Loading --> Full: Missing LSAs fetched
```

- **Down → Init:** A valid Hello arrived, proving one-way reachability, but our Router ID is not yet listed in the neighbor's active neighbor list.
- **Init → 2-Way:** Our own Router ID appears in the neighbor's Hello, proving two-way communication. On a broadcast LAN, two non-Designated Router (DR) peers intentionally stop here.
- **2-Way → ExStart:** Both routers exchange empty **Database Description (DD)** packets to elect a **Leader** (highest Router ID; RFC 9454) and check **Interface Maximum Transmission Unit (MTU)** (RFC 2328 §10.6).
- **Exchange → Loading → Full:** Routers swap Link-State Advertisement (LSA) header summaries in DD packets, request missing LSAs via **Link State Request** packets, receive full copies in **Link State Update (LSU)** packets, confirm with **Link State Acknowledgment (LSAck)**, and reach **`Full`** once their Link-State Databases (LSDBs) match.

### Reading `show ip ospf neighbor` on FRR

Every column in FRR's neighbor table tells you where a peer sits in the state machine:

| Column | Meaning |
|---|---|
| `Neighbor ID` | The peer's 32-bit OSPF Router ID (e.g., `10.255.0.2`) |
| `Pri` | The peer's OSPF interface priority (`0`–`255`) for DR/Backup Designated Router (BDR) election |
| `State` | `<FSM State>/<Role>`, such as `Full/DR`, `Full/Backup`, `2-Way/DROther`, or `Full/-` (point-to-point) |
| `Up Time` | How long the neighbor has remained in `Full` (or `2-Way`) |
| `Dead Time` | Countdown (from `40 s`) until the neighbor is declared dead if no Hello arrives; resets on every Hello |
| `Address` | The peer's interface IP address on this link |
| `Interface` | Local interface and local IP address (`eth1:10.0.10.4`) |
| `RXmtL` / `RqstL` / `DBsmL` | Queue lengths for Retransmission List, Request List, and Database Summary List — all `0` when cleanly converged |

## Before you start

- `routing-static-frr`: Internet Protocol version 4 (IPv4) subnets, loopback interfaces, and reading routing tables on FRR.

## Hello packets and the neighbor state machine

Older protocols like Routing Information Protocol (RIP) blindly broadcast routes on a timer, letting one misconfigured router silently corrupt the network. OSPF avoids that by running a continuous Hello radio check first: before exchanging maps, both routers verify they are on the same channel and repeat each other's call sign back so neither talks into a broken microphone.

<details class="deeper"><summary>Going deeper: RFC 2328 Hello packet fields and authentication</summary>

Per RFC 2328 Appendix A.3.2, every Hello carries the 24-byte common OSPF header (Version `2`, Type `1`, Router ID, Area ID, Checksum, AuType, Authentication) followed by Network Mask, HelloInterval (16-bit seconds), Options (8-bit flags), Router Priority (8-bit), RouterDeadInterval (32-bit seconds), Designated Router IP, Backup Designated Router IP, and the list of Active Neighbor Router IDs heard within the last Dead interval. Authentication type and credentials must also match before a Hello is accepted.

</details>

```show
title: "Hello mismatch vs neighbor bring-up on r2–r4"
text: "Live mode captures OSPF Hellos on r2:eth1 right now — notice r4 sending every 5 s while r2 sends every 10 s. Simulate shows the Down → Full exchange after Task 1 fixes the mismatch."
live: {link: "r2:eth1", filter: "proto 89", match: "Hello", label: "OSPF Hello", color: "#1c7ed6"}
simulate:
  - {path: [r4, sw1, r2], label: "Hello (10/40, nbr=[])", at: 0, color: "#1c7ed6"}
  - {path: [r2, sw1, r4], label: "Hello (nbr=[r4]) → 2-Way", at: 0.9, color: "#1c7ed6"}
  - {path: [r4, sw1, r2], label: "DB Desc (I|M|MS, MTU 1500)", at: 1.9, color: "#2b8a3e"}
  - {path: [r2, sw1, r4], label: "DB Desc (I|M|MS, MTU 1500)", at: 2.3, color: "#2b8a3e"}
  - {path: [r2, sw1, r4], label: "DB Desc (LSA headers)", at: 3.2, color: "#2b8a3e"}
  - {path: [r4, sw1, r2], label: "LS Request", at: 4.1, color: "#e8590c"}
  - {path: [r2, sw1, r4], label: "LS Update → Full", at: 5.0, color: "#2b8a3e"}
  - {path: [r4, sw1, r2], label: "LS Ack", at: 5.9, color: "#1c7ed6"}
```

Inspect the OSPF interfaces and neighbor tables on `r2` and `r4`, and open **Capture** on `r2:eth1` with the **OSPF** preset (`proto 89`):

```on:r2
show ip ospf interface eth1
show ip ospf neighbor
```

```on:r4
show ip ospf interface eth1
show ip ospf neighbor
```

Compare `Hello` and `Dead` intervals in the outputs and in the captured Hellos from `10.0.10.2` and `10.0.10.4`.

**Predict.** `show ip ospf interface eth1` on `r4` says `State DROther, Priority 0`. Once `r4`'s timers match `r2`'s (`10 s / 40 s`), will `r4` have to sit through a 40-second Wait Timer before reaching `Full`, or will it advance immediately?

**Task 1.** On `r4`, remove the mismatched Hello and Dead overrides on `eth1` so it uses the broadcast defaults (`10 s` / `40 s`), matching `r2`:

```on:r4
configure terminal
interface eth1
 no ip ospf hello-interval
 no ip ospf dead-interval
exit
end
```

Confirm `r4` reaches `Full/DR` with `r2`:

```on:r4
show ip ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://www.juniper.net/documentation/us/en/software/junos/ospf/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://infocenter.nokia.com/public/7750SR160R4A/topic/com.sr.unicast/html/ospf_show_cli.html
```

```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.2       50 Full/DR         34.991s           30.013s 10.0.10.2       eth1:10.0.10.4                       0     0     0
```

### What happened

Before Task 1, `r2` sent `Hello=10 / Dead=40` while `r4` sent `Hello=5 / Dead=20`. Per RFC 2328 §10.5, both routers dropped each other's Hellos before the state machine could even enter `Init`.

Once the timers matched, `r4` saw its own Router ID in `r2`'s Hello (`2-Way`) and saw `r2` claiming Designated Router (`10.0.10.2`). `r4` never ran a Wait Timer at all: RFC 2328 §9.3 sends a router that is not eligible to be DR (`priority 0`) straight to `DROther` when its interface comes up, which is why `r4` showed `State DROther` even with no neighbors. Only DR-eligible routers wait (`r2` showed `State Waiting` for its first 40 seconds). So `r4` walked straight through `ExStart → Exchange → Loading → Full` with the DR.

> **Think about it:** Intermediate System to Intermediate System (IS-IS) does not require Hello timers to match because each Hello carries the sender's own holding time. What failure mode does OSPF's strict equality check prevent, and what pain does it cause during live timer changes?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-hellos-frr
```

## Security lens

- Without authentication, any host plugged into the `10.0.10.0/24` LAN can send OSPF Hellos to `224.0.0.5`, form a `Full` adjacency, and inject forged routes into the area.
- An attacker can also send spoofed Hellos with an empty neighbor list using a real router's IP, forcing peers back to `Init` and flapping the adjacency.
- Notice it: `show ip ospf neighbor` shows an unexpected Router ID, or `show ip ospf interface eth1` shows rising Hello error counters.
- Stop it: authenticate OSPF with cryptographic keys (RFC 5709 HMAC-SHA) and mark host-facing interfaces `passive` so they never send or accept Hellos.

## Further consideration

1. Why does OSPF drop mismatched Hellos silently instead of sending back an error packet explaining which parameter disagreed?
2. How would you change Hello and Dead intervals across a live production broadcast LAN without dropping all adjacencies at once?

## Reference

- [RFC 2328 §10.1–§10.5](https://www.rfc-editor.org/rfc/rfc2328#section-10.1): Neighbor state machine and Hello packet validation
- [RFC 2328 Appendix A.3.2](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.3.2): Hello packet wire format
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ospfd` interface commands and neighbor output
