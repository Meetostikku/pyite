# First-hop redundancy, route preference and redistribution

Real networks rarely rely on one router or one routing protocol. Offices put two gateway routers on a Local Area Network (LAN) so a single box failure never cuts off users; edges learn the same destination from multiple protocols at once; and merged networks copy routes across protocol boundaries. Each of those designs introduces a specific coordination problem. This lesson explains how the Virtual Router Redundancy Protocol (VRRP), administrative distance, and route redistribution work—and the failure modes you will observe and fix in the next three labs.

## First-hop redundancy: why hosts need a virtual gateway

A host on a LAN holds a single default gateway Internet Protocol (IP) address, learned statically or from the Dynamic Host Configuration Protocol (DHCP). Hosts do not run dynamic routing protocols. If that gateway router fails, hosts keep sending packets to its Media Access Control (MAC) address indefinitely, even if a second healthy router sits plugged into the same switch.

The **Virtual Router Redundancy Protocol version 3 (VRRPv3)** (Request for Comments (RFC) 9568) solves this by letting two or more routers share one **virtual IP address** and one **virtual MAC address**. One router—the **Master** (called the *Active Router* in RFC 9568)—answers Address Resolution Protocol (ARP) requests for the virtual IP and forwards traffic. The other routers act as **Backups**: they listen silently and take over the exact same virtual IP and MAC if the Master goes quiet. Hosts never change their gateway or notice the switchover.

### VRRPv3 packet format, virtual MAC, and timers

Routers sharing a virtual gateway join a **Virtual Router ID (VRID)** from `1` to `255`. For IPv4, the shared virtual MAC address is derived deterministically from the VRID (RFC 9568 §7.3): `00:00:5e:00:01:{VRID}` in hexadecimal (so VRID `1` uses `00:00:5e:00:01:01`).

The Master sends periodic VRRP **Advertisement** packets to multicast address `224.0.0.18` (Ethernet `01:00:5e:00:00:12`) using IP protocol number `112` and Time to Live (TTL) equal to `255` (RFC 9568 §5). VRRPv3 measures advertisement intervals in **centiseconds** (1/100 s), with a default of `100` cs (1 second), allowing sub-second failover:

```figure
type: header
title: VRRPv3 Advertisement (RFC 9568 §5.1), IPv4
fields:
  - {name: Version, bits: 4, value: 3, about: "VRRP version"}
  - {name: Type, bits: 4, value: 1, about: "Message type: 1 is Advertisement"}
  - {name: Virtual Router ID, short: VRID, bits: 8, about: "Which virtual router (1-255) this advertisement is for"}
  - {name: Priority, bits: 8, about: "Higher wins the election (255 = owns the virtual IP, 0 = giving up)"}
  - {name: Count IPvX Addr, short: Count IP, bits: 8, about: "How many virtual addresses follow"}
  - {name: Rsvd, bits: 4, about: "Reserved, must be 0"}
  - {name: Max Advertise Interval, short: Max Adv Int, bits: 12, highlight: true, about: "How often the Master advertises, in centiseconds (1/100 s)"}
  - {name: Checksum, bits: 16, about: "Covers the whole VRRP message and a pseudo-header"}
  - {name: Virtual IPv4 Addresses, short: Virtual IPs, bits: var, about: "The shared gateway address or addresses, 4 bytes each"}
```

| Field | Size | Purpose |
|---|---|---|
| `Version` / `Type` | 4 + 4 bits | Version `3` (VRRPv3) or `2` (VRRPv2); Type `1` (Advertisement) |
| `Virtual Rtr ID (VRID)` | 8 bits | Group number (`1–255`), matching the last byte of the virtual MAC |
| `Priority` | 8 bits | `1–254` configurable (default `100`); `255` = IP address owner; `0` = Master resigning immediately |
| `Max Adver Int` | 12 bits | Master's advertisement interval in centiseconds (default `100` = 1 s) |
| `IP Address(es)` | 32 bits each | One or more virtual IPv4 addresses protected by this group |

### State machine, election, and preemption

VRRP uses a three-state machine (RFC 9568 §6.4): **Initialize**, **Backup**, and **Master**.

```mermaid
stateDiagram-v2
  [*] --> Initialize
  Initialize --> Master: Priority == 255 (IP owner)
  Initialize --> Backup: Priority < 255
  Backup --> Master: Master_Down_Timer expires
  Master --> Backup: Receive higher priority advert<br/>(or equal priority + higher IP)
  Master --> Initialize: Interface down / shutdown (sends Priority 0)
```

While in **Backup**, a router resets its `Master_Down_Timer` whenever it hears an acceptable Advertisement. That timer equals:

`Master_Down_Interval = (3 × Master_Adver_Interval) + Skew_Time`

where `Skew_Time = ((256 − Priority) × Master_Adver_Interval) / 256` (RFC 9568 §6.1). With a 100 cs (1 s) interval and default priority `100`, `Skew_Time` is `60` cs (600 ms in integer centiseconds; 609.375 ms exact), so `Master_Down_Interval` is `3.6 s`. Higher-priority backups have a smaller skew, so they expire and claim Master first.

When a Backup becomes Master, it immediately broadcasts a **gratuitous ARP** from the virtual MAC so Ethernet switches update their MAC tables to the new router's port without waiting for MAC ageing.

- **Tie-breaking:** if two routers simultaneously act as Master with equal priority (for example after a split LAN reconnects), the router with the **higher primary IP address** stays Master (RFC 9568 §6.4.3). A Backup with *equal* priority never preempts a working Master.
- **Preemption:** enabled by default. When a higher-priority router recovers in Backup state, it ignores the lower-priority Master's adverts, lets its `Master_Down_Timer` expire, and takes over. Disabling preemption prevents a flapping router from bouncing traffic back and forth, at the cost of leaving traffic on the backup path until manual intervention.
- **The uplink blind spot:** VRRP only monitors reachability on the LAN. If the Master loses its upstream Wide Area Network (WAN) link, it keeps advertising on the LAN and blackholes every host's traffic. Operators close this gap either by **interface/object tracking** (decrementing VRRP priority when the uplink fails so the backup preempts) or by keeping a backup route across the LAN through the peer router.
- **VRRP versus anycast gateways:** VRRP elects one active router per group because two routers answering for the same MAC on a shared Ethernet switch would cause MAC flapping. In modern data center fabrics running Ethernet Virtual Private Network (EVPN, RFC 9135), every leaf switch owns the exact same virtual IP and MAC as an **anycast gateway** because the EVPN control plane isolates host traffic per leaf and never exposes duplicate gateway MACs across a shared LAN.

## Choosing between protocols: administrative distance and preference

A router often learns the exact same prefix (same network and mask) from multiple sources—for example, Open Shortest Path First (OSPF), Border Gateway Protocol (BGP), and a static route. Because OSPF's link cost and BGP's Autonomous System (AS) path length are incomparable units, the router ranks sources by **Administrative Distance (AD)** (Cisco, FRRouting (FRR)) or **route preference** (Nokia SR Linux, Juniper Junos). Lowest number wins (RFC 1812 §5.2.4.3).

| Route source | FRR / Cisco AD | SR Linux / Junos preference |
|---|---|---|
| Connected / local | 0 | 0 |
| Static | 1 | 5 |
| External BGP (eBGP) | 20 | 170 |
| OSPF internal | 110 | 10 |
| OSPF external | 110 | 150 |
| Intermediate System to Intermediate System (IS-IS) (Level 1 / Level 2) | 115 | 15 / 18 |
| Internal BGP (iBGP) | 200 | 170 |

Look closely at the **eBGP versus OSPF** row: FRR trusts eBGP (`20`) over OSPF (`110`), while SR Linux trusts OSPF (`10`) over eBGP (`170`). In a multi-vendor network with one SR Linux edge and one FRR edge, both learning the same prefix from OSPF and eBGP, traffic leaves via OSPF in one direction and returns via eBGP in the other—an **asymmetric path**. Asymmetric paths complicate troubleshooting and break stateful firewalls that only see half of each connection. Fixing it requires aligning AD/preference policy consistently across vendors.

## Route redistribution: copying routes across boundaries

When two networks run different Interior Gateway Protocols (IGPs)—for example, OSPF in one office and Intermediate System to Intermediate System (IS-IS) in an acquired office—a border router running both protocols can copy routes from one into the other. That is **redistribution**.

Redistribution obeys two strict rules:

1. **Only routes currently selected (active) in the router's Routing Information Base (RIB) are redistributed.** If a border router knows a prefix via both IS-IS and OSPF, and OSPF won in its RIB, `redistribute isis` will *not* export that prefix into OSPF.
2. **Original metrics do not translate.** The border router assigns a **seed metric**. In OSPF, the border acts as an Autonomous System Boundary Router (ASBR) and originates a **Type 5 AS-External Link-State Advertisement (LSA)** (RFC 2328 §A.4.5), defaulting to metric `20` and **External Type 2 (E2)** (which keeps the external cost constant across the OSPF domain, whereas **E1** adds the internal OSPF path cost to the ASBR).

### How two-point mutual redistribution creates a loop

With a single border router, redistribution is simple. Add a second border router for redundancy, and a subtle interaction between AD and redistribution creates both **suboptimal routing** and **persistent routing loops**:

1. Border 1 (`r2`) redistributes east prefix `192.168.2.0/24` from IS-IS into OSPF as a Type 5 external route.
2. Border 2 (`r3`) now hears `192.168.2.0/24` from *two* sources: directly from IS-IS (FRR AD `115`) and indirectly from `r2` via OSPF external (FRR AD `110`).
3. Because `110 < 115`, `r3` prefers the OSPF copy! Traffic from `r3` to the east detours back through the OSPF domain (suboptimal routing).
4. Worse, because `r3`'s active route is now OSPF, `r3`'s `redistribute ospf` into IS-IS feeds `192.168.2.0/24` **back into IS-IS**.
5. If the real `192.168.2.0/24` link fails, `r2` still learns the prefix from `r3`'s IS-IS echo, so `r2` keeps advertising it into OSPF, and `r3` keeps advertising it back into IS-IS. The dead route survives forever and packets loop `r1 → r2 → r4 → r3 → r1` until TTL expires.

```mermaid
flowchart TD
  A["East prefix in IS-IS"] --> B["r2 redistributes IS-IS → OSPF (AD 110)"]
  B --> C["r3 prefers OSPF (110) over IS-IS (115)"]
  C --> D["r3 redistributes OSPF → IS-IS"]
  D -->|"Real east link fails:<br/>echo keeps itself alive"| B
```

### Stopping loops: route tags and external AD

Operators defend two-point redistribution with two complementary mechanisms:

- **Route tags (RFC 2328 §A.4.5):** every OSPF Type 5 LSA carries a 32-bit **External Route Tag** field (and IS-IS carries administrative tags per RFC 5130). Using a **route map**, both borders stamp `tag 100` on every route redistributed from IS-IS into OSPF, and deny `tag 100` when redistributing from OSPF back into IS-IS. The circle is broken regardless of AD.
- **Raising OSPF external AD:** setting OSPF external distance above IS-IS (for example `200` on FRR, matching SR Linux/Junos's separation of internal and external OSPF preference) ensures every border prefers native IS-IS routes over redistributed OSPF copies, eliminating suboptimal detours.

## What goes wrong and how you'd see it

- **VRRP split-brain (two Masters):** both routers report `Master` and the switch logs the virtual MAC flapping between two ports. Causes include a blocked/filtered LAN link, mismatched VRID, or mismatched VRRP version (v2 vs v3).
- **Hidden forgotten static route:** a temporary static route (AD `1` / preference `5`) left behind after maintenance silently overrides OSPF (`110` / `10`), creating an unexpected hop or asymmetric path.
- **VRRP security exposure:** VRRPv3 intentionally omits authentication (RFC 9568 §9), so any rogue host on the LAN sending priority `254` adverts for VRID `1` can hijack the gateway unless switch ports filter IP protocol `112`.

## Check your understanding

1. Two routers run VRRPv3 (VRID `5`, interval `100` cs) with priorities `200` and `100`. What is the virtual MAC address, and roughly how long does the priority-`200` router wait when preempting?

   <details class="deeper"><summary>Answer</summary>

   The virtual MAC is `00:00:5e:00:01:05`. Its `Skew_Time` is `((256 − 200) × 100) / 256 ≈ 21` cs (~219 ms), so `Master_Down_Interval` is `300 + 21 = 321` cs (~3.2 s).

   </details>

2. An SR Linux router and an FRR router both learn `192.168.2.0/24` via OSPF and eBGP using vendor defaults. Which protocol wins on each router, and what happens to traffic?

   <details class="deeper"><summary>Answer</summary>

   SR Linux picks OSPF (preference `10` beats eBGP `170`), while FRR picks eBGP (AD `20` beats OSPF `110`). Traffic flows asymmetrically—out over OSPF and back over eBGP.

   </details>

3. Why do production networks use *both* route tags and adjusted external administrative distance on two-point mutual redistribution borders?

   <details class="deeper"><summary>Answer</summary>

   Adjusting external AD prevents suboptimal routing on each border, while route tags guarantee a route can never re-enter its origin protocol even if a border is misconfigured or a third border is added later.

   </details>

4. Why can't you simply run an anycast gateway on two routers plugged into a plain Ethernet switch?

   <details class="deeper"><summary>Answer</summary>

   Both routers would answer ARP and transmit with the same MAC address on the same Layer 2 broadcast domain, causing the switch's MAC table to flap back and forth between the two router ports on every frame.

   </details>

## Where you'll see this

- `routing-vrrp`: VRRPv3 election, `Master_Down_Interval`, preemption, the uplink blind spot, and anycast gateways.
- `routing-route-selection`: multi-vendor AD/preference mismatches, floating statics, and multi-source fallback.
- `routing-redistribution`: OSPF Type 5 LSAs, mutual redistribution loops, route tags, and external AD.
- `routing-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
