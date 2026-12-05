# ECN: marking instead of dropping

## Scenario

`fq_codel` keeps the round trip low by dropping a packet now and then, which tells the sender to
slow down. But each drop is a lost packet that must be resent. In this lab you let `r1` say the same
thing without losing anything, using Explicit Congestion Notification (ECN).

## Concepts for this lab

In `tcp-queues-ecn-fq-codel` you saw Controlled Delay (CoDel) drop 24 packets over 10 seconds to
keep queueing delay near 5 ms (see `tcp-reading-congestion` for the overview). Dropping a packet
just to deliver a 1-bit "slow down" signal wastes the bandwidth already spent carrying that packet
and forces a retransmission.

### How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168)

**Explicit Congestion Notification (ECN)** lets a router signal congestion by flipping two bits in
the Internet Protocol (IP) header instead of discarding the packet. It spans both layers:

- **IP header (lowest 2 bits of the Traffic Class / Type of Service byte, Request for Comments (RFC)
  3168 §5):**
  - `00` (**Not-ECT**): the sender does not support ECN (for example, `client` with Linux's default
    `tcp_ecn=2`). A congested router must drop the packet.
  - `10` (**`ECT(0)`**): classic ECN-capable transport. When `client` sets `tcp_ecn=1` and `server`
    agrees, every data packet leaves marked `ECT(0)`, telling `r1`'s `fq_codel` "mark me rather
    than dropping me."
  - `01` (**`ECT(1)`**): reserved for scalable congestion control such as Low Latency, Low Loss and
    Scalable throughput (L4S) (RFC 9331).
  - `11` (**Congestion Experienced, `CE`**): set by a congested router (`r1`) on an `ECT` packet in
    place of a drop, then forwarded normally to `server`.
- **TCP header (2 flags, RFC 3168 §6.1):**
  - **`ECE` (ECN-Echo):** when `server` receives a packet marked `CE`, it sets `ECE` on every
    outgoing acknowledgement (ACK) back to `client` until `client` confirms it reduced its window.
  - **`CWR` (Congestion Window Reduced):** once `client` cuts its congestion window (`cwnd`) in
    response to `ECE`, it sets `CWR` on its next data segment so `server` stops setting `ECE`.

```figure
type: header
title: IPv4 Differentiated Services / ECN byte (RFC 3168 §5)
width: 8
fields:
  - {name: DSCP, bits: 6, about: "Differentiated Services Code Point (traffic class)"}
  - {name: ECN, bits: 2, highlight: true, about: "00 Not-ECT, 10 ECT(0), 01 ECT(1), 11 Congestion Experienced (CE)"}
```

```figure
type: header
title: TCP flags byte with ECN bits (RFC 3168 §6.1, RFC 9293 §3.1)
width: 8
fields:
  - {name: CWR, bits: 1, highlight: true, about: "Congestion Window Reduced: sender cut cwnd"}
  - {name: ECE, bits: 1, highlight: true, about: "ECN-Echo: receiver saw CE mark in IP header"}
  - {name: URG, bits: 1, about: "Urgent pointer valid"}
  - {name: ACK, bits: 1, about: "Acknowledgement number valid"}
  - {name: PSH, bits: 1, about: "Push buffered data to application"}
  - {name: RST, bits: 1, about: "Reset connection"}
  - {name: SYN, bits: 1, about: "Synchronise sequence numbers"}
  - {name: FIN, bits: 1, about: "Finish: no more data"}
```

### Handshake negotiation and `net.ipv4.tcp_ecn`

Both endpoints must agree to use ECN during the three-way handshake (RFC 3168 §6.1.1): the client
sends a synchronise (`SYN`) segment with **both `ECE` and `CWR`** set (`Flags [SEW]` in `tcpdump`),
and an ECN-capable server replies with `SYN-ACK` carrying **`ECE` only** (`Flags [S.E]`). Linux's
default `net.ipv4.tcp_ecn = 2` means "accept ECN if the peer asks, but never initiate it" (to avoid
ancient firewalls that dropped ECN SYNs). Setting `tcp_ecn = 1` tells `client` to initiate ECN on
outgoing connections.

## Before you start

- `tcp-queues-ecn-fq-codel`: CoDel decides when to signal congestion.

## A mark instead of a drop

Think of ECN like a referee's yellow card instead of a red one: the player gets the warning and
slows down, while staying on the pitch.

| Where | Value | Means |
|---|---|---|
| IP | `00` Not-ECT | this sender doesn't do ECN: drop me if you must |
| IP | `10` ECT(0) | ECN-capable transport: mark me instead of dropping |
| IP | `01` ECT(1) | ECN-capable transport (used by L4S) |
| IP | `11` `CE` | Congestion Experienced: a router marked me |
| TCP | `ECE` flag | receiver to sender: "a packet arrived marked `CE`" |
| TCP | `CWR` flag | sender to receiver: "I've slowed down" |

```mermaid
sequenceDiagram
  participant C as client
  participant R as r1
  participant S as server
  C->>R: data, ECT(0)
  Note over R: queue too long: mark, don't drop
  R->>S: data, CE
  S->>C: ACK + ECE
  Note over C: cut cwnd
  C->>S: data + CWR
```

```show
title: ECN from handshake to slow-down
text: "Simulated. Live: after Task 1, run an upload while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5201
  match: ECE|CWR|ECN
simulate:
  - caption: client's SYN asks for ECN by setting the ECE and CWR flags. server agrees with ECE in its SYN-ACK.
    send:
      - {path: [client, r1, r2, server], label: "SYN + ECE, CWR", color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "SYN-ACK + ECE", color: "#1c7ed6", at: 1}
  - caption: client's data now says ECT(0) in the IP header, "mark me rather than drop me".
    send:
      - {path: [client, r1], label: "data, ECT(0)", color: "#e8590c"}
  - caption: r1's queue has been too long for too long. Instead of dropping the packet, r1 sets CE and sends it on.
    send:
      - {path: [r1, r2, server], label: "data, CE", color: "#c92a2a"}
  - caption: server echoes the mark with ECE on its ACKs.
    send:
      - {path: [server, r2, r1, client], label: "ACK + ECE", color: "#c2255c"}
  - caption: client cuts its window as if for a loss, and says so with CWR. Nothing had to be resent.
    send:
      - {path: [client, r1, r2, server], label: "data + CWR", color: "#2b8a3e"}
```

**Task 1.** Make `client` ask for ECN, then capture the handshake of a new upload:

```bash on:client
sysctl -w net.ipv4.tcp_ecn=1
timeout 4 tcpdump -n -i eth1 -c 2 'tcp port 5201 and tcp[tcpflags] & tcp-syn != 0' & sleep 0.5
iperf3 -c 192.168.2.10 -t 1 -b 1M >/dev/null; sleep 1
```

```text
192.168.1.10.49840 > 192.168.2.10.5201: Flags [SEW], ...
192.168.2.10.5201 > 192.168.1.10.49840: Flags [S.E], ...
```

`tcpdump` prints `E` for `ECE` and `W` for `CWR`: `client`'s synchronise (`SYN`) segment `[SEW]`
offers ECN, and `server`'s `SYN-ACK` `[S.E]` accepts it (because `server`'s default `tcp_ecn=2`
accepts incoming ECN requests).

**Predict:** the last lab's upload lost 24 packets to CoDel. With ECN on both ends, how many will it
lose now, and will the ping change?

**Task 2.** Run the upload with a ping, then read the counters on all three nodes:

```bash on:client
iperf3 -c 192.168.2.10 -t 10 -b 20M | grep -E 'sender|receiver' &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
nstat -az TcpExtTCPDeliveredCE
```

```bash on:r1
tc -s qdisc show dev eth2 parent 1:10
```

```bash on:server
nstat -az IpExtInECT0Pkts IpExtInCEPkts
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-OUT
     class class-default
      random-detect
      random-detect ecn
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
```

### What happened

```text
rtt min/avg/max/mdev = 20.564/21.190/21.826/0.391 ms
[  5]   0.00-10.00  sec  11.5 MBytes  9.65 Mbits/sec    0             sender
  maxpacket 1514 drop_overlimit 0 new_flow_count 37 ecn_mark 23
IpExtInECT0Pkts                 16592
IpExtInCEPkts                   23
```

Trace the ECN loop across all three nodes' counters:

- On `r1`: `ecn_mark 23` climbed while `dropped` stayed unchanged — `fq_codel` marked 23 packets
  `CE` instead of dropping them.
- On `server`: `IpExtInECT0Pkts 16592` counts unmarked ECN-capable packets arriving, and
  `IpExtInCEPkts 23` counts the exact 23 packets `r1` marked `CE` (which `server` echoed back with
  `ECE`).
- On `client`: `TcpExtTCPDeliveredCE` counts the congestion-marked events echoed back to the sender,
  and `iperf3` reports `9.65 Mbits/sec` with **0 retransmissions** and a **21.2 ms** ping.

## L4S, in outline

Classic ECN treats a single `CE` mark identically to a packet loss: cut `cwnd` by 30–50%. **L4S**
(RFC 9330) goes further. L4S senders mark packets with `ECT(1)` (RFC 9331) and expect *frequent*
marks, trimming `cwnd` proportionally to the fraction of marked packets so a router can mark as soon
as a queue reaches ~1 ms.

A dual-queue router (RFC 9332) separates `ECT(1)` L4S flows into their own ultra-short queue beside
classic traffic, keeping queueing delay near 1 ms even under full load. It requires scalable senders
(such as TCP Prague) and dual-queue routers; this lab's kernel has neither.

```mermaid
flowchart TD
  A["packet arrives"] --> B{"ECN field?"}
  B -->|"ECT(1): L4S"| L["short L4S queue,<br/>mark early and often"]
  B -->|"ECT(0) or not ECN"| C["classic queue,<br/>AQM drops or marks"]
  L --> O["out"]
  C --> O
```

## Verify

```console
labctl check tcp-queues-ecn-ecn
```

## Security lens

- An ECN mark makes a sender slow down. A box on the path that sets `CE` on every packet can
  throttle a flow without dropping anything, and a receiver that hides `CE` marks (never sends
  `ECE`) can make its sender ignore congestion.
- Notice it: `IpExtInCEPkts` far above what the queues report in `ecn_mark`, or `ecn_mark` rising
  while the sender's rate never falls.
- Stop it: mark only in the routers you run, and keep active queue management (AQM) on the bottleneck so a flow that ignores
  marks gets dropped anyway (CoDel drops a non-responsive flow's packets).

## Further consideration

1. Some old firewalls dropped every packet with ECN bits set, which is why Linux still doesn't ask
   for ECN by default. How would you find out whether a path is safe for it?
2. L4S senders react to marks in proportion. Why can't a classic sender share a queue with them
   fairly, and how does a dual queue fix that?

## Reference

- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168#section-5): the ECN field and its code points; §6.1 ECE, CWR and the handshake (§6.1.1)
- [RFC 8290 §5](https://www.rfc-editor.org/rfc/rfc8290#section-5): FQ-CoDel marks instead of dropping for ECN-capable packets
- [RFC 9330](https://www.rfc-editor.org/rfc/rfc9330): the L4S architecture; [RFC 9331](https://www.rfc-editor.org/rfc/rfc9331): ECT(1) for L4S; [RFC 9332](https://www.rfc-editor.org/rfc/rfc9332): the dual-queue coupled AQM
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_ecn`
- [Cisco: random-detect ecn](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html): ECN marking with WRED (vendor tab)
