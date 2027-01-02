# Penultimate Hop Popping vs Explicit Null

## Introduction

**The problem.** By default the last router but one strips the Multiprotocol Label Switching
(MPLS) label before the packet reaches its exit router. That saves the exit router a lookup, but the
label carried the provider's priority marking, and that marking goes with it. On the last link, the
one toward the customer, the exit router can no longer see how the provider marked the packet.
Explicit null is the way to keep a label on that last hop.

**Where it came from.** `mpls-primer` tells the MPLS story, and `mpls-ldp-lib-lfib` showed
penultimate hop popping at work. Why the architects made the early pop the usual case, and why they
made it something the exit router asks for rather than a rule, is in the first section of Concepts,
from the MPLS architecture itself. The history of the priority field's old name, Experimental (EXP), is in a fold in
that same section.

**Where this lab fits.** This is the third lab of the `mpls-ldp` series, after
`mpls-ldp-lib-lfib`. You switch one exit router to explicit null and compare both directions. The
next lab, `mpls-ldp-ordered-control`, changes when routers hand out labels at all.

## Before you start

- `mpls-ldp-lib-lfib`: how a packet's label is pushed, swapped and popped, how Penultimate Hop Popping (PHP) works, and the difference between the table of labels heard and the table of labels used. That lab leaves the Label Distribution Protocol (LDP) running across all four routers.
- Quality of Service (QoS) in outline: routers can put marked packets, such as voice, ahead of others in a queue.

## Scenario

LDP is now running across the entire four-router core (`pe1 — p1 — p2 — pe2`), and both edge routers advertise **Implicit Null** (Label `3`) so `p1` and `p2` strip the Multiprotocol Label Switching (MPLS) header one hop early. In this lab you switch `pe2` to **IPv4 Explicit Null** (Label `0`) so the outer MPLS header — and its Quality of Service (QoS) Traffic Class bits — survives all the way to `pe2`.

| Node | Role | Loopback (`lo`) | Core Interface |
|------|------|-----------------|----------------|
| `p2` | Penultimate Label Switching Router (LSR) for `pe2` | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress Label Edge Router (LER) | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2`, `eth2` `192.168.2.1/24` → `h2` |

`h1`, `pe1`, `p1`, and `h2` remain in place; leaving `pe1` at default PHP lets you compare both directions side by side.

## Concepts for this lab

For the full background on reserved labels and MPLS QoS, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### Why PHP erases core QoS markings

**PHP** (Request for Comments (RFC) 3031 §3.16) saves the egress router a second lookup. `p2` pops the label and sends plain Internet Protocol version 4 (IPv4) to `pe2`, so `pe2` does only an IP lookup.

**Why the last label is dropped early.** By the time p2 has decided to send the packet to pe2, the transport label has done its job. The MPLS architecture says so directly: the label "need no longer be carried" ([RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16)).

Without PHP, the egress looks up the label, finds that it is itself the end of the path, pops, and then has to look at what is underneath. RFC 3031 adds a practical reason: the fast path in a label switching product may be easier to build if one lookup per packet is always enough, since its code can be simpler and can assume a fixed time budget. A side benefit is that the egress need not even be a label switching router.

**Why it is a request and not a rule.** The same section notes that some switching hardware may not be able to pop a label, and that PHP is sometimes not wanted. The RFC adds that a penultimate router has no way of knowing it is the penultimate one unless the egress says so, so PHP is done only when the egress asks (or when the next node doesn't support MPLS). In LDP that request is the label value it advertises: implicit null means "pop it for me", and any other value means "leave a label on".

The catch: popping the shim header also throws away its 3-bit **Traffic Class (TC)** field. (RFC 3032 called it **Experimental (EXP)**; RFC 5462 renamed it. Older tools still print the old name, as the capture later in this lab does.) A provider may mark QoS in the TC bits and leave the customer's own marking, the IP Differentiated Services Code Point (DSCP), untouched. Then popping at `p2` erases the provider's marking before `pe2` sees the packet.

<details class="deeper"><summary>Going deeper: why the Traffic Class field had two names</summary>

It was meant for class of service from the start, and early drafts called it that. When RFC 3032 was published in January 2001 the exact use was still not agreed, so the three bits were labeled "experimental". Other standards groups then took the name at its word and assumed the bits were free for other purposes. L. Andersson and R. Asati's RFC 5462 renamed the field in February 2009 to state its use as traffic classification ([RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)).

</details>

**Where it hurts.** (This paragraph is the lesson's own reasoning, not a quote from a standard.) Think of the last queue before the customer, on pe2's port toward h2. That link can be the slowest on the path, and then it is where priority matters most. If the provider's marking is gone, pe2 can only go by the customer's DSCP, which may follow a different policy or no policy at all. Nothing looks broken: pings work and routes are fine. Voice just gets no priority on the one link where it needed it.

```show
title: "PHP throws away the Traffic Class with the label"
text: Simulated. Suppose the core marks voice with TC 5 in the label, and leaves the customer's DSCP alone. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: pe1 pushes label 21 for h2's network and marks the shim with TC 5, the provider's voice class. The customer's DSCP inside stays as the customer set it.
    send:
      - {from: pe1, to: p1, label: "[21 TC5] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: 21, TC: 5, S: 1, inner DSCP: "0 (customer's)"}, tag: [label, TC]}
  - caption: p1 swaps the label and keeps TC 5; its queues treat the packet as voice.
    send:
      - {from: p1, to: p2, label: "[21 TC5] IPv4", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: 21, TC: 5, S: 1}}
  - caption: pe2 advertised implicit null, so p2 pops the shim. The TC 5 marking goes with it, and pe2 can only see the customer's DSCP 0 when it queues the packet towards h2.
    send:
      - {from: p2, to: pe2, label: "IPv4, TC lost", color: "#c92a2a", pdu: {proto: IPv4, TC: "gone (shim popped)", DSCP: 0}, new: [TC]}
```

### Explicit Null (Label 0)

To keep the outer shim across the final hop, RFC 3032 §2.1 defines reserved label **0 (IPv4 Explicit Null)**, and label `2` for Internet Protocol version 6 (IPv6). Unlike implicit null (`3`), label `0` **actually goes on the wire**:

1. `pe2` advertises `exp-null` (`0`), the abbreviation FRRouting (FRR) prints for explicit null.
2. `p2` swaps to `0` and keeps the TC bits. Its Label Forwarding Information Base (LFIB) entry, the table it forwards labels with, changes from pop to swap.
3. `pe2` reads the TC, pops `0`, and forwards the IPv4 packet.

**What it buys and what it costs.** The provider's marking reaches the egress, for the price of four more bytes on the last link and a label for the egress to handle. An ordinary label would carry the marking just as well. The reserved value has one advantage: the egress knows from the number alone that it must act on whatever is underneath, with no need to search its label table ([RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3)).

**Why IPv4 and IPv6 have separate values.** A label stack has no field that names the protocol inside it. The router that pops the last label must work that out from the label value, possibly with a look at the packet's own header ([RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2)). Label 0 says "IPv4 follows", and label 2 says "IPv6 follows".

```mermaid
flowchart TD
  A["p2 receives Label 21"] --> B{"What did pe2 advertise?"}
  B -->|"imp-null (3) — PHP"| C["p2 pops header → plain IPv4 (98 B)<br/>TC bits lost before pe2"]
  B -->|"exp-null (0) — Explicit Null"| D["p2 swaps to Label 0 (102 B)<br/>TC bits reach pe2, then pe2 pops"]
```

```show
title: "Explicit null keeps the shim to the last hop"
text: Simulated with this lab's labels after Task 1.
simulate:
  - caption: pe2 first withdraws the old label 3 from every prefix at once (a wildcard withdraw), then sends a fresh Label Mapping with label 0 for each of its own prefixes. The session stays up; only the bindings change.
    send:
      - {from: pe2, to: p2, label: "Withdraw 3, Map → 0", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.4:0", FEC: 192.168.2.0/24, label: "0 (exp-null)"}, new: [label]}
  - caption: p2's LFIB entry changes from pop to "swap 21 for 0". The packet keeps a 4-byte shim, and its TC, on the last link.
    send:
      - {from: p2, to: pe2, label: "[0 TC5] IPv4", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: 0, TC: 5, S: 1, frame: 102 bytes}, tag: [label, TC]}
  - caption: pe2 reads TC 5 for its egress queueing, pops label 0 and does the IPv4 lookup itself.
    send:
      - {from: pe2, to: h2, label: "IPv4", color: "#2b8a3e", pdu: {proto: IPv4, destination: 192.168.2.10, queued as: "TC 5"}}
```

### What Linux does with label 0

Two facts about the Linux MPLS code (`net/mpls`, kernel 6.8 in this lab) shape what you will see:

- **Label 0 needs no configuration on `pe2`.** When `net.mpls.platform_labels` is set, the kernel pre-installs a route for label `0` that pops the label and hands the IPv4 packet to the loopback device, so the normal IP stack routes it (`af_mpls.c`, the "predefined labels" block). FRR only has to *advertise* `0`; nothing new appears in `pe2`'s own `ip -f mpls route`.
- **Linux always writes Traffic Class 0.** Both the ingress push (`mpls_iptunnel.c`) and every swap (`af_mpls.c`) call `mpls_entry_encode(label, ttl, 0, bos)`, and that third argument is the TC. So every capture in this lab shows `tc 0` / `Exp: 0`. The lab shows *where* the shim, and its TC field, survives; it cannot show a real voice marking. The TC 5 in the cards above is simulated for that reason.

```figure
type: stack
title: h1's echo request after Task 1, hop by hop (TTLs from a live capture)
layers:
  - {name: MPLS label, bytes: 4}
  - {name: IPv4, bytes: 20}
  - {name: ICMP echo, bytes: 64}
hops:
  - {at: "h1 → pe1", values: {IPv4: "TTL 64", ICMP echo: "request"}, drop: [MPLS label]}
  - {at: "pe1 → p1", values: {MPLS label: "21, TTL 63", IPv4: "TTL 63", ICMP echo: "request"}}
  - {at: "p1 → p2", values: {MPLS label: "21, TTL 62", IPv4: "TTL 63", ICMP echo: "request"}}
  - {at: "p2 → pe2", values: {MPLS label: "0, TTL 61", IPv4: "TTL 63", ICMP echo: "request"}}
  - {at: "pe2 → h2", values: {IPv4: "TTL 59", ICMP echo: "request"}, drop: [MPLS label]}
```

Notice that the inner IPv4 Time to Live (TTL) stays at `63` across the core: the routers only decrement the label's TTL.

When `pe2` pops label `0`, the kernel copies the label's decremented TTL (`60`) into the IPv4 header (`mpls_egress()` in `af_mpls.c`, because `net.mpls.ip_ttl_propagate` defaults to on). The IP stack then forwards the packet to `h2` and takes one more off, so `h2` receives TTL `59`.

Under PHP it received `60`: `p2` popped, and `pe2` made only the IP decrement. That second decrement is why the traceroute later in this lab grows by one hop.

<details class="deeper"><summary>Going deeper: DiffServ Pipe models, RFC 4182, and Linux TTL hops</summary>

RFC 3270 describes three ways a provider can carry its own QoS marking across the core next to the customer's. They differ in one question: at the exit, which marking picks the queue towards the customer?

| Model | At the ingress Provider Edge (PE) | Inside the core | At the egress PE | Needs the label on the last hop? |
|---|---|---|---|---|
| **Uniform** | copy DSCP into TC | queue on TC; may re-mark TC | the final marking ends up in the DSCP | no: with PHP the penultimate router writes the class into the exposed header (§2.6.3) |
| **Pipe** | set TC by provider policy | queue on TC | queue on **TC**, leave DSCP untouched | **yes**: RFC 3270 says the Pipe model "operates only without PHP" |
| **Short-Pipe** | set TC by provider policy | queue on TC | queue on the customer's **DSCP** | no: it "can also operate with PHP" |

So Explicit Null matters for the Pipe model, where the egress PE must still read the provider's TC. Short-Pipe works with PHP because the egress decision uses the inner IP header, which survives the pop.

RFC 3270 says the Pipe model suits environments where the networks on both sides of the tunnel use one common set of QoS policies, while the tunnel crosses a domain with a different set, and where the tunnel's exit interface is in the last domain it spans ([RFC 3270 §2.6.2](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.2)). The RFC says the Pipe model MUST be supported, and that Short-Pipe and Uniform MAY be.

RFC 3032 originally allowed Explicit Null only at the bottom of the label stack (`S=1`). RFC 4182 made Explicit Null legal anywhere in the stack, so it can also sit on top of an inner Layer 3 Virtual Private Network (L3VPN) service label (`S=0`).

Its author, E. Rosen, notes that RFC 3032 gave no reason for the restriction, and lists two problems it caused. A router advertising Explicit Null usually can't know whether the packets it attracts carry more than one label. And the Pipe model needs such packets: it is common for the egress to bind Explicit Null to a tunnel that carries labeled traffic. Some implementations sent the illegal packet anyway; others stripped the label and lost the marking ([RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3)).

On Linux (`mpls_router`), Explicit Null adds one extra TTL hop in `traceroute`: `pe2` decrements the MPLS TTL while popping Label `0`, and the IPv4 stack decrements IP TTL a second time.

Compare **Traceroute h1 → h2 (Explicit Null)** (6 hops) against **Traceroute h2 → h1 (PHP)** (5 hops). Also note that Linux's `net/mpls/af_mpls.c` silently drops expired MPLS frames instead of sending Internet Control Message Protocol (ICMP) Time Exceeded, so `p1` and `p2` print `*`.

</details>

## Switch pe2 to explicit null

Think of a fragile-handling sticker on the outside of a shipping crate. PHP peels off the shipping label at the last sorting hub to save time at the destination dock, accidentally tearing off the handling sticker with it. Explicit Null replaces the routing number with `0` ("deliver to this dock") while keeping the outer sticker intact until the destination reads it.

```show
title: Explicit Null (Label 0) on p2–pe2 vs PHP on p1–pe1
text: Step through a ping from h1 to h2 and its reply after Task 1. Start the card to see the real frames on p2–pe2, which now carry Label 0 instead of plain IPv4. Label numbers are from one run of the lab; yours may differ.
live: {link: "p2:eth2", filter: "mpls", label: "MPLS (Label 0)", color: "#2b8a3e"}
simulate:
  - caption: After Task 1, pe2 advertises label 0, IPv4 Explicit Null, for its LAN 192.168.2.0/24 instead of implicit null. It asks p2 to keep a label on the packet, with nothing to look up in it.
    send:
      - {from: pe2, to: p2, label: "LDP Map 192.168.2.0/24 → exp-null (0)", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, label: "0 (exp-null)"}, tag: [label]}
  - caption: The request. pe1 pushes label 21 and p1 swaps it, exactly as before.
    send:
      - {from: pe1, to: p1, label: "MPLS Label 21 (push)", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: 21, S: 1}, tag: [label]}
      - {from: p1, to: p2, label: "MPLS Label 21 (swap)", at: 0.8, color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "21 (p2's)", S: 1}, tag: [label]}
  - caption: p2 no longer pops. It swaps to label 0, so the frame on p2–pe2 still carries a shim header, and its Traffic Class bits, all the way to pe2. pe2 pops label 0 and routes the IPv4 packet.
    send:
      - {from: p2, to: pe2, label: "MPLS Label 0 (Explicit Null)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "0 (explicit null)", S: 1}, new: [label], tag: [label]}
    ports: {p2:eth2: {text: label 0, tone: ok}}
  - caption: The reply. pe2 pushes label 20 and p2 swaps it. pe1 still advertises implicit null, so p1 pops the label and sends plain IPv4 on p1–pe1, the old PHP behavior.
    send:
      - {from: pe2, to: p2, label: "MPLS Label 20 (reply push)", color: "#c2255c", pdu: {proto: MPLS + IPv4, label: 20, S: 1}, tag: [label]}
      - {from: p2, to: p1, label: "MPLS Label 20 (swap)", at: 0.8, color: "#c2255c"}
      - {from: p1, to: pe1, label: "Plain IPv4 (PHP pop)", at: 1.6, color: "#c2255c", pdu: {proto: IPv4, Source IP: 192.168.2.10, Destination IP: 192.168.1.10}}
    ports: {p1:eth1: {text: PHP, tone: info}}
```

**Predict:** You will enable Explicit Null only on `pe2`, leaving `pe1` at default PHP. Which of `p2`'s LFIB entries will change: those pointing at `pe2`, those pointing at `p1`, or all of them? And will `h2`'s reply frames on `p2–pe2` change size?

Look at the starting point first. On `p2`, `show mpls table` lists both of `pe2`'s prefixes with outbound label `implicit-null`, and the kernel's view (`ip -f mpls route` in a `p2` shell) shows what that means: no outgoing label at all.

```text
 19             LDP   10.0.3.1  implicit-null
 21             LDP   10.0.3.1  implicit-null

19 via inet 10.0.3.1 dev eth2 proto 193
21 via inet 10.0.3.1 dev eth2 proto 193
```

A Capture on `p2–pe2` agrees. `h1`'s echo request crosses that link as a plain 98-byte IPv4 frame with IP TTL `61`. `h2`'s reply goes the other way as a 102-byte MPLS frame, because `pe2` pushes label `20` for `pe1`'s local area network (LAN):

```text
aa:c1:ab:a3:e8:6d > aa:c1:ab:20:c2:4b, ethertype IPv4 (0x0800), length 98: (tos 0x0, ttl 61, ...)
    192.168.1.10 > 192.168.2.10: ICMP echo request, id 2861, seq 1, length 64
aa:c1:ab:20:c2:4b > aa:c1:ab:a3:e8:6d, ethertype MPLS unicast (0x8847), length 102: MPLS (label 20, tc 0, [S], ttl 63)
    192.168.2.10 > 192.168.1.10: ICMP echo reply, id 2861, seq 1, length 64
```

The four missing bytes are the shim header that `p2` popped, and with it the Traffic Class field. The traceroutes at this point are both 5 hops (`192.168.1.1`, `*`, `*`, `10.0.3.1`, `192.168.2.10` eastbound).

**Task 1.** Configure `pe2` to advertise IPv4 Explicit Null (`label local advertise explicit-null`) under `mpls ldp` `address-family ipv4`:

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

Inspect `p2`'s Label Information Base (LIB), every label binding it has heard, and its LFIB:

```on:p2
show mpls ldp ipv4 binding
show mpls table
```

`p2` now shows `exp-null` in its LIB and `IPv4 Explicit Null` (kernel `as to 0`) in its LFIB for `pe2`'s prefixes (`10.255.0.4/32` and `192.168.2.0/24`), while `pe1`'s prefixes still use `implicit-null` on `p1`:

```text
 Inbound Label  Type  Nexthop   Outbound Label
 ---------------------------------------------------
 16             LDP   10.0.2.0  implicit-null
 17             LDP   10.0.2.0  17
 18             LDP   10.0.2.0  implicit-null
 19             LDP   10.0.3.1  IPv4 Explicit Null
 20             LDP   10.0.2.0  19
 21             LDP   10.0.3.1  IPv4 Explicit Null
```

The binding list on `p2` shows where that came from: for every prefix `pe2` owns, the remote label from `10.255.0.4` is now `exp-null`. Only the `In Use yes` rows reach the LFIB:

```text
ipv4 10.0.3.0/31          10.255.0.4      imp-null    exp-null          no
ipv4 10.255.0.4/32        10.255.0.4      19          exp-null         yes
ipv4 172.20.20.0/24       10.255.0.4      imp-null    exp-null          no
ipv4 192.168.2.0/24       10.255.0.4      21          exp-null         yes
```

How did `p2` learn this without the session flapping? A capture of LDP (Transmission Control Protocol (TCP) port 646) on `p2–pe2` at the moment of the change shows three steps:

```show
title: "What pe2 sent when you typed explicit-null"
text: Steps from a live capture on p2:eth2 (tcp port 646). Message IDs vary per run. The LDP session stays up the whole time.
simplifies: The take-back and release for label 0 are folded into the label 3 pair, three of the four new label messages are left out, and TCP ACKs are left out.
scene:
  type: ladder
  parties: [{pe2: "pe2 (10.255.0.4:0)"}, {p2: "p2 (10.255.0.3:0)"}]
  from: "mpls-ldp-php-explicit-null, tcpdump on p2:eth2 tcp port 646"
simulate:
  - caption: "pe2 takes back its old labels (Label Withdraw), twice, each for every prefix at once (a Wildcard FEC): first label 3, then label 0. RFC 5036 §3.5.10.1: a wildcard with a label withdraws that label from every prefix."
    send:
      - {from: pe2, to: p2, label: "take back label 3 (Withdraw)", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, LDP ID: "10.255.0.4:0", FEC: "Wildcard", label: 3}, tag: [FEC, label]}
  - caption: "p2 must confirm every take-back with a Label Release (RFC 5036 §3.5.11.1), with the same wildcard and label. It has now forgotten pe2's old labels."
    send:
      - {from: p2, to: pe2, label: "confirm: label 3 gone (Release)", color: "#868e96", pdu: {proto: LDP Label Release, LDP ID: "10.255.0.3:0", FEC: "Wildcard", label: 3}}
  - caption: "pe2 sends one new label message (Label Mapping) per prefix it owns, all with label 0: 10.0.3.0/31, 10.255.0.4/32, 172.20.20.0/24 (the lab's management network) and 192.168.2.0/24."
    send:
      - {from: pe2, to: p2, label: "192.168.2.0/24 → label 0 (Mapping)", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.4:0", Message ID: "0x00000033", FEC: 192.168.2.0/24, label: 0}, new: [label]}
  - caption: "p2 uses two of the four. Its forwarding table (LFIB) now swaps to label 0 (IPv4 Explicit Null) for 10.255.0.4/32 (in 19) and 192.168.2.0/24 (in 21), so the request reaches pe2 with label 0 on top."
    mark: {p2: {text: "19, 21 → label 0", tone: ok}}
```

The decoded Mapping for `pe2`'s LAN, from that capture:

```text
LDP, Label-Space-ID: 10.255.0.4:0, pdu-length: 33
  Label Mapping Message (0x0400), length: 23, Message ID: 0x00000033
    FEC TLV (0x0100), length: 7
      Prefix FEC (0x02): IPv4 prefix 192.168.2.0/24
    Generic Label TLV (0x0200), length: 4
      Label: 0
```

```show
title: LDP on p2–pe2
text: Live. Start the card, then toggle explicit-null on pe2 (add it, or remove it with "no label local advertise explicit-null") and watch the Withdraw, Release and Mapping messages go by.
live:
  link: p2:eth2
  filter: tcp port 646
  label: "LDP"
  color: "#1c7ed6"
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

The same capture at the other links tells the rest: on `p1–p2` the request still carries label `21` with TTL `62`, and on `p2–pe2` it carries label `0` with TTL `61`. The inner IPv4 TTL reads `63` on both, as the stack figure in Concepts showed.

Run **Traceroute h1 → h2 (Explicit Null)** and **Traceroute h2 → h1 (PHP)** in **Tests** and compare the TTL hop counts. One run gave:

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.078 ms
 2  *
 3  *
 4  *
 5  10.0.3.1  0.032 ms
 6  192.168.2.10  0.044 ms
traceroute to 192.168.1.10 (192.168.1.10), 30 hops max, 60 byte packets
 1  192.168.2.1  0.050 ms
 2  *
 3  *
 4  10.0.1.0  0.041 ms
 5  192.168.1.10  0.039 ms
```

| Probe TTL (h1 → h2) | Where it dies | What you see |
|---|---|---|
| 1 | `pe1`, an IP decrement | `192.168.1.1` |
| 2, 3 | `p1`, `p2`: label TTL reaches 1 | `*`: Linux drops expired MPLS frames without an error (`af_mpls.c`: `if (dec.ttl <= 1) goto err;`) |
| 4 | `pe2`, while it processes label `0` | `*`, the same silent MPLS drop. Before Task 1 this probe reached `pe2` as plain IPv4 and got an answer |
| 5 | `pe2` again, in IP forwarding after the pop | `10.0.3.1` |
| 6 | `h2` | `192.168.2.10` |

### What happened

Enabling `explicit-null` on `pe2` sent wildcard Label Withdraws for labels `3` and `0`, which `p2` released, then fresh Label Mappings with label `0` for each of `pe2`'s own prefixes (`10.0.3.0/31`, `10.255.0.4/32`, `172.20.20.0/24`, `192.168.2.0/24`). The LDP session never went down. `p2` updated its LFIB (`21 as to 0 via inet 10.0.3.1 dev eth2`).

On `p2–pe2`, eastbound packets now carry a 4-byte MPLS header (`Label: 0, S: 1`) that carries the TC field all the way to `pe2` (always `0` here, because Linux writes `0`), while westbound packets on `pe1–p1` are still popped early by `p1`.

> **Think about it:** `h2 → h1` still takes 5 hops because `pe1` advertises implicit null. If `pe1` also advertised explicit null, how many hops would it take, and which line of `p1`'s `show mpls table` would change?

**What if `pe1` advertises explicit null too?** Run the same command on `pe1`:

```on:pe1
configure terminal
mpls ldp
 address-family ipv4
  label local advertise explicit-null
 exit-address-family
exit
end
```

On `p1`, the two entries that pointed at `pe1` (`10.0.1.0`) change from `implicit-null` to `IPv4 Explicit Null`; the entries towards `p2` keep their labels. The label numbers are from one run; in another run `pe1`'s LAN took label `20` instead of `19`:

```text
 17             LDP   10.0.1.0  IPv4 Explicit Null
 19             LDP   10.0.1.0  IPv4 Explicit Null
 20             LDP   10.0.2.1  19
 21             LDP   10.0.2.1  21
```

The reverse traceroute grows to six lines, with the extra `*` at hop 4, now on `pe1`:

```text
traceroute to 192.168.1.10 (192.168.1.10), 30 hops max, 60 byte packets
 1  192.168.2.1  0.052 ms
 2  *
 3  *
 4  *
 5  10.0.1.0  0.047 ms
 6  192.168.1.10  0.062 ms
```

Undo it with `no label local advertise explicit-null` on `pe1`, so the check and the comparison above stay as the lab expects.

```quiz
question: "What is the difference on the wire between implicit null (3) and explicit null (0)?"
choices:
  - text: "Both appear on the wire; only the number differs"
    why: "Label 3 is never sent. It only tells the upstream router to pop."
  - text: "Label 0 is carried on the last hop; label 3 is never carried, the shim is popped"
    correct: true
    why: "Explicit null keeps a real shim, with its Traffic Class and Time to Live (TTL), until the egress router pops it."
  - text: "Label 0 is only used for IPv6"
    why: "Label 0 is IPv4 explicit null; label 2 is the IPv6 one."
```

```quiz
question: "Why would a provider choose explicit null over PHP?"
choices:
  - text: "To save a lookup on the egress router"
    why: "That is what PHP does. Explicit null can cost the egress router an extra label lookup, depending on the platform; its reserved value lets a router skip the label table search (RFC 4182 §3)."
  - text: "So that the egress router still sees the TC marking the core used, without touching the customer's DSCP"
    correct: true
    why: "With PHP the TC disappears one hop early; with label 0 the egress Provider Edge (PE) router can still queue on it. RFC 3270's Pipe model needs exactly that."
  - text: "Because Linux can't forward PHP-popped packets"
    why: "Linux pops and forwards fine; this lab's westbound traffic uses PHP all the time."
```

## Summary

- With PHP, the next-to-last router pops the label because the egress asked it to by advertising implicit null, label 3.
- The pop also removes the Traffic Class bits, so a marking that the provider put only in the label is gone before the egress router sees the packet.
- Explicit null, label 0, is a real label that crosses the last link. It keeps the shim header, and its Traffic Class, until the egress router removes it.
- The price is four more bytes on the last link and a label for the egress to handle. What that handling costs depends on the platform.
- RFC 3270's Pipe model needs a label on the last hop, because the egress queues on the provider's marking. The Short-Pipe model queues on the customer's marking and also works with PHP.
- You switched pe2 to explicit null while its LDP session stayed up. p2's entries for pe2's prefixes changed from pop to a swap to label 0, and the requests on the last link grew from 98 to 102 bytes.
- On Linux the traceroute toward h2 grew by one hop, because pe2 lowers the TTL once when it pops the label and once more when it routes the packet.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Implicit null | Label 3: a request to pop the label one hop early; never sent on the wire | Why PHP erases core QoS markings |
| Traffic Class (TC) | The 3-bit field in the label header that carries a priority marking | Why PHP erases core QoS markings |
| Experimental (EXP) | The old name of the Traffic Class field, still printed by older tools | Why PHP erases core QoS markings |
| Differentiated Services Code Point (DSCP) | The customer's own marking, in the IP header | Why PHP erases core QoS markings |
| Explicit null | Label 0 for IPv4 and label 2 for IPv6: a label that stays on the packet to the egress | Explicit Null (Label 0) |
| Pipe model | The egress queues on the provider's Traffic Class and leaves the customer's marking alone | What Linux does with label 0 |
| Short-Pipe model | The egress queues on the customer's own marking, so it can work with PHP | What Linux does with label 0 |
| Uniform model | The customer's marking is copied into the label, and the final marking is copied back at the exit | What Linux does with label 0 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-php-explicit-null
```

## Security lens

- If an attacker on an untrusted edge link can inject MPLS frames carrying Label `0` (Explicit Null) with elevated TC bits (e.g. `TC=5`), an egress router that accepts MPLS on that port will pop Label `0` and forward the inner IPv4 packet with priority queuing.
- Explicit Null can add work at the egress LER: it must remove a label before it routes the packet. RFC 4182 points out that the reserved value spares it a label table lookup ([RFC 4182 §3](https://www.rfc-editor.org/rfc/rfc4182.html#section-3)), so the cost depends on the platform. Linux does look label 0 up like any other label, then routes the packet.
- Notice it: `show mpls ldp ipv4 binding` on penultimate routers (`p2`) shows `exp-null` vs `imp-null`, and `show mpls table` confirms which labels swap to `IPv4 Explicit Null`.
- Stop it: accept MPLS frames (`net.mpls.conf.<iface>.input=1`) only on authenticated core-facing interfaces, and re-mark QoS trust boundaries at the ingress LER.

## Further consideration

1. **PHP vs Explicit Null in a Layer 3 Virtual Private Network (L3VPN):** With a two-label stack (outer LDP + inner VPN label), does PHP expose the customer IP packet on `p2–pe2`, and why did RFC 4182 relax RFC 3032's bottom-of-stack rule?
2. **Lookup cost vs QoS fidelity:** Whether popping Explicit Null costs anything depends on the platform; RFC 4182 §3 says only that avoiding the lookup "can have favorable implications on forwarding performance". PHP is what FRR does until you configure otherwise, as this lab's starting point shows. When is Explicit Null genuinely worth enabling across a backbone?

## Reference

- [RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.16): Penultimate Hop Popping; authors E. Rosen, A. Viswanathan and R. Callon
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): Reserved labels — IPv4 Explicit Null (`0`) and Implicit Null (`3`)
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182.html): Removing the bottom-of-stack restriction on MPLS Explicit Null labels; §3 gives the reasons and the lookup it saves
- [RFC 3032 §2.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.2): why the label value must identify the network protocol
- [RFC 3270 §2.6.2](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.2): MPLS support of Differentiated Services: the Pipe, Short-Pipe and Uniform (§2.6.3) models
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html): Renaming the MPLS EXP field to Traffic Class (TC), and why (§1; fold in Why PHP erases core QoS markings)
- [Linux net/mpls/af_mpls.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c) and [mpls_iptunnel.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/mpls_iptunnel.c): the predefined label 0 route, Traffic Class always written as 0, the TTL copy on the last pop, expired labels dropped
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `label local advertise explicit-null`
