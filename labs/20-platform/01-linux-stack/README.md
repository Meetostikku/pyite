# Inside the host: from socket to NIC

## Before you start

Finish `tcp-flow-control` (receive window and buffer autotuning), `tcp-queues-ecn` (bufferbloat and Active Queue Management), and `tcp-segments-latency-offloads` (segmentation and receive offloads). This lab opens the Linux host itself and shows the kernel structures underneath those mechanisms.

## Scenario

Most network engineers treat an end host as a black box: an application writes bytes, and frames appear on the wire. When a transfer stalls with a clean network in between — or when packets vanish before leaving the server — the problem lives inside the Operating System (OS) network stack.

In this lab, `client` sends Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) traffic through router `r1` (which adds 15 ms of one-way delay) to `server`. Both end hosts run Linux inside containers sharing the Lima Virtual Machine (VM) kernel (`Linux 6.8`). You will trace a packet from `send()` to the Network Interface Card (NIC) and back up through interrupts, polling, and drop counters.

| Node | Role | Interfaces |
|---|---|---|
| `client` | Linux sender | `eth1` `192.168.1.10/24`, default gateway `192.168.1.1` |
| `r1` | Router (FRR, 15 ms delay on `eth2`) | `eth1` `192.168.1.1/24` → `client`, `eth2` `192.168.2.1/24` → `server` |
| `server` | Linux receiver (`iperf3`, `slowreader`, `udp-tiny-sink`) | `eth1` `192.168.2.10/24`, default gateway `192.168.2.1` |

## Concepts for this lab

### From `send()` to the wire and back

When an application calls `send()`, bytes do not jump straight onto Ethernet. The Linux kernel copies them into a **socket send buffer**, wraps them inside one or more **`sk_buff`** structures, runs TCP and Internet Protocol (IP) processing, resolves the next-hop Media Access Control (MAC) address via Address Resolution Protocol (ARP), queues the packet in a **queuing discipline (qdisc)**, and hands it to the NIC driver's Transmit (TX) ring.

On the receiving side, the path runs in reverse. A physical NIC copies arriving frames into memory via Direct Memory Access (DMA), raises a hardware Interrupt Request (IRQ), and wakes the kernel's New API (NAPI) polling loop inside the `NET_RX` software interrupt (softirq). Generic Receive Offload (GRO) merges adjacent segments before IP and TCP place the payload into the socket's receive queue for `recv()` to drain.

```mermaid
flowchart TD
  AppTX["Application send()"] --> SockTX["Socket send buffer (sk_wmem_queued)"]
  SockTX --> TCPTX["TCP + TSQ (tcp_limit_output_bytes)"]
  TCPTX --> IPTX["IP routing + neighbour (ARP)"]
  IPTX --> Qdisc["qdisc (tbf, fq_codel, noqueue)"]
  Qdisc --> BQL["BQL + driver TX ring"]
  BQL --> Wire["Wire / r1 (15 ms delay)"]
  Wire --> NICRX["NIC DMA RX ring + Hard IRQ"]
  NICRX --> NAPI["NET_RX softirq (NAPI poll)"]
  NAPI --> GRORX["GRO + IP + TCP"]
  GRORX --> SockRX["Socket receive queue (sk_rmem_alloc)"]
  SockRX --> AppRX["Application recv()"]
```

### Socket memory (`ss -tmi` `skmem`)

Every socket owns kernel memory tracked in bytes and displayed by `ss -tmi` as `skmem:(r,rb,t,tb,f,w,o,bl,d)`. Each letter names one exact kernel counter:

- **`r` (`sk_rmem_alloc`)**: bytes currently allocated to packets waiting in the receive queue (measured in `truesize`, not payload bytes). Example: `r65024` means ~65 kilobytes (KB) of kernel memory are holding unread data.
- **`rb` (`sk_rcvbuf`)**: the receive buffer ceiling in bytes. When `r` reaches `rb`, TCP advertises a zero receive window (`win 0`) and UDP drops new datagrams.
- **`t` (`sk_wmem_alloc`)**: bytes of outgoing packets currently held by the qdisc and NIC driver waiting for transmit completion.
- **`tb` (`sk_sndbuf`)**: the send buffer ceiling in bytes.
- **`f` (`sk_forward_alloc`)**: pre-reserved kernel memory cached on this socket to avoid hitting the global page allocator on every packet.
- **`w` (`sk_wmem_queued`)**: bytes queued in TCP's send and retransmit queues (unsent data plus sent-but-unacknowledged data).
- **`o` (`sk_omem_alloc`)**: auxiliary option memory (such as socket filters or control messages).
- **`bl` (`sk_backlog.len`)**: bytes waiting in the socket's backlog queue because packets arrived while the user process held the socket lock.
- **`d` (`sk_drops`)**: packets dropped directly at the socket layer (for example, when `r` exceeds `rb`).

Linux sizes `rb` and `tb` dynamically using `net.ipv4.tcp_rmem` and `net.ipv4.tcp_wmem`, each a triple of `min default max` bytes. As `tcp-flow-control` showed, autotuning grows `rb` up to the third number (`max`) so a fast connection can fill the path's Bandwidth-Delay Product (BDP).

<details class="deeper"><summary>Going deeper: from free buffer space to an advertised window</summary>

TCP does not advertise `rb - r` directly, because `rb` is measured in memory and the window is measured in payload bytes. The kernel has to guess how much payload fits in the free memory.

**Linux 6.8.** Since Linux 6.6 the guess is learned per socket: the free receive space is multiplied by a **scaling ratio** that TCP measures from arriving packets (`skb->len` divided by `skb->truesize`). A flow of full 1,448-byte segments that each pin 2,304 bytes (a NIC with 2 KB receive buffers) gets a ratio of about 0.63, so a 64 KB `rb` is advertised as roughly 40 KB of window. Older kernels used a fixed `net.ipv4.tcp_adv_win_scale` (default 1, meaning half the space) instead.

**Why drops still happen.** The ratio is an estimate. If segments arrive smaller, or in more fragmented buffers, than the estimate assumed, the data the peer is allowed to send costs more memory than `rb` has left. The kernel first tries to **collapse** the queue (copy data into tightly packed buffers, counted as `TcpExtTCPRcvCollapsed`), then **prunes** out-of-order data (`TcpExtPruneCalled`, `TcpExtOfoPruned`), and only then drops (`TcpExtTCPRcvQDrop`, and `d` in `skmem`).

**Global limits.** On top of each socket's `rb` and `tb`, `net.ipv4.tcp_mem` (three numbers, in 4 KB pages, not bytes) caps all TCP memory on the host. Past the middle number TCP enters **memory pressure** and stops growing buffers; past the third it refuses new allocations. `cat /proc/net/sockstat` shows the current total as `TCP: ... mem <pages>`.

</details>

### The `sk_buff` and `truesize`

Inside the kernel, every packet is represented by a `struct sk_buff` (commonly called an **skb**). Rather than copying the payload every time a layer adds a header, Linux allocates a linear data buffer with spare **headroom** at the front and **tailroom** at the back, tracked by four pointers:

- **`head`**: start of the allocated linear buffer.
- **`data`**: start of the current layer's header or payload. Pushing a TCP, IP, or Ethernet header simply moves `data` backwards (`skb_push()`) into the headroom.
- **`tail`**: end of the current payload.
- **`end`**: end of the linear buffer, immediately followed by `struct skb_shared_info` (which holds pointers to nonlinear memory page fragments, `frags[]`, used for large payloads and scatter-gather DMA).

When TCP transmits a segment, it must keep a copy in case it needs to retransmit after a loss. Instead of duplicating the payload bytes, TCP calls `skb_clone()`: the clone gets its own tiny `struct sk_buff` header while sharing the underlying data buffer and page fragments via a reference count.

Memory accounting uses **`skb->truesize`**, not payload length (`skb->len`). `truesize` equals the allocated buffer size plus `sizeof(struct sk_buff)` and `sizeof(struct skb_shared_info)`. Accounting by `truesize` stops a flood of tiny 1-byte packets from consuming gigabytes of kernel Random Access Memory (RAM) while pretending to use only a few kilobytes of payload.

### Virtual Ethernet (`veth`) versus a physical NIC

Every containerlab link in PYITE is a **virtual Ethernet (`veth`)** pair: two software interfaces wired back to back across network namespaces. A `veth` interface exercises the real Linux socket, `sk_buff`, TCP, IP, neighbour, `tc` qdisc, and GRO/Generic Segmentation Offload (GSO) code — but it has **no DMA ring, no hardware IRQ, and no active Byte Queue Limits (BQL)**. Where hardware differs, this lab shows both what the container's `veth` reports and what the Lima VM's `virtio` NIC reports.

---

## Part 1 — The socket and its buffers

**Why it exists.** Applications write and read data in bursts that rarely match the pacing of the network. Socket buffers decouple the process from the wire: `send()` succeeds immediately as long as room remains in `sk_wmem_queued`, and arriving segments wait safely in `sk_rmem_alloc` until `recv()` drains them.

**How it works.** On a TCP receiver, Linux allocates `sk_buff`s into the receive queue as segments arrive and subtracts their `truesize` from the remaining buffer room (`rb - r`). When the application stops calling `recv()`, `r` climbs to `rb`, and TCP shrinks its advertised receive window to zero (`win 0`, Request for Comments (RFC) 9293 §3.8.6). On the sender, bytes pile up in `w` (`sk_wmem_queued`) until `w` hits `tb`, at which point `send()` blocks.

`server` currently starts with a cramped `net.ipv4.tcp_rmem` ceiling (`4096 65536 131072` — 128 KB maximum). That ceiling caps `rb` even when a healthy application is reading fast.

```show
title: Slow reader fills server's socket receive buffer
text: Simulated. Run Task 1 to observe the same skmem counters live with ss -tmi.
start:
  ports:
    server:eth1: {text: "r=0 / rb=131K", tone: ok}
    client:eth1: {text: "w=0", tone: ok}
simulate:
  - caption: client calls send() and pushes segments across r1 into server's receive queue.
    send:
      - {path: [client, r1, server], label: "TCP data", color: "#e8590c"}
    ports:
      server:eth1: {text: "r rising", tone: info}
  - caption: slowreader never calls recv(). server's sk_rmem_alloc (r) hits rb and server sends ACK win 0.
    send:
      - {path: [server, r1, client], label: "ACK win 0", color: "#c92a2a"}
    ports:
      server:eth1: {text: "r >= rb · win 0", tone: bad}
      client:eth1: {text: "w queued", tone: warn}
  - caption: client stops transmitting; remaining bytes wait in client's send buffer (w) until server drains r.
    send:
      - {path: [client, r1, server], label: "window probe", color: "#1c7ed6"}
      - {path: [server, r1, client], label: "win 0", color: "#c92a2a", at: 1}
```

**Predict:** You start `slowreader` on `server` TCP port 7000 (it accepts a connection and never calls `recv()`) and send it 2 megabytes (MB) from `client`. Which `skmem` field will climb toward its ceiling on `server`, which field will hold unsent bytes on `client`, and why will `r` on `server` be larger than `Recv-Q`?

**Task 1.** Start `slowreader` on `server` port 7000, send 2 MB from `client`, and inspect `ss -tmi` on both hosts. Then raise `server`'s `net.ipv4.tcp_rmem` ceiling to 4 MB (`4096 131072 4194304`) so autotuning can grow `rb` for normal transfers.

Start `slowreader` on `server`:

```bash on:server
setsid nohup /usr/local/bin/slowreader 7000 >/dev/null 2>&1 </dev/null &
sysctl net.ipv4.tcp_rmem
```

Push 2 MB from `client` and read `client`'s `ss -tmi` entry:

```bash on:client
(head -c 2000000 /dev/zero | setsid nohup socat -u - TCP:192.168.2.10:7000 >/dev/null 2>&1 &)
sleep 3
ss -tnmi dst 192.168.2.10:7000
```

Read `server`'s `ss -tmi` entry for source port 7000, then raise `tcp_rmem` on `server`:

```bash on:server
ss -tnmi sport = :7000
sysctl -w net.ipv4.tcp_rmem="4096 131072 4194304"
```

### What happened

On `server`, `ss -tnmi sport = :7000` shows the full receive buffer:

```text
State Recv-Q Send-Q Local Address:Port Peer Address:Port
ESTAB 59968  0       192.168.2.10:7000 192.168.1.10:57776
	 skmem:(r62848,rb65536,t0,tb87040,f2688,w0,o0,bl0,d7) ...
```

On `client`, `ss -tnmi dst 192.168.2.10:7000` shows bytes stuck in the send buffer (`Send-Q`, `w`, and `notsent`):

```text
State Recv-Q Send-Q Local Address:Port  Peer Address:Port
ESTAB 0      230091  192.168.1.10:57776 192.168.2.10:7000
	 skmem:(r0,rb131072,t0,tb365568,f1269,w244491,o0,bl0,d0) ... rwnd_limited:2963ms(98.9%) ... notsent:230091
```

Because `slowreader` never called `recv()`, `server`'s `sk_rmem_alloc` (`r62848`) filled up against `rb65536` (the 64 KB default from `tcp_rmem`), `server` dropped a few in-flight segments that arrived just as the buffer topped out (`d7` in the run above, `d4` in another: the count varies from run to run), and then advertised `win 0`. On `client`, `w` (`sk_wmem_queued`, `244491` bytes) held the unsent data (`notsent:230091`) while `t` (`sk_wmem_alloc`) stayed at `0` because nothing was sitting in the qdisc or NIC driver. Notice that `r` (`62848`) is larger than `Recv-Q` (`59968`): `Recv-Q` counts payload bytes, whereas `r` counts `sk_buff` `truesize` — which Part 2 explains next. Raising `tcp_rmem` to `4096 131072 4194304` gives future connections room to autotune `rb` up to 4 MB.

> **Think about it:** Why did `server` drop a few segments (`d7` above) right as `r` reached `rb65536` even though TCP has flow control — and why did `d` then stop climbing once `client` received `win 0`?

---

```quiz
question: "slowreader never calls recv(). Which skmem field on server climbs toward its ceiling?"
choices:
  - text: "r (sk_rmem_alloc), toward rb"
    correct: true
    why: "Received data waits in the socket receive queue until the application reads it."
  - text: "w (sk_wmem_queued), toward tb"
    why: "w is the sending side's queue; on server it stays 0, and it is client's w that grows."
  - text: "t (sk_wmem_alloc)"
    why: "t counts bytes in the local qdisc and driver; it stays 0 on both hosts here."
```

```quiz
question: "Why is r (62848) larger than Recv-Q (59968) on server?"
choices:
  - text: "r counts each sk_buff's truesize, including its overhead; Recv-Q counts payload bytes only"
    correct: true
    why: "Every buffered segment costs more memory than the data it carries."
  - text: "r includes bytes still in flight on the wire"
    why: "Nothing in flight is counted; r is memory already allocated on server."
  - text: "Recv-Q is sampled earlier than r"
    why: "They come from the same ss call; the difference is what each one counts."
```

## Part 2 — The `sk_buff` and truesize

**Why it exists.** A packet crosses four protocol layers on its way out (TCP, IP, Ethernet, and sometimes tunnel headers). If the kernel reallocated and copied the payload at every layer, a Central Processing Unit (CPU) would spend most of its cycles copying memory instead of moving traffic.

**How it works.** Linux allocates one `struct sk_buff` whose linear buffer reserves empty **headroom** ahead of `data`. As the packet descends from TCP to IP to Ethernet, each layer calls `skb_push()` to slide `data` backward and write its header in place with zero payload copies. Large payloads ride in nonlinear 4 KB memory pages attached to `skb_shared_info.frags[]`.

```figure
type: stack
title: Inside an sk_buff linear buffer as headers are pushed down the transmit stack
layers:
  - {name: headroom, bytes: 32, note: "reserved space before data"}
  - {name: Ethernet, bytes: 14, note: "L2 header (neighbour)"}
  - {name: IPv4, bytes: 20, note: "L3 header (ip_output)"}
  - {name: TCP, bytes: 32, note: "L4 header + timestamps"}
  - {name: payload, bytes: 1448, note: "data → tail (MSS bytes)"}
  - {name: tailroom, bytes: 64, note: "tail → end"}
  - {name: skb_shared_info, bytes: 320, note: "frags[], refcount, GSO meta"}
hops:
  - {at: "TCP builds skb", values: {headroom: "66 B free", TCP: "32 B pushed", payload: "1448 B"}, drop: [Ethernet, IPv4]}
  - {at: "IP pushes header", values: {headroom: "46 B free", IPv4: "20 B pushed", TCP: "32 B", payload: "1448 B"}, drop: [Ethernet]}
  - {at: "Neighbour pushes L2", values: {headroom: "32 B free", Ethernet: "14 B pushed", IPv4: "20 B", TCP: "32 B", payload: "1448 B"}}
```

Every `sk_buff` carries a **`truesize`** equal to the total kernel memory pinned by that buffer (linear buffer + `struct sk_buff` + `skb_shared_info` + any page fragments). With TCP Segmentation Offload (TSO) and Generic Segmentation Offload (GSO) turned off — as `client` starts — every 1,448-byte Maximum Segment Size (MSS) segment gets its own `sk_buff`.

How much memory each one pins depends on how it was built. A physical NIC driver that gives every received frame a 2 KB buffer produces a `truesize` of 2,048 + 256 (the `struct sk_buff` itself, rounded up to whole cache lines) = 2,304 bytes for 1,448 bytes of payload, about 60% overhead (`SKB_TRUESIZE()` in `include/linux/skbuff.h`). On this lab's `veth` links the receiving TCP merges an arriving segment into the previous `sk_buff` in the queue where it can (`tcp_try_coalesce()`), one reason Part 1's `r` was only about 5% above `Recv-Q`.

With GSO/TSO enabled, TCP packs multiple MSS chunks into one **super-skb** (up to 64 KB) sharing one `struct sk_buff` header, slashing per-packet CPU work and metadata overhead (see `tcp-segments-latency-offloads` for how captures see super-skbs).

```mermaid
flowchart LR
  subgraph NoGSO["GSO off: 4 separate sk_buffs"]
    S1["skb 1<br/>len 1448 B<br/>own sk_buff header"]
    S2["skb 2<br/>len 1448 B<br/>own sk_buff header"]
  end
  subgraph WithGSO["GSO on: 1 super-skb"]
    G1["1 sk_buff + page frags<br/>len 5792 B (4 x MSS)<br/>sliced late at driver/NIC"]
  end
```

<details class="deeper"><summary>Going deeper: skb_clone() for TCP retransmission</summary>

When TCP sends a segment, it must retain the data in its retransmission queue until an Acknowledgement (ACK) arrives. Calling `skb_clone()` allocates a fresh `struct sk_buff` header (~256 bytes) that points to the exact same linear buffer and `skb_shared_info` page fragments, bumping `dataref` by 1. The driver frees its clone on TX completion while TCP keeps the original until the peer's ACK arrives. If a retransmission is needed, TCP simply clones it again without touching the payload bytes.

</details>

**Predict:** On `client eth1`, GSO and TSO are currently `off`. When you turn `tx`, `tso`, and `gso` `on` and upload 15 Mbit/s to `server`, what packet lengths will `tcpdump` on `client eth1` show compared with `r1 eth2`?

**Task 2.** Verify that `client eth1` currently has TSO and GSO disabled, then enable checksum and segmentation offloads (`tx on tso on gso on`) and confirm super-skbs appear on `client eth1` during a short upload.

```bash on:client
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):'
ethtool -K eth1 tx on tso on gso on
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):'
```

Run a 3-second upload while counting packet lengths seen by `tcpdump` on `client eth1`:

```bash on:client
timeout 4 tcpdump -l -n -i eth1 'tcp dst port 5201 and greater 200' 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -5 &
sleep 0.5
iperf3 -c 192.168.2.10 -b 15M -t 3 >/dev/null
wait
```

### What happened

With `tso on` and `gso on`, `client`'s TCP layer builds multi-MSS super-skbs. Most lengths are whole multiples of the 1,448-byte MSS (`2896` is 2 × 1,448, `39096` is 27 × 1,448), but not all: `13784` below is 9 × 1,448 plus 752 bytes:

```text
    105 length 39096
     35 length 13784
     20 length 2896
     15 length 37648
      8 length 5792
```

```show
title: One super-skb leaves TCP, many frames leave the link
text: Simulated. client uploads to server with tso and gso on.
tables:
  "seen by tcpdump":
    columns: [where, length]
    rows: []
start:
  ports: {client:eth1: {text: "tso on · gso on", tone: info}}
simulate:
  - caption: TCP on client builds one super-skb holding 27 segments' worth of data and one set of headers. Routing and header building happen once for all of it.
    ports: {client:eth1: {text: "super-skb · 39096 B", tone: info}}
  - caption: tcpdump taps the packet before GSO slices it, so on client eth1 it sees the super-skb itself.
    tables: {"seen by tcpdump": {set: [[client eth1, "39096"]]}}
  - caption: The veth link hands the super-skb to r1 whole (tcpdump on r1 eth1 shows the same lengths). It's cut into 1,448-byte segments, each with its own headers, before r1 sends them out eth2.
    send:
      - {path: [client, r1, server], label: "1448", color: "#e8590c"}
      - {path: [client, r1, server], label: "1448", color: "#e8590c", at: 0.1}
      - {path: [client, r1, server], label: "1448", color: "#e8590c", at: 0.2}
    tables: {"seen by tcpdump": {set: [[r1 eth2, "1448"]]}}
```

Because `tcpdump` taps `AF_PACKET` *before* anything slices the super-skb into 1,500-byte Maximum Transmission Unit (MTU) frames, you see the super-skbs themselves. A `veth` link doesn't slice them either: it hands the super-skb to `r1` whole, so `tcpdump` on `r1 eth1` shows the same lengths, and only `r1 eth2`, after `r1` forwards it, shows 1,448-byte segments. The exact lengths change from run to run. Each super-skb amortizes `struct sk_buff` allocation, routing lookup, and header construction across several segments at once.

<details class="deeper"><summary>Going deeper: why most super-skb lengths are multiples of the MSS, and some aren't</summary>

TCP decides how big a super-skb may be in whole segments. When the application writes, `tcp_sendmsg` fills skbs up to a *size goal*, and when it transmits, `tcp_tso_autosize()` picks how many MSS-sized segments one skb should carry: enough for about a millisecond of data at the connection's pacing rate (the rate shifted right by `sk_pacing_shift`, 10 by default, so 1/1,024 of a second), at least `tcp_min_tso_segs` (2 by default), at most the device's GSO maximum (64 KB). So a full super-skb is `MSS × segments`: `27512` is 19 × 1,448.

The exception is the end of the data TCP has. `tcp_mss_split_point()` sends what is ready: when the skb is the last one in the write queue, or the receive window ends inside it, the super-skb stops there, and its last segment can be shorter than an MSS. This upload is limited to 15 Mbit/s by `iperf3 -b`, so the send queue often runs dry, and lengths such as `3648` (2 × 1,448 + 752) and `13784` (9 × 1,448 + 752) appear. The 752 most likely comes from the application: iperf3 writes 128 KB blocks by default, and 131,072 bytes is 90 segments of 1,448 plus 752. In three runs measured for this lab, about 4 % to 27 % of `client`'s super-skbs were not whole multiples. On the wire, r1 cuts each one into 1,448-byte segments plus one short one, which is why short segments such as `752` show up in `r1 eth2`'s capture.

GRO on the receive side behaves the same way from the other end: it merges full-size segments of a flow, and a segment shorter than the MSS ends the merge and is included in it (`tcp_gro_receive()` flushes when `len < mss`), so a coalesced skb is usually a multiple of 1,448 with, now and then, a short tail.

</details>

---

```quiz
question: "Why does tcpdump on client eth1 show 39096-byte packets when the MTU is 1,500?"
choices:
  - text: "tcpdump taps the super-skb before GSO slices it into MTU-sized frames"
    correct: true
    why: "The wire carries 1,500-byte frames; the capture point sits above the slicing."
  - text: "The veth link carries jumbo frames"
    why: "The MTU is still 1,500. The big packet is one super-skb, and r1 eth2 shows it cut into 1,448-byte segments."
  - text: "TCP ignores the MTU when TSO is on"
    why: "TCP sizes segments by MSS; GSO or TSO does the cutting later."
```

```quiz
question: "What does a super-skb save?"
choices:
  - text: "sk_buff allocation, routing lookup and header building, done once for several segments"
    correct: true
    why: "Per-packet work is amortised across the whole super-skb."
  - text: "Bandwidth on the wire, because fewer headers are sent"
    why: "Each segment still gets its own headers on the wire."
  - text: "Retransmissions, because super-skbs are never lost"
    why: "Loss still happens per segment on the wire."
```

## Part 3 — The transmit path: qdisc, BQL and TCP Small Queues

**Why it exists.** Once TCP hands an `sk_buff` to IP, the packet still has to wait its turn for the wire. If the network card's own hardware transmit ring holds thousands of packets, the queue moves out of sight of the kernel's Active Queue Management (AQM) — causing severe bufferbloat (see `tcp-queues-ecn`). Linux solves this with two byte-based brakes: **Byte Queue Limits (BQL)** at the driver boundary and **TCP Small Queues (TSQ)** at the socket boundary.

**How it works.** Every outgoing packet follows this exact pipeline:

```mermaid
flowchart TD
  A["TCP + TSQ check<br/>(tcp_limit_output_bytes)"] --> B["IP routing (ip_output)<br/>+ neighbour ARP cache"]
  B --> C["dev_queue_xmit()<br/>qdisc (tbf / fq_codel / noqueue)"]
  C --> D["BQL gate<br/>(inflight &lt; limit)"]
  D --> E["Driver TX ring + NIC DMA"]
  E --> F["TX completion IRQ<br/>free skb, release TSQ + BQL"]
```

1. **TCP Small Queues (`net.ipv4.tcp_limit_output_bytes`)**: caps how many bytes a single TCP socket may have outstanding in the local qdisc and driver combined (`sk_wmem_alloc`, the `t` field in `ss -tmi`). When a socket hits the limit (default 1 MB on Linux 6.8), TCP pauses sending new segments until TX completion frees earlier `sk_buff`s.
2. **Queuing discipline (`qdisc`)**: sits between IP/neighbour and the driver. Virtual `veth` interfaces default to `noqueue` (packets pass straight to the peer namespace). Attaching a shaping qdisc such as a Token Bucket Filter (TBF) creates a real software queue where you can watch `backlog` bytes and `overlimits` rise in `tc -s qdisc`.
3. **Byte Queue Limits (BQL)**: on physical NIC drivers that implement BQL (such as `igb`, `ixgbe`, `e1000e`), the driver reports every byte enqueued (`netdev_tx_sent_queue`) and completed (`netdev_tx_completed_queue`). Linux exposes `inflight`, `limit`, `limit_min`, `limit_max`, and `hold_time` under `/sys/class/net/<iface>/queues/tx-0/byte_queue_limits/`. BQL dynamically shrinks `limit` so the hardware ring holds just enough bytes to keep the NIC busy without hiding a deep queue below the qdisc.
4. **Driver TX ring and TX completion**: on physical hardware, the driver writes buffer addresses into the TX descriptor ring and rings a hardware doorbell; after the NIC transmits the frame via DMA, it raises a TX completion interrupt so the driver unmaps DMA and frees the `sk_buff`. On `veth`, there is no hardware ring (`ethtool -g` returns `Not supported`) and BQL `limit`/`inflight` remain `0`.

<details class="deeper"><summary>Going deeper: how TSQ and BQL choose their limits</summary>

Both brakes adapt to the traffic. The sysctl and `sysfs` values are ceilings, not the working limits.

**TCP Small Queues.** In `tcp_small_queue_check()`, Linux 6.8 lets one socket keep the larger of two full packets (`2 × truesize`) or about one millisecond of data at its pacing rate (`sk_pacing_rate >> 10`) in the qdisc and driver. Unless the socket is paced (by the `fq` qdisc, or by TCP's own pacing), the result is also capped at `tcp_limit_output_bytes`. At 10 Gbit/s one millisecond is about 1.25 MB, so the 1 MB ceiling matters only for very fast flows; at 15 Mbit/s the pacing term is only a few kilobytes, and the size of the packets themselves usually sets the limit. When a socket is throttled, TCP sets a flag and resumes sending from the transmit-completion path.

**Byte Queue Limits.** BQL is a small algorithm called Dynamic Queue Limits (`lib/dynamic_queue_limits.c`). On every transmit completion it asks two questions. Did the NIC run out of work while packets were still waiting above it (**starved**)? Then `limit` grows. Has part of `limit` gone unused for `hold_time` (default 1,000 ms)? Then `limit` shrinks by the unused slack. The result is the smallest ring occupancy that keeps the link busy. The actual value depends on link speed, interrupt and completion timing in the driver, and packet sizes, so read it from `byte_queue_limits/limit` on the host rather than assuming one; it is usually far less than a full transmit ring could hold.

**Default qdiscs.** A physical multi-queue NIC gets an `mq` root with one child per hardware queue; each child is `net.core.default_qdisc` (`fq_codel` on most current distributions). Software devices such as `veth`, bridges and virtual LAN (VLAN) interfaces are created with `IFF_NO_QUEUE`, which is why they show `noqueue` until you attach a qdisc yourself.

</details>

**Predict:** Right now `client eth1` uses `qdisc noqueue` and `tcp_limit_output_bytes` is `1048576` (1 MB). If you attach a 10 Mbit/s `tbf` qdisc (`limit 32kb`) on `client eth1`, lower `tcp_limit_output_bytes` to `131072` (128 KB), and run a 15 Mbit/s TCP upload, what will `tc -s qdisc show dev eth1` show for `overlimits` and `backlog`, and why will `byte_queue_limits/inflight` stay `0`?

**Task 3.** Inspect `client eth1`'s default `qdisc`, `ethtool -g`, and `byte_queue_limits`. Then attach a 10 Mbit/s `tbf` qdisc (`burst 16kb limit 32kb`), tighten `tcp_limit_output_bytes` to `131072`, and watch the qdisc queue during a 15 Mbit/s TCP upload.

Inspect the starting TX layer on `client`:

```bash on:client
tc -s qdisc show dev eth1
ethtool -g eth1 2>&1 || true
head -v /sys/class/net/eth1/queues/tx-0/byte_queue_limits/*
sysctl net.ipv4.tcp_limit_output_bytes
```

Configure the 10 Mbit/s `tbf` qdisc and 128 KB TSQ limit, then run a 5-second upload while sampling `tc -s qdisc`:

```bash on:client
tc qdisc replace dev eth1 root tbf rate 10mbit burst 16kb limit 32kb
sysctl -w net.ipv4.tcp_limit_output_bytes=131072
iperf3 -c 192.168.2.10 -b 15M -t 5 >/dev/null &
sleep 2
tc -s qdisc show dev eth1
wait
```

### What happened

Before the change, `client eth1` showed `qdisc noqueue`, `ethtool -g` returned `Not supported`, and `byte_queue_limits/limit` and `inflight` were `0` — confirming that a `veth` pair has no hardware TX ring and does not invoke BQL hooks.

After attaching `tbf`, the 15 Mbit/s sender outruns the 10 Mbit/s token bucket, so packets queue inside the qdisc instead of vanishing into a hardware ring:

```text
qdisc tbf 800e: root refcnt 9 rate 10Mbit burst 16Kb lat 13.1ms
 Sent 2414282 bytes 1605 pkt (dropped 0, overlimits 2374 requeues 0)
 backlog 6056b 2p requeues 0
```

`overlimits` climbs every time a packet arrives when the token bucket is empty, and `backlog` shows the live bytes and packets waiting in the qdisc. Because `tcp_limit_output_bytes` is now 128 KB and `tbf` caps the queue at 32 KB, TCP receives immediate backpressure through TX completion freeing `sk_buff`s, so the local queue stays short. The `lat 13.1ms` that `tc` prints is a ceiling, not a measurement: it's the longest a packet can wait in this `tbf` (its 32 KB `limit` minus the 16 KB `burst`, sent at 10 Mbit/s). The sampled `backlog` of two packets (6,056 bytes in this run, 12,112 in another) is about 5 to 10 ms of data at 10 Mbit/s. `overlimits` is a running total since the qdisc was attached, so its value depends on when you sample it (2,374 above, 1,146 two seconds into another run).

```show
title: A token bucket makes the queue visible
text: Simulated. Task 3 on client eth1, tbf at 10 Mbit/s with a 32 KB limit, during a 15 Mbit/s upload.
tables:
  "client: tc -s qdisc show dev eth1":
    columns: [qdisc, backlog, overlimits]
    rows:
      - [noqueue, "-", "-"]
simulate:
  - caption: With noqueue, packets go straight into the veth peer. No hardware ring, so BQL inflight stays 0 and there's nowhere to watch a queue.
    send: [{path: [client, r1], label: segment, color: "#e8590c"}]
  - caption: tbf hands out tokens at 10 Mbit/s. TCP sends faster, so arriving packets find the bucket empty and wait in the qdisc.
    tables: {"client: tc -s qdisc show dev eth1": {set: [[tbf 10Mbit limit 32kb, "6056b 2p", "2374"]]}}
    ports: {client:eth1: {text: "backlog · waiting for tokens", tone: warn}}
  - caption: TCP Small Queues caps the socket at 128 KB in the qdisc and driver. Until a transmit completion frees an skb, TCP sends nothing more, so the local queue stays short, at most 13.1 ms in this tbf.
    send: [{path: [client, r1, server], label: "10 Mbit/s", color: "#e8590c"}]
    ports: {client:eth1: {text: "TSQ backpressure", tone: info}}
```

---

```quiz
question: "Why does byte_queue_limits/inflight stay 0 on client eth1?"
choices:
  - text: "veth has no hardware transmit ring, so it never calls the BQL hooks"
    correct: true
    why: "BQL lives in physical NIC drivers like igb and ixgbe."
  - text: "The tbf qdisc holds every packet, so none reach the driver"
    why: "Packets do leave the qdisc at 10 Mbit/s; veth simply doesn't report them to BQL."
  - text: "BQL is disabled by tcp_limit_output_bytes"
    why: "TSQ and BQL are independent; BQL isn't involved on veth at all."
```

```quiz
question: "What does TCP Small Queues limit?"
choices:
  - text: "The bytes one socket may have waiting in the local qdisc and driver at once"
    correct: true
    why: "tcp_limit_output_bytes caps sk_wmem_alloc, the t field, so one flow can't fill the local queues."
  - text: "The size of the receiver's window"
    why: "That's the peer's advertised window; TSQ is purely local to the sender."
  - text: "The number of TCP connections per host"
    why: "TSQ is per socket bytes, not a connection count."
```

## Part 4 — The receive path: interrupts, NAPI, softirq and GRO

**Why it exists.** At 10 Gbit/s, 1,500-byte frames arrive over 800,000 times per second. If a physical NIC raised a hardware CPU interrupt for every single frame, interrupt handling could use up the CPU before the application that reads the socket ever ran (a failure mode called **receive livelock**). Where that point lies depends on the CPU, the driver and the packet size, but the risk grows with the packet rate.

**How it works.** Linux replaces one-IRQ-per-packet with **New API (NAPI)** hybrid interrupt-and-polling:

```mermaid
flowchart TD
  NIC["Physical NIC:<br/>DMA frame into RX ring"] --> IRQ["Raise Hard IRQ<br/>(top half)"]
  IRQ --> Sched["Mask RX IRQ,<br/>schedule NAPI poll"]
  Veth["veth peer TX:<br/>no hard IRQ, direct enqueue"] --> Sched
  Sched --> Soft["NET_RX softirq polls<br/>up to netdev_budget pkts"]
  Soft --> GRO["GRO merges contiguous<br/>TCP segments"]
  GRO --> Stack["IP → TCP →<br/>sk_receive_queue"]
  Stack --> Unmask["Ring empty:<br/>re-enable RX IRQ"]
```

1. **DMA and Hard IRQ**: on a real NIC (including the Lima VM's `virtio` NIC), incoming frames are written via DMA into the RX ring and the card raises a hardware IRQ. The interrupt handler does almost nothing: it disables further RX interrupts on that queue and schedules the device's NAPI instance onto the `NET_RX` softirq.
2. **NAPI poll in `NET_RX` softirq**: the kernel polls packets in batches (up to a per-device weight, typically 64, and an overall softirq cap of `net.core.netdev_budget` packets or `netdev_budget_usecs` microseconds). When the ring drains, NAPI re-enables hardware interrupts.
3. **Scaling across cores**: multi-queue NICs use **Receive Side Scaling (RSS)** to hash each flow's source/destination address and port onto separate hardware RX queues and CPU cores. Single-queue NICs can use **Receive Packet Steering (RPS)** in software to hash and steer `sk_buff`s into per-CPU backlog queues.
4. **GRO and socket enqueue**: before passing packets up to IP, **Generic Receive Offload (GRO)** merges back-to-back segments of the same TCP flow into one super-skb, cutting IP/TCP per-packet overhead dramatically.
5. **Reading `/proc/net/softnet_stat`**: one line per CPU core, in hexadecimal. The three columns operators check first are:
   - **Column 1 (`processed`)**: total packets processed by `NET_RX` on that CPU.
   - **Column 2 (`dropped`)**: packets dropped because that CPU's backlog queue (`netdev_max_backlog`) overflowed.
   - **Column 3 (`time_squeeze`)**: times the NAPI poll loop ran out of its packet or time budget before emptying the ring (a leading indicator of RX CPU saturation).

Inside a container, `/proc/interrupts` and `/proc/net/softnet_stat` are host-wide (shared with the Lima VM): `/proc/interrupts` shows the VM's real `virtio0-input.0` / `virtio0-output.0` NIC interrupts, while container `veth` traffic bypasses hard IRQs entirely and hands `sk_buff`s straight from `veth_xmit()` into the peer namespace's receive path.

<details class="deeper"><summary>Going deeper: tuning netdev_budget and RPS</summary>

If `time_squeeze` (column 3 of `/proc/net/softnet_stat`) climbs steadily on a busy production Linux host, `NET_RX` is hitting its per-cycle limit before draining the ring. Operators raise `net.core.netdev_budget` (default 300 packets) and `net.core.netdev_budget_usecs` on the host OS — or spread flows across more cores with RSS (`ethtool -L`) or RPS (`/sys/class/net/<if>/queues/rx-0/rps_cpus`). In PYITE containers, `net.core.netdev_budget` is VM-wide and not writable from inside a container namespace, so we observe it without modifying VM-wide sysctls.

</details>

<details class="deeper"><summary>Going deeper: how a veth pair really delivers a packet</summary>

A `veth` has no interrupt to raise, so its transmit function hands the packet to the peer's receive path directly. Which path it uses depends on the peer's settings.

**GRO off (the default).** `veth_xmit()` calls `__netif_rx()`, which puts the `sk_buff` on the current CPU's **backlog queue**. The `NET_RX` softirq drains that queue with a built-in NAPI instance (`process_backlog`), at most `dev_weight` (64) packets per turn. The backlog holds at most `net.core.netdev_max_backlog` packets (1,000 on this VM); beyond that, packets are dropped and column 2 of `/proc/net/softnet_stat` counts them. On `veth`, that column is the receive-overload counter to watch.

**GRO on, or an eXpress Data Path (XDP) program attached.** The receiving `veth` turns on its own NAPI instance. `veth_xmit()` then places packets into a per-queue ring (`ptr_ring`, 256 entries) and schedules the peer's NAPI poll, which runs GRO before passing packets up. This is why turning on `gro` changes what `tcpdump` sees on `server eth1`.

**How GRO decides to merge.** Each new segment is compared with packets being held for the same flow (same addresses, ports and protocol). It is merged only if its sequence number continues exactly where the held packet ends, its TCP flags and options match, and the result stays under the GRO size limit (64 KB unless an administrator raises `gro_max_size`). A `PSH` flag, a gap or a different option ends the merge. Held packets are flushed at the end of each NAPI poll, so GRO adds no timer delay on its own.

</details>

**Predict:** `server eth1` currently starts with `gro off`. When you enable `gro on` on `server eth1` and run a 3-second TCP upload from `client`, will `tcpdump` on `server eth1` show 1,448-byte segments or larger coalesced super-skbs — and why?

**Task 4.** Read `/proc/net/softnet_stat` (decoded to decimal) and the VM's network interrupts in `/proc/interrupts` on `server`. Then enable Generic Receive Offload (`gro on`) on `server eth1` and capture incoming TCP segment lengths during a short upload.

Inspect `softnet_stat` and `virtio` NIC interrupts on `server`, then enable `gro on`:

```bash on:server
python3 -c 'for i,l in enumerate(open("/proc/net/softnet_stat")): c=l.split(); print(f"CPU{i}: processed={int(c[0],16)} dropped={int(c[1],16)} time_squeeze={int(c[2],16)}")'
grep -iE 'CPU|virtio0-(input|output)' /proc/interrupts
ethtool -K eth1 gro on
ethtool -k eth1 | grep '^generic-receive-offload:'
```

Capture incoming TCP segment lengths on `server eth1` while `client` sends a 3-second upload:

```bash on:server
timeout 5 tcpdump -l -n -i eth1 'tcp dst port 5201 and greater 200' 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -5
```

Run the upload from `client` (or click **TCP upload client → server (15 Mbit/s, 5 s)** in **Tests**):

```bash on:client
iperf3 -c 192.168.2.10 -b 15M -t 3 >/dev/null
```

### What happened

`/proc/net/softnet_stat` shows one line per CPU of the Lima VM (12 on the VM used to check this lab; yours depends on how the VM was sized), with `processed` counts in the hundreds of thousands or more and small `dropped` and `time_squeeze` counts. All three are running totals since the VM booted, for every lab that has run on it, not just this one: on the VM used to check this lab, `dropped` was 6 to 25 per CPU and `time_squeeze` 77 to 121 after several days of labs; `/proc/interrupts` shows the VM's `virtio0-input.0` (RX) and `virtio0-output.0` (TX) hardware interrupts on `CPU0`. Meanwhile, `client` → `server` traffic crossed `veth` pairs without firing a single hardware IRQ.

With `gro on`, `server`'s capture shows coalesced super-skbs (mostly multiples of 1,448 bytes such as `2896`, `4344`, `5792`, `7240`) even though `r1` delivered 1,448-byte segments on the wire:

```text
    596 length 5792
     53 length 1448
     17 length 2896
      6 length 7240
      4 length 4344
```

GRO merged adjacent segments inside the `NET_RX` NAPI poll *before* `AF_PACKET` (`tcpdump`), IP, and TCP saw them, cutting receive-side per-packet CPU work proportionally.

```show
title: GRO merges segments before anyone sees them
text: Simulated. Task 4 with gro on on server eth1.
tables:
  "seen by tcpdump on server eth1":
    columns: [length, count]
    rows: []
start:
  ports: {server:eth1: {text: gro on, tone: info}}
simulate:
  - caption: r1 delivers ordinary 1,448-byte segments of client's upload.
    send:
      - {path: [r1, server], label: "1448", color: "#e8590c"}
      - {path: [r1, server], label: "1448", color: "#e8590c", at: 0.1}
      - {path: [r1, server], label: "1448", color: "#e8590c", at: 0.2}
      - {path: [r1, server], label: "1448", color: "#e8590c", at: 0.3}
  - caption: The veth peer hands them over with no hardware interrupt. The NAPI poll in the NET_RX softirq batches them, and GRO merges four back-to-back segments of the same flow into one super-skb.
    ports: {server:eth1: {text: "NAPI poll · GRO", tone: info}}
  - caption: tcpdump, IP and TCP all see one 5,792-byte packet instead of four, so per-packet receive work drops by four.
    tables: {"seen by tcpdump on server eth1": {set: [["5792", "596"], ["1448", "53"]]}}
```

---

```quiz
question: "Why does NAPI poll in batches instead of taking one interrupt per packet?"
choices:
  - text: "At high packet rates, one interrupt per packet would leave the CPU no time for anything else (receive livelock)"
    correct: true
    why: "One interrupt starts a poll that drains many packets; interrupts come back on when the ring is empty."
  - text: "Interrupts can't carry packet data"
    why: "Interrupts never carry data; DMA does. The issue is the cost per interrupt."
  - text: "veth requires polling"
    why: "veth uses no hardware interrupts at all; NAPI exists for real NICs."
```

```quiz
question: "softnet_stat column 3, time_squeeze, keeps rising on a busy host. What does it mean?"
choices:
  - text: "The NAPI poll ran out of its packet or time budget before emptying the ring"
    correct: true
    why: "It's an early sign that receive processing is short of CPU."
  - text: "Packets were dropped from the per-CPU backlog"
    why: "That's column 2, dropped."
  - text: "GRO failed to merge segments"
    why: "GRO has no counter in softnet_stat."
```

## Part 5 — Where packets die: drop counters layer by layer

**Why it exists.** "Packet loss" is a symptom, not a diagnosis. A packet can die on the sender's qdisc before leaving the host, on the receiver's link layer, in a full CPU backlog queue, or at a socket whose application stopped reading. Checking the wrong counter wastes hours.

**How it works.** Each layer in the Linux stack maintains its own drop counter:

```mermaid
flowchart TD
  L1["Link / driver layer<br/>ip -s -s link (RX/TX dropped)"] --> L2["TX qdisc layer<br/>tc -s qdisc (dropped)"]
  L2 --> L3["Per-CPU RX backlog<br/>/proc/net/softnet_stat col 2"]
  L3 --> L4["IP / TCP / UDP socket layer<br/>nstat (UdpRcvbufErrors, TcpExtTCPRcvQDrop)<br/>ss -tmi (skmem d)"]
```

| Layer | Command | Counter to read | Typical cause |
|---|---|---|---|
| TX qdisc | `tc -s qdisc show dev eth1` | `dropped` | Sender exceeds shaper rate and fills qdisc `limit` |
| Link / driver | `ip -s -s link show eth1` | `RX dropped`, `TX dropped` | Unsupported protocol, no buffer, qdisc/carrier drop |
| RX CPU backlog | `/proc/net/softnet_stat` | Column 2 (`dropped`) | Packets arrive faster than `NET_RX` drains `netdev_max_backlog` |
| Socket receive buffer | `nstat -az` / `ss -tmi` | `UdpRcvbufErrors`, `TcpExtTCPRcvQDrop`, `skmem d` | Application not calling `recv()` fast enough (`r >= rb`) |

On a full Linux host with `tracefs` and `bpftrace` or `perf`, Linux 5.17+ also tags every `skb:kfree_skb` event with an `enum skb_drop_reason` (such as `SKB_DROP_REASON_QDISC_DROP` or `SKB_DROP_REASON_SOCKET_RCVBUFF`), pinpointing the exact kernel function that freed the packet. Containerlab host nodes do not mount `tracefs` or ship `bpftrace`, so inside containers you diagnose drops directly from the four per-layer counters above.

**Predict:** You will now cause two deliberate drops at two different layers:
1. Send a 15 Mbit/s UDP burst from `client` through its 10 Mbit/s `tbf` qdisc (`limit 32kb`).
2. Send 250 UDP datagrams of 1,000 bytes from `client` to `server` UDP port 9999, where `udp-tiny-sink` has a 4 KB receive buffer and never calls `recvfrom()`.

Before running them, predict which host and which exact counter (`tc -s qdisc`, `ip -s -s link`, `/proc/net/softnet_stat`, or `nstat -az UdpRcvbufErrors`) will increment for drop 1 versus drop 2.

**Task 5.** Trigger both drops from `client`, then verify each drop at its own layer using `tc -s qdisc` on `client` and `nstat` / `ip -s -s link` on `server`.

Run both bursts from `client` (you can also trigger them from **Tests**):

```bash on:client
iperf3 -c 192.168.2.10 -u -b 15M -t 2
python3 -c 'import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); [s.sendto(b"x"*1000,("192.168.2.10",9999)) for _ in range(250)]'
```

Inspect the TX qdisc drop counter and link counters on `client`:

```bash on:client
tc -s qdisc show dev eth1
ip -s -s link show eth1
```

Inspect the socket receive-buffer drop counter and link counters on `server`:

```bash on:server
nstat -az UdpRcvbufErrors TcpExtTCPRcvQDrop TcpExtTCPBacklogDrop
ip -s -s link show eth1
```

### What happened

The two drops show up at completely different layers:

1. **Drop 1 — TX qdisc layer on `client`**: `tc -s qdisc show dev eth1` reports non-zero `dropped` packets (1,083 in the run used to check this lab; `iperf3` counted 880 of 2,589 datagrams lost in that run, and the qdisc counter is a running total since the `tbf` was attached in Task 3) because the 15 Mbit/s UDP stream had no congestion control and overflowed the 32 KB `tbf` queue while waiting for 10 Mbit/s tokens. Notice `ip -s -s link show eth1` on `client` still reports `TX dropped 0` — qdisc drops are counted at the qdisc, not the link driver. Those packets died inside `client` before ever reaching `r1`.
2. **Drop 2 — Socket receive-buffer layer on `server`**: `ip -s -s link show eth1` on `server` reports `RX dropped 0` — the link and IP layers delivered every arriving datagram cleanly. Yet `nstat -az UdpRcvbufErrors` jumps (43 drops in the run used to check this lab, after the `tbf` qdisc on `client` paced the burst) because `udp-tiny-sink`'s receive buffer filled after the first few datagrams. It asks for 4 KB (`SO_RCVBUF` 4096), the kernel doubles that to leave room for bookkeeping, so `ss -uanm sport = :9999` shows `rb8192` with `r9216` queued and `d43`, and UDP (unlike TCP) has no `win 0` flow control to tell the sender to pause.

Reading the layer counters in order — link (`ip -s -s link`), qdisc (`tc -s qdisc`), CPU backlog (`/proc/net/softnet_stat`), and socket (`nstat`, `ss -tmi`) — separates a network problem from an application that is not reading its socket.

```show
title: Two drops, two layers, two counters
text: Simulated. Task 5's two experiments.
tables:
  "drop counters":
    columns: [host, counter, value]
    rows:
      - [client, tc qdisc dropped, "0"]
      - [server, ip link RX dropped, "0"]
      - [server, UdpRcvbufErrors, "0"]
simulate:
  - caption: "Drop 1: a 15 Mbit/s UDP burst. UDP has no congestion control, so the 32 KB tbf queue on client eth1 overflows and the qdisc drops. These packets never leave client."
    send: [{from: client, to: r1, label: UDP burst, color: "#e8590c", drop: "tbf limit · qdisc drop"}]
    tables: {"drop counters": {set: [[client, tc qdisc dropped, "~1000"]]}}
  - caption: "Drop 2: 250 datagrams to UDP port 9999 on server. Every one crosses r1 and reaches server; the link counts no drops."
    send: [{path: [client, r1, server], label: "UDP · dst port 9999", color: "#e8590c"}]
  - caption: udp-tiny-sink never reads, its 4 KB buffer fills after a few datagrams, and the rest die at the socket. UDP has no window to tell client to stop.
    tables: {"drop counters": {set: [[server, UdpRcvbufErrors, "40+"]]}}
    ports: {server:eth1: {text: "link fine · socket full", tone: bad}}
```

```quiz
question: "The 15 Mbit/s UDP burst overflows client's tbf qdisc. Where is the drop counted?"
choices:
  - text: "In tc -s qdisc on client; ip -s -s link still shows TX dropped 0"
    correct: true
    why: "qdisc drops are counted at the qdisc, not by the link driver."
  - text: "In ip -s -s link on server as RX dropped"
    why: "Those packets never left client."
  - text: "In UdpRcvbufErrors on server"
    why: "That counts datagrams that arrived at a full socket; these never arrived."
```

```quiz
question: "server's link shows RX dropped 0, yet UdpRcvbufErrors climbs. What is wrong?"
choices:
  - text: "The application isn't reading its socket fast enough, so the receive buffer is full"
    correct: true
    why: "The network delivered every datagram; the drop is at the socket layer."
  - text: "The cable to server is faulty"
    why: "A link problem would show at the link layer; it shows 0."
  - text: "The CPU backlog overflowed"
    why: "That would show in softnet_stat column 2, not UdpRcvbufErrors."
```

<details class="deeper"><summary>Going deeper: more drop counters, and asking the kernel why</summary>

The four counters in the table cover this lab. Production hosts have a few more, and the kernel can tell you the reason for each drop.

| Counter | Where | Meaning |
|---|---|---|
| `RX missed`, `RX over` | `ip -s -s link` on a physical NIC | The NIC's own RX ring was full (the driver did not refill it in time) |
| `UdpInErrors` | `nstat` | All UDP receive errors; includes `UdpRcvbufErrors` and checksum errors (`UdpInCsumErrors`) |
| `UdpSndbufErrors` | `nstat` | A UDP `sendto()` found the send buffer full |
| `TcpExtListenOverflows`, `TcpExtListenDrops` | `nstat` | A listening socket's accept queue was full; new handshakes were dropped |
| `TcpExtTCPBacklogDrop` | `nstat` | Packets arrived while the process held the socket lock and the backlog (`bl`) was full |
| `IpInDiscards`, `IpExtInNoRoutes` | `nstat` | IP-layer drops: no buffer, or no route to the destination |

**Drop reasons.** Since Linux 5.17, `kfree_skb()` records an `enum skb_drop_reason` with every freed packet. On a host with tracing, `perf record -e skb:kfree_skb -a` or `bpftrace -e 'tracepoint:skb:kfree_skb { @[args->reason] = count(); }'` counts drops by reason, such as `SOCKET_RCVBUFF`, `QDISC_DROP`, `NETFILTER_DROP` or `NO_SOCKET` (a packet for a port nothing listens on). Packets freed normally after delivery go through `consume_skb()`, a separate tracepoint, so they don't show up as drops.

</details>

## Implementation notes

- **Kernel version**: Verified on the PYITE Lima VM running `Linux 6.8.0-151-generic` (`aarch64`) with `pyite/host` (Alpine 3.20, `iproute2`, `ethtool`, `iperf3`, `tcpdump`).
- **`veth` versus physical NICs**: Container interfaces are `veth` pairs. They run the full Linux socket, `sk_buff`, `tc` qdisc, GSO, and GRO paths, but have no DMA ring (`ethtool -g` returns `Not supported`), raise no hard IRQ, and leave `byte_queue_limits/limit` and `inflight` at `0` (the Lima VM's own `virtio_net` NIC, `eth0`, also shows `limit 0` and `inflight 0`, checked from the VM).
- **Namespace visibility**: `net.ipv4.tcp_rmem`, `net.ipv4.tcp_wmem`, and `net.ipv4.tcp_limit_output_bytes` are per network namespace and safe to tune inside a container. `net.core.netdev_budget`, `net.core.netdev_max_backlog`, and `net.core.rmem_max` are host/VM-wide and intentionally not exposed inside container namespaces. `/proc/interrupts` and `/proc/net/softnet_stat` are host-wide and reflect the Lima VM's CPUs and `virtio` NICs.
- **Drop-reason tracing**: Linux 5.17+ exposes `skb:kfree_skb` with `enum skb_drop_reason` via `tracefs` (`bpftrace` / `perf`), but containerlab `host` containers do not mount `tracefs` or include `bpftrace`/`perf`, so this lab inspects the per-layer counters directly.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check platform-linux-stack
```

## Further consideration

1. **BQL and AQM together:** If a 10 Gbit/s server NIC has a 4,096-descriptor TX ring and BQL is disabled, why does enabling `fq_codel` on the qdisc fail to prevent bufferbloat for latency-sensitive flows?
2. **`truesize` under small-packet attacks:** An attacker opens a TCP connection and sends 1-byte segments to a slow reader. How does accounting `sk_rmem_alloc` in `truesize` instead of payload `len` protect the host's RAM, and what happens to the advertised receive window?
3. **RX CPU saturation:** On a production Linux box, `ip -s -s link` shows `RX dropped 0`, `nstat` shows zero socket drops, yet application tail latency spikes and column 3 (`time_squeeze`) of `/proc/net/softnet_stat` climbs on CPU 0 while CPUs 1–7 sit idle. Which layer is the bottleneck, and what are your two fixes (hardware vs software)?
4. **TCP Small Queues versus BDP:** What happens to single-flow throughput on a high-BDP path (say 10 Gbit/s, 50 ms Round-Trip Time (RTT)) if an operator sets `net.ipv4.tcp_limit_output_bytes` too low (for example, 16 KB)?

## Reference

- [Linux ip-sysctl: `tcp_min_tso_segs`](https://docs.kernel.org/networking/ip-sysctl.html) (TSO autosizing since 3.12, default 2); [`net/core/sock.c`](https://github.com/torvalds/linux/blob/master/net/core/sock.c) (`sk_pacing_shift` 10); [iperf3(1)](https://github.com/esnet/iperf/blob/master/src/iperf3.1) (`-l`: 128 KB default buffer for TCP) (Part 2)
- Linux [`net/ipv4/tcp_output.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_output.c) (`tcp_tso_autosize()`, `tcp_mss_split_point()`), [`net/ipv4/tcp.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp.c) (`tcp_xmit_size_goal()`) and [`net/ipv4/tcp_offload.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_offload.c) (`tcp_gro_receive()`): how super-skb sizes are chosen and where GRO stops merging (Part 2 and Part 4)
- [Linux kernel networking: `sk_buff` (skbuff.rst)](https://docs.kernel.org/networking/skbuff.html): `sk_buff` pointers, headroom, page fragments, cloning and `truesize` (Part 2)
- [Linux 6.8 `net/ipv4/tcp_output.c`, `tcp_small_queue_check()`](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_output.c) and [`include/net/sock.h`, `enum sk_pacing`](https://github.com/torvalds/linux/blob/v6.8/include/net/sock.h): the TSQ limit and the pacing exception (Going deeper).
- [Linux 6.8 `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/veth.c): `__netif_rx()` without NAPI, `VETH_RING_SIZE` 256 (Going deeper).
- [Linux 6.8 `Documentation/networking/ip-sysctl.rst`](https://github.com/torvalds/linux/blob/v6.8/Documentation/networking/ip-sysctl.rst): `tcp_adv_win_scale` obsolete since 6.6, default 1 (Going deeper).
- [Linux `net/core/dev.c` (`dql_init(…, HZ)`)](https://github.com/torvalds/linux/blob/v6.8/net/core/dev.c) and [`lib/dynamic_queue_limits.c`](https://github.com/torvalds/linux/blob/v6.8/lib/dynamic_queue_limits.c): BQL hold time of one second (Going deeper).
- [Linux 6.8 `include/net/dropreason-core.h`](https://github.com/torvalds/linux/blob/v6.8/include/net/dropreason-core.h): `NO_SOCKET`, `NETFILTER_DROP`, `SOCKET_RCVBUFF`, `QDISC_DROP`; `enum skb_drop_reason` first appears in Linux 5.17 (Going deeper).
- [Linux kernel networking: Segmentation Offloads](https://docs.kernel.org/networking/segmentation-offloads.html): TSO, GSO and GRO super-skbs (Parts 2 and 4)
- [Linux kernel networking: NAPI](https://docs.kernel.org/networking/napi.html): interrupt mitigation, NAPI polling and `NET_RX` softirq (Part 4)
- [Linux kernel networking: Scaling](https://docs.kernel.org/networking/scaling.html): RSS, RPS, RFS and multi-queue receive scaling (Part 4)
- [Linux kernel networking: IP Sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem`, `tcp_wmem` and `tcp_limit_output_bytes` (Parts 1 and 3)
- [RFC 9293 §3.8.6](https://www.rfc-editor.org/rfc/rfc9293#section-3.8.6): TCP receive window and zero-window flow control (Part 1)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-tmi` and `skmem` field definitions (Part 1)
- [tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html): Token Bucket Filter `rate`, `burst`, `limit`, latency and drop counters (Parts 3 and 5)
- [socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html): `SO_RCVBUF`, "the kernel doubles this value" (Part 5)
- [ethtool(8)](https://man7.org/linux/man-pages/man8/ethtool.8.html): `-k`/`-K` offloads, `-g` ring parameters and `-l` channels (Parts 2, 3 and 4)
