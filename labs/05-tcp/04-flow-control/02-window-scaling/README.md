# Window scaling: past 64 KB

## Scenario

The link between the office and the data centre is 20 Mbit/s, but the nightly backup to `server`
crawls along at about 5 Mbit/s. Nothing is lost and nothing is busy. In this lab you find the
ceiling, and the 1990s fix for it that `server`'s old image has switched off.

## Concepts for this lab

In `tcp-flow-control-receive-window` you saw how the receiver's advertised window (`rwnd`) caps how
many unacknowledged bytes the sender may have in flight (see `tcp-primer` for the overview). On a
high-latency path, the 16-bit size of that header field becomes a hard speed limit of its own.

### The 64 KB ceiling: throughput ≤ window ÷ RTT

Because the sender can put at most one `rwnd` of data on the wire before waiting one **round-trip
time (RTT)** for acknowledgements (ACKs) to return, its maximum possible rate is:

**max throughput = rwnd ÷ RTT**

In the base Transmission Control Protocol (TCP) header, the Window field is 16 bits wide, so its
maximum value is `2¹⁶ − 1 = 65,535 bytes` (just under 64 kilobytes (KB)). On a 1 ms Local Area
Network (LAN), `65,535 / 0.001 s ≈ 524 Mbit/s`. On our 100 ms Wide Area Network (WAN), the exact
same 65,535-byte ceiling drops to `65,535 / 0.1 s ≈ 655 KB/s ≈ 5.2 Mbit/s` — even on a 10 Gbit/s
fibre link.

### Window scaling (RFC 7323 §2)

Request for Comments (RFC) 7323 §2 lifts the 64 KB limit without changing the 20-byte base TCP
header by adding a 3-byte **Window Scale** option (Kind 3) to the handshake:

- Each side announces a **shift count** `n` from **0 to 14** (`wscale n`) in its synchronise (`SYN`)
  or `SYN-ACK` segment, meaning "multiply every 16-bit window value I advertise by `2ⁿ`."
- At the maximum shift `n = 14` (`2¹⁴ = 16,384`), the 16-bit field represents up to
  `65,535 × 16,384 ≈ 1.07 gigabytes (GB)`.
- Each direction can pick its own shift count based on its own maximum receive buffer (`tcp_rmem`).
- **Both sides must send the option** (RFC 7323 §2.3): if the client offers `wscale 7` but the
  server omits it in `SYN-ACK`, scaling is disabled in **both** directions (multiplier = 1).
- The `SYN` and `SYN-ACK` window fields themselves are **never** scaled; scaling starts on the third
  packet (`ACK`) and every segment after it.

In Linux's `ss -ti`, `wscale:a,b` prints the **peer's** shift `a` first (`snd_wscale`, used to scale
`snd_wnd`) and the **local host's** shift `b` second (`rcv_wscale`).

```figure
type: header
title: TCP Window Scale option (RFC 7323 §2.2)
fields:
  - {name: Kind, bits: 8, value: 3, about: "Window Scale option kind (3)"}
  - {name: Length, bits: 8, value: 3, about: "Option length in bytes (always 3)"}
  - {name: Shift Count, bits: 8, highlight: true, about: "Shift n (0–14): actual rwnd = wire window × 2^n"}
```

## Before you start

- `tcp-flow-control-receive-window`: the receive window.

## A ceiling made of round trips

Think of a removal van that can only leave once you've phoned to say the last load arrived. A longer
road means fewer loads a day, however wide the road is.

**Predict:** run the backup with `iperf3`, offering 18 Mbit/s. What rate do you expect, and what
should `ss` say limits it?

```bash on:client
iperf3 -c 192.168.2.10 -t 6 -b 18M
```

```text
[  5]   0.00-6.00   sec  3.88 MBytes  5.42 Mbits/sec    0             sender
```

Zero retransmissions (`0`), and a flat ceiling right at ~5.2–5.4 Mbit/s — matching `65,535 / 0.1 s`.

## Window scaling

```mermaid
sequenceDiagram
  participant C as client
  participant S as server
  C->>S: SYN wscale 7
  S->>C: SYN-ACK wscale n
  Note over C,S: both offered: windows are multiplied
  C->>S: data
  S->>C: ACK win 2430 × 2ⁿ
```

`server` has `net.ipv4.tcp_window_scaling=0`, so it leaves `wscale` out of its `SYN-ACK`. Capture a
handshake to confirm:

```bash on:client
timeout 4 tcpdump -n -i eth1 -c 2 'tcp port 5201' & sleep 0.5
iperf3 -c 192.168.2.10 -t 2 -b 1M >/dev/null; sleep 1
```

```text
192.168.1.10.38142 > 192.168.2.10.5201: Flags [S], ... options [mss 1460,sackOK,TS val ... ,nop,wscale 7]
192.168.2.10.5201 > 192.168.1.10.38142: Flags [S.], ... win 31856, options [mss 1460,sackOK,TS val ...]
```

Notice `client`'s `SYN` carries `wscale 7`, while `server`'s `SYN-ACK` stops after `TS val ...` with
no `wscale`. That single missing option disables scaling for the whole connection.

```show
title: Agreeing a scale in the handshake
text: "Simulated. Live: start a new backup while the card runs."
live:
  link: r1:eth2
  filter: tcp port 5201
  match: SYN
tables:
  "window scaling":
    columns: [side, offers, uses]
    rows:
      - [client, "-", "-"]
      - [server, "-", "-"]
simulate:
  - caption: client's SYN offers a shift count, wscale 7, meaning "multiply my window field by 128".
    send:
      - {path: [client, r1, r2, server], label: "SYN wscale 7", color: "#1c7ed6"}
    tables: {"window scaling": {set: [[client, wscale 7, "-"]]}}
  - caption: server answers with a shift count of its own. Only if both SYNs carry the option is scaling on, for both directions.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK wscale 7", color: "#c2255c"}
    tables: {"window scaling": {set: [[client, wscale 7, "x128"], [server, wscale 7, "x128"]]}}
  - caption: From now on the 16-bit window field is multiplied. A field of 1024 offers 131,072 bytes, not 1,024.
    send:
      - {path: [server, r2, r1, client], label: "ACK win 1024 (x128)", color: "#c2255c"}
```

**Task 1.** Turn window scaling on for `server`, then run the backup again and look at the data
connection while it runs:

```bash on:server
sysctl -w net.ipv4.tcp_window_scaling=1
```

```vendors
ios-xe:
  cmd: |
    # a window above 65535 turns window scaling on for the router's own TCP
    ip tcp window-size 131072
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iap-tcp_for_xe.html
```

```bash on:client
iperf3 -c 192.168.2.10 -t 6 -b 18M | tail -4
iperf3 -c 192.168.2.10 -t 5 -b 18M >/dev/null & sleep 4
ss -tni dst 192.168.2.10:5201; wait
```

### What happened

```text
[  5]   0.00-6.00   sec  4.62 MBytes  6.46 Mbits/sec    0             sender
cubic wscale:2,7 ... cwnd:110 ... rwnd_limited:2173ms(83.9%) ... snd_wnd:77672
```

Reading every metric from `ss -tni` on `client`:

- `wscale:2,7`: scaling is now active — `server` (first number) scales by `2² = 4`, and `client`
  (second number) scales by `2⁷ = 128`.
- `snd_wnd:77672`: `server`'s advertised receive window climbed past the 65,535-byte ceiling to
  77,672 bytes, raising throughput from 5.4 Mbit/s to ~6.5 Mbit/s (`77,672 / 0.1 s ≈ 6.2 Mbit/s`).
- `cwnd:110`: `client`'s congestion window (~159 KB) is already twice as large as `snd_wnd`, proving
  the network is not the bottleneck.
- `rwnd_limited:2173ms(83.9%)`: for 84% of the transfer, `client` was still waiting on `server`'s
  receive window.

Why did `server` pick a shift of only `2`? Because Linux chooses `wscale` from the socket's maximum
receive buffer (`tcp_rmem`), and `server`'s old image caps that buffer at 128 KB. Window scaling
removed the 16-bit header ceiling; the next lab removes the buffer ceiling.

## Verify

```console
labctl check tcp-flow-control-window-scaling
```

## Security lens

- A middlebox that strips `wscale` from SYNs quietly caps every long-distance connection through it
  at 64 KB per round trip. Nobody gets an error.
- Notice it: `ss -ti` without `wscale:`, or a SYN that has it on one side of the firewall and not on
  the other (capture both sides).
- Stop it: fix or replace the box; it's a defect, never a security feature.

## Further consideration

1. A user in Sydney downloads from a server in London, 280 ms away, over a 1 Gbit/s path. Without
   window scaling, what's the best rate they can get? With a multiplier of 2⁷?
2. Why is the multiplier agreed once in the handshake, and never changed during the connection?

## Reference

- [RFC 7323 §2](https://www.rfc-editor.org/rfc/rfc7323#section-2): the window scale option; §2.3 both sides must send it
- [RFC 9293 §3.8.6](https://www.rfc-editor.org/rfc/rfc9293#section-3.8.6): managing the window
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_window_scaling`
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `wscale`, `snd_wnd` and `rwnd_limited` in `-i`
