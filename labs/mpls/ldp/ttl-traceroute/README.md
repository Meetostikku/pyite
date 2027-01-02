# MPLS TTL propagation and traceroute

## Introduction

**The problem.** A traceroute shows every router on a path by letting probes expire one hop
farther each time. Across a Multiprotocol Label Switching (MPLS) core that is a choice, not a fact:
the provider decides whether the core's routers count as hops at all. Counting them shows customers
the provider's inside; hiding them makes the whole core look like one hop. And a router inside a
label path that has to report an expired probe has a problem of its own: it may have no route back
to the sender.

**Where it came from.** `mpls-primer` tells the MPLS story. The tool is older. Van Jacobson's
comments in the program's source, dated December 20, 1988, say he was chasing a routing problem and
the program "sort-of popped out after 48 hours without sleep". He says he took the idea from Steve
Deering, and that he doesn't know who had it first
([traceroute.c, FreeBSD](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c)).
The MPLS rules came later: Request for Comments (RFC) 3032 dates from January 2001. P. Agarwal and B. Akyol wrote RFC 3443 in January 2003, and RFC 4950 was published in August 2007.
Concepts tells why each was written.

**Where this lab fits.** This is the sixth lab of the `mpls-ldp` series, after
`mpls-ldp-label-filtering`. You switch the time to live handling so that the core disappears from
traceroute. The next lab, `mpls-ldp-mtu-label-stack`, looks at the other cost of a label: its size.

## Before you start

- `mpls-ldp-label-filtering`: why only host routes get labels. That lab leaves the Label Distribution Protocol (LDP) host-route `/32` Label Switched Paths (LSPs) up between `pe1` and `pe2`.
- From the explicit null lab earlier in this series: why the last link still carries a label, label 0, which pe2 removes itself.
- Internet Protocol (IP) basics: every router lowers a packet's Time to Live (TTL) by one and drops the packet when it runs out.

## Scenario

Your core now runs LDP with host-route-only `/32` LSPs between `pe1` (`10.255.0.1/32`) and `pe2` (`10.255.0.4/32`). By default, Linux copies each Internet Protocol version 4 (IPv4) packet's Time to Live (TTL) into the Multiprotocol Label Switching (MPLS) shim header (`net.mpls.ip_ttl_propagate = 1`). So every core hop decrements the probe's TTL during a `traceroute`. In this lab you turn TTL propagation off to hide the core topology, and you look at how MPLS handles a TTL that runs out.

| Node | Role | Loopback (`lo`) | Core Interfaces |
|------|------|-----------------|-----------------|
| `pe1` | Ingress Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress LER | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2` |

## Concepts for this lab

For the full background on the 32-bit MPLS shim header, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### How `traceroute` uses the TTL

`traceroute` finds the routers on a path by sending probes that are *meant* to die. The first probe leaves with IP TTL `1`, so the first router lowers it to `0`, drops the probe and returns an Internet Control Message Protocol (ICMP) **Time Exceeded** message (type 11, code 0) from its own address. The next probe has TTL `2` and dies one router farther, and so on.

When a probe finally reaches the destination, the destination answers instead (with ICMP **Port Unreachable**, type 3 code 3, for the default User Datagram Protocol (UDP) probes to high ports starting at 33434). Each line of output is one TTL value and the address that answered it; `*` means nothing answered within the wait time.

So `traceroute` only shows a router if that router (a) is where the TTL reaches zero and (b) sends a Time Exceeded back. MPLS controls (a) through how it handles the TTL, and the implementation decides (b).

**Silent hops.** The comments in the program's source, from 1988, already explain them ([traceroute.c, FreeBSD](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c)): some gateways didn't send Time Exceeded at all, or sent it with a TTL too small to get back. So a star never proved that a router was missing or broken, and it doesn't here.

### Uniform mode vs Pipe mode TTL processing

A label brings its own TTL, so a labeled packet has two: one in the label and one in the IP header. Somebody has to decide how they relate, and that decision is what the customer sees. Should the provider's core look like a row of routers, or like one long wire?

Request for Comments (RFC) 3443 defines two ways an ingress LER sets the 8-bit MPLS TTL field when pushing a label:

- **TTL propagation enabled (`net.mpls.ip_ttl_propagate = 1`, Uniform mode):** `pe1` copies the IPv4 TTL (`1`, `2`, `3`, …) into the MPLS shim header. Each transit LSR decrements the MPLS TTL; when it hits `0`, the packet expires inside the core. At egress, the decremented MPLS TTL is copied back into the IPv4 header.
- **TTL propagation disabled (`net.mpls.ip_ttl_propagate = 0`, Pipe mode):** `pe1` decrements the IPv4 TTL once and pushes the MPLS label with a **fixed MPLS TTL of `255`**. Core LSRs decrement `255 → 254 → 253` without ever expiring the probe, so the entire LSP appears as **one single hop** in `traceroute`.

Follow a probe that arrives at `pe1` from `h1` with IP TTL `2` through each model:

| Step | Uniform (`ip_ttl_propagate = 1`) | Pipe (`ip_ttl_propagate = 0`) |
|---|---|---|
| `pe1` push | IP TTL 2 → 1; label TTL = **1** | IP TTL 2 → 1; label TTL = **255** |
| `p1` swap | label TTL 1 → 0: **expires at `p1`** | label TTL 255 → 254 |
| `p2` swap | — | 254 → 253 |
| `pe2` pop | — | Linux lowers the IP TTL by one on the pop: 1 → **0**. A probe for `pe2` itself is delivered; one for `h2` expires at `pe2` |

In the uniform model the core counts like any IP hop; in the pipe model the core routers (P, or provider, routers) are invisible. For a probe to `pe2` itself, the IP TTL drops only at the two Provider Edge routers (PEs): once at `pe1`, once when pe2 pops (`mpls_egress()` in `net/mpls/af_mpls.c` decrements the IP TTL when it doesn't copy it from the label).

A packet for a host behind pe2 loses one more there, when the IPv4 stack forwards it after the pop. RFC 3443's pipe models take two in all, one at each end of the LSP; Linux takes three for such a packet.

**Why there are two answers.** RFC 3032 defined only the copying behavior, though it admitted that some networks might prefer to count the whole MPLS domain as one hop ([RFC 3032 §2.4.3](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.4.3)). Operators already ran it that way, and several vendors offered it as an option. RFC 3443 was written to put that practice into the standard ([RFC 3443 §1](https://www.rfc-editor.org/rfc/rfc3443.html#section-1)). It also filled a gap: the older RFC didn't say what happens to the TTL when the penultimate router pops the label ([RFC 3443 §2.1](https://www.rfc-editor.org/rfc/rfc3443.html#section-2.1)).

**What each costs.** (The lesson's own reasoning.) Copying keeps one honest hop count from end to end, so every tool works as on a plain IP network, and every customer can count your core. Hiding it gives the customer a shorter and simpler path, and leaves them, and you, blind to which core router lost a packet.

Nothing in LDP announces which way a router is set. RFC 3443 leaves it to configuration ([RFC 3443 §2.2](https://www.rfc-editor.org/rfc/rfc3443.html#section-2.2)), so the routers that push and the routers that pop have to be set alike by hand. If only the ingress changed, the router that pops would copy a label TTL near 255 into the IP header. In this core any router can play either role, so Task 1 changes all four.

```mermaid
flowchart LR
  ip["IPv4 probe (TTL=1)"] --> pe1{"ip_ttl_propagate?"}
  pe1 -->|"1 (Uniform)"| u["Push MPLS TTL=1<br/>Expires at p1, p2 (4 hops)"]
  pe1 -->|"0 (Pipe)"| p["Push MPLS TTL=255<br/>Crosses p1, p2 → arrives at pe2 (1 hop)"]
```

```show
title: "One traceroute probe, uniform and pipe"
text: Simulated with this lab's label 20. The probe is h1's first, with IP TTL 1 when it reaches pe1's routing. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: "Uniform mode (propagate 1): pe1 decrements the IP TTL and copies it into the label. The label TTL is 1."
    send:
      - {from: pe1, to: p1, label: "[20 TTL 1]", color: "#e8590c", pdu: {proto: MPLS + UDP probe, label: 20, MPLS TTL: 1, mode: uniform}, tag: [MPLS TTL, mode]}
  - caption: p1 decrements the label TTL to 0. The probe expires inside the core; Linux drops it without an ICMP message, so traceroute prints a star.
    send:
      - {from: p1, to: p2, label: "expired", color: "#c92a2a", drop: "MPLS TTL 0", pdu: {proto: MPLS + UDP probe, MPLS TTL: 0}}
  - caption: "Pipe mode (propagate 0, Task 1): pe1 pushes label 20 with TTL 255, whatever the IP TTL is."
    send:
      - {from: pe1, to: p1, label: "[20 TTL 255]", color: "#2b8a3e", pdu: {proto: MPLS + UDP probe, label: 20, MPLS TTL: 255, mode: pipe}, tag: [MPLS TTL, mode]}
  - caption: p1 and p2 count 255 down to 253 and the probe reaches pe2. The whole core looks like one hop to traceroute.
    send:
      - {path: [p1, p2, pe2], label: "TTL 254, 253", color: "#2b8a3e", pdu: {proto: MPLS + UDP probe, MPLS TTL: "254, then 253"}}
```

### ICMP generation inside an LSP (RFC 4950)

When an MPLS packet's TTL reaches `0` on a core LSR that has **no IP route back to the source** (such as a Border Gateway Protocol (BGP)-free P router in a Layer 3 Virtual Private Network (L3VPN)), how does the LSR return an ICMP Time Exceeded message?

RFC 3032 describes the answer. The LSR copies the original label stack onto the ICMP message and sends it **onward along the LSP** until it reaches a router that can route to the source, where the message leaves the LSP unlabeled (RFC 3032 §2.3.2). RFC 4950 adds an ICMP extension object that carries the label stack as it arrived (label, Traffic Class (TC), Bottom of Stack (`S`), and TTL), so a `traceroute` that understands it can show the labels at each hop.

The authors of RFC 4950 explain why the plain message wasn't enough. It quotes the IP header of the lost packet but says nothing about its labels, and the labels are what the router was forwarding on ([RFC 4950 §1](https://www.rfc-editor.org/rfc/rfc4950.html#section-1)).

The RFC says that when TTL handling defeats basic traceroute, it also defeats the enhanced kind ([RFC 4950 §4](https://www.rfc-editor.org/rfc/rfc4950.html#section-4)). Applied here, as the lesson's own reading: where the label TTL starts at 255, no probe expires in the core, so there is no message to extend.

The Linux kernel in this lab does neither: its MPLS forwarding code drops a packet whose TTL would expire, and one too big for the egress interface, and counts an error instead of sending ICMP (`net/mpls/af_mpls.c`).

<details class="deeper"><summary>Going deeper: the three RFC 3443 models and the Linux knobs</summary>

RFC 3443 defines three TTL models, matching the three DiffServ models of RFC 3270:

- **Uniform:** the label TTL is a copy of the IP TTL on push, and the exposed header's TTL is set from the label on pop. Every LSR counts as a hop.
- **Pipe:** the label TTL is set on push to a value the operator configures, and the IP TTL is left alone on pop; the egress still decrements the IP TTL when it forwards. RFC 3443 notes that such networks "see the tunnel as a single hop". Like the DiffServ Pipe model, it is defined without penultimate hop popping (PHP).
- **Short Pipe:** like Pipe, but forwarding at the egress depends on the tunneled packet; with PHP the egress decrements the exposed header's TTL. Either way, the tunneled packet's TTL drops by two across the LSP.

Linux has two sysctls: `net.mpls.ip_ttl_propagate` (default `1`, the RFC 3443 Uniform model) and `net.mpls.default_ttl` (the label TTL used when not propagating, default `255`). They apply to all traffic the router labels.

Pipe mode does not remove loop protection: the label TTL is 8 bits and still drops by one at every hop (RFC 3032 §2.4), so a looping labeled packet dies after at most 255 hops.

The label TTL also can't be used to sneak past the check. When the outgoing TTL would be zero, a router may neither forward the labeled packet nor strip the labels and forward what is inside ([RFC 3032 §2.4.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.4.2)).

</details>

<details class="deeper"><summary>Going deeper: Linux mpls_router and RFC 4950</summary>

Linux's `net/mpls/af_mpls.c` does **not** generate ICMP Time Exceeded messages or RFC 4950 MPLS extensions when an MPLS TTL reaches `0` — it silently drops the expired frame. That is why hops 1–3 print `*` when `ip_ttl_propagate = 1` on Linux, whereas a Cisco core router, for example, answers from an address of its own and attaches the label that expired, and sends the message along the LSP ([Cisco, MPLS traceroute](https://www.cisco.com/c/en/us/support/docs/multiprotocol-label-switching-mpls/mpls/26585-mpls-traceroute.html)). A traceroute that understands the extension then prints something like `[MPLS: Label …]` beside the hop.

</details>

```show
title: "How a commercial LSR answers traceroute from inside an LSP (RFC 4950)"
text: Simulated, on routers other than Linux. p1 has no IP route back to the customer, so the error goes forward first. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: A probe with label TTL 1 expires at p1. p1 builds an ICMP Time Exceeded with the received label stack attached (RFC 4950).
    send:
      - {from: pe1, to: p1, label: "[20 TTL 1]", color: "#e8590c", pdu: {proto: MPLS + UDP probe, label: 20, MPLS TTL: 1}}
  - caption: p1 can't route to the probe's source address, so it pushes the ICMP message down the same LSP towards pe2 (RFC 3032 §2.3.2).
    send:
      - {path: [p1, p2, pe2], label: "ICMP Time Exceeded", color: "#c2255c", pdu: {proto: ICMP Time Exceeded, source address: "10.0.1.1 (p1)", MPLS ext.: "label 20, TC 0, S 1", destination: 192.168.1.10}, tag: [MPLS ext.]}
  - caption: pe2 routes it back to h1 like any IP packet, and traceroute prints p1's address with "MPLS Label 20".
    send:
      - {path: [pe2, p2, p1, pe1, h1], label: "ICMP to h1", color: "#c2255c"}
```

## Hide the core from traceroute

An operator can disable TTL propagation (the Pipe and Short Pipe models of RFC 3443) so customers running `traceroute` across an MPLS backbone see only the ingress and egress PE routers — hiding internal core addressing and topology.

```show
title: Uniform (propagate=1) vs Pipe (propagate=0) traceroute across the core
text: Step through the first traceroute probe from pe1 to pe2's loopback, with TTL propagation on and then off.
simulate:
  - caption: "Uniform mode, propagate=1. pe1 copies the probe's IP TTL, 1, into the MPLS TTL. p1 decrements it to 0 and the probe expires there, so each core hop counts as one traceroute hop: 4 in all."
    send:
      - {path: [pe1, p1], label: "propagate=1: MPLS TTL=1 (expires at p1)", color: "#c92a2a", drop: "MPLS TTL 0", pdu: {proto: MPLS + UDP probe, label: 20, MPLS TTL: 1, IP TTL: 1}, tag: [MPLS TTL]}
  - caption: "Pipe mode, propagate=0. pe1 sets the MPLS TTL to 255 whatever the IP TTL says. p1 and p2 decrement only the label's TTL, so the probe crosses them untouched and reaches pe2 on hop 1. The core is hidden."
    send:
      - {path: [pe1, p1, p2, pe2], label: "propagate=0: MPLS TTL=255 → 1 hop!", color: "#2b8a3e", pdu: {proto: MPLS + UDP probe, label: 20, MPLS TTL: 255, IP TTL: 1}, new: [MPLS TTL], tag: [MPLS TTL]}
```

First, run a baseline `traceroute` from `pe1`'s loopback (`10.255.0.1`) to `pe2`'s loopback (`10.255.0.4`) while `net.mpls.ip_ttl_propagate = 1`:

```bash on:pe1
sysctl net.mpls.ip_ttl_propagate
traceroute -n -q1 -w1 -s 10.255.0.1 10.255.0.4
```

You see **4 hops** (hops `1–3` print `*` because Linux silently drops a labeled frame whose TTL would reach 0: on `p1`, on `p2`, and on `pe2` as it pops the Explicit Null label):

```text
 1  *
 2  *
 3  *
 4  10.255.0.4  0.022 ms
```

**Predict:** Task 1 sets `net.mpls.ip_ttl_propagate = 0` on all four routers (`pe1`, `p1`, `p2`, `pe2`). The core routers still never send Time Exceeded. So why will the three `*` lines disappear from `traceroute -n -q1 -w1 -s 10.255.0.1 10.255.0.4`, and how many lines will the trace print?

**Task 1.** Disable MPLS IP TTL propagation (`net.mpls.ip_ttl_propagate=0`) in the Linux shell on `pe1`, `p1`, `p2`, and `pe2`:

```bash on:pe1
sysctl -w net.mpls.ip_ttl_propagate=0
```

```vendors
ios-xe:
  cmd: no mpls ip propagate-ttl
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m1.html
```

```bash on:p1
sysctl -w net.mpls.ip_ttl_propagate=0
```

```bash on:p2
sysctl -w net.mpls.ip_ttl_propagate=0
```

```bash on:pe2
sysctl -w net.mpls.ip_ttl_propagate=0
```

Re-run the `traceroute` from `pe1` to `pe2`:

```bash on:pe1
traceroute -n -q1 -w1 -s 10.255.0.1 10.255.0.4
```

```text
traceroute to 10.255.0.4 (10.255.0.4) from 10.255.0.1, 30 hops max, 46 byte packets
 1  10.255.0.4  0.004 ms
```

The two traces side by side:

```show
title: "pe1's traceroute, labels copying the TTL and not"
text: Step through the two traces from pe1's loopback to pe2's loopback, before and after Task 1.
simplifies: Output from our runs, as printed above; the first trace's header line is left out.
scene: {type: terminal, host: "pe1 (shell)", prompt: "#", from: "mpls-ldp-ttl-traceroute, traceroute on pe1 before and after Task 1 (this README)"}
simulate:
  - caption: "Labels copy the probe's TTL (uniform mode, ip_ttl_propagate = 1). p1, p2 and pe2 each count as a hop, but Linux drops an expired label without an answer, so hops 1 to 3 print a star."
    run:
      cmd: traceroute -n -q1 -w1 -s 10.255.0.1 10.255.0.4
      out: |
         1  *
         2  *
         3  *
         4  10.255.0.4  0.022 ms
      hl: {"4  10.255.0.4": info}
  - caption: "Task 1 sets ip_ttl_propagate = 0 on all four routers: the label always starts at TTL 255 (pipe mode). The first probe crosses the whole core and pe2 answers on hop 1. The core is hidden."
    run:
      cmd: traceroute -n -q1 -w1 -s 10.255.0.1 10.255.0.4
      out: |
        traceroute to 10.255.0.4 (10.255.0.4) from 10.255.0.1, 30 hops max, 46 byte packets
         1  10.255.0.4  0.004 ms
      hl: {"1  10.255.0.4": ok}
```

### What happened

With `net.mpls.ip_ttl_propagate = 0`, `pe1` pushed label `20` (`ip route show 10.255.0.4` shows `encap mpls 20` in our runs, played in series order; yours may differ) with MPLS TTL `255` instead of copying the probe's IP TTL (`1`). `p1` and `p2` decremented only the MPLS TTL (`255 → 254 → 253`), so the probe crossed the entire core without expiring and reached `pe2` (`10.255.0.4`) on **hop 1**.

Because Linux's `mpls_router` does not emit RFC 4950 ICMP Time Exceeded messages when MPLS TTL hits `0`, turning off propagation also eliminated the three `*` timeouts from the trace.

Two traces, one network: nothing about the path changed between them. The first made a healthy core look broken, and the second made it look absent. When you read a customer's traceroute, ask how the provider treats the TTL before you count hops or blame a silent one.

An operator may want both views at once. Cisco's Internetwork Operating System (IOS), for example, can turn propagation off only for forwarded packets, which hides the core from customers while traces started on the provider's own routers still show it ([Cisco IOS MPLS command reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m1.html)). The Linux setting used here has no such split: it covers everything the router labels.

**What crossed the wire.** Captures on `p1`'s `eth1` (ingress from `pe1`) and `p2`'s `eth2` (egress towards `pe2`) during both traceroutes show every step. The labels come from `show mpls table`: `pe1` pushes `20`, `p1` swaps `20 → 20` (our runs, played in series order; yours may differ), and `p2`, the penultimate hop, swaps to label `0` (IPv4 Explicit Null) because `pe2` asked for it.

| Probe (IP TTL) | Label TTL arriving at `p1` | Label TTL leaving `p2` | What happened |
|---|---|---|---|
| Uniform, 1 | 1 | — | `p1` dropped it, no ICMP: hop 1 `*` |
| Uniform, 2 | 2 | — | `p2` dropped it: hop 2 `*` |
| Uniform, 3 | 3 | 1 (label `0`) | `pe2` dropped it before popping: hop 3 `*` |
| Uniform, 4 | 4 | 2 (label `0`) | `pe2` popped, copied the label TTL into the IP header (1) and answered with Port Unreachable: hop 4 |
| Pipe, 1 | **255** | **253** (label `0`) | `pe2` popped, lowered the IP TTL 1 → 0, delivered it locally and answered: hop 1 |

Two Linux details explain the table.

**The TTL check comes first.** An LSR checks the TTL *before* it forwards: `mpls_forward()` drops any labeled packet that arrives with TTL `1` or less (`if (dec.ttl <= 1) goto err`), since forwarding it would make it 0. Explicit Null is a real label, so `pe2` runs the same check on it, and that is why hop 3 is a `*` too.

**The reply quotes the probe.** `pe2`'s Port Unreachable quotes the probe it received. In uniform mode the quoted IP header reads `ttl 1`, the label's TTL copied in. In pipe mode `tcpdump` prints no `ttl` at all, because it leaves the field out when it is `0`: `pe2` really did lower it to zero, and delivered the probe anyway because it was addressed to `pe2` itself. A probe for a host behind `pe2` would have died there.

```figure
type: header
title: "MPLS label stack entry on p1's eth1, pipe mode"
note: "Layout from RFC 3032 §2.1 and RFC 5462."
fields:
  - {name: Label, bits: 20, value: 20, about: "LDP label p1 advertised for pe2's loopback 10.255.0.4/32"}
  - {name: Traffic Class, short: TC, bits: 3, value: 0, about: "Was called EXP until RFC 5462"}
  - {name: Bottom of Stack, short: S, bits: 1, value: 1, about: "The only label, so also the last"}
  - {name: Time to Live, short: TTL, bits: 8, value: 255, highlight: true, about: "net.mpls.default_ttl, because ip_ttl_propagate is 0; uniform mode copies the IP TTL here"}
```

```show
title: Labeled probes entering the core
text: Live. Keep this card active and run the traceroute on pe1, once with ip_ttl_propagate 1 and once with 0. Each probe crosses here with its label TTL.
live:
  link: p1:eth1
  filter: mpls
  label: MPLS
  color: "#e8590c"
```

> **Think about it:** Hiding the core protects internal addressing from customer `traceroute` probes, but what operational visibility do your own engineers lose when troubleshooting packet loss inside the core? How do carriers separate `propagate-ttl forwarded` (customer traffic) from `propagate-ttl local` (router-originated probes)?

```quiz
question: "With `ip_ttl_propagate = 0`, why does the whole core appear as one hop in traceroute?"
choices:
  - text: "Because the core routers stop decrementing the label TTL"
    why: "They still decrement it; it just starts at 255 and never reaches 0."
  - text: "Because pe1 pushes the label with TTL 255 instead of the probe's IP TTL, so no probe expires inside the core"
    correct: true
    why: "The IP TTL drops only at the edges, so the next IP hop that can expire the probe is pe2."
  - text: "Because LDP stops building LSPs"
    why: "The LSP still carries the packets, label and all; only the TTL handling changed."
```

```quiz
question: "Why does a BGP-free P router send its ICMP Time Exceeded forward along the LSP?"
choices:
  - text: "It has no IP route back to the customer's source address"
    correct: true
    why: "The egress PE does have one, so the error rides the LSP to it and is routed back from there."
  - text: "ICMP is not allowed on core links"
    why: "ICMP crosses core links all the time; the issue is only the missing route."
  - text: "So that the traceroute takes longer"
    why: "It does take a little longer, but that is a side effect, not the reason."
```

## Summary

- A traceroute shows a router only if the probe's TTL runs out there and the router sends a Time Exceeded message back.
- A labeled packet has two TTLs. Core routers lower only the one in the label.
- In uniform mode the ingress copies the IP TTL into the label, so every core router counts as a hop.
- In pipe mode the ingress starts the label at 255, so no probe expires inside the core and the whole LSP looks like one hop.
- The routers that push and the routers that pop must be set alike by hand, because LDP doesn't announce the setting.
- A core router with no route back to the source sends its ICMP error onward along the LSP, and RFC 4950 lets that error carry the label stack. Linux does neither and drops the packet silently.
- You turned TTL propagation off on all four routers, and the trace from pe1 to pe2 shrank from four lines to one. The path itself had not changed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Time Exceeded | The ICMP message a router returns when a packet's TTL runs out | How traceroute uses the TTL |
| Port Unreachable | The ICMP message with which the destination answers a traceroute probe | How traceroute uses the TTL |
| TTL propagation | Copying the IP TTL into the label on the push, and back on the pop | Uniform mode vs Pipe mode TTL processing |
| Uniform mode | TTL propagation on: every core router counts as a hop | Uniform mode vs Pipe mode TTL processing |
| Pipe mode | TTL propagation off: the label starts at a fixed TTL, and the core looks like one hop | Uniform mode vs Pipe mode TTL processing |
| Short Pipe model | Like Pipe, but forwarding at the egress depends on the packet inside the tunnel | ICMP generation inside an LSP (RFC 4950) |
| ICMP extension object | The part RFC 4950 adds to an ICMP error to carry the label stack as it arrived | ICMP generation inside an LSP (RFC 4950) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-ttl-traceroute
```

## Security lens

- Leaving TTL propagation enabled on customer-facing PE routers exposes internal P-router loopback/interface addresses and core hop counts to anyone running `traceroute` across your network.
- An attacker who maps internal core router IPs can target them with denial-of-service floods or craft TTL-targeted packets to trigger control-plane ICMP generation on core LSRs (Central Processing Unit (CPU) exhaustion).
- Notice it: `sysctl net.mpls.ip_ttl_propagate` in each router's shell confirms whether propagation is `1` (exposed) or `0` (hidden).
- Stop it: disable TTL propagation for forwarded customer traffic (`net.mpls.ip_ttl_propagate = 0`), rate-limit ICMP generation on core routers, and block customer access to core infrastructure subnets with edge Access Control Lists (ACLs).

## Further consideration

1. **Loop protection with Pipe mode:** If `ip_ttl_propagate = 0` sets MPLS TTL to `255` on ingress, does a forwarding loop inside the MPLS core still terminate, or can a packet loop forever?
2. **RFC 4950 and LSP Ping (RFC 8029):** When a core hides hops with Pipe mode, regular IP `traceroute` cannot diagnose a broken transit label swap. How do MPLS LSP Ping and LSP Traceroute (RFC 8029, using `127.0.0.0/8` destination addresses inside the label stack) verify the data plane hop by hop?

## Reference

- [RFC 3032 §2.3](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3): MPLS Time to Live processing and ICMP generation, including sending ICMP along the LSP (§2.3.2)
- [RFC 3032 §2.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.4): what happens when the label TTL runs out (§2.4.2) and copying to and from the IP TTL (§2.4.3)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1) and [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html): label stack entry layout; EXP renamed Traffic Class
- [RFC 3443](https://www.rfc-editor.org/rfc/rfc3443.html): Time To Live (TTL) Processing in MPLS Networks (Uniform, Pipe and Short Pipe models)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP Time Exceeded (type 11) and Destination Unreachable (type 3)
- [RFC 4950](https://www.rfc-editor.org/rfc/rfc4950.html): ICMP Extensions for Multiprotocol Label Switching (the label stack object), its reasons (§1) and its limits (§4)
- [traceroute.c, FreeBSD source tree](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c): Van Jacobson's 1988 comments on the origin of the program and on silent gateways
- [Cisco, MPLS traceroute, document 26585](https://www.cisco.com/c/en/us/support/docs/multiprotocol-label-switching-mpls/mpls/26585-mpls-traceroute.html): how a Cisco core router answers from inside an LSP
- [Cisco IOS MPLS command reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m1.html): turning TTL propagation off for forwarded or local packets
- [Linux net/ipv4/ip_forward.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/ip_forward.c): the IPv4 stack's own TTL decrement when it forwards
- [Linux MPLS sysctls](https://docs.kernel.org/networking/mpls-sysctl.html): `net.mpls.ip_ttl_propagate` (default 1, Uniform), `default_ttl` (default 255)
- [Linux net/mpls/af_mpls.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): TTL-expired and too-big labeled packets are dropped and counted, no ICMP; `mpls_forward()` drops at `dec.ttl <= 1`; `mpls_egress()` copies or decrements the IP TTL on the last pop
- [Linux net/mpls/mpls_iptunnel.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/mpls_iptunnel.c): the ingress label TTL is the IP TTL, or `net.mpls.default_ttl` when propagation is off
- [tcpdump print-ip.c](https://github.com/the-tcpdump-group/tcpdump/blob/master/print-ip.c): `ttl` is printed only when it is 1 or more
- Live output from this lab (FRR 10.4.1, kernel 6.8): `show mpls table` on every router, `ip route show 10.255.0.4` on `pe1`, both traceroutes, and `tcpdump -v mpls` on `p1:eth1` and `p2:eth2`
