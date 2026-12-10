# TCP troubleshooting

## Scenario

You look after a small office's network. Four PCs, each on its own port of the office router `r1`,
reach a file server in the data centre across one Wide Area Network (WAN) link, `r1`–`r2`:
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
| `r2` | data centre router (FRR) | eth1 `10.0.1.1/31`, eth2 `192.168.20.1/24` |
| `server` | web server (`/data.bin`, 8 MB) and iperf3 on TCP 5201 | `192.168.20.10/24` |

All PCs have segmentation offloads turned off, so a capture shows one segment per packet.

## Concepts for this lab

### The four constraints on any TCP transfer

A Transmission Control Protocol (TCP) transfer runs as fast as its tightest bottleneck allows.
Before looking at router or host configuration, classify the symptom into one of four categories
using live evidence from the **sender** (the server for a download; the client PC for an upload):

1. **Flow control (the receive window, `rwnd`):** the sender may have at most `rwnd` unacknowledged
   bytes in flight, capping throughput at `rwnd ÷ RTT` (round-trip time) (Request for Comments (RFC)
   7323 §2). On a 20 Mbit/s, 50 ms path, the **Bandwidth-Delay Product (BDP)** is
   `20 Mbit/s × 0.05 s = 125` kilobytes (KB). Without window scaling, the 16-bit window header caps
   `rwnd` at 65,535 bytes (~10.5 Mbit/s at 50 ms). A window smaller than the BDP produces a
   **steady, flat ceiling** with zero retransmissions and high `rwnd_limited` in `ss -ti`.
2. **Packet loss and congestion control (`cwnd`):** loss-based algorithms like CUBIC and Reno cut
   `cwnd` on every loss event (RFC 5681 §3). Even a few percent packet loss on a 50 ms path keeps
   `cwnd` tiny and makes throughput both **low and erratic**, with climbing `retrans` in `ss -ti`,
   rising `TcpRetransSegs` in `nstat`, and duplicate acknowledgements (ACKs) in captures.
3. **Path size (MTU / MSS and Path MTU Discovery (PMTUD)):** each endpoint picks its Maximum Segment
   Size (MSS) from its own local Maximum Transmission Unit (MTU) (1,460 B on 1,500 B Ethernet) and
   sets the Don't Fragment (DF) bit. If a downstream link has a smaller MTU and Internet Control
   Message Protocol (ICMP) "fragmentation needed" (Type 3 Code 4) does not reach the sender, small
   packets (the handshake, logins, short replies) succeed while **full-size data segments vanish**
   (RFC 2923). `ss -ti` shows `unacked` segments stuck with rising `backoff`, and captures on the
   two sides of the suspect hop show full-size segments entering and never emerging.
4. **The path between the hosts:** routers, firewalls and proxies are part of every connection, and
   any of them can inspect, delay or rewrite packets. When the two ends disagree about what was sent
   or received, a capture at each end shows which one is right.

### Reading `ss -ti` and `nstat` during a transfer

Always run `ss -ti` on the **sender** *while the transfer is active* (once a transfer finishes, the
socket closes and its metrics vanish):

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
view. `busy`, `rwnd_limited` and `sndbuf_limited` are running totals of time: the kernel starts a
clock whenever the connection is sending, or is held back by the receive window or the send buffer
(there is no separate congestion-window timer; that time counts as plain busy), so the percentage tells you where the busy time went, not what
happened in the last second.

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

## Before you start

This lab builds on the whole module, especially `tcp-flow-control`, `tcp-reliability` and
`tcp-segments-latency`.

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

(`...` marks fields left out.) `wscale:7,7`: both ends scale their windows. `snd_wnd:804352`: here
the receiver offers about 800 KB (it grows during the transfer), far more than the 125 KB BDP the
path needs (20 Mbit/s × 50 ms). A
`delivery_rate` of 19 Mbit/s, no `retrans` field and no `rwnd_limited` field. `minrtt` is the path's
50 ms; `rtt` is higher because CUBIC keeps a queue at `r2`, which is normal for a loss-based sender.

## Part 1 — Ticket 1: slow downloads in finance

```mermaid
flowchart TD
  P["client1<br/>192.168.11.10"] --> A["r1 eth1"] --> W["r1 eth5 to r2<br/>WAN"] --> B["r2"] --> S["server<br/>192.168.20.10"]
```

```bash on:client1
curl -s -o /dev/null -w '%{speed_download} bytes/s\n' http://192.168.20.10/data.bin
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

**Predict:** the PC's settings are the defaults, the same as `client3`'s. If the PC isn't the
cause, what's left?

**Task 4.** Make `client4` download `data.bin` at over 12 Mbit/s.

## Verify

```console
labctl check tcp-troubleshooting
```

## Security lens

- Every one of these faults was silent: no log, no alarm, only users saying "slow". TCP hides
  problems by working around them, and only the counters show the cost.
- Notice it: baseline `ss -ti` and `nstat` from a healthy host, so you can compare; watch
  retransmissions and drop counters on router ports, not only link state.
- Stop it: keep router and host settings under configuration management, and remove test filters
  and test settings when the test ends.

## Further consideration

1. Which of the four tickets would a ping, at the default size, have found? What does that say about
   "ping works" as proof that the network is fine?
2. Two tickets showed the same kind of ceiling: flat, with no retransmissions and a high
   `rwnd_limited`. Which line of `ss -ti` told them apart?

## Reference

- [RFC 7323 §2](https://www.rfc-editor.org/rfc/rfc7323#section-2): window scaling, and why both SYNs must carry the option
- [RFC 5681 §3](https://www.rfc-editor.org/rfc/rfc5681#section-3): loss and the congestion window
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923): TCP problems with path MTU discovery
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-i` and its fields
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem`, `tcp_window_scaling`
- [Linux `tcp.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp.c?h=v6.8): `tcp_get_info_chrono_stats()`, the busy, receive-window-limited and send-buffer-limited timers
- [iproute2 `ss.c`](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/misc/ss.c): prints `busy`, `rwnd_limited` and `sndbuf_limited`
- [RFC 6298 §2](https://www.rfc-editor.org/rfc/rfc6298#section-2): RTO = SRTT + max(G, 4 × RTTVAR), doubled on each timeout (§5.5)
- [Linux `tcp_input.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_input.c?h=v6.8): `tcp_rtt_estimator()` keeps the variation term at least `tcp_rto_min` (200 ms); `tcp_ack_update_rtt()` resets `backoff`
- [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-a` absolute counters, `-z` zeros, and deltas since the last call
- [Linux SNMP counter documentation](https://docs.kernel.org/networking/snmp_counter.html): `TcpRetransSegs`, `TCPTimeouts`, `TCPLostRetransmit`
