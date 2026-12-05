# The bandwidth-delay product and buffer autotuning

## Scenario

Window scaling is on, yet the backup only reaches about 6.5 Mbit/s on a 20 Mbit/s link. `server`'s
receive window can't grow big enough. In this lab you work out how big it needs to be, and let it
grow that far.

## Concepts for this lab

In `tcp-flow-control-window-scaling` you lifted the 16-bit header cap, yet throughput stalled at
6.5 Mbit/s because `server`'s receive buffer itself was capped at 128 kilobytes (KB) (see
`tcp-primer` for the overview). Sizing a Transmission Control Protocol (TCP) receive buffer starts
with one calculation.

### Bandwidth-Delay Product (BDP)

To keep a link 100% busy, the sender must keep enough bytes in flight to cover one complete
round-trip time (RTT) before the first acknowledgement (ACK) returns. That volume is the
**Bandwidth-Delay Product (BDP)** (Request for Comments (RFC) 7323 §1.1):

**BDP = bandwidth × RTT**

For our 20 Mbit/s, 100 ms path: `20,000,000 bits/s × 0.1 s = 2,000,000 bits = 250,000 bytes`
(**250 KB**). Any receive window smaller than 250 KB forces the sender to pause and wait for ACKs
every round trip, leaving the link idle.

### Why the socket buffer must be larger than the BDP

Linux reserves a fraction of every socket's receive buffer for kernel bookkeeping (`sk_buff` packet
structures, controlled by `net.ipv4.tcp_adv_win_scale`, default 1, meaning half the buffer is
advertised as `rwnd` and half is reserved for overhead). A 128 KB socket buffer therefore advertises
only ~64–78 KB of actual receive window — which is why `snd_wnd` topped out at 77,672 bytes in the
last lab! As a rule of thumb, size the maximum receive buffer to at least **2× BDP** (here ≥ 500 KB,
or 1 megabyte (MB) for headroom).

### Receive buffer autotuning (`net.ipv4.tcp_rmem`)

Allocating 1–6 MB up front for every idle connection would waste gigabytes of memory on a busy server.
Instead, Linux uses **dynamic receive buffer autotuning** (`net.ipv4.tcp_moderate_rcvbuf = 1`, on by
default): each connection starts at a modest size, measures how many bytes arrive each RTT, and
dynamically grows its receive buffer up to the maximum configured in `net.ipv4.tcp_rmem` (three
values in bytes: `min`, `default`, `max`; modern Linux defaults to `4096 131072 6291456`). Because
Linux picks the `wscale` shift count from `max` at handshake time, raising `tcp_rmem`'s third value
automatically raises both the advertised `wscale` shift and the maximum `rwnd`.

```mermaid
flowchart TD
  R["tcp_rmem [min, default, max]<br/>sets socket buffer ceiling"] --> O["tcp_adv_win_scale = 1<br/>reserves ~half for kernel sk_buff"]
  O --> W["Advertised receive window (rwnd)<br/>autotunes upward each RTT"]
  W --> C{"rwnd >= BDP<br/>(250 KB on this link)?"}
  C -- yes --> F["Pipe stays full<br/>(line rate)"]
  C -- no --> L["Sender pauses for ACKs<br/>(rwnd_limited)"]
```

## Before you start

- `tcp-flow-control-window-scaling`: throughput ≤ window ÷ round-trip time.

## How much must be in flight

Think of a pipe: the BDP (250 KB here) is how much water it holds. A sender that stops pouring
before the pipe is full leaves the far end waiting. Check `server`'s current `tcp_rmem` ceiling:

```bash on:server
sysctl net.ipv4.tcp_rmem
```

```text
net.ipv4.tcp_rmem = 4096	65536	131072
```

The three numbers are the minimum (4 KB), initial default (64 KB), and **maximum** (128 KB). A
modern Linux default maximum is 6 MB (`6291456`); `server`'s old image caps it at 128 KB, less than
half the BDP.

```mermaid
flowchart TD
  A["connection starts<br/>64 KB buffer"] --> B{"data filled the<br/>window last RTT?"}
  B -->|yes| C["grow the buffer"]
  C --> D{"at tcp_rmem max?"}
  D -->|no| B
  D -->|yes| E["window stops growing:<br/>rwnd_limited"]
```

```show
title: A window smaller than the pipe
text: Simulated. The sender may have one window of data unacknowledged; then it waits.
simulate:
  - caption: client sends a full window, as fast as the link allows.
    send:
      - {path: [client, r1, r2, server], label: "one window of data", color: "#e8590c"}
    ports: {client:eth1: {text: "window used up", tone: warn}}
  - caption: The window is used up before the first ACK can come back, so client waits, and the link sits idle.
    ports: {r1:eth2: {text: idle, tone: muted}}
  - caption: The ACKs arrive a round trip after the first byte left, and client may send the next window.
    send:
      - {path: [server, r2, r1, client], label: "ACKs", color: "#c2255c"}
    ports: {client:eth1: {text: "may send again", tone: ok}, r1:eth2: null}
  - caption: With a window as big as the bandwidth-delay product, the next ACK arrives just as the last byte leaves, and the link never idles.
    send:
      - {path: [client, r1, r2, server], label: "data, no gap", color: "#2b8a3e"}
```

**Predict:** you'll raise the maximum to 1 MB, four times the BDP. What will the backup reach now, and
what will `rwnd_limited` say?

**Task 1.** Let `server`'s receive buffers grow to 1 MB, then run the backup:

```bash on:server
sysctl -w net.ipv4.tcp_rmem="4096 131072 1048576"
```

```bash on:client
iperf3 -c 192.168.2.10 -t 8 -b 18M | tail -4
iperf3 -c 192.168.2.10 -t 5 -b 18M >/dev/null & sleep 4
ss -tni dst 192.168.2.10:5201; wait
```

```vendors
ios-xe:
  cmd: |
    ! a bigger receive window for the router's own long-distance sessions
    ip tcp window-size 1048576
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

While it runs, the **server's receive sockets (ss -tmi)** test in **Tests** shows the buffer
(`skmem:(r…,rb…)`) on `server`'s side growing dynamically.

### What happened

```text
[  5]   0.00-8.00   sec  17.2 MBytes  18.1 Mbits/sec    0             sender
cubic wscale:5,7 ... cwnd:453 ... rwnd_limited:425ms(11.9%) ... snd_wnd:625952
```

Reading every number in that output:

- `18.1 Mbits/sec`, `0` retransmissions: the backup now runs at the full 18 Mbit/s offered rate.
- `wscale:5,7`: because `tcp_rmem` max rose from 128 KB to 1 MB, `server` automatically chose a
  larger shift (`2⁵ = 32` instead of `2² = 4`) in the handshake.
- `snd_wnd:625952`: autotuning grew `server`'s advertised receive window to 626 KB — more than double
  the 250 KB BDP.
- `rwnd_limited:425ms(11.9%)`: dropped from 84% to 12%, occurring only during the first second while
  autotuning was still ramping the receive buffer up from its 128 KB starting size.

Put all three flow-control labs together: the 16-bit header had a 64 KB ceiling (window scaling
lifted it), the socket buffer had a 128 KB ceiling (`tcp_rmem` lifted it), and the BDP tells you how
big both must be. Whenever a long-distance link is slow with zero packet loss, compute the BDP first.

## Verify

```console
labctl check tcp-flow-control-bdp
```

## Security lens

- Big buffers are memory. An attacker who opens thousands of connections and makes each one fill its
  buffer (by sending and never letting the application catch up) can exhaust a server's memory.
- Notice it: `cat /proc/net/sockstat` shows TCP memory in pages (`mem`), and `nstat -az
  TcpExtTCPMemoryPressures` counts the times Linux had to squeeze buffers.
- Stop it: `net.ipv4.tcp_mem` caps the total for all sockets; autotuning keeps idle connections
  small, which is why it's better than one large fixed buffer.

## Further consideration

1. A data centre link is 100 Gbit/s with a 100 µs round trip. What's its BDP, and would the default
   6 MB maximum be enough?
2. A program sets its own buffer with `setsockopt(SO_RCVBUF)`. Linux then turns autotuning off for
   that socket. When would that help, and when would it hurt?

## Reference

- [RFC 7323 §1.1](https://www.rfc-editor.org/rfc/rfc7323#section-1.1): long, fat networks and the bandwidth-delay product
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem`, `tcp_moderate_rcvbuf`, `tcp_mem`
- [tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html): receive buffer autotuning and `SO_RCVBUF`
