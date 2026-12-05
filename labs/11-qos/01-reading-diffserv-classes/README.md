# Classes of service: the DiffServ model

A router with one queue treats every packet the same, which sounds fair until a phone call waits
behind a backup. Quality of Service (QoS) is about treating traffic *differently on purpose*, and
Differentiated Services (DiffServ) is how almost every network does it today. This lesson explains
the model: the label in the packet, what it means, who writes it and how it survives the journey. It
has no commands; `qos-diffserv` puts it to work.

## Why some traffic needs more

Applications want very different things from a network:

| Application | Bandwidth | Delay | Jitter | Loss |
|---|---|---|---|---|
| voice call | small, about 100 kbit/s | under about 150 ms one way | low | very low |
| video call | medium, a few Mbit/s | low | low | low, it adapts its rate |
| web page | bursts | moderate | doesn't matter | recovered by the Transmission Control Protocol (TCP) |
| backup | as much as it can get | doesn't matter | doesn't matter | recovered by TCP |

A congested link can't give everyone everything. It can decide **who waits** and **who is dropped**,
and that's all QoS ever does: it never creates capacity, it only spends it according to a policy.

## Two ways to do it

The first design, **Integrated Services** (IntServ, Request for Comments (RFC) 1633), reserved resources per flow: before
a call, the phone asked every router on the path, with the Resource Reservation Protocol (RSVP,
RFC 2205), to set aside its bandwidth. It worked, but every router had to remember every flow, and a
core router carries millions. IntServ never scaled beyond small networks.

**Differentiated Services** (RFC 2474, RFC 2475) turned it round:

- traffic is sorted into a **handful of classes**, not millions of flows;
- the class is **written into each packet** at the edge of the network, once;
- each router treats a packet according to the class in its header, with no per-flow memory.

The cost is that DiffServ promises a **class** a treatment, not a flow a guarantee: if ten calls are
admitted to a voice class sized for five, all ten suffer. Sizing classes, and admitting only what
fits, is the network designer's job.

## The label: the DS field

The second byte of the IPv4 header, and the Traffic Class byte of IPv6, carries the class. It has
had three lives:

| Era | Definition | Layout |
|---|---|---|
| 1981 | Internet Protocol (IP) Precedence (RFC 791) | 3 bits of priority, 0 to 7, plus delay, throughput and reliability flags |
| 1992 | Type of Service (RFC 1349) | precedence plus a 4-bit type of service |
| 1998 onwards | **DS field** (RFC 2474, RFC 3168) | 6 bits of **Differentiated Services Code Point** (DSCP), 2 bits of **Explicit Congestion Notification** (ECN) |

```figure
type: header
title: The DS field, one byte (RFC 2474 §3, RFC 3168 §5)
width: 8
fields:
  - {name: DSCP, bits: 6, highlight: true, about: "Differentiated Services Code Point: the traffic class. Its top three bits line up with the old IP Precedence field (RFC 2474 §4.2.2.2)"}
  - {name: ECN, bits: 2, about: "Explicit Congestion Notification"}
```

The top three bits of the DSCP are the old Precedence field, which is why the class selectors
`CS0` to `CS7` still sort the same way.

Tools still often print the whole byte as `tos`. To read the DSCP, divide by four: `tos 0xb8` is 184,
DSCP 46. To go the other way, multiply by four.

## Behaviours, not priorities

A DSCP doesn't say "priority 5". It selects a **per-hop behaviour** (PHB): the externally visible
treatment a packet gets at each router. How a router builds that behaviour, with which queue and
scheduler, is left to the router. The standard behaviours:

| PHB | DSCPs | Promise |
|---|---|---|
| **Default**, also Default Forwarding (DF) | 0 | best effort: whatever is left |
| **Class Selector** (`CS`) | `CS1` to `CS7`: 8, 16 … 56 | compatible with old IP Precedence: a higher class is at least as good |
| **Assured Forwarding** (`AF`, RFC 2597) | four classes × three drop precedences | each class gets a share; within a class, higher drop precedence is dropped first |
| **Expedited Forwarding** (`EF`, RFC 3246) | 46 | low delay, low jitter, low loss, at an agreed rate |
| **Lower Effort** (`LE`, RFC 8622) | 1 | only bandwidth nobody else wants; may starve |

`AF`*xy* has class *x* (1 to 4) and drop precedence *y* (1 to 3), and its DSCP is 8*x* + 2*y*:
`AF11` is 10, `AF41` is 34, `AF43` is 38. Drop precedence matters when a policer **remarks** rather
than drops: traffic within its contract stays `AF41`, the excess becomes `AF42` or `AF43`, and if the
class's queue fills later, the excess is dropped first.

## The standard classes

RFC 4594 turns the behaviours into a recommended set of service classes. Most enterprise and
provider designs start from it and merge classes they don't need:

| Service class | DSCP | Examples | Usual treatment |
|---|---|---|---|
| Network Control | `CS6` | routing protocols | its own small, protected share |
| Telephony | `EF` | voice | strict priority, policed |
| Signaling | `CS5` | call setup | a small share |
| Multimedia Conferencing | `AF41`, `AF42`, `AF43` | video calls | a share, with drop precedence |
| Real-Time Interactive | `CS4` | interactive video, gaming | a share |
| Multimedia Streaming | `AF31`, `AF32`, `AF33` | video on demand | a share |
| Broadcast Video | `CS3` | live television | a share |
| Low-Latency Data | `AF21`, `AF22`, `AF23` | transactions, web applications | a share |
| Operations and management | `CS2` | management traffic | a share |
| High-Throughput Data | `AF11`, `AF12`, `AF13` | transfers, backups | a share |
| Standard | `DF` | everything else | best effort |
| Low-Priority Data | `CS1`, now `LE` | bulk that may wait | leftovers |

A small office might use four: voice (`EF`), video (`AF41`), business data (`AF21`) and the rest
(`DF`).

## Edge, interior and trust

A **DiffServ domain** is a network that agrees on what each DSCP means. Its routers have two roles:

```mermaid
flowchart LR
  H["hosts"] --> E["edge:<br/>classify, mark,<br/>police, remark"]
  E --> C1["interior:<br/>queue by DSCP"]
  C1 --> C2["interior:<br/>queue by DSCP"]
  C2 --> E2["edge of the next domain:<br/>re-classify by agreement"]
```

- An **edge** router **classifies** traffic (by the port or virtual network it arrived on, by addresses
  and ports, or by a mark it trusts), **marks** the DSCP, and **conditions** it: polices to a rate
  and remarks what exceeds it. This is the careful, slow work, done once.
- An **interior** router reads the six bits and applies the behaviour. It doesn't check whether the
  mark is deserved (RFC 2474 §7.1).

Because the interior trusts every mark, the edge must not trust marks blindly. The **trust
boundary** is where the network stops believing what hosts wrote and decides for itself. Phones the
network manages may be trusted; laptops usually aren't, because any program can set its own DSCP to
`EF`. Between two organisations, the boundary is a contract: a provider honours a customer's `EF`
only up to the rate both agreed, and resets anything else.

## Carrying the class below IP

Switches and label-switching routers don't read the IP header, so the class is copied into the
headers they do read:

| Header | Field | Bits | Values |
|---|---|---|---|
| Ethernet with an 802.1Q tag | Priority Code Point (PCP) | 3 | 0 to 7; voice is usually 5 |
| Multiprotocol Label Switching (MPLS) | Traffic Class (TC, RFC 5462) | 3 | 0 to 7, copied from the DSCP as the label is pushed |
| a tunnel's outer IP header | DSCP | 6 | copied from the inner header, or set by the tunnel's own policy (RFC 2983) |

Three bits hold only eight values, so the mapping from 64 DSCPs to 8 PCP or TC values is part of
the design. And when a packet is encrypted in a tunnel, routers on the way see only the outer
header: if the tunnel doesn't copy the class out, every packet inside it is best effort.

Across the public Internet there is no agreed meaning: many networks reset the DSCP to 0 at their
borders, and the ones that don't make no promises about it. DiffServ works inside networks, and
between networks that have agreed.

## Check your understanding

1. `tcpdump` shows `tos 0x88`. What's the DSCP, and which service class does RFC 4594 give it?

   <details class="deeper"><summary>Answer</summary>

   0x88 is 136; 136 ÷ 4 = 34, which is `AF41`: Multimedia Conferencing, video calls.

   </details>

2. Why could IntServ guarantee a single call's bandwidth while DiffServ can't, and why did DiffServ
   win anyway?

   <details class="deeper"><summary>Answer</summary>

   IntServ reserved resources per flow at every router on the path, so it knew each call. That needs
   per-flow state in every router, which doesn't scale to core networks with millions of flows.
   DiffServ keeps no per-flow state, so it scales, at the cost of promising treatment per class.

   </details>

3. A policer meters a video class at 2 Mbit/s and remarks the excess from `AF41` to `AF42`. Later
   the video class's queue fills. Which packets are dropped first, and why is that better than
   dropping the excess at the policer?

   <details class="deeper"><summary>Answer</summary>

   The `AF42` ones. Remarking lets the excess through when there's room, and sacrifices it first only
   when there isn't; dropping at the policer would lose it even on an idle link.

   </details>

4. A branch connects to head office through an encrypted tunnel over the Internet. Calls are marked
   `EF` at the branch. Where can that mark help, and where can't it?

   <details class="deeper"><summary>Answer</summary>

   It helps at the branch's own outgoing queue, before the tunnel, and inside the tunnel only if the
   outer header carries a copy of it. Across the Internet, providers generally ignore or reset it, so
   it can't buy priority there.

   </details>

## Where you'll see this

- `qos-diffserv`: marking at the edge, a per-hop behaviour for `EF`, and a trust boundary.
- `qos-queuing-aqm`: `AF41` for video, and a share for each class.
- The MPLS labs, starting with `mpls-l3vpn`: the label stack entry, whose Traffic Class field sits
  beside the label.

## Reference

- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474): the DS field, DSCP, Default and Class Selector PHBs, boundary nodes (§7.1)
- [RFC 2475](https://www.rfc-editor.org/rfc/rfc2475): the DiffServ architecture: domains, edge and interior, traffic conditioning
- [RFC 1633](https://www.rfc-editor.org/rfc/rfc1633) and [RFC 2205](https://www.rfc-editor.org/rfc/rfc2205): Integrated Services and RSVP
- [RFC 2597](https://www.rfc-editor.org/rfc/rfc2597): Assured Forwarding
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246): Expedited Forwarding
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594): service class guidelines (Figure 3)
- [RFC 8622](https://www.rfc-editor.org/rfc/rfc8622): Lower Effort
- [RFC 3168](https://www.rfc-editor.org/rfc/rfc3168): ECN's two bits
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462): the MPLS Traffic Class field
- [RFC 2983](https://www.rfc-editor.org/rfc/rfc2983): DiffServ and tunnels
- [RFC 791](https://www.rfc-editor.org/rfc/rfc791) and [RFC 1349](https://www.rfc-editor.org/rfc/rfc1349): IP Precedence and Type of Service
