# Ordered vs Independent label distribution control

## Introduction

**The problem.** By default, a Label Distribution Protocol (LDP) router hands its neighbors a
label for a destination as soon as its routing knows the destination, whether or not the router
after it has a label too. If the label path is broken further down, the routers before the break
keep sending labeled traffic into it, and nobody at the start of the path is told. Ordered control
is the other answer: a router hands out a label only once the path behind it is complete.

**Where it came from.** `mpls-primer` and `mpls-reading-mpls-and-ldp` tell the Multiprotocol Label
Switching (MPLS) and LDP stories. The MPLS architects deliberately offered both modes and left the
choice to each router; the first section of Concepts gives their reasons
([Request for Comments (RFC) 3031 §3.19](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.19)). Operators used both.
In the working group's 2004 survey, both modes were in use, and five of the 11 networks ran them side
by side ([RFC 5037 §2.3](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3)).

**Where this lab fits.** This is the fourth lab of the `mpls-ldp` series, after
`mpls-ldp-php-explicit-null`. You switch the whole core to ordered control and break a link to see
the difference. The next lab, `mpls-ldp-label-filtering`, cuts down which labels are handed out at all.

## Before you start

- `mpls-ldp-php-explicit-null`: implicit and explicit null, the two ways an egress router asks for its label. That lab leaves the Label Distribution Protocol (LDP) running across all four routers, with Explicit Null on `pe2`.
- From the earlier LDP labs: how a Label Mapping message gives a neighbor a label for a prefix, and which table holds the labels heard and which the labels used.

## Scenario

All four routers (`pe1`, `p1`, `p2`, `pe2`) now run LDP with `pe2` advertising Explicit Null. They use FRRouting (FRR)'s default **Independent Control** mode: every router advertises a local label for every Interior Gateway Protocol (IGP) prefix at once, even if the downstream link (the one toward the destination) has no LDP binding. In this lab you switch the entire core to **Ordered Label Distribution Control** so Label Switched Paths (LSPs) build strictly egress-to-ingress.

| Node | Role | Loopback (`lo`) | Core Interfaces |
|------|------|-----------------|-----------------|
| `pe1` | Ingress/egress Label Edge Router (LER) | `10.255.0.1/32` | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress/ingress LER | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2` |

## Concepts for this lab

For the full background on LDP modes, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### Independent vs Ordered label distribution control

Suppose LDP breaks on `p2–pe2` while Intermediate System to Intermediate System (IS-IS) stays up. Should `p1` still hand `pe1` a label for `10.255.0.4/32` even though `p2` has no label from `pe2`? **Label Distribution Control Mode** (Request for Comments (RFC) 5036 §2.6.1) defines the two answers. The question underneath is: when may a router tell its upstream neighbors "send me label X for this prefix"? For any one label, the router that sends the packets is **upstream** and the router that receives them is **downstream** ([RFC 3031 §3.2](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.2)).

- **Independent Control** (FRR and Cisco Internetwork Operating System (IOS) default): Advertises a local label for an IGP Forwarding Equivalence Class (FEC) immediately without waiting for the downstream next hop. Fast to converge, but an upstream router can push labels toward a broken LSP, silently blackholing Virtual Private Network (VPN) traffic.
- **Ordered Control** (Junos default; optional in FRR): Advertises a label **only** if the router is egress for that prefix *or* already holds a downstream next-hop binding. Every LSP builds strictly egress-to-ingress (`pe2 → p2 → p1 → pe1`), like a relay team confirming each runner is ready before passing the baton.

**Why both exist.** Independent control works the way the Internet Protocol (IP) does: each router decides alone and relies on routing to converge quickly. Ordered control is for when you must know something about the whole path before you use it, for instance that it is complete or that it doesn't loop ([RFC 3031 §3.19](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.19)). The architects left the choice to each router, since the two can talk to each other.

**What each costs.** Operators have reported "silent failures" as a protocol problem: with independent control, a break isn't passed on to the head of the LSP ([RFC 5037 §2.6](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.6)). That is the failure this lab is about. The price of avoiding it is slower convergence, which FRR's own documentation points out.

The same page says IOS uses independent control by default while Juniper implements ordered control ([FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html)).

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

### Who is the egress, and what "downstream binding" means

Under Ordered Control the rule (RFC 5036 §2.6.1.2) has two halves, and each router checks them per FEC:

1. **Am I the egress for this FEC?** A router is the egress if the prefix is one of its own: a connected subnet or its loopback. `pe2` is the egress for `10.255.0.4/32` and `192.168.2.0/24`, so it may advertise a label for them at once.
2. **If not, do I already hold a label from my next hop?** `p2`'s IS-IS next hop for `10.255.0.4/32` is `pe2`. Only once `pe2`'s Label Mapping for that FEC is in `p2`'s Label Information Base (LIB) may `p2` advertise its own label upstream.

The RFC adds two kinds of egress that this lab doesn't show: a router whose next hop is outside the label switching network, and one where the route crosses a routing boundary, such as an area or another autonomous system ([RFC 5036 §2.6.1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.1.2)). The lesson's own reading of why they exist: without them, an LSP toward an outside prefix could never start, because nobody inside would own it.

So for a FEC three hops away, labels appear in a strict wave: `pe2`, then `p2`, then `p1`, then `pe1` can push. The cost is time: each hop waits for the one below it, so on a long path the LSP takes slightly longer to come up after a change. The gain is that whenever `pe1` holds a label for `10.255.0.4/32`, every router on the way has one too.

Each step of that wave is one **Label Mapping** message (RFC 5036 §3.5.7) on the Transmission Control Protocol (TCP) session between two neighbors. It carries two things: *which* traffic (a FEC Type-Length-Value (TLV) field holding the prefix) and *which label* to put on it (a Label TLV). Here is the first message of the wave, `pe2` telling `p2` about its own loopback:

```figure
type: header
title: LDP Label Mapping from pe2 to p2 for 10.255.0.4/32
note: "Layout from RFC 5036 §3.5.7 (message), §3.4.1 (FEC TLV) and §3.4.2.1 (Generic Label TLV)."
fields:
  - {name: U, bits: 1, value: 0, about: "Unknown-message bit"}
  - {name: Message Type, bits: 15, value: "0x0400", highlight: true, about: "Label Mapping"}
  - {name: Message Length, bits: 16, value: 24, about: "bytes after this field"}
  - {name: Message ID, bits: 32, about: "pe2's number for this message"}
  - {name: U F, short: UF, bits: 2, value: "0 0", about: "Unknown and forward bits of the TLV"}
  - {name: FEC TLV type, bits: 14, value: "0x0100"}
  - {name: FEC TLV length, bits: 16, value: 8}
  - {name: Element type, bits: 8, value: "2 (Prefix)"}
  - {name: Address family, bits: 16, value: "1 (IPv4)"}
  - {name: PreLen, bits: 8, value: 32, about: "prefix length in bits"}
  - {name: Prefix, bits: 32, value: 10.255.0.4, highlight: true, about: "padded to a whole byte"}
  - {name: U F, short: UF, bits: 2, value: "0 0"}
  - {name: Label TLV type, bits: 14, value: "0x0200", about: "Generic Label"}
  - {name: Label TLV length, bits: 16, value: 4}
  - {name: Label, bits: 20, highlight: true, about: "the label p2 must put on packets for this FEC when sending them to pe2"}
  - {name: Unused, bits: 12, value: 0}
```

Read the label from the receiver's side: it is the label `p2` must *push or swap to* when it sends a packet for `10.255.0.4/32` to `pe2`.

Under ordered control, the arrival of this message is the event that lets `p2` allocate its own label for the FEC and send its own Label Mapping to `p1`, carrying a label `p2` chose itself.

The message types that undo a binding have the same shape: a **Label Withdraw** (type `0x0402`) sent downstream-to-upstream says "stop using my label for this FEC", and the **Label Release** (type `0x0403`) sent back says "done, I no longer hold it" (RFC 5036 §3.5.10, §3.5.11).

### What happens on a break: Withdraw and Release

Ordered Control also runs in reverse. If `p2` loses `pe2`'s binding (the session drops, or `pe2` withdraws it), `p2` no longer satisfies the rule, so it sends a **Label Withdraw** for the FEC to `p1`. `p1` removes the binding, answers with a **Label Release**, and since *its* downstream binding is now gone, it withdraws from `pe1` in turn. Within a few messages, no router upstream of the break holds a label for that FEC.

The Release is not just an acknowledgment. Until it arrives, the router that withdrew the label should not reuse the number ([RFC 5036 §7](https://www.rfc-editor.org/rfc/rfc5036.html#section-7), item 23, and Appendix A.1.14). The RFC gives no reason; the likely one (our reasoning) is that a neighbor still using the old binding could otherwise send traffic down a new path.

The cascade itself is spelled out in the RFC's procedure for a received withdraw ([RFC 5036 Appendix A.1.5](https://www.rfc-editor.org/rfc/rfc5036.html#appendix-A.1.5)). That is the protocol as written. The exploration after Task 1 lets you check how far FRR 10.4 follows it.

What `pe1` does next depends on the traffic. Plain Internet Protocol (IP) traffic to `10.255.0.4` is sent unlabeled along the IS-IS path. Traffic that *needs* a label, such as a VPN packet whose Border Gateway Protocol (BGP) next hop is `10.255.0.4`, has no LSP to ride, so the Provider Edge (PE) router treats that next hop as unusable instead of pushing into a black hole (FRR marks a VPN route's next hop valid only when it resolves over a labeled path, `bgpd/bgp_nht.c`).

That is the whole point: the failure becomes visible at the edge.

<details class="deeper"><summary>Going deeper: what Independent Control does with the same break</summary>

Under Independent Control, `p2` keeps advertising its local label for `10.255.0.4/32` to `p1` even with no label from `pe2`. `p1` and `pe1` see a complete-looking chain and keep pushing. At `p2`, a packet arrives with `p2`'s label and there is no outgoing label to swap to; what `p2` does then depends on the implementation.

RFC 3031 calls dropping the packet the only safe choice unless forwarding it unlabeled is known to be harmless, because on an explicitly routed LSP it could loop, and the packet's own header may not give this router enough to forward it correctly ([RFC 3031 §3.22](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.22)).

If `p2` simply popped the label, what lies underneath would be the VPN label of Layer 3 Virtual Private Network (L3VPN) traffic, which `p2` has no entry for, or customer IP that `p2` has no route for, and there is still no working LSP towards `pe2`. Either way the traffic is lost while every control-plane table upstream looks healthy.

Mixing the modes in one domain is legal: each router applies its own rule. But the protection only holds on routers running Ordered Control. A single Independent router in the middle of the path will keep advertising its label after a downstream break and hide it from everything upstream. RFC 3031 says as much: unless every router in the LSP uses ordered control, the network behaves largely as if none did ([RFC 3031 §3.19](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.19)).

</details>

```show
title: "Independent control hides a broken LSP"
text: Simulated. The LDP session p2–pe2 is down while IS-IS on that link stays up, before Task 1.
start:
  ports:
    p2:eth2: {text: "LDP down", tone: bad}
tables:
  "label for 10.255.0.4/32":
    columns: [router, has downstream label, advertises upstream]
    rows:
      - [p2, "no", "?"]
      - [p1, "yes (p2's)", "?"]
simulate:
  - caption: Under independent control p2 advertises a label for pe2's loopback anyway, because IS-IS has a route for it. p1 does the same towards pe1.
    send:
      - {from: p2, to: p1, label: "Label Mapping", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.3:0", FEC: 10.255.0.4/32, label: "p2's label"}}
      - {from: p1, to: pe1, label: "Label Mapping", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.2:0", FEC: 10.255.0.4/32, label: "p1's label"}}
    tables: {"label for 10.255.0.4/32": {set: [[p2, "no", "yes"], [p1, "yes (p2's)", "yes"]]}}
  - caption: pe1 sees a complete-looking LSP and pushes a label. p2 has no outgoing label, so the packet leaves p2 unlabeled. A VPN packet would arrive at pe2 without the label that says which Virtual Routing and Forwarding (VRF) table it belongs to, and die.
    send:
      - {path: [pe1, p1, p2], label: "[label] VPN packet", color: "#e8590c", pdu: {proto: MPLS + VPN packet, transport label: "p1's label", note: "looks fine at pe1"}}
      - {from: p2, to: pe2, label: "unlabeled", color: "#c92a2a", drop: "no LSP to pe2", pdu: {proto: VPN packet, transport label: "none (p2 had no label)"}}
```

```show
title: "Ordered control: the withdrawal reaches the ingress"
text: Simulated, after Task 1, as RFC 5036 describes it. The same failure; now each router advertises only what it can carry. The exploration after Task 1 shows how far FRR 10.4 follows this.
start:
  ports:
    p2:eth2: {text: "LDP down", tone: bad}
simulate:
  - caption: p2 loses pe2's binding for 10.255.0.4/32. With ordered control it may no longer advertise a label for it, so it withdraws its own.
    send:
      - {from: p2, to: p1, label: "Label Withdraw", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, LDP ID: "10.255.0.3:0", FEC: 10.255.0.4/32}}
  - caption: p1 now has no downstream binding either, and withdraws towards pe1.
    send:
      - {from: p1, to: pe1, label: "Label Withdraw", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, LDP ID: "10.255.0.2:0", FEC: 10.255.0.4/32}}
  - caption: pe1 knows there is no LSP to pe2. Services that need one, such as a VPN whose next hop is pe2, can be marked down or moved to another path instead of black-holing silently.
```

## Turn on ordered control, then break a link

With Independent Control, a broken downstream LDP session can stay hidden from `pe1`. `p1` still advertises a label for `10.255.0.4/32`, so `pe1` keeps pushing Multiprotocol Label Switching (MPLS) traffic into a dead end. Ordered Control is meant to fix that. Under RFC 5036, if `p2` loses its binding from `pe2`, the withdrawal cascades upstream to `p1` and then `pe1`. The exploration after Task 1 lets you check how far FRR 10.4 actually goes.

```show
title: Ordered Control builds LSPs strictly egress-to-ingress
text: Step through Ordered Control building the LSP for 192.168.2.0/24, one router at a time from the egress.
simulate:
  - caption: pe2 is the egress for 192.168.2.0/24, so it may advertise a binding at once. It sends its Label Mapping to p2.
    send:
      - {from: pe2, to: p2, label: "1. Egress binds 192.168.2.0/24", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, sender: "pe2 (egress)"}, tag: [sender]}
  - caption: Under Ordered Control, p2 advertises a label only once it holds one from its own next hop. It now has pe2's, so it sends its Label Mapping to p1.
    send:
      - {from: p2, to: p1, label: "2. p2 binds after rx from pe2", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, sender: p2}, tag: [sender]}
  - caption: p1 waits for p2 in the same way, then advertises to pe1. A label at pe1 now promises a complete path to the egress; if any link's binding is missing, nothing upstream of it gets a label.
    send:
      - {from: p1, to: pe1, label: "3. p1 binds after rx from p2", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, FEC: 192.168.2.0/24, sender: p1}, tag: [sender]}
```

**Predict:** Every link is healthy when you turn on ordered control. Will `pe1` still hold an `In Use` binding for `192.168.2.0/24`, and will **Ping h1 → h2** notice anything? Then, for the exploration: when you break LDP on `p2–pe2`, whose LIB will you look at to find out whether the withdrawal really reached the ingress?

**Task 1.** Enable `ordered-control` under `mpls ldp` on all four routers (`pe1`, `p1`, `p2`, `pe2`):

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

Verify the running LDP configuration and confirm bindings remain healthy on `pe1`:

```on:pe1
show running-config ldpd
show mpls ldp ipv4 binding 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show mpls ldp bindings 192.168.2.0 24
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: show router ldp bindings prefix 192.168.2.0/24
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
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

Because `p2` lost its downstream binding from `pe2`, Ordered Control makes `p2` withdraw its label from `p1`: `p1`'s LIB now has no remote label for the FEC, and its Label Forwarding Information Base (LFIB) has no entry for its own label `20`:

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.4/32        0.0.0.0         20          -                 no
```

> **Your label numbers may differ.** The labels shown here come from one run of the lab. FRR's `zebra` hands out label blocks in the order the daemons ask for them, and each daemon picks labels from its block in the order it learns prefixes, so the numbers can change between starts (`show debugging label-table` shows which blocks each daemon got). What each label does, push, swap or pop, does not change.

Now look one hop further up, on `pe1`, and ping across:

```on:pe1
show mpls ldp ipv4 binding 10.255.0.4/32
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.4/32        10.255.0.2      20          20               yes
```

```show
title: "What FRR 10.4 really sent when p2 dropped eth2"
text: "A real run after Task 1, captured on p1 and on p2's eth2 while p2 took eth2 out of LDP. Compare it with the RFC's version above: the last message is not the one the RFC expects."
scene:
  type: ladder
  parties: [{pe1: "pe1 (10.255.0.1)"}, {p1: "p1 (10.255.0.2)"}, {p2: "p2 (10.255.0.3)"}, {pe2: "pe2 (10.255.0.4)"}]
  from: "mpls-ldp-ordered-control after Task 1, tcpdump -v on p1 and p2:eth2, tcp port 646"
simplifies: "TCP acknowledgments are left out; the four Releases are one arrow. Labels are from one run and can differ in yours."
simulate:
  - caption: "p2 takes eth2 out of LDP. The LDP session p2–pe2 closes (pe2 ends the TCP connection), so p2 loses pe2's labels. IS-IS on that link stays up."
    send:
      - {from: pe2, to: p2, label: "TCP FIN (session closes)", color: "#868e96"}
    mark: {p2: {text: "no label from pe2", tone: bad}}
  - caption: "Ordered control works on p2: it may no longer offer a label it cannot carry, so it takes back (Label Withdraw) label 19 for 10.255.0.4/32 and label 21 for 192.168.2.0/24."
    send:
      - {from: p2, to: p1, label: "take back 19 and 21 (Withdraw)", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, LDP ID: "10.255.0.3:0", FEC: 10.255.0.4/32, label: 19}, tag: [FEC, label]}
  - caption: "In the same burst p2 also withdraws label 3 for the same two prefixes."
    send:
      - {from: p2, to: p1, label: "take back label 3 (Withdraw)", color: "#c92a2a", pdu: {proto: LDP Label Withdraw, LDP ID: "10.255.0.3:0", FEC: 10.255.0.4/32, label: 3}}
  - caption: "p1 confirms all four take-backs with Label Releases. p1's LIB now has no remote label for 10.255.0.4/32 (In Use: no)."
    send:
      - {from: p1, to: p2, label: "confirm ×4 (Release)", color: "#868e96"}
    mark: {p1: {text: "no outgoing label", tone: bad}}
  - caption: "The RFC now expects p1 to withdraw towards pe1. FRR 10.4's p1 sends a Label Mapping instead, offering its labels 19 and 21 again."
    send:
      - {from: p1, to: pe1, label: "19 and 21 again (Mapping)", color: "#e8590c", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.2:0", FEC: 10.255.0.4/32, label: 19}, tag: [label]}
  - caption: "So pe1 keeps label 19 for 10.255.0.4/32, In Use: yes, and keeps pushing it. p1 has nothing to swap it to: the break is hidden at pe1 and the traffic dies at p1."
    mark: {pe1: {text: "still pushes 19", tone: bad}}
```

Here FRR 10.4 stops short of the RFC: `p1` does not withdraw its own label from `pe1`, even after the `pe1–p1` session is cleared and rebuilt. `pe1` keeps pushing label `20`, `p1` has nothing programmed for it, and **Ping h1 → h2** fails.

With `no ordered-control` on `p1` and `p2`, `p2` instead advertises implicit null for the FEC, `p1` pops, `p2` routes the plain IP packet over IS-IS and the ping works. A VPN packet would still die at `p2`, with its VPN label exposed.

Restore `eth2` on `p2` before running checks:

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

<details class="deeper"><summary>Going deeper: where FRR's code stops the cascade</summary>

The FRR 10.4 source explains the difference between the two routers. When a session goes down, the label engine withdraws the affected labels from *every* other neighbor. That is what happened on the router next to the break, which is why its upstream neighbor heard about it.

When a Label Withdraw *arrives*, a different function runs. It also loops over the other neighbors, but it sends a withdraw only to a neighbor that is itself a next hop for the prefix. Seen from the router one hop back, the ingress is behind it, not ahead of it on the way to the far edge, so the ingress is skipped ([FRR source, lde_lib.c and lde.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/lde_lib.c)). The RFC's procedure has no such condition: it withdraws from each peer that was sent a mapping depending on the withdrawn label.

This is our reading of the code beside the capture above, not a statement by the FRR project.

</details>

### What happened

With `ordered-control`, `p2` stopped advertising its label for `pe2`'s prefixes to `p1` once its own downstream binding from `pe2` was gone: the first step of the egress-to-ingress rule. RFC 5036 expects `p1` to follow with a withdraw towards `pe1`; in this lab FRR 10.4's `p1` kept its label advertised, so the break became a black hole at `p1` rather than a visible failure at `pe1`. The lesson holds for the protocol, and the lab shows why you verify it on your own routers: check the LIB on the ingress, not only next to the break.

> **Think about it:** Ordered Control prevents an incomplete LSP when LDP fails downstream, but what if IS-IS comes up on a restored link *before* LDP finishes its TCP session? You will solve that exact race condition with **LDP–IGP Synchronization** in `mpls-ldp-ldp-igp-sync`.

```quiz
question: "Under ordered control, when may p1 advertise a label for 10.255.0.4/32 to pe1?"
choices:
  - text: "As soon as IS-IS has a route for 10.255.0.4/32"
    why: "That is independent control, FRR's default."
  - text: "Only once it holds a label for that FEC from its downstream next hop, p2"
    correct: true
    why: "Ordered control builds the LSP from the egress back, one confirmed hop at a time."
  - text: "Only after pe1 asks for it"
    why: "Asking is Downstream on Demand, a different setting; FRR uses Downstream Unsolicited in both modes."
```

```quiz
question: "What is the main cost of ordered control?"
choices:
  - text: "LSPs carry an extra label"
    why: "The label stack is the same in both modes."
  - text: "LSPs take a little longer to come up, since each hop waits for the one downstream"
    correct: true
    why: "Bindings travel hop by hop from the egress, so setup is slower than when every router advertises at once."
  - text: "It needs the Resource Reservation Protocol (RSVP)"
    why: "It is an LDP mode; nothing else is needed."
```

## Summary

- The control mode decides when a router may advertise a label for a prefix to its upstream neighbors.
- Under independent control, a router advertises a label as soon as it has a route. LSPs come up fast, but a break further down can stay hidden from the ingress.
- Under ordered control, a router advertises a label only if it is the egress for the prefix or already holds a label from its next hop. LSPs build from the egress back to the ingress.
- When a router under ordered control loses its downstream label, RFC 5036 has it withdraw its own, and the withdrawal passes upstream until the ingress knows the LSP is gone.
- Ordered control protects an LSP only if every router on it uses that mode. One router with independent control can hide the break from everything upstream.
- You turned ordered control on across the core and then broke LDP between p2 and pe2. p2 withdrew its label as expected.
- In that run FRR 10.4's p1 did not pass the withdrawal on, so pe1 kept pushing a label into a black hole. Check the label table on the ingress, not only next to the break.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Independent control | Advertising a label for a prefix at once, without waiting for the next hop's label | Independent vs Ordered label distribution control |
| Ordered control | Advertising a label only as the egress or after the next hop has sent one | Independent vs Ordered label distribution control |
| Upstream and downstream | For one label, the router that sends the packets and the router that receives them | Independent vs Ordered label distribution control |
| Egress for a FEC | A router that owns the prefix, as a connected subnet or its loopback | Who is the egress, and what "downstream binding" means |
| Downstream binding | The label a router holds from its next hop for a prefix | Who is the egress, and what "downstream binding" means |
| Label Withdraw | The message that says stop using my label for this FEC | Who is the egress, and what "downstream binding" means |
| Label Release | The answer that says the label is no longer held | Who is the egress, and what "downstream binding" means |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-ordered-control
```

## Security lens

- Under Independent Control, a single-link LDP denial-of-service attack (such as resetting TCP/646 on `p2–pe2`) can leave upstream routers advertising valid-looking labels into a black hole, turning a localized link attack into silent VPN traffic loss.
- Even with Ordered Control, cascading label withdrawals across a large core can amplify control-plane churn if an attacker flaps an LDP session repeatedly.
- Notice it: `show mpls ldp ipv4 binding <prefix>` shows missing downstream labels (`no` active binding), and `show running-config ldpd` confirms whether `ordered-control` is active.
- Stop it: run `ordered-control` consistently across the domain, pair it with LDP–IGP synchronization (`mpls-ldp-ldp-igp-sync`), and protect LDP TCP sessions with authentication and Generalized TTL Security Mechanism (GTSM).

## Further consideration

1. **Mixed-vendor domains:** Cisco IOS defaults to Independent Control while Juniper Junos defaults to Ordered Control. What happens if you mix both modes in the same LDP domain during a downstream link failure?
2. **Ordered Control vs LDP–IGP Sync:** Ordered Control withdraws a broken LSP, which stops `pe1` from pushing a label — but if IS-IS still prefers the broken link, what happens to Layer 3 Virtual Private Network (L3VPN) traffic across a BGP-free core unless IS-IS also raises the link metric?

## Reference

- [RFC 5036 §3.4.1, §3.4.2.1, §3.5.7, §3.5.10, §3.5.11](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.7): FEC and Generic Label TLVs, Label Mapping, Label Withdraw and Label Release messages and their layouts
- [RFC 5036 §2.6.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.1): Label Distribution Control Mode, Independent and Ordered control
- [RFC 5036 §7](https://www.rfc-editor.org/rfc/rfc5036.html#section-7) and Appendix A.1.5 and A.1.14: no label reuse before a Release, and the procedure for a received Label Withdraw
- [RFC 3031 §3.2](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.2): upstream and downstream routers
- [RFC 3031 §3.19, §3.22](https://www.rfc-editor.org/rfc/rfc3031.html#section-3.19): why both control modes exist, mixing them, and packets with no outgoing label
- [RFC 5037 §2.3, §2.6](https://www.rfc-editor.org/rfc/rfc5037.html#section-2.3): the October 2004 operator survey: control modes in use, silent failures
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `ordered-control` and `show mpls ldp ipv4 binding`; the default control modes of IOS and Juniper, and the convergence cost of ordered control
- [FRR source ldpd/lde_lib.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/lde_lib.c) and [ldpd/lde.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/lde.c): what happens when a Label Withdraw arrives and when a session goes down
- [FRR source bgpd/bgp_nht.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_nht.c): VPN next hops need a labeled path