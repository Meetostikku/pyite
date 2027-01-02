# MPLS Traffic Class (TC / EXP) bits

## Introduction

**The problem.** A voice call and a file backup leave the same customer site and cross the same core link. When that link is full, the call should go first. In a plain Internet Protocol (IP) network each router can tell them apart by the Differentiated Services Code Point (DSCP). A Multiprotocol Label Switching (MPLS) core router reads only the label, and the DSCP is hidden underneath. The class has to travel where that router looks, so it goes in the label entry itself.

**Where it came from.** `mpls-primer` tells the MPLS story, and
`mpls-reading-mpls-and-ldp` tells why the field once had another name. Loa Andersson of Acreo and Rajiv Asati of Cisco wrote Request for Comments (RFC) 5462, published in February 2009 ([RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)). The Linux tools this lab uses are much younger; a fold in
the first section of Concepts tells their story.

**Where this lab fits.** This is the eighth lab of the `mpls-l3vpn` series, after
`mpls-l3vpn-vrf-leaking`. You mark the customer's labeled traffic on the way into the core and check
the marking on the wire. `mpls-ldp-php-explicit-null` showed how the marking can be lost on the last
hop, and `qos-reading-diffserv-classes` tells what the classes mean. The last lab of the series,
`mpls-l3vpn-pe-ce-isis-static`, goes back to the customer link.

## Before you start

- `mpls-l3vpn-vrf-leaking`: the last step before this one. Core label paths run between `pe1` (`10.255.0.1`) and `pe2` (`10.255.0.3`).
- From the earlier labs: the two-label stack, and penultimate hop popping, where the last core router removes the outer label.

## Scenario

The core Label Switching Router (LSR), `p1`, forwards customer traffic on Multiprotocol Label Switching (MPLS) labels alone. It never reads the customer's priority marking, the Differentiated Services Code Point (DSCP) in the inner Internet Protocol version 4 (IPv4) header.

So to give traffic Quality of Service (QoS) queuing in the core, the ingress Provider Edge (PE) router, `pe1`, marks the label instead. Each MPLS header has a **3-bit Traffic Class (TC)** field, originally called **Experimental (EXP)**. Linux sets `TC = 0` by default. In this lab you use the `act_mpls` action of Linux Traffic Control (`tc`) on `pe1:eth1` to mark outgoing MPLS frames with `TC = 5`. Then you check the marking on the wire.

| Node | Role | Core Interface |
|------|------|----------------|
| `pe1` | Ingress PE | `eth1` `10.0.1.0/31` → `p1` (egress `tc` marking) |
| `p1` | Core LSR | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `pe2` |
| `pe2` | Egress PE | `eth1` `10.0.2.1/31` → `p1` |

## Concepts for this lab

For the full background on Differentiated Services (DiffServ) QoS classes and DSCP marking, read `qos-reading-diffserv-classes`. Everything you need for MPLS TC marking is taught here.

### The 3-bit Traffic Class field (RFC 5462)

Every 32-bit MPLS shim header (Request for Comments (RFC) 3032 §2.1, updated by RFC 5462) carries a 3-bit TC field. Its values `0`–`7` give 8 classes of service:

```figure
type: header
title: "MPLS label stack entry with TC = 5"
note: "Layout from RFC 3032 §2.1 and RFC 5462."
fields:
  - {name: "Label", bits: 20, about: "20-bit MPLS forwarding label"}
  - {name: "Traffic Class", bits: 3, short: TC, value: 5, highlight: true, about: "3-bit QoS class (0-7); formerly EXP"}
  - {name: "Bottom of Stack", bits: 1, short: S, about: "1 on the last label, 0 if another label follows"}
  - {name: "Time to Live", bits: 8, short: TTL, about: "hop limit"}
```

**Why it had such an odd name.** The field was meant for class of service from the start, and early drafts called it that. But when RFC 3032 was published in 2001, there was no agreement on exactly how to use it, so it was marked as reserved for experimental use. The name stuck, and it misled people: other standards bodies and implementers took it as an invitation to use the bits for something else. RFC 5462 renamed it in 2009 to say what it is for ([RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1)).

The bits didn't move and their meaning didn't change. Many tools still print the old name, as you will see in the capture.

Under **DiffServ over MPLS** (RFC 3270), an ingress PE maps the customer's IPv4 DSCP classes into the MPLS TC field. You met those classes in `qos`, such as Expedited Forwarding (EF) for voice. In this lab, EF becomes `TC = 5`; the next paragraph shows where the 5 comes from. Core LSRs such as `p1` then queue packets on `TC`, without inspecting the inner IP header.

```show
title: "A voice packet's class, from DSCP to TC"
text: Simulated. The ingress PE maps the customer's class into the label; the core queues on the label alone.
simulate:
  - caption: ce1 sends a voice packet marked DSCP 46, Expedited Forwarding.
    send:
      - {from: ce1, to: pe1, label: "IPv4 DSCP EF", color: "#e8590c", pdu: {proto: IPv4, DSCP: "46 (EF)", destination: 192.168.2.10}}
  - caption: pe1 pushes the label stack and marks the outer label TC 5, the provider's class for voice.
    send:
      - {from: pe1, to: p1, label: "[17 TC5|145]", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: 17, outer TC: 5, inner label: 145, inner DSCP: "46 (unchanged)"}, tag: [outer TC]}
  - caption: p1 never looks under the labels. It queues the packet by TC 5 in its priority queue and forwards it.
    send:
      - {from: p1, to: pe2, label: "queued as TC 5", color: "#2b8a3e"}
```

Why `5` for voice? A DSCP is 6 bits, and its top 3 bits are the old IP Precedence "class". Expedited Forwarding is DSCP 46, binary `101110`. Its top 3 bits are `101` = 5. Taking the top 3 bits is one simple mapping, the one this table uses; a provider's real mapping is its own policy. The last column gives the service class RFC 4594 recommends for each DSCP:

| Customer DSCP | Name | Top 3 bits → TC | RFC 4594 service class |
|---|---|---|---|
| 46 (`101110`) | EF, voice | 5 | Telephony (priority queue) |
| 34 (`100010`) | AF41, video | 4 | Multimedia Conferencing |
| 26 (`011010`) | AF31 | 3 | Multimedia Streaming |
| 0 | best effort (Default Forwarding, DF) | 0 | Standard |
| 48 (`110000`) | Class Selector 6, routing protocols | 6 | Network Control |

Three bits give only eight classes, against 64 DSCP values. So the core works with fewer, broader classes than the customer. The customer's own DSCP marking travels inside, untouched.

The space is even tighter than it looks. The same three bits may also have to signal congestion: RFC 5129 defines how an operator can set aside some of the eight values for Explicit Congestion Notification, and notes the need to use as few as possible ([RFC 5129 §1.1](https://www.rfc-editor.org/rfc/rfc5129.html#section-1.1)). So a provider has to choose its core classes with care.

Marking alone changes nothing. A core router only treats `TC = 5` differently if *its* egress interface has a queueing policy that classifies on TC. In this lab you set and observe the marking; `p1` has no such policy, so its forwarding doesn't change.

How does a Linux PE set the TC? By default it doesn't. Two kernel modules share the MPLS work: `mpls_router` forwards packets that already have a label, and its companion, the MPLS tunnel module, pushes labels onto IP packets. The tunnel module writes `TC = 0` on every label it pushes ([mpls_iptunnel.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/mpls_iptunnel.c)). To change that, you attach a `clsact` queueing discipline (qdisc) to the outgoing interface. On its egress hook, the **`act_mpls`** action (`action mpls modify tc <0-7>`) rewrites the outer label's TC bits in the kernel, just before the frame is sent.

The clsact qdisc holds only classifiers and works alongside whatever queueing the interface already has, so you can mark packets without replacing the queues ([commit 1f211a1b929c](https://github.com/torvalds/linux/commit/1f211a1b929c804100e138c5d3d656992cfd5622)).

<details class="deeper"><summary>Going deeper: how young the Linux tools are</summary>

The clsact qdisc and the MPLS action are both younger than MPLS itself. Daniel Borkmann added the clsact qdisc in January 2016 ([commit 1f211a1b929c](https://github.com/torvalds/linux/commit/1f211a1b929c804100e138c5d3d656992cfd5622)). John Hurley of Netronome added the MPLS action in July 2019. Until then, Linux traffic control could match on the fields of a label but not change them ([commit 2a2ea50870ba](https://github.com/torvalds/linux/commit/2a2ea50870baa3fb4de0872c5b60828138654ca7)).

</details>

<details class="deeper"><summary>Going deeper: E-LSPs and L-LSPs, and which label carries the class</summary>

RFC 3270 defines two ways for the core to know a packet's class:

- **E-LSP (EXP-inferred):** the class comes from the TC bits of the label, as in this lab. One Label Switched Path (LSP) carries up to eight Behavior Aggregates (RFC 3270 §1.2). A Behavior Aggregate is all the packets that cross a link and need the same treatment ([RFC 3270 §1](https://www.rfc-editor.org/rfc/rfc3270.html#section-1)).
- **L-LSP (Label-only-inferred):** each class gets its own LSP and label, and the TC bits only carry drop precedence. It needs a signaling protocol that can set up per-class LSPs.

Why two? The E-LSP is the thrifty one: one label serves up to eight classes, and RFC 3270 aims to use several LSPs for the same destination only where that is useful or required, to save labels and signaling ([RFC 3270 §1](https://www.rfc-editor.org/rfc/rfc3270.html#section-1)). The L-LSP covers what three bits can't. MPLS over Asynchronous Transfer Mode (ATM), for example, has no shim header, so there are no TC bits, and the class has to come from the label ([RFC 3270 §1.3](https://www.rfc-editor.org/rfc/rfc3270.html#section-1.3)).

On a two-label Virtual Private Network (VPN) stack, each label has its own TC bits. Core routers look only at the top (transport) label, so that is the one that must carry the class. If the egress PE needs the class too, either the ingress marks the inner VPN label as well, or the egress asks for explicit null so the outer label survives the last hop (`mpls-ldp-php-explicit-null`).

</details>

<details class="deeper"><summary>Going deeper: whose marking counts at the far end? Pipe and Uniform</summary>

A labeled packet carries two opinions about its class: the provider's, in the label, and the customer's, in the DSCP. RFC 3270 §2.6 defines models for which one counts when the label comes off:

- **Pipe:** the provider's marking is for the core only. The egress PE queues by it one last time, then discards it. The customer's DSCP comes out as it went in. The egress needs to see the outer marking, so this model doesn't work with Penultimate Hop Popping (PHP) ([RFC 3270 §2.6.2](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.2)).
- **Short Pipe:** the same, but the egress PE queues by the customer's own marking. It no longer needs the outer label, so PHP is fine ([RFC 3270 §2.6.2.1](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.2.1)).
- **Uniform:** there is only one marking, and it is always the outermost. If the core changes it, the change is copied down to the customer's packet ([RFC 3270 §2.6.3](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6.3)).

This lab marks only the outer label and leaves PHP on, which has the shape of Short Pipe.

</details>

## Part 1 — MPLS Traffic Class (TC / EXP) bits

Think of an express-lane decal on the outside of a sealed shipping crate. The highway toll operator (`p1`) never opens the crate to read the customer's DSCP sticker inside. It just sends `TC = 5` crates into the priority lane.

```show
title: Linux tc act_mpls marks outer MPLS TC = 5 on pe1–p1
text: Step through one labeled packet leaving pe1 after Task 1. Start the card to see the real frames leaving pe1's eth1 with Exp/TC 5 instead of 0. Label numbers are from one run of the lab; yours may differ.
live: {link: "pe1:eth1", filter: "mpls", label: "MPLS (TC=5)", color: "#e8590c"}
simulate:
  - caption: The kernel pushes the labels with TC 0. On the way out of eth1, the act_mpls action on the clsact egress hook rewrites the top label's TC to 5.
    send:
      - {from: pe1, to: p1, label: "MPLS Label 17, TC=5 (marked by tc)", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: 17, TC: 5}, new: [TC], tag: [label, TC]}
    ports: {pe1:eth1: {text: "egress: TC 5", tone: info}}
  - caption: p1 never opens the packet to read the customer's DSCP. It picks the queue from label 17's TC 5 alone, then pops the outer label and forwards the frame towards pe2.
    send:
      - {from: p1, to: pe2, label: "p1 queues on TC=5", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "145, S=1"}}
```

**Predict:** Before Task 1, every MPLS frame captured on `pe1–p1` shows `Exp: 0`. A customer packet on that link carries two labels: a transport label and a Virtual Private Network (VPN) label. After Task 1, which of the two will read TC 5? And what TC will `pe2` see when the packet reaches it over `p1–pe2`?

**Task 1.** In `pe1`'s shell, attach a `clsact` qdisc to `eth1` and add an egress `act_mpls` filter to mark outgoing MPLS unicast frames (`protocol mpls_uc`) with `tc 5`:

```bash on:pe1
tc qdisc replace dev eth1 clsact
tc filter replace dev eth1 egress protocol mpls_uc prio 1 matchall action mpls modify tc 5
```

```vendors
ios-xe:
  cmd: |
    policy-map MARK-MPLS-EF
     class class-default
      set mpls experimental topmost 5
    interface GigabitEthernet1
     service-policy output MARK-MPLS-EF
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/mpls/b-mpls/m_mp-ldp-overview.html
```

Send pings across the `pe1 → pe2` Label Switched Path (LSP) and check the `tc` hit counters on `pe1`:

```bash on:pe1
ping -c3 -W1 -I 10.255.0.1 10.255.0.3
tc -s filter show dev eth1 egress
```

You should see non-zero packet and byte counters under `action order 1: mpls modify tc 5`:

```text
filter protocol mpls_uc pref 1 matchall chain 0 handle 0x1
  not_in_hw (rule hit 3)
        action order 1: mpls  modify tc 5 pipe
        Action statistics:
        Sent 306 bytes 3 pkt (dropped 0, overlimits 0 requeues 0)
```

Open **Capture** on `pe1–p1` with the **MPLS** preset (`mpls`) while pinging. Each eastbound MPLS frame now displays `Exp: 5` (`MPLS Experimental Bits: 5`) instead of `0`.

The counter counts whole frames, Ethernet header included. 306 bytes is 3 × 102, where 102 is 14 bytes of Ethernet, one 4-byte label and the 84-byte IPv4 ping. A ping between loopbacks needs only the transport label (`ip route show 10.255.0.3` on `pe1`: `encap mpls 17`). Customer traffic gets two labels (`ip route show vrf cust-a`: `encap mpls 17/145`) and makes 106-byte frames. The filter matches every `mpls_uc` frame either way, so pinging `h2` from `h1` adds to the same counter.

### What happened

The Linux `clsact` egress hook caught every EtherType `0x8847` (`mpls_uc`) frame leaving `pe1:eth1`, after the kernel (the MPLS tunnel module, not `mpls_router`) had pushed the label stack. `act_mpls` rewrote the 3-bit TC field in the topmost MPLS header from `0` to `5`. The core router `p1` could now classify that traffic into a priority queue, without ever inspecting the inner IPv4 packet.

```show
title: "Where act_mpls sits on pe1's egress"
text: Simulated, Task 1. The kernel pushes the labels first; the clsact egress hook then rewrites the TC. Label numbers are from one run of the lab; yours may differ.
simulate:
  - caption: Without the filter, the kernel's MPLS tunnel module (mpls_iptunnel) pushes labels 17 and 145 with TC 0.
    send:
      - {from: pe1, to: p1, label: "[17 TC0|145]", color: "#e8590c", pdu: {proto: MPLS + IPv4, EtherType: "0x8847", outer label: 17, TC: 0}}
  - caption: With the clsact qdisc and the `action mpls modify tc 5` filter on eth1 egress, every mpls_uc frame has its top label's TC rewritten to 5 just before transmission.
    send:
      - {from: pe1, to: p1, label: "[17 TC5|145]", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, EtherType: "0x8847", outer label: 17, TC: 5}, new: [TC]}
  - caption: p1 pops 17 as the penultimate hop to pe2. The TC 5 marking goes with it, the trade-off from the PHP lab.
    send:
      - {from: p1, to: pe2, label: "[145 TC0]", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: 145, TC: "0 (inner label's)"}}
```

The hook firing, as `pe1`'s counters show it:

```show
title: "The egress hook really fires"
text: "Step through Task 1 on pe1's shell: the filter, then its counter after three pings."
simplifies: "The counter output is from one run (this README). The clsact qdisc line and the ping output are left out; tc filter replace prints nothing."
scene: {type: terminal, host: "pe1 (shell)", prompt: "#", from: "mpls-l3vpn-tc-bits, tc -s filter show on pe1 after Task 1 (this README)"}
simulate:
  - caption: "Task 1 adds a hook on eth1's way out (clsact egress) with one rule: every MPLS frame (mpls_uc) gets its top label's class set to 5 (act_mpls, modify tc 5)."
    run:
      cmd: tc filter replace dev eth1 egress protocol mpls_uc prio 1 matchall action mpls modify tc 5
      out: ""
  - caption: "After three pings from pe1's loopback to pe2's (ping -c3 -W1 -I 10.255.0.1 10.255.0.3), each with one label, 17, the rule was hit 3 times: 306 bytes in 3 frames. 306 = 3 × 102, each frame 14 bytes of Ethernet, 4 of label and the 84-byte IPv4 ping."
    run:
      cmd: tc -s filter show dev eth1 egress
      out: |
        filter protocol mpls_uc pref 1 matchall chain 0 handle 0x1
          not_in_hw (rule hit 3)
                action order 1: mpls  modify tc 5 pipe
                Action statistics:
                Sent 306 bytes 3 pkt (dropped 0, overlimits 0 requeues 0)
      hl: {"(rule hit 3)": ok, "Sent 306 bytes 3 pkt": ok}
```

**What crossed the wire.** We ran `tcpdump -e` on `pe1:eth1` and on `p1:eth2` (towards `pe2`), before and after Task 1. We sent one ping from `h1` to `h2` and one from `pe1`'s loopback to `pe2`'s. In our runs the labels were 17 (transport to `pe2`) and 145.

145 is the VPN label `pe2` gives routes behind `ce2`; `pe2` has been in per-nexthop mode since `mpls-l3vpn-label-allocation`. The reply carries 144, `pe1`'s per-VRF label for the Virtual Routing and Forwarding (VRF) instance `cust-a`. `mpls-l3vpn-rd-rt-labels` explains why the VPN labels start at 144; yours may differ.

| Frame | Before Task 1 | After Task 1 |
|---|---|---|
| `h1` → `h2` on `pe1:eth1` | `(label 17, tc 0) (label 145, tc 0, [S])` | `(label 17, tc 5) (label 145, tc 0, [S])` |
| `h1` → `h2` on `p1:eth2` | `(label 145, tc 0, [S])` | `(label 145, tc 0, [S])` |
| `pe1` → `pe2` loopback on `pe1:eth1` | `(label 17, tc 0, [S])` | `(label 17, tc 5, [S])` |
| `pe1` → `pe2` loopback on `p1:eth2` | plain IPv4, no label | plain IPv4, no label |
| `h2` → `h1` reply arriving on `pe1:eth1` | `(label 144, tc 0, [S])` | `(label 144, tc 0, [S])` |

Three things to read from it:

- **The action changes only the top label.** Label 145 underneath keeps TC 0.
- **The marking lasts one hop.** `p1` pops label 17 (Penultimate Hop Popping (PHP)), so on the link to `pe2` the class is gone. The loopback ping has no label left at all.
- **Only frames *leaving* `eth1` are marked.** The reply that arrives on it still reads TC 0, because the filter is on the egress hook.

In a longer core, a Linux router in the middle would lose the class even without PHP. When it swaps a label, the kernel writes the new one with TC 0 instead of copying the old value ([af_mpls.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c), read from the source, not measured in this lab). A Linux core router would therefore need its own marking rule. If a class seems to vanish partway through a network, compare the TC on both sides of each router, as the table above does.

```figure
type: stack
title: h1's echo request after Task 1, labels and TC hop by hop (captured)
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Transport label, bytes: 4, highlight: true}
  - {name: VPN label, bytes: 4}
  - {name: IPv4 + ICMP, bytes: 84}
hops:
  - {at: "pe1 → p1", values: {Transport label: "17, TC 5", VPN label: "145, TC 0, S", IPv4 + ICMP: "192.168.1.10 → .2.10"}}
  - {at: "p1 → pe2", values: {VPN label: "145, TC 0, S", IPv4 + ICMP: "192.168.1.10 → .2.10"}, drop: [Transport label]}
```

> **Think about it:** Earlier in `mpls-ldp-php-explicit-null`, you saw that PHP strips the outer MPLS header on `p1–pe2`. If `pe2` needs to read `TC = 5` for egress customer queuing, which reserved label must `pe2` advertise to `p1` instead of Implicit Null?

```quiz
question: "Why does a core LSR queue on the MPLS TC rather than the customer's DSCP?"
choices:
  - text: "Because it can't see the DSCP under the labels without extra work, and the TC is the provider's own marking"
    correct: true
    why: "LSRs forward on the top label; the TC sits in it, and the provider sets it regardless of what the customer marked."
  - text: "Because DSCP is removed at the ingress PE"
    why: "The DSCP stays in the IP header untouched; it is just under the labels."
  - text: "Because TC has more classes than DSCP"
    why: "TC has 8 values, DSCP 64; TC is used because it is on top, not because it is richer."
```

```quiz
question: "pe1 marks the outer label TC 5. What TC does pe2 see on the p1–pe2 link in this lab?"
choices:
  - text: "5, carried all the way"
    why: "p1 pops the outer label (PHP), and the marking goes with it."
  - text: "The inner label's TC, 0, because p1 popped the marked outer label"
    correct: true
    why: "act_mpls rewrote only the top label. Explicit null, or marking the inner label too, would keep the class to pe2."
  - text: "No TC at all; the packet is plain IP"
    why: "The VPN label is still there; only the outer one was popped."
```

## Summary

- A core router reads only the label, so a packet's class of service has to travel in the label entry. The 3-bit Traffic Class (TC) field, once called EXP, carries it.
- The ingress PE maps the customer's DSCP to a TC value. Three bits allow only eight classes, so the core works with fewer and broader classes than the customer.
- The customer's own DSCP travels inside the packet, untouched.
- Marking alone changes nothing. A core router treats the class differently only if its outgoing interface has a policy that reads the TC.
- Linux writes TC 0 on every label it pushes. An action on the outgoing interface can rewrite the top label's TC just before the frame is sent.
- The mark on the outer label is lost when that label is popped or, on Linux, swapped.
- You marked outgoing frames with TC 5 and saw it on the wire: only the top label changed, only frames leaving the interface were marked, and the mark lasted one hop.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Traffic Class (TC) | The 3-bit class field in a label entry; tools may still print the old name, EXP | The 3-bit Traffic Class field (RFC 5462) |
| DSCP | The priority marking in the customer's IP header, hidden under the labels in the core | The 3-bit Traffic Class field (RFC 5462) |
| Expedited Forwarding (EF) | The class used for voice, DSCP 46, mapped here to TC 5 | The 3-bit Traffic Class field (RFC 5462) |
| clsact | A Linux queueing discipline that holds only classifiers, with a hook on the way out | The 3-bit Traffic Class field (RFC 5462) |
| act_mpls | The Linux traffic control action that rewrites the outer label's TC | The 3-bit Traffic Class field (RFC 5462) |
| E-LSP | A label path on which the TC bits give the packet's class | The 3-bit Traffic Class field (RFC 5462) |
| L-LSP | A label path that serves one class, so the label itself gives the class | The 3-bit Traffic Class field (RFC 5462) |
| Pipe and Uniform | Models for whether the provider's or the customer's marking counts at the far end | The 3-bit Traffic Class field (RFC 5462) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-l3vpn-tc-bits
```

## Security lens

- Suppose an ingress PE trusts customer DSCP markings blindly and copies them straight into MPLS TC bits. A customer can then mark all bulk traffic as `TC = 5` (EF), and starve other tenants' voice and control-plane traffic across the shared core.
- An attacker who injects raw MPLS frames on a misconfigured edge port can forge `TC = 6` or `TC = 7` (network control). Those frames then compete with Intermediate System to Intermediate System (IS-IS) and Label Distribution Protocol (LDP) packets.
- Notice it: `tc -s filter show dev eth1 egress` shows how many packets are being marked, and packet capture on `pe1–p1` confirms the `Exp` (TC) value on the wire.
- Stop it: police and re-mark customer traffic at the ingress PE trust boundary (`qos`), reserve `TC = 6/7` strictly for router-originated control plane traffic, and block MPLS input on all customer-facing ports.

## Further consideration

1. **Uniform vs Pipe DiffServ models (RFC 3270):** In this lab, `tc` marked only the outer MPLS TC bits without touching the customer's inner IPv4 DSCP value. RFC 3270 §2.6.2 says the **Pipe** model suits a VPN whose sites don't share the provider's Diff-Serv policy. Why would the **Uniform** model be a poor fit there?
2. **Inner vs outer TC bits:** On a two-label Layer 3 Virtual Private Network (L3VPN) stack, `act_mpls modify tc 5` updates the topmost label. When `p1` performs PHP and pops the outer label, what TC value remains on the inner VPN label unless `pe1` also marked it or `pe2` used Explicit Null?

## Reference

- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462.html): Multiprotocol Label Switching (MPLS) Label Stack Entry: "EXP" Field Renamed to "Traffic Class" Field
- [RFC 3270](https://www.rfc-editor.org/rfc/rfc3270.html): Multi-Protocol Label Switching (MPLS) Support of Differentiated Services; [§1.2–1.3](https://www.rfc-editor.org/rfc/rfc3270.html#section-1.2) E-LSPs and L-LSPs (Going deeper)
- [RFC 5462 §1](https://www.rfc-editor.org/rfc/rfc5462.html#section-1): L. Andersson and R. Asati, February 2009: how the field got its first name and why it changed (Concepts)
- [RFC 3270 §2.6](https://www.rfc-editor.org/rfc/rfc3270.html#section-2.6): the Pipe, Short Pipe and Uniform models (Going deeper)
- [RFC 5129 §1.1](https://www.rfc-editor.org/rfc/rfc5129.html#section-1.1): B. Davie and others, Explicit Congestion Marking in MPLS, January 2008: sharing the three bits with congestion marking (Concepts)
- [Linux commit 1f211a1b929c](https://github.com/torvalds/linux/commit/1f211a1b929c804100e138c5d3d656992cfd5622): D. Borkmann, the clsact qdisc, January 2016; [commit 2a2ea50870ba](https://github.com/torvalds/linux/commit/2a2ea50870baa3fb4de0872c5b60828138654ca7): J. Hurley, MPLS actions in traffic control, July 2019 (Concepts)
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): a swapped label is written with TC 0 (What crossed the wire)
- [Linux `tc-mpls(8)` manual](https://man7.org/linux/man-pages/man8/tc-mpls.8.html): `action mpls modify tc`
- [RFC 4594 §2.3, Figure 3](https://www.rfc-editor.org/rfc/rfc4594.html#section-2.3): DSCP to service class recommendations (Concepts table)
- [Linux net/mpls/mpls_iptunnel.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/mpls_iptunnel.c): labels pushed by the kernel are encoded with TC 0
- Live output from this lab (FRR 10.4.1, kernel 6.8): `show mpls table` and `ip route show` on `pe1`, `tc -s filter show dev eth1 egress`, and `tcpdump -e` on `pe1:eth1` and `p1:eth2` before and after Task 1
