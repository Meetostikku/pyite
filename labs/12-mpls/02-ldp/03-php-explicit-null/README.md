# Penultimate Hop Popping vs Explicit Null

## Scenario

Label Distribution Protocol (LDP) is now running across the entire four-router core (`pe1 — p1 — p2 — pe2`), and both edge routers advertise **Implicit Null** (Label `3`) so `p1` and `p2` strip the Multiprotocol Label Switching (MPLS) header one hop early. In this lab you switch `pe2` to **IPv4 Explicit Null** (Label `0`) so the outer MPLS header — and its Quality of Service (QoS) Traffic Class bits — survives all the way to `pe2`.

| Node | Role | Loopback (`lo`) | Core Interface |
|------|------|-----------------|----------------|
| `p2` | Penultimate Label Switching Router (LSR) for `pe2` | `10.255.0.3/32` | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress Label Edge Router (LER) | `10.255.0.4/32` | `eth1` `10.0.3.1/31` → `p2`, `eth2` `192.168.2.1/24` → `h2` |

`h1`, `pe1`, `p1`, and `h2` remain in place; leaving `pe1` at default Penultimate Hop Popping (PHP) lets you compare both directions side by side.

## Concepts for this lab

For the full background on reserved labels and MPLS QoS, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### Why PHP erases core QoS markings

**Penultimate Hop Popping (PHP)** (Request for Comments (RFC) 3031 §3.16) saves a second lookup on the egress router by having `p2` pop the label before sending plain Internet Protocol version 4 (IPv4) to `pe2`. The catch is that popping the shim header also discards its 3-bit **Traffic Class (TC)** field (originally called **Experimental (EXP)** in RFC 3032, renamed by RFC 5462). If the core marks QoS in MPLS TC bits instead of overwriting the customer's inner IP Differentiated Services Code Point (DSCP), popping at `p2` erases those TC bits before `pe2` sees the packet.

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

To keep the outer shim intact across the final hop, RFC 3032 §2.1 defines reserved label **0 (IPv4 Explicit Null)** (and `2` for Internet Protocol version 6 (IPv6)). Unlike Implicit Null (`3`), Label `0` **actually goes on the wire**: `pe2` advertises `exp-null` (`0`), `p2` swaps to `0` while keeping TC bits intact, and `pe2` reads TC, pops `0`, and forwards.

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
  - caption: pe2 replaces its implicit-null mappings with explicit null, label 0, for its own prefixes. The session stays up; only the bindings change.
    send:
      - {from: pe2, to: p2, label: "Label Mapping → 0", color: "#1c7ed6", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.4:0", FEC: 192.168.2.0/24, label: "0 (exp-null)"}, new: [label]}
  - caption: p2's LFIB entry changes from pop to "swap 21 for 0". The packet keeps a 4-byte shim, and its TC, on the last link.
    send:
      - {from: p2, to: pe2, label: "[0 TC5] IPv4", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: 0, TC: 5, S: 1, frame: 102 bytes}, tag: [label, TC]}
  - caption: pe2 reads TC 5 for its egress queueing, pops label 0 and does the IPv4 lookup itself.
    send:
      - {from: pe2, to: h2, label: "IPv4", color: "#2b8a3e", pdu: {proto: IPv4, destination: 192.168.2.10, queued as: "TC 5"}}
```

<details class="deeper"><summary>Going deeper: DiffServ Pipe models, RFC 4182, and Linux Time to Live (TTL) hops</summary>

RFC 3270 describes three ways a provider can carry its own quality of service (QoS) marking across the core next to the customer's. They differ in one question: at the exit, which marking picks the queue towards the customer?

| Model | At the ingress PE | Inside the core | At the egress Provider Edge (PE) | Needs the label on the last hop? |
|---|---|---|---|---|
| **Uniform** | copy DSCP into TC | queue on TC; may re-mark TC | the final marking ends up in the DSCP | no: with PHP the penultimate router writes the class into the exposed header (§2.6.3) |
| **Pipe** | set TC by provider policy | queue on TC | queue on **TC**, leave DSCP untouched | **yes**: RFC 3270 says the Pipe model "operates only without PHP" |
| **Short-Pipe** | set TC by provider policy | queue on TC | queue on the customer's **DSCP** | no: it "can also operate with PHP" |

So Explicit Null matters for the Pipe model, where the egress PE must still read the provider's TC. Short-Pipe works with PHP because the egress decision uses the inner IP header, which survives the pop.

RFC 3032 originally allowed Explicit Null only at the bottom of the label stack (`S=1`). RFC 4182 made Explicit Null legal anywhere in the stack, so it can also sit on top of an inner Layer 3 Virtual Private Network (L3VPN) service label (`S=0`). Its stated reason is exactly the Pipe model: an egress binding Explicit Null to a tunnel produces such packets.

On Linux (`mpls_router`), Explicit Null adds one extra Time to Live (TTL) hop in `traceroute`: `pe2` decrements MPLS Time to Live (TTL) while popping Label `0`, and the IPv4 stack decrements IP TTL a second time. Compare **Traceroute h1 → h2 (Explicit Null)** (6 hops) against **Traceroute h2 → h1 (PHP)** (5 hops). Also note that Linux's `net/mpls/af_mpls.c` silently drops expired MPLS frames instead of sending Internet Control Message Protocol (ICMP) Time Exceeded, so `p1` and `p2` print `*`.

</details>

## Before you start

- `mpls-ldp-lib-lfib`: LDP running across all four routers with Push, Swap, and PHP active.

## Penultimate Hop Popping vs Explicit Null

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
  - caption: The reply. pe2 pushes label 20 and p2 swaps it. pe1 still advertises implicit null, so p1 pops the label and sends plain IPv4 on p1–pe1, the old PHP behaviour.
    send:
      - {from: pe2, to: p2, label: "MPLS Label 20 (reply push)", color: "#c2255c", pdu: {proto: MPLS + IPv4, label: 20, S: 1}, tag: [label]}
      - {from: p2, to: p1, label: "MPLS Label 20 (swap)", at: 0.8, color: "#c2255c"}
      - {from: p1, to: pe1, label: "Plain IPv4 (PHP pop)", at: 1.6, color: "#c2255c", pdu: {proto: IPv4, Source IP: 192.168.2.10, Destination IP: 192.168.1.10}}
    ports: {p1:eth1: {text: PHP, tone: info}}
```

**Predict:** If you enable Explicit Null only on `pe2` (leaving `pe1` at default PHP), what will `p2`'s `show mpls table` display for `10.255.0.4/32` and `192.168.2.0/24`, and how will frame sizes on `p2–pe2` differ from `pe1–p1`?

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

Inspect `p2`'s Label Information Base (LIB) and Label Forwarding Information Base (LFIB):

```on:p2
show mpls ldp ipv4 binding
show mpls table
```

`p2` now shows `exp-null` in its LIB and `IPv4 Explicit Null` (kernel `as to 0`) in its LFIB for `pe2`'s prefixes (`10.255.0.4/32` and `192.168.2.0/24`), while `pe1`'s prefixes still use `implicit-null` on `p1`:

```text
 Inbound Label  Type  Nexthop   Outbound Label
 ---------------------------------------------------
 16             LDP   10.0.2.0  implicit-null
 17             LDP   10.0.2.0  16
 18             LDP   10.0.2.0  implicit-null
 19             LDP   10.0.3.1  IPv4 Explicit Null
 20             LDP   10.0.2.0  17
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

Run **Traceroute h1 → h2 (Explicit Null)** and **Traceroute h2 → h1 (PHP)** in **Tests** and compare the Time to Live (TTL) hop counts.

### What happened

Enabling `explicit-null` on `pe2` sent updated Label Mapping messages for its local prefixes (`10.255.0.4/32`, `192.168.2.0/24`, `10.0.3.0/31`), replacing `3` with `0` without dropping the LDP session. `p2` updated its LFIB (`21 as to 0 via inet 10.0.3.1 dev eth2`).

On `p2–pe2`, eastbound packets now carry a 4-byte MPLS header (`Label: 0, S: 1`) preserving TC bits all the way to `pe2`, while westbound packets on `pe1–p1` are still popped early by `p1`.

> **Think about it:** In the two traceroutes, `h1 → h2` (Explicit Null) takes **6 hops** while `h2 → h1` (PHP) takes **5 hops**. Why did keeping Label `0` on the last hop add an extra Time to Live (TTL) decrement on Linux?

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
    why: "That is what PHP does. Explicit null costs the egress router an extra label lookup."
  - text: "So that the egress router still sees the TC marking the core used, without touching the customer's DSCP"
    correct: true
    why: "With PHP the TC disappears one hop early; with label 0 the egress PE can queue on it (the Pipe and Short-Pipe models)."
  - text: "Because Linux can't forward PHP-popped packets"
    why: "Linux pops and forwards fine; this lab's westbound traffic uses PHP all the time."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-php-explicit-null
```

## Security lens

- If an attacker on an untrusted edge link can inject MPLS frames carrying Label `0` (Explicit Null) with elevated TC bits (e.g. `TC=5`), an egress router that accepts MPLS on that port will pop Label `0` and forward the inner IPv4 packet with priority queuing.
- Explicit Null also forces the egress Label Edge Router (LER) to perform two lookups (label pop + IP lookup), slightly increasing data-plane work on the edge router.
- Notice it: `show mpls ldp ipv4 binding` on penultimate routers (`p2`) shows `exp-null` vs `imp-null`, and `show mpls table` confirms which labels swap to `IPv4 Explicit Null`.
- Stop it: accept MPLS frames (`net.mpls.conf.<iface>.input=1`) only on authenticated core-facing interfaces, and re-mark QoS trust boundaries at the ingress LER.

## Further consideration

1. **PHP vs Explicit Null in L3VPN:** With a two-label stack (outer LDP + inner Virtual Private Network (VPN) label), does PHP expose the customer IP packet on `p2–pe2`, and why did RFC 4182 relax RFC 3032's bottom-of-stack rule?
2. **Lookup cost vs QoS fidelity:** Whether popping Explicit Null costs anything depends on the platform: many hardware forwarding chips handle the extra pop without slowing down, while software forwarding pays for one more lookup. Yet many providers still keep PHP by default. When is Explicit Null genuinely worth enabling across a backbone?

## Reference

- [RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031#section-3.16): Penultimate Hop Popping
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): Reserved labels — IPv4 Explicit Null (`0`) and Implicit Null (`3`)
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182): Removing the bottom-of-stack restriction on MPLS Explicit Null labels
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462): Renaming the MPLS EXP field to Traffic Class (TC)
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `label local advertise explicit-null`
