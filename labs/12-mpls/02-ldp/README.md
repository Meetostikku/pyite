# Label switching with LDP

## Before you start

Finish `isis-fundamentals-wide-metrics-steering`; you should be comfortable with Level 2 Intermediate System to Intermediate System (IS-IS) adjacencies, wide metrics, and reading Internet Protocol version 4 (IPv4) routing tables on FRRouting (FRR).

## Scenario

Four FRR routers form a linear service-provider core linking two Local Area Networks (LANs): `h1` on `192.168.1.0/24` and `h2` on `192.168.2.0/24`. `pe1` and `pe2` sit at the edges as **Label Edge Routers (LERs)**, while `p1` and `p2` sit in the middle as transit **Label Switching Routers (LSRs)**.

Putting four routers in a line guarantees that every packet crosses three core links and experiences every Multiprotocol Label Switching (MPLS) action on its own hop: **push** on `pe1–p1`, **swap** on `p1–p2`, and **pop** on `p2–pe2`.

Level 2 IS-IS already runs on all four routers, so `h1` can ping `h2` over plain IPv4. No MPLS control plane is running yet (`show mpls table` is empty everywhere). Your job: deploy the **Label Distribution Protocol (LDP)**, trace how the **Label Information Base (LIB)** and **Label Forwarding Information Base (LFIB)** program the Linux data plane, compare **Penultimate Hop Popping (PHP)** with **Explicit Null**, and enable **Ordered Label Distribution Control**.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| h1 | West host | — | `eth1` 192.168.1.10/24 → pe1 |
| pe1 | Ingress/egress LER | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → p1, `eth2` 192.168.1.1/24 → h1 |
| p1 | Core transit LSR | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → pe1, `eth2` 10.0.2.0/31 → p2 |
| p2 | Core transit LSR | 10.255.0.3/32 | `eth1` 10.0.2.1/31 → p1, `eth2` 10.0.3.0/31 → pe2 |
| pe2 | Egress/ingress LER | 10.255.0.4/32 | `eth1` 10.0.3.1/31 → p2, `eth2` 192.168.2.1/24 → h2 |
| h2 | East host | — | `eth1` 192.168.2.10/24 → pe2 |

Connect with `labctl connect mpls-ldp pe1`, or click any node in the topology.

## Concepts for this lab

If you want the full background on MPLS forwarding and LDP before touching the routers, read `mpls-reading-mpls-and-ldp`. Everything you need to run and understand this lab is taught here.

### The 32-bit MPLS shim header and reserved labels

In plain Internet Protocol (IP) forwarding, every transit router runs a longest-prefix match against its entire routing table. **Multiprotocol Label Switching (MPLS)** (Request for Comments (RFC) 3031) lets the ingress edge router do that IP lookup once, classify the packet into a **Forwarding Equivalence Class (FEC)** (here, a destination IPv4 prefix), and insert a 4-byte **shim header** (RFC 3032 §2.1) between Ethernet (EtherType **`0x8847`** for MPLS unicast) and IPv4.

```figure
type: header
title: "MPLS label stack entry (RFC 3032 §2.1, RFC 5462)"
fields:
  - {name: "Label", bits: 20, highlight: true, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, about: "counted down at each hop so loops die out"}
```

Every 32-bit shim entry has four fields: a **20-bit Label** (`0`–`1,048,575`, with `0`–`15` reserved and `16+` dynamically allocated), **3-bit Traffic Class (TC)** (formerly Experimental (EXP), renamed by RFC 5462 for Quality of Service (QoS)), **1-bit Bottom of Stack (`S`)** (`1` on the last label before IP, `0` when another label sits underneath), and **8-bit Time to Live (TTL)** decremented at every MPLS hop. Each label adds 4 bytes on the wire: an 84-byte IPv4 ping in a 14-byte Ethernet frame (98 bytes) becomes **102 bytes** with one label.

Two reserved labels appear directly in this lab:

- **Label 3 — Implicit Null:** Never appears on the wire. Advertised by an egress LER to tell the penultimate LSR to **pop** the label one hop early (**Penultimate Hop Popping (PHP)**, RFC 3031 §3.16), saving the egress router a double lookup.
- **Label 0 — IPv4 Explicit Null:** **Does** appear on the wire (`MPLS Label: 0`). Advertised when the egress LER needs the outer label's 3-bit TC field preserved across the last hop for DiffServ QoS (RFC 3032 §2.1, RFC 3270).

### LDP discovery, transport sessions, and session states

The **Label Distribution Protocol (LDP)** (RFC 5036) distributes labels along the paths the Interior Gateway Protocol (IGP) already chose. It runs in two phases:

1. **Basic Discovery over User Datagram Protocol (UDP) port 646:** Each LDP interface multicasts a **Link Hello** to `224.0.0.2` (Media Access Control (MAC) `01:00:5e:00:00:02`) every 5 s (15 s holdtime) carrying its 6-byte **LDP Identifier** (`<4-byte LSR ID>:<2-byte Label Space ID>`, where `:0` means per-platform label space) and **IPv4 Transport Address** Type-Length-Value (TLV) (set to the `/32` loopback). FRR also sets the **Generalized TTL Security Mechanism (GTSM)** flag (`G=1`, RFC 6720) with IP TTL 255 to block off-link spoofing.
2. **Session Establishment over Transmission Control Protocol (TCP) port 646:** Once both routers hear Hellos and have an IGP route to each other's transport address, the **higher** transport address acts as **Active** (opens TCP to port 646) and the **lower** acts as **Passive** (listens on 646; RFC 5036 §2.5.2). Over TCP, the five-state **Finite State Machine (FSM)** walks `NonExistent → Initialized → OpenSent / OpenRec → Operational` (RFC 5036 §2.5.4), negotiating the KeepAlive holdtime (FRR default 180 s, KeepAlive every 60 s).

```mermaid
stateDiagram-v2
  [*] --> NonExistent
  NonExistent --> Initialized: TCP established
  Initialized --> OpenSent: Active sends Initialization
  Initialized --> OpenRec: Passive receives Initialization
  OpenSent --> Operational: receives Initialization and KeepAlive
  OpenRec --> Operational: receives KeepAlive
  OpenSent --> NonExistent: error or timeout
  OpenRec --> NonExistent: error or timeout
  Operational --> NonExistent: timeout or Notification
```

Right after reaching `OPERATIONAL`, each router sends an **Address** message listing its local interface IPs so peers can match IGP interface next hops (like `10.0.1.1`) to LDP peer IDs (like `10.255.0.2`), followed by **Label Mapping** messages binding each FEC to a locally significant label.

### LDP modes and the three forwarding tables

RFC 5036 §2.6 defines three mode pairs: **Downstream Unsolicited (DU)** (proactively advertise labels; FRR default) vs Downstream on Demand; **Liberal Retention** (keep all peers' bindings in the LIB for instant failover; FRR default) vs Conservative; and **Independent Control** (advertise immediately; FRR default) vs **Ordered Control** (advertise only if egress or holding a downstream binding).

Three tables work together to forward packets (RFC 3031 §3.10–§3.15): the **Routing Information Base (RIB) / Forwarding Information Base (FIB)** provides the IGP best next hop and ingress **FEC-to-NHLFE (FTN)** push; the **LIB** holds every local and remote binding from all peers; and the **LFIB** maps each active **Incoming Label Map (ILM)** to a **Next Hop Label Forwarding Entry (NHLFE)** (swap or pop) for the RIB's chosen next hop.

### Reading the `show` output in this lab

- **`show mpls ldp discovery`:** `ID` is the neighbour's LSR ID, `Type` is `Link` (Basic Discovery), `Source` is the local interface receiving Hellos, and `Holdtime` is the negotiated Link Hello hold timer in seconds (`15`).
- **`show mpls ldp neighbor detail`:** `TCP connection` shows `<local>:<port> - <remote>:<port>` — the side with port `646` is **Passive**, while the ephemeral port is **Active**. `State: OPERATIONAL; Downstream-Unsolicited` confirms the session FSM and advertisement mode.
- **`show mpls ldp ipv4 binding` (LIB):** `Destination` is the FEC, `Nexthop` is the LDP peer ID, `Local Label` is the label this router expects *inbound*, `Remote Label` is the label that peer expects *outbound* (`imp-null`, `exp-null`, or a number ≥ 16), and `In Use` is `yes` only for the peer matching the current IS-IS RIB next hop.
- **`show mpls table` (LFIB) and Linux kernel tables:** `Inbound Label` is the ILM key, `Type` is `LDP`, `Nexthop` is the IGP next-hop IP, and `Outbound Label` is the swap value, `implicit-null` (PHP pop), or `IPv4 Explicit Null` (Label `0`). In Linux (`ip route show` / `ip -f mpls route`), `encap mpls <label>` is an ingress FTN push, `nhid` is the kernel nexthop object ID, `as to <label>` is an LFIB swap (no `as to` means PHP pop), and `proto 193` is FRR's `ldpd` route-protocol identifier.

## Part 1 — LDP discovery and the session state machine

### The idea

In a plain Internet Protocol (IP) core, every transit router inspects each packet's destination against a huge routing table — often carrying full Border Gateway Protocol (BGP) routes just to forward customer traffic. MPLS (Request for Comments (RFC) 3031) splits that work in two.

Think of an airport baggage tag. At check-in, an agent reads your full itinerary once and prints a short tag; handlers along the way only read that tag. In MPLS, the ingress edge router classifies a packet into a **Forwarding Equivalence Class (FEC)** (such as `192.168.2.0/24`) and attaches a 20-bit label. Core routers forward purely by that label. Unlike a baggage tag, though, each hop swaps the label for a new one picked by the next router.

**LDP** (RFC 5036) hands out those labels hop by hop. It watches your Interior Gateway Protocol (IGP) table, picks a local label for each prefix, and shares bindings with neighbors.

### Two phases to bring up a session

Before trading labels, two routers discover each other and open a reliable session (RFC 5036 §2.4–§2.5):

1. **Basic Discovery over User Datagram Protocol (UDP) port 646:** Each LDP interface multicasts a **Link Hello** to `224.0.0.2` (Media Access Control (MAC) `01:00:5e:00:00:02`) every 5 s (15 s holdtime). The Hello advertises the router's **LDP Identifier** (`10.255.0.1:0`) and **IPv4 Transport Address** — set to the `/32` loopback so a single link flap does not drop the session when another IGP path exists.
2. **Session Establishment over Transmission Control Protocol (TCP) port 646:** Once both routers hear Hellos and have an IGP route to the peer's transport address, the **higher transport address** acts as **Active** (opens TCP to port 646) and the lower acts as **Passive** (listens on port 646; RFC 5036 §2.5.2).

Over TCP, the session walks through a five-state **Finite State Machine (FSM)** (RFC 5036 §2.5.4):

```mermaid
stateDiagram-v2
  [*] --> NonExistent
  NonExistent --> Initialized: TCP up
  Initialized --> OpenSent: Active sends Init
  OpenSent --> Operational: rx Init + KeepAlive
  Initialized --> OpenRec: Passive rx Init, tx Init + KA
  OpenRec --> Operational: rx KeepAlive
```

Once `OPERATIONAL`, each router sends an **Address** message listing its local interface IPs, followed by **Label Mapping** messages. IS-IS installs next hops like `10.0.1.1`, while LDP identifies peers by loopback `10.255.0.2`, so LDP needs that Address list to link the two.

<details class="deeper"><summary>Going deeper: Hello fields, timers, and off-link protection</summary>

Each LDP Identifier is 6 bytes: a 4-byte LSR ID plus a 2-byte Label Space ID (`:0` means per-platform label space, shared across all interfaces). The IPv4 Transport Address is carried inside a Type-Length-Value (TLV) field in the Hello.

In `Initialization` messages, both peers negotiate the KeepAlive holdtime (the smaller proposed value wins; FRR defaults to 180 s holdtime and 60 s KeepAlive interval) and the label advertisement mode. FRR also sets the **Generalized TTL Security Mechanism (GTSM)** flag (`G=1`, RFC 6720) in Link Hellos by default, using Time to Live (TTL) 255 checks to reject off-link spoofed packets.

</details>

```show
title: LDP Basic Discovery and Session FSM on pe1–p1
text: After Task 1, Live mode animates real UDP/646 Link Hellos on pe1–p1. Simulate shows discovery, p1 opening TCP as Active (higher transport address), and FSM transition to OPERATIONAL.
live: {link: "pe1:eth1", filter: "udp port 646", match: "Hello", label: "LDP Hello", color: "#1c7ed6"}
simulate:
  - {from: pe1, to: p1, label: "UDP/646 Hello (10.255.0.1)", at: 0, color: "#1c7ed6"}
  - {from: p1, to: pe1, label: "UDP/646 Hello (10.255.0.2)", at: 0.4, color: "#1c7ed6"}
  - {from: p1, to: pe1, label: "TCP SYN (Active: .2 > .1)", at: 1.4, color: "#2b8a3e"}
  - {from: p1, to: pe1, label: "Initialization (OPENSENT)", at: 2.3, color: "#2b8a3e"}
  - {from: pe1, to: p1, label: "Init + KeepAlive (OPENREC)", at: 3.2, color: "#2b8a3e"}
  - {from: p1, to: pe1, label: "KeepAlive (OPERATIONAL)", at: 4.1, color: "#2b8a3e"}
  - {from: p1, to: pe1, label: "Address + Label Mapping", at: 5.0, color: "#e8590c"}
```

**Predict:** Between `pe1` (`10.255.0.1`) and `p1` (`10.255.0.2`), which router will connect to destination port `646` (Active) and which will listen on port `646` (Passive)?

**Task 1.** Enable LDP on `pe1` (`eth1`) and `p1` (`eth1`) with router-ids and IPv4 transport addresses set to their `/32` loopbacks:

```on:pe1
configure terminal
mpls ldp
 router-id 10.255.0.1
 address-family ipv4
  discovery transport-address 10.255.0.1
  interface eth1
  exit
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    mpls label protocol ldp
    mpls ldp router-id Loopback0 force
    interface GigabitEthernet1
     mpls ip
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/mpls/b-mpls/m_mp-ldp-overview.html
sros:
  cmd: |
    configure router ldp
      interface-parameters
        interface "to-p1"
          no shutdown
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-10-01/7750_SR_OS_MPLS_Guide/LDPcli.html
```

```on:p1
configure terminal
mpls ldp
 router-id 10.255.0.2
 address-family ipv4
  discovery transport-address 10.255.0.2
  interface eth1
  exit
 exit-address-family
exit
end
```

Verify the discovery adjacency and full session details on `pe1`:

```on:pe1
show mpls ldp discovery
show mpls ldp neighbor detail
```

```vendors
ios-xe:
  cmd: show mpls ldp neighbor detail
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: show router ldp session detail
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

You should see an `OPERATIONAL` session to `10.255.0.2:0` over a TCP socket anchored at `10.255.0.1:646`:

```text
Peer LDP Identifier: 10.255.0.2:0
  TCP connection: 10.255.0.1:646 - 10.255.0.2:47293
  Authentication: none
  Session Holdtime: 180 secs; KeepAlive interval: 60 secs
  State: OPERATIONAL; Downstream-Unsolicited
  Messages sent/rcvd:
   - Keepalive Messages: 1/1
   - Address Messages: 1/1
   - Label Mapping Messages: 6/21
```

Open **Capture** on `pe1–p1` with Berkeley Packet Filter (BPF) `udp port 646` to inspect the Link Hellos: confirm destination `224.0.0.2`, `Label Space ID: 0`, `Hold Time: 15`, Generalized TTL Security Mechanism (GTSM) `Flag: Set`, and `IPv4 Transport Address: 10.255.0.2`.

### What happened

Because `10.255.0.2 > 10.255.0.1`, `p1` took the Active role (ephemeral source port `47293`) and opened TCP to `pe1:646` (Passive). Right after `Initialization` and `KeepAlive` moved both sides to `OPERATIONAL`, each router sent an `Address` message binding its link IP (`10.0.1.0` / `10.0.1.1`) to its LSR ID so FRR can match IS-IS next hops to LDP peers.

If either router lacked an IGP route to the peer's transport address, discovery would still succeed (`show mpls ldp discovery`), but the TCP session would never leave `NON EXISTENT`.

> **Think about it:** Why does LDP exchange an `Address` message containing all interface IPs right after session establishment? What would fail in the LFIB calculation if LDP only knew its peer's loopback `10.255.0.2` while IS-IS installed `10.0.1.1` as the route's next hop?

## Part 2 — Label distribution, LIB vs LFIB, and Push/Swap/PHP

### The idea

LDP never computes its own topology. It rides on top of the IGP's shortest-path tree and answers one question: *for the next hop IS-IS already chose, what label does that neighbor expect me to put on the packet?*

When a packet enters the MPLS core at `pe1`, the router inserts a 4-byte MPLS **shim header** between Ethernet and IPv4 (RFC 3032 §2.1):

```figure
type: header
title: "MPLS label stack entry, as pe1 pushes it (RFC 3032 §2.1)"
fields:
  - {name: "Label", bits: 20, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, highlight: true, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, highlight: true, about: "counted down at each hop so loops die out"}
```

Notice `S` (Bottom of Stack): `1` means this is the last label before the IPv4 payload; `0` means another label sits underneath (as in Layer 3 Virtual Private Network (L3VPN)). The final 8 bits carry **Time to Live (TTL)** for loop prevention.

### Three tables, one forwarding decision

FRR — like Cisco Internetwork Operating System (IOS) — uses **Downstream Unsolicited (DU)** advertisement (proactively advertising a local label for every IGP prefix; RFC 5036 §2.6.3) and **Liberal Label Retention** (RFC 5036 §2.6.2). Under Liberal retention, a router saves *every* peer's label in its LIB, even from non-next-hop peers, so a backup label is ready immediately if a link fails.

Each router combines three tables to build the data plane (RFC 3031 §3.10–§3.15):

- **Routing Information Base (RIB) / Forwarding Information Base (FIB):** IS-IS's best IPv4 next hop. On ingress `pe1`, **FEC-to-NHLFE (FTN)** maps a FEC to a **Next Hop Label Forwarding Entry (NHLFE)** to push the first label (e.g., `192.168.2.0/24 → encap mpls 21 via 10.0.1.1`).
- **LIB:** All local labels and remote bindings from every LDP peer (e.g., `p1` holds `10.0.3.0/31` from both `pe1` and `p2`, marking only `p2` as `In Use = yes`).
- **LFIB:** Active swap/pop entries matching the RIB next hop to the LIB, mapping an **Incoming Label Map (ILM)** to an NHLFE (e.g., `21 → swap to 21 via 10.0.2.1`).

| Table | Role | FRR / Linux command |
|---|---|---|
| **RIB / FIB** | IGP best next hop + ingress FTN push | `show ip route`, `ip route show` |
| **LIB** | All local labels and remote bindings (Liberal retention) | `show mpls ldp ipv4 binding` |
| **LFIB (ILM → NHLFE)** | Active swap/pop entries for the RIB next hop | `show mpls table`, `ip -f mpls route` |

### Penultimate Hop Popping (PHP)

When `pe2` owns a directly connected route like `192.168.2.0/24`, it avoids doing *two* lookups per packet (LFIB pop, then FIB IPv4 lookup) by advertising reserved label **3 (Implicit Null)** (RFC 3031 §3.16, RFC 3032 §2.1). Label `3` never goes on the wire: it tells `p2` to **pop** the MPLS header early and send plain IPv4 to `pe2`.

```show
title: Downstream-to-upstream label binding vs upstream-to-downstream forwarding
text: Labels propagate right-to-left (egress pe2 toward ingress pe1) while h1 → h2 packets travel left-to-right (push → swap → PHP pop). After Task 2, Live mode animates real MPLS frames on p1–p2 while pinging h2.
live: {link: "p1:eth2", filter: "mpls", label: "MPLS frame", color: "#e8590c"}
simulate:
  - {from: pe2, to: p2, label: "Map 192.168.2.0/24 → imp-null (3)", at: 0, color: "#1c7ed6"}
  - {from: p2, to: p1, label: "Map 192.168.2.0/24 → L21", at: 1.0, color: "#1c7ed6"}
  - {from: p1, to: pe1, label: "Map 192.168.2.0/24 → L21", at: 2.0, color: "#1c7ed6"}
  - {from: h1, to: pe1, label: "IPv4 192.168.2.10", at: 3.3, color: "#e8590c"}
  - {from: pe1, to: p1, label: "PUSH L21 (MPLS)", at: 4.1, color: "#e8590c"}
  - {from: p1, to: p2, label: "SWAP L21 → L21", at: 4.9, color: "#e8590c"}
  - {from: p2, to: pe2, label: "PHP POP → plain IPv4", at: 5.7, color: "#2b8a3e"}
  - {from: pe2, to: h2, label: "IPv4 192.168.2.10", at: 6.5, color: "#2b8a3e"}
```

**Predict:** After LDP runs on all four routers, what will `p1`'s LIB (`show mpls ldp ipv4 binding`) show for `10.0.3.0/31` and `192.168.2.0/24`? Which peer's binding will have `In Use = yes`, and what remote label will `p1` hold for `192.168.1.0/24`?

**Task 2.** Enable LDP on `p1` (`eth2`), `p2` (`eth1` and `eth2`), and `pe2` (`eth1`) using each router's loopback as router-id and transport address:

```on:p1
configure terminal
mpls ldp
 address-family ipv4
  interface eth2
  exit
 exit-address-family
exit
end
```

```on:p2
configure terminal
mpls ldp
 router-id 10.255.0.3
 address-family ipv4
  discovery transport-address 10.255.0.3
  interface eth1
  exit
  interface eth2
  exit
 exit-address-family
exit
end
```

```on:pe2
configure terminal
mpls ldp
 router-id 10.255.0.4
 address-family ipv4
  discovery transport-address 10.255.0.4
  interface eth1
  exit
 exit-address-family
exit
end
```

Inspect the LIB and LFIB on `p1`, and the Linux kernel forwarding tables on `pe1` and `p1`:

```on:p1
show mpls ldp neighbor
show mpls ldp ipv4 binding
show mpls table
```

```vendors
ios-xe:
  cmd: |
    show mpls ldp bindings
    show mpls forwarding-table
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: |
    show router ldp bindings
    show router ldp bindings active
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

Look closely at `p1`'s LIB (`show mpls ldp ipv4 binding`) — it proves **Liberal Label Retention** and **PHP** in one table (exact dynamically allocated label numbers ≥ 16 may vary slightly on each run, while the `imp-null` entries and `In Use` flags remain the same):

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.0.3.0/31          10.255.0.1      16          17                no
ipv4 10.0.3.0/31          10.255.0.3      16          imp-null         yes
ipv4 10.255.0.4/32        10.255.0.3      19          19               yes
ipv4 192.168.1.0/24       10.255.0.1      20          imp-null         yes
ipv4 192.168.2.0/24       10.255.0.3      21          21               yes
```

Now inspect the Linux kernel data plane on `pe1` (FTN push) and `p1` (LFIB swap/pop) via `labctl exec --shell mpls-ldp pe1 'ip route show 192.168.2.0/24'` (or open the **Kernel** tab on `pe1` and `p1` in the web interface):

```text
# pe1 kernel IPv4 FIB (ingress PUSH)
192.168.2.0/24 nhid 26  encap mpls  21 via 10.0.1.1 dev eth1 proto isis metric 20

# p1 kernel MPLS LFIB (SWAP for eastbound, PHP POP for westbound)
20 via inet 10.0.1.0 dev eth1 proto 193
21 as to 21 via inet 10.0.2.1 dev eth2 proto 193
```

Run **Steady ping h1 → h2 (30 s)** from **Tests** and open **Capture** on `pe1–p1` with filter `icmp or mpls`:
- Request (`pe1 → p1`): **102 bytes**, EtherType `0x8847`, `MPLS Label: 21, Exp: 0, S: 1, TTL: 63` (ingress **push** at `pe1`).
- Reply (`p1 → pe1`): **98 bytes**, **no MPLS header** (`p1` performed **PHP** because `pe1` advertised `imp-null` for `192.168.1.0/24`).

On `p2–pe2` (`icmp or mpls`), requests (`p2 → pe2`) are also **98 bytes** unlabeled IPv4 because `pe2` advertises `imp-null` too.

### What happened

Each router allocated local labels starting from `16` (`0–15` are reserved; RFC 3032 §2.1). In `p1`'s LIB for `10.0.3.0/31`, `p1` retained bindings from both `pe1` (`In Use = no`) and `p2` (`In Use = yes`), programming only `p2` into `show mpls table` because IS-IS routes `10.0.3.0/31` via `p2`.

On the wire, `pe1` pushed `21`, `p1` swapped `21 → 21`, and `p2` popped on `imp-null` before sending plain IPv4 to `pe2`.

> **Think about it:** `p1` and `p2` both picked local label `21` for `192.168.2.0/24` because they learned prefixes in the same order. Does MPLS require labels to match across hops, and what does "locally significant" mean?

## Part 3 — Penultimate Hop Popping vs Explicit Null

### The problem

PHP saves a lookup on the egress router, but strips the outer MPLS header one hop early — along with its 3-bit **Traffic Class (TC)** field (originally **Experimental (EXP)** in RFC 3032, renamed by RFC 5462), which carries core Quality of Service (QoS) markings. If your core marks QoS in MPLS TC bits instead of rewriting the customer's inner IP Differentiated Services Code Point (DSCP), popping at `p2` erases those TC bits before `pe2` sees the packet.

### The fix: Explicit Null (Label 0)

To preserve the outer header to the egress LER, RFC 3032 §2.1 defines reserved label **0 (IPv4 Explicit Null)** (and `2` for IPv6). Unlike Implicit Null (`3`), Label `0` **goes on the wire**: `pe2` advertises `exp-null` (`0`), `p2` swaps to `0` while keeping TC bits intact, and `pe2` reads TC, pops `0`, and forwards.

```mermaid
flowchart TD
  A["p2 receives Label 21"] --> B{"What did pe2 advertise?"}
  B -->|"imp-null (3) — PHP"| C["p2 pops header → plain IPv4 (98 B)<br/>TC bits lost before pe2"]
  B -->|"exp-null (0) — Explicit Null"| D["p2 swaps to Label 0 (102 B)<br/>TC bits reach pe2, then pe2 pops"]
```

<details class="deeper"><summary>Going deeper: DiffServ Pipe models and RFC 4182</summary>

Under DiffServ over MPLS (RFC 3270) **Pipe** and **Short-Pipe** models, core QoS behavior is driven by the outer MPLS TC bits so the provider never overwrites the customer's DSCP value. Explicit Null ensures the egress Provider Edge (PE) router receives those TC bits for egress queuing or remarking.

RFC 3032 originally allowed Explicit Null only at the bottom of the label stack (`S=1`). RFC 4182 removed that restriction so Explicit Null can also sit on top of an inner L3VPN service label (`S=0`).

</details>

```show
title: Explicit Null (Label 0) on p2–pe2 vs PHP on p1–pe1
text: After Task 3, Live mode on p2–pe2 captures BOTH directions as MPLS frames — forward requests now carry Label 0 (IPv4 Explicit-Null) instead of plain IPv4.
live: {link: "p2:eth2", filter: "mpls", label: "MPLS (Label 0)", color: "#2b8a3e"}
simulate:
  - {from: pe2, to: p2, label: "LDP Map 192.168.2.0/24 → exp-null (0)", at: 0, color: "#1c7ed6"}
  - {from: pe1, to: p1, label: "MPLS Label 21 (push)", at: 1.2, color: "#e8590c"}
  - {from: p1, to: p2, label: "MPLS Label 21 (swap)", at: 2.0, color: "#e8590c"}
  - {from: p2, to: pe2, label: "MPLS Label 0 (Explicit Null)", at: 2.8, color: "#2b8a3e"}
  - {from: pe2, to: p2, label: "MPLS Label 20 (reply push)", at: 3.9, color: "#c2255c"}
  - {from: p2, to: p1, label: "MPLS Label 20 (swap)", at: 4.7, color: "#c2255c"}
  - {from: p1, to: pe1, label: "Plain IPv4 (PHP pop)", at: 5.5, color: "#c2255c"}
```

**Predict:** If we enable Explicit Null only on `pe2` (leaving `pe1` at default PHP), what will `p2`'s `show mpls table` display for `10.255.0.4/32` and `192.168.2.0/24`, and how will frame sizes on `p2–pe2` differ from `pe1–p1`?

**Task 3.** Configure `pe2` to advertise IPv4 Explicit Null (`label local advertise explicit-null`) under `mpls ldp` `address-family ipv4`:

```on:pe2
configure terminal
mpls ldp
 address-family ipv4
  label local advertise explicit-null
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: mpls ldp explicit-null
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m2.html
```

Inspect `p2`'s LIB, LFIB, and Linux kernel MPLS table:

```on:p2
show mpls ldp ipv4 binding
show mpls table
```

`p2` now shows `exp-null` in its LIB and `IPv4 Explicit Null` (kernel `as to 0`) in its LFIB for `pe2`'s prefixes (`10.255.0.4/32` and `192.168.2.0/24`), while `pe1`'s prefixes still use `implicit-null` on `p1`:

```text
 Inbound Label  Type  Nexthop   Outbound Label
 ---------------------------------------------------
 17             LDP   10.0.2.0  17
 19             LDP   10.0.3.1  IPv4 Explicit Null
 20             LDP   10.0.2.0  20
 21             LDP   10.0.3.1  IPv4 Explicit Null
```

Start **Steady ping h1 → h2 (30 s)** in **Tests** and open **Capture** on `p2–pe2` with the **MPLS** preset (`mpls`). Both requests *and* replies are now 102-byte MPLS frames, and the forward request carries Label `0`:

```text
Frame 1: 102 bytes on wire on interface eth2
MultiProtocol Label Switching Header, Label: 0 (IPv4 Explicit-Null), Exp: 0, S: 1, TTL: 61
    MPLS Label: IPv4 Explicit-Null (0)
    MPLS Experimental Bits: 0
    MPLS Bottom Of Label Stack: 1
    MPLS TTL: 61
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 192.168.2.10
```

Now run **Traceroute h1 → h2 (Explicit Null)** and **Traceroute h2 → h1 (PHP)** in **Tests** and compare the two outputs!

### What happened

Enabling `explicit-null` on `pe2` sent updated Label Mapping messages for its local prefixes (`10.255.0.4/32`, `192.168.2.0/24`, `10.0.3.0/31`), replacing `3` with `0` without dropping the session. `p2` updated its LFIB (`21 as to 0 via inet 10.0.3.1 dev eth2`).

On `p2–pe2`, eastbound packets now carry a 4-byte MPLS header (`Label: 0, S: 1`) preserving TC bits to `pe2`, while westbound packets on `pe1–p1` are still popped by `p1`.

> **Think about it:** In the two traceroutes, `h1 → h2` (Explicit Null) takes **6 hops** while `h2 → h1` (PHP) takes **5 hops**, and `p1`/`p2` print `*`. Read **Implementation notes** below — why did Explicit Null add an extra TTL hop on Linux?

## Part 4 — Ordered vs Independent label distribution control

### The problem

Suppose LDP breaks on `p2–pe2` while IS-IS stays up. Should `p1` still hand `pe1` a label for `10.255.0.4/32` even though `p2` has no label from `pe2`?

**Label Distribution Control Mode** (RFC 5036 §2.6.1) answers that:

- **Independent Control** (FRR and Cisco IOS default): Advertises a local label for an IGP prefix immediately without waiting for the downstream next hop. Fast, but an upstream router can push labels toward a broken **Label Switched Path (LSP)**, silently blackholing Virtual Private Network (VPN) traffic.
- **Ordered Control** (Junos default; optional in FRR): Advertises a label **only** if the router is egress *or* holds a downstream next-hop binding. Every LSP builds strictly egress-to-ingress (`pe2 → p2 → p1 → pe1`), like a relay team confirming each runner is ready before passing the baton.

```mermaid
sequenceDiagram
  participant pe1
  participant p1
  participant p2
  participant pe2
  pe2->>p2: 1. Label Map 192.168.2.0/24 (egress)
  Note over p2: Downstream binding installed
  p2->>p1: 2. Label Map 192.168.2.0/24
  Note over p1: Downstream binding installed
  p1->>pe1: 3. Label Map 192.168.2.0/24
```

```show
title: Ordered Control builds LSPs strictly egress-to-ingress
text: Under Ordered Control, p2 waits for pe2's binding before advertising to p1, and p1 waits for p2 before advertising to pe1.
simulate:
  - {from: pe2, to: p2, label: "1. Egress binds 192.168.2.0/24", at: 0, color: "#1c7ed6"}
  - {from: p2, to: p1, label: "2. p2 binds after rx from pe2", at: 1.2, color: "#2b8a3e"}
  - {from: p1, to: pe1, label: "3. p1 binds after rx from p2", at: 2.4, color: "#2b8a3e"}
```

**Predict:** If LDP were broken on the `p2–pe2` link while IS-IS remained up, what would `p1` advertise to `pe1` for `10.255.0.4/32` under Independent Control vs Ordered Control?

**Task 4.** Enable `ordered-control` under `mpls ldp` on all four routers (`pe1`, `p1`, `p2`, `pe2`):

```on:pe1
configure terminal
mpls ldp
 ordered-control
exit
end
```

```on:p1
configure terminal
mpls ldp
 ordered-control
exit
end
```

```on:p2
configure terminal
mpls ldp
 ordered-control
exit
end
```

```on:pe2
configure terminal
mpls ldp
 ordered-control
exit
end
```

Verify the running LDP configuration and confirm the sessions and bindings remain healthy across all four routers:

```on:pe1
show running-config ldpd
show mpls ldp ipv4 binding 192.168.2.0/24
```

Run **Ping h1 → h2** in **Tests** to verify end-to-end forwarding across the ordered-control LSP.

### What if LDP breaks downstream?

Try it (exploration, not a graded task): temporarily remove `eth2` from LDP on `p2` while leaving IS-IS up, then check `p1`'s LIB for `10.255.0.4/32`:

```on:p2
configure terminal
mpls ldp
 address-family ipv4
  no interface eth2
 exit-address-family
exit
end
```

```on:p1
show mpls ldp ipv4 binding 10.255.0.4/32
```

Because `p2` lost its downstream binding from `pe2`, Ordered Control makes `p2` withdraw its label from `p1`, and `p1` withdraws its label from `pe1` — `show mpls ldp ipv4 binding 10.255.0.4/32` shows no active remote label. Restore `eth2` on `p2` before running checks:

```on:p2
configure terminal
mpls ldp
 address-family ipv4
  interface eth2
  exit
 exit-address-family
exit
end
```

### What happened

With `ordered-control`, FRR's `ldpd` refuses to advertise a local label for a non-local FEC until a downstream next-hop binding is in the LIB. Under Independent Control, `p2` and `p1` would keep advertising labels to `pe1` even with `p2–pe2` LDP down, hiding the broken LSP. With Ordered Control, the withdrawal cascades to `pe1` immediately.

> **Think about it:** Ordered Control prevents an incomplete LSP when LDP fails downstream, but what if IS-IS comes up on a restored link *before* LDP finishes its TCP session? How does **LDP–IGP Synchronization** (RFC 5443, in `mpls-troubleshooting`) close that window?

## Implementation notes

- **Linux `mpls_router` and `traceroute`:** Commercial routers (Cisco IOS-XR, Junos, Nokia SR OS) generate Internet Control Message Protocol (ICMP) Time Exceeded for MPLS TTL=0 (RFC 3032 §2.3.2, RFC 4950). Linux's `net/mpls/af_mpls.c` silently drops expired MPLS frames, so `p1` and `p2` appear as `*` in `traceroute` even with `ip_ttl_propagate = 1`.
- **Explicit Null adds one TTL hop on Linux:** Compare **Traceroute h1 → h2 (Explicit Null)** (6 hops) against **Traceroute h2 → h1 (PHP)** (5 hops). On `pe2`, `mpls_router` decrements MPLS TTL while popping Label `0`, and the IPv4 stack decrements IP TTL a second time.
- **Label scope and defaults:** FRR allocates labels for *all* IGP prefixes unless `label local allocate host-routes` is set (production cores restrict LDP to `/32` loopbacks and recurse BGP next hops, as in `mpls-l3vpn`). FRR also defaults to Independent Control (like Cisco IOS; Junos defaults to Ordered Control) and sets GTSM (`G=1`, RFC 6720) in Link Hellos.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp
```

## Further consideration

1. **Host-route-only LDP vs all-prefix allocation:** Why do production providers keep customer prefixes out of IS-IS, configure `label local allocate host-routes`, and rely on BGP next-hop recursion instead?
2. **Transport address stability:** If `pe1` and `p1` shared two Equal-Cost Multi-Path (ECMP) links, how would LDP behave on a single link failure with an interface transport address versus a `/32` loopback?
3. **PHP vs Explicit Null in L3VPN:** With a two-label stack (outer LDP + inner VPN label), does PHP expose the customer IP packet on `p2–pe2`, and why did RFC 4182 relax RFC 3032's bottom-of-stack rule?
4. **LDP vs Segment Routing over MPLS (SR-MPLS):** Which operational failure modes disappear when IS-IS distributes labels directly (as in `srmpls-segment-routing-prefix-node-sids`) instead of running LDP alongside it?

## Reference

- [RFC 3031 §3.10–§3.16](https://www.rfc-editor.org/rfc/rfc3031#section-3.10): MPLS architecture, FEC, NHLFE, ILM, LSP ingress/egress, and Penultimate Hop Popping (Parts 1–2)
- [RFC 3032 §2.1 & §2.3](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): 32-bit label stack entry encoding, reserved labels (Explicit Null `0`, Implicit Null `3`), and TTL propagation (Parts 2–3)
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182): Removing the bottom-of-stack restriction on MPLS Explicit Null labels (Part 3)
- [RFC 5036 §2.4–§2.6 & §3.5](https://www.rfc-editor.org/rfc/rfc5036#section-2.4): LDP Basic Discovery, Active/Passive TCP role selection, Session FSM, label distribution control/retention/advertisement modes, and message formats (Parts 1–4)
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462): Renaming the MPLS EXP field to Traffic Class (TC) (Part 3)
- [RFC 6720](https://www.rfc-editor.org/rfc/rfc6720): Generalized TTL Security Mechanism (GTSM) for LDP (Part 1 & Implementation notes)
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `mpls ldp`, `ordered-control`, `label local advertise explicit-null`, and `show mpls ldp` commands (Parts 1–4)
