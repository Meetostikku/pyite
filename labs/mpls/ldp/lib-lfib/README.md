# Label distribution, LIB vs LFIB, and Push/Swap/PHP

## Introduction

**The problem.** One Label Distribution Protocol (LDP) session doesn't make a path. For a
packet to cross a Multiprotocol Label Switching (MPLS) core on a label, every router on the way has
to hold a label for its destination and know what to do with it: add one, replace it, or remove it.
The labels each router has heard and the ones it actually uses live in different tables, and
reading those tables is how you tell whether a path works.

**Where it came from.** `mpls-primer` tells the MPLS story, `mpls-reading-mpls-and-ldp` tells
LDP's, and `mpls-ldp-discovery` brought up the first session. This lab's own history is in two
places where it explains something: how the 4-byte label header got its fields, in a fold in the
section on the shim header, and which label modes operators chose, next to the section on the tables.

**Where this lab fits.** This is the second lab of the `mpls-ldp` series, after
`mpls-ldp-discovery`. You extend LDP across the whole four-router core and follow one label hop by
hop. The next lab, `mpls-ldp-php-explicit-null`, changes what happens on the last hop.

## Before you start

- `mpls-ldp-discovery`: how two routers find each other and open a Label Distribution Protocol (LDP) session, what a transport address is, and what the Address and Label Mapping messages carry. That lab leaves the session on `pe1–p1` up, and this one builds on it.
- Routing basics: how a router picks the longest matching prefix and a next hop from its routing table.

## Scenario

`pe1` and `p1` now have an `OPERATIONAL` LDP session, but `p1–p2` and `p2–pe2` still forward plain Internet Protocol version 4 (IPv4). In this lab you extend LDP across the rest of the four-router core (`pe1 — p1 — p2 — pe2`) so every packet from `h1` to `h2` experiences **push**, **swap**, and **Penultimate Hop Popping (PHP)** on separate hops: the first router adds a label, a core router replaces it, and the next-to-last router removes it.

| Node | Role | Loopback (`lo`) | Interfaces |
|------|------|-----------------|------------|
| `h1` | West host | — | `eth1` `192.168.1.10/24` → `pe1` |
| `pe1` | Ingress/egress Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1`, `eth2` `192.168.1.1/24` → `h1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress/ingress LER | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2`, `eth2` `192.168.2.1/24` → `h2` |
| `h2` | East host | — | `eth1` `192.168.2.10/24` → `pe2` |

## Concepts for this lab

For the full background on Multiprotocol Label Switching (MPLS) headers and tables, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### The 32-bit MPLS shim header

When a packet enters the MPLS core at `pe1`, the router inserts a 4-byte **shim header** (Request for Comments (RFC) 3032 §2.1) between Ethernet (EtherType **`0x8847`** for MPLS unicast) and IPv4:

```figure
type: header
title: "MPLS label stack entry, as pe1 pushes it"
note: "Layout from RFC 3032 §2.1 and RFC 5462."
fields:
  - {name: "Label", bits: 20, highlight: true, about: "the number routers forward on; 0 to 15 are reserved"}
  - {name: "Traffic Class", bits: 3, short: TC, about: "priority for quality of service (called Experimental before RFC 5462)"}
  - {name: "Bottom of Stack", bits: 1, short: S, highlight: true, about: "1 on the last label, 0 when another label sits below"}
  - {name: "Time to Live", bits: 8, short: TTL, about: "counted down at each hop so loops die out"}
```

Each field earns its place, because a core router isn't meant to look any deeper than this header. The Time to Live (TTL) is there because routing loops happen. The three priority bits are a compromise with keeping the header small (the fold below has the story).

<details class="deeper"><summary>Going deeper: how the header fields were chosen</summary>

Bruce Davie, one of the designers at Cisco in 1996, recalls that keeping the header small was the top goal for some of the group. A TTL was non-negotiable, since routing loops happen, and priority was squeezed into three bits as a compromise ([Davie, 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/)).

</details>

Labels `0`–`15` are reserved and `16+` are dynamically allocated. The **Bottom of Stack (`S`)** bit is `1` on the last label before IPv4 and `0` when another label sits underneath. Each label adds 4 bytes on the wire: an 84-byte IPv4 ping in a 14-byte Ethernet frame (98 bytes) becomes **102 bytes** with one label.

Those extra bytes are the price of the design. They are harmless on a ping, but a full-sized packet plus a label no longer fits a link sized for the packet alone.

```show
title: "Push, swap, PHP: what the shim does on each hop"
text: Simulated with this lab's labels after Task 1. Watch the label and the frame size. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: h1's echo request reaches pe1 as plain IPv4 in a 98-byte Ethernet frame.
    send:
      - {from: h1, to: pe1, label: "IPv4, 98 B", color: "#e8590c", pdu: {proto: ICMP echo request, source address: 192.168.1.10, destination: 192.168.2.10, frame: 98 bytes}}
  - caption: pe1 pushes one 4-byte shim, label 21, Bottom of Stack 1, and sets EtherType 0x8847. The frame grows to 102 bytes.
    send:
      - {from: pe1, to: p1, label: "[21] IPv4, 102 B", color: "#e8590c", pdu: {proto: MPLS + IPv4, EtherType: "0x8847", label: 21, S: 1, frame: 102 bytes}, new: [label, frame]}
  - caption: p1 swaps 21 for p2's label for the same FEC, which also happens to be 21. Labels are local to each router; equal numbers are a coincidence.
    send:
      - {from: p1, to: p2, label: "[21] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "21 (p2's)", S: 1, action at p1: swap}}
  - caption: pe2 advertised implicit null for its connected 192.168.2.0/24, so p2 pops the shim and pe2 receives plain IPv4.
    send:
      - {from: p2, to: pe2, label: "IPv4, 98 B", color: "#2b8a3e", pdu: {proto: IPv4, label: "none (PHP)", frame: 98 bytes}, new: [label]}
```

### The tables: routes, labels heard, labels used

Each router answers two questions with separate tables: "where does this destination go?" (the IP routing table) and "what labels exist for it?" (the label tables). Forwarding joins the two.

A **label binding** pairs one **Forwarding Equivalence Class (FEC)**, here a prefix, with one label: "for `192.168.2.0/24`, send me label 21". A router makes a *local* binding for each FEC and advertises it in a Label Mapping message; what it hears from a peer is a *remote* binding.

Note who picks the number: the router that will *receive* the packet. It is choosing an index into its own table, so it can stay inside the range it is able to look up ([RFC 3031 §3.4](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.4)). A label therefore only has meaning between the two neighbors that agreed on it ([RFC 3031 §6](https://www.rfc-editor.org/rfc/rfc3031.html#section-6)), so the same prefix can carry a different label on every link.

FRRouting (FRR), like Cisco Internetwork Operating System (IOS), uses **Downstream Unsolicited (DU)** advertisement. It advertises a local label for every Interior Gateway Protocol (IGP) prefix without being asked (RFC 5036 §2.6.3).

It also uses **Liberal Label Retention** (RFC 5036 §2.6.2.2). It saves *every* peer's label binding in its **Label Information Base (LIB)**, even from peers that are not the next hop. So a backup label is ready the moment the IGP picks a different path.

That habit isn't free: unneeded labels are sent and stored everywhere ([RFC 5036 §2.6.2.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2.2)). The opposite choice, asking only for labels you need and forgetting the rest, was meant for devices such as Asynchronous Transfer Mode (ATM) switches, whose label space was small ([RFC 5036 §2.6.2.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2.1)). Routers are not short of labels in the way those switches were, so liberal retention trades memory for quick reaction to routing changes ([RFC 5036 §2.6.2.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2.2)).

**What operators chose.** In a 2004 survey of 11 LDP operators, all used unsolicited advertisement and all but one liberal retention ([RFC 5037 §2.3](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3)).

RFC 3031 §3.10–§3.12 gives the forwarding pieces names you will meet in books and vendor docs. They look like alphabet soup, but together they answer one question: what do I do with this packet, given that it arrived with a label, or without one?

- A **Next Hop Label Forwarding Entry (NHLFE)** is one instruction: "swap to label X (or pop), send to next hop Y".
- The **Incoming Label Map (ILM)** maps each label that arrives to an NHLFE. Together these entries make up the **Label Forwarding Information Base (LFIB)**.
- The **FEC-to-NHLFE map (FTN)** is the ingress version. It hangs an NHLFE with a push on an ordinary IP route.

| Table | Role | FRR / Linux command |
|---|---|---|
| **Routing Information Base (RIB) / Forwarding Information Base (FIB)** | IGP best next hop + ingress FTN push for each FEC | `show ip route`, `ip route show` |
| **LIB** | All local labels and remote bindings from every LDP peer | `show mpls ldp ipv4 binding` |
| **LFIB** | Active ILM → NHLFE swap/pop entries matching the RIB next hop | `show mpls table`, `ip -f mpls route` |

### How one LFIB entry is built, step by step

An LFIB entry is a join of three facts that arrive separately: a route from the IGP, an address list from a neighbor, and a label from the same neighbor. When labels misbehave, one of the three is usually missing, so it pays to know the order.

Follow `p1` and the FEC `192.168.2.0/24`:

1. **Local label.** `p1` allocates a label for the FEC from its own pool, say `21`, and advertises it to all its LDP peers. This becomes the *incoming* label of the LFIB entry: "packets arriving with 21 are for 192.168.2.0/24".
2. **Next hop.** `p1` asks the routing table: the Intermediate System to Intermediate System (IS-IS) best path to `192.168.2.0/24` goes via `10.0.2.1` on `eth2`.
3. **Which peer is that?** `10.0.2.1` is an interface address. `p2`'s Address message listed it, so `p1` knows it belongs to LDP peer `10.255.0.3`.
4. **Outgoing label.** `p1` looks in its LIB for `10.255.0.3`'s binding for the FEC: `21`. That binding is marked `In Use`.
5. **Program.** The LFIB entry is "in 21 → swap to 21, via 10.0.2.1 eth2". If the remote label had been `imp-null`, the action would be **pop** instead.

`pe1` runs the same steps for its ingress FTN: there is no incoming label, so the result is "IP route `192.168.2.0/24` → push 21 via `10.0.1.1`". If any step fails, the router installs no label: a missing session, a missing Address message or a missing binding all leave the route unlabeled, and in a pure-IP lab the packet then travels as plain IPv4.

One more condition is easy to miss. A router should use a received label only if its routing table holds *exactly* that prefix ([RFC 5036 §3.5.7.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.7.1)). If the IGP summarizes several loopbacks into one shorter prefix, a label for a single host route no longer matches, and the Label Switched Path (LSP) stops at the router that summarized. RFC 5283 describes this problem for networks split into areas, and adds an optional longest-match rule ([RFC 5283 §4](https://www.rfc-editor.org/rfc/rfc5283.html#section-4)).


```show
title: "Liberal retention: p1 keeps both labels, uses one"
text: Simulated. How p1 builds its LIB and LFIB entry for 10.0.3.0/31, the p2–pe2 link.
tables:
  "p1: LIB for 10.0.3.0/31":
    columns: [peer, remote label, In Use]
    rows: []
simulate:
  - caption: pe1 sends p1 a Label Mapping for 10.0.3.0/31. Under Downstream Unsolicited every peer advertises a label for every prefix, even one it is not on the path to.
    send:
      - {from: pe1, to: p1, label: "Label Mapping", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.1:0", FEC: 10.0.3.0/31, label: "pe1's label"}}
    tables: {"p1: LIB for 10.0.3.0/31": {set: [[pe1, "pe1's label", "no"]]}}
  - caption: p2 sends its own mapping for the same FEC. p2 is p1's IS-IS next hop for 10.0.3.0/31.
    send:
      - {from: p2, to: p1, label: "Label Mapping", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.3:0", FEC: 10.0.3.0/31, label: "imp-null (3)"}}
    tables: {"p1: LIB for 10.0.3.0/31": {set: [[p2, "imp-null", "yes"]]}}
  - caption: p1 keeps both (liberal retention) but programs only the next hop's label into the LFIB. If IS-IS ever moved the route to pe1, pe1's label would be ready at once.
```

### Penultimate Hop Popping (PHP)

When `pe2` owns a directly connected route like `192.168.2.0/24`, it avoids doing *two* lookups per packet (LFIB pop, then FIB IPv4 lookup) by advertising reserved label **3 (implicit null)** (RFC 3031 §3.16, RFC 3032 §2.1). The show output prints it as an abbreviation of that name. Label `3` never goes on the wire. It tells `p2`, the next-to-last (penultimate) router, to **pop** the MPLS header one hop early and send plain IPv4 to `pe2`.

Popping early loses nothing in principle: the label's job was to get the packet to the egress, and the penultimate router has just decided to send it there. RFC 3031 names a practical advantage too: without PHP the egress needs two lookups, one on the label and one on what remains ([RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)). The cost is that the label's Traffic Class bits vanish one hop early too, which the next lab deals with.

### Reading the `show` output

- **`show mpls ldp ipv4 binding` (LIB):** `Local Label` is what this router expects *inbound*; `Remote Label` is what the peer expects *outbound* (`imp-null` or a number ≥ 16); `In Use` is `yes` only for the peer matching the current IS-IS RIB next hop.
- **`show mpls table` (LFIB):** `Inbound Label` is this router's local label, `Type` is the protocol that installed it (`LDP`), `Nexthop` is the IGP next hop, and `Outbound Label` is the label swapped in, or `implicit-null` for a pop.
- **`ip route show` / `ip -f mpls route` (Linux kernel):** `encap mpls <label>` is an ingress FTN push, `as to <label>` is an LFIB swap (no `as to` means PHP pop), and `proto 193` is FRR's `ldpd` protocol ID. Local Area Network (LAN) prefixes like `192.168.2.0/24` receive labels too unless filtered.

## Extend LDP across the core and follow one label

LDP never computes its own topology. It rides on top of the IGP's shortest-path tree and answers one question: *for the next hop IS-IS already chose, what label does that neighbor expect me to put on the packet?* So labels travel right to left, from the egress `pe2` toward the ingress `pe1`. Data packets travel left to right: push, swap, then PHP pop.

```show
title: Downstream-to-upstream label binding vs upstream-to-downstream forwarding
text: Step through labels traveling right to left and then a packet traveling left to right. After Task 1, start the card and ping h2 to see the real MPLS frames on p1–p2.
live: {link: "p1:eth2", filter: "mpls", label: "MPLS frame", color: "#e8590c"}
simulate:
  - caption: "pe2 is the egress for 192.168.2.0/24, its own LAN. It advertises label 3, implicit null, to p2: \"don't put a label on packets for me, send plain IPv4\"."
    send:
      - {from: pe2, to: p2, label: "Map 192.168.2.0/24 → imp-null (3)", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, label: "3 (imp-null)"}, tag: [FEC, label]}
  - caption: p2 picks its own local label for the prefix, 21, and advertises it upstream to p1.
    send:
      - {from: p2, to: p1, label: "Map 192.168.2.0/24 → L21", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, label: 21}, tag: [label]}
  - caption: p1 does the same towards pe1. Labels have now traveled right to left, from the egress back to the ingress.
    send:
      - {from: p1, to: pe1, label: "Map 192.168.2.0/24 → L21", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, label: 21}, tag: [label]}
  - caption: Now a packet goes the other way. h1 sends plain IPv4 for 192.168.2.10; pe1 looks up the destination once and pushes the label p1 asked for.
    send:
      - {from: h1, to: pe1, label: "IPv4 192.168.2.10", color: "#e8590c", pdu: {proto: IPv4, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}, tag: [Destination IP]}
      - {from: pe1, to: p1, label: "PUSH L21 (MPLS)", at: 0.8, color: "#e8590c", pdu: {proto: MPLS + IPv4, label: 21, S: 1}, tag: [label]}
  - caption: p1 never looks at the IP header. It swaps the label for the one p2 advertised and forwards the frame.
    send:
      - {from: p1, to: p2, label: "SWAP L21 → L21", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "21 (p2's)", S: 1}, tag: [label]}
  - caption: p2 is the penultimate hop. pe2 asked for implicit null, so p2 pops the label and sends plain IPv4; pe2 does one IP lookup and delivers to h2.
    send:
      - {from: p2, to: pe2, label: "PHP POP → plain IPv4", color: "#2b8a3e", pdu: {proto: IPv4, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}, tag: [Destination IP]}
      - {from: pe2, to: h2, label: "IPv4 192.168.2.10", at: 0.8, color: "#2b8a3e"}
```

**Predict:** After LDP runs on all four routers, `p1`'s LIB (`show mpls ldp ipv4 binding`) will hold two bindings for `192.168.1.0/24`, one from each peer. Which peer's binding will have `In Use = yes`, and which of the two remote labels will be `imp-null`? Will `p1` keep the other binding at all?

**Task 1.** Enable LDP on `p1` (`eth2`), `p2` (`eth1` and `eth2`), and `pe2` (`eth1`) using each router's loopback as router-id and transport address:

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

Inspect the LIB and LFIB on `p1`:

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

Look closely at `p1`'s LIB: it proves **Liberal Label Retention** and **PHP** in one table. This is an excerpt. The label numbers of 16 and up can differ between starts, because each router picks them in the order it learns prefixes. The `imp-null` entries and `In Use` flags stay the same:

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.0.3.0/31          10.255.0.1      18          17                no
ipv4 10.0.3.0/31          10.255.0.3      18          imp-null         yes
ipv4 10.255.0.4/32        10.255.0.1      20          20                no
ipv4 10.255.0.4/32        10.255.0.3      20          19               yes
ipv4 192.168.1.0/24       10.255.0.1      17          imp-null         yes
ipv4 192.168.1.0/24       10.255.0.3      17          20                no
ipv4 192.168.2.0/24       10.255.0.1      21          21                no
ipv4 192.168.2.0/24       10.255.0.3      21          21               yes
```

Inspect the Linux kernel data plane on `pe1` (FTN push) and `p1` (LFIB swap/pop) in the **Kernel** tab or shell:

```bash on:pe1
ip route show 192.168.2.0/24
```

```bash on:p1
ip -f mpls route
```

```text
# pe1 kernel IPv4 FIB (ingress PUSH)
192.168.2.0/24 nhid 26  encap mpls  21 via 10.0.1.1 dev eth1 proto isis metric 20

# p1 kernel MPLS LFIB (SWAP for eastbound, PHP POP for westbound)
17 via inet 10.0.1.0 dev eth1 proto 193
21 as to 21 via inet 10.0.2.1 dev eth2 proto 193
```

Run **Steady ping h1 → h2 (30 s)** from **Tests** and open **Capture** on `pe1–p1` with filter `icmp or mpls`:
- Request (`pe1 → p1`): **102 bytes**, EtherType `0x8847`, `MPLS Label: 21, Exp: 0, S: 1, TTL: 63` (ingress **push** at `pe1`).
- Reply (`p1 → pe1`): **98 bytes**, **no MPLS header** (`p1` performed **PHP** because `pe1` advertised `imp-null` for `192.168.1.0/24`).

On `p2–pe2` (`icmp or mpls`), requests (`p2 → pe2`) are also **98 bytes** unlabeled IPv4 because `pe2` advertises `imp-null` too.

`p1`'s two tables side by side: each kernel label route uses one LIB row, and the other row waits.

```show
title: "p1's LIB and LFIB: two labels heard, one used"
text: Step through two prefixes on p1 after Task 1, one swapped and one popped.
simplifies: "Four of the eight LIB rows shown above, and the two kernel label routes for them. Label numbers are from one start."
scene:
  type: table
  from: "mpls-ldp-lib-lfib, show mpls ldp ipv4 binding and ip -f mpls route on p1 (this README)"
  refs: {"p1 kernel label routes (LFIB)": {uses: "p1 LIB (every label heard)"}}
tables:
  "p1 LIB (every label heard)":
    columns: [prefix, from peer, their label, in use]
    rows:
      - ["192.168.2.0/24 from pe1", "10.255.0.1", "21", "no"]
      - ["192.168.2.0/24 from p2", "10.255.0.3", "21", "yes"]
      - ["192.168.1.0/24 from pe1", "10.255.0.1", "imp-null", "yes"]
      - ["192.168.1.0/24 from p2", "10.255.0.3", "20", "no"]
  "p1 kernel label routes (LFIB)":
    columns: [in label, action, out, uses]
    rows: []
simulate:
  - caption: "p1 keeps every label its peers send, for every prefix, even from peers that are not on the path (liberal retention). Only the row of the IS-IS next hop says in use: yes."
    mark: {"p1 LIB (every label heard)": {"192.168.2.0/24 from p2": info, "192.168.1.0/24 from pe1": info}}
  - caption: "h2's network: IS-IS goes via p2, so p1 uses p2's label 21. Its kernel route swaps p1's own label 21 for p2's 21 (as to 21). The two 21s match by chance; labels are local."
    tables: {"p1 kernel label routes (LFIB)": {set: [["21", "swap: as to 21", "10.0.2.1 dev eth2", "192.168.2.0/24 from p2"]]}}
    mark: {"p1 kernel label routes (LFIB)": {"21": ok}, "p1 LIB (every label heard)": {"192.168.2.0/24 from pe1": muted}}
  - caption: "h1's network: IS-IS goes via pe1, which sent imp-null (implicit null, label 3): pop the label one hop early. The kernel route has no 'as to', so p1 pops (PHP) and sends plain IPv4."
    tables: {"p1 kernel label routes (LFIB)": {set: [["17", "pop (no as to)", "10.0.1.0 dev eth1", "192.168.1.0/24 from pe1"]]}}
    mark: {"p1 kernel label routes (LFIB)": {"17": ok}, "p1 LIB (every label heard)": {"192.168.1.0/24 from p2": muted}}
  - caption: "The rows not in use stay in the LIB. If IS-IS moved a route to the other peer, its label would be ready at once, with no new message."
    mark: {"p1 LIB (every label heard)": {"192.168.2.0/24 from pe1": warn, "192.168.1.0/24 from p2": warn}}
```

<details class="deeper"><summary>Going deeper: how Linux forwards MPLS</summary>

FRR doesn't forward packets; the Linux kernel does. `ldpd` hands its bindings to `zebra`, and `zebra` programs two kinds of kernel route over netlink:

- **Label routes** in the separate `AF_MPLS` table (`ip -f mpls route`): one per incoming label, with `as to <label>` for a swap and no `as to` for a pop. FRR tags them `proto 193`, its number for LDP (`RTPROT_LDP` in `zebra/rt_netlink.h`).
- **Push routes** in the IPv4 table: an ordinary route with a lightweight-tunnel encapsulation, `encap mpls 21`. The kernel adds the shim as it sends the packet.

Two sysctls (kernel settings) gate it all:

- `net.mpls.platform_labels` sets how many labels the kernel's table holds. Forwarding cannot be configured for a label at or above it, so it must exceed the highest label FRR allocates.
- `net.mpls.conf.<interface>.input` must be `1` on every interface that may *receive* labeled packets. With `0` (the default) the kernel silently drops them.

A core link that forwards plain IP fine but drops every labeled packet can mean `input=1` is missing on one side. Both are already right on this lab's core links, which is why the labeled ping works.

</details>

### What happened

Each router allocated local labels starting from `16` (`0–15` are reserved; RFC 3032 §2.1). In `p1`'s LIB for `10.0.3.0/31`, `p1` kept bindings from both `pe1` (`In Use = no`) and `p2` (`In Use = yes`). It programmed only `p2`'s into `show mpls table`, because IS-IS routes `10.0.3.0/31` via `p2`. The same rule picked `pe1`'s `imp-null` for `192.168.1.0/24`, which is why `p1` pops (PHP) on the way back to `pe1`.

On the wire, `pe1` pushed `21`, `p1` swapped `21 → 21`, and `p2` popped on `imp-null` before sending plain IPv4 to `pe2`.

> **Think about it:** `p1` and `p2` both picked local label `21` for `192.168.2.0/24` because they learned prefixes in the same order. Does MPLS require labels to match across hops, and what does "locally significant" mean?

```quiz
question: "In p1's LIB, a binding from pe1 for 10.0.3.0/31 shows `In Use: no`. Why is it kept at all?"
choices:
  - text: "FRR keeps it by mistake until the session restarts"
    why: "It is deliberate: FRR uses liberal label retention."
  - text: "Liberal retention keeps every peer's label, so a backup is ready if the IGP next hop changes"
    correct: true
    why: "Only the binding from the current IS-IS next hop is programmed into the LFIB; the others wait in the LIB."
  - text: "Because pe1 is the egress for 10.0.3.0/31"
    why: "The p2–pe2 link is reached through p2; pe1 only advertised a label for it, as every peer does."
```

```quiz
question: "pe2 advertises label 3 for 192.168.2.0/24. What does a packet for h2 carry on the p2–pe2 link?"
choices:
  - text: "Label 3"
    why: "Label 3, implicit null, is only ever signaled; it is never put on the wire."
  - text: "No label: p2 pops the shim and sends plain IPv4"
    correct: true
    why: "Implicit null asks the penultimate hop to pop, so pe2 needs only an IP lookup."
  - text: "Label 21, the same as on p1–p2"
    why: "p2 would swap to pe2's label, and pe2's label for this FEC is implicit null, which means pop."
```

## Summary

- Each label adds a 4-byte shim header with four fields: the label, the Traffic Class, the Bottom of Stack bit and a TTL.
- The router that will receive a packet chooses the label for it. A label therefore has meaning only between two neighbors, and equal numbers on two links are a coincidence.
- FRR advertises a label for every IGP prefix without being asked, and it keeps every label its peers send, even from peers that aren't the next hop.
- The LIB holds every label heard, and the LFIB holds only the ones in use. An LFIB entry joins a route from the IGP, an address list from a neighbor and a label from that same neighbor.
- If the route, the address list or the label is missing, the router installs no label, and in a pure IP network the packet travels as plain IPv4.
- An egress router that advertises implicit null, label 3, asks its neighbor to pop the label one hop early. This saves the egress a second lookup.
- You extended LDP across the core and followed one ping: pe1 pushed a label, p1 swapped it, and p2 popped it before the last link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Shim header | The 4-byte MPLS header between Ethernet and IPv4 | The 32-bit MPLS shim header |
| Bottom of Stack (S) | The bit that is 1 on the last label before the IP packet and 0 when another label sits below | The 32-bit MPLS shim header |
| Label binding | One FEC paired with one label; local if this router made it, remote if a peer sent it | The tables: routes, labels heard, labels used |
| Downstream Unsolicited (DU) | Advertising a label for a prefix without being asked | The tables: routes, labels heard, labels used |
| Liberal Label Retention | Keeping every peer's label, even from peers that aren't the next hop | The tables: routes, labels heard, labels used |
| Label Information Base (LIB) | The table of all local labels and all labels heard from peers | The tables: routes, labels heard, labels used |
| Label Forwarding Information Base (LFIB) | The table a router forwards labeled packets with; only labels in use | The tables: routes, labels heard, labels used |
| Next Hop Label Forwarding Entry (NHLFE) | One forwarding instruction: swap or pop, and the next hop to send to | The tables: routes, labels heard, labels used |
| Incoming Label Map (ILM) | The map from each arriving label to its forwarding instruction | The tables: routes, labels heard, labels used |
| FEC-to-NHLFE map (FTN) | The ingress version: an ordinary IP route with a label push attached | The tables: routes, labels heard, labels used |
| Implicit null | Reserved label 3, which is advertised but never sent on the wire; it means pop the label for me | Penultimate Hop Popping (PHP) |
| Penultimate Hop Popping (PHP) | The router before the egress removes the label, so the egress does one lookup | Penultimate Hop Popping (PHP) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-lib-lfib
```

## Security lens

- MPLS core routers trust the incoming label without checking the inner IP source or destination address. RFC 3031 §6 warns that labels accepted from untrusted sources can send packets where they should never go. If a customer-facing interface accidentally accepts MPLS frames (`net.mpls.conf.eth2.input=1`), a host can spoof labels and bypass edge filtering.
- Because LDP uses Liberal Label Retention and allocates labels for every IGP prefix by default, an attacker who can inject IGP prefixes can bloat the LIB and LFIB across every core router.
- Notice it: `sysctl net.mpls.conf` on `pe1` and `pe2` shows which interfaces accept labeled packets; `show mpls table` reveals unexpected LFIB entries.
- Stop it: keep MPLS input disabled on all customer-facing interfaces, authenticate LDP and IS-IS, and restrict LDP label allocation to `/32` loopbacks (`mpls-ldp-label-filtering`).

## Further consideration

1. **Liberal vs Conservative retention:** Why does Liberal Label Retention speed up failover when an IGP reroutes onto an alternate next hop, and what extra memory does it cost in the LIB?
2. **All-prefix allocation:** Notice `p1` allocated labels for every `/31` transit link and `/24` LAN. Why do production cores restrict LDP to `/32` loopbacks instead (the topic of `mpls-ldp-label-filtering`)?

## Reference

- [RFC 3031 §3.10–§3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.10): NHLFE, ILM, FTN, and Penultimate Hop Popping
- [RFC 3031 §2.1, §3.4, §6](https://www.rfc-editor.org/rfc/rfc3031.html#section-2.1): the FEC, who assigns labels, and labels from untrusted sources
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): 32-bit MPLS label stack entry encoding and reserved label `3` (Implicit Null)
- [RFC 5036 §2.6](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6): Downstream Unsolicited advertisement and Liberal Label Retention
- [RFC 5036 §3.5.7.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.7.1) and [RFC 5283 §4](https://www.rfc-editor.org/rfc/rfc5283.html#section-4): the exact-match rule for received labels, and the longest-match extension
- [RFC 5037 §2.3](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3): which modes operators used, October 2004 survey (The tables: routes, labels heard, labels used)
- [B. Davie, "Traceroute is real – I should know, I was there with MPLS", The Register, December 2024](https://www.theregister.com/2024/12/14/mpls_traceroute_history/): how the header fields were chosen (fold in The 32-bit MPLS shim header)
- [Linux kernel MPLS sysctls](https://docs.kernel.org/networking/mpls-sysctl.html): `platform_labels`, `conf/<interface>/input`, `ip_ttl_propagate`
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `show mpls ldp ipv4 binding` and `show mpls table`
- [FRR source zebra/rt_netlink.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.h): `RTPROT_LDP` 193
