# Penultimate Hop Popping vs Explicit Null

## Before you start

- `mpls-ldp-lib-lfib`: Label Distribution Protocol (LDP) running across all four routers, with push, swap and Penultimate Hop Popping (PHP) active.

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

The catch: popping the shim header also throws away its 3-bit **Traffic Class (TC)** field. (RFC 3032 called it **Experimental (EXP)**; RFC 5462 renamed it.) A provider may mark QoS in the TC bits and leave the customer's own marking, the IP Differentiated Services Code Point (DSCP), untouched. Then popping at `p2` erases the provider's marking before `pe2` sees the packet.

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

1. `pe2` advertises `exp-null` (`0`).
2. `p2` swaps to `0` and keeps the TC bits. Its Label Forwarding Information Base (LFIB) entry, the table it forwards labels with, changes from pop to swap.
3. `pe2` reads the TC, pops `0`, and forwards the IPv4 packet.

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

Notice that the inner IPv4 Time to Live (TTL) stays at `63` across the core: the routers only decrement the label's TTL. When `pe2` pops label `0`, the kernel copies the label's decremented TTL (`60`) into the IPv4 header (`mpls_egress()` in `af_mpls.c`, because `net.mpls.ip_ttl_propagate` defaults to on). The IP stack then forwards the packet to `h2` and takes one more off, so `h2` receives TTL `59`. Under PHP it received `60`: `p2` popped, and `pe2` made only the IP decrement. That second decrement is why the traceroute later in this lab grows by one hop.

<details class="deeper"><summary>Going deeper: DiffServ Pipe models, RFC 4182, and Linux TTL hops</summary>

RFC 3270 describes three ways a provider can carry its own QoS marking across the core next to the customer's. They differ in one question: at the exit, which marking picks the queue towards the customer?

| Model | At the ingress Provider Edge (PE) | Inside the core | At the egress PE | Needs the label on the last hop? |
|---|---|---|---|---|
| **Uniform** | copy DSCP into TC | queue on TC; may re-mark TC | the final marking ends up in the DSCP | no: with PHP the penultimate router writes the class into the exposed header (§2.6.3) |
| **Pipe** | set TC by provider policy | queue on TC | queue on **TC**, leave DSCP untouched | **yes**: RFC 3270 says the Pipe model "operates only without PHP" |
| **Short-Pipe** | set TC by provider policy | queue on TC | queue on the customer's **DSCP** | no: it "can also operate with PHP" |

So Explicit Null matters for the Pipe model, where the egress PE must still read the provider's TC. Short-Pipe works with PHP because the egress decision uses the inner IP header, which survives the pop.

RFC 3032 originally allowed Explicit Null only at the bottom of the label stack (`S=1`). RFC 4182 made Explicit Null legal anywhere in the stack, so it can also sit on top of an inner Layer 3 Virtual Private Network (L3VPN) service label (`S=0`). Its stated reason is exactly the Pipe model: an egress binding Explicit Null to a tunnel produces such packets.

On Linux (`mpls_router`), Explicit Null adds one extra TTL hop in `traceroute`: `pe2` decrements the MPLS TTL while popping Label `0`, and the IPv4 stack decrements IP TTL a second time. Compare **Traceroute h1 → h2 (Explicit Null)** (6 hops) against **Traceroute h2 → h1 (PHP)** (5 hops). Also note that Linux's `net/mpls/af_mpls.c` silently drops expired MPLS frames instead of sending Internet Control Message Protocol (ICMP) Time Exceeded, so `p1` and `p2` print `*`.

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
    why: "That is what PHP does. Explicit null costs the egress router an extra label lookup."
  - text: "So that the egress router still sees the TC marking the core used, without touching the customer's DSCP"
    correct: true
    why: "With PHP the TC disappears one hop early; with label 0 the egress Provider Edge (PE) router can still queue on it. RFC 3270's Pipe model needs exactly that."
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
- Explicit Null also forces the egress LER to perform two lookups (label pop + IP lookup), slightly increasing data-plane work on the edge router.
- Notice it: `show mpls ldp ipv4 binding` on penultimate routers (`p2`) shows `exp-null` vs `imp-null`, and `show mpls table` confirms which labels swap to `IPv4 Explicit Null`.
- Stop it: accept MPLS frames (`net.mpls.conf.<iface>.input=1`) only on authenticated core-facing interfaces, and re-mark QoS trust boundaries at the ingress LER.

## Further consideration

1. **PHP vs Explicit Null in a Layer 3 Virtual Private Network (L3VPN):** With a two-label stack (outer LDP + inner VPN label), does PHP expose the customer IP packet on `p2–pe2`, and why did RFC 4182 relax RFC 3032's bottom-of-stack rule?
2. **Lookup cost vs QoS fidelity:** Whether popping Explicit Null costs anything depends on the platform: many hardware forwarding chips handle the extra pop without slowing down, while software forwarding pays for one more lookup. Yet many providers still keep PHP by default. When is Explicit Null genuinely worth enabling across a backbone?

## Reference

- [RFC 3031 §3.16](https://www.rfc-editor.org/rfc/rfc3031#section-3.16): Penultimate Hop Popping
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): Reserved labels — IPv4 Explicit Null (`0`) and Implicit Null (`3`)
- [RFC 4182](https://www.rfc-editor.org/rfc/rfc4182): Removing the bottom-of-stack restriction on MPLS Explicit Null labels
- [RFC 5462](https://www.rfc-editor.org/rfc/rfc5462): Renaming the MPLS EXP field to Traffic Class (TC)
- [FRR 10.4 LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `label local advertise explicit-null`
