# ECN: marking instead of dropping

## Introduction

In `tcp-queues-ecn-fq-codel` you saw Controlled Delay (CoDel) drop 24 to 29 packets over 10 seconds.
CoDel is a form of active queue management (AQM): it signals senders to slow down before the buffer
is full. That kept the queueing delay near 5 ms. (For the overview, see `tcp-reading-congestion`.)

**The problem.** Each drop only delivers a 1-bit message: "slow down". Yet it throws away a packet
that already used bandwidth to get this far, and the sender must send it again.

**Where it came from.** **Why it took until 1999.** Using a mark instead of a loss was already on the table in the 1980s.
Van Jacobson and Michael Karels chose loss in 1988 because existing networks delivered that signal
with no changes, while a mark needed a new header bit and changes to every router ([Jacobson and
Karels, 1988](https://ee.lbl.gov/papers/congavoid.pdf)).

K. K. Ramakrishnan of AT&T Labs Research and Sally Floyd of Lawrence Berkeley National Laboratory
proposed Explicit Congestion Notification (ECN) for the Internet Protocol (IP) as an experiment in January 1999 ([Request for Comments (RFC)
2481](https://www.rfc-editor.org/rfc/rfc2481.html)). With David Black as a third author, it was
followed by a Standards Track RFC in September 2001 ([RFC
3168](https://www.rfc-editor.org/rfc/rfc3168.html)).

**Turning it on carefully.** Apple rolled client-side ECN out in stages: on 5% of Wi-Fi and Ethernet
connections in iOS 9 and macOS El Capitan, then 50% in iOS 10 and macOS Sierra, and reported to the
Internet Engineering Task Force (IETF) in March 2017 that it had no customer problems ([Bhooma,
2017](https://datatracker.ietf.org/meeting/98/materials/slides-98-maprg-tcp-ecn-experience-with-enabling-ecn-on-the-internet-padma-bhooma-00.pdf)).

**Where this lab fits.** This is the last of three labs in the queue series, after
`tcp-queues-ecn-bufferbloat` and `tcp-queues-ecn-fq-codel`. The segment and latency series comes
next, starting with `tcp-segments-latency-pmtud`.

## Before you start

- `tcp-queues-ecn-fq-codel`: how CoDel watches how long packets wait in a queue, and drops one to
  tell a sender to slow down.
- From the earlier labs in this module: the three-way handshake, and the congestion window, which a
  sender cuts when it learns of a loss.

## Scenario

`fq_codel` keeps the round trip low by dropping a packet now and then, which tells the sender to
slow down. But each drop is a lost packet that must be resent. In this lab you let `r1` say the same
thing without losing anything, using Explicit Congestion Notification (ECN).

## Concepts for this lab

### How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168)

**The fix.** **Explicit Congestion Notification (ECN)** lets a router send that message without
losing the packet. Instead of discarding it, the router flips two bits in the Internet Protocol (IP)
header and sends it on. The message then needs a way back to the sender, so ECN uses both layers.

**In the IP header: two bits** (the lowest 2 bits of the Traffic Class / Type of Service byte,
Request for Comments (RFC) 3168 §5):

| Bits | Name | Meaning |
|---|---|---|
| `00` | **Not-ECT** | The sender does not do ECN, for example `client` with Linux's default `tcp_ecn=2` (explained under the handshake below). A congested router must drop the packet. |
| `10` | **`ECT(0)`** | Classic ECN-capable transport. Once `client` sets `tcp_ecn=1` and `server` agrees, every data packet leaves marked `ECT(0)`. It tells `r1`'s `fq_codel`: "mark me rather than dropping me." |
| `01` | **`ECT(1)`** | Reserved for scalable congestion control such as Low Latency, Low Loss and Scalable throughput (L4S) (RFC 9331). |
| `11` | **Congestion Experienced, `CE`** | Set by a congested router (`r1`) on an `ECT` packet in place of a drop. The packet is then forwarded normally to `server`. |

**In the TCP header: two flags** (RFC 3168 §6.1) carry the news back:

- **`ECE` (ECN-Echo).** When `server` receives a packet marked `CE`, it sets `ECE` on every
  acknowledgment (ACK) it sends back to `client`. It keeps doing so until `client` confirms it
  slowed down.
- **`CWR` (Congestion Window Reduced).** That confirmation. Once `client` cuts its congestion window
  (`cwnd`) in response to `ECE`, it sets `CWR` on its next data segment. Then `server` stops setting
  `ECE`.

```figure
type: header
title: IPv4 Differentiated Services / ECN byte
note: "Layout from RFC 3168 §5."
width: 8
fields:
  - {name: DSCP, bits: 6, about: "Differentiated Services Code Point (traffic class)"}
  - {name: ECN, bits: 2, highlight: true, about: "00 Not-ECT, 10 ECT(0), 01 ECT(1), 11 Congestion Experienced (CE)"}
```

```figure
type: header
title: TCP flags byte with ECN bits
note: "Layout from RFC 3168 §6.1 and RFC 9293 §3.1."
width: 8
fields:
  - {name: CWR, bits: 1, highlight: true, about: "Congestion Window Reduced: sender cut cwnd"}
  - {name: ECE, bits: 1, highlight: true, about: "ECN-Echo: receiver saw CE mark in IP header"}
  - {name: URG, bits: 1, about: "Urgent pointer valid"}
  - {name: ACK, bits: 1, about: "Acknowledgment number valid"}
  - {name: PSH, bits: 1, about: "Push buffered data to application"}
  - {name: RST, bits: 1, about: "Reset connection"}
  - {name: SYN, bits: 1, about: "Synchronize sequence numbers"}
  - {name: FIN, bits: 1, about: "Finish: no more data"}
```

```show
title: Marked or dropped, by the two ECN bits
text: Simulated. Step through r1's CoDel deciding to signal congestion on two packets with different ECN bits.
start:
  ports: {r1:eth2: {text: over target, tone: warn}}
simulate:
  - caption: CoDel on r1 has decided the upload's queue needs a signal. The next packet carries 00, Not-ECT, because its sender never agreed ECN. Marking it would be ignored, so r1 drops it.
    send:
      - {path: [client, r1, r2], label: "data, Not-ECT (00)", color: "#e8590c", drop: CoDel drop}
  - caption: On an ECN connection the packet carries 10, ECT(0). r1 rewrites the two bits to 11, CE, and forwards it. The packet is delivered and its bytes don't need resending.
    send:
      - {path: [client, r1], label: "data, ECT(0) (10)", color: "#e8590c"}
      - {path: [r1, r2, server], label: "data, CE (11)", color: "#c92a2a", at: 0.9}
  - caption: The IP mark is for server to read; TCP carries it back. server sets ECE on its ACKs until client answers with CWR.
    send:
      - {path: [server, r2, r1, client], label: "ACK + ECE", color: "#c2255c"}
      - {path: [client, r1, r2, server], label: "data + CWR", color: "#2b8a3e", at: 2.1}
```

**What a mark costs.** Existing networks deliver a loss with no changes. A mark needed a new header
bit and changes to every router, so the 1988 design chose loss as the signal ([Jacobson and Karels,
1988](https://ee.lbl.gov/papers/congavoid.pdf)). That cost is still there: hosts and routers must
both take part (the Introduction tells the history).

**Why two bits, not one?** A single bit would have had to mean "not ECN-capable, or already marked".
A second congested router could not tell those two apart, so it would have to drop a packet the
first had just marked. With two bits, it can leave the mark alone ([RFC 3168
§21](https://www.rfc-editor.org/rfc/rfc3168.html#section-21)). That leaves four patterns for three
meanings. The spare one, the second ECN-capable value, was meant mainly for catching cheats: a
sender could vary the two values, and check that nobody on the way was hiding marks ([RFC 3168
§20.2](https://www.rfc-editor.org/rfc/rfc3168.html#section-20.2)).

### Handshake negotiation and `net.ipv4.tcp_ecn`

Both endpoints must agree to use ECN, and they do it in the three-way handshake (RFC 3168 §6.1.1):

1. The client sends its synchronize (`SYN`) segment with **both `ECE` and `CWR`** set. `tcpdump`
   shows that as `Flags [SEW]`.
2. An ECN-capable server replies with a `SYN-ACK` carrying **`ECE` only** (`Flags [S.E]`).

Linux's default is `net.ipv4.tcp_ecn = 2`: "accept ECN if the peer asks, but never ask" (the
[kernel documentation](https://docs.kernel.org/networking/ip-sysctl.html) gives no reason for it).
RFC 3168 §6.1.1.1 records one risk of asking: some faulty firewalls, load balancers and intrusion
detection systems dropped or reset a SYN that had the ECN flags set. Setting `tcp_ecn = 1` makes `client`
ask for ECN on its outgoing connections.

<details class="deeper"><summary>Going deeper: the negotiation's fine print, and the packets that never carry ECT</summary>

**Why both flags on the SYN.** RFC 3168 §6.1.1.2 reports at least one faulty TCP implementation that
copied the reserved bits of the received segment into its ACKs. If a client asked with ECE alone,
such a server would answer with ECE set and seem to agree. Asking with `ECE` *and* CWR, and
requiring the answer to carry `ECE` *without* `CWR`, means a mere echo (`[S.EW]`) doesn't count as
agreement.

**Which packets are marked ECT.** RFC 3168 keeps the SYN and SYN-ACK (§6.1.1), pure ACKs (§6.1.4),
retransmissions (§6.1.5) and window probes (§6.1.6) Not-ECT. Its reasons differ by packet. TCP had
no way to react to congestion on the ACK path. A marked retransmission could hide a congestion
signal if it was lost later, and could be abused by an attacker who spoofs out-of-window packets. A
lost window probe goes unnoticed by the receiver.

Only new data segments carry `ECT(0)`. That is why `IpExtInECT0Pkts` on `server` counts roughly the
data packets of the upload, not every packet of the connection. (RFC 8311 §4.3 later allowed
experiments that mark some of these packets too.)

**Falling back.** RFC 3168 §6.1.1.1 lets a host resend a SYN with `CWR` and `ECE` cleared if the ECN
SYN gets a reset or no reply. Linux does this for a retransmitted SYN
(`net.ipv4.tcp_ecn_fallback = 1` is its default, per the [kernel
documentation](https://docs.kernel.org/networking/ip-sysctl.html)).

</details>

```show
title: Asking for ECN in the handshake
text: Step through the handshake Task 1 captures below, after client is set to ask for ECN.
simplifies: The two SYN packets of Task 1's capture, with the routers left out; the final ACK and the data are not drawn.
scene:
  type: ladder
  parties: [client, server]
  from: "tcp-queues-ecn-ecn Task 1, tcpdump on client (README output)"
simulate:
  - caption: Linux's default tcp_ecn=2 never asks for ECN on its own connections, so until Task 1 client's uploads ran without it and r1 could only drop.
    mark: {client: {text: "won't ask", tone: muted}, server: {text: would accept, tone: info}}
  - caption: With tcp_ecn=1, client's opening SYN sets two extra flags, ECN-Echo (ECE) and Congestion Window Reduced (CWR). tcpdump prints them as E and W, [SEW]. Together they mean "I'd like ECN".
    send:
      - from: client
        to: server
        label: "open, asks for ECN [SEW]"
        pdu: {proto: TCP SYN, Ports: 49840 > 5201, Flags: "SEW (SYN, ECE, CWR)"}
        tag: [Flags]
    mark: {client: {text: asks for ECN, tone: info}}
  - caption: server's tcp_ecn=2 accepts a request, so its SYN-ACK sets ECE only, [S.E]. That means "yes, ECN".
    send:
      - from: server
        to: client
        label: "reply, says yes [S.E]"
        pdu: {proto: TCP SYN-ACK, Ports: 5201 > 49840, Flags: "S.E (SYN, ACK, ECE)"}
        new: [Flags]
        tag: [Flags]
    mark: {server: {text: accepts ECN, tone: ok}}
  - caption: Both sides agreed, so client's data packets now carry ECT(0) in the IP header, "mark me instead of dropping". Task 2 counts what that changes.
    mark: {client: {text: "ECN on, ECT(0)", tone: ok}}
```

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

`tcpdump` prints `E` for `ECE` and `W` for `CWR`. So `client`'s `SYN` `[SEW]` offers ECN, and
`server`'s `SYN-ACK` `[S.E]` accepts it. `server` accepts because its default `tcp_ecn=2` accepts
incoming ECN requests.

**Predict:** the last lab's upload lost 24 to 29 packets to CoDel. With ECN on both ends, how many will it
lose now, and will the ping change?

**Task 2.** Reset the counters you are going to read, then run the upload with a ping and read
them on all three nodes.

Why reset? The counters only ever go up. `r1`'s queue still holds the totals of every upload since it
was created, including the last lab's drops. `server`'s counters already include Task 1's handshake
upload.

So first give `r1` a fresh queue. A queue discipline (qdisc) starts its statistics at zero when it
is created, and only then. `tc qdisc replace` or `tc qdisc change` on the same handle keeps the old
totals (we measured it). So delete it and add it again:

```bash on:r1
tc qdisc del dev eth2 parent 1:10
tc qdisc add dev eth2 parent 1:10 handle 20: fq_codel
```

```vendors
ios-xe:
  cmd: |
    policy-map WAN-OUT
     class class-default
      random-detect
      random-detect ecn
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html
junos:
  cmd: |
    # at [edit class-of-service]; ECN marking needs a WRED drop profile on the queue
    set schedulers be-sched explicit-congestion-notification
    set schedulers be-sched drop-profile-map loss-priority low protocol any drop-profile be-dp
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/example/cos-schedulers-explicit-congestion-notification-configuring.html
```

For the hosts' counters, use `nstat`. `nstat -n` prints nothing; it saves every counter's current
value. A later `nstat` without `-a` prints only how much each one grew since. `-z` also shows the
ones that didn't grow.

```bash on:server
nstat -n
```

```bash on:client
nstat -n
iperf3 -c 192.168.2.10 -t 10 -b 20M | grep -E 'sender|receiver' &
sleep 4; ping -c 10 -i 0.3 192.168.2.10 | tail -1; wait
nstat -z TcpExtTCPDeliveredCE
```

```bash on:r1
tc -s qdisc show dev eth2 parent 1:10
```

```bash on:server
nstat -z IpExtInECT0Pkts IpExtInCEPkts
```

### What happened

A sample run, trimmed to the lines that matter:

```text
rtt min/avg/max/mdev = 20.296/21.203/25.381/1.429 ms
[  5]   0.00-10.00  sec  11.6 MBytes  9.75 Mbits/sec    0             sender
TcpExtTCPDeliveredCE            667                0.0
 Sent 12440313 bytes 8244 pkt (dropped 0, overlimits 0 requeues 0)
  maxpacket 1514 drop_overlimit 0 new_flow_count 17 ecn_mark 26
IpExtInECT0Pkts                 8197               0.0
IpExtInCEPkts                   26                 0.0
```

Trace the ECN loop across all three nodes' counters:

- **On `r1`: marks, not drops.** `ecn_mark 26` while `dropped` stayed at `0`: `fq_codel` marked 26
  packets `CE` instead of dropping them. All three of our runs gave 26 marks. The queue was new, so every
  number on these lines belongs to this one upload. `Sent 8244 pkt` is everything `client` sent
  towards `server` while you watched.
- **On `server`: the marks arrive.** `IpExtInECT0Pkts 8197` counts the unmarked ECN-capable packets
  that arrived: about 8,200 per 10-second upload (8,188 to 8,203 in three of our runs).
  `IpExtInCEPkts 26` is exactly the 26 packets `r1` marked `CE`, which `server` echoed back with
  `ECE`.
- **Why the totals don't quite match.** The two together make 8,223, a few short of the 8,244 `r1`
  sent. The rest are packets that are never ECN-capable: the pings, the handshakes, and pure ACKs
  without data (RFC 3168 §6.1.1 and §6.1.4).
- **On `client`: the echo.** `TcpExtTCPDeliveredCE 667` is far more than 26 marks. It counts the
  packets acknowledged by ACKs that carried `ECE`. In classic ECN the receiver sets `ECE` on every
  ACK from the first `CE` until the sender's `CWR` arrives, a full round trip later. Our runs read
  663 to 667.
- **The result.** `iperf3` reports about 9.7 Mbit/s with **0 retransmissions**, and the ping
  averaged **20.7 to 21.2 ms**.

```show
title: Task 2, 26 marks and no drops
text: Simulated, from the counters above. Step through where each counter on the three nodes moved.
tables:
  "counters":
    columns: [node, counter, value]
    rows:
      - [r1, ecn_mark, "0"]
      - [server, IpExtInCEPkts, "0"]
      - [client, retransmissions, "-"]
simulate:
  - caption: The upload's packets leave client as ECT(0). server counts about 8,200 such unmarked ECN-capable packets.
    send:
      - {path: [client, r1, r2, server], label: "data, ECT(0)", color: "#e8590c"}
  - caption: Whenever CoDel on r1 would have dropped, it marks CE instead. Over 10 seconds that happens 26 times in this run, and dropped stays at 0.
    send:
      - {path: [r1, r2, server], label: "data, CE", color: "#c92a2a"}
    tables: {"counters": {set: [[r1, ecn_mark, "26"], [server, IpExtInCEPkts, "26"]]}}
  - caption: server echoes each with ECE; client cuts cwnd and answers CWR. The upload keeps 9.75 Mbit/s with 0 retransmissions, and the ping stays at 21.2 ms.
    send:
      - {path: [server, r2, r1, client], label: "ACK + ECE", color: "#c2255c"}
      - {path: [client, r1, r2, server], label: "data + CWR", color: "#2b8a3e", at: 2.1}
    tables: {"counters": {set: [[client, retransmissions, "0"]]}}
```

```quiz
question: "With ECN on, r1 marked about as many packets as it used to drop (24 to 29). What did client gain?"
choices:
  - text: "The same slow-down signal with no lost packets, so nothing had to be resent"
    correct: true
    why: "A CE mark delivers the packet and the congestion signal together; 0 retransmissions instead of one per drop."
  - text: "A faster upload, because ECN raises the link speed"
    why: "Throughput stayed near 10 Mbit/s; the link still carries 10 Mbit/s."
  - text: "No more congestion signals at all"
    why: "There were as many signals; they just arrived as marks instead of losses, and client still cut its window."
```

```quiz
question: "server receives a packet marked CE. What does it do?"
choices:
  - text: "Drops it, because it was marked"
    why: "A CE packet is delivered normally; the mark is information, not a fault."
  - text: "Sets ECE on its ACKs to client until a segment with CWR arrives"
    correct: true
    why: "The mark is in the IP header of data going to server; TCP's ECE flag carries it back to the sender, and CWR confirms the sender reacted."
  - text: "Slows down its own sending"
    why: "server is the receiver here; the sender that caused the queue, client, must slow down."
```

<details class="deeper"><summary>Going deeper: one ECE per round trip, and what Data Center TCP (DCTCP) does instead</summary>

Classic ECN feedback is coarse. The receiver sets `ECE` on every ACK from the first `CE` until it
sees `CWR`, so whether one packet or fifty were marked in that round trip, the sender sees the same
thing: "at least one". RFC 3168 §6.1.2 therefore says the sender reacts **at most once per window**,
exactly as for losses in one window. In Task 2, 26 marks over 10 seconds, about 0.4 seconds apart on
average, meant up to 26 window cuts, one per round trip that carried a mark.

DCTCP (RFC 8257) changed both ends to use the *amount* of marking. The receiver echoes `CE` state
accurately (each ACK carries `ECE` if and only if the packets it covers were marked). It sets `ECE`
according to the `CE` state of the packets it last received, and sends an immediate ACK whenever
that state flips (§3.2).

The sender keeps a running fraction of marked bytes, `α ← (1 − g)·α + g·F` with g = 1/16, where F is
the fraction marked in the last window (RFC 8257 calls it M, and says some implementations use g =
1/16, §4.2). It then cuts `cwnd ← cwnd × (1 − α/2)` (RFC 8257 §3.3): a little marking means a small
cut, total marking means halving.

Switches mark when the queue passes a small configured threshold (§3.1), so queues stay short. Linux
has it as `dctcp`, and fq_codel can mark at a fixed sojourn time with `ce_threshold`
([tc-fq_codel(8)](https://man7.org/linux/man-pages/man8/tc-fq_codel.8.html)).

RFC 8257 §5 warns that DCTCP and conventional TCP do not coexist well in one queue, which is the
problem L4S's dual queue addresses.

</details>

## L4S, in outline

Classic ECN treats a single `CE` mark exactly like a packet loss: cut `cwnd` by 30–50%. **L4S**
(RFC 9330) goes further:

- **The sender expects many marks.** L4S senders mark their packets `ECT(1)` (RFC 9331). They expect
  *frequent* marks, and trim `cwnd` in proportion to the share of packets marked.
- **So the router can mark early.** Because each mark costs the sender little, a router can mark as
  soon as a queue reaches ~1 ms.
- **A separate queue keeps the two kinds apart.** A dual-queue router (RFC 9332) puts `ECT(1)` L4S
  flows into their own very short queue, beside classic traffic. In the experiments RFC 9332 §1.4 describes,
  the average queueing delay of L4S packets stayed below 1 ms.

L4S needs both scalable senders (such as TCP Prague) and dual-queue routers. This lab's kernel has
neither.

```mermaid
flowchart TD
  A["packet arrives"] --> B{"ECN field?"}
  B -->|"ECT(1): L4S"| L["short L4S queue,<br/>mark early and often"]
  B -->|"ECT(0) or not ECN"| C["classic queue,<br/>AQM drops or marks"]
  L --> O["out"]
  C --> O
```

```show
title: Two queues at an L4S router
text: Simulated. Step through classic and L4S traffic sharing a dual-queue router.
simplifies: This lab's kernel has neither TCP Prague nor a dual-queue router; r1 stands in for one to show the idea.
start:
  ports: {r1:eth2: {text: dual queue, tone: info}}
simulate:
  - caption: A classic ECN flow sends ECT(0) packets. They go into r1's classic queue, where the AQM marks rarely and the sender cuts cwnd by 30–50% for each mark.
    send:
      - {path: [client, r1, r2, server], label: "classic, ECT(0)", color: "#e8590c"}
  - caption: An L4S flow sends ECT(1) packets. They go into a separate, very short queue, which marks as soon as about 1 ms of queue forms.
    send:
      - {path: [client, r1], label: "L4S, ECT(1)", color: "#1c7ed6"}
      - {path: [r1, r2, server], label: "L4S, many CE", color: "#c92a2a", at: 0.9}
  - caption: The L4S sender expects many marks and trims its window in proportion to the share of marked packets, a little each round trip, instead of halving. Its queue stays near 1 ms at full speed.
    send:
      - {path: [server, r2, r1, client], label: ACKs echo marks, color: "#c2255c"}
    ports: {r1:eth2: {text: "L4S queue ≈ 1 ms", tone: ok}}
```

```quiz
question: "Why can an L4S queue mark packets at about 1 ms of queueing, while classic ECN can't?"
choices:
  - text: "L4S senders trim their window in proportion to the share of marked packets, so frequent marks don't collapse their rate"
    correct: true
    why: "A classic sender cuts 30–50% for every mark; marking that often would starve it. Scalable senders like TCP Prague respond gently to each mark."
  - text: "L4S packets are smaller, so they need less queue"
    why: "L4S changes the marking and the sender's response, not packet size."
  - text: "L4S routers have faster links"
    why: "The dual queue shares the same link; the short queue comes from frequent marking and proportional response."
```

## Summary

- Explicit Congestion Notification (ECN) lets a router tell a sender to slow down by marking a
  packet instead of dropping it. The packet is delivered, so nothing has to be resent.
- The mark lives in two bits of the IP header. A router must drop a packet that says Not-ECT, and
  may mark one that says it is ECN-capable. The mark itself is Congestion Experienced (CE).
- The news travels back in the TCP header. The receiver sets ECN-Echo (ECE) on its ACKs until the
  sender answers with Congestion Window Reduced (CWR).
- Both ends must agree to ECN in the handshake. Linux accepts a request by default but never makes
  one, so you turned asking on at the client and read the request and the answer in a capture.
- In the sample run r1 marked 26 packets and dropped none. The upload kept about 9.7 Mbit/s with no
  retransmissions, and the ping stayed near 21 ms.
- A classic sender treats one mark like a loss and reacts at most once per window. That is why it
  cannot stand frequent marks.
- L4S senders expect many marks and trim their window in proportion, so a router can mark early and
  keep a separate, very short queue for them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Explicit Congestion Notification (ECN) | A way for a router to signal congestion by marking a packet instead of dropping it | How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168) |
| Not-ECT | The sender does not do ECN, so a congested router must drop the packet | How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168) |
| ECN-capable (ECT) | The sender does ECN: mark this packet rather than dropping it | How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168) |
| Congestion Experienced (CE) | The value a congested router writes in the IP header in place of a drop | How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168) |
| ECN-Echo (ECE) | The TCP flag with which the receiver reports a marked packet to the sender | How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168) |
| Congestion Window Reduced (CWR) | The TCP flag with which the sender confirms that it slowed down | How ECN works across IP and Transmission Control Protocol (TCP) (RFC 3168) |
| ECN negotiation | The SYN asks with both flags set, and the SYN-ACK agrees with ECE alone | Handshake negotiation and net.ipv4.tcp_ecn |
| L4S | Low Latency, Low Loss and Scalable throughput: frequent early marks, a proportional response and a separate short queue | L4S, in outline |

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
- Stop it: mark only in the routers you run, and keep AQM on the bottleneck. `fq_codel` does not
  punish a flow that ignores marks: RFC 8290 §5.2.6 says such a flow's marked packets can pile up to
  the overall packet limit. What contains it is flow queuing, which gives it only its own queue, and
  the head drops from the largest queue once the limit is reached (§4.1).

## Further consideration

1. Some faulty firewalls dropped or reset SYNs that had the ECN flags set (RFC 3168 §6.1.1.1), a risk of
   asking for ECN. How would you find out whether a path is safe for it?
2. L4S senders react to marks in proportion. Why can't a classic sender share a queue with them
   fairly, and how does a dual queue fix that?

## Reference

- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the ECN field and its code points; §6.1 ECE, CWR and the handshake (§6.1.1)
- [RFC 3168 §6.1.1–6.1.6](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.1): the handshake, §6.1.1.2 why the SYN sets both flags, and which packets stay Not-ECT and why (§6.1.4 pure ACKs, §6.1.5 retransmissions, §6.1.6 window probes)
- [RFC 3168 §6.1.1.1, §6.1.2](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.1.1): falling back to a non-ECN SYN; reacting at most once per window
- [RFC 3168 §6.1.1, §6.1.3, §6.1.4](https://www.rfc-editor.org/rfc/rfc3168.html#section-6.1.3): SYNs and pure ACKs are sent Not-ECT; the receiver sets ECE on every ACK until a CWR arrives
- [RFC 8290 §5.2.6](https://www.rfc-editor.org/rfc/rfc8290.html#section-5.2.6): FQ-CoDel marks instead of dropping for ECN-capable packets; unresponsive marked flows can grow to the packet limit; [§4.1](https://www.rfc-editor.org/rfc/rfc8290.html#section-4.1) head drops from the largest queue at the limit
- [RFC 8311](https://www.rfc-editor.org/rfc/rfc8311.html): relaxing restrictions on ECN experiments, freeing ECT(1); [§4.3](https://www.rfc-editor.org/rfc/rfc8311.html#section-4.3) experiments with ECT on control packets and retransmissions
- [RFC 9330](https://www.rfc-editor.org/rfc/rfc9330.html): the L4S architecture (shallow marking threshold of about 1 ms); [RFC 9331](https://www.rfc-editor.org/rfc/rfc9331.html): ECT(1) for L4S; [RFC 9332](https://www.rfc-editor.org/rfc/rfc9332.html): the dual-queue coupled AQM
- [RFC 8257](https://www.rfc-editor.org/rfc/rfc8257.html): Data Center TCP (DCTCP); [§3.1–3.3](https://www.rfc-editor.org/rfc/rfc8257.html#section-3.1): switch marking, the receiver's ECE rule, the α estimate and the cut `cwnd × (1 − α/2)`; [§4.2](https://www.rfc-editor.org/rfc/rfc8257.html#section-4.2): g = 1/16 used in some implementations; [§5](https://www.rfc-editor.org/rfc/rfc8257.html#section-5): coexistence
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_ecn`, `tcp_ecn_fallback`
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_ecn_clear_syn()` drops the ECN flags from a resent SYN when `tcp_ecn_fallback` is set
- [Linux `tcp_input.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8) (`tcp_newly_delivered()`): `TCPDeliveredCE` adds the packets newly delivered by each ACK that carries ECE
- [tc-fq_codel(8)](https://man7.org/linux/man-pages/man8/tc-fq_codel.8.html): `ce_threshold`
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-n` updates the history without printing, a plain call prints the increments since the last one, `-z` zeros
- [Cisco: random-detect ecn](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/qos/command/qos-cr-book/qos-q1.html): ECN marking with WRED (vendor tab)
- Padma Bhooma (Apple), ["TCP ECN: Experience with enabling ECN on the Internet"](https://datatracker.ietf.org/meeting/98/materials/slides-98-maprg-tcp-ecn-experience-with-enabling-ecn-on-the-internet-padma-bhooma-00.pdf), IETF 98 MAPRG, 2017: Apple's staged rollout
- Live output from this lab (Dec 11 2026): three Task 2 runs, each on a deleted and re-added `fq_codel` and after `nstat -n` (26 marks each, 8,188 to 8,203 ECT(0) packets, `TcpExtTCPDeliveredCE` 663 to 667); `tc qdisc replace` and `change` on the same handle kept the old totals
- V. Jacobson (Lawrence Berkeley Laboratory) and M. Karels (University of California at Berkeley), ["Congestion Avoidance and Control"](https://ee.lbl.gov/papers/congavoid.pdf), SIGCOMM 1988, slightly revised: why loss was preferred to a new header bit
- K. Ramakrishnan and S. Floyd, ["A Proposal to add Explicit Congestion Notification (ECN) to IP" (RFC 2481)](https://www.rfc-editor.org/rfc/rfc2481.html), January 1999: the experimental version
- K. Ramakrishnan, S. Floyd and D. Black, ["The Addition of Explicit Congestion Notification (ECN) to IP" (RFC 3168)](https://www.rfc-editor.org/rfc/rfc3168.html), September 2001: §20.2 why there are two ECT values; §21 why ECN uses two bits
