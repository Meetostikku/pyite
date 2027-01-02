# SIDs, label blocks and IS-IS extensions

## Introduction

**What this lesson is about.** Segment Routing over Multiprotocol Label Switching (SR-MPLS) forwards packets exactly as MPLS
always has. What changes is who hands out the labels, and what the labels mean. The Label
Distribution Protocol (LDP) used to run on every link just to share labels. Now the Interior
Gateway Protocol (IGP) does that job itself. In this module the IGP is Intermediate System to
Intermediate System (IS-IS). It floods Segment Identifiers (SIDs) in its own link-state database,
next to the routes.

**The story so far.** `srmpls-primer` tells why segment routing was proposed in 2013, by whom, and
what its requirements asked for. This lesson picks up one of those requirements: keep the MPLS data
plane exactly as it was.

**Where this part came from.** That requirement is why a segment is an ordinary MPLS label, and
"Why a segment is an ordinary label" in the first Part tells how the standards kept to it: Request for Comments (RFC) 8402
(July 2018) for the architecture, RFC 8660 (December 2019) for the labels. The IS-IS encodings this
lesson takes apart were published the same month, as RFC 8667. Three smaller
pieces of history sit in "Going deeper" folds next to the mechanisms they explain: why the Traffic
Class field was called "experimental", how Explicit-Null was allowed anywhere in the stack, and which
way the tie-breaker for a label collision first pointed.

**Where this lesson fits.** This is the second lesson of the segment routing module, after
`srmpls-primer`. It covers four things the first series of labs builds on: the header on the wire,
the label arithmetic, how IS-IS encodes it all, and what goes wrong. The labs that follow are
`srmpls-segment-routing-srgb-adj-sids`, `srmpls-segment-routing-prefix-node-sids` and
`srmpls-segment-routing-php-flags`.

## Before you start

This lesson assumes:

- **The first lesson of this module, Segment routing basics:** what a segment is, the difference between a prefix SID and an adjacency SID, and why the last label is popped one hop early.
- **MPLS forwarding:** a label is pushed at the edge, swapped in the core and popped near the far end. The MPLS module teaches this.
- **IS-IS:** each router floods a link-state packet, and every router computes shortest paths from the same database.

## The MPLS shim header and label stack

Before a router can follow a segment list, the packet needs a place to carry it. In SR-MPLS, each
segment is a 20-bit MPLS label. The label sits in a 4-byte **shim header**, inserted between the
Ethernet header and the Internet Protocol (IP) header. The layout comes from Request for Comments
(RFC) 3032.

```figure
type: header
title: MPLS shim header, one label stack entry
note: "Layout from RFC 3032 §2.1. TC renamed by RFC 5462."
fields:
  - {name: Label, bits: 20, highlight: true, about: "The segment. 0-15 are reserved; Prefix-SIDs come from the block a router sets aside for global labels (SRGB)"}
  - {name: Traffic Class, short: TC, bits: 3, about: "Queueing priority, formerly the EXP bits"}
  - {name: Bottom of Stack, short: S, bits: 1, about: "1 on the last label before the IP packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Decremented at each MPLS hop"}
```

Every field in those 32 bits has a specific job on every hop:

- **Label (20 bits):** The segment identifier, a number from `0` to `1,048,575`. Values `0` through `15` are reserved by the Internet Engineering Task Force (IETF) for special meanings such as Explicit-Null (`0` for IP version 4, `2` for IP version 6) and Implicit-Null (`3`).
- **Traffic Class (TC, 3 bits):** Formerly called Experimental (EXP) bits, and the packet captures in these labs still print the old name, Exp. Routers map Differentiated Services Code Point (DSCP) priorities into these 3 bits so core queues can treat voice or trading traffic ahead of bulk transfers without inspecting the inner IP header.
- **Bottom of Stack (S, 1 bit):** Set to `1` on the last (deepest) label before the IP payload, and `0` on every label above it. When a router pops a label with `S=0`, it knows another MPLS label follows; when it pops a label with `S=1`, it knows the next byte is the IP header.
- **Time to Live (TTL, 8 bits):** Decremented by 1 at each MPLS hop, just like IP TTL, to prevent packets from looping forever during a routing fault.

A **label stack** is simply two or more 4-byte shim headers placed back to back. To forward a packet,
a router looks only at the **top** (outermost) label. Each label adds 4 bytes to the frame. So a two-label
stack adds 8 bytes, and the largest IP packet a link can carry (its Maximum Transmission Unit, MTU)
shrinks by 8 bytes.

Two choices in this header look odd at first:

- **Why nothing in the label says what the packet is.** There is no "protocol" field. The router that pops the last label must be able to tell from the label's *value*, possibly with the help of the header that follows ([RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2)). The standard's rule is that a label is used only for one kind of payload, or for a set of kinds that can be told apart by looking at the header, so the popping router can tell. It keeps the header at 4 bytes, but it leaves routers in the middle guessing, which matters later for load sharing.
- **Why label 3 has a number at all.** It never appears in a packet. It's reserved so that a label protocol has a value to send when it means "pop" ([RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1)).

### Why a segment is an ordinary label

When operators and vendors wrote down what segment routing had to do, in RFC 7855 (May 2016), one requirement was about the routers already in their cores: the architecture should use the existing MPLS data plane without any modification. A new packet format would have meant changing how every router forwards. The charter of the IETF group behind the work, Source Packet Routing in Networking (SPRING), had already said it should avoid data plane changes that would make existing data planes incompatible with existing deployments ([charter](https://datatracker.ietf.org/doc/charter-ietf-spring/01/)), and the requirements added that there must be no flag day: a network has to be able to move router by router.

The architecture kept to that. RFC 8402 (July 2018) says segment routing applies to MPLS with no change to the forwarding plane. RFC 8660 (December 2019) spells out the decision: **a segment is an MPLS label, and a list of segments is a stack of labels.** A core router switching label `16005` can't tell whether the Label Distribution Protocol (LDP) or IS-IS taught it that label. Only the control plane is new: the labels arrive in IS-IS as indexes into a block of labels, which the next sections explain. RFC 8402 recommends the same block on every router where possible, so the same label means the same segment at each node.

This was possible because MPLS never tied itself to one way of handing out labels. Its architecture allows several label protocols, and segment routing simply adds the IGP to the list ([RFC 8660 §2](https://www.rfc-editor.org/rfc/rfc8660.html#section-2)). It also means the two can live side by side. Each one gets its own labels from the router's label manager, so LDP and segment routing can run on the same router without noticing each other, "ships in the night" as the interworking document puts it ([RFC 8661 §2](https://www.rfc-editor.org/rfc/rfc8661.html#section-2)).

The choice has a price too. An MPLS label is only 20 bits, and every extra instruction is 4 more bytes in every packet. A path with many forced turns makes a tall stack, and a router can only push so many labels.

```show
title: "Same shim, same swap, a different teacher"
text: Step through one router learning a label for r5 from LDP, then from IS-IS with segment routing, and forwarding it the same way.
simplifies: "Three routers; the LDP label 24005 is an example, and 16005 is r5's index 5 in a block starting at 16000. Sessions, Hellos and flooding are not shown."
stage:
  nodes:
    r1: {at: [60, 120], label: "r1"}
    r2: {at: [300, 120], label: "r2"}
    r5: {at: [540, 120], label: "r5 (10.255.0.5)"}
  links: [r1-r2, r2-r5]
tables:
  "r2's label table for r5":
    columns: [learned from, in, out]
    rows: []
simulate:
  - caption: "With LDP, r2 picks a label of its own for r5, 24005, and tells r1 over an LDP session."
    send: [{from: r2, to: r1, label: "LDP: 10.255.0.5 → 24005", color: "#868e96"}]
    tables: {"r2's label table for r5": {set: [["LDP", "24005", "pop (r5 asked for implicit null)"]]}}
  - caption: "r1 pushes 24005 into a 4-byte shim and r2 forwards on it. This is the MPLS data plane that RFC 7855 said segment routing should use without any modification."
    send: [{path: [r1, r2], label: "[24005]", color: "#1c7ed6"}]
  - caption: "With segment routing, r5's IS-IS advertisement carries its Prefix-SID index 5. Every router adds it to the start of its block: label 16005, the same on every router."
    send: [{path: [r5, r2, r1], label: "IS-IS: 10.255.0.5, index 5", color: "#2b8a3e"}]
    tables: {"r2's label table for r5": {set: [["IS-IS (SR)", "16005", "pop (r5 asked for implicit null)"]]}}
  - caption: "r1 pushes 16005 into the same shim and r2 forwards it the same way. Only who taught the label changed; the forwarding that RFC 7855 wanted left alone stayed exactly as it was."
    send: [{path: [r1, r2], label: "[16005]", color: "#2b8a3e"}]
```

<details class="deeper"><summary>Going deeper: reserved labels, how a router knows a frame is MPLS, and TTL modes</summary>

**How the receiver knows.** Nothing in the shim says "I am MPLS". The Ethernet header does: EtherType
`0x8847` means an MPLS unicast frame follows (RFC 3032 §5) (`0x0800` would be IPv4). In a capture, the line
`MPLS Label: 16005, Exp: 0, S: 1, TTL: 63` sits between Ethernet and IPv4 for exactly that reason.
After the last label (S=1), the router that pops it knows the payload from the label's own meaning, as
described above. A router in the *middle* doesn't have that knowledge. When it wants to share load
over equal paths by IP address, it guesses from the first four bits of what follows:
`4` for IPv4, `6` for IPv6. RFC 4928 describes what that guess does to non-IP payloads such as
pseudowires: their flows can be hashed as if they were IP, and arrive out of order.

**Reserved labels you will meet** (RFC 3032 §2.1, registry updated by RFC 7274):

| Label | Name | What it does |
|---|---|---|
| 0 | IPv4 Explicit Null | "Pop me, then route the IPv4 packet underneath", but keeps the TC bits on the last hop |
| 1 | Router Alert | Hand the packet to a local software module on the router before forwarding it |
| 2 | IPv6 Explicit Null | Same as 0, for IPv6 |
| 3 | Implicit Null | Never sent on the wire: a router that advertises it asks its upstream neighbor to pop |
| 7 | Entropy Label Indicator | The next label is an entropy label for load balancing (RFC 6790 §3) |
| 13 | Generic Associated Channel Label | A management and diagnostics channel follows (RFC 5586) |

**TTL modes** (RFC 3443). In **uniform** mode, the ingress copies the IP TTL into the
label and the egress copies the label TTL back, so `traceroute` shows every core hop. In **pipe**
mode the ingress writes a configured value into the label and the IP
TTL drops by two in total, once at the ingress and once at the egress, however many routers lie in
between, so the core is invisible to customers. The Linux kernel, and so FRRouting (FRR), propagates TTL (uniform mode)
by default; the sysctl `net.mpls.ip_ttl_propagate` turns it off.

**Why TTL needed its own document.** The original header specification didn't say what happens to
the TTL when the hop before the last pops the label
([RFC 3443 §2.1](https://www.rfc-editor.org/rfc/rfc3443.html#section-2.1)). RFC 3443 settled it. In uniform mode the
total count is the same whether the label is popped one hop early or at the end.

</details>

<details class="deeper"><summary>Going deeper: why the Traffic Class was called "experimental"</summary>

**Why the Traffic Class was called "experimental".** Its designers meant it for class of service from the start, and early drafts even named it so. But they hadn't agreed on how to use it when the header was published in 2001, so it went out as "Exp". Other standards bodies then took the name literally and planned other uses for the bits. The IETF renamed the field in 2009 to end the confusion ([RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)).

</details>

Step through a two-label stack crossing the core: only the top label is read, the `S` bit marks the last label, and by RFC 3032 every hop costs one TTL. Linux, which runs these labs, skips the cost at a pop that leaves another label on top (step 2).

```show
title: A label stack, top label first
text: Step through r1 pushing two labels and the core reading only the outer one.
simplifies: Every router uses the same label block, 16000–23999 (the next section explains it), and an inner IP TTL of 64. Traffic Class bits are not shown; the TTL is copied into the label at the push.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
    h2: {at: [880, 140], kind: host}
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5, r5-h2]
tables:
  "Label stack on the wire":
    columns: [entry, label, S, TTL]
    rows: []
simulate:
  - caption: h1's IP packet arrives at r1 with TTL 64. r1 decrements it to 63 and pushes two shim headers, 8 extra bytes. Only the bottom one, 16005, has S=1.
    send: [{from: h1, to: r1, label: "IP TTL 64", color: "#e8590c"}]
    tables: {"Label stack on the wire": {set: [[top, "16003", "0", "63"], [bottom, "16005", "1", "63"]]}}
  - caption: r2 looks only at the top label, 16003. r2 is the hop before r3, so it pops 16003. S was 0, so r2 knows another label follows rather than an IP header. RFC 3032 §2.4.2 has r2 write its outgoing TTL, 62, into 16005. Linux leaves 16005 at 63, so a capture in these labs shows 63 here.
    send: [{path: [r1, r2, r3], label: "16005 (S=1)", color: "#e8590c"}]
    tables: {"Label stack on the wire": {del: [top], set: [[bottom, "16005", "1", "62"]]}}
  - caption: r3 now reads 16005, decrements the TTL and, as the hop before r5, pops it. S was 1, so what follows is the IP header.
    send: [{path: [r3, r5, h2], label: "IP", color: "#e8590c"}]
    tables: {"Label stack on the wire": {del: [bottom]}}
```

```quiz
question: "r2 pops a label whose Bottom of Stack bit is 0. What does r2 know about what is underneath?"
choices:
  - text: "Another MPLS label follows"
    correct: true
    why: "S=0 means this was not the last label. Only the deepest label, sitting directly above the IP header, has S=1."
  - text: "The IP header follows"
    why: "That is what S=1 says. With S=0 there is at least one more 4-byte label below."
  - text: "Nothing: the S bit only matters at the egress router"
    why: "Every router that pops a label uses S to know whether it is now looking at a label or an IP header."
```

```quiz
question: "r1 pushes a three-label stack onto a 1500-byte IP packet. How big is the MPLS payload now?"
choices:
  - text: "1512 bytes: each label adds 4 bytes"
    correct: true
    why: "Each shim header is 32 bits. Three labels add 12 bytes, so links need room for them or large packets are dropped or fragmented."
  - text: "1500 bytes: labels fit in the Ethernet header"
    why: "The shim sits between the Ethernet and IP headers and adds 4 bytes per label."
  - text: "1503 bytes: one byte per label"
    why: "A label stack entry is 4 bytes: 20-bit label, 3-bit TC, 1-bit S and 8-bit TTL."
```

## Global and local segments: the SRGB and the SRLB

SR-MPLS divides all segments into two scopes (RFC 8402 §3–§4):

- **Global segments** mean the same thing on every router in the domain. A **Prefix-SID** (and its `/32` loopback special case, a **Node-SID**) says: "forward this packet along the Equal-Cost Multi-Path (ECMP)-aware shortest path to this prefix."
- **Local segments** have meaning only on the single router that advertised them. An **Adjacency-SID (Adj-SID)** says: "pop this label and transmit the packet out of this exact link to this specific neighbor, ignoring the shortest-path tree."

A global segment must be understood everywhere. So each router advertises a **Segment Routing
Global Block (SRGB)**: a range of MPLS labels set aside for global SIDs, such as `16000–23999`
(base `16000`, size `8000`). A Prefix-SID is not advertised as a raw label. It is advertised as a
zero-based **index**, and every router computes its own labels from it (RFC 8660 §2.4):

- **Incoming label on router R** = `SRGB_base(R) + index`
- **Outgoing label toward next hop** = `SRGB_base(next hop) + index`

### Why an index, and why the block belongs to each router

An early draft, in March 2013, had no index. Every router had to be configured with the very same
block, for example labels 64 to 5000, and a node's segment was simply a number from it. The block was
never advertised, because everyone was assumed to know it
([March 2013 draft §1 and §5.1](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)).

It was simple, but it asked every router in the network to keep the same labels free.
MPLS labels had never worked that way: each router manages its own. In October 2013 the
authors gave the reason for changing it. An index fits the MPLS architecture, because the real label
can then be assigned by a local process on each router, as with other label protocols
([draft-filsfils-spring-segment-routing-mpls-00 §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt)).
What's shared across the network is a small number. What's local is where that number lands.

That's why the final architecture calls the SRGB a *local property of a node*
([RFC 8402 §2](https://www.rfc-editor.org/rfc/rfc8402.html#section-2)), and why each router floods its own base. The design
buys freedom: a router whose labels around 16000 are taken can use another block and still take part.
It costs a sum on every hop, and one more thing to look up when you read a capture.

A label can still be advertised directly instead of an index. The standard allows that only as a local
value, never as a global one
([RFC 8667 §2.1.1.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.1.1)). That's how adjacency labels travel.

### Worked example: uniform vs non-uniform SRGB

Suppose router `r5` advertises loopback `10.255.0.5/32` with Prefix-SID index `5`.

When every router shares the same **uniform SRGB** (`16000–23999`), the arithmetic is identical everywhere:

- `r1` pushes `16000 + 5 = 16005`;
- `r2` expects `16005` and swaps `16005 → 16005` toward `r3`;
- `r3`, directly attached to `r5`, pops it.

The label never changes across the core.

Now suppose during a multi-vendor migration, `r2` uses SRGB `30000–37999` while `r1` and `r3` use `16000–23999`. Forwarding still works because each router uses its next hop's SRGB base:

| Router | Local SRGB | Incoming label for index 5 | Next hop | Next hop's SRGB | Outgoing label |
|---|---|---|---|---|---|
| `r1` (ingress) | `16000–23999` | — (IP lookup) | `r2` | `30000–37999` | Push `30005` |
| `r2` (transit) | `30000–37999` | `30005` | `r3` | `16000–23999` | Swap `30005 → 16005` |
| `r3` (penultimate) | `16000–23999` | `16005` | `r5` | originator | Pop (`implicit-null`) |

Operators still use one uniform SRGB whenever they can. Seeing `16005` on every link in a packet
capture makes troubleshooting much easier. Traffic Engineering (TE) segment lists also stay
portable from router to router.

There's one place where different blocks do more than annoy you. An **anycast** segment is one SID
shared by several routers, and the packet goes to whichever is closest. Suppose those routers use
different SRGBs and the stack has another global label below the anycast one. The sender must write that second label
for the router that will read it, but it can't know which one that will be. The label may then be
wrong, and the packet misrouted, possibly into another customer's Virtual Private Network (VPN). RFC 8402 spends a section on this case and
on what an operator has to do about it ([§3.3.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.3.1)).

Here is the non-uniform table played out hop by hop. Each router computes the outgoing label from its next hop's SRGB base.

```show
title: Index 5 across a non-uniform SRGB
text: Step through r5's index 5 when r2's SRGB starts at 30000.
simplifies: The same network as the table above; only the label arithmetic is shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: {at: [180, 140], label: SRGB 16000}
    r2: {at: [360, 40], label: SRGB 30000}
    r3: {at: [560, 40], label: SRGB 16000}
    r4: [460, 240]
    r5: [720, 140]
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "Index 5 (r5) at each hop":
    columns: [router, ingress label, computed as, egress label]
    rows: []
simulate:
  - caption: r1's next hop toward r5 is r2. r1 adds index 5 to r2's base, 30000, and pushes 30005.
    send: [{path: [h1, r1, r2], label: "30005", color: "#e8590c"}]
    tables: {"Index 5 (r5) at each hop": {set: [[r1, "(IP)", "30000 + 5", "30005"]]}}
  - caption: r2 expects 30005, its own base plus 5. Its next hop, r3, uses base 16000, so r2 swaps 30005 for 16005.
    send: [{path: [r2, r3], label: "16005", color: "#e8590c"}]
    tables: {"Index 5 (r5) at each hop": {set: [[r2, "30005", "16000 + 5", "16005"]]}}
  - caption: r3 receives 16005, its own base plus 5. It is the hop before r5, so it pops the label and r5 gets plain IP.
    send: [{path: [r3, r5], label: "IP", color: "#e8590c"}]
    tables: {"Index 5 (r5) at each hop": {set: [[r3, "16005", "PHP", "pop"]]}}
```
```show
title: "The non-uniform table, measured"
text: "A throwaway run of srmpls-segment-routing-prefix-node-sids with r2's SRGB changed to 30000–37999. These are the label table lines for index 5 (r5) on the three routers of the path."
scene:
  type: table
  from: "throwaway run of srmpls-segment-routing-prefix-node-sids, r2 SRGB 30000, show mpls table on r1–r3"
simplifies: "Only the line for r5's loopback is shown from each table. h1's ping to h2 still worked."
tables:
  "label for 10.255.0.5/32":
    columns: [router, SRGB, in label, out label, next hop]
    rows:
      - [r1, "16000–23999", "16005", "30005", "10.0.1.1 (r2)"]
      - [r2, "30000–37999", "30005", "16005", "10.0.3.1 (r3)"]
      - [r3, "16000–23999", "16005", "implicit-null", "10.0.4.1 (r5)"]
simulate:
  - caption: "r1's next hop is r2, so r1 sends r2's base plus 5: out label 30005, not 16005."
    mark: {"label for 10.255.0.5/32": {r1: {out label: warn}}}
  - caption: "r2 owns 30000–37999, so 30005 is its own in label. Its next hop r3 uses 16000, so it swaps to 16005."
    mark: {"label for 10.255.0.5/32": {r2: {in label: ok, out label: info}}}
  - caption: "r3 is the hop before r5 and the Prefix-SID asked for PHP, so it pops (implicit null). r5 gets plain IP."
    mark: {"label for 10.255.0.5/32": {r3: {out label: ok}}}
```


```quiz
question: "r1 uses SRGB 16000–23999, r2 uses 30000–37999. Which label does r2 expect for index 5, and why?"
choices:
  - text: "30005, because a router's incoming label is its own SRGB base plus the index"
    correct: true
    why: "r2 installed 30005 in its label table from its own base. That is why r1 must compute the label from r2's base, not its own."
  - text: "16005, because r1 pushed it"
    why: "r1 does not push 16005 here: it computes the outgoing label from its next hop's base and pushes 30005."
  - text: "5, the index itself"
    why: "The index is never sent as a label; it is always added to a base."
```

Local segments live outside the SRGB. Routers reserve a **Segment Routing Local Block (SRLB)**,
for example `15000–15999`, for local SIDs such as Adj-SIDs.

Why tell the whole network about a block that only one router uses? Because something outside the
router may want a label from it. A controller or an application can ask the router to set up
a particular local SID, so it needs to know which numbers it may ask for
([RFC 8667 §3.3](https://www.rfc-editor.org/rfc/rfc8667.html#section-3.3)). The same section warns that every label taken
should be reported back, or two controllers could pick the same one. In IS-IS nobody does arithmetic with the
SRLB: a local SID is advertised as the exact label, never as an index. A router may also take Adj-SIDs from
labels outside the block, without advertising that range.

Two neighbors `r1` and `r2` can both use label `15000` for their own
Adj-SIDs with no conflict. `r1` only looks up `15000` when a packet arrives at `r1` with `15000` on
top.

### What an adjacency segment buys, and why it stays local

A Prefix-SID says where to go and leaves the links to the shortest path. An Adj-SID overrides that
choice. Without it, a link that no shortest path uses could never be chosen. RFC 8402 calls it key
to proving that any path can be written as a list of segments
([§3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4)).

The standard also allows an Adj-SID to be *global*. That would shorten the stack: you
wouldn't need the owner's Node-SID first. But every router in the area would then need a table entry for
that link. Local is the
recommended default, and the cost is one more label in the packet.

Two more choices trip people up in practice:

- **Protected or not.** If the link dies, should the packet be saved by a detour, or dropped? Fast reroute suits most traffic. But a flow that must stay on that exact link, or off some other one, may prefer to be dropped. RFC 8402 calls protection a policy decision, and RFC 8667 lets a router allocate more than one Adj-SID to an adjacency, so it can advertise one of each kind and the sender picks.
- **Persistent or not.** If a label is given to a different link after a restart, a stored stack quietly sends traffic the wrong way. RFC 8402 names that as the reason persistence matters: it keeps an SR Policy (a segment list stored on the ingress router, covered in a later lesson) from misforwarding after an Adj-SID is reassigned ([§3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4)).

<details class="deeper"><summary>Going deeper: where labels come from on a real router</summary>

The plain idea: a router's 1,048,576 labels are a shared pool, and every protocol that hands out
labels (LDP, segment routing, Border Gateway Protocol (BGP) for Virtual Private Networks (VPNs), static entries) must get its numbers from one label
manager so two of them never reuse a value.

- **FRR**: `zebra` runs the label manager. `isisd` reserves the SRGB (default `16000–23999`) and the
  SRLB (default `15000–15999`) from it, and allocates Adj-SIDs from the SRLB: that is why the labs
  show Adj-SIDs `15000` and `15001`. Other label users, such as BGP VPN
  routes and LDP, ask the same label manager for their labels. The kernel's MPLS table
  (`ip -f mpls route`) is where they land, and the sysctl `net.mpls.platform_labels` sets how many
  entries that table has.
- **SR Linux** (for comparison; this module's labs run FRR): label blocks are named static and
  dynamic label ranges under `system mpls label-ranges`. The SRGB points at a static range; dynamic
  Adj-SIDs come from a dedicated dynamic range (the dynamic SRLB), and a static SRLB can point at a
  static range. Everything references ranges by name, so an SRGB is only as big as the range it
  points at.

An SRGB descriptor is just "base and size". RFC 8667 §3.1 lets a router advertise several
descriptors, which are joined end to end: with `16000+8000` and `40000+1000`, index 8000 maps to
label 40000. Reordering the descriptors renumbers every label, so the RFC says to add new blocks at
the end. The danger is real while the change floods: some routers use the old order and some the new, so
labels point at the wrong place until all agree.

</details>

## The three data-plane operations

RFC 8402 defines three abstract segment operations. RFC 8660 §2.7 maps each one to an action in
the router's label table, the MPLS Label Forwarding Information Base (LFIB):

1. **Push:** The ingress Label Edge Router (LER) adds one or more labels to an IP packet, or to an
   already-labeled packet. In a **BGP-free core**, the core routers carry no customer routes
   from the Border Gateway Protocol (BGP). There the edge router resolves a BGP route's next
   hop (such as `10.255.0.5`) to its IGP Prefix-SID. It pushes `16005` onto every customer IP packet.
2. **Continue:** A transit Label Switching Router (LSR) looks up the top label in its LFIB. It swaps
   it for the next hop's label for the same segment (`16005 → 16005` under a uniform SRGB). The
   active segment is not finished yet.
3. **Next:** The active segment is complete, so the router pops the top label. That exposes the next
   SID in the stack (`S=0`) or the inner IP header (`S=1`). Every Adj-SID does `Next`: pop, and send
   out that exact interface. A Prefix-SID does `Next` at the penultimate hop. With Penultimate Hop
   Popping (PHP) turned off, it does it at the egress router instead.

```mermaid
flowchart LR
  H1["h1: IPv4"] --> R1["r1: PUSH 16005"]
  R1 --> R2["r2: CONTINUE<br/>16005 → 16005"]
  R2 --> R3["r3: NEXT<br/>POP (PHP)"]
  R3 --> R5["r5: IPv4 lookup"]
  R5 --> H2["h2: IPv4"]
```

Watch two different labels at once: a stack with r3's Node-SID on top of r5's, so the push, continue and next operations all appear.

```show
title: Push, continue and next
text: Step through the stack 16003 · 16005 from r1, with the abstract operation at every router.
simplifies: Uniform SRGB 16000–23999, with penultimate hop popping. TTL and TC are not shown.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: [360, 40]
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "Operations":
    columns: [router, ingress top label, operation, LFIB action]
    rows: []
simulate:
  - caption: r1, the ingress Label Edge Router, pushes two segments, r3 then r5.
    send: [{path: [h1, r1, r2], label: "16003 · 16005", color: "#e8590c"}]
    tables: {"Operations": {set: [[r1, "(IP)", push, "push 16003, 16005"]]}}
  - caption: At r2 the active segment is r3's Node-SID. r2 is the hop before r3, so that segment is finished there; r2 pops it, exposing 16005.
    send: [{path: [r2, r3], label: "16005", color: "#e8590c"}]
    tables: {"Operations": {set: [[r2, "16003", next, "pop (PHP)"]]}}
  - caption: Had the stack been for a router further away, r2 would have used continue, a swap to the same label. Here r3 pops 16005, the hop before r5, so r5 does one IP lookup.
    send: [{path: [r3, r5], label: "IP", color: "#e8590c"}]
    tables: {"Operations": {set: [[r3, "16005", next, "pop (PHP)"]]}}
```

```quiz
question: "A packet arrives at r2 with 16005 on top and r2 is two hops away from r5. Which operation does r2 perform?"
choices:
  - text: "Continue: swap 16005 for the next hop's label for index 5"
    correct: true
    why: "The segment to r5 isn't finished at r2, so it continues: with a uniform SRGB the label stays 16005."
  - text: "Next: pop the label"
    why: "Next means the active segment is complete. Only the hop before r5 (with PHP) or r5 itself finishes it."
  - text: "Push: add r5's label again"
    why: "Push happens at the ingress router or a headend adding segments; a transit router acts on the existing top label."
```

## How IS-IS carries SR-MPLS

IS-IS describes everything in Type-Length-Value (TLV) blocks. SR-MPLS adds sub-TLVs inside three
existing TLVs of the Link State Protocol Data Unit (LSP), the packet each router floods (RFC 8667).
Routes and labels ride in the same LSP. So there is no second protocol, and no race between the
IGP and the labels when a link flaps.

```figure
type: header
title: IS-IS Prefix-SID sub-TLV 3
note: "Layout from RFC 8667 §2.1."
fields:
  - {name: Type, bits: 8, value: 3, about: "3 means Prefix-SID"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Re-advertisement, short: R, bits: 1, about: "Set when the prefix was leaked or redistributed"}
  - {name: Node-SID, short: N, bits: 1, highlight: true, about: "Set when the SID identifies the router itself"}
  - {name: No-PHP, short: P, bits: 1, about: "Set to ask the penultimate hop not to pop the label"}
  - {name: Explicit-Null, short: E, bits: 1, about: "Set to ask for an explicit-null label instead of a pop"}
  - {name: Value, short: V, bits: 1, about: "Set when the SID is a value, not an index"}
  - {name: Local, short: L, bits: 1, about: "Set when the SID has local meaning only"}
  - {name: Reserved flags, short: Rsv, bits: 2, about: "Sent as zero"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 means plain shortest path first"}
  - {name: SID/Index, bits: 32, highlight: true, about: "With V and L clear, an index added to the SRGB base (a 3-byte label otherwise)"}
```

| IS-IS TLV | Sub-TLV | RFC 8667 | Key fields and purpose |
|---|---|---|---|
| TLV 242 (Router Capability) | Sub-TLV 2 (SR-Capabilities) | §3.1 | Flags (`I`: MPLS IPv4, `V`: MPLS IPv6) followed by one or more SRGB descriptors, each encoded as a 3-byte **Range** and a nested SID/Label sub-TLV holding the **Base** |
| TLV 242 (Router Capability) | Sub-TLV 19 (SR-Algorithm) | §3.2 | List of 1-byte algorithm IDs the router supports (`0` = standard Shortest Path First, SPF; `128–255` = Flexible Algorithm) |
| TLV 242 (Router Capability) | Sub-TLV 22 (SR Local Block) | §3.3 | Local label block (`Range` + `Base`) reserved for local SIDs |
| TLV 22 (Extended IS Reachability) | Sub-TLV 31 (Adj-SID) | §2.2.1 | 8-bit Flags (`F`, `B`, `V`, `L`, `S`, `P`), 8-bit Weight, and 20-bit local label (3 bytes when `V=1, L=1`) |
| TLV 135 (Extended IP Reachability) | Sub-TLV 3 (Prefix-SID) | §2.1 | 8-bit Flags (`R`, `N`, `P`, `E`, `V`, `L`), 8-bit Algorithm, and 4-byte index (`V=0, L=0`) or 3-byte label (`V=1, L=1`) |

### Why the extensions look the way they do

**Why sub-TLVs, and no new kind of packet.** IS-IS was built to grow this way. A router that
doesn't know a sub-TLV must skip it and carry on
([RFC 5305 §2](https://www.rfc-editor.org/rfc/rfc5305.html#section-2)), so a network can switch segment routing on one router
at a time. The Prefix-SID hangs on the prefix it belongs to and the Adj-SID on its link. If the prefix or
the link goes away, its SID goes with it, and there is no separate cleanup to forget. The
router-wide facts, such as the SRGB, go in the Router Capability TLV and stay within one IS-IS level
([RFC 8667 §3.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-3.1)).

**Why the router lists its algorithms.** A SID can follow a path rule other than the plain
shortest path, so others must know which rules a router supports. If a router leaves the
algorithm list out, everyone assumes it supports algorithm 0 only
([RFC 8667 §3.2](https://www.rfc-editor.org/rfc/rfc8667.html#section-3.2)).

**What it cost.** IS-IS updates now program the label tables as well as the routes, so a wrong or forged update can misroute labeled traffic. RFC 8667 warns that such trouble may be
harder to spot in MPLS than in plain IP, and points to IS-IS's existing authentication
([§5](https://www.rfc-editor.org/rfc/rfc8667.html#section-5)).

Watch r5's SR state flood. The prefix and its SID travel in the same LSP, so no router can learn one without the other.

```show
title: r5's LSP carries its SRGB, Adj-SIDs and Prefix-SID
text: "A throwaway run of srmpls-segment-routing-prefix-node-sids: r5's own LSP, show isis database detail r5.00-00, as the nesting it describes. Step through what each part tells r1."
scene:
  type: tree
  from: "throwaway run of srmpls-segment-routing-prefix-node-sids, show isis database detail r5.00-00"
  nodes:
    - {id: lsp, label: "r5's LSP (r5.00-00)"}
    - {id: cap, parent: lsp, label: "Router Capability (242)"}
    - {id: srgb, parent: cap, label: "SRGB 16000, range 8000"}
    - {id: srlb, parent: cap, label: "SRLB 15000, range 1000"}
    - {id: n3, parent: lsp, label: "link to r3 (TLV 22)"}
    - {id: a3, parent: n3, label: "Adj-SID 15001, V L"}
    - {id: n4, parent: lsp, label: "link to r4 (TLV 22)"}
    - {id: a4, parent: n4, label: "Adj-SID 15000, V L"}
    - {id: pfx, parent: lsp, label: "10.255.0.5/32 (TLV 135)"}
    - {id: psid, parent: pfx, label: "Prefix-SID 5, N, PHP"}
simplifies: "Hostname, area, algorithm and interface-address lines are left out; TLV numbers are the standard ones (RFC 7981, RFC 5305, RFC 8667)."
simulate:
  - caption: "r5 floods one LSP. Its Router Capability says which label block r5 uses for global SIDs: base 16000, 8000 labels."
    mark: {srgb: ok}
  - caption: "Each link entry carries an Adj-SID: 15001 towards r3, 15000 towards r4. V and L: a label value that only means something on r5."
    mark: {a3: info, a4: info}
  - caption: "The loopback carries the Prefix-SID: index 5, Node flag set, and PHP (the hop before r5 pops). Every router adds 5 to its next hop's SRGB base, so on this uniform network everyone uses 16005 for r5."
    mark: {psid: ok}
```

```quiz
question: "Why is there no IGP–label synchronization problem in SR-MPLS?"
choices:
  - text: "The Prefix-SID rides in the same LSP as the prefix, so routes and labels update together"
    correct: true
    why: "A router can't have r5's route without r5's SID: both come from the same TLV 135 entry in the same LSP."
  - text: "IS-IS waits for MPLS to be ready before installing routes"
    why: "There is nothing to wait for; the label arrives with the route."
  - text: "Adj-SIDs are synchronized by a separate protocol"
    why: "There is no separate protocol: Adj-SIDs are sub-TLV 31 inside TLV 22 of the same LSP."
```

### Reading the Adj-SID flags (RFC 8667 §2.2.1)

Every Adj-SID sub-TLV carries six defined flags:

- **`F` (Address-Family):** `0` for IPv4, `1` for IPv6.
- **`B` (Backup):** `1` if the adjacency is eligible for Fast Reroute protection (for example, Topology-Independent Loop-Free Alternate, TI-LFA); `0` if unprotected.
- **`V` (Value) and `L` (Local):** Normally both set (`V=1, L=1`), meaning the SID field carries an absolute 20-bit local MPLS label rather than an index into a global block.
- **`S` (Set):** `1` if the Adj-SID refers to a set of parallel adjacencies (load-balancing across a bundle); `0` for a single link.
- **`P` (Persistent):** `1` if the label is guaranteed to stay the same across a router restart or an interface flap (typically a statically configured value); `0` if it may change, as dynamically allocated labels usually do.

The 1-byte **Weight** after the flags lets a router spread traffic unevenly across parallel
adjacencies that share an Adj-SID (`S=1`). With weights 1 and 2, the second link gets twice as many
packets as the first ([RFC 8402 §3.4.1](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4.1)).

On a broadcast segment, a router advertises only one adjacency, to the
pseudonode that stands for the whole segment. That keeps the database small, but it leaves no place to hang one
label per neighbor. So a separate **LAN-Adj-SID** sub-TLV (32) carries the
neighbor's System ID too (RFC 8667 §2.2.2).

```quiz
question: "An Adj-SID is advertised with B=1. What does that tell other routers?"
choices:
  - text: "The adjacency is eligible for fast reroute protection, so traffic on it can have a precomputed backup"
    correct: true
    why: "B is the Backup flag: the adjacency may be protected (RFC 8667 §2.2.1). TI-LFA and similar mechanisms provide the backup."
  - text: "The label is a backup label used only after failures"
    why: "The SID itself is used normally; B describes protection of the adjacency."
  - text: "The SID refers to a bundle of parallel links"
    why: "That is the S (Set) flag, not B."
```

### Reading the Prefix-SID flags (RFC 8667 §2.1.1)

Every Prefix-SID sub-TLV carries six flags:

- **`R` (Re-advertisement):** Set to `1` when a router leaks or redistributes a prefix from another IS-IS level or protocol; `0` for a locally originated prefix.
- **`N` (Node-SID):** Set to `1` when the prefix is a router's own `/32` (or `/128`) loopback identifying that node.
  - RFC 8667 §2.1.1.2 lets a router set `N` only on a local `/32` or `/128`.
  - An anycast loopback, shared by several routers, **must** leave `N` clear (`N=0`). RFC 8402 §3.3 says an anycast segment "MUST NOT reference a particular node". So path computation never assumes the prefix belongs to one router.
- **`V` (Value) and `L` (Local):** Normally both `0` (`V=0, L=0`), meaning the 4-byte field is a global index into the SRGB.
- **`P` (No-PHP) and `E` (Explicit-Null):** Control what the penultimate hop does on the final link to the prefix originator (RFC 8667 §2.1.1.3; RFC 8402 §3.1.2).

Why so many flags for one number? The standard sets the R flag for prefixes that a router did not originate but passed on: propagated between levels, leaked or redistributed. It lets a router set N only for a prefix that is local to it ([RFC 8667 §2.1.1.2](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.1.2)). The lesson's reading is that the flags keep that knowledge attached to the SID when a prefix is passed on.

```quiz
question: "Two routers, r3 and r4, both advertise an anycast loopback 10.255.0.99/32 with the same Prefix-SID. Which flag must they clear, and why?"
choices:
  - text: "N (Node-SID), because the prefix doesn't identify a single router"
    correct: true
    why: "N=1 tells path computation the prefix is one node. For an anycast prefix shared by r3 and r4 that would be wrong, so N must be 0."
  - text: "P (No-PHP), so the label is kept to the end"
    why: "P controls the last hop's pop, not whether the prefix names one router."
  - text: "L (Local), because the SID is shared"
    why: "L=1 would make it a local value; an anycast SID is still a global index, so L stays 0."
```

<details class="deeper"><summary>Going deeper: r5's SR sub-TLVs, byte by byte</summary>

Reading raw bytes once makes every decoder's output easier to trust. These are the sub-TLVs r5
would send if it switched MPLS for IPv4 only, with SRGB `16000–23999` and index `5`.

**Prefix-SID** (inside TLV 135 for `10.255.0.5/32`), 8 bytes:

```figure
type: header
title: r5's Prefix-SID sub-TLV for 10.255.0.5/32, index 5
note: "Layout from RFC 8667 §2.1."
hex: "03 06 40 00 00 00 00 05"
fields:
  - {name: Type, bits: 8, value: 3, about: "3, Prefix-SID"}
  - {name: Length, bits: 8, value: 6, about: "6: flags, algorithm and a 4-byte index"}
  - {name: Flags, bits: 8, value: "0x40", highlight: true, about: "binary 0100 0000: only N is set (R=0, N=1, P=0, E=0, V=0, L=0)"}
  - {name: Algorithm, short: Alg, bits: 8, value: 0, about: "0, plain SPF"}
  - {name: Index, bits: 32, value: 5, about: "5"}
```

**SR-Capabilities** (inside TLV 242), 11 bytes: `02 09 80 00 1F 40 01 03 00 3E 80`

| Bytes | Field | Value |
|---|---|---|
| `02 09` | Type, Length | 2, then 9 bytes follow |
| `80` | Flags | I=1: accepts SR-MPLS IPv4 on all interfaces |
| `00 1F 40` | Range | 8000 labels |
| `01 03` | SID/Label sub-TLV | type 1, length 3: a label, not an index |
| `00 3E 80` | Base | 16000 (the low 20 bits) |

FRR 10.4.1 (the version this module's labs name) always sets the V flag (MPLS for IPv6) next to I in this
SR-Capabilities byte, so a capture in the labs shows hexadecimal C0 there.

Back to the Prefix-SID: with PHP on, its flags byte stays `40`. With `P=1, E=1` (Explicit-Null) it becomes `70`: N, P and
E set. A packet decoder such as Wireshark shows the same byte as the flags value, `0x40`.

</details>

## Controlling the final hop: PHP, Explicit-Null and UHP

By default, the router one hop before the destination pops the Prefix-SID so the egress router performs a single IP lookup instead of a label pop followed by an IP lookup. That default is **Penultimate Hop Popping (PHP)**, represented in MPLS forwarding tables as `implicit-null` (reserved label `3`, which is never put on the wire).

The reason goes back to the MPLS architecture of 2001. Once the router before the last has looked up
the label, it knows the next hop, and the label has no more work to do. Left on, it would make the
egress do two lookups for one packet. Knowing that one lookup is always enough made the fast path of a
router simpler to build and its time per packet predictable. It even let the last router be one that doesn't
speak MPLS at all ([RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)).

The same section explains why the egress has to *ask*. Some hardware of the day couldn't pop a label,
so popping early couldn't be forced on everyone. LDP asks by advertising label 3. Segment routing asks with
a flag. (The lesson's reading: there is no label-distribution session on which to send a special label.)

Popping one hop early has a cost. Removing the shim header on the final link also removes its
3-bit Traffic Class field. That breaks the Pipe model of Differentiated Services (DiffServ) Quality
of Service (QoS, RFC 3270). It also takes away the label an egress router could count traffic by (the lesson's reading, not a point the standards make). The
prefix originator can override PHP by setting `P` and `E` in its Prefix-SID sub-TLV:

| `P` (No-PHP) | `E` (Explicit-Null) | Behavior on penultimate hop | Label on final link | Egress router LFIB |
|---|---|---|---|---|
| `0` | `0` (or `1`, ignored) | **PHP:** pop the label (`implicit-null`) | None (bare IP) | None needed |
| `1` | `1` | **Explicit-Null:** swap Prefix-SID → label `0` (IPv4) or `2` (IPv6) | `0` or `2` (TC bits preserved) | None needed (router pops `0`/`2` automatically) |
| `1` | `0` | **Ultimate-Hop Popping (UHP):** swap Prefix-SID → Prefix-SID | Original Node-SID (e.g., `16005`) | Must install local pop entry (`16005 → pop, IP lookup`) |

Each row exists for a reason the standard gives
([RFC 8667 §2.1.1.3](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.1.3)). PHP spares the last router work. Explicit-Null is for
an originator that wants to receive the original priority bits. And keeping the SID suits a router that isn't
the real end of the path, such as one at the border between two areas: it needs to see the label to
stitch the packet onto the next stretch.

Two things to notice in the table:

- **`E` alone does nothing.** RFC 8667 §2.1.1.3 says the `E` flag is ignored whenever `P=0`. You
  only get Explicit-Null when both `P=1` and `E=1`.
- **Explicit-Null and UHP keep different things.** Explicit-Null keeps the shim and its TC bits,
  with no per-prefix entry needed on the egress router. UHP keeps the actual SID value on the wire.
  That helps when one router advertises several SIDs (such as Algorithm 0 and a Flexible
  Algorithm) and wants egress counters per algorithm.

Label 0 or 2 may sit anywhere in the stack, so a VPN label can be *underneath* it. The first MPLS
rules didn't allow that (the fold below tells the story).

<details class="deeper"><summary>Going deeper: how Explicit-Null got its freedom</summary>

**Explicit-Null had a rough start.** The 2001 rule allowed it only at the bottom of the stack, with no reason given. But a provider that wants its own marking honored at the egress may well have a VPN label underneath the null label. In 2005 the restriction was dropped, so label 0 or 2 may now sit anywhere in the stack ([RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3)).

</details>

Whether the priority bits really arrive depends on the routers in between, because each one writes a new
label. The Linux kernel, which forwards in these labs, writes Traffic Class 0 into every label it pushes or
swaps (read from the kernel's v6.8 source; the lab image's own kernel version wasn't checked, and no marked traffic was measured). So the labs show you the label on the
last link, but not a preserved marking.

Compare the three final-hop behaviors for a packet with r5's SID arriving at r3, the penultimate hop.

```show
title: PHP, Explicit-Null and UHP on the last link
text: Step through the same packet with three settings of P and E on r5's Prefix-SID.
simplifies: Only the last link is shown, with a uniform SRGB. Label 0 is IPv4 Explicit-Null. The routers here copy the TC bits into each new label; the Linux routers in the labs write 0 instead.
stage:
  nodes:
    r2: [60, 120]
    r3: {at: [300, 120], label: penultimate}
    r5: {at: [540, 120], label: egress}
    h2: {at: [760, 120], kind: host}
  links: [r2-r3, r3-r5, r5-h2]
tables:
  "r5's Prefix-SID":
    columns: [setting, P, E, last link carries, r5 must]
    rows: []
simulate:
  - caption: P=0, so E is ignored. r3 pops 16005 (implicit-null). r5 gets bare IP and does a single lookup; the TC bits are gone.
    tables: {"r5's Prefix-SID": {set: [[PHP, "0", "0 or 1", "bare IP", "IP lookup"]]}}
    send: [{path: [r2, r3, r5, h2], label: "16005 → IP", color: "#e8590c"}]
  - caption: P=1 and E=1. r3 swaps 16005 for label 0. The TC bits survive on the last link; r5 pops label 0 automatically.
    tables: {"r5's Prefix-SID": {set: [[Explicit-Null, "1", "1", "label 0", "pop 0, IP lookup"]]}}
    send: [{path: [r2, r3, r5], label: "label 0 + IP", color: "#e8590c"}]
  - caption: P=1 and E=0, Ultimate-Hop Popping. r3 swaps 16005 for 16005, so r5 sees its own SID and needs an LFIB entry to pop it, which also gives per-SID counters.
    tables: {"r5's Prefix-SID": {set: [[UHP, "1", "0", "16005", "pop 16005, IP lookup"]]}}
    send: [{path: [r2, r3, r5], label: "16005 + IP", color: "#e8590c"}]
```

```quiz
question: "r5 advertises its Prefix-SID with P=0 and E=1. What does r3, the penultimate hop, send on the last link?"
choices:
  - text: "Bare IP: with P=0 the E flag is ignored and r3 pops the label"
    correct: true
    why: "Explicit-Null needs both P=1 and E=1. With P=0, PHP applies whatever E says."
  - text: "Label 0, because E=1 asks for Explicit-Null"
    why: "E only counts when P=1; RFC 8667 says it must be ignored otherwise."
  - text: "16005, kept to the end"
    why: "Keeping the SID is UHP, which needs P=1 and E=0."
```

```quiz
question: "The egress router r5 wants its core QoS marking (the TC bits) on the last link but no per-prefix LFIB entries. Which setting fits?"
choices:
  - text: "Explicit-Null (P=1, E=1)"
    correct: true
    why: "Label 0 carries the TC bits and r5 pops it without any per-prefix entry."
  - text: "PHP (P=0)"
    why: "PHP removes the shim, and the TC bits with it, before the last link."
  - text: "UHP (P=1, E=0)"
    why: "UHP keeps the TC bits too, but r5 then needs an LFIB entry for its own SID, which is what it wanted to avoid."
```

## Seen in a running lab

In `srmpls-segment-routing-prefix-node-sids`, once every router has its Prefix-SID, `r5`'s own
LSP carries all the pieces this lesson describes (lines trimmed):

```text
r1# show isis database detail r5.00-00
...
  Router Capability: 10.255.0.5 , D:0, S:0
    Segment Routing: I:1 V:1, Global Block Base: 16000 Range: 8000
    SR Local Block Base: 15000 Range: 1000
    SR Algorithm:
      0: SPF
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
    Adjacency-SID: 15000, Weight: 0, Flags: F:0 B:0, V:1, L:1, S:0, P:0
  Extended Reachability: 0000.0000.0004.00 (Metric: 20)
    Adjacency-SID: 15001, Weight: 0, Flags: F:0 B:0, V:1, L:1, S:0, P:0
...
  Extended IP Reachability: 10.255.0.5/32 (Metric: 10)
    Subtlvs:
      SR Prefix-SID Index: 5, Algorithm: 0, Flags: NODE PHP
```

The Router Capability TLV holds the SR-Capabilities: SRGB base `16000` with range `8000` (labels
`16000–23999`) and the SRLB `15000–15999`. Each adjacency carries a local Adj-SID with `V:1, L:1`
(a label value, locally significant), and `r5`'s two neighbors both get labels from its SRLB.
The loopback carries index `5`, not a label; `NODE` is the N flag and `PHP` means the P flag is clear,
so the hop before `r5` pops.

`r1` turns those indexes into its label table, and `r3`, the hop before `r5`, shows the pop:

```text
r1# show mpls table
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.1.1  implicit-null
 15001          SR (IS-IS)  10.0.2.1  implicit-null
 16002          SR (IS-IS)  10.0.1.1  implicit-null
 16003          SR (IS-IS)  10.0.1.1  16003
 16004          SR (IS-IS)  10.0.1.1  16004
 16005          SR (IS-IS)  10.0.1.1  16005

r3# show mpls table
...
 16005          SR (IS-IS)  10.0.4.1  implicit-null
```

Read each row as "a packet arriving with this label leaves towards this next hop with that label":

- `16005 → 16005` on `r1` is Continue, under a uniform SRGB.
- `implicit-null` (label 3) means pop. So `r3` performs Next for `r5`'s segment, and `r1` does the
  same for its direct neighbor `r2` (`16002`).
- The two `15000`-range rows are `r1`'s own Adj-SIDs: pop, and send out that link.
- There is no row for `r1`'s own index `1`. With PHP, nobody sends `r1` label `16001`.

In this run `r1`'s shortest path to `r5` (metric 40) runs through `r2`. So every outbound row
except `15001` uses `10.0.1.1`.

## What goes wrong and how you see it

Two configuration mistakes break SR-MPLS label programming across an otherwise healthy IS-IS network:

1. **Out-of-range SRGB (RFC 8660 §2.4).** Suppose `r5` advertises Node-SID index `5`, and `r2` is
   misconfigured with SRGB `16000–16003`. That range of `4` covers only indexes `0–3`. When `r1`
   computes the outgoing label toward `r2`, index `5` is out of `r2`'s range. So `r1` programs no
   outgoing MPLS label for `10.255.0.5/32`. Pings between router loopbacks still succeed, because
   the IS-IS routes are fine. But any BGP customer prefix that resolves through `10.255.0.5` loses
   its label, and the BGP-free core drops it.
2. **Incoming label collision (RFC 8660 §2.5).** Suppose two routers, `r4` and `r6`, both advertise
   Prefix-SID index `4` by mistake, for `10.255.0.4/32` and `10.255.0.6/32`. If some routers sent
   `16004` to r4 and others to r6, traffic would be misforwarded. Instead, every router runs the same
   tie-breaker (RFC 8660 §2.5.1), so **every router picks the same winning prefix**. No router
   installs an outgoing SR label for the loser (§2.6). The losing router's Node-SID vanishes from
   every forwarding table in the domain.

Both answers prefer a missing label to a wrong one. For a collision the standard says so outright: the
loser gets no outgoing label, to keep misforwarding to a minimum
([RFC 8660 §2.6](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.6)). For the first fault, RFC 8660 tells the router to look for another way before giving up: a
label from LDP for the same next hop, if there is one, or another next hop
([§2.10.1](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.10.1)).

For the second, the tie-breaker had to be one that every router works out alone and with the same result. "First
come, first served" is explicitly forbidden: the result must not depend on the order in which updates arrive, which can differ from router to router ([§2.5](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.5)). The loser isn't cut off completely. Its
route may stay in the IP table without a label.

<details class="deeper"><summary>Going deeper: sharing load over equal paths when the packet is a stack of labels</summary>

A Prefix-SID follows *all* the equal-cost shortest paths, which is something a single RSVP-TE
(Resource Reservation Protocol - Traffic Engineering) tunnel can't do. But a router that spreads traffic must keep
each flow on one path, or packets arrive out of order. So it hashes some header fields and
lets the result pick the link.

At the ingress that's easy: the packet is still plain IP. In the core it isn't. The addresses are below the stack, the
label doesn't say what's underneath, and a tall stack pushes the useful fields deeper into the packet.
Looking that deep is a challenge for some hardware ([RFC 8662 §1](https://www.rfc-editor.org/rfc/rfc8662.html#section-1)).

An **entropy label** moves the work to the ingress. The ingress knows the packet best, and usually handles less traffic than the
core, so it can afford more work per packet ([RFC 6790 §1](https://www.rfc-editor.org/rfc/rfc6790.html#section-1)). It hashes the flow once and puts the result in an extra label, announced by label 7. That label is
never used to forward; it only gives the core something to hash on.
The cost is two more labels, 8 bytes, on every packet. Segment routing makes it trickier, because the stack is
built in one go and each router can read only so deep. Where to insert the entropy label then needs its own rules, which is what RFC 8662 is about.

</details>

<details class="deeper"><summary>Going deeper: the RFC 8660 tie-breaker, step by step</summary>

The plain idea: when two things claim the same incoming label, every router sorts the claimants
the same way and keeps the first. The default order (RFC 8660 §2.5.1) is:

1. **Administrative distance.** A statically configured label outside the SRGB beats anything
   learned dynamically; by default an SR Policy's Binding SID (the label that stands for the whole policy) loses to every other kind.
2. **Forwarding Equivalence Class (FEC) type.** Prefix SIDs (type 120) beat adjacency SIDs (130),
   parallel adjacencies (140), SR Policies (150) and mirror SIDs (160).
3. **Address family.** IPv4 (100) beats IPv6 (110).
4. **Smallest encoded value.** Each prefix is encoded as (prefix length, prefix,
   routing instance, topology, algorithm), and the smallest value wins.

For `10.255.0.4/32` against `10.255.0.6/32`, everything ties until step 4: same length, and
`10.255.0.4` is the smaller address, so it keeps `16004`. RFC 8660 makes this a SHOULD and requires
operators to run the same rule on every router in a flooding domain; a vendor may use different
defaults, so a mixed network can still disagree.

**The tie-breaker changed direction.** The 2013 draft already had a tie-breaker for two routers that claim one index, but the other way round: the *highest* address won ([March 2013 draft §5.1](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt)). The final rule keeps the smallest. Neither text says why it picked that end.

</details>

```mermaid
flowchart TD
  A["Two prefixes claim index 4"] --> B["Deterministic tie-breaker<br/>(RFC 8660 §2.5.1)"]
  B --> C["Winner: 10.255.0.4/32<br/>keeps label 16004"]
  B --> D["Loser: 10.255.0.6/32<br/>label withheld domain-wide"]
```

Step through the out-of-range SRGB fault: loopback pings succeed, yet customer traffic dies.

```show
title: r2's SRGB is too small for index 5
text: Step through r1 trying to compute a label for r5 when r2's SRGB is 16000–16003.
simplifies: r1's shortest path to r5 runs through r2. BGP routes are drawn as already learned.
stage:
  nodes:
    h1: {at: [40, 140], kind: host}
    r1: [180, 140]
    r2: {at: [360, 40], label: "SRGB 16000–16003"}
    r3: [560, 40]
    r4: [460, 240]
    r5: [720, 140]
  links: [h1-r1, r1-r2, r1-r4, r2-r3, r3-r5, r4-r5]
tables:
  "r1: 10.255.0.5/32":
    columns: [field, value]
    rows:
      - [IS-IS route, "via r2"]
      - [outgoing label, "?"]
simulate:
  - caption: r1 must compute r2's base plus index 5. r2's range covers only indexes 0 to 3, so no valid label exists and r1 programs none.
    ports: {r2:r1: {text: index 5 out of range, tone: bad}}
    tables: {"r1: 10.255.0.5/32": {set: [[outgoing label, "none"]]}}
  - caption: A ping between loopbacks still works. Every core router has an IS-IS route for 10.255.0.5, so plain IP is fine.
    send: [{path: [r1, r2, r3, r5], label: "IP 10.255.0.5", color: "#e8590c"}]
  - caption: h1's packet for h2 resolves via BGP next hop 10.255.0.5, but there is no label to push. It enters the BGP-free core as plain IP, and r2 has no route for 192.168.2.10.
    send: [{path: [h1, r1, r2, r3], label: "IP 192.168.2.10", color: "#e8590c", drop: "no route at r2"}]
```

```quiz
question: "r2's SRGB is 16000–16003 and r5 has index 5. Why does `ping 10.255.0.5` succeed on r1 while h1 cannot reach h2?"
choices:
  - text: "Core routers have IS-IS routes for loopbacks, but customer traffic needs a label and r1 cannot compute one"
    correct: true
    why: "Loopback traffic routes as plain IP. Customer prefixes are only known at the edges, so without a label they are dropped in the core."
  - text: "IS-IS drops the route to r5 when the SRGB is wrong"
    why: "The IS-IS route is fine; only the label programming fails."
  - text: "r2 drops every labeled packet"
    why: "r2 forwards labels within its range normally; the problem is that r1 has no label for index 5 to push."
```

```quiz
question: "r4 and r6 both claim index 4. What do the routers do?"
choices:
  - text: "Every router runs the same tie-breaker, picks the same winning prefix, and withholds the label for the loser"
    correct: true
    why: "A deterministic rule stops some routers sending 16004 one way and others the other way, which could misforward traffic. The losing prefix loses its label domain-wide."
  - text: "Each router uses whichever advertisement it heard first"
    why: "That could make routers disagree and loop packets; RFC 8660 §2.5.1 uses a deterministic tie-breaker instead."
  - text: "Both prefixes share label 16004 with ECMP"
    why: "They are different routers, not equal paths to one prefix; sharing would send traffic to the wrong place."
```

## Summary

- A segment is an ordinary 20-bit MPLS label in a 4-byte shim header, and a segment list is a stack of labels. The forwarding plane doesn't change; only the source of the labels does.
- A Prefix-SID is advertised as an index. A router's incoming label is its own SRGB base plus the index, and its outgoing label is the next hop's base plus the index.
- With the same SRGB on every router, the label stays the same on every hop. With different blocks forwarding still works, but captures are harder to read.
- An Adj-SID is advertised as an exact label. It means one link of one router, so two routers can use the same number.
- Push adds labels, Continue swaps the top label for the next hop's label, and Next pops it.
- Prefix-SIDs and Adj-SIDs are sub-TLVs of the prefix and the link they belong to. Route and label arrive in the same LSP.
- With P clear, the penultimate hop pops the label. P and E together ask for Explicit-Null, and P alone keeps the SID to the last router.
- An index outside the next hop's SRGB gives no outgoing label, and two prefixes claiming one index leave the loser without one. Loopback pings still work while customer traffic is dropped.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Shim header | The 4 bytes between the Ethernet and IP headers: label, Traffic Class, Bottom of Stack, TTL | The MPLS shim header and label stack |
| Segment Routing Global Block (SRGB) | The label range a router sets aside for global SIDs | Global and local segments: the SRGB and the SRLB |
| Index | The zero-based number that is added to an SRGB base to get a label | Global and local segments: the SRGB and the SRLB |
| Node-SID | The Prefix-SID of a router's own loopback | Global and local segments: the SRGB and the SRLB |
| Segment Routing Local Block (SRLB) | The label range reserved for local SIDs | Global and local segments: the SRGB and the SRLB |
| Anycast segment | One SID shared by several routers; the packet goes to the closest | Global and local segments: the SRGB and the SRLB |
| Label Forwarding Information Base (LFIB) | The router's table of incoming labels and what to do with them | The three data-plane operations |
| Router Capability TLV (242) | The part of an LSP that carries the SRGB, the SRLB and the supported algorithms | How IS-IS carries SR-MPLS |
| Implicit-Null | Label 3: a request to pop, never sent in a packet | Controlling the final hop: PHP, Explicit-Null and UHP |
| Explicit-Null | Label 0 or 2 on the last link, so the Traffic Class field still reaches the egress | Controlling the final hop: PHP, Explicit-Null and UHP |
| Ultimate-Hop Popping (UHP) | The original SID stays on the last link and the egress pops it | Controlling the final hop: PHP, Explicit-Null and UHP |
| Label collision | Two prefixes claim one label; one fixed tie-breaker picks the winner | What goes wrong and how you see it |

## Check your understanding

1. Router `r1` has SRGB `16000–23999`, router `r2` has SRGB `20000–27999`, and `r5` advertises Node-SID index `5`. Which label does `r1` push onto a packet sent to `r2` for `r5`, and which label does `r2` expect to receive?

   <details class="deeper"><summary>Answer</summary>

   `r1` pushes `20005` (`SRGB_base(r2) + 5`), and `r2` expects `20005` as its incoming label. Outgoing labels are always computed from the *next hop's* SRGB base.

   </details>

2. Why can `r1` and `r2` both advertise Adjacency-SID `15000` in the same IS-IS area without causing an incoming label collision?

   <details class="deeper"><summary>Answer</summary>

   An Adjacency-SID has strictly local significance (`L=1`). Only `r1` looks up `r1`'s `15000`, and only `r2` looks up `r2`'s `15000`. Neither router ever expects the other to understand its local label.

   </details>

3. A prefix originator advertises Prefix-SID flags `P=0, E=1`. What does its penultimate hop send on the final link?

   <details class="deeper"><summary>Answer</summary>

   Bare IP (PHP). Per RFC 8667 §2.1.1.3, the `E` flag is ignored whenever `P=0`. Both `P=1` and `E=1` must be set to request Explicit-Null (label `0` for IPv4 or `2` for IPv6).

   </details>

4. Why does an out-of-range SRGB on a core router break host-to-host BGP traffic while leaving loopback-to-loopback pings working?

   <details class="deeper"><summary>Answer</summary>

   Core routers hold IS-IS routes to all loopbacks, so bare IP packets between loopbacks route normally. Core routers do not hold BGP customer prefixes, so customer traffic depends on MPLS encapsulation; when the outgoing label cannot be computed, customer packets enter the core as bare IP and are dropped.

   </details>

## Where you'll see this

- `srmpls-segment-routing-srgb-adj-sids`: IS-IS TLV 242 SR-Capabilities, SRGB `16000–23999`, SRLB, and automatic local Adj-SIDs.
- `srmpls-segment-routing-prefix-node-sids`: Prefix-SID sub-TLV 3, global Node-SID forwarding (`PUSH`, `CONTINUE`, `NEXT`), and BGP-free core traversal.
- `srmpls-segment-routing-php-flags`: overriding PHP with `explicit-null` (`P=1, E=1`) and `no-php-flag` (`P=1, E=0`).
- `srmpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 3032 §2.1, §2.4.2, §5](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): shim header fields, reserved labels 0–3, EtherType `0x8847`; the outgoing TTL goes into the top label whether labels are pushed or popped
- [RFC 7274](https://www.rfc-editor.org/rfc/rfc7274.html): special-purpose MPLS label registry; [RFC 6790 §3](https://www.rfc-editor.org/rfc/rfc6790.html#section-3): Entropy Label Indicator 7; [RFC 5586](https://www.rfc-editor.org/rfc/rfc5586.html): Generic Associated Channel Label 13
- [RFC 4928](https://www.rfc-editor.org/rfc/rfc4928.html): equal-cost multipath hashing on the first nibble after the label stack
- [RFC 3443 §3](https://www.rfc-editor.org/rfc/rfc3443.html#section-3): Uniform, Short Pipe and Pipe TTL models
- [Linux kernel: MPLS sysctls](https://docs.kernel.org/networking/mpls-sysctl.html): `platform_labels`, `ip_ttl_propagate` (default 1, Uniform model)
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): `mpls_forward()` decrements only the top label's TTL and writes nothing on a pop that exposes another label, and writes Traffic Class 0 into swapped labels; `mpls_egress()` sets the IP TTL on the last pop
- [FRR yang/frr-isisd.yang](https://github.com/FRRouting/frr/blob/master/yang/frr-isisd.yang): SRGB default 16000–23999, SRLB default 15000–15999; [FRR isisd/isis_sr.c](https://github.com/FRRouting/frr/blob/master/isisd/isis_sr.c): `sr_adj_sid_add_single()` takes Adj-SID labels from the SRLB
- [Nokia SR Linux: SR-MPLS on the default network instance](https://documentation.nokia.com/srlinux/24-3/books/segment-routing/sr-mpls-configuration-default-network-instance.html) and [SR-MPLS on the IS-IS instance](https://documentation.nokia.com/srlinux/24-7/books/segment-routing/sr-mpls-configuration-is-is-instance.html): label ranges, SRGB, dynamic and static SRLB
- [RFC 8667 §2.1, §2.1.1.2–§2.1.1.3, §2.2.1–§2.2.2, §3.1–§3.3](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1): Prefix-SID flags, N-Flag rules and the E-Flag ignored when P=0, Adj-SID and LAN-Adj-SID sub-TLVs, SR-Capabilities and multiple SRGB descriptors
- [RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16): MPLS architecture, January 2001: why penultimate hop popping exists and why the egress must ask for it
- [RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2): the popped label's value identifies the payload protocol; [RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1): how the EXP field became Traffic Class, February 2009
- [RFC 3443 §2.1](https://www.rfc-editor.org/rfc/rfc3443.html#section-2.1): TTL and penultimate hop popping
- [RFC 3270 §2.6.2](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.2): the Pipe model of DiffServ over MPLS, which works only without penultimate hop popping
- [RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3): September 2005: Explicit Null allowed anywhere in the stack, and why
- [RFC 5305 §2](https://www.rfc-editor.org/rfc/rfc5305.html#section-2): IS-IS sub-TLVs, unknown ones ignored
- [RFC 6790 §1](https://www.rfc-editor.org/rfc/rfc6790.html#section-1) and [RFC 8662 §1](https://www.rfc-editor.org/rfc/rfc8662.html#section-1): entropy labels, and entropy labels in segment routing tunnels
- [draft-previdi-filsfils-isis-segment-routing-00](https://www.ietf.org/archive/id/draft-previdi-filsfils-isis-segment-routing-00.txt): March 2013: one block on every router (§1), not advertised, highest address wins a conflict (§5.1)
- [draft-filsfils-spring-segment-routing-mpls-00 §2](https://www.ietf.org/archive/id/draft-filsfils-spring-segment-routing-mpls-00.txt): October 2013: why an indexed segment fits MPLS
- [Source Packet Routing in Networking (SPRING) charter 01](https://datatracker.ietf.org/doc/charter-ietf-spring/01/): October 2013: avoid data plane changes incompatible with existing deployments
- [RFC 8661 §2](https://www.rfc-editor.org/rfc/rfc8661.html#section-2): segment routing next to LDP on the same router
- [RFC 8402 §2, §3.1.2, §3.3.1, §3.4](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.4): SRGB as a local property, the flag for popping at the penultimate hop, anycast with different SRGBs, Adj-SID scope, protection, persistence and weight
- [RFC 8660 §2.5, §2.6, §2.10.1](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.5): deterministic collision handling; what to do when the next hop's SRGB doesn't cover the index
- [RFC 8667 §2.1.1.1, §5](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.1.1.1): December 2019 (Introduction); valid V and L combinations; security considerations
- [FRR isisd/isis_lsp.c (10.4.1)](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_lsp.c): the I and V flags are both set in SR-Capabilities
- [RFC 7855](https://www.rfc-editor.org/rfc/rfc7855.html): SPRING problem statement and requirements, May 2016: the architecture SHOULD leverage the existing MPLS data plane without any modification
- [RFC 8402 §1, §2](https://www.rfc-editor.org/rfc/rfc8402.html#section-1): July 2018: SR applies to MPLS with no change to the forwarding plane (§1); identical SRGBs strongly recommended, so the same label represents the same global segment at each node (§2)
- [RFC 8660 §2](https://www.rfc-editor.org/rfc/rfc8660.html#section-2): December 2019: SIDs instantiated as MPLS labels, the SR header as a stack of MPLS labels
- [RFC 8402 §3.3](https://www.rfc-editor.org/rfc/rfc8402.html#section-3.3): an anycast segment must not reference a particular node
- [RFC 8660 §2.4, §2.5.1, §2.6, §2.7, §2.10.2](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.4): index-to-label arithmetic, incoming label collision tie-break and its effect on outgoing labels, PUSH/CONTINUE/NEXT as MPLS operations, the outgoing label for NEXT
