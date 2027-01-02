# TCP troubleshooting

## Introduction

**What this lab is about.** A complaint that "the network is slow" names a symptom, not a cause.
The Transmission Control Protocol (TCP) behind a slow transfer is always limited by something, and
the module's earlier labs showed each limit one at a time, on purpose, with the cause known in
advance. Real tickets don't come that way. Here you work from the symptom back to the cause, using
live evidence from the hosts and packet captures.

**Where the method comes from.** The reading `tcp-reading-performance` sets out the list of limits
and a repeatable way to narrow a complaint down; *How to work a ticket* turns it into steps for this
lab.

**Where this lab fits.** This is the last lab of the TCP module, after `tcp-network-conditions`.
It draws on every series before it, so the *Before you start* list below names the ones to review.

## Before you start

This lab builds on the whole Transmission Control Protocol (TCP) module. You should be able to
explain:

- from `tcp-flow-control`: the receive window and the bandwidth-delay product;
- from `tcp-reliability`: acknowledgments, duplicate acknowledgments, and the retransmission
  timeout;
- from the congestion-control and queue labs: the congestion window, and delay in a router's queue;
- from `tcp-segments-latency`: segment size, how a host learns the largest packet a path carries,
  and offloads.

## Scenario

You look after a small office's network. Four PCs, each on its own port of the office router `r1`,
reach a file server in the data center across one Wide Area Network (WAN) link, `r1`–`r2`:
20 Mbit/s each way, 25 ms each way. The link is quiet. Every PC should download `data.bin`
(8 megabytes (MB)) at about 18 Mbit/s and upload at about the same. Four tickets are waiting:

1. **Ticket 1, finance (`client1`):** "Downloads from the file server are slow. About 5 Mbit/s, and
   the link isn't busy."
2. **Ticket 2, design (`client2`):** "Big downloads crawl, slower than anyone else's, and the speed
   jumps around."
3. **Ticket 3, the lab (`client3`):** "Downloading is fine. Uploading results to the server never
   finishes. Logging in and small things work."
4. **Ticket 4, the meeting room (`client4`):** "Downloads top out around 10 Mbit/s. We reset the
   PC's network settings to the defaults and nothing changed."

You manage every node here. Each ticket has one cause, and none of them is the WAN link's speed or
delay.

| Node | Role | Address |
|---|---|---|
| `client1` | finance PC | `192.168.11.10/24`, gateway `192.168.11.1` (r1 eth1) |
| `client2` | design PC | `192.168.12.10/24`, gateway `192.168.12.1` (r1 eth2) |
| `client3` | lab PC | `192.168.13.10/24`, gateway `192.168.13.1` (r1 eth3) |
| `client4` | meeting room PC | `192.168.14.10/24`, gateway `192.168.14.1` (r1 eth4) |
| `r1` | office router (FRR) | eth1–eth4 to the PCs, eth5 `10.0.1.0/31` → r2 |
| `r2` | data center router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.20.1/24` |
| `server` | web server (`/data.bin`, 8 MB) and iperf3 on TCP port 5201 | `192.168.20.10/24` |

All PCs have segmentation offloads turned off, so a capture shows one segment per packet.

## Concepts for this lab

### What can limit a TCP transfer

A TCP transfer runs as fast as its tightest bottleneck allows. Before you look at router or host
configuration, sort the symptom into one of the categories below. Use live evidence from the
**sender**: the server for a download, the client PC for an upload. The list is not in any
particular order, and a real network can show any of them.

- **Path size:** each endpoint picks its Maximum Segment Size (MSS) from its own local Maximum
  Transmission Unit (MTU): 1,460 B on 1,500 B Ethernet. Linux also sets the Don't Fragment (DF) bit.
  Path MTU Discovery (PMTUD) relies on a router with a smaller MTU sending back an Internet Control
  Message Protocol (ICMP) "fragmentation needed" (Type 3 Code 4). If that message doesn't reach the
  sender, small packets (the handshake, logins, short replies) succeed while **full-size data
  segments vanish** (Request for Comments (RFC) 2923). `ss -ti` shows `unacked` segments stuck with a rising `backoff`.
  Captures on the two sides of the suspect hop show full-size segments going in and never coming
  out.
- **The sending application:** TCP can only send what the application hands it. A program that
  reads slowly from disk, or waits for a reply between small writes, leaves the connection idle.
  `ss -ti` shows `app_limited`, and a capture shows gaps with nothing in flight.
- **Flow control (the receive window, `rwnd`):** the sender may have at most `rwnd` unacknowledged
  bytes in flight. That caps throughput at `rwnd ÷ RTT`, where RTT is the round-trip time
  (RFC 7323 §1.1). On a 20 Mbit/s, 50 ms path, the **Bandwidth-Delay Product
  (BDP)** is `20 Mbit/s × 0.05 s = 125` kilobytes (KB). Without window scaling, the 16-bit window
  header caps `rwnd` at 65,535 bytes (~10.5 Mbit/s at 50 ms). A window smaller than the BDP gives a
  **steady, flat ceiling** with zero retransmissions and a high `rwnd_limited` in `ss -ti`.
- **Queueing delay:** a queue in front of a slow link holds packets instead of dropping them. The
  rate stays at the link's speed, but every packet waits. `ss -ti` shows `rtt` far above `minrtt`,
  with few or no retransmissions. Some queueing is normal for a loss-based sender (see the healthy
  output below); hundreds of milliseconds of it is bufferbloat.
- **The path between the hosts:** routers, firewalls and proxies are part of every connection, and
  any of them can inspect, delay or rewrite packets. When the two ends disagree about what was sent
  or received, a capture at each end shows which one is right.
- **The sender's own send buffer:** the sender can only keep in flight what fits in its send
  buffer. If that buffer is smaller than the BDP, `ss -ti` shows `sndbuf_limited`.
- **Packet loss and congestion control (`cwnd`):** loss-based algorithms like CUBIC and Reno cut
  `cwnd` on every loss event (RFC 5681 §3). Even a few percent packet loss on a 50 ms path keeps
  `cwnd` to a handful of segments ([Mathis et al., 1997](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf)). Throughput is then both **low and erratic**. You see a climbing `retrans` in
  `ss -ti`, a rising `TcpRetransSegs` in `nstat`, and duplicate acknowledgments (ACKs) in
  captures.

### Reading `ss -ti` and `nstat` during a transfer

Always run `ss -ti` on the **sender**, *while the transfer is active*. Once a transfer finishes,
the socket closes and its metrics vanish.

| Field | Meaning | What to check |
|---|---|---|
| `wscale:a,b` | Peer's shift (`2ᵃ`), local shift (`2ᵇ`) | Absent means window scaling was not negotiated (64 KB ceiling) |
| `rtt:srtt/rttvar`, `minrtt` | Smoothed RTT, jitter, and empty-queue RTT (ms) | `rtt` well above `minrtt` indicates queueing delay |
| `rto`, `backoff` | Retransmission timeout (ms) and exponential backoff count | High `rto` or `backoff > 0` means repeated timeouts |
| `cwnd` / `ssthresh` | Congestion window and slow-start threshold (segments) | Low `cwnd` with `retrans` indicates packet loss |
| `snd_wnd` | Peer's currently advertised receive window (bytes) | Below BDP (125 KB here) throttles throughput |
| `retrans:cur/tot` | Active / total retransmitted segments | Rising count confirms drops along the path |
| `delivery_rate` | Achieved byte delivery rate (bps) | Compares directly against the 18–20 Mbit/s baseline |
| `rwnd_limited` | Time and % spent blocked by the peer's receive window | High % points to the receiver's buffer or `wscale` negotiation |

For the full diagnostic methodology and worked examples, see `tcp-reading-performance`.

<details class="deeper"><summary>Going deeper: what the sender's timers and counters measure</summary>

`ss -ti` reads the kernel's per-connection record (`tcp_info`), so every number is the sender's own
view. `busy`, `rwnd_limited` and `sndbuf_limited` are running totals of time. The kernel starts a
clock whenever the connection is sending, or is held back by the receive window or the send
buffer. There is no separate congestion-window timer; that time counts as plain busy. So the
percentage tells you where the busy time went, not what happened in the last second.

The retransmission timeout follows RFC 6298: smoothed round trip plus four times its variation.
Linux never lets that variation term fall below 200 ms, so the timer is at least the smoothed round
trip plus 200 ms. Each timeout doubles it and adds one to `backoff`; an acknowledgment
of new data resets `backoff` to 0. On a 50 ms path a healthy `rto` is about 250 ms; `backoff:3`
means three timeouts in a row and a timer now eight times as long.

`nstat` reads host-wide counters, so they mix every connection. `nstat -az` prints absolute values
(including zeros); plain `nstat` prints what changed since the last call. Run it once, start the
transfer, run it again, and read only the difference. `TcpRetransSegs` counts every resent segment;
`TcpExtTCPTimeouts` counts only retransmission-timer expiries (the slow recovery path);
`TcpExtTCPLostRetransmit` counts retransmissions that were lost again.

</details>

## How to work a ticket

A slow or stuck TCP transfer is limited by one of three things: the **receiver** (its window), the
**network** (loss, delay or size), or the **sender** (its congestion window or its buffer). Find
which one before you look for a setting.

```mermaid
flowchart TD
  A["Reproduce it: time a transfer<br/>from the user's PC"] --> B["ss -ti on the sender<br/>during the transfer"]
  B --> C{"rwnd_limited high?"}
  C -->|yes| R["the receiver's window:<br/>its buffer, and wscale on both ends"]
  C -->|no| D{"retrans climbing?"}
  D -->|yes| N["loss in the path:<br/>follow it one hop at a time"]
  D -->|no| E{"bytes stuck, nothing acknowledged?"}
  E -->|yes| S["a size problem:<br/>compare captures at both ends of each link"]
  E -->|no| F["the sender: cwnd, buffers"]
```

Your general diagnostic toolkit, on any node:

```bash on:server
ss -tin dst 192.168.11.10
nstat -az TcpRetransSegs TcpExtTCPTimeouts TcpExtTCPLostRetransmit
```

```bash on:r1
tc -s qdisc show
ip -s link show eth1
```

```bash on:client1
sysctl net.ipv4.tcp_rmem net.ipv4.tcp_window_scaling
tcpdump -n -i eth1 -c 4 'tcp[tcpflags] & tcp-syn != 0'
```

A download's sender is `server`; an upload's sender is the PC. Run `ss -ti` on the sender, while the
transfer runs: start the download in one terminal and read `ss` in another, or put the download in
the background with `&`.

### What healthy output looks like

`client3`'s downloads are fine, so they're a baseline. On `server`, during a download to `client3`,
for example (the numbers change through the transfer and from run to run):

```text
ESTAB 0      2278120 192.168.20.10:80   192.168.13.10:39966
	 cubic wscale:7,7 rto:352 rtt:151.248/0.476 ... cwnd:282 ssthresh:127 ... bytes_acked:4351550 ...
	 delivery_rate 19061416bps ... minrtt:50.727 snd_wnd:804352 rcv_wnd:65152
```

(`...` marks fields left out.) Read it field by field:

- `wscale:7,7`: both ends scale their windows.
- `snd_wnd:804352`: the receiver offers about 800 KB (it grows during the transfer). That is far
  more than the 125 KB BDP the path needs (20 Mbit/s × 50 ms).
- `delivery_rate` is 19 Mbit/s, and there is no `retrans` field and no `rwnd_limited` field.
- `minrtt` is the path's 50 ms. `rtt` is higher because CUBIC keeps a queue at `r2`, which is
  normal for a loss-based sender.

## Part 1 — Ticket 1: slow downloads in finance

```mermaid
flowchart TD
  P["client1<br/>192.168.11.10"] --> A["r1 eth1"] --> W["r1 eth5 to r2<br/>WAN"] --> B["r2"] --> S["server<br/>192.168.20.10"]
```

```bash on:client1
curl -s -o /dev/null -w '%{speed_download} bytes/s\n' http://192.168.20.10/data.bin
```

```show
title: "The baseline: client3's download, read from the sender"
text: Step through a healthy download to client3, the PC whose downloads are fine, and fill in what ss -ti on server shows for it. Then read the same lines for the user's download.
simplifies: The handshake options other than MSS and window scale, slow start and the teardown are left out. The table values are the README's sample from one run; they change from run to run.
tables:
  "server: ss -ti, client3's download":
    columns: [field, baseline, what it rules out]
    rows: []
simulate:
  - caption: "client3 opens the connection. Its SYN (synchronize) carries its MSS (Maximum Segment Size) and its window scale shift, and server's SYN-ACK carries server's own. Both ends need the option for scaling to be on."
    send:
      - path: [client3, r1, r2, server]
        label: "SYN · wscale 7"
        color: "#1c7ed6"
        pdu: {proto: TCP SYN, Source IP: 192.168.13.10, Destination IP: 192.168.20.10, Destination port: 80, MSS: 1460, Window scale: 7}
        tag: [MSS, Window scale]
      - {path: [server, r2, r1, client3], label: "SYN-ACK · wscale 7", color: "#c2255c", at: 2.4}
    tables: {"server: ss -ti, client3's download": {set: [["wscale", "7,7", "a 64 KB window ceiling"]]}}
  - caption: "server is the sender for a download. It sends data.bin toward client3, keeping no more bytes in flight than the smaller of its congestion window and client3's advertised window."
    send:
      - {path: [server, r2, r1, client3], label: data, color: "#e8590c"}
      - {path: [server, r2, r1, client3], label: data, color: "#e8590c", at: 0.4}
      - {path: [server, r2, r1, client3], label: data, color: "#e8590c", at: 0.8}
    tables: {"server: ss -ti, client3's download": {set: [[snd_wnd, "804352 (BDP is 125 KB)", the receiver's window as the limit], [rwnd_limited, absent, the receiver's window as the limit]]}}
  - caption: "client3 acknowledges what arrived, and every ACK carries its current receive window. Nothing goes missing on a healthy path, so server never resends."
    send:
      - path: [client3, r1, r2, server]
        label: "ACK · window"
        color: "#2b8a3e"
        pdu: {proto: TCP ACK, Source IP: 192.168.13.10, Destination IP: 192.168.20.10, Flags: ACK, Window: "client3's free buffer, scaled"}
        tag: [Window]
    tables: {"server: ss -ti, client3's download": {set: [[retrans, absent, loss on the path]]}}
  - caption: "The result: a delivery rate near the WAN's 20 Mbit/s, and a minimum round trip of the path's 50 ms. rtt sits above minrtt because CUBIC keeps a queue at r2, which is normal."
    tables: {"server: ss -ti, client3's download": {set: [[delivery_rate, 19061416bps, "a slow path or sender"], [minrtt, "50.727", extra delay on the path]]}}
  - caption: "Reading it: run ss -tin on server during the user's download and put it beside this table. The first line that differs tells you which branch of How to work a ticket to follow: receiver, network or sender."
```

```show
title: "The baseline in ss's own words"
text: Step through the healthy ss -ti line for client3's download, the fields to compare first.
simplifies: The sample from one run, with "..." for the fields left out; the numbers change during the transfer and from run to run.
scene: {type: terminal, host: server, prompt: "#", from: "tcp-troubleshooting, ss -ti on server during client3's download (README sample)"}
simulate:
  - caption: Both ends scale their windows, 2⁷ each way.
    run:
      cmd: ss -tin dst 192.168.13.10
      out: |
        ESTAB 0      2278120 192.168.20.10:80   192.168.13.10:39966
        	 cubic wscale:7,7 rto:352 rtt:151.248/0.476 ... cwnd:282 ssthresh:127 ... bytes_acked:4351550 ...
        	 delivery_rate 19061416bps ... minrtt:50.727 snd_wnd:804352 rcv_wnd:65152
      hl: {"wscale:7,7": ok}
  - caption: client3 offers about 800 KB of window, far more than the 125 KB the path needs, and there is no rwnd_limited field.
    run: {hl: {"snd_wnd:804352": ok}}
  - caption: No retrans field either, so nothing was lost. Data is delivered at 19 Mbit/s, near the WAN's 20.
    run: {hl: {"delivery_rate 19061416bps": ok}}
  - caption: minrtt is the path's 50 ms. rtt is higher because CUBIC keeps a queue at r2, which is normal for a loss-based sender.
    run: {hl: {"rtt:151.248": info}}
```

**Predict:** if the network were the problem, every PC would be slow. What does it suggest that
`client3` downloads at full speed from the same server over the same WAN?

**Task 1.** Make `client1` download `data.bin` at over 12 Mbit/s.

## Part 2 — Ticket 2: slow and jumpy in design

```mermaid
flowchart TD
  P["client2<br/>192.168.12.10"] --> A["r1 eth2"] --> W["r1 eth5 to r2<br/>WAN"] --> B["r2"] --> S["server<br/>192.168.20.10"]
```

```bash on:client2
curl -s -o /dev/null -w '%{speed_download} bytes/s\n' http://192.168.20.10/data.bin
```

```show
title: "Following a download hop by hop: where each node keeps its evidence"
text: Step through a download from server to client2 and the place each node along the way can be read. Compare each with the same reading for a fast PC.
simplifies: One data segment and one ACK stand for the whole transfer; the WAN's own delay and rate are not drawn.
tables:
  "evidence along the path":
    columns: [node, read it with, compare with]
    rows: []
simulate:
  - caption: "server is the sender. Its socket shows what the whole path did to the connection, but not where: ss -ti for this connection, and nstat's TCP counters before and after the transfer."
    send:
      - path: [server, r2]
        label: "data · 1460 B"
        color: "#e8590c"
        pdu: {proto: TCP data, Source IP: 192.168.20.10, Destination IP: 192.168.12.10, Source port: 80, Length: 1460 B}
        tag: [Destination IP, Length]
    tables: {"evidence along the path": {set: [[server, "ss -tin; nstat before and after", the same download to a fast PC]]}}
  - caption: "The segment crosses r2 and the WAN. Each router port has a queueing discipline (qdisc) with its own counters, and each interface has its own packet and drop counters."
    send: [{path: [r2, r1], label: "data · 1460 B", color: "#e8590c"}]
    tables: {"evidence along the path": {set: [[r2, "tc -s qdisc show; ip -s link show", the same port during a fast PC's download], [r1, "tc -s qdisc show; ip -s link show", every port this download uses]]}}
  - caption: "r1 forwards the segment out of the port toward client2, and client2's ACK comes back the other way. Either direction can be where a problem sits, so read both."
    send:
      - {path: [r1, client2], label: "data · 1460 B", color: "#e8590c"}
      - {path: [client2, r1, r2, server], label: ACK, color: "#2b8a3e", at: 1.0}
    tables: {"evidence along the path": {set: [[client2, "ss -tin; a capture on its link", what server says it sent]]}}
  - caption: "Reading it: the sender says how much went wrong; the hops say where. Read the counters on each hop before and after one transfer, and look for the one that moves while the same reading for a fast PC's download stays still."
```

**Predict:** is this the same fault as Ticket 1 on another PC, or a different one? Which line of
`ss -ti` would tell you?

**Task 2.** Make `client2` download `data.bin` at over 12 Mbit/s.

## Part 3 — Ticket 3: uploads that never finish

```mermaid
flowchart TD
  P["client3<br/>192.168.13.10"] --> A["r1 eth3"] --> W["r1 eth5 to r2<br/>WAN"] --> B["r2"] --> S["server<br/>192.168.20.10"]
```

Run **Upload 4 MB to server** from **Tests**, from `client3` and then from another PC, or:

```bash on:client3
timeout 15 iperf3 -c 192.168.20.10 -n 4M -b 20M
```

```show
title: "A healthy upload, packet by packet"
text: Step through what a working upload from client3 to server looks like, and which packets to look for at each end of a link.
simplifies: One full-size segment stands for the transfer; iperf3's control connection and the teardown are left out.
tables:
  "what crosses each link":
    columns: [packet, size, seen on]
    rows: []
simulate:
  - caption: "The upload's sender is client3. Its SYN to iperf3 on port 5201 is small, and so is the SYN-ACK. Each end offers an MSS (Maximum Segment Size) of 1460 bytes, from its own 1500-byte MTU (Maximum Transmission Unit)."
    send:
      - path: [client3, r1, r2, server]
        label: "SYN · MSS 1460"
        color: "#1c7ed6"
        pdu: {proto: TCP SYN, Source IP: 192.168.13.10, Destination IP: 192.168.20.10, Destination port: 5201, MSS: 1460}
        tag: [Destination port, MSS]
      - {path: [server, r2, r1, client3], label: "SYN-ACK · MSS 1460", color: "#c2255c", at: 2.4}
    tables: {"what crosses each link": {set: [[SYN and SYN-ACK, small, every link]]}}
  - caption: "client3 now sends data in full-size segments: 1460 bytes of payload in a 1500-byte IP packet with the DF (Don't Fragment) bit set. On a healthy path each one crosses every link."
    send:
      - path: [client3, r1, r2, server]
        label: "data · 1500 B · DF"
        color: "#e8590c"
        pdu: {proto: TCP data, Source IP: 192.168.13.10, Destination IP: 192.168.20.10, IP length: 1500 B, DF: set, Payload: 1460 B}
        tag: [IP length, DF]
    tables: {"what crosses each link": {set: [[full-size data, 1500 B, every link]]}}
  - caption: "server acknowledges each segment; the ACKs are small. client3's ss -ti shows the bytes acknowledged climbing, unacked staying low and backoff at 0."
    send: [{path: [server, r2, r1, client3], label: ACK, color: "#2b8a3e"}]
    tables: {"what crosses each link": {set: [[ACK, small, every link]]}}
  - caption: "Reading it: capture on both sides of each hop during the upload and compare what goes in with what comes out, by size and by direction. A packet seen going into a hop and not coming out of it was lost in that hop."
```

**Predict:** the connection opens, so some packets get through in both directions. Which direction
is failing, and how would you prove it?

**Task 3.** Make `client3` upload 4 MB to `server`.

## Part 4 — Ticket 4: a ceiling at 10 Mbit/s

```mermaid
flowchart TD
  P["client4<br/>192.168.14.10"] --> A["r1 eth4"] --> W["r1 eth5 to r2<br/>WAN"] --> B["r2"] --> S["server<br/>192.168.20.10"]
```

```bash on:client4
curl -s -o /dev/null -w '%{speed_download} bytes/s\n' http://192.168.20.10/data.bin
```

```show
title: "The handshake: what each end believes it agreed"
text: Step through a healthy handshake from client4 to server, and how to check that both ends saw the same options.
simplifies: Only the MSS and window scale options are drawn; SACK, timestamps and the rest of the transfer are left out.
tables:
  "the agreement, read on each end":
    columns: [read on, how, healthy sign]
    rows: []
simulate:
  - caption: "client4 opens the connection. Its SYN carries its options: an MSS of 1460 and its window scale shift. The window scale option is sent only in the SYN and SYN-ACK (RFC 7323 §2)."
    send:
      - path: [client4, r1, r2, server]
        label: "SYN · options"
        color: "#1c7ed6"
        pdu: {proto: TCP SYN, Source IP: 192.168.14.10, Destination IP: 192.168.20.10, Destination port: 80, MSS: 1460, Window scale: "client4's shift"}
        tag: [MSS, Window scale]
    tables: {"the agreement, read on each end": {set: [[client4's link, "a capture of the SYN as it leaves", the options client4 sent]]}}
  - caption: "server reads the options as they arrive at its own link. That is what server acts on."
    tables: {"the agreement, read on each end": {set: [[server's link, "a capture of the SYN as it arrives", the same options as it left with]]}}
  - caption: "server answers with its own options. Scaling is on only if both SYNs carried the option, and each end then records what it believes was agreed."
    send:
      - path: [server, r2, r1, client4]
        label: "SYN-ACK · options"
        color: "#c2255c"
        pdu: {proto: TCP SYN-ACK, Source IP: 192.168.20.10, Destination IP: 192.168.14.10, Source port: 80, MSS: 1460, Window scale: "server's shift"}
        tag: [MSS, Window scale]
    tables: {"the agreement, read on each end": {set: [[both hosts, "ss -ti: wscale and mss", the same agreement from both sides]]}}
  - caption: "Reading it: when two ends disagree about what was agreed, a capture at each end shows which is right. Compare the SYN on client4's link with the SYN on server's link, option by option, and the same for the SYN-ACK."
```

A healthy example, from the same download of client3's that Part 1 used as the baseline:

```show
title: "A healthy handshake, captured at both ends"
text: Step through client3's SYN and server's SYN-ACK, each read once as it left and once as it arrived.
simplifies: "A run of client3 fetching data.bin with curl, captured on client3's eth1 and server's eth1. Only the options are drawn; the routers between are left out."
scene:
  type: ladder
  parties: [client3, server]
  from: "tcp-troubleshooting, tcpdump on client3 and server, client3's download (run, Dec 20)"
simulate:
  - caption: client3's SYN leaves with MSS 1460, SACK, timestamps and window scale 7.
    send:
      - from: client3
        to: server
        label: "open (SYN), wscale 7"
        pdu: {proto: TCP SYN, Ports: 45024 > 80, Seq: "3729684399", Options: "mss 1460,sackOK,TS,nop,wscale 7"}
        tag: [Options]
    mark: {client3: {text: sent mss 1460, tone: info}}
  - caption: server's capture shows the same SYN arriving, same sequence number and the same options. Nothing in the path changed them.
    mark: {server: {text: same options in, tone: ok}}
  - caption: server answers with its own options, also MSS 1460 and window scale 7, and client3's capture shows the SYN-ACK arriving unchanged.
    send:
      - from: server
        to: client3
        label: "agree (SYN-ACK), wscale 7"
        pdu: {proto: TCP SYN-ACK, Ports: 80 > 45024, Ack: "3729684400", Options: "mss 1460,sackOK,TS,nop,wscale 7"}
        tag: [Options]
    mark: {client3: {text: same options in, tone: ok}}
  - caption: "Both ends agree, and ss on each side shows it: wscale:7,7. That is the healthy baseline to compare a ticket's host against."
    mark: {client3: {text: "wscale:7,7", tone: ok}, server: {text: "wscale:7,7", tone: ok}}
```

**Predict:** the PC's settings are the defaults, the same as `client3`'s. If the PC isn't the
cause, what's left?

**Task 4.** Make `client4` download `data.bin` at over 12 Mbit/s.

## Summary

- A TCP transfer runs as fast as its tightest limit allows. Name that limit before you touch any
  setting.
- Read the evidence on the sender, while the transfer runs: the server for a download, the PC for an
  upload. When the connection closes, its numbers are gone.
- Sort the symptom into one of three groups first: the receiver, the network or the sender.
- Compare with a healthy transfer on the same network. The first field that differs tells you which
  way to look.
- Host counters mix every connection, so take a reading before and after one transfer and use only
  the difference.
- After each fix, repeat the user's own transfer to confirm the result.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Bandwidth-Delay Product (BDP) | The data needed in flight to fill a path: its rate times its round-trip time | What can limit a TCP transfer |
| Receive window | The most unacknowledged data the receiver allows in flight | What can limit a TCP transfer |
| Congestion window | The sender's own limit, which loss-based algorithms cut on every loss event | What can limit a TCP transfer |
| Application-limited | The program does not hand TCP data fast enough, so the connection sits idle | What can limit a TCP transfer |
| Queueing delay | Time spent waiting in a queue: the round trip rises far above its minimum | What can limit a TCP transfer |
| Send buffer limit | The sender can keep in flight only what fits in its send buffer | What can limit a TCP transfer |
| Minimum round-trip time | The round trip with the queues empty, to compare with the current one | Reading ss -ti and nstat during a transfer |
| Delivery rate | The rate at which data is actually being delivered | Reading ss -ti and nstat during a transfer |
| Baseline | Readings from a healthy transfer, to compare the user's with | What healthy output looks like |

## Verify

```console
labctl check tcp-troubleshooting
```

## Security lens

- Every one of these faults was silent: no log, no alarm, only users saying "slow". TCP hides
  problems by working around them, and only the counters show the cost.
- Notice it: keep a baseline `ss -ti` and `nstat` from a healthy host, so you can compare. Watch
  retransmissions and drop counters on router ports, not only link state.
- Stop it: keep router and host settings under configuration management, so any change nobody
  meant to keep shows up as a difference from the managed copy.

## Further consideration

1. Which of the four tickets would a ping, at the default size, have found? What does that say about
   "ping works" as proof that the network is fine?
2. Two different causes can leave the same signature in the sender's `ss -ti`. Did any two of
   your tickets look alike there? Which evidence told them apart?

## Reference

- [RFC 7323 §1.1](https://www.rfc-editor.org/rfc/rfc7323.html#section-1.1): the 16-bit window limits throughput on long, fat paths; [§2](https://www.rfc-editor.org/rfc/rfc7323.html#section-2): window scaling, and why both SYNs must carry the option
- [RFC 5681 §3](https://www.rfc-editor.org/rfc/rfc5681.html#section-3): loss and the congestion window
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html): TCP problems with path MTU discovery
- [Linux `tcp_rate.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_rate.c?h=v6.8): the `app_limited` mark when the application leaves the pipe partly empty
- Jim Gettys and Kathleen Nichols, ["Bufferbloat: Dark Buffers in the Internet"](https://queue.acm.org/detail.cfm?id=2071893), ACM Queue, 2011: queueing delay without loss behind oversized buffers
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-i` and its fields
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem`, `tcp_window_scaling`
- [Linux `tcp.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp.c?h=v6.8): `tcp_get_info_chrono_stats()`, the busy, receive-window-limited and send-buffer-limited timers (`rwnd_limited`, `sndbuf_limited`)
- [iproute2 `ss.c`](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/misc/ss.c): prints `busy`, `rwnd_limited` and `sndbuf_limited`
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298.html#section-2): RTO = SRTT + max(G, 4 × RTTVAR), doubled on each timeout (§5.5)
- [Linux `tcp_input.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8): `tcp_rtt_estimator()` keeps the variation term at least `tcp_rto_min` (200 ms); `tcp_ack_update_rtt()` resets `backoff`
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-a` absolute counters, `-z` zeros, and deltas since the last call
- Mathis, Semke, Mahdavi and Ott, ["The Macroscopic Behavior of the TCP Congestion Avoidance Algorithm"](https://cseweb.ucsd.edu/classes/wi01/cse222/papers/mathis-tcpmodel-ccr97.pdf), ACM SIGCOMM CCR 27(3), 1997: throughput falls with the square root of the loss rate
- [Linux SNMP counter documentation](https://docs.kernel.org/networking/snmp_counter.html): `TcpRetransSegs`, `TCPTimeouts`, `TCPLostRetransmit`
