# MTU and the MPLS label stack

## Introduction

**The problem.** Every Multiprotocol Label Switching (MPLS) label adds 4 bytes to a packet, and
the host that sent the packet knows nothing about them. A host fills its packets to what its own
link allows, so a full-sized packet plus a label no longer fits a core link of the same size. Small
packets pass, large ones are dropped, and unless someone tells the sender, it keeps sending the same
size. This lab finds the exact byte where that happens and fixes it.

**Where it came from.** `mpls-primer` tells the MPLS story and `mpls-ldp-lib-lfib` showed the
4-byte header. How hosts learn a path's packet size, Path Maximum Transmission Unit (MTU) Discovery, is older than MPLS; a fold
in the first section of Concepts tells who devised it.

**Where this lab fits.** This is the seventh lab of the `mpls-ldp` series, after
`mpls-ldp-ttl-traceroute`. The bigger core links you set here make room for the two-label stack the
`mpls-l3vpn` series adds. The last lab of the series, `mpls-ldp-ldp-igp-sync`, closes the gap
between the routing protocol and the Label Distribution Protocol (LDP).

## Before you start

- `mpls-ldp-ttl-traceroute`: how a label carries its own Time to Live (TTL). That lab leaves the Label Distribution Protocol (LDP) `/32` Label Switched Paths (LSPs) up between `pe1` and `pe2` with TTL propagation disabled.
- From the earlier labs in this series: the 4-byte shim header that each label adds, and explicit null, the label that stays on the packet across the last link.
- Internet Protocol (IP) basics: what a packet header is, and that a router can split (fragment) a packet that is too big for a link.

## Scenario

Your core LSPs between `pe1` and `pe2` are up, and they hide transit hops with `net.mpls.ip_ttl_propagate = 0`. But every core link (`pe1–p1`, `p1–p2`, `p2–pe2`) has a standard **1500-byte** Maximum Transmission Unit (MTU). Each Multiprotocol Label Switching (MPLS) shim header adds **4 bytes**. So a full-sized 1500-byte Internet Protocol version 4 (IPv4) packet with the Don't Fragment (DF) bit set no longer fits. In this lab you find the exact byte boundary where forwarding breaks and fix it by raising core link MTUs.

| Node | Role | Core Interfaces (initial MTU `1500`) |
|------|------|--------------------------------------|
| `pe1` | Ingress Label Edge Router (LER) | `eth1` `10.0.1.0/31` → `p1` |
| `p1` | Core Label Switching Router (LSR) | `eth1` `10.0.1.1/31` → `pe1`, `eth2` `10.0.2.0/31` → `p2` |
| `p2` | Core LSR | `eth1` `10.0.2.1/31` → `p1`, `eth2` `10.0.3.0/31` → `pe2` |
| `pe2` | Egress LER | `eth1` `10.0.3.1/31` → `p2` |

## Concepts for this lab

For the full background on the 32-bit MPLS shim header, read `mpls-reading-mpls-and-ldp`. Everything you need for this lab is taught here.

### Every MPLS label costs 4 bytes

Standard Ethernet carries a 1500-byte payload (Layer 3 MTU). Every MPLS label stack entry (Request for Comments (RFC) 3032 §2.1) sits between Ethernet and IPv4 and consumes **4 bytes** of that budget.

**The problem in one line.** A host with a lot to send fills its packets to 1500 bytes, because that is what its own link allows. The provider then adds bytes the host knows nothing about. RFC 3032 spells it out: a router that receives a labeled packet with a 1500-byte payload and pushes one more label has to send 1504 bytes ([RFC 3032 §3](https://www.rfc-editor.org/rfc/rfc3032.html#section-3)).

**Why accept that?** This is the lesson's own reasoning, not the RFC's: a label has to travel with the packet, and any header that is added takes room. Each stack entry is one fixed 32-bit word (RFC 3032 §2.1). The cost lands on the operator, who has to plan link sizes for the deepest stack the network will ever push, not for the stack it pushes today.

```figure
type: stack
title: Full 1500-byte IPv4 ping (1472 B payload + 28 B headers) plus 1 MPLS label = 1504 bytes
layers:
  - {name: Ethernet, bytes: 14}
  - {name: MPLS Label, bytes: 4, highlight: true, note: "+4 B per label (LDP = 4 B, L3VPN = 8 B, with fast reroute = 12 B)"}
  - {name: IPv4, bytes: 20}
  - {name: ICMP, bytes: 8}
  - {name: Payload, bytes: 1472}
```

| Service | Label stack depth | MPLS overhead | Minimum core MTU for 1500 B IPv4 |
|---|---|---|---|
| Plain LDP transport | 1 label | 4 bytes | `1504` bytes |
| Border Gateway Protocol (BGP)/MPLS Layer 3 Virtual Private Network (L3VPN) | 2 labels (LDP + VPN) | 8 bytes | `1508` bytes |
| L3VPN + fast reroute or traffic engineering | 3–4 labels | 12–16 bytes | `1512`–`1516` bytes |

Two numbers in this lab are easy to mix up. On Linux, an interface's `mtu` is the largest **Layer 3** packet it sends, *not counting* the 14-byte Ethernet header; the label stack counts against it. So on a 1500-byte link, a labeled packet's IP part can be at most `1500 − 4 = 1496` bytes.

A worked example. A ping with `-s 1472` carries 1472 bytes of data, plus an 8-byte Internet Control Message Protocol (ICMP) header and a 20-byte IPv4 header: a 1500-byte IPv4 packet. With one label it needs 1504 bytes of MTU, and a 1500-byte link can't carry it.

The authors of RFC 3032 expected much existing equipment to cope. In 2001 they wrote that most Ethernet gear was believed to handle payloads of 1504, perhaps even 1508 bytes, although the standard maximum is 1500 ([RFC 3032 §3.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.1)). A router may use that slack, but it must treat anything beyond what the hardware can really carry as too big. Linux doesn't guess: it goes by the MTU you configure.

Whether the packet is dropped or split depends on the **DF** bit. Hosts that use **Path MTU Discovery (PMTUD)** (RFC 1191) send full-sized packets with DF set and shrink them only when a router returns an ICMP "too big" message carrying the smaller MTU. `ping -M do` sets DF the same way.

<details class="deeper"><summary>Going deeper: who devised Path MTU Discovery</summary>

J. Mogul and S. Deering published RFC 1191 in November 1990. They credit Geof Cooper with the idea, "in two short paragraphs" ([RFC 1191, Acknowledgements](https://www.rfc-editor.org/rfc/rfc1191.html)).

</details>

The lasting fix is a core link MTU large enough for the deepest label stack, which is what this lab does.

**Why hosts probe at all.** Before RFC 1191, the current practice was to use the lesser of 576 bytes and the first-hop MTU for a distant destination, which RFC 1191 says wasted resources on many paths and still didn't rule out fragmentation.

RFC 1191's fix works like this. The host sets DF on everything, starts from its own link's MTU, and lets the routers object. The only change routers needed was to put the MTU of the tight link into a field of the ICMP message that had been unused ([RFC 1191 §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-2)). The price of that simplicity is a dependency: the scheme works only if the ICMP message gets home.

**And without DF?** For a labeled IPv4 packet that is too big, a router may fragment it, copying the label stack onto each piece, or silently discard it. RFC 3032 suggests avoiding the question: let the ingress fragment once, before it pushes the first label ([RFC 3032 §3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.2)).

### Where the drop happens, and who is told

The ingress, here `pe1`, knows the route pushes one label, so it can refuse the packet itself and tell the sender at once: that's the `local error: message too long, mtu=1496` you'll see.

A transit LSR is in a harder spot. RFC 3032 §3 says an LSR must not forward a labeled packet that is too big and has DF set; if possible, it sends ICMP "Fragmentation Required and DF Set" back to the source, quoting an MTU reduced by the label overhead. But a Provider (P) router, a core LSR such as p1 in a BGP-free core, has no route to the customer's source address.

RFC 3032 offers two ways out. One is a default route toward a border router that knows the way, which works only for globally unique addresses. The other is to copy the packet's label stack onto the ICMP message and send it *onward* along the LSP, until it reaches a router that can route it back, such as the egress Provider Edge (PE) router ([RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2)).

Where neither works, RFC 3032 puts the duty on the ingress: it must know the MTU of the whole tunnel, and answer the sender itself when a DF packet won't fit ([RFC 3032 §3.6](https://www.rfc-editor.org/rfc/rfc3032.html#section-3.6)).

<details class="deeper"><summary>Going deeper: PMTUD black holes, and what Linux does in transit</summary>

Linux's MPLS forwarding (`net/mpls/af_mpls.c`) checks the outgoing MTU, minus the new label stack, on a swap and **drops** a labeled packet that is too big, counting a transmit error and sending no ICMP. Measured in this lab: with `pe1:eth1` and `p1:eth1` at 1520 and `p1:eth2` left at 1500, three 1500-byte pings from `pe1` left `pe1` labeled and got no answer of any kind, and `ip -s link afstats dev eth2` on `p1` showed the MPLS `TX errors` counter go from 0 to 3.

So on a Linux LSR an undersized link in the middle of the path is a silent **PMTUD black hole**: the Transmission Control Protocol (TCP) handshake (small packets) completes, the first full-sized data segment vanishes, and the sender keeps retransmitting it at the same size. Users see "the connection opens and then hangs".

**An old problem.** RFC 1191 was not three years old when the Internet Engineering Steering Group (IESG) issued a warning. Some router vendors had added a switch to turn ICMP messages off, to protect old Berkeley Software Distribution (BSD) hosts that dropped connections when any ICMP error arrived. That broke path MTU discovery "in a silent, hard to diagnose way" ([RFC 1435](https://www.rfc-editor.org/rfc/rfc1435.html), March 1993). In 2000, K. Lahey's RFC 2923 used the name "black hole" for it and explained why it is so hard to debug: pings and small interactive sessions work, and only bulk transfers fail ([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html)).

Black holes happen on any platform whenever the ICMP message never reaches the sender: RFC 8899 lists rate limiting, firewalls, tunnel misconfiguration and asymmetric routing. The common mitigations:

- size every core link for the deepest label stack you'll ever carry (the fix in this lab);
- **TCP MSS clamping** at the PE or customer edge: rewrite the Maximum Segment Size option in each connection's opening segments so hosts never send segments that won't fit (on Linux, the iptables `TCPMSS` target);
- **Packetization Layer PMTUD** (RFC 4821, RFC 8899), where the host probes sizes itself and doesn't rely on ICMP. It starts with small packets and tries larger ones, and only the sender has to support it ([RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)).

The three differ in who does the work (this comparison is the lesson's own summary). Sizing the links fixes the cause and helps every protocol. Clamping is quick, but it helps only TCP and only where you control a router on the path. Probing needs new software on the hosts, which a provider doesn't manage.

</details>


```show
title: "A full-size packet meets a 1500-byte core link"
text: Simulated, before and after Task 1. The probe is a 1500-byte IPv4 ping with Don't Fragment (DF) set.
start:
  ports:
    pe1:eth1: {text: "MTU 1500", tone: warn}
simulate:
  - caption: h1 sends a 1500-byte IPv4 packet with DF set, destination 192.168.2.10. It fits the access link exactly.
    send:
      - {from: h1, to: pe1, label: "1500 B, DF", color: "#e8590c", pdu: {proto: ICMP echo request, IP length: 1500 bytes, DF: 1, destination: 192.168.2.10}}
  - caption: pe1 would push one 4-byte label, making 1504 bytes, more than eth1's 1500. With DF set it can't fragment, so it drops the packet (Linux enforces 1500 − 4 = 1496 for the IPv4 inside).
    send:
      - {from: pe1, to: p1, label: "1504 B", color: "#c92a2a", drop: "exceeds MTU", pdu: {proto: MPLS + IPv4, label stack: "1 label, 4 bytes", total: 1504 bytes, link MTU: 1500}}
  - caption: Task 1 raises every core interface to 1520 bytes. The labeled packet now fits with 16 bytes to spare, room for four more labels. pe2 still asks for Explicit Null from the earlier lab, so even the last hop carries a label.
    ports: {pe1:eth1: {text: "MTU 1520", tone: ok}}
    send:
      - {path: [pe1, p1, p2], label: "1504 B", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, total: 1504 bytes, link MTU: 1520}, new: [link MTU]}
      - {from: p2, to: pe2, label: "1504 B (label 0)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "0 (IPv4 Explicit Null)", total: 1504 bytes}}
```

## Find the byte boundary, then raise the MTU

The lesson's own analogy: think of a shipping container with a fixed door height of 1500 millimeters. A 1500-millimeter crate slides through fine on its own, but putting it on a 4-millimeter pallet makes it hit the doorframe. Raising the core link MTU gives the label stack headroom so 1500-byte IPv4 packets glide through untouched.

```show
title: 1500-byte DF packet hits the 1496-byte MPLS ceiling until core MTU is raised
text: Step through the 1500-byte ping you are about to send from pe1, before and after Task 1.
simulate:
  - caption: "Before Task 1. The ping is 1500 bytes of IPv4 with Don't Fragment set. pe1 pushes a 4-byte label, making 1504 bytes, more than eth1's 1500-byte MTU. It can't fragment, so the ping fails at pe1 with mtu=1496."
    send:
      - {from: pe1, to: p1, label: "1500 B IPv4 + 4 B MPLS = 1504 B > 1500 (DROP)", color: "#c92a2a", drop: "too big, DF set", pdu: {proto: MPLS + IPv4, total: 1504 bytes, link MTU: 1500, DF: "1"}, tag: [total, link MTU]}
    ports: {pe1:eth1: {text: MTU 1500, tone: bad}}
  - caption: After Task 1 every core link has an MTU of 1520. The 1504-byte frame fits on pe1–p1, p1–p2 and p2–pe2, with room for a few more labels.
    send:
      - {path: [pe1, p1, p2, pe2], label: "MTU 1520: 1504 B MPLS frame OK", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, total: 1504 bytes, link MTU: 1520, DF: "1"}, new: [link MTU], tag: [total, link MTU]}
    ports: {pe1:eth1: {text: MTU 1520, tone: ok}}
```

First, test the exact boundary from `pe1`'s shell with `-M do` (`DF=1`): `-s 1468` (1496 B IPv4 + 4 B MPLS = 1500 B) succeeds, while `-s 1472` (1500 B IPv4 + 4 B MPLS = 1504 B) fails immediately:

```bash on:pe1
ping -c2 -W1 -I 10.255.0.1 -M do -s 1468 10.255.0.4
ping -c2 -W1 -I 10.255.0.1 -M do -s 1472 10.255.0.4
```

```text
ping: local error: message too long, mtu=1496
```

**Predict:** Task 1 raises every core link to an MTU of `1520`. What is the largest `-s` value whose DF ping will then still get replies, and what `mtu=` will the first size that fails report?

**Task 1.** Raise the MTU to `1520` bytes on all core interfaces (`pe1:eth1`, `p1:eth1` and `eth2`, `p2:eth1` and `eth2`, and `pe2:eth1`) from each router's shell:

```bash on:pe1
ip link set dev eth1 mtu 1520
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     mtu 1520
     mpls mtu 1520
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m2.html
```

```bash on:p1
ip link set dev eth1 mtu 1520
ip link set dev eth2 mtu 1520
```

```bash on:p2
ip link set dev eth1 mtu 1520
ip link set dev eth2 mtu 1520
```

```bash on:pe2
ip link set dev eth1 mtu 1520
```

Re-run the 1500-byte DF ping from `pe1` to `pe2`:

```bash on:pe1
ping -c2 -W1 -I 10.255.0.1 -M do -s 1472 10.255.0.4
```

You should see `2 received, 0% packet loss`.

The three pings in one place:

```show
title: "pe1's Don't Fragment pings, before and after Task 1"
text: Step through the pings from pe1 to pe2's loopback at the byte boundary.
simplifies: Only the result line of each ping is kept, from this lab's runs (the table below).
scene: {type: terminal, host: "pe1 (shell)", prompt: "#", from: "mpls-ldp-mtu-label-stack, ping -M do on pe1 (this README)"}
simulate:
  - caption: "-s 1468 makes a 1496-byte IPv4 packet. With the 4-byte label that is exactly 1500 bytes, the core links' MTU, so both pings get replies."
    run:
      cmd: ping -c2 -W1 -I 10.255.0.1 -M do -s 1468 10.255.0.4
      out: "2 received"
      hl: {"2 received": ok}
  - caption: "-s 1472 makes a full 1500-byte packet. With the label it needs 1504 bytes, and Don't Fragment is set, so pe1 refuses it and reports the room left for IPv4: 1500 − 4 = 1496."
    run:
      cmd: ping -c2 -W1 -I 10.255.0.1 -M do -s 1472 10.255.0.4
      out: "ping: local error: message too long, mtu=1496"
      hl: {"mtu=1496": bad}
  - caption: "Task 1 raises every core link to 1520 bytes. The same 1504-byte labeled packet now fits, with room for more labels."
    run:
      cmd: ping -c2 -W1 -I 10.255.0.1 -M do -s 1472 10.255.0.4
      out: "2 received, 0% packet loss"
      hl: {"0% packet loss": ok}
```

### Measured: where the boundary sits, byte by byte

Keep this card active while you send the pings, before and after Task 1:

```show
title: Labeled frames on p1–p2
text: Live. Each echo request from pe1 crosses here with one label. Before Task 1 the largest is 1514 bytes; after it, 1518.
live: {link: "p1:eth2", filter: "mpls", label: "p1–p2", color: "#1c7ed6"}
```

In this lab's run (Dec 2026), with every core link at 1500:

| Ping from `pe1` (`-M do`) | IPv4 size | Result |
|---|---|---|
| `-s 1468` | 1496 | `2 received` |
| `-s 1469` | 1497 | `local error: message too long, mtu=1496` |
| `-s 1472` | 1500 | `local error: message too long, mtu=1496` |

The largest echo request that got through, captured on `p1:eth2` (label `20` when the labs are played in series order; a run with this lab started on its own used `18`):

```text
ethertype MPLS unicast (0x8847), length 1514: MPLS (label 20, tc 0, [S], ttl 254)
  10.255.0.1 > 10.255.0.4: ICMP echo request, length 1476
0x0000:  0001 41fe 4500 05d8 0000 4000 4001 1f23
```

1514 bytes is the 14-byte Ethernet header, 4 bytes of label and the 1496-byte IPv4 packet (`05d8`). The first 4 bytes are the label stack entry:

```figure
type: header
title: "The label stack entry p1 sent toward p2: 00 01 41 fe"
note: "Layout from RFC 3032 §2.1."
hex: "00 01 41 fe"
fields:
  - {name: "Label", bits: 20, value: 20, highlight: true, about: "The label p2 advertised for 10.255.0.4/32 in our runs, played in series order (yours may differ); p1 swapped the incoming label for it"}
  - {name: "Traffic Class", bits: 3, short: TC, value: 0}
  - {name: "Bottom of Stack", bits: 1, short: S, value: 1, about: "The only label"}
  - {name: "Time to Live", bits: 8, short: TTL, value: 254, about: "pe1 wrote 255 because ip_ttl_propagate is 0; p1 took one off. The IPv4 TTL inside stays 64"}
```

After Task 1, a 1500-byte ping crosses as a **1518-byte** frame on `p1:eth2`. On `p2:eth2` it is still labeled: `MPLS (label 0, tc 0, [S], ttl 253)`, 1518 bytes. Label 0 is IPv4 Explicit Null (RFC 3032 §2.1), which `pe2` still advertises from `mpls-ldp-php-explicit-null` (`label local advertise explicit-null`). So the last hop carries the label too, and `pe2:eth1` needs the larger MTU as well.

The new ceiling is just as exact: `-s 1488` (1516 bytes of IPv4 plus 4 = 1520) got replies, and `-s 1489` failed with `mtu=1516`.

### What happened

Because `pe1`'s route to `10.255.0.4/32` pushes one 4-byte MPLS label (`encap mpls`), Linux subtracted 4 bytes from `eth1`'s 1500-byte MTU and enforced an effective IPv4 MTU of `1496` bytes. Raising every core link along the LSP to `1520` bytes gave 20 bytes of label-stack headroom (enough for up to five labels), so full 1500-byte IPv4 packets with `DF=1` crossed `pe1 → p1 → p2 → pe2` with zero loss.

Notice who told you. pe1 was both the sender and the router that pushed the label, so the refusal came back as a local error with the right number in it.

That is the best case. Move the tight link one hop into the core, and the same mistake on this Linux core gives you no message at all, only a counter on a router the customer can't see. So check every link of the path when you raise an MTU, in both directions, and prove it with a full-size DF ping from edge to edge.

> **Think about it:** Small pings (`-s 56`) and Secure Shell (SSH) keystrokes worked fine even when the core MTU was 1500, while large Transmission Control Protocol (TCP) downloads would stall. Why do MTU bugs often look like "pings work, web pages hang"?

```quiz
question: "An L3VPN packet carries two labels. What core MTU does a full 1500-byte customer IPv4 packet need?"
choices:
  - text: "1500 bytes"
    why: "The labels come on top of the IPv4 packet, so the core link must carry more than 1500."
  - text: "1508 bytes"
    correct: true
    why: "Two labels of 4 bytes each: 1500 + 8."
  - text: "1504 bytes"
    why: "That covers one label, as in plain LDP transport; an L3VPN adds the VPN label too."
```

```quiz
question: "Why do MTU problems in an MPLS core often look like 'pings work, web pages hang'?"
choices:
  - text: "Because ping uses UDP"
    why: "Ping is ICMP; the difference is size, not protocol."
  - text: "Small packets fit even with labels added; only full-size packets exceed the link MTU and are dropped"
    correct: true
    why: "A default ping is 84 bytes; a TCP download fills every packet to 1500 bytes, which no longer fits once labeled."
  - text: "Because web traffic is never labeled"
    why: "Web traffic is labeled exactly like pings; it is just bigger."
```

## Summary

- Every label adds 4 bytes, and those bytes count against the link's MTU. A 1500-byte IP packet needs 1504 bytes with one label and 1508 with two.
- Size core links for the deepest label stack the network will ever push, not for the stack it pushes today.
- A packet with Don't Fragment set that no longer fits is dropped. The sender can adapt only if an ICMP message with the smaller MTU gets back to it.
- The ingress router knows how many labels it adds, so it can refuse the packet itself. A core router may have no route back to the sender.
- Where the ICMP message never arrives, the result is a black hole: small packets pass, and full-sized ones vanish without an error.
- You found the boundary to the byte: with 1500-byte links and one label, 1496 bytes of IPv4 passed and 1497 failed.
- You raised every core link to 1520 bytes, and a full 1500-byte packet then crossed with its label. The larger MTU was needed on the last link too, because explicit null keeps a label there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Maximum Transmission Unit (MTU) | On Linux, the largest Layer 3 packet an interface sends, not counting the Ethernet header | Every MPLS label costs 4 bytes |
| Label stack depth | The number of labels on a packet; each one costs 4 bytes of the MTU | Every MPLS label costs 4 bytes |
| Don't Fragment (DF) | The IP header bit that forbids routers to split the packet | Every MPLS label costs 4 bytes |
| Path MTU Discovery (PMTUD) | The host sends with DF set and shrinks its packets when a router reports a smaller MTU | Every MPLS label costs 4 bytes |
| PMTUD black hole | A path that drops full-sized packets while no error reaches the sender | Where the drop happens, and who is told |
| TCP MSS clamping | A router rewrites the segment size option in opening segments, so hosts send smaller segments | Where the drop happens, and who is told |
| Packetization Layer PMTUD | The host probes packet sizes itself and doesn't rely on ICMP | Where the drop happens, and who is told |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check mpls-ldp-mtu-label-stack
```

## Security lens

- **Label spoofing at the edge:** MPLS core routers switch solely on the incoming 20-bit label without validating the inner IP source address. If an edge router accepts MPLS frames on a customer-facing port, an attacker on `h1` can craft raw EtherType `0x8847` frames with a forged label stack to inject traffic directly into another customer's Virtual Routing and Forwarding (VRF) instance or into core infrastructure.
- The lesson's own reasoning: raising core MTUs also leaves more room for an attacker to stack many spoofed labels inside a single frame if edge MPLS input is not strictly blocked.
- Notice it: `sysctl net.mpls.conf` on `pe1` and `pe2` shows whether `eth2` (customer-facing) has `input = 0`, and `tcpdump -i eth2 mpls` reveals any unexpected labeled frames arriving from a customer port.
- Stop it: keep `net.mpls.conf.<cust-if>.input = 0` on every customer-facing interface, never run LDP toward customers, and enforce strict edge filtering on `pe1` and `pe2`.

## Further consideration

1. **Intermediate-hop MTU mismatch:** In this lab `pe1` itself rejected the 1504-byte frame with `local error: message too long, mtu=1496`. What happens instead if `pe1–p1` is `1520` bytes, `p1–p2` is stuck at `1500` bytes, and `p1` is a BGP-free core router with no route back to a customer host?
2. **MTU and Intermediate System to Intermediate System (IS-IS):** Why did raising interface MTU to `1520` on `pe1`–`p1` not drop IS-IS while `no isis hello padding` was configured, and what would happen if IS-IS hello padding were enabled with mismatched MTUs?

## Reference

- [RFC 3032 §2.1 & §3](https://www.rfc-editor.org/rfc/rfc3032.html#section-3): MPLS label stack entry size (4 bytes) and the rules for labeled packets that are too big: Ethernet's true maximum (§3.1), fragmenting at the ingress (§3.2), DF (§3.4), tunnel MTU (§3.6)
- [RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.3.2): sending ICMP errors along the LSP; §2.3.1 has the default-route alternative
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery, J. Mogul and S. Deering, November 1990; §1 (the 576-byte practice), the Acknowledgements (Geof Cooper's idea), §2 (the one router change)
- [RFC 1435](https://www.rfc-editor.org/rfc/rfc1435.html): IESG Advice from Experience with Path MTU Discovery (S. Knowles, 1993)
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html): TCP Problems with Path MTU Discovery (K. Lahey, 2000), black hole detection
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html) and [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): Packetization Layer Path MTU Discovery
- [FRR 10.4 MPLS documentation](https://docs.frrouting.org/en/latest/zebra.html#mpls): Linux MPLS forwarding and interface configuration
- Live output from this lab (Dec 2026): pings at each size from `pe1`, captures on `pe1:eth1`, `p1:eth2` and `p2:eth2`, `ip -s link afstats` on `p1`
- [Linux net/mpls/af_mpls.c](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): too-big labeled packets dropped and counted, no ICMP
- [iptables-extensions(8), TCPMSS](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): MSS clamping