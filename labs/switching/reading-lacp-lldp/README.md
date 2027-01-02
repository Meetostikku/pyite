# Link aggregation, hashing and LLDP

## Introduction

Spanning tree keeps a network loop-free, but it does so by blocking spare cables. If you wire two
10 Gbit/s links between two switches, one sits idle while you pay for both. Link aggregation solves
that by turning multiple physical cables into a single logical link. Neighbor discovery lets
switches confirm which cables actually plug into which ports. This lesson explains the Link
Aggregation Control Protocol (LACP), per-flow load balancing, and the Link Layer Discovery Protocol
(LLDP).

**Where it came from.** The switching primer, `switching-primer`, tells the module's story, and the
spanning tree lesson, `switching-reading-spanning-tree`, tells why spare cables get blocked. Link
aggregation and discovery have stories of their own:

**The 1997 tutorial.** Bundling was already on sale before there was a standard for it, and each vendor did it its own
way. On 11 November 1997, at an Institute of Electrical and Electronics Engineers (IEEE) 802 tutorial in Montreal, engineers from Cisco, Bay,
Hewlett-Packard, Sun Microsystems and 3Com presented their trunking schemes (the tutorial slides list
Cisco, Bay, HP, Sun and 3Com). Hewlett-Packard's
Paul Congdon cited Sun Trunking 1.0 and Cisco's Fast EtherChannel as examples. His case was
servers: his slides say it may be more cost effective to trunk several lower-speed links, and
trunking adds failover too. He ended by asking for work on a standard to begin at once.

3Com's Del Friedman listed what goes wrong when a trunk has no protocol of its own. Unless a standard
addressed these issues, he warned, interoperability problems would persist.

**The standard.** Friedman put the cost of an in-band hello protocol at under 0.01% of a 100 Mbit/s link. A study
group followed (its unconfirmed February 1998 minutes record about 130 attendees), the project
was approved in June 1998, and IEEE 802.3ad was approved in March 2000. It included an in-band protocol, the Link
Aggregation Control Protocol.

**Discovery protocols.** Cisco Discovery Protocol (CDP), invented at Cisco by Keith McCloghrie and
Dino Farinacci, first appeared on Cisco products in 1994. Cisco's own account of what came next is
that applications such as voice came to depend on these protocols, and the vendor-specific versions
led to interoperability problems between vendors' equipment, so a single standardized discovery
protocol became necessary ([Cisco, "LLDP-MED and Cisco Discovery Protocol"](https://www.cisco.com/en/US/technologies/tk652/tk701/technologies_white_paper0900aecd804cd46d.html)).
The IEEE 802.1 working group's answer, 802.1AB, was approved and published on April 5, 2005, edited
by Paul Congdon and Bill Lane, as a protocol for "discovering the physical topology" of a local area network (LAN)
([IEEE 802.1AB project page](https://www.ieee802.org/1/pages/802.1ab.html)). The same white paper says Cisco
will continue to fully support CDP along with LLDP.

**Where it's used today.** Link aggregation is still an active standard: the IEEE lists its
802.1AX-2020 edition as active
([IEEE SA: 802.1AX](https://standards.ieee.org/ieee/802.1AX/4176/)).

**Where this lesson fits.** This is the deep dive before the link aggregation labs,
`switching-lacp-lldp-lag`, `switching-lacp-lldp-hashing` and `switching-lacp-lldp-lldp`. It comes
after the spanning tree series; the next topic, `switching-reading-l2-security`, defends the switch
against hosts that lie.

## Before you start

This lesson assumes you know:

- **Spanning tree** (the spanning tree lesson): two parallel links form a loop, so Spanning Tree Protocol (STP) blocks one of
  them.
- **Frame and packet headers** (the Ethernet forwarding lesson and the network basics module): Media Access Control (MAC) addresses, EtherType, Internet Protocol (IP) addresses, and Transmission Control Protocol (TCP) and
  User Datagram Protocol (UDP) port numbers.
- **Hexadecimal and binary**, for reading the flag byte and for the hash worked by hand.

## Why bundle cables into a LAG

A **Link Aggregation Group (LAG)** combines several parallel physical links between the *same* two
devices into one logical interface. Linux calls it a **bond**; Cisco calls it an **EtherChannel**
or **port-channel**. This lesson says LAG for the whole logical link and **member** for each cable in
it, and says bond only for Linux's own. "To bundle" is what a switch does to the cables.

```play
zoom: next
say: >-
  Spanning tree keeps a network free of loops, but it does it by blocking spare cables. Wire two 10 gigabit
  per second links between two switches, and one of them sits idle while you pay for both. Link aggregation
  fixes that. It combines several parallel cables between the same two devices into one logical link, called
  a Link Aggregation Group, or LAG. Linux calls it a bond, and Cisco calls it an EtherChannel, or a
  port-channel. Because the bridge sees one logical port instead of two, three good things follow. First, no
  loop forms: spanning tree sees a single link and blocks nothing, so both cables carry traffic at the same
  time. Second, the bandwidth adds up: two 10 gigabit cables give 20 gigabits per second of combined
  capacity, across many conversations. Third, fast failover: if one cable breaks, the switch removes that
  member and shifts its flows to the cables that are left. How quickly depends on the platform and its
  link-monitoring settings. If a link fails silently, LACP's fast mode catches it after 3 missed messages,
  one a second.
mark: [(none), ["cable 1", "cable 2"], ~, "one logical link (LAG)", ~, ~, "No loop forms", "Aggregate bandwidth: 20 Gbit/s", "Fast failover", ~, ~]
```

Because the bridge sees one logical port instead of two separate ports:

- **No loop forms:** Spanning Tree Protocol (STP) sees a single link and blocks nothing. Both
  cables carry traffic at the same time.
- **Aggregate bandwidth:** two 10 Gbit/s cables provide 20 Gbit/s of combined capacity across many
  conversations.
- **Fast failover:** if one cable breaks, the switch simply removes that member from the set it hashes flows onto (see Per-flow
  hashing below) and shifts flows to the surviving members. It does so as soon as it notices the carrier
  drop; how quickly depends on the platform and its link-monitoring settings. If the link fails
  silently, it does so after 3 missed LACP messages (3 × 1 s) in LACP fast mode.

```mermaid
flowchart LR
  C1["cable 1"] --> L["one logical link (LAG)"]
  C2["cable 2"] --> L
  L --> N["No loop forms"]
  L --> B["Aggregate bandwidth: 20 Gbit/s"]
  L --> F["Fast failover"]
```

You *can* configure a **static** LAG with no control protocol, forcing both sides to bundle
unconditionally. That is dangerous. A technician may plug one cable into the wrong switch by
accident, or remove the LAG on one side during maintenance. The static side then keeps sending
traffic into a loop or a black hole. LACP prevents that by checking both ends before a cable carries a
single user frame.

```play
zoom: next
say: >-
  You can also build a static LAG, with no control protocol, that forces both sides to bundle no matter
  what. That's dangerous. A technician may plug one cable into the wrong switch by accident, or remove the
  LAG on one side during maintenance. The static side then keeps sending traffic into a loop or a black
  hole. The Link Aggregation Control Protocol, LACP, prevents that. It checks both ends before a cable
  carries a single user frame.
mark: ["static LAG: bundles unconditionally", ~, "one cable in the wrong switch, or the LAG removed on one side", "keeps sending traffic into a loop or a black hole", "LACP: checks both ends first", "no user frame until both ends are checked"]
```

```mermaid
flowchart LR
  S["static LAG: bundles unconditionally"] --> W["one cable in the wrong switch, or the LAG removed on one side"]
  W --> X["keeps sending traffic into a loop or a black hole"]
  P["LACP: checks both ends first"] --> Y["no user frame until both ends are checked"]
```

The stage draws each switch pair with one line, so the tables carry the two cables. Watch what
spanning tree does with two plain cables, and what changes once they're a LAG.

```play
show: next
say: >-
  Here are two switches, sw1 and sw2, joined by cable 1 and cable 2, both 10 gigabits per second. The stage
  draws both cables as one line, so the table shows each cable. As two separate ports, the cables form a loop
  between sw1 and sw2, so spanning tree blocks one. You've paid for 20 gigabits, and you get 10. Now bundle
  them into a LAG. Spanning tree sees one logical port, lag1, on each switch, and one link can't make a loop,
  so nothing is blocked. Different conversations now spread over both cables, for up to 20 gigabits in total.
  Then cable 1 breaks. sw1 removes it from the LAG, and moves its flows to cable 2 as soon as it notices the
  link is down. How quickly depends on the platform and its link-monitoring settings. The LAG stays up, and
  spanning tree never notices.
card: [0, ~, 1, ~, 2, ~, 3, 4, ~, ~, ~]
mark: [[sw1, sw2], ["cable 1", "cable 2"], "no: blocked", ~, "lag1 · fwd", ["lag1 · fwd", "member of lag1"], "yes", "no: down", ["no: down", "lag1 · 1 of 2"], ~, "lag1 · 1 of 2"]
```

```show
title: Two cables, first as a loop and then as one LAG
text: sw1 and sw2 are joined by cable 1 and cable 2, both 10 Gbit/s. The two cables are drawn as one line.
simplifies: The two parallel cables share one drawn link; the tables show each cable's state. Spanning tree's timers are left out.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    pc2: {at: [40, 230], kind: host}
    sw1: {at: [230, 135], kind: switch}
    sw2: {at: [470, 135], kind: switch}
    srv: {at: [680, 135], kind: host}
  links: [pc1-sw1, pc2-sw1, {sw1-sw2: 2 cables}, sw2-srv]
tables:
  "the two cables":
    columns: [cable, spanning tree sees, "carries traffic?"]
    rows:
      - [cable 1, "port of its own", "yes"]
      - [cable 2, "port of its own", "no: blocked"]
simulate:
  - caption: As two separate ports, the cables form a loop between sw1 and sw2, so spanning tree blocks one. You've paid for 20 Gbit/s and get 10.
    send: [{path: [pc1, sw1, sw2, srv], label: "all traffic on cable 1", color: "#e8590c"}]
  - caption: Bundle them into a LAG. Spanning tree now sees one logical port, lag1, on each switch. One link can't make a loop, so nothing is blocked.
    ports: {sw1:sw2: {text: "lag1 · fwd", tone: ok}, sw2:sw1: {text: "lag1 · fwd", tone: ok}}
    tables: {"the two cables": {set: [[cable 1, "member of lag1", "yes"], [cable 2, "member of lag1", "yes"]]}}
  - caption: Different conversations now spread over both cables, for up to 20 Gbit/s in total.
    send:
      - {path: [pc1, sw1, sw2, srv], label: "flow A · cable 1", color: "#e8590c"}
      - {path: [pc2, sw1, sw2, srv], label: "flow B · cable 2", color: "#c2255c", at: 0.3}
  - caption: Cable 1 breaks. sw1 removes it from the LAG and moves its flows to cable 2 as soon as it notices the link is down (how quickly depends on the platform and its link-monitoring settings). The LAG stays up and spanning tree never notices.
    tables: {"the two cables": {set: [[cable 1, "member of lag1", "no: down"]]}}
    ports: {sw1:sw2: {text: "lag1 · 1 of 2", tone: warn}}
    send: [{path: [pc1, sw1, sw2, srv], label: "flow A · cable 2", color: "#e8590c"}]
```

```play
zoom: next
say: >-
  Here is the same story, cable by cable. As two separate ports, cable 2 is blocked, and you get 10 gigabits.
  As one LAG, both cables carry traffic, for up to 20. And when cable 1 breaks, cable 2 carries all the flows,
  and the LAG stays up.
mark: [(none), ["Two separate ports", "blocked", "10 Gbit/s"], ["One LAG, lag1", "up to 20 Gbit/s"], ["Cable 1 breaks", "down", "carries all the flows", "LAG stays up"]]
```

| | Cable 1 | Cable 2 | You get |
|---|---|---|---|
| Two separate ports | carries traffic | blocked | 10 Gbit/s |
| One LAG, lag1 | carries traffic | carries traffic | up to 20 Gbit/s |
| Cable 1 breaks | down | carries all the flows | LAG stays up |

Vendors sold trunking schemes of their own before there was a standard for it (the Introduction
has the story). A LAG was called a **trunk** then, which is not the same thing as a VLAN trunk. One
vendor's 1997 slides list what goes wrong when a trunk has no protocol of its own
([Friedman](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/dftrunk.pdf)):

- Link status alone does not guarantee detection of link outages; a stuck transmitter is one example.
- Crossed wires split a trunk.
- A cable looped back turns a trunk on itself.

In each case some conversations simply disappear, and the slides rate the diagnosis difficult or
very difficult.

So **the standard carries its own in-band protocol, a simple hello exchange that
confirms each link's connectivity before it is used, catches configuration errors and configures the trunk automatically.** That protocol
is the Link Aggregation Control Protocol, and the next Part takes it apart.

```play
show: next
say: >-
  Bundling was already on sale before there was a standard for it, and each vendor did it its own way. On
  November 11, 1997, at a standards tutorial in Montreal, engineers from Cisco, Bay, Hewlett-Packard,
  Sun Microsystems and 3Com presented their trunking schemes. Hewlett-Packard's Paul Congdon wanted cheap 100
  megabit cards trunked together for servers, and asked for work on a standard to begin at once. 3Com's Del
  Friedman listed what goes wrong when a trunk has no protocol of its own. Here sw1 has a static trunk of two
  cables, meant for sw2, but cable 2 was plugged into sw3 by mistake. Both ports show their link up, so sw1
  bundles both, and flow A crosses cable 1 to the server. Then sw1 puts flow B on cable 2. It arrives at sw3,
  which knows nothing about any trunk, and the conversation simply disappears. Both ports still say up, so
  nothing points at the fault, and Friedman called diagnosing it very difficult. His answer was an in-band protocol:
  a simple hello on every cable, confirming who is at the far end before the cable carries traffic. sw1 sends
  a hello on each cable, and the far ends answer with who they are. Cable 2's partner isn't sw2, so sw1 keeps
  it out of the LAG, and flow B crosses cable 1 instead. The 802.3ad standard, approved in March 2000,
  included such a protocol: the Link Aggregation Control Protocol.
card: [{still: 0}, ~, ~, ~, ~, 1, 2, ~, 3, ~, 4, 5, ~]
mark: [(none), ~, ~, ~, ["trunk · up", sw1, sw2, sw3], [sw1, sw2, srv], sw1, sw3, ["up · flows lost", sw3], (none), [sw2, sw3], ["kept out", "LAG · 1 of 2", sw1], ~]
```

```show
title: A static trunk with a crossed cable, then a hello on every cable
text: sw1's two cables are meant for sw2, but cable 2 was plugged into sw3 by mistake.
simplifies: One crossed cable and two flows, slowed down. sw3 is drawn answering the hello; a switch that doesn't run the protocol would simply not answer, and the cable stays out of the LAG either way.
stage:
  nodes:
    pc: {at: [40, 260], kind: host}
    sw1: {at: [260, 260], kind: switch}
    sw2: {at: [500, 80], kind: switch}
    sw3: {at: [500, 440], kind: switch}
    srv: {at: [720, 80], kind: host}
  links: [pc-sw1, {sw1-sw2: cable 1}, {sw1-sw3: cable 2}, sw2-srv]
start:
  ports:
    sw1:sw2: "trunk · up"
    sw1:sw3: "trunk · up"
simulate:
  - caption: Both ports show link up, so the static trunk bundles both cables. Flow A crosses cable 1 to the server.
    send: [{path: [pc, sw1, sw2, srv], label: flow A, color: "#e8590c"}]
  - caption: sw1's hash puts flow B on cable 2. It arrives at sw3, which knows nothing about any trunk, and the conversation disappears.
    send: [{path: [pc, sw1, sw3], label: flow B, color: "#c2255c", drop: wrong switch}]
  - caption: Both ports still say up, so nothing points at the fault. Some conversations vanish, and the cause is very hard to diagnose.
    ports: {sw1:sw3: {text: "up · flows lost", tone: bad}}
  - caption: The fix is an in-band hello on every cable. sw1 sends one on each, and the far ends answer with who they are.
    send:
      - {from: sw1, to: sw2, label: hello, color: "#2b8a3e"}
      - {from: sw1, to: sw3, label: hello, color: "#2b8a3e", at: 1.0}
      - {from: sw2, to: sw1, label: "I'm sw2", color: "#2b8a3e", at: 2.2}
      - {from: sw3, to: sw1, label: "I'm sw3", color: "#2b8a3e", at: 3.4}
  - caption: Cable 2's partner isn't sw2, so sw1 keeps it out of the LAG and flow B crosses cable 1. IEEE 802.3ad, approved in March 2000, included such a protocol, the Link Aggregation Control Protocol.
    links: {sw1:sw3: blocked}
    ports: {sw1:sw3: {text: kept out, tone: muted}, sw1:sw2: {text: "LAG · 1 of 2", tone: ok}}
    send: [{path: [pc, sw1, sw2, srv], label: flow B, color: "#c2255c"}]
```

```quiz
question: "Why does spanning tree block nothing between sw1 and sw2 once their two cables form a LAG?"
choices:
  - text: "It sees the LAG as one logical port on each switch, and one link can't form a loop"
    correct: true
    why: "The LAG hides its members from spanning tree. Two separate cables would be a loop; one logical link isn't."
  - text: "LAG members are faster, so spanning tree prefers them"
    why: "Spanning tree doesn't choose between members at all; it never sees them individually."
  - text: "Spanning tree is turned off on switches with a LAG"
    why: "Spanning tree still runs and protects the rest of the network. It simply has nothing to block on this one link."
```

```quiz
question: "Why is a static LAG (no LACP) dangerous if a technician plugs cable 2 into the wrong switch?"
choices:
  - text: "The static side keeps sending traffic down cable 2 regardless, into a loop or a black hole, because nothing checks the far end"
    correct: true
    why: "A static LAG bundles whatever is plugged in. LACP would notice the different partner and keep cable 2 out of the LAG."
  - text: "The static LAG stops working entirely"
    why: "That would be safer. The danger is that it keeps working on the wrong cable and silently misdelivers traffic."
  - text: "Spanning tree blocks the whole LAG"
    why: "Spanning tree sees one logical port and may not notice anything is wrong. That's why LACP's checks matter."
```

## How LACP works (IEEE 802.1AX)

**LACP** runs on every member port of a LAG. It was originally Institute of Electrical and
Electronics Engineers (IEEE) 802.3ad, and is now IEEE 802.1AX-2020. Each switch sends small control
frames called **Link Aggregation Control Protocol Data Units (LACPDUs)**. They go to the reserved
Slow Protocols multicast Media Access Control (MAC) address `01:80:c2:00:00:02`, with EtherType
`0x8809` and subtype `0x01`. The Linux bridge does not forward them by default, just as it does not forward spanning tree's
Bridge Protocol Data Units (BPDUs) while spanning tree is on (kernel file br_input.c).

### Actor, Partner and the matching rules

Inside every LACPDU, the sending switch describes itself (**Actor**) and what it last heard from
the far end (**Partner**) using Type-Length-Value (TLV) blocks. Each block includes a
**State** byte: eight on/off flags written as one hexadecimal number. Hex 3f means a healthy
member; the section on timers below reads the byte flag by flag.

```play
zoom: next
say: >-
  LACP runs on every member port of a LAG. It was first standardized as 802.3ad, and today it is 802.1AX.
  Each switch sends small control frames called LACPDUs, short for Link Aggregation Control Protocol Data
  Units. They go to a reserved multicast address, the Slow Protocols address. Switches never forward Slow
  Protocols frames across a bridge, just as they never forward spanning tree's BPDUs. Inside every LACPDU,
  the sending switch describes itself, the Actor, and what it last heard from the far end, the Partner, each
  in its own Type-Length-Value block, or TLV. After them come a Collector TLV, and a Terminator with padding.
mark: [(none), ~, ~, "Subtype & Ver", ~, ["Actor TLV", "Partner TLV"], ["Collector TLV", "Terminator + Pad"]]
```

```figure
type: stack
title: LACPDU frame layout
note: "Layout as in the Linux bonding driver, include/net/bond_3ad.h."
layers:
  - {name: Subtype & Ver, bytes: 2, note: "0x01 · 0x01", about: "Slow Protocols Subtype (0x01 = LACP) and Version Number (0x01)"}
  - {name: Actor TLV, bytes: 20, note: "Type 0x01", highlight: true, about: "Sending switch's own System ID, Key, Port and State"}
  - {name: Partner TLV, bytes: 20, note: "Type 0x02", highlight: true, about: "Last LACP information heard from the far-end switch"}
  - {name: Collector TLV, bytes: 16, note: "Type 0x03", about: "Collector Max Delay (2 bytes) + 12 reserved bytes"}
  - {name: Terminator + Pad, bytes: 52, note: "Type 0x00 · 50 B pad", about: "Terminator TLV (2 bytes) followed by 50 reserved zero bytes"}
```

```figure
type: header
title: LACPDU Actor Information TLV, healthy fast active member
note: "Layout as in the Linux bonding driver, include/net/bond_3ad.h."
fields:
  - {name: TLV Type, short: Type, bits: 8, value: "0x01", about: "0x01 = Actor Information (0x02 = Partner Information, identical layout)"}
  - {name: Actor Information Length, short: Len, bits: 8, value: 20, about: "Length of this TLV in bytes (always 20)"}
  - {name: Actor System Priority, short: Sys Prio, bits: 16, value: 32768, about: "Tie-breaker priority for which switch controls port selection (lower wins)"}
  - {name: Actor System, short: System MAC, bits: 48, about: "6-byte base MAC address of the sending switch"}
  - {name: Actor Key, short: Key, bits: 16, value: 1, about: "Operational key identifying which LAG this port belongs to"}
  - {name: Actor Port Priority, short: Port Prio, bits: 16, about: "Port tie-breaker priority within the LAG"}
  - {name: Actor Port, short: Port, bits: 16, about: "Physical port number on the sending switch"}
  - {name: Expired, short: E, bits: 1, value: 0, about: "Receive machine is in Expired state (partner timed out)"}
  - {name: Defaulted, short: D, bits: 1, value: 0, about: "Using default Partner values (no LACPDUs heard)"}
  - {name: Distributing, short: Di, bits: 1, value: 1, highlight: true, about: "Transmitting user frames on this member"}
  - {name: Collecting, short: C, bits: 1, value: 1, highlight: true, about: "Accepting incoming user frames on this member"}
  - {name: Synchronization, short: S, bits: 1, value: 1, about: "Link is IN_SYNC with the aggregator"}
  - {name: Aggregation, short: Ag, bits: 1, value: 1, about: "Link is aggregatable (not Individual)"}
  - {name: LACP Timeout, short: T, bits: 1, value: 1, about: "1 = Short/fast (1 s / 3 s), 0 = Long/slow (30 s / 90 s)"}
  - {name: LACP Activity, short: Ac, bits: 1, value: 1, about: "1 = Active (sends LACPDUs), 0 = Passive (replies only)"}
  - {name: Reserved, bits: 24, value: 0, about: "Reserved; set to zero"}
```

```play
zoom: next
say: >-
  This table follows one worked example, from sw1 to sw2. The System Priority breaks the tie for which switch
  decides which ports are active, and lower wins. It's 32768 by default on Cisco switches, and 65535 on a Linux bond. The
  System MAC is the switch's base MAC address, and together with the priority it forms the System ID. The
  Operational Key identifies the LAG, and it must match across all members of the same LAG: here, key 1
  for lag1. The Port Priority and Port Number identify the physical port, and the default priority varies:
  32768 in Cisco's example output, and 255 on a Linux bond. And the State holds the eight flags. On this healthy member
  it reads hex three F: Active, Short, Aggregation, Sync, Collecting and Distributing.
mark: [(none), ["System Priority", "Tie-breaker for which switch decides which ports are active when members exceed the limit (lower wins; 32768 is Cisco's default, 65535 on a Linux bond)", "32768 (0x8000)"], ~, ["System MAC", "6 bytes", "Base MAC address of the switch; together with System Priority it forms the System ID", "1a:d2:02:ff:00:00"], ["Operational Key", "Identifies which LAG this port belongs to (must match across all members of the same LAG)", "1 (for lag1)"], ["Port Priority & Port Number", "4 bytes", "Identifies this physical port on the switch (the default priority varies: 32768 in Cisco's example output, 255 on a Linux bond)", "1 (ethernet-1/1)"], [State, "1 byte", "8 bit flags showing LACP mode, timer and readiness", "0x3f (Active, Short, Agg, Sync, Coll, Dist)"], "0x3f (Active, Short, Agg, Sync, Coll, Dist)"]
```

| Field | Size | Purpose | Worked example (`sw1` → `sw2`) |
|---|---|---|---|
| **System Priority** | 2 bytes | Tie-breaker for which switch decides which ports are active when members exceed the limit (lower wins; `32768` is Cisco's default, `65535` on a Linux bond) | `32768` (`0x8000`) |
| **System MAC** | 6 bytes | Base MAC address of the switch; together with System Priority it forms the **System ID** | `1a:d2:02:ff:00:00` |
| **Operational Key** | 2 bytes | Identifies which LAG this port belongs to (must match across all members of the same LAG) | `1` (for `lag1`) |
| **Port Priority & Port Number** | 4 bytes | Identifies this physical port on the switch (the default priority varies: `32768` in Cisco's example output, `255` on a Linux bond) | `1` (`ethernet-1/1`) |
| **State** | 1 byte | 8 bit flags showing LACP mode, timer and readiness | `0x3f` (Active, Short, Agg, Sync, Coll, Dist) |

Two cables can join the **same** active LAG only if both cables see the **same Partner System
ID** and the **same Partner Operational Key**. Both must also run at the same speed and duplex.
Suppose cable 2 was accidentally plugged into `sw3` instead of `sw2`. Then `sw1` sees a different
Partner System ID on cable 2 and refuses to aggregate it with cable 1.

Here is that miscabling, played out with the Partner System ID each cable reports.

```play
show: next
say: >-
  Two cables can join the same active LAG only if both see the same Partner System ID, and the same
  Partner Operational Key. Both must also run at the same speed and duplex. Suppose cable 2 was plugged into
  sw3 by mistake, instead of sw2. Both cables come up, and sw1 sends an LACPDU on each, describing itself as
  the Actor, with key 1. Each far switch answers with its own Actor details, and sw1 records them as the
  Partner on each cable. Cable 2's partner is a different switch, sw3, with key 7. So sw1 refuses to bundle it
  with cable 1. It stays out on its own, and carries no lag1 traffic. Cable 1 reaches Synchronization,
  Collecting and Distributing, state hex three F, and carries all of lag1's traffic. No frame was ever sent
  into sw3 by mistake.
card: [0, ~, ~, 1, 2, ~, 3, ~, 4, ~]
mark: [(none), ~, ["cable 2", sw3], "system 8000.…:01", ["8000.…:02", "8000.…:03"], ["8000.…:03", "7"], "not bundled", ["not bundled", "individual, not in lag1"], ["lag1 · 0x3f", "collecting + distributing"], ~]
```

```show
title: LACP keeps a miscabled member out of the LAG
text: sw1 has two cables in lag1, key 1. Cable 1 goes to sw2; cable 2 was plugged into sw3 by mistake.
simplifies: Slowed down; LACPDUs repeat every second in fast mode and only the first exchange is drawn. System IDs are shortened.
stage:
  nodes:
    sw1: {at: [80, 135], kind: switch, label: "system 8000.…:01"}
    sw2: {at: [400, 40], kind: switch, label: "system 8000.…:02"}
    sw3: {at: [400, 230], kind: switch, label: "system 8000.…:03"}
  links: [{sw1-sw2: cable 1}, {sw1-sw3: cable 2}]
tables:
  "sw1: lag1 members":
    columns: [cable, partner system ID, partner key, state]
    rows:
      - [cable 1, "-", "-", detached]
      - [cable 2, "-", "-", detached]
simulate:
  - caption: Both cables come up, and sw1 sends an LACPDU on each, describing itself as Actor, system 8000.…:01, key 1.
    send:
      - {from: sw1, to: sw2, label: "LACPDU actor …:01 key 1", color: "#1c7ed6"}
      - {from: sw1, to: sw3, label: "LACPDU actor …:01 key 1", color: "#1c7ed6"}
  - caption: Each far switch answers with its own Actor details. sw1 records them as the Partner on each cable.
    send:
      - {from: sw2, to: sw1, label: "actor …:02 key 1", color: "#1c7ed6"}
      - {from: sw3, to: sw1, label: "actor …:03 key 7", color: "#1c7ed6"}
    tables: {"sw1: lag1 members": {set: [[cable 1, "8000.…:02", "1", attached], [cable 2, "8000.…:03", "7", attached]]}}
  - caption: Members of one LAG must see the same Partner System ID and key. Cable 2's partner is a different switch, so sw1 refuses to bundle it with cable 1; it stays out on its own and carries no lag1 traffic.
    ports: {sw1:sw3: {text: not bundled, tone: bad}}
    tables: {"sw1: lag1 members": {set: [[cable 2, "8000.…:03", "7", "individual, not in lag1"]]}}
  - caption: Cable 1 reaches Synchronization, Collecting and Distributing, state 0x3f, and carries all of lag1's traffic. No frame was ever sent into sw3 by mistake.
    ports: {sw1:sw2: {text: "lag1 · 0x3f", tone: ok}}
    tables: {"sw1: lag1 members": {set: [[cable 1, "8000.…:02", "1", "collecting + distributing"]]}}
```

```quiz
question: "sw1's two cables in lag1 report Partner System IDs 8000.…:02 and 8000.…:03. What does LACP do?"
choices:
  - text: "Keeps them apart: only cables with the same Partner System ID and key can share one LAG"
    correct: true
    why: "Different partner IDs mean the cables lead to different switches. Bundling them could send traffic into a loop or the wrong switch, so LACP refuses."
  - text: "Bundles them anyway, because both are configured in lag1"
    why: "Configuration says what you intended; LACP checks what is really on the other end. A different partner keeps the cable out."
  - text: "Shuts down both cables until the problem is fixed"
    why: "The correctly cabled member keeps working. Only the mismatched one is left out of the LAG."
```

### Active vs Passive and Fast vs Slow timers

Two bits in the 1-byte **State** field control how and when LACPDUs are sent:

- **LACP Activity (bit 0):** **Active** sends LACPDUs unconditionally; **Passive** stays silent
  until it hears an LACPDU from the far end, then replies. At least one end must be Active —
  Passive + Passive never forms a LAG. Active on both ends lets either side start the exchange.
- **LACP Timeout (bit 1):** **Short (fast)** requests the partner to send an LACPDU every **1
  second** and times out after **3 seconds** (3 missed frames). **Long (slow)** sends every **30
  seconds** and times out after **90 seconds**.

Notice that each side's timeout flag tells its
*partner* how fast to send.

The table sums up the two settings, and the card after it runs a fast, active member through a silent failure.

```play
zoom: next
say: >-
  Two bits in the State byte decide how and when LACPDUs are sent. The first is LACP Activity. An Active port
  sends LACPDUs no matter what. A Passive port stays silent until it hears one from the far end, then replies.
  The second is the LACP Timeout. Short, or fast, asks the partner to send an LACPDU every second, and times
  out after 3 seconds: 3 missed frames. Long, or slow, sends every 30 seconds, and times out after 90. Notice
  that each side's timeout flag tells its partner how fast to send.
mark: [(none), "LACP Activity", ["Active", "sends LACPDUs unconditionally"], ["Passive", "stays silent until it hears an LACPDU, then replies"], "LACP Timeout", ["Short (fast)", "partner sends every 1 second; times out after 3 seconds"], ["Long (slow)", "every 30 seconds; times out after 90 seconds"], ["partner sends every 1 second; times out after 3 seconds", "every 30 seconds; times out after 90 seconds"]]
```

| State bit | Setting | What it does |
|---|---|---|
| LACP Activity | Active | sends LACPDUs unconditionally |
| LACP Activity | Passive | stays silent until it hears an LACPDU, then replies |
| LACP Timeout | Short (fast) | partner sends every 1 second; times out after 3 seconds |
| LACP Timeout | Long (slow) | every 30 seconds; times out after 90 seconds |

```play
show: next
think: 4
wait: 1
say: >-
  Here sw1 is Active with a short timeout, and sw2 is Passive. sw1 is Active, so it sends an LACPDU as soon as
  the link is up, and its Timeout bit asks sw2 to send one every second. sw2 was silent until now, but it
  answers what it hears. If both ends were Passive, what would happen?
card: [0, 1, 2, ~]
mark: [["active · fast", passive], "active · fast", passive, ~]
```
```show
title: Active meets passive, then a silent failure in fast mode
text: sw1 is LACP Active with a short timeout; sw2 is Passive.
simplifies: One member cable, slowed down. A silent failure here means the cable stays up but LACPDUs stop arriving.
stage:
  nodes:
    sw1: {at: [80, 135], kind: switch, label: active · fast}
    sw2: {at: [420, 135], kind: switch, label: passive}
  links: [{sw1-sw2: cable 1}]
tables:
  "sw1: cable 1 state bits":
    columns: [moment, state byte, meaning]
    rows: [[link up, "0x03", "active, short timeout"]]
simulate:
  - caption: sw1 is Active, so it sends an LACPDU as soon as the link is up. Its Timeout bit says short, which asks sw2 to send one every second.
    send: [{from: sw1, to: sw2, label: "LACPDU · active · fast", color: "#1c7ed6"}]
  - caption: sw2 is Passive, so it was silent until now, but it answers what it hears. If both ends were Passive, nobody would speak first and the LAG would never form.
    send: [{from: sw2, to: sw1, label: "LACPDU · passive", color: "#1c7ed6"}]
  - caption: The Partner details match, so the port goes in sync and starts collecting and distributing. The state byte reaches 0x3f.
    tables: {"sw1: cable 1 state bits": {set: [[in use, "0x3f", "aggregating, in sync, collecting, distributing"]]}}
    ports: {sw1:sw2: {text: "0x3f", tone: ok}}
  - caption: Something in the path fails in one direction; the cable's carrier stays up, but sw2's LACPDUs stop arriving. After 3 missed LACPDUs, 3 seconds in fast mode, sw1 marks the partner expired and stops using the cable. In slow mode it would take 90 seconds.
    send: [{from: sw2, to: sw1, label: LACPDU, color: "#c92a2a", drop: "lost"}]
    ports: {sw1:sw2: {text: "expired · 0x80…", tone: bad}}
    tables: {"sw1: cable 1 state bits": {set: [[after 3 s, "Expired set", "partner timed out; not distributing"]]}}
```

```play
show: "Active meets passive, then a silent failure in fast mode"
say: >-
  Nobody would speak first, and the LAG would never form. So at least one end must be Active, and best
  practice is Active on both. Back to sw1 and sw2: the Partner details match, so the port goes in sync, and
  starts collecting and distributing. The state byte reaches hex three F. Then something in the path fails in
  one direction. The cable's carrier stays up, but sw2's LACPDUs stop arriving. After 3 missed LACPDUs, 3
  seconds in fast mode, sw1 marks the partner expired, and stops using the cable. In slow mode it would take
  90 seconds.
card: [{still: 2}, ~, 3, ~, 4, ~, ~, ~]
mark: [(none), ~, "0x3f", ~, "expired · 0x80…", ~, "expired · 0x80…", ~]
```

```quiz
question: "Both ends of a LAG are set to LACP Passive. What happens?"
choices:
  - text: "The LAG never comes up: Passive only answers LACPDUs, so nobody sends the first one"
    correct: true
    why: "At least one end has to be Active. Best practice is Active on both, so either side can start the exchange."
  - text: "It comes up in slow mode instead of fast mode"
    why: "Passive and Active is about who speaks first; fast and slow is about how often. Two Passive ends never speak at all."
  - text: "It falls back to a static LAG"
    why: "LACP doesn't fall back to static bundling; that would bring back the danger LACP exists to prevent."
```

The remaining state bits track the port's lifecycle from idle to forwarding:

```mermaid
stateDiagram-v2
  direction LR
  [*] --> Detached: link up, send Actor LACPDU
  Detached --> Attached: Partner System ID & Key match
  Attached --> InSync: Aggregation & Synchronization set
  InSync --> Collecting: ready to receive frames
  Collecting --> CollectingDistributing: partner also InSync (Distributing set)
  CollectingDistributing --> Detached: link down or 3× LACP timeout
```

```play
zoom: next
say: >-
  The remaining state bits track the port's life, from idle to forwarding. When the link comes up, the port
  is Detached, and sends its Actor LACPDU. Once the Partner System ID and key match, it's Attached. With
  Aggregation and Synchronization set, it's in sync. Next it's ready to receive frames: Collecting. When the
  partner is in sync too, it sets Distributing, and the port is collecting and distributing. A link down, or
  3 LACP timeouts, sends it back to Detached.
mark: [(none), [Detached, "link up, send Actor LACPDU"], [Attached, "Partner System ID & Key match"], [InSync, "Aggregation & Synchronization set"], [Collecting, "ready to receive frames"], [CollectingDistributing, "partner also InSync (Distributing set)"], ["back to Detached", "link down or 3× LACP timeout"]]
```

| State | Reached when |
|---|---|
| Detached | link up, send Actor LACPDU |
| Attached | Partner System ID & Key match |
| InSync | Aggregation & Synchronization set |
| Collecting | ready to receive frames |
| CollectingDistributing | partner also InSync (Distributing set) |
| back to Detached | link down or 3× LACP timeout |

When a port is healthy and passing traffic in fast active mode, six bits are set: Activity
(`0x01`), Short Timeout (`0x02`), Aggregation (`0x04`), Synchronization (`0x08`), Collecting
(`0x10`) and Distributing (`0x20`) — hex **`0x3f`**.

If you ever see `Defaulted` (`0x40`) or
`Expired` (`0x80`), the switch has not heard valid LACPDUs from the partner.

```play
zoom: next
say: >-
  When a port is healthy and passing traffic in fast active mode, six bits are set: Activity, Short Timeout,
  Aggregation, Synchronization, Collecting and Distributing. Added up, that's hex three F. If you ever see
  Defaulted or Expired, the switch has not heard valid LACPDUs from its partner.
mark: [[Activity, Short Timeout, Aggregation, Synchronization, Collecting, Distributing, "0x01", "0x02", "0x04", "0x08", "0x10", "0x20", set], ["All six set", "0x3f"], [Defaulted, Expired, "0x40", "0x80", "not set (if seen: no valid LACPDUs from the partner)"]]
```

| State bit | Value | On a healthy fast, active member |
|---|---|---|
| Activity | `0x01` | set |
| Short Timeout | `0x02` | set |
| Aggregation | `0x04` | set |
| Synchronization | `0x08` | set |
| Collecting | `0x10` | set |
| Distributing | `0x20` | set |
| Defaulted | `0x40` | not set (if seen: no valid LACPDUs from the partner) |
| Expired | `0x80` | not set (if seen: no valid LACPDUs from the partner) |
| All six set | **`0x3f`** | |

<details class="deeper"><summary>Going deeper: which ports become active, and LAGs to two switches</summary>

**Selecting members.** A LAG may have more candidate cables than the platform will use at once.
The limit depends on the platform, and on some platforms extra members can wait in reserve. The two
ends must agree which members carry traffic, or one side would send on a cable the other ignores.
LACP settles it without a vote. The switch with the better **System ID** (lower System Priority,
then lower MAC) decides, ranking its ports by Port Priority then Port Number. The other side
follows.

**Aggregators.** Inside a switch, each port is attached to an **aggregator**, the logical interface
that collects the members. Ports whose Actor Key, Partner System ID and Partner Key all match end up
on the same aggregator. A port may match nothing: a wrong partner, or a far end that isn't in LACP
mode. The Linux bond then keeps it in an aggregator of its own and picks one aggregator to use (its
`ad_select` setting; the default is the one with the largest bandwidth).

So
a miscabled member is silently left out instead of joining.

**One LAG, two switches.** Servers often need a LAG whose two cables go to *two different*
switches, so a whole switch can fail. LACP only accepts members with the same Partner System ID,
so the two switches must pretend to be one. They send the **same System ID** and coordinate
over a link between them. Cisco's vPC, for one, has LACP use the system MAC of the vPC domain
([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/datacenter/sw/5_x/nx-os/interfaces/configuration/guide/if_cli/if_vPC.html)).

Vendors call this Multi-Chassis LAG (MLAG), virtual port-channel (vPC) or
Ethernet Virtual Private Network (EVPN) multihoming with an Ethernet Segment ([RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html)). To the server it is an
ordinary LAG.

The hard part is keeping MAC tables and failure handling consistent across two boxes,
and that is the vendors' job.

</details>

### What goes wrong with LACP

```play
zoom: next
say: >-
  Two things can go wrong with LACP. In the first, one cable isn't added to the LAG on the far end. On
  Linux bonding, that member stays in its own separate Aggregator ID, with an all-zero Partner MAC. The LAG
  silently runs on half its capacity, and users don't notice until the other cable fails. The second is the
  Passive-Passive deadlock: both ends wait for the other to speak first, and neither sends an LACPDU. So the
  LAG never comes up.
mark: [(none), "one cable not added to the LAG on the far end", "its own separate Aggregator ID", "the LAG runs on half its capacity", ["Passive + Passive", "neither sends an LACPDU"], "the LAG never comes up"]
```

- **Mismatched partner or missing member config:** one cable isn't added to the LAG on the far
  end. On Linux bonding, that member stays in its own separate **Aggregator ID** with Partner MAC
  `00:00:00:00:00:00`. The LAG silently runs on half its capacity, and users don't notice until
  the other cable fails.
- **Passive-Passive deadlock:** both ends wait for the other to speak first; neither sends an
  LACPDU, and the LAG never comes up.

```mermaid
flowchart LR
  M["one cable not added to the LAG on the far end"] --> A["its own separate Aggregator ID"]
  A --> H["the LAG runs on half its capacity"]
  P["Passive + Passive"] --> N["neither sends an LACPDU"]
  N --> D["the LAG never comes up"]
```

## Per-flow hashing: how a LAG shares traffic

Once both cables are **Collecting** and **Distributing**, how does the switch decide which cable
carries each frame?

The obvious idea is to alternate frames round-robin: frame 1 on cable A, frame 2 on cable B. That
risks reordering: different queue depths on the two cables can let frame 2 arrive before frame 1.
The 802.3 trunking tutorial listed not reordering packets as a goal ([Congdon](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/pctrunk.pdf)), and
Transmission Control Protocol (TCP) treats out-of-order segments as a sign of possible loss
([RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2)).

```play
zoom: next
say: >-
  Once both cables are collecting and distributing, how does the switch decide which cable carries each
  frame? The obvious idea is to take turns, round-robin: frame 1 on cable A, frame 2 on cable B. That breaks
  real networks. Slightly different queue depths or cable lengths make frame 2 arrive before frame 1. TCP
  takes out-of-order packets as packet loss, triggers fast retransmit, and slashes its throughput.
mark: [(none), ["frame 1 on cable A", "frame 2 on cable B"], ~, "frame 2 arrives before frame 1", "TCP takes it as packet loss and slows down"]
```

```mermaid
sequenceDiagram
  participant S as sending switch
  participant R as receiving switch
  S->>R: frame 1 on cable A
  S->>R: frame 2 on cable B
  Note over R: frame 2 arrives before frame 1
  Note over R: TCP takes it as packet loss and slows down
```

Instead, a LAG uses **per-conversation (per-flow) distribution**. For every outgoing
frame, the switch feeds selected header fields that never change within a flow into a **hash
function**. It takes the result modulo the number of active members, and sends the frame out that
member:

```play
zoom: next
say: >-
  Instead, 802.1AX requires per-conversation, or per-flow, distribution. For every outgoing frame, the switch
  feeds header fields that never change within a flow into a hash function. It takes the result modulo the
  number of active members, here 2, and sends the frame out of that member. Every packet in the same flow
  carries the same addresses and port numbers, so every packet in that flow hashes to the same cable, and
  arrives in order.
mark: [(none), ["Outgoing frame", "Hash selected fields (MACs, IPs, ports)"], ["hash mod 2", "Member 1 (eth1)", "Member 2 (eth2)"], ~]
```

```mermaid
flowchart LR
  F["Outgoing frame"] --> H["Hash selected fields (MACs, IPs, ports)"]
  H --> M{"hash mod 2"}
  M -- "0" --> C1["Member 1 (eth1)"]
  M -- "1" --> C2["Member 2 (eth2)"]
```

Because every packet in the same flow carries the exact same addresses and port numbers, every
packet in that flow hashes to the **same cable** and arrives in order.

```play
zoom: next
say: >-
  Which fields go into the hash is the hash policy, and there are three common ones. Layer 2 hashes only the
  source and destination MAC addresses. It spreads well with many hosts across a pure Layer 2 switch. But two
  routers, or two servers, talking to each other have only one pair of MACs, so it all lumps onto one cable.
  Layer 2 plus 3 adds the source and destination IP addresses. That spreads routed traffic between many IP
  subnets, but not one pair of hosts running many parallel connections. Layer 3 plus 4 hashes the IP
  addresses and the TCP or UDP ports. Now even two hosts spread their connections, but one single massive
  flow, like one TCP backup stream, still stays on one cable.
mark: [(none), ["Layer 2 (layer2)", "Source & destination MAC"], "Many hosts talking across a pure Layer 2 switch", "Two routers or two servers talking to each other (only one pair of MACs)", ["Layer 2+3 (layer2+3)", "MACs + source & destination Internet Protocol (IP)"], ["Routed traffic between many IP subnets", "One pair of hosts running many parallel connections"], ["Layer 3+4 (layer3+4)", "Source & destination IP + TCP or User Datagram Protocol (UDP) source & destination ports"], ["Multiple connections between even two hosts (e.g. 8 UDP flows with different source ports)", "One single massive flow (one TCP backup stream)"]]
```

| Hash policy | Fields hashed | When it spreads well | When it lumps onto one cable |
|---|---|---|---|
| **Layer 2** (`layer2`) | Source & destination MAC | Many hosts talking across a pure Layer 2 switch | Two routers or two servers talking to each other (only one pair of MACs) |
| **Layer 2+3** (`layer2+3`) | MACs + source & destination Internet Protocol (IP) | Routed traffic between many IP subnets | One pair of hosts running many parallel connections |
| **Layer 3+4** (`layer3+4`) | Source & destination IP + TCP or User Datagram Protocol (UDP) source & destination ports | Multiple connections between even two hosts (e.g. 8 UDP flows with different source ports) | One single massive flow (one TCP backup stream) |

Two important consequences follow from hashing:

1. **Each direction hashes independently.** `sw2` chooses which cable carries `sw2 -> sw1` traffic
   using `sw2`'s hash policy; `sw1` chooses for `sw1 -> sw2` using `sw1`'s policy. They do not need
   to match.
2. **The single-flow ceiling.** A single TCP or UDP flow between one pair of ports can *never*
   exceed the speed of one member cable. Two 10 Gbit/s cables give 20 Gbit/s aggregate across many
   flows, and 10 Gbit/s for any single flow.

<details class="deeper"><summary>Going deeper: hash details that surprise people in production</summary>

**Linux's hash.** A Linux bond in 802.3ad mode defaults to `layer2`. It combines the source and
destination MAC addresses (and the EtherType) with an exclusive OR, and takes the result modulo the
number of active members. `layer3+4` folds in the IP addresses and the TCP or UDP ports.

IP
fragments carry no port numbers after the first, so for them it falls back to the addresses only.

The policy chooses only
the *outgoing* member; the partner chooses for the other direction.

**Rehashing on failure.** With plain modulo hashing, losing one member of four changes the result
for most flows, not just the ones on the dead cable. Flows on healthy members briefly move and may
reorder. Some switches offer **resilient hashing**, which moves only the flows that were on the
failed member and leaves the rest where they were.

**Polarization.** Suppose every switch in a path uses the same hash on the same fields. A flow that
hashed to "member 0" at the first switch then hashes to "member 0" at every switch after it, and the
other members stay idle. Cisco documents this for equal-cost routes as "Cisco Express Forwarding
(CEF) polarization". It mixes a per-router seed into the hash to avoid it.

**What a LAG can't fix.** Two big flows can land on the same member by chance while another member
sits idle; hashing balances *on average*, over many flows. Monitoring each member's utilization,
not just the LAG's, is how you spot it.

</details>

Step through the three hash policies with the same traffic, and see where each one puts it.

```play
show: next
think: 4
wait: 1
say: >-
  Here is a real run from the course's hashing lab. pc2 sends the same nine UDP flows to pc1 three times, once
  under each of sw2's hash policies, and tcpdump on each member shows which cable each flow left on. Under
  layer 2, which only hashes the MAC addresses, how many cables will the nine flows use?
card: [0, ~, ~]
```

```show
title: The same flows under three hash policies
text: "pc2 sends the same nine UDP flows to pc1 three times, once under each of sw2's hash policies. tcpdump on each member shows which cable each flow left on."
simplifies: "From a run of the course's switching-lacp-lldp-hashing lab (Linux 6.8 bond on sw2). One packet per small flow, 20 for the big one."
scene: {type: table, from: "switching-lacp-lldp-hashing: tcpdump -Q out on sw2's eth1 and eth2, kernel 6.8"}
tables:
  "sw2: member each flow left on":
    columns: [flow (source port), layer2, layer2+3, layer3+4]
    rows: []
simulate:
  - caption: "layer2 hashes only the two MAC addresses. All nine flows go from pc2's MAC to pc1's, so all nine left on the same cable, eth2. eth1 carried none of them."
    tables: {"sw2: member each flow left on": {set: [[":6001", eth2, "", ""], [":6002", eth2, "", ""], [":6003", eth2, "", ""], [":6004", eth2, "", ""], [":6005 to :6008", eth2, "", ""], [":7000 (20 packets)", eth2, "", ""]]}}
    mark: {"sw2: member each flow left on": {":7000 (20 packets)": {layer2: info}}}
  - caption: "layer2+3 adds the IP addresses. They are the same for every flow too (192.168.1.12 to .11), so again one cable for all nine. This time the sum happened to pick eth1."
    tables: {"sw2: member each flow left on": {set: [[":6001", eth2, eth1, ""], [":6002", eth2, eth1, ""], [":6003", eth2, eth1, ""], [":6004", eth2, eth1, ""], [":6005 to :6008", eth2, eth1, ""], [":7000 (20 packets)", eth2, eth1, ""]]}}
  - caption: "layer3+4 hashes the ports too, and the source ports differ. The eight small flows split four and four: 6002, 6003, 6006 and 6007 on eth1, the rest on eth2."
    tables: {"sw2: member each flow left on": {set: [[":6001", eth2, eth1, eth2], [":6002", eth2, eth1, eth1], [":6003", eth2, eth1, eth1], [":6004", eth2, eth1, eth2], [":6005 to :6008", eth2, eth1, "eth2, eth1, eth1, eth2"]]}}
    mark: {"sw2: member each flow left on": {":6002": {layer3+4: ok}, ":6003": {layer3+4: ok}}}
  - caption: "The big flow, all 20 packets from port 7000, stayed on one cable under every policy: same addresses, same ports, same hash. One flow never goes faster than one member."
    tables: {"sw2: member each flow left on": {set: [[":7000 (20 packets)", eth2, eth1, eth2]]}}
    mark: {"sw2: member each flow left on": {":7000 (20 packets)": {layer3+4: warn}}}
  - caption: "Each switch picks only for what it sends. sw1's replies to pc2 are hashed by sw1 with its own policy, so the two directions of one flow may use different cables, and that's fine."
```

```play
show: "The same flows under three hash policies"
say: >-
  Just one. All nine flows go from pc2's MAC to pc1's, so all nine left on the same cable, eth2, and eth1
  carried none of them. Layer 2 plus 3 adds the IP addresses. They're the same for every flow too, so again it's
  one cable for all nine, and this time the hash happened to pick eth1. Layer 3 plus 4 hashes the ports too, and
  the source ports differ. The eight small flows split four and four: 6002, 6003, 6006 and 6007 on eth1, and
  the rest on eth2. The big flow, all 20 packets from port 7000, stayed on one cable under every policy:
  same addresses, same ports, same hash. That's the single-flow ceiling: one flow can never go faster than
  one member cable. Two 10 gigabit cables give 20 gigabits across many flows, and 10 gigabits for any single
  flow. And each direction hashes on its own. sw1's replies to pc2 are hashed by sw1, with its own policy, so
  the two directions of one flow may use different cables, and that's fine. The two switches' policies don't
  need to match.
card: [1, ~, 2, ~, 3, ~, 4, ~, ~, 5, ~, ~]
mark: [(none), eth2, (none), eth1, (none), [":6002", ":6003", "eth2, eth1, eth1, eth2"], ":7000 (20 packets)", ~, ~, (none), ~, ~]
```

### The hash by hand

The card shows where each flow left. The arithmetic behind it is short enough to do by hand. This is
an illustration for one Linux switch: the formulas are the ones in the
[Linux bonding documentation](https://docs.kernel.org/networking/bonding.html), and the hosts are the
two in the card.

| Field | pc2, the sender | pc1, the receiver |
|---|---|---|
| MAC address | 02:00:00:00:00:12 | 02:00:00:00:00:11 |
| IP address | 192.168.1.12, in hex c0a8010c | 192.168.1.11, in hex c0a8010b |
| UDP port | 6001 or 6002, in hex 1771 or 1772 | 5000, in hex 1388 |

The formulas combine fields with **exclusive OR (XOR)**, which compares two numbers bit by bit and
writes 1 where the bits differ and 0 where they match. So 1 XOR 2 is 3 (binary 01 and 10 give 11),
and a number XOR itself is 0. The last step is always the remainder after dividing by the number of
active members. With two members, an even hash gives 0, the first member (eth1 here), and an odd hash
gives 1, the second (eth2).

**Layer 2.** The formula is the last byte of the source MAC, XOR the last byte of the destination MAC,
XOR the EtherType, which is hex 0800 for IPv4:

| Step | Arithmetic (hex) | Result |
|---|---|---|
| XOR the two MAC bytes | 12 XOR 11 | 03 |
| XOR the EtherType | 0003 XOR 0800 | 0803, which is 2,051 in decimal |
| Remainder with 2 members | 2,051 mod 2 | 1, so eth2 |

No port appears in the formula, so all nine flows get the same answer: eth2.

**Layer 3+4.** Start with the source port and the destination port side by side, as they sit in the
header: a 32-bit number, eight hex digits. XOR in the source and destination IP addresses. Then fold the high digits
down onto the low ones twice, and drop the last bit:

| Step (hex) | Source port 6001 | Source port 6002 |
|---|---|---|
| Source and destination port together | 17711388 | 17721388 |
| XOR both IP addresses (c0a8010c XOR c0a8010b = 00000007) | 1771138f | 1772138f |
| XOR the number shifted right by 16 bits (00001771 or 00001772) | 177104fe | 177204fd |
| XOR the number shifted right by 8 bits (00177104 or 00177204) | 176675fa | 176576f9 |
| Shift right by 1 bit | 0bb33afd | 0bb2bb7c |
| Remainder with 2 members | odd, 1: eth2 | even, 0: eth1 |

One more on the source port changed the member, and both answers match the card. Source port 6003 ends
at 0bb23bfc, which is even, so it takes eth1 as well: different flows can still share a member.

**Layer 2+3** starts from the Layer 2 value and folds in the IP addresses: 0803 XOR 00000007 is 0804.
Shifted right by 16 bits that is 0, so the first fold changes nothing. Shifted right by 8 bits it is
08, and 0804 XOR 0008 is 080c. That is even, so the flows take eth1, as the card shows.

The hashing lab works one of these flows the way a little-endian kernel stores it, with the bytes in reverse
order, so its middle steps look different. The member is the same. After the two folds the last
byte is the XOR of all four original bytes, and their order doesn't change that.

```quiz
question: "Why does a LAG hash each flow onto one member instead of sending frames round-robin across both?"
choices:
  - text: "Round-robin could deliver a flow's packets out of order, which TCP treats as loss and slows down for"
    correct: true
    why: "Two cables never have exactly the same delay. Keeping each flow on one member keeps its packets in order."
  - text: "Round-robin needs both switches to use the same hash policy"
    why: "Round-robin uses no hash at all. The problem it causes is reordering, not a policy mismatch."
  - text: "Hashing gives every flow exactly half the LAG's bandwidth"
    why: "Hashing does the opposite: each flow gets at most one member. It's many flows together that use the whole LAG."
```

```quiz
question: "Two routers exchange all their traffic across a LAG using the layer2 hash policy. Why does it all end up on one cable?"
choices:
  - text: "There is only one pair of MACs (the two routers'), so every frame hashes the same way"
    correct: true
    why: "layer2 hashes only MAC addresses. Between two routers every frame carries the same two MACs, whatever hosts are behind them. layer3+4 would spread them."
  - text: "Routers can only use one LAG member"
    why: "Routers can use every member. The hash policy decides, and layer2 gives it nothing to tell flows apart."
  - text: "LACP puts router traffic on the first member"
    why: "LACP decides which cables are in the LAG; the hash decides which member each frame uses."
```

## Link Layer Discovery Protocol (LLDP, IEEE 802.1AB)

A LAG works even if two cables are crossed (`sw1 e1-1` plugged into `sw2 eth2`, and `sw1 e1-2`
plugged into `sw2 eth1`). Everything passes traffic until maintenance night, when someone pulls
the wrong cable because the spreadsheet didn't match the rack.

```play
zoom: next
say: >-
  A LAG keeps working even if its two cables are crossed: sw1's e1-1 plugged into sw2's eth2, and sw1's e1-2
  into sw2's eth1. Everything passes traffic until maintenance night, when someone pulls the wrong cable,
  because the spreadsheet didn't match the rack. The Link Layer Discovery Protocol, LLDP, lets every directly
  connected device introduce itself, again and again, so you can see which cable really plugs into which
  port.
mark: [["e1-1", "eth2", "e1-2", "eth1"], ~, (none)]
```

```mermaid
flowchart LR
  subgraph sw1
    A["e1-1"]
    B["e1-2"]
  end
  subgraph sw2
    C["eth1"]
    D["eth2"]
  end
  A --- D
  B --- C
```

**LLDP** (IEEE 802.1AB) lets every directly connected device introduce itself periodically.
Every **30 seconds** (`msgTxInterval`), each LLDP-enabled port transmits one **Link Layer Discovery
Protocol Data Unit (LLDPDU)**. It goes to the reserved **Nearest Bridge** multicast MAC address
**`01:80:c2:00:00:0e`**, with EtherType **`0x88cc`**. Bridges do not forward frames sent to
`01:80:c2:00:00:0e` by default (the Linux bridge keeps them local unless told otherwise; kernel file br_input.c), so an LLDP frame normally travels only **one physical hop**.

**Why a standard was needed.** Discovery protocols came before LLDP, and they were vendor-specific, Cisco Discovery
Protocol (CDP) among them. That led to interoperability problems between vendors' equipment, so a single
standardized discovery protocol became necessary
([Cisco, "LLDP-MED and Cisco Discovery Protocol"](https://www.cisco.com/en/US/technologies/tk652/tk701/technologies_white_paper0900aecd804cd46d.html)).

```play
zoom: next
say: >-
  Every 30 seconds, each port with LLDP turned on sends one LLDP Data Unit, an LLDPDU, to a reserved
  multicast address called Nearest Bridge. Switches don't forward frames sent to that address by default,
  so an LLDP frame normally travels only one physical hop. An LLDPDU is a chain of Type-Length-Value blocks, or TLVs.
  It starts with two mandatory ones: the Chassis ID, which names the device, for example by its base MAC address,
  and the Port ID, which names the exact port at the far end. Then comes the Time to Live: how long the
  receiver keeps this neighbor's record. Optional TLVs follow, and an End of LLDPDU block closes the list.
mark: [(none), ~, ~, ["Chassis ID TLV", "Port ID TLV"], "TTL TLV", ["Optional TLVs", "End of LLDPDU"]]
```

### TLV frame layout

An LLDPDU is a chain of **Type-Length-Value (TLV)** blocks. Each TLV starts with a 2-byte header:
a 7-bit **Type** and a 9-bit **Length** (in bytes), followed by the **Value**:

```figure
type: stack
title: LLDPDU TLV sequence
note: "Order as lldpd sends it, src/daemon/protocols/lldp.c."
layers:
  - {name: Chassis ID TLV, note: "Type 1 · mandatory", highlight: true, about: "Uniquely identifies the neighbor device (for example by its base MAC)"}
  - {name: Port ID TLV, note: "Type 2 · mandatory", highlight: true, about: "Identifies the exact far-end port (e.g. eth2 or port MAC)"}
  - {name: TTL TLV, bytes: 4, note: "Type 3 · 120 s", about: "How long the receiver keeps this neighbor record"}
  - {name: Optional TLVs, note: "Types 4–8", about: "Port Description, System Name, System Description, Capabilities, Management Address"}
  - {name: End of LLDPDU, bytes: 2, note: "Type 0 · Len 0", about: "Marks the end of the LLDPDU"}
```

```play
zoom: next
say: >-
  Each TLV starts with a 2-byte header. A 7-bit Type says which TLV it is, a 9-bit Length gives the size of
  the value in bytes, and then the Value itself follows.
mark: [["TLV Type", "TLV Information String Length"], ["TLV Type", "TLV Information String Length", "TLV Information String"]]
```

```figure
type: header
width: 16
title: LLDP TLV format
note: "Layout as lldpd reads it, src/daemon/protocols/lldp.c."
fields:
  - {name: TLV Type, short: Type, bits: 7, highlight: true, about: "Identifies the TLV (0 = End, 1 = Chassis ID, 2 = Port ID, 3 = TTL, 4–8 = optional)"}
  - {name: TLV Information String Length, short: Length, bits: 9, about: "Length of the value field in bytes (0–511)"}
  - {name: TLV Information String, short: Value, bytes: var, about: "Payload bytes for this TLV (omitted when Length is 0)"}
```

Every valid LLDPDU must begin with three **mandatory TLVs** in order — Chassis ID, Port ID and Time
to Live (TTL) — and end with Type 0:

```play
zoom: next
say: >-
  Here are the TLV types. Every valid LLDPDU must begin with three mandatory TLVs, in order: Chassis ID, Port
  ID and Time to Live, and it ends with type 0. The Time to Live is 120 seconds by default, and 0 means forget
  me now. The optional ones add the far-end port's description, the neighbor's hostname, its operating system
  and version, whether it's a bridge, router, phone or access point, and the IP address used to manage it.
  That's also what goes wrong with LLDP. On untrusted desk ports, the device model, the exact software version
  and the management address hand an attacker free reconnaissance. So disable LLDP, or restrict the TLVs it
  sends, on user-facing ports. Some daemons also advertise a port's MAC address as its Port ID, instead of its
  interface name, which makes cabling audits harder until they're configured to send the name. And Cisco's
  older Cisco Discovery Protocol, CDP, does the same job, but only between Cisco devices; LLDP works across
  every vendor.
mark: [(none), ["Chassis ID", "Port ID", "Time to Live", "End of LLDPDU", "Yes"], ["Time to Live", "How long the receiver should keep this record before expiring it (120 s by default, which is 30 s × 4 in the IEEE LLDP MIB and in lldpd; 0 means \"forget me now\")"], ["Port Description", "System Name", "System Description", "System Capabilities", "Management Address", "Optional", "Human-configured description of the far-end port", "The neighbor's hostname (e.g. sw2)", "Operating system and version (e.g. SRLinux-v25.10.1 or Linux kernel version)", "Whether the neighbor is a bridge, router, phone, or access point", "IP address used to manage the neighbor"], (none), ["System Description", "Management Address"], ~, ["Port ID", "Identifies the exact far-end port (interface name like eth2, or port MAC)"], (none)]
```

| TLV Type | Name | Mandatory? | What it tells you |
|---|---|---|---|
| `1` | **Chassis ID** | Yes | Uniquely identifies the neighbor device (for example by its base MAC address) |
| `2` | **Port ID** | Yes | Identifies the exact far-end port (interface name like `eth2`, or port MAC) |
| `3` | **Time to Live** | Yes | How long the receiver should keep this record before expiring it (**120 s** by default, which is 30 s × 4 in the IEEE LLDP MIB and in `lldpd`; `0` means "forget me now") |
| `4` | **Port Description** | Optional | Human-configured description of the far-end port |
| `5` | **System Name** | Optional | The neighbor's hostname (e.g. `sw2`) |
| `6` | **System Description** | Optional | Operating system and version (e.g. `SRLinux-v25.10.1` or Linux kernel version) |
| `7` | **System Capabilities** | Optional | Whether the neighbor is a bridge, router, phone, or access point |
| `8` | **Management Address** | Optional | IP address used to manage the neighbor |
| `0` | **End of LLDPDU** | Yes | Length 0; marks the end of the TLV list |

<details class="deeper"><summary>Going deeper: organization-specific TLVs and LLDP-MED</summary>

Beyond types 0–8, type **127** is the **organizationally specific** TLV: a 3-byte Organizationally
Unique Identifier (OUI) and a subtype say who defined the contents. The IEEE 802.1 and 802.3
working groups use it to carry facts that catch real cabling and configuration errors, including
virtual local area network (VLAN) settings:

| Defined by | Subtype | Carries | Catches |
|---|---|---|---|
| IEEE 802.1 | 1 | Port VLAN ID (the native VLAN) | native VLAN mismatches |
| IEEE 802.1 | 3 | VLAN names | a trunk missing a VLAN |
| IEEE 802.3 | 3 | link aggregation status and aggregated port ID (the subtype lldpd sends) | a cable that should be in a LAG but isn't |
| IEEE 802.3 | 1 | speed and duplex, auto-negotiation | a duplex mismatch |
| IEEE 802.3 | 4 | maximum frame size | a jumbo frame mismatch |

**LLDP-MED** (Media Endpoint Discovery, developed by the Telecommunications Industry Association's TR-41.4 subcommittee)
adds TLVs for IP phones. The switch tells a phone which VLAN to tag its voice traffic with and what
priority to mark. That is how a phone plugged into any desk port lands in the voice VLAN without
configuration.

**Timing.** A new neighbor is answered quickly (a short "fast start" burst of four frames, one a
second), then every 30 s. When a port shuts down cleanly, LLDP sends a final frame with TTL 0, telling the
neighbor to forget it now rather than after 120 s.

</details>

### What goes wrong with LLDP

- **Information leak on access ports:** LLDP can advertise the system description (model and
  operating system version) and the management address. Leaving it enabled on untrusted desk ports
  tells an attacker what is on the other end. Disable LLDP (or restrict transmitted TLVs) on user-facing ports.
- **Port ID subtype:** the Port ID TLV can name a port by interface name or by other subtypes such
  as its MAC address ([lldpd constants](https://github.com/lldpd/lldpd/blob/master/src/lldp-const.h)). A MAC address makes cabling audits harder than an
  interface name such as `eth2`; configure the daemon to send `ifname`.
- **Cisco Discovery Protocol (CDP):** Cisco's older proprietary equivalent does the same job over
  multicast `01:00:0c:cc:cc:cc`; Cisco describes it as running on Cisco devices, licensed to some other
  vendors, while LLDP is an open standard ([Cisco](https://www.cisco.com/en/US/technologies/tk652/tk701/technologies_white_paper0900aecd804cd46d.html)).

Here is LLDP catching two crossed cables, and stopping at the first hop.

```play
show: next
say: >-
  Here is LLDP catching a crossed cable, and stopping at the first hop. The cable plan says sw1's e1-1 goes to
  sw2's eth1, but on the stage it really lands on sw2's eth2. sw2 sends an LLDPDU out of every port. Out of
  the port facing sw1, it says: Chassis ID, sw2's MAC; Port ID, eth2; TTL 120; System Name, sw2. sw1's
  neighbor table now says its e1-1 lands on sw2's eth2, not eth1 as the plan said. You catch the crossed
  cable before maintenance night, not during it. sw1 sends its own LLDPDU, which sw2 reads and keeps. But a
  bridge doesn't forward frames to the Nearest Bridge address by default, so sw3 never sees sw1's announcement. LLDP only
  ever describes direct neighbors. If sw2 goes quiet, sw1 keeps the entry for its TTL, 120 seconds, then
  removes it. A device shutting down cleanly can send TTL 0, to be forgotten at once.
card: [0, ~, 1, ~, 2, ~, 3, ~, ~, 4, ~]
mark: [(none), [sw1, sw2], ~, (none), ["eth2", "plan said eth1"], ~, (none), sw3, ~, (none), ~]
```

```show
title: LLDP reveals crossed cables and goes only one hop
text: Cable plan says sw1 e1-1 goes to sw2 eth1. On the stage, sw1 e1-1 really lands on sw2 eth2.
simplifies: One of the two cables is drawn; LLDPDUs repeat every 30 seconds and only one round is shown.
stage:
  nodes:
    sw1: {at: [60, 135], kind: switch}
    sw2: {at: [340, 135], kind: switch}
    sw3: {at: [620, 135], kind: switch}
  links:
    - {a: sw1, b: sw2, a_if: e1-1, b_if: eth2}
    - {a: sw2, b: sw3, a_if: eth3, b_if: eth1}
tables:
  "sw1: LLDP neighbors":
    columns: [local port, system name, remote port, TTL]
    rows: []
simulate:
  - caption: sw2 sends an LLDPDU out of every port to the Nearest Bridge address 01:80:c2:00:00:0e. Out of the port facing sw1 it says Chassis ID sw2's MAC, Port ID eth2, TTL 120, System Name sw2.
    send: [{from: sw2, to: sw1, label: "LLDP · sw2 · eth2", color: "#1c7ed6"}]
    tables: {"sw1: LLDP neighbors": {set: [[e1-1, sw2, eth2, "120 s"]]}}
  - caption: sw1's neighbor table now says its e1-1 lands on sw2's eth2, not eth1 as the plan said. You catch the crossed cable before maintenance night, not during it.
    ports: {sw1:e1-1: {text: "plan said eth1", tone: warn}}
  - caption: sw1 sends its own LLDPDU, which sw2 reads and keeps. By default a bridge doesn't forward frames sent to 01:80:c2:00:00:0e, so sw3 never sees sw1's announcement; LLDP only ever describes direct neighbors.
    send:
      - {from: sw1, to: sw2, label: "LLDP · sw1 · e1-1", color: "#1c7ed6"}
      - {from: sw2, to: sw3, label: "sw1's LLDPDU", color: "#c92a2a", at: 0.8, drop: "not forwarded"}
  - caption: If sw2 goes quiet, sw1 keeps the entry for its TTL, 120 seconds, then removes it. A device shutting down cleanly can send TTL 0 to be forgotten at once.
    tables: {"sw1: LLDP neighbors": {del: [e1-1]}}
```

```play
zoom: next
say: >-
  Side by side, for sw1's e1-1: the cable plan says sw2's eth1, but what LLDP heard says sw2's eth2. That's
  the crossed cable, caught before maintenance night, not during it.
mark: [["e1-1", "sw2 eth1", "sw2 eth2"], "sw2 eth2"]
```

| sw1 port | Cable plan says | LLDP neighbor says |
|---|---|---|
| e1-1 | sw2 eth1 | sw2 eth2 |

```quiz
question: "sw3 is two hops from sw1, with sw2 between them. Does sw3's LLDP table list sw1?"
choices:
  - text: "No: frames to the Nearest Bridge address are not forwarded by default, so LLDP only sees direct neighbors"
    correct: true
    why: "sw2 reads sw1's LLDPDU and stops it there. That's what makes LLDP useful for cabling: every entry is a real cable on that port."
  - text: "Yes, with a TTL reduced by one hop"
    why: "LLDP's TTL is a hold time in seconds, not a hop count, and the frame isn't passed on at all."
  - text: "Yes, if sw2 is a switch and not a router"
    why: "Even a plain switch doesn't forward frames to 01:80:c2:00:00:0e by default. LLDP stays on one link whatever the device is."
```

```quiz
question: "Why might you turn LLDP off, or trim what it sends, on desk ports?"
choices:
  - text: "It tells anyone plugged in the switch's model, software version and management address, free reconnaissance for an attacker"
    correct: true
    why: "Those optional TLVs are handy for engineers and equally handy for attackers. On untrusted ports, send less or nothing."
  - text: "LLDP frames can form a loop on desk ports"
    why: "LLDP frames aren't forwarded by default, so they don't loop. The concern is the information they carry."
  - text: "PCs crash when they receive LLDP"
    why: "PCs simply ignore LLDP or record it. The reason is what the frames reveal, not harm to the PC."
```

## Seen in a running lab

In `switching-lacp-lldp-lag`, sw2 is a Linux switch whose bond driver runs LACP against the SR
Linux switch sw1. Once the bond is up, the kernel's bonding status file lists each member. For each
one it shows the Actor and Partner fields from the LACPDU figures above: system priority, system
MAC, key, port priority, port number and the state bits.

```play
zoom: next
say: >-
  In the course's LAG lab, sw2 is a Linux switch whose bond driver runs LACP against the SR Linux switch sw1.
  Once the bond is up, the kernel's bonding status file lists each member. The top block is the bond as a
  whole. The LACP rate is fast, so LACPDUs go every second. One aggregator, ID 1, holds both ports, with sw1
  as its partner.
mark: [(none), "Bonding Mode: IEEE 802.3ad Dynamic link aggregation", "802.3ad info", "LACP rate: fast", ["Aggregator ID: 1", "Number of ports: 2", "Partner Mac Address: 1a:d7:02:ff:00:00"]]
```

```text
sw2# cat /proc/net/bonding/bond0
Bonding Mode: IEEE 802.3ad Dynamic link aggregation
Transmit Hash Policy: layer2 (0)
...
802.3ad info
LACP active: on
LACP rate: fast
...
System priority: 65535
System MAC address: 02:00:00:00:0b:21
Active Aggregator Info:
	Aggregator ID: 1
	Number of ports: 2
	Actor Key: 15
	Partner Key: 32768
	Partner Mac Address: 1a:d7:02:ff:00:00
```

```play
zoom: next
say: >-
  Each member then shows the two halves of the LACPDU it exchanges. First the actor, which is sw2 itself:
  system priority 65535, Linux's default, and key 15, which Linux computes from the link's speed and duplex.
  This member is sw2's eth1, its port 1.
mark: [["Slave Interface: eth1", "details actor lacp pdu:"], ["system priority: 65535", "port key: 15"], ["Slave Interface: eth1", "port number: 1"]]
```

```text
Slave Interface: eth1
...
Aggregator ID: 1
...
details actor lacp pdu:
    system priority: 65535
    system mac address: 02:00:00:00:0b:21
    port key: 15
    port priority: 255
    port number: 1
    port state: 63
```

```play
zoom: next
say: >-
  Then the partner, which is sw1: priority 32768, and key 32768. sw2's eth1 is sw1's port 2. The cables cross,
  which LACP doesn't mind, since it matches ports by system and key, not by number. Both state values are 63.
  Read bit by bit, that's six bits set: Activity, Timeout, Aggregation, Synchronization, Collecting and
  Distributing. Defaulted and Expired are clear.
mark: [["details partner lacp pdu:", "system priority: 32768", "oper key: 32768"], "port number: 2", ~, "port state: 63", ~, ~]
```

```text
details partner lacp pdu:
    system priority: 32768
    system mac address: 1a:d7:02:ff:00:00
    oper key: 32768
    port priority: 32768
    port number: 2
    port state: 63
...
```

The top block is the bond as a whole: `LACP rate: fast` (LACPDUs every second), and one aggregator
(ID 1) holding both ports, with sw1 (`1a:d7:02:ff:00:00`) as its partner. Each member then shows the two
halves of the LACPDU it exchanges. The actor is sw2 itself: system priority 65535 (Linux's default) and
key 15, which Linux computes from the link's speed and duplex.

The partner is sw1: priority 32768 and
key 32768. sw2's `eth1` is sw1's port 2: the cables cross, which LACP doesn't mind, since it matches
ports by system and key, not by number. Both state values are 63.

Read each member's state value bit by bit with the state field of the Actor Information figure. A
healthy fast, active, in-sync, collecting and distributing member has six bits set: Activity,
Timeout, Aggregation, Synchronization, Collecting and Distributing. Defaulted and Expired are clear.

In `switching-lacp-lldp-lldp`, the same two switches announce themselves with LLDP, and lldpd on
sw2 shows what each port has heard:

```play
zoom: next
say: >-
  In the course's LLDP lab, the same two switches announce themselves with LLDP, and the LLDP daemon on sw2
  shows what each port has heard. Here is what sw2's eth2 heard. It names the chassis: sw1's MAC, and the
  system name sw1. RID 1 is the daemon's number for that neighbor. The Port ID is sw1's port name at the far
  end of the cable: eth2 lands on ethernet-1/1. The port description is the one configured on sw1's port.
mark: [(none), "Interface:    eth2", ["ChassisID:    mac 1a:e4:02:ff:00:00", "SysName:      sw1"], "RID: 1", ["Interface:    eth2", "ifname ethernet-1/1"], "PortDescr:    sw2 eth2"]
```

```text
sw2# lldpcli show neighbors
-------------------------------------------------------------------------------
LLDP neighbors:
-------------------------------------------------------------------------------
Interface:    eth2, via: LLDP, RID: 1, Time: 0 day, 00:00:40
  Chassis:
    ChassisID:    mac 1a:e4:02:ff:00:00
    SysName:      sw1
    SysDescr:     SRLinux-v25.10.1-399-g90c1dbe35ef sw1 6.8.0-151-generic ...
    Capability:   Router, on
  Port:
    PortID:       ifname ethernet-1/1
    PortDescr:    sw2 eth2
    TTL:          120
-------------------------------------------------------------------------------
```

```play
zoom: next
say: >-
  And here is what sw2's eth1 heard: the same chassis, sw1, with the same RID 1, so sw2 knows both cables reach
  one switch. eth1 lands on ethernet-1/2: the crossed cabling that the LACP output implied. And TTL 120 is a
  hold time, in seconds. It tells sw2 to drop the entry if 120 seconds pass with no new LLDP frame from that
  port.
mark: [["Interface:    eth1", "RID: 1", "SysName:      sw1"], ["Interface:    eth1", "ifname ethernet-1/2"], "TTL:          120", ~]
```

```text
Interface:    eth1, via: LLDP, RID: 1, Time: 0 day, 00:00:40
  Chassis:
    ChassisID:    mac 1a:e4:02:ff:00:00
    SysName:      sw1
    ...
  Port:
    PortID:       ifname ethernet-1/2
    PortDescr:    sw2 eth1
    TTL:          120
-------------------------------------------------------------------------------
```

Each block is what one of sw2's ports heard. Both name the same chassis (`ChassisID`, sw1's MAC, and
`SysName: sw1`), and `RID: 1` is lldpd's number for that neighbor, so sw2 knows both cables reach one
switch. The `PortID` is sw1's port name at the far end of each cable: `eth1` lands on `ethernet-1/2` and
`eth2` on `ethernet-1/1`, the crossed cabling the LACP output above implied.

`PortDescr` is the
description configured on sw1's port. `TTL: 120` tells sw2 to drop the entry if 120 seconds pass with no
new LLDP frame from that port.

## Summary

- A LAG makes several parallel cables between the same two devices one logical link, so spanning tree sees one port and blocks nothing.
- A static LAG bundles its cables without checking the far end, so one cable in the wrong switch sends traffic into a loop or a black hole.
- LACP sends LACPDUs on every member. Each names the sender (Actor) and what it last heard from the far end (Partner), and only members with the same Partner System ID and key join one LAG.
- At least one end must be Active, because two Passive ends never start. The short timeout notices a silent partner after 3 seconds, the long one after 90.
- The State byte holds eight flags. Hex 3f means active, short timeout, aggregating, in sync, collecting and distributing.
- A switch hashes header fields of each frame and takes the remainder by the number of active members, so one flow keeps to one member and stays in order.
- The hash policy decides what can be told apart. Between one pair of hosts, Layer 2 puts every flow on one member, and Layer 3+4 spreads flows by their ports.
- LLDP tells each neighbor the sender's name and port, over one hop by default, which lets you check cabling against the plan.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link Aggregation Group (LAG) | parallel links between the same two devices combined into one logical interface | Why bundle cables into a LAG |
| Static LAG | a LAG with no control protocol, which bundles its cables unconditionally | Why bundle cables into a LAG |
| LACPDU | the small control frame that LACP sends on every member port | How LACP works (IEEE 802.1AX) |
| Actor and Partner | the sending switch, and what it last heard from the far end | Actor, Partner and the matching rules |
| System ID | the System Priority together with the switch's System MAC address | Actor, Partner and the matching rules |
| Operational Key | the number that says which LAG a port belongs to | Actor, Partner and the matching rules |
| Active and Passive | an Active port sends LACPDUs unprompted; a Passive port only answers | Active vs Passive and Fast vs Slow timers |
| Aggregator | the logical interface inside a switch that collects a LAG's members | How LACP works (IEEE 802.1AX) |
| Per-flow distribution | every packet of one flow leaves by the same member | Per-flow hashing: how a LAG shares traffic |
| Hash policy | the choice of header fields that go into the hash | Per-flow hashing: how a LAG shares traffic |
| Exclusive OR (XOR) | a bit-by-bit comparison that gives 1 where two numbers differ | The hash by hand |
| LLDPDU | the announcement an LLDP port sends to its direct neighbor, a chain of TLVs | Link Layer Discovery Protocol (LLDP, IEEE 802.1AB) |

## Check your understanding

1. Two switches are connected by two cables. `sw1` is configured for LACP **Passive**, and `sw2`
   is also configured for LACP **Passive**. Will the LAG form?

   <details class="deeper"><summary>Answer</summary>

   No. A Passive port only responds to incoming LACPDUs and never initiates them. At least one end
   must be **Active** (Active on both ends lets either side start the exchange).

   </details>

2. `pc2` opens eight simultaneous UDP streams to `pc1` using eight different source ports, all
   crossing a two-cable LAG configured with the `layer2` hash policy. How will the traffic split
   across the two cables?

   <details class="deeper"><summary>Answer</summary>

   All eight streams will land on **one** cable. The `layer2` policy hashes only source and
   destination MAC addresses, which are identical for all eight streams between `pc2` and `pc1`.
   Switching to `layer3+4` includes the UDP source ports in the hash and spreads the flows across
   both cables.

   </details>

3. A technician accidentally plugs the second cable of a two-link LAG on `sw1` into `sw3` instead
   of `sw2`. How does LACP protect the network?

   <details class="deeper"><summary>Answer</summary>

   `sw1` reads the Partner System ID in the LACPDUs arriving on each cable. Cable 2 reports `sw3`'s
   System ID instead of `sw2`'s. So LACP refuses to bundle cable 2 with cable 1, preventing a loop or
   black hole.

   </details>

4. Why does an LLDP frame sent by `sw2` never appear in `pc1`'s LLDP neighbor table on the far
   side of `sw1`?

   <details class="deeper"><summary>Answer</summary>

   LLDP frames are sent to the Nearest Bridge multicast address `01:80:c2:00:00:0e`. Bridges do
   not forward frames to that address by default (the Linux bridge keeps them local), so LLDP is
   normally link-local.

   </details>

## Where you'll see this

- `switching-lacp-lldp-lag`: building a live 802.3ad (LACP) LAG between Nokia SR Linux and a
  Linux bridge and watching partner negotiation.
- `switching-lacp-lldp-hashing`: measuring single-cable saturation under `layer2`, switching to
  `layer3+4` to spread eight UDP flows, and pulling a cable to check that no ping is lost.
- `switching-lacp-lldp-lldp`: running `lldpd` to catch crossed cables inside a working LAG and
  correcting port descriptions.
- `switching-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Howard Frazier, Paul Bottorff, Hon-Wah Chin, Paul Congdon, Ariel Hendel, Del Friedman, ["Link Aggregation and Trunking" tutorial, introduction](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/hftrunk.pdf), IEEE 802 LMSC tutorial, Montreal, 11 November 1997: the date, place and the presenters' companies (Cisco, Bay, HP, Sun, 3Com) (Why bundle cables into a LAG; Introduction)
- Paul Congdon, ["Port Trunking for Server Access"](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/pctrunk.pdf), IEEE 802 tutorial 1997: trunking cheap 100 Mbit/s links for servers instead of 1 Gbit/s, failover, Sun Trunking 1.0 and Cisco Fast EtherChannel as examples, the call to start a standard (Why bundle cables into a LAG; Introduction)
- Del Friedman, ["Trunking: The Case for In-Band Protocols"](https://grouper.ieee.org/groups/802/3/trunk_study/tutorial/dftrunk.pdf), IEEE 802 tutorial 1997: link-down detection failures (stuck transmitter), loopback and split-trunk errors, conversations that disappear, interoperability, the hello exchange and its under 0.01% cost (Why bundle cables into a LAG; Introduction)
- IEEE 802.3, [Trunking Study Group February 1998 minutes](https://grouper.ieee.org/groups/802/3/trunk_study/february98/minutes.html): "130 people attended" on Wednesday February 4, 1998 (unconfirmed minutes); [Trunking Study Group page](https://grouper.ieee.org/groups/802/3/trunk_study/index.html): Link Aggregation PAR approved June 1998; [P802.3ad Task Force page](https://grouper.ieee.org/groups/802/3/ad/index.html): 802.3ad-2000 approved March 2000 (Why bundle cables into a LAG; Introduction)
- [Linux bonding documentation](https://docs.kernel.org/networking/bonding.html): `ad_actor_sys_prio` default 65535, `actor_port_prio` default 255, `xmit_hash_policy` formulas (System ID table; The hash by hand; Going deeper: hash details)
- [Cisco: Troubleshoot EtherChannels on Catalyst 9000 Switches](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9300-series-switches/220367-troubleshoot-etherchannels-on-catalyst-9.html): LACP system and port priority 32768 in Cisco's example output (not labeled as defaults); LACP Activity flag, Active and Passive (System ID table)
- [Cisco Catalyst 2950 command reference, `lacp system-priority`](https://manualslib.com/manual/1203180/Cisco-Catalyst-2950.html?page=194): default system priority 32768; with equal priorities the system MAC decides which switch is in control (Going deeper: which ports become active)
- [Linux kernel `drivers/net/bonding/bond_3ad.c`](https://github.com/torvalds/linux/blob/master/drivers/net/bonding/bond_3ad.c): 1 s / 30 s LACPDU periods, three-period timeouts, operational key from speed and duplex (Fast failover; Going deeper); [Linux kernel include/net/bond_3ad.h](https://github.com/torvalds/linux/blob/master/include/net/bond_3ad.h): the LACPDU's fields and sizes (LACPDU figures)
- [Extreme Networks ExtremeXOS: Resilient Hashing](https://documentation.extremenetworks.com/exos_30.6/GUID-430BF50A-3EBB-49FF-B0E2-31628164C118.shtml): only the failed link's flows are redistributed (Going deeper: hash details)
- [Cisco: CEF Polarization](https://www.cisco.com/c/en/us/support/docs/ip/express-forwarding-cef/116376-technote-cef-00.html): same hash everywhere leaves paths idle; per-router universal ID as seed (Going deeper: hash details)
- [lldpd `src/daemon/lldp-tlv.h`](https://github.com/lldpd/lldpd/blob/master/src/daemon/lldp-tlv.h): IEEE 802.1 subtypes 1 (PVID) and 3 (VLAN name); IEEE 802.3 subtypes 1 (MAC/PHY), 3 (link aggregation), 4 (maximum frame size); LLDP-MED OUI (Going deeper: organization TLVs)
- [IEEE LLDP-V2-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt): `txFastInit` 4, `msgFastTx` 1 s, interval 30 s, TTL 120 s (Going deeper: organization TLVs)
- [lldpd `src/daemon/protocols/lldp.c`](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c): the shutdown LLDPDU with TTL 0 (Going deeper: organization TLVs)
- Cisco, ["LLDP-MED and Cisco Discovery Protocol"](https://www.cisco.com/en/US/technologies/tk652/tk701/technologies_white_paper0900aecd804cd46d.html) (white paper): CDP invented at Cisco by Keith McCloghrie and Dino Farinacci, introduced in 1994; vendor-specific discovery led to interoperability problems and the need for one standard; Cisco keeps supporting CDP with LLDP (LLDP; Introduction)
- [IEEE 802.1AB project page](https://www.ieee802.org/1/pages/802.1ab.html): approved and published April 5, 2005; editors Paul Congdon and Bill Lane; scope, discovering the physical topology from adjacent devices (Introduction)
- [Linux kernel include/uapi/linux/if_bonding.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_bonding.h): LACP state bit values 0x01 to 0x80 (State table). [net/bridge/br_input.c](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c): link-local group addresses (01:80:c2:00:00:00, :02, :0e) are not forwarded by default (LACP; LLDP)
- [lldpd manual](https://lldpd.github.io/usage.html): destination 01:80:c2:00:00:0e by default, 30 s interval, TTL 120 s; [lldpd lldp.c](https://github.com/lldpd/lldpd/blob/master/src/daemon/protocols/lldp.c): frames without Chassis ID, Port ID and TTL are discarded, a 7-bit type and a 9-bit length in each TLV header; [lldpd lldp-tlv.h](https://github.com/lldpd/lldpd/blob/master/src/daemon/lldp-tlv.h) and [lldp-const.h](https://github.com/lldpd/lldpd/blob/master/src/lldp-const.h): TLV types 0 to 8, organizationally specific subtypes, Port ID subtypes (TLV frame layout)
- IEEE LLDP MIB: the TTL is the interval times the hold multiplier (30 s × 4 = 120 s). The 802.1AB-2016 text with the `(30 × 4) + 1 = 121 s` form could not be opened (paywalled), so the text gives only 120 s (TLV table)
- [IEEE SA: 802.1AX](https://standards.ieee.org/ieee/802.1AX/4176/): the 802.1AX-2020 edition is listed as active; the 2008 edition was superseded by 802.1AX-2014 (Introduction; How LACP works)
- [RFC 5681 §3.2](https://www.rfc-editor.org/rfc/rfc5681.html#section-3.2): out-of-order segments and duplicate acknowledgments (Per-flow hashing); [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): Ethernet Segment multihoming (Going deeper: which ports become active); [Cisco Nexus 7000 vPC guide](https://www.cisco.com/c/en/us/td/docs/switches/datacenter/sw/5_x/nx-os/interfaces/configuration/guide/if_cli/if_vPC.html): LACP uses the vPC domain's system MAC (Going deeper)
