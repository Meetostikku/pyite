# Inside the host: from socket to NIC

## Introduction

**What it is.** Between an application's `send()` and the wire, a Linux host runs a long series of steps:
socket buffers, packet structures, queues, drivers, and on the far side interrupts and polling. This lab opens that
machinery, the host's network stack, and shows where data waits and where packets are dropped.

**The problem.** Most network engineers treat an end host as a black box: an application writes bytes, and frames appear on the wire. That works until a transfer stalls with a clean network in between, or packets vanish before they ever leave the server. Then the problem lives inside the Operating System (OS) network stack, and you need to see inside it.

**Where it came from.** Alan Cox described Linux's network buffers in 1996, and gave the reasons for counting memory per connection and for one continuous buffer ([Linux Journal, "Network Buffers and Memory Management"](https://www.linuxjournal.com/article/1312)).

**Where this lab fits.** This lab comes after `hostnet-monitoring`, which read a host's counters from outside, and
after the Transmission Control Protocol (TCP) labs `tcp-flow-control`, `tcp-queues-ecn` and
`tcp-segments-latency-offloads`, which watched the same mechanisms from the network's side.
`hostnet-linux-namespaces` builds on the socket buffer and the path taught here.

## Before you start

Finish three labs first. They watched these mechanisms from the network's side:

- `tcp-flow-control`: the receive window and buffer autotuning;
- `tcp-queues-ecn`: bufferbloat (long delays caused by oversized queues) and Active Queue Management;
- `tcp-segments-latency-offloads`: segmentation and receive offloads, and why a capture can show packets larger than the wire carries.

This lab opens the Linux host itself and shows the kernel structures underneath those mechanisms.

## Scenario

In this lab, `client` sends TCP and User Datagram Protocol (UDP) traffic through router `r1` to `server`. `r1` adds 15 ms of one-way delay, so the path behaves like a longer link. Both end hosts run Linux inside containers. You will trace a packet from the application's `send()` call down to the Network Interface Card (NIC), and back up on the far side through interrupts, polling and drop counters.

| Node | Role | Interfaces |
|---|---|---|
| `client` | Linux sender | `eth1` `192.168.1.10/24`, default gateway `192.168.1.1` |
| `r1` | Router (FRRouting (FRR), 15 ms delay on `eth2`) | `eth1` `192.168.1.1/24` → `client`, `eth2` `192.168.2.1/24` → `server` |
| `server` | Linux receiver (`iperf3`, `slowreader`, `udp-tiny-sink`) | `eth1` `192.168.2.10/24`, default gateway `192.168.2.1` |

`slowreader` and `udp-tiny-sink` are two small programs this lab installs on `server`. Each one accepts traffic and then never reads it, so you can watch buffers fill (Parts 1 and 5).

> **What's real here.** The Linux code you watch is real: every socket, packet buffer, TCP and Internet Protocol (IP) step, queue and offload in this lab is the kernel's own code doing its normal job. Three things are not like a physical server, and the lab says so where they matter.
>
> - **One shared kernel.** `client` and `server` are containers. They are separate network namespaces (each has its own interfaces, routes and per-namespace settings) on one shared kernel: the Lima Virtual Machine (VM)'s `Linux 6.8`. Some files and settings belong to the whole VM, not to one container. `/proc/interrupts` and `/proc/net/softnet_stat` show the whole VM, and a few `net.core.*` settings can't be changed from inside a container.
> - **Software links, not network cards.** Each link is a **virtual Ethernet (`veth`)** pair: two software interfaces wired back to back, one in each namespace. A `veth` has no hardware. So it has no Direct Memory Access (DMA) ring, raises no hardware Interrupt Request (IRQ), and never switches on Byte Queue Limits (BQL). Where a physical card behaves differently, the lab tells you, and shows the VM's own `virtio` NIC for comparison.
> - **Delay and tracing.** `r1`'s 15 ms is a `netem` delay queue on `r1 eth2`, standing in for distance. The kernel's drop-reason tracing needs tools the containers don't have, so Part 5 reads per-layer counters instead.
>
> The animated cards are simulations: they replay what the tasks show, slowed down. The details are in **Implementation notes** at the end.

## Concepts for this lab

### From `send()` to the wire and back

An application never touches the network card. It hands bytes to the kernel, and the kernel moves them down through a fixed series of steps. On the receiving host the same steps run in reverse.

**Sending.** When an application calls `send()`:

1. The kernel copies the bytes into the **socket send buffer**, a holding area that belongs to this one connection.
2. It wraps them in one or more **`sk_buff`** structures. An `sk_buff` is the kernel's container for one packet (Part 2).
3. TCP adds its header, and IP picks the route and adds its own header.
4. The kernel finds the next hop's Media Access Control (MAC) address with the Address Resolution Protocol (ARP).
5. The packet waits its turn in a **queuing discipline (qdisc)**: the kernel's software queue in front of each interface (Part 3).
6. The driver puts it on the NIC's Transmit (TX) ring, the list of packets the card will send next.

**Receiving.** On the far side, a physical NIC:

1. Copies the arriving frame straight into memory by DMA, without the processor doing the copy.
2. Raises a hardware IRQ to tell the kernel something arrived.
3. The kernel wakes its **New API (NAPI)** polling loop. It runs inside a software interrupt (**softirq**) called `NET_RX` and collects many frames in one go (Part 4).
4. **Generic Receive Offload (GRO)** merges back-to-back segments of the same connection into one bigger packet.
5. IP and TCP put the data in the socket's **receive queue**. It waits there until the application calls `recv()`.

On this lab's `veth` links, receive steps 1 and 2 don't happen: the sending side hands the packet straight to the receiving side's polling step.

**Why so many steps?** This lesson's own way of seeing it: the work belongs to three parties that never run at the same pace: the application, the kernel and the card. Almost every step above is either a waiting room between two of them or a way of doing the work for many packets at once. Keep that in mind and the names get easier. The socket buffers, the qdisc and the card's rings are waiting rooms. NAPI and GRO are batching. The rest of the lab asks the same two questions of each: what happens when this waiting room fills up, and what does the batching cost?

**Why ARP asks only when needed.** Step 4 looks like a detour, but Ethernet and IP addresses have nothing to do with each other, so something has to connect them. ARP's designer considered having every machine announce its address regularly, and rejected it. Most machines on a network never talk to each other, so the tables would fill with useless entries ([Request for Comments (RFC) 826](https://www.rfc-editor.org/rfc/rfc826.html)).

ARP therefore asks at the moment of first contact. The cost, by this lesson's own reasoning, is that the first packet to a new neighbor has to wait for the answer.

<details class="deeper"><summary>Going deeper: who described ARP</summary>

David C. Plummer described ARP in 1982 ([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)).

</details>

```mermaid
flowchart TD
  AppTX["Application send()"] --> SockTX["Socket send buffer (sk_wmem_queued)"]
  SockTX --> TCPTX["TCP + TSQ (tcp_limit_output_bytes)"]
  TCPTX --> IPTX["IP routing + neighbor (ARP)"]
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

Every socket has two buffers: one for data arriving, one for data leaving. Each has a size limit. The kernel has to know how much memory each connection holds, to stop remote machines and local programs from using too much ([Linux Journal, "Network Buffers and Memory Management"](https://www.linuxjournal.com/article/1312)).

The kernel keeps a running count of how full each one is, and `ss -tmi` prints those counts as `skmem:(r,rb,t,tb,f,w,o,bl,d)`.

The counts are bytes of kernel memory, not bytes of data. A packet costs more memory than the data it carries, because the kernel also stores bookkeeping with it. That full cost is called **`truesize`** (next section).

Each letter names one kernel counter. This lab reads five of them: `r` and `rb` (receiving), `w` and `t` (sending), and `d` (drops). The rest are listed so you can read a whole line.

- **`r` (`sk_rmem_alloc`)**: bytes currently allocated to packets waiting in the receive queue (measured in `truesize`, not payload bytes). Example: `r65024` means ~65 kilobytes (KB) of kernel memory are holding unread data.
- **`rb` (`sk_rcvbuf`)**: the receive buffer ceiling in bytes. When `r` reaches `rb`, TCP advertises a zero receive window (`win 0`) and UDP drops new datagrams.
- **`t` (`sk_wmem_alloc`)**: bytes of outgoing packets currently held by the qdisc and NIC driver waiting for transmit completion.
- **`tb` (`sk_sndbuf`)**: the send buffer ceiling in bytes.
- **`f` (`sk_forward_alloc`)**: pre-reserved kernel memory cached on this socket to avoid hitting the global page allocator on every packet.
- **`w` (`sk_wmem_queued`)**: bytes queued in TCP's send and retransmit queues (unsent data plus sent-but-unacknowledged data).
- **`o` (`sk_omem_alloc`)**: auxiliary option memory (such as socket filters or control messages).
- **`bl` (`sk_backlog.len`)**: bytes waiting in the socket's backlog queue because packets arrived while the user process held the socket lock.
- **`d` (`sk_drops`)**: packets dropped directly at the socket layer (for example, when `r` exceeds `rb`).

Linux sizes `rb` and `tb` on the fly, using two settings: `net.ipv4.tcp_rmem` (receive) and `net.ipv4.tcp_wmem` (send). Each holds three numbers in bytes: `min default max`. A new connection starts at the middle number. As `tcp-flow-control` showed, autotuning then grows `rb` up to the third number (`max`), so a fast connection can fill the path's Bandwidth-Delay Product (BDP).

**Why grow, rather than start big?** A single size can't suit every connection. A long, fast path needs megabytes of buffer or the sender keeps stopping to wait. A chat session needs almost nothing, and giving thousands of connections the large size could run the host out of memory. The Pittsburgh Supercomputing Center's tuning guide describes autotuning as the balance between the two (["Enabling High Performance Data Transfers"](https://www.psc.edu/research/networking/tcp-tune/)).

The third number still matters. Autotuning never goes past it, so a ceiling that is too low quietly caps the speed of a long path while every counter looks healthy.

<details class="deeper"><summary>Going deeper: where buffer autotuning came from</summary>

The Pittsburgh Supercomputing Center's guide traces the idea to an experimental version for NetBSD by Jeff Semke, developed further by Wu Feng's work and the Web100 project (["Enabling High Performance Data Transfers"](https://www.psc.edu/research/networking/tcp-tune/)).

</details>

<details class="deeper"><summary>Going deeper: from free buffer space to an advertised window</summary>

TCP does not advertise `rb - r` directly, because `rb` is measured in memory and the window is measured in payload bytes. The kernel has to guess how much payload fits in the free memory.

**Linux 6.8.** Since Linux 6.6 the guess is learned per socket: the free receive space is multiplied by a **scaling ratio** that TCP measures from arriving packets (`skb->len` divided by `skb->truesize`). A flow of full 1,448-byte segments that each pin 2,304 bytes (a NIC with 2 KB receive buffers) gets a ratio of about 0.63, so a 64 KB `rb` is advertised as roughly 40 KB of window. Older kernels used a fixed `net.ipv4.tcp_adv_win_scale` (default 1, meaning half the space) instead.

**Why drops still happen.** The ratio is an estimate. If segments arrive smaller, or in more fragmented buffers, than the estimate assumed, the data the peer is allowed to send costs more memory than `rb` has left. The kernel first tries to **collapse** the queue (copy data into tightly packed buffers, counted as `TcpExtTCPRcvCollapsed`), then **prunes** out-of-order data (`TcpExtPruneCalled`, `TcpExtOfoPruned`), and only then drops (`TcpExtTCPRcvQDrop`, and `d` in `skmem`).

**Global limits.** On top of each socket's `rb` and `tb`, `net.ipv4.tcp_mem` (three numbers, in 4 KB pages, not bytes) caps all TCP memory on the host. Past the middle number TCP enters **memory pressure** and stops growing buffers; past the third it refuses new allocations. `cat /proc/net/sockstat` shows the current total as `TCP: ... mem <pages>`.

</details>

### The `sk_buff` and `truesize`

Inside the kernel, every packet is held in a `struct sk_buff`, usually called an **skb**. Picture an envelope with spare room at the front. The kernel puts the data in first and leaves space ahead of it, so each layer can add its header in front without moving the data. Part 2 shows how.

Memory accounting uses **`skb->truesize`**, not payload length (`skb->len`). `truesize` equals the allocated buffer size plus `sizeof(struct sk_buff)` and `sizeof(struct skb_shared_info)`. In other words, it counts the envelope as well as the letter.

Why bother? Accounting by `truesize` stops a flood of tiny 1-byte packets from consuming gigabytes of kernel Random Access Memory (RAM) while pretending to use only a few kilobytes of payload.

---

## Part 1 — The socket and its buffers

**Why it exists.** Applications write and read data in bursts that rarely match the pace of the network. Socket buffers let the two run at their own speeds. `send()` returns at once as long as the send buffer has room. Arriving data waits safely in the receive buffer until `recv()` collects it.

**How it works.** On a TCP receiver, each arriving segment goes into the receive queue as an `sk_buff`, and its `truesize` is added to `r`. The room left is `rb - r`.

If the application stops calling `recv()`, `r` climbs until it reaches `rb`. TCP then tells the sender its receive window is zero: every Acknowledgment (ACK) it sends carries `win 0` (Request for Comments (RFC) 9293 §3.8.6). The sender must stop sending data. It only sends a small **window probe** now and then, to ask whether space has opened.

**Why does the receiver decide?** Only the receiver knows how much room it has. An early note on TCP describes the window in just those terms: a number, more or less the size of the free buffer, that tells the sender how much it may send ([RFC 813](https://www.rfc-editor.org/rfc/rfc813.html)). The RFC does not weigh the alternative of letting the sender guess; this lesson's own view is that a wrong guess would cost dropped data and a resend.

<details class="deeper"><summary>Going deeper: who wrote the early note on the window</summary>

David D. Clark's note on the TCP window is from 1982 ([RFC 813](https://www.rfc-editor.org/rfc/rfc813.html)).

</details>

**Why keep probing a closed window?** Suppose the receiver frees some space and says so, but that one message is lost. The receiver now waits for data, the sender waits for permission, and both could wait forever.

Probing makes sure that the reopening is noticed. The wait between probes should grow each time, so a long pause costs little. And as long as the probes are answered, the sender must keep the connection open, however long that takes ([RFC 9293 §3.8.6.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.6.1)).

This is why a hung application can leave a connection that looks established for hours and moves no data.

On the sender, unsent bytes pile up in `w` (`sk_wmem_queued`). When `w` hits `tb`, `send()` blocks: the application has to wait.

`server` currently starts with a cramped `net.ipv4.tcp_rmem` ceiling (`4096 65536 131072`, so 128 KB maximum). That ceiling caps `rb` even when a healthy application is reading fast.

```show
title: Slow reader fills server's socket receive buffer
text: Simulated. Run Task 1 to observe the same skmem counters live with ss -tmi.
simplifies: A few frames stand for about 2 MB of data; the 15 ms delay and the timing of the window probes are not to scale.
start:
  ports:
    server:eth1: {text: "r=0 / rb=65536", tone: ok}
    client:eth1: {text: "w=0", tone: ok}
simulate:
  - caption: client calls send() and pushes segments across r1 into server's receive queue. Each one adds its truesize to r on server.
    send:
      - {path: [client, r1, server], label: "TCP data", color: "#e8590c"}
    ports:
      server:eth1: {text: "r rising", tone: info}
  - caption: slowreader never calls recv(). server's sk_rmem_alloc (r) hits rb, the 64 KB starting size. A few segments already on their way arrive to a full buffer and are dropped (counted in d), and server answers with ACK win 0.
    send:
      - {path: [client, r1, server], label: "late segment", color: "#e8590c", drop: "r ≥ rb · counted in d"}
      - {path: [server, r1, client], label: "ACK win 0", color: "#c92a2a", at: 0.8}
    ports:
      server:eth1: {text: "r >= rb · win 0", tone: bad}
      client:eth1: {text: "w queued", tone: warn}
  - caption: client stops sending data. The rest waits in client's send buffer (w). Now and then client sends a tiny window probe to ask "any room yet?", and server answers win 0 again.
    send:
      - {path: [client, r1, server], label: "window probe", color: "#1c7ed6"}
      - {path: [server, r1, client], label: "win 0", color: "#c92a2a", at: 1}
  - caption: "Where it ends, in the run used to check this lab: server holds r62848 of rb65536 and dropped 7 segments (d7); client holds 244,491 bytes in w, 230,091 of them never sent. Nothing moves until slowreader reads. Task 1 shows these counters in ss."
    ports:
      server:eth1: {text: "r62848 · d7", tone: bad}
      client:eth1: {text: "w244491", tone: warn}
```

**Predict:** You start `slowreader` on `server` TCP port 7000 (it accepts a connection and never calls `recv()`) and send it 2 megabytes (MB) from `client`. Which `skmem` field will climb toward its ceiling on `server`? Which field will hold unsent bytes on `client`? And how do you expect `r` on `server` to compare with `Recv-Q`, the count of data bytes waiting to be read?

**Task 1.** Start `slowreader` on `server` port 7000, send 2 MB from `client`, and inspect `ss -tmi` on both hosts. Write the `Recv-Q` and the `r` that `server`'s port-7000 socket shows into `/root/answers/full-buffer`, `Recv-Q` first. Then raise `server`'s `net.ipv4.tcp_rmem` ceiling to 4 MB (`4096 131072 4194304`) so autotuning can grow `rb` for normal transfers.

First, start `slowreader` on `server` and check the starting buffer sizes:

```bash on:server
setsid nohup /usr/local/bin/slowreader 7000 >/dev/null 2>&1 </dev/null &
sysctl net.ipv4.tcp_rmem
```

| Part | What it does |
|---|---|
| `setsid nohup … &` | Runs the program in the background, detached from your terminal, so it keeps running after the paste finishes |
| `/usr/local/bin/slowreader 7000` | Listens on TCP port 7000, accepts connections, never reads |
| `>/dev/null 2>&1 </dev/null` | Throws away its output and gives it no input |
| `sysctl net.ipv4.tcp_rmem` | Prints the current `min default max`; expect `4096 65536 131072` |

Next, push 2 MB from `client` and read `client`'s `ss -tmi` entry:

```bash on:client
(head -c 2000000 /dev/zero | setsid nohup socat -u - TCP:192.168.2.10:7000 >/dev/null 2>&1 &)
sleep 3
ss -tnmi dst 192.168.2.10:7000
```

| Part | What it does |
|---|---|
| `head -c 2000000 /dev/zero` | Produces 2,000,000 zero bytes (2 MB) of test data |
| `socat -u - TCP:192.168.2.10:7000` | Copies its input (`-`) one way only (`-u`) into a TCP connection to `server` port 7000 |
| `( … &)` | Runs the whole sender in the background, so the next lines run straight away |
| `sleep 3` | Gives the buffers three seconds to fill |
| `ss -tnmi` | Lists sockets: `-t` TCP only, `-n` numbers instead of names, `-m` socket memory (`skmem`), `-i` internal TCP details |
| `dst 192.168.2.10:7000` | Only the socket whose far end is `server` port 7000 |

Then read `server`'s `ss -tmi` entry for source port 7000, and raise `tcp_rmem` on `server`:

```bash on:server
ss -tnmi sport = :7000
sysctl -w net.ipv4.tcp_rmem="4096 131072 4194304"
```

`sport = :7000` picks the socket whose own (source) port is 7000: `server`'s side of the connection. `sysctl -w` writes a new value. It applies to connections opened from now on.

Now write down what you measured. Find `Recv-Q` (the second column of the `ESTAB` line) and `r` (the first number inside `skmem:(…)`, without the letter) in `server`'s output, and type your answer line yourself, with your two numbers in place of `RECVQ` and `R`:

```text
mkdir -p /root/answers; echo "RECVQ R" > /root/answers/full-buffer
```

`mkdir -p` makes the folder if it isn't there yet, and `>` writes the line into the file. The check reads `ss` on `server` again and compares: the connection is still there, because `slowreader` never reads and `client` keeps waiting, so the two numbers stay put. Yours may differ from the run below.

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

How to read these two entries:

| Field | Meaning | `server` | `client` |
|---|---|---|---|
| `State` | `ESTAB`: the connection is established | `ESTAB` | `ESTAB` |
| `Recv-Q` | Data bytes received but not yet read by the application | `59968` | `0` |
| `Send-Q` | Data bytes still held on the sending side | `0` | `230091` |
| `Local` / `Peer Address:Port` | This end and the far end of the connection | `:7000` ↔ `:57776` | `:57776` ↔ `:7000` |
| `r` / `rb` | Receive memory in use / its ceiling | `62848` / `65536` | `0` / `131072` |
| `w` / `tb` | Send memory queued / its ceiling | `0` / `87040` | `244491` / `365568` |
| `t` | Send memory sitting in the qdisc or driver | `0` | `0` |
| `d` | Packets dropped at the socket | `7` | `0` |
| `rwnd_limited` | How long the sender was held back by the receiver's window, and the share of the connection's life | | `2963ms (98.9%)` |
| `notsent` | Bytes the application wrote that TCP hasn't sent yet | | `230091` |

**The receiver filled up.** `slowreader` never called `recv()`, so `server`'s `r` (`62848`) climbed until it was 96% of `rb` (`65536`). That ceiling is the 64 KB middle number of `tcp_rmem`: a new connection starts there, and a socket that is never read doesn't grow.

**A few segments were dropped first.** Segments already on their way arrived just as the buffer topped out. `server` dropped them (`d7` in the run above, `d4` in another: the count varies from run to run). Then it advertised `win 0`.

**The sender waited.** On `client`, `w` (`sk_wmem_queued`, `244491` bytes) held the unsent data (`notsent:230091`). `t` (`sk_wmem_alloc`) stayed at `0`, because nothing was sitting in the qdisc or NIC driver. `rwnd_limited` says the sender spent 98.9% of the connection's life waiting on `server`'s window.

**Memory is not the same as data.** Notice that `r` (`62848`) is larger than `Recv-Q` (`59968`). `Recv-Q` counts payload bytes, whereas `r` counts `sk_buff` `truesize`. The difference, 2,880 bytes, is the bookkeeping cost of the queued packets, about 5% on top of the data. Part 2 explains why it is that small here.

**The fix for normal transfers.** Raising `tcp_rmem` to `4096 131072 4194304` gives future connections room to autotune `rb` up to 4 MB.

> **Think about it:** Why did `server` drop a few segments (`d7` above) right as `r` reached `rb65536` even though TCP has flow control — and why did `d` then stop climbing once `client` received `win 0`?

---

```show
title: "Both ends' buffers while slowreader never reads"
text: "Step through ss -tm on both hosts during Task 1's 2 MB push: the receive buffer on server, the send buffer on client."
simplifies: "From a run of this lab; samples taken about a tenth of a second apart are cut to four steps, and ss's other skmem fields are left out."
scene: {type: table, from: "hostnet-linux-stack Task 1: ss -tnm on server (sport 7000) and client (lab run)"}
tables:
  "server, port 7000 (receiver)":
    columns: [field, means, value]
    rows:
      - [r, "bytes queued, not yet read", "0"]
      - [rb, receive buffer size, "65536"]
      - [d, segments dropped, "0"]
  "client (sender)":
    columns: [field, means, value]
    rows:
      - [Send-Q, bytes not yet acknowledged, "-"]
      - [w, send buffer in use, "-"]
simulate:
  - caption: "slowreader listens on port 7000 and never calls recv(). tcp_rmem's default gives each new connection a 64 KB receive buffer: rb65536, with nothing in it yet."
    mark: {"server, port 7000 (receiver)": {rb: info}}
  - caption: "client pushes 2 MB. Within half a second server's buffer is full: r62848 of rb65536, and Recv-Q holds 59968 bytes of data nobody reads. One late segment found no room: d1. server now advertises a window of 0."
    tables: {"server, port 7000 (receiver)": {set: [[r, "bytes queued, not yet read", "62848"], [d, segments dropped, "1"]]}}
    mark: {"server, port 7000 (receiver)": {r: bad, rb: null, d: warn}}
  - caption: "On client, TCP stops sending and keeps the rest: 230921 bytes wait in Send-Q, and the send buffer holds w248201."
    tables: {"client (sender)": {set: [[Send-Q, bytes not yet acknowledged, "230921"], [w, send buffer in use, "248201"]]}}
    mark: {"client (sender)": {Send-Q: warn, w: warn}}
  - caption: "Three seconds on, nothing has moved but d: 4 segments dropped, then 6 at the last look. r stays at 62848, and client's Send-Q at 232141. Nothing moves until slowreader reads, or Task 1 gives the receiver a bigger buffer."
    tables:
      "server, port 7000 (receiver)": {set: [[d, segments dropped, "6"]]}
      "client (sender)": {set: [[Send-Q, bytes not yet acknowledged, "232141"], [w, send buffer in use, "246541"]]}
    mark: {"server, port 7000 (receiver)": {r: bad, d: bad}}
```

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

**How it works.** Linux allocates one `struct sk_buff` whose buffer reserves empty **headroom** ahead of the data, and some **tailroom** after it. Four pointers mark out the buffer:

- **`head`**: start of the allocated linear buffer.
- **`data`**: start of the current layer's header or payload. Pushing a TCP, IP, or Ethernet header simply moves `data` backwards (`skb_push()`) into the headroom.
- **`tail`**: end of the current payload.
- **`end`**: end of the linear buffer, immediately followed by `struct skb_shared_info` (which holds pointers to nonlinear memory page fragments, `frags[]`, used for large payloads and scatter-gather DMA).

As the packet goes down from TCP to IP to Ethernet, each layer calls `skb_push()` to slide `data` backward and write its header in place, with zero payload copies. Large payloads ride in separate 4 KB memory pages attached to `skb_shared_info.frags[]`. The figure shows the headroom shrinking as each header is added.

**What was the alternative?** The Berkeley Software Distribution (BSD) version of Unix built packets from chains of small buffers, called mbufs.

With a chain, nobody has to know in advance how much space the headers will need: you just link in another piece. Linux chose one continuous buffer with space reserved at the front. The cost is a few wasted bytes to allow for the worst case. The gain is that with the data in one piece, many other operations are much faster ([Linux Journal, "Network Buffers and Memory Management"](https://www.linuxjournal.com/article/1312)). The page fragments mentioned above are the exception: large payloads stay outside that one piece.

```figure
type: stack
title: Inside an sk_buff linear buffer as headers are pushed down the transmit stack
layers:
  - {name: headroom, bytes: 32, note: "reserved space before data"}
  - {name: Ethernet, bytes: 14, note: "L2 header (neighbor)"}
  - {name: IPv4, bytes: 20, note: "L3 header (ip_output)"}
  - {name: TCP, bytes: 32, note: "L4 header + timestamps"}
  - {name: payload, bytes: 1448, note: "data → tail (MSS bytes)"}
  - {name: tailroom, bytes: 64, note: "tail → end"}
  - {name: skb_shared_info, bytes: 320, note: "frags[], refcount, GSO meta"}
hops:
  - {at: "TCP builds skb", values: {headroom: "66 B free", TCP: "32 B pushed", payload: "1448 B"}, drop: [Ethernet, IPv4]}
  - {at: "IP pushes header", values: {headroom: "46 B free", IPv4: "20 B pushed", TCP: "32 B", payload: "1448 B"}, drop: [Ethernet]}
  - {at: "Neighbor pushes L2", values: {headroom: "32 B free", Ethernet: "14 B pushed", IPv4: "20 B", TCP: "32 B", payload: "1448 B"}}
```

**What one packet costs.** Every `sk_buff` carries a **`truesize`** equal to the total kernel memory pinned by that buffer (linear buffer + `struct sk_buff` + `skb_shared_info` + any page fragments). The largest piece of data one TCP segment carries is the Maximum Segment Size (MSS), 1,448 bytes on this lab's links. With TCP Segmentation Offload (TSO) and Generic Segmentation Offload (GSO) turned off, as on `client` at the start, every 1,448-byte segment gets its own `sk_buff`.

How much memory each one pins depends on how it was built. A physical NIC driver that gives every received frame a 2 KB buffer produces a `truesize` of 2,048 + 256 (the `struct sk_buff` itself, rounded up to whole cache lines) = 2,304 bytes for 1,448 bytes of payload, about 60% overhead (`SKB_TRUESIZE()` in `include/linux/skbuff.h`).

On this lab's `veth` links the receiving TCP merges an arriving segment into the previous `sk_buff` in the queue where it can (`tcp_try_coalesce()`). That is one reason Part 1's `r` was only about 5% above `Recv-Q`.

**Fewer, bigger packets.** With GSO and TSO on, TCP packs several MSS-sized chunks into one **super-skb** (up to 64 KB) sharing one `struct sk_buff` header. The cutting into wire-sized segments happens later, at the driver or the NIC. That slashes per-packet CPU work and bookkeeping (see `tcp-segments-latency-offloads` for how captures see super-skbs).

**Why not simply send bigger packets?** Ethernet's 1,500-byte limit is old, and links have become a thousand times faster since. Larger "jumbo" frames exist, but a path across the Internet is only as good as its smallest link, so in practice everyone is held to 1,500 bytes.

The next best thing is to let the kernel pretend that packets are large for as long as possible ([LWN, "Generic receive offload"](https://lwn.net/Articles/358910/)).

TSO does this with help from the card. But a lot of TSO's savings have nothing to do with the hardware. They come from walking through the network stack once instead of many times, and software can do that too. GSO cuts the packet just before it enters the driver, as late as possible without rewriting every driver ([LWN, "GSO: Generic Segmentation Offload"](https://lwn.net/Articles/188489/)). The cost is one you'll see in this Part: a capture on the sending host no longer shows what is on the wire.

<details class="deeper"><summary>Going deeper: who wrote GSO</summary>

In June 2006, Herbert Xu pointed out that a lot of TSO's savings had nothing to do with the hardware, and posted the GSO patches ([LWN, "GSO: Generic Segmentation Offload"](https://lwn.net/Articles/188489/)).

</details>

```mermaid
flowchart LR
  subgraph NoGSO["GSO off: 4 separate sk_buffs"]
    S1["skb 1<br/>len 1448 B<br/>own sk_buff header"]
    S2["skb 2<br/>len 1448 B<br/>own sk_buff header"]
    S3["skb 3<br/>len 1448 B<br/>own sk_buff header"]
    S4["skb 4<br/>len 1448 B<br/>own sk_buff header"]
  end
  subgraph WithGSO["GSO on: 1 super-skb"]
    G1["1 sk_buff + page frags<br/>len 5792 B (4 x MSS)<br/>sliced late at driver/NIC"]
  end
```

<details class="deeper"><summary>Going deeper: skb_clone() for TCP retransmission</summary>

When TCP sends a segment, it must retain the data in its retransmission queue until an Acknowledgment (ACK) arrives, in case it has to send it again after a loss. Instead of duplicating the payload bytes, TCP calls `skb_clone()`. It allocates a fresh `struct sk_buff` header (~256 bytes) that points to the exact same linear buffer and `skb_shared_info` page fragments, bumping the reference count `dataref` by 1. The driver frees its clone on TX completion while TCP keeps the original until the peer's ACK arrives. If a retransmission is needed, TCP simply clones it again without touching the payload bytes.

</details>

**Predict:** On `client eth1`, GSO and TSO are currently `off`. When you turn `tx`, `tso`, and `gso` `on` and upload 15 Mbit/s to `server`, what packet lengths will `tcpdump` on `client eth1` show compared with `r1 eth2`?

**Task 2.** Verify that `client eth1` currently has TSO and GSO disabled, then enable checksum and segmentation offloads (`tx on tso on gso on`) and confirm super-skbs appear on `client eth1` during a short upload. Write the most common length in your capture into `/root/answers/gso-length`.

```bash on:client
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):'
ethtool -K eth1 tx on tso on gso on
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):'
```

| Part | What it does |
|---|---|
| `ethtool -k eth1` | Lower-case `-k`: shows the interface's offload settings |
| `grep -E '^(…):'` | Keeps only the three lines this task needs: checksum offload, TSO and GSO |
| `ethtool -K eth1 tx on tso on gso on` | Upper-case `-K`: changes them. `tx` is transmit checksum offload, `tso` and `gso` are the two segmentation offloads |

The first listing should show `tcp-segmentation-offload: off` and `generic-segmentation-offload: off`; the second shows them `on`.

Now run a 3-second upload while `tcpdump` saves what it sees on `client eth1` to a file, then count the packet lengths in that file:

```bash on:client
timeout 4 tcpdump -n -i eth1 -w /tmp/gso.pcap 'tcp dst port 5201 and greater 200' 2>/dev/null &
sleep 0.5
iperf3 -c 192.168.2.10 -b 15M -t 3 >/dev/null
wait
tcpdump -n -r /tmp/gso.pcap 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -5
```

| Part | What it does |
|---|---|
| `timeout 4 tcpdump` | Captures for 4 seconds, then stops |
| `-n -i eth1` | Skips name lookups (`-n`), listens on `eth1` (`-i`) |
| `-w /tmp/gso.pcap` | Writes the packets to a capture file instead of printing them, so you (and the check) can read them again later |
| `'tcp dst port 5201 and greater 200'` | Only TCP packets going to port 5201 (the `iperf3` server) that are 200 bytes or longer, which skips small control packets |
| `&` … `wait` | Runs the capture in the background, then waits for it to finish |
| `sleep 0.5` | Gives `tcpdump` half a second to start |
| `iperf3 -c 192.168.2.10 -b 15M -t 3` | Uploads to `server` (`-c`) at 15 Mbit/s (`-b`) for 3 seconds (`-t`); `>/dev/null` hides its report |
| `tcpdump -n -r /tmp/gso.pcap` | Reads (`-r`) the capture file and prints one line per packet |
| `grep -o 'length [0-9]*'` | Keeps only the `length` field of each line |
| `sort \| uniq -c \| sort -rn \| head -5` | Counts each distinct length and lists the five most common, most common first |

Then write down the length on the first line, the most common one. Type the line yourself, with your length in place of `LENGTH`:

```text
mkdir -p /root/answers; echo LENGTH > /root/answers/gso-length
```

The check reads `/tmp/gso.pcap` again: your length must be the most common one in it, and the file must hold packets longer than one 1,448-byte segment.

### What happened

Each output line is a count, then a length: how many captured packets carried that many bytes of TCP data. With `tso on` and `gso on`, `client`'s TCP layer builds multi-MSS super-skbs. Most lengths are whole multiples of the 1,448-byte MSS (`2896` is 2 × 1,448, `39096` is 27 × 1,448), but not all: `13784` below is 9 × 1,448 plus 752 bytes:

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
simplifies: Three frames stand for the 27 segments of one super-skb; the other lengths in the run are not drawn.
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
  - caption: "The result: the same data is one 39,096-byte packet where client builds it and 27 segments on the far link. client did the per-packet work once instead of 27 times. In the run used to check this lab, 105 of the captured packets on client eth1 had exactly this length."
```

Because `tcpdump` taps `AF_PACKET` *before* anything slices the super-skb into 1,500-byte Maximum Transmission Unit (MTU) frames, you see the super-skbs themselves.

A `veth` link doesn't slice them either: it hands the super-skb to `r1` whole, so `tcpdump` on `r1 eth1` shows the same lengths, and only `r1 eth2`, after `r1` forwards it, shows 1,448-byte segments. The exact lengths change from run to run. Each super-skb amortizes `struct sk_buff` allocation, routing lookup, and header construction across several segments at once.

<details class="deeper"><summary>Going deeper: why most super-skb lengths are multiples of the MSS, and some aren't</summary>

TCP decides how big a super-skb may be in whole segments. When the application writes, `tcp_sendmsg` fills skbs up to a *size goal*, and when it transmits, `tcp_tso_autosize()` picks how many MSS-sized segments one skb should carry: enough for about a millisecond of data at the connection's pacing rate (the rate shifted right by `sk_pacing_shift`, 10 by default, so 1/1,024 of a second), at least `tcp_min_tso_segs` (2 by default), at most the device's GSO maximum (64 KB). So a full super-skb is `MSS × segments`: `27512` is 19 × 1,448.

The exception is the end of the data TCP has. `tcp_mss_split_point()` sends what is ready: when the skb is the last one in the write queue, or the receive window ends inside it, the super-skb stops there, and its last segment can be shorter than an MSS.

This upload is limited to 15 Mbit/s by `iperf3 -b`, so the send queue often runs dry, and lengths such as `3648` (2 × 1,448 + 752) and `13784` (9 × 1,448 + 752) appear. The 752 most likely comes from the application: iperf3 writes 128 KB blocks by default, and 131,072 bytes is 90 segments of 1,448 plus 752.

In three runs measured for this lab, about 4 % to 27 % of `client`'s super-skbs were not whole multiples. On the wire, r1 cuts each one into 1,448-byte segments plus one short one, which is why short segments such as `752` show up in `r1 eth2`'s capture.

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
    why: "Per-packet work is amortized across the whole super-skb."
  - text: "Bandwidth on the wire, because fewer headers are sent"
    why: "Each segment still gets its own headers on the wire."
  - text: "Retransmissions, because super-skbs are never lost"
    why: "Loss still happens per segment on the wire."
```

## Part 3 — The transmit path: qdisc, BQL and TCP Small Queues

**Why it exists.** Once TCP hands an `sk_buff` to IP, the packet still has to wait its turn for the wire. Where it waits matters. The kernel's Active Queue Management (AQM) can only manage a queue it can see. If the network card's own transmit ring holds thousands of packets, the queue moves out of the kernel's sight, and you get severe bufferbloat (see `tcp-queues-ecn`).

Linux keeps the queue where it can see it with two byte-based brakes:

- **Byte Queue Limits (BQL)** at the driver boundary: how much may sit in the card's ring.
- **TCP Small Queues (TSQ)** at the socket boundary: how much one connection may have waiting below it.

**Why count bytes?** Network cards count the slots in their ring, and a slot can hold a tiny packet or a very large one. In the example that came with the BQL patches, one slot held anything from 64 bytes to 4 KB. No single number of slots can then be right: enough for small packets is far too much for large ones. This lesson adds that bytes are a fairer measure, because they translate into time on the wire.

The limit also adjusts itself, because the right value depends on how quickly a given host gets around to refilling the ring. The cost measured by the patches' author was 1 to 3 percent of CPU use and peak packet rate ([LWN, "bql: Byte Queue Limits"](https://lwn.net/Articles/469652/)).

**Why two brakes?** BQL only guards the card's ring. The packets it holds back simply pile up one level higher, in the qdisc. TSQ limits what each socket may have queued, wherever it is waiting. In its author's own test, a single connection no longer kept 3 MB waiting in the qdisc, and lost no speed ([LWN, "TCP small queues"](https://lwn.net/Articles/507065/)). The data doesn't disappear, of course. By this lesson's reasoning, it stays in the socket, where it delays only its own connection.

<details class="deeper"><summary>Going deeper: who built the two brakes</summary>

Tom Herbert posted the BQL patches in November 2011 ([LWN, "bql: Byte Queue Limits"](https://lwn.net/Articles/469652/)). Eric Dumazet's TSQ was merged for Linux 3.6 in 2012 ([LWN, "TCP small queues"](https://lwn.net/Articles/507065/)).

</details>

**How it works.** Every outgoing packet follows this pipeline:

```mermaid
flowchart TD
  A["TCP + TSQ check<br/>(tcp_limit_output_bytes)"] --> B["IP routing (ip_output)<br/>+ neighbor ARP cache"]
  B --> C["dev_queue_xmit()<br/>qdisc (tbf / fq_codel / noqueue)"]
  C --> D["BQL gate<br/>(inflight &lt; limit)"]
  D --> E["Driver TX ring + NIC DMA"]
  E --> F["TX completion IRQ<br/>free skb, release TSQ + BQL"]
```

1. **TCP Small Queues (`net.ipv4.tcp_limit_output_bytes`)**: caps how many bytes a single TCP socket may have outstanding in the local qdisc and driver combined (`sk_wmem_alloc`, the `t` field in `ss -tmi`). When a socket hits the limit (default 1 MB on Linux 6.8), TCP pauses sending new segments until TX completion frees earlier `sk_buff`s.
2. **Queuing discipline (`qdisc`)**: sits between IP and the driver.
   - Virtual `veth` interfaces default to `noqueue`: packets pass straight to the peer namespace, with no queue at all.
   - Attaching a shaping qdisc such as a Token Bucket Filter (TBF) creates a real software queue, where you can watch `backlog` bytes and `overlimits` rise in `tc -s qdisc`.
   - A token bucket sends only as fast as tokens arrive (here, 10 Mbit/s' worth); packets that find the bucket empty wait.
3. **Byte Queue Limits (BQL)**: on physical NIC drivers that implement BQL (such as `igb`, `ixgbe`, `e1000e`), the driver reports every byte enqueued (`netdev_tx_sent_queue`) and completed (`netdev_tx_completed_queue`).
   - Linux exposes `inflight`, `limit`, `limit_min`, `limit_max`, and `hold_time` under `/sys/class/net/<iface>/queues/tx-0/byte_queue_limits/`.
   - BQL keeps adjusting `limit` so the hardware ring holds just enough bytes to keep the NIC busy, without hiding a deep queue below the qdisc.
4. **Driver TX ring and TX completion**: the last step before the wire.
   - On physical hardware, the driver writes buffer addresses into the TX descriptor ring and rings a hardware doorbell.
   - After the NIC sends the frame via DMA, it raises a TX completion interrupt, so the driver can release the memory and free the `sk_buff`.
   - On `veth`, there is no hardware ring (`ethtool -g` returns `Not supported`) and BQL `limit`/`inflight` remain `0`.

<details class="deeper"><summary>Going deeper: how TSQ and BQL choose their limits</summary>

Both brakes adapt to the traffic. The sysctl and `sysfs` values are ceilings, not the working limits.

**TCP Small Queues.** In `tcp_small_queue_check()`, Linux 6.8 lets one socket keep the larger of two full packets (`2 × truesize`) or about one millisecond of data at its pacing rate (`sk_pacing_rate >> 10`) in the qdisc and driver. Unless the socket is paced (by the `fq` qdisc, or by TCP's own pacing), the result is also capped at `tcp_limit_output_bytes`.

At 10 Gbit/s one millisecond is about 1.25 MB, so the 1 MB ceiling matters only for very fast flows; at 15 Mbit/s the pacing term is only a few kilobytes, and the size of the packets themselves usually sets the limit. When a socket is throttled, TCP sets a flag and resumes sending from the transmit-completion path.

**Byte Queue Limits.** BQL is a small algorithm called Dynamic Queue Limits (`lib/dynamic_queue_limits.c`). On every transmit completion it asks two questions.

Did the NIC run out of work while packets were still waiting above it (**starved**)? Then `limit` grows. Has part of `limit` gone unused for `hold_time` (default 1,000 ms)? Then `limit` shrinks by the unused slack. The result is the smallest ring occupancy that keeps the link busy.

The actual value depends on link speed, interrupt and completion timing in the driver, and packet sizes, so read it from `byte_queue_limits/limit` on the host rather than assuming one; it is usually far less than a full transmit ring could hold.

**When small queues hurt.** A limit can also be too tight. A comment in the kernel's TSQ code warns that some drivers need a fair amount of queued data to reach full speed, and names Wi-Fi, which sends packets in large groups ([Linux 6.8, tcp_output.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_output.c)). The comment doesn't spell out why, but it is easy to picture: if too little is waiting when the next group is built, the group goes out half empty.

**Default qdiscs.** A physical multi-queue NIC gets an `mq` root with one child per hardware queue; each child is `net.core.default_qdisc` (`fq_codel` on most current distributions). Software devices such as `veth`, bridges and virtual LAN (VLAN) interfaces are created with `IFF_NO_QUEUE`, which is why they show `noqueue` until you attach a qdisc yourself.

</details>

**Predict:** Right now `client eth1` uses `qdisc noqueue` and `tcp_limit_output_bytes` is `1048576` (1 MB). Suppose you attach a 10 Mbit/s `tbf` qdisc (`limit 32kb`) on `client eth1`, lower `tcp_limit_output_bytes` to `131072` (128 KB), and run a 15 Mbit/s TCP upload. What will `tc -s qdisc show dev eth1` show for `overlimits` and `backlog`? And what will `byte_queue_limits/inflight` show, and why?

**Task 3.** Inspect `client eth1`'s default `qdisc`, `ethtool -g`, and `byte_queue_limits`. Then attach a 10 Mbit/s `tbf` qdisc (`burst 16kb limit 32kb`), tighten `tcp_limit_output_bytes` to `131072`, and watch the qdisc queue during a 15 Mbit/s TCP upload.

First, look at the transmit side on `client` as it starts:

```bash on:client
tc -s qdisc show dev eth1
ethtool -g eth1 2>&1 || true
head -v /sys/class/net/eth1/queues/tx-0/byte_queue_limits/*
sysctl net.ipv4.tcp_limit_output_bytes
```

| Command | What it shows |
|---|---|
| `tc -s qdisc show dev eth1` | The qdisc on `eth1`, with statistics (`-s`) |
| `ethtool -g eth1 2>&1 \|\| true` | The hardware ring sizes; on `veth` this prints an error, and `\|\| true` lets the block carry on |
| `head -v …/byte_queue_limits/*` | Every BQL file, each under a header with its name (`-v`) |
| `sysctl net.ipv4.tcp_limit_output_bytes` | The TSQ ceiling |

Then configure the 10 Mbit/s `tbf` qdisc and the 128 KB TSQ limit, and run a 5-second upload while sampling `tc -s qdisc`:

```bash on:client
tc qdisc replace dev eth1 root tbf rate 10mbit burst 16kb limit 32kb
sysctl -w net.ipv4.tcp_limit_output_bytes=131072
iperf3 -c 192.168.2.10 -b 15M -t 5 >/dev/null &
sleep 2
tc -s qdisc show dev eth1
wait
```

| Part | What it does |
|---|---|
| `tc qdisc replace dev eth1 root` | Puts a new qdisc at the root of `eth1`, replacing whatever was there |
| `tbf rate 10mbit` | A token bucket that lets 10 Mbit/s through |
| `burst 16kb` | The size of the bucket: how many bytes can go out at once when tokens have built up |
| `limit 32kb` | How many bytes may queue waiting for tokens; more than that is dropped |
| `sysctl -w … =131072` | Lowers the TSQ ceiling to 128 KB |
| `iperf3 … -t 5 … &` | A 5-second upload at 15 Mbit/s, in the background |
| `sleep 2`, then `tc -s qdisc show` | Samples the queue two seconds into the upload |

### What happened

Before the change, `client eth1` showed `qdisc noqueue`, `ethtool -g` returned `Not supported`, and `byte_queue_limits/limit` and `inflight` were `0`. Together these confirm that a `veth` pair has no hardware TX ring and does not use BQL.

After attaching `tbf`, the 15 Mbit/s sender outruns the 10 Mbit/s token bucket, so packets queue inside the qdisc instead of vanishing into a hardware ring:

```text
qdisc tbf 800e: root refcnt 9 rate 10Mbit burst 16Kb lat 13.1ms
 Sent 2414282 bytes 1605 pkt (dropped 0, overlimits 2374 requeues 0)
 backlog 6056b 2p requeues 0
```

Reading it line by line:

| Field | Meaning |
|---|---|
| `qdisc tbf 800e: root` | A `tbf` qdisc at the root of the interface; `800e:` is the handle `tc` gave it |
| `refcnt 9` | Internal bookkeeping; you can ignore it |
| `rate 10Mbit burst 16Kb` | The settings you gave |
| `lat 13.1ms` | The longest a packet can wait in this queue (explained below) |
| `Sent 2414282 bytes 1605 pkt` | Everything sent so far: about 2.4 MB in 1,605 packets |
| `dropped 0` | No packet was thrown away |
| `overlimits 2374` | How many times a packet found the bucket empty and had to wait |
| `requeues 0` | Stays `0` here |
| `backlog 6056b 2p` | Waiting in the queue right now: 6,056 bytes in 2 packets |

**The numbers fit the rate.** 2,414,282 bytes in two seconds is just under 10 Mbit/s, the `tbf` rate. Divided over 1,605 packets, that is about 1,500 bytes each: full-size frames.

**`overlimits` counts waiting, not loss.** It climbs every time a packet arrives when the token bucket is empty. It is a running total since the qdisc was attached, so its value depends on when you sample it (2,374 above, 1,146 two seconds into another run).

**`lat 13.1ms` is a ceiling, not a measurement.** It's the longest a packet can wait in this `tbf`: its 32 KB `limit` minus the 16 KB `burst`, sent at 10 Mbit/s. The sampled `backlog` of two packets (6,056 bytes in this run, 12,112 in another) is about 5 to 10 ms of data at 10 Mbit/s.

**Why the queue stays short.** Two limits hold it down. The `tbf` queue holds at most 32 KB. And TCP Small Queues lets the socket keep at most 128 KB in the qdisc and driver; at 15 Mbit/s its working limit is smaller still (see the fold above). Once the socket reaches its limit, TCP waits for a transmit completion to free an `sk_buff` before it sends more. That is the backpressure that keeps the local queue short.

```show
title: A token bucket makes the queue visible
text: Simulated. Task 3 on client eth1, tbf at 10 Mbit/s with a 32 KB limit, during a 15 Mbit/s upload.
simplifies: One frame stands for the whole stream; tokens and transmit completions are not drawn.
tables:
  "client: tc -s qdisc show dev eth1":
    columns: [qdisc, backlog, overlimits]
    rows:
      - [noqueue, "-", "-"]
simulate:
  - caption: With noqueue, packets go straight into the veth peer, so the table has no queue to show (the dashes). There's no hardware ring either, so BQL inflight stays 0 and there's nowhere to watch a queue.
    send: [{path: [client, r1], label: segment, color: "#e8590c"}]
  - caption: tbf hands out tokens at 10 Mbit/s. TCP sends faster, so arriving packets find the bucket empty and wait in the qdisc. backlog is what is waiting now; overlimits counts every time a packet had to wait.
    tables: {"client: tc -s qdisc show dev eth1": {set: [[tbf 10Mbit limit 32kb, "6056b 2p", "2374"]]}}
    ports: {client:eth1: {text: "backlog · waiting for tokens", tone: warn}}
  - caption: TCP Small Queues lets the socket keep at most 128 KB in the qdisc and driver (less at this rate). Until a transmit completion frees an skb, TCP sends nothing more, so the local queue stays short, at most 13.1 ms in this tbf.
    send: [{path: [client, r1, server], label: "10 Mbit/s", color: "#e8590c"}]
    ports: {client:eth1: {text: "TSQ backpressure", tone: info}}
  - caption: "The result: the queue now lives in the qdisc, where you can see it. Two packets (6,056 bytes, about 5 ms at 10 Mbit/s) wait, nothing is dropped, and data leaves at the tbf rate. Part 5 uses this same tbf to cause a drop."
    ports: {client:eth1: {text: "2p · dropped 0", tone: ok}}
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

**Why it exists.** At 10 Gbit/s, 1,500-byte frames arrive over 800,000 times per second. Suppose a physical NIC interrupted the CPU for every single frame. Interrupt handling could then use up the CPU before the application that reads the socket ever ran. This failure is called **receive livelock**. Where it starts depends on the CPU, the driver and the packet size, but the risk grows with the packet rate.

A system in livelock is not deadlocked, yet it makes no progress on any of its tasks, because interrupt work has absolute priority over everything else. The design had made sense when network adapters had little buffer memory: a packet not moved promptly into main memory might be lost ([Mogul and Ramakrishnan, 1996](https://www.usenix.org/legacy/publications/library/proceedings/sd96/mogul.html)).

<details class="deeper"><summary>Going deeper: where receive livelock and NAPI came from</summary>

**Receive livelock.** The name comes from the research literature. In 1996, Jeffrey Mogul of Digital Equipment Corporation (DEC) and K. K. Ramakrishnan of AT&T Bell Laboratories defined it as a system that is not deadlocked yet makes no progress on any of its tasks, because interrupt work has absolute priority over everything else. The design had made sense. When 4.2BSD was written in the early 1980s, network adapters had little buffer memory, so a packet not moved promptly into main memory might be lost; the authors add that this is still a problem with low-cost interfaces ([Mogul and Ramakrishnan, 1996](https://www.usenix.org/legacy/publications/library/proceedings/sd96/mogul.html)).

**NAPI.** Jamal Hadi Salim, Robert Olsson of Uppsala University and Alexey Kuznetsov described their work on the Linux side in 2001. They wanted Linux to be a strong network operating system, and for that it needed robustness "at any input rate" ([Salim, Olsson and Kuznetsov, 2001](https://www.usenix.org/legacy/publications/library/proceedings/als01/full_papers/jamal/jamal_html/index.html)).

</details>

**How it works.** Linux replaces one-interrupt-per-packet with **New API (NAPI)**: one interrupt to start, then polling until the work is done. It's like a mail carrier who rings the bell once and then hands over the whole stack of letters, instead of ringing for each one.

**Why not poll all the time?** Constant checking wastes the processor when the line is quiet, and checking rarely makes each packet wait. The hybrid takes the better half of each: on a quiet line an interrupt gives a quick reaction, and on a busy one polling keeps the work moving. Mogul and Ramakrishnan proposed this shape: poll only when an interrupt triggers it, and re-enable interrupts when no work is left.

It also changes where packets die under overload, and for the better. If the kernel can't keep up, packets are lost at the card's ring, before the kernel has touched them. It spends no effort on a packet it would have had to throw away later.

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

1. **DMA and hardware interrupt**: on a real NIC (including the Lima VM's `virtio` NIC), incoming frames are written via DMA into the Receive (RX) ring, and the card raises a hardware IRQ. The interrupt handler does almost nothing. It turns off further receive interrupts on that queue and schedules the device's NAPI poll on the `NET_RX` softirq.
2. **NAPI poll in `NET_RX` softirq**: the kernel collects packets in batches. Each device gets a turn of up to its weight (typically 64 packets), and the whole softirq run is capped at `net.core.netdev_budget` packets or `netdev_budget_usecs` microseconds. When the ring is empty, NAPI turns hardware interrupts back on.
3. **Scaling across cores**: multi-queue NICs use **Receive Side Scaling (RSS)**. The card hashes each flow's source and destination address and port, and sends each flow to its own hardware receive queue and CPU core. Single-queue NICs can use **Receive Packet Steering (RPS)**, which does the same hashing in software and steers `sk_buff`s into per-CPU backlog queues.
4. **GRO and socket enqueue**: before passing packets up to IP, **Generic Receive Offload (GRO)** merges back-to-back segments of the same TCP flow into one super-skb, cutting IP and TCP per-packet work dramatically.
5. **Reading `/proc/net/softnet_stat`**: one line per CPU core, in hexadecimal. The three columns operators check first are:
   - **Column 1 (`processed`)**: total packets processed by `NET_RX` on that CPU.
   - **Column 2 (`dropped`)**: packets dropped because that CPU's backlog queue (`netdev_max_backlog`) overflowed.
   - **Column 3 (`time_squeeze`)**: times the NAPI poll loop ran out of its packet or time budget before emptying the ring (a leading indicator of RX CPU saturation).

**What you can see from a container.** `/proc/interrupts` and `/proc/net/softnet_stat` are host-wide, shared with the whole Lima VM (see **What's real here**). `/proc/interrupts` shows the VM's real `virtio0-input.0` / `virtio0-output.0` NIC interrupts. Container `veth` traffic never raises one: `veth_xmit()` hands each `sk_buff` straight into the peer namespace's receive path.

**Why does a flow stay on one core?** Spreading every packet over all cores would balance the load better, but two packets of one connection could then overtake each other. Keeping a flow together avoids that reordering. The price is uneven load: one very large flow can fill a single core while the others are idle ([Scaling in the Linux Networking Stack](https://docs.kernel.org/networking/scaling.html)).

If one CPU's line in the statistics stands out from the rest, suspect this first. Adding cores won't make that one flow faster.

<details class="deeper"><summary>Going deeper: tuning netdev_budget and RPS</summary>

If `time_squeeze` (column 3 of `/proc/net/softnet_stat`) climbs steadily on a busy production Linux host, `NET_RX` is hitting its per-cycle limit before draining the ring. Operators raise `net.core.netdev_budget` (default 300 packets) and `net.core.netdev_budget_usecs` on the host OS — or spread flows across more cores with RSS (`ethtool -L`) or RPS (`/sys/class/net/<if>/queues/rx-0/rps_cpus`). In PYITE containers, `net.core.netdev_budget` is VM-wide and not writable from inside a container namespace, so we observe it without modifying VM-wide sysctls.

</details>

<details class="deeper"><summary>Going deeper: how a veth pair really delivers a packet</summary>

A `veth` has no interrupt to raise, so its transmit function hands the packet to the peer's receive path directly. Which path it uses depends on the peer's settings.

**GRO off (the default).** `veth_xmit()` calls `__netif_rx()`, which puts the `sk_buff` on the current CPU's **backlog queue**. The `NET_RX` softirq drains that queue with a built-in NAPI instance (`process_backlog`), at most `dev_weight` (64) packets per turn. The backlog holds at most `net.core.netdev_max_backlog` packets (1,000 on this VM); beyond that, packets are dropped and column 2 of `/proc/net/softnet_stat` counts them. On `veth`, that column is the receive-overload counter to watch.

**GRO on, or an eXpress Data Path (XDP) program attached.** The receiving `veth` turns on its own NAPI instance. `veth_xmit()` then places packets into a per-queue ring (`ptr_ring`, 256 entries) and schedules the peer's NAPI poll, which runs GRO before passing packets up. This is why turning on `gro` changes what `tcpdump` sees on `server eth1`.

**How GRO decides to merge.** Each new segment is compared with packets being held for the same flow (same addresses, ports and protocol). It is merged only if its sequence number continues exactly where the held packet ends, its TCP flags and options match, and the result stays under the GRO size limit (64 KB unless an administrator raises `gro_max_size`). A push (`PSH`) flag, a gap or a different option ends the merge. Held packets are flushed at the end of each NAPI poll, so GRO adds no timer delay on its own.

**Why so strict?** GRO had a predecessor, Large Receive Offload (LRO), which in Herbert Xu's words "merges everything in sight". It threw away differences between the headers of the packets it joined. That broke routers and bridges, which must pass packets on unchanged. GRO merges only when the original packets can be rebuilt exactly. It gives up some merging in return for being safe on a host that forwards, including one with virtual machines behind a bridge ([LWN, "Generic receive offload"](https://lwn.net/Articles/358910/)).

</details>

**Predict:** `server eth1` currently starts with `gro off`. When you enable `gro on` on `server eth1` and run a 3-second TCP upload from `client`, will `tcpdump` on `server eth1` show 1,448-byte segments or larger coalesced super-skbs — and why?

**Task 4.** Read `/proc/net/softnet_stat` (decoded to decimal) and the VM's network interrupts in `/proc/interrupts` on `server`. Then enable Generic Receive Offload (`gro on`) on `server eth1` and capture incoming TCP segment lengths during a short upload. Write the most common length in your capture into `/root/answers/gro-length`.

First, read `softnet_stat` and the `virtio` NIC interrupts on `server`, then turn on GRO:

```bash on:server
python3 -c 'for i,l in enumerate(open("/proc/net/softnet_stat")): c=l.split(); print(f"CPU{i}: processed={int(c[0],16)} dropped={int(c[1],16)} time_squeeze={int(c[2],16)}")'
grep -iE 'CPU|virtio0-(input|output)' /proc/interrupts
ethtool -K eth1 gro on
ethtool -k eth1 | grep '^generic-receive-offload:'
```

| Command | What it does |
|---|---|
| `python3 -c '…'` | Reads `softnet_stat` line by line (one line per CPU) and prints the first three columns converted from hexadecimal to decimal |
| `grep -iE 'CPU\|virtio0-(input\|output)' /proc/interrupts` | Keeps the header line (one column per CPU) and the VM NIC's receive (`input`) and transmit (`output`) interrupt lines |
| `ethtool -K eth1 gro on` | Turns GRO on for `server eth1` |
| `ethtool -k eth1 \| grep …` | Confirms it: `generic-receive-offload: on` |

Next, capture incoming TCP segments on `server eth1` while `client` sends a 3-second upload. This capture runs in the foreground for 8 seconds (`timeout 8`), so paste it, then start the upload on `client` straight away. The options are the same as in Task 2, and the file is `/tmp/gro.pcap` this time.

```bash on:server
timeout 8 tcpdump -n -i eth1 -w /tmp/gro.pcap 'tcp dst port 5201 and greater 200' 2>/dev/null
```

Run the upload from `client` (or click **TCP upload client → server (15 Mbit/s, 5 s)** in **Tests**):

```bash on:client
iperf3 -c 192.168.2.10 -b 15M -t 3 >/dev/null
```

When the capture on `server` has stopped, count its lengths:

```bash on:server
tcpdump -n -r /tmp/gro.pcap 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -5
```

Write the length on the first line, the most common one, in place of `LENGTH`:

```text
mkdir -p /root/answers; echo LENGTH > /root/answers/gro-length
```

As in Task 2, the check reads the capture file again: your length must be its most common one, and it must hold packets longer than one segment, which only GRO can make here.

### What happened

**`softnet_stat` counts the whole VM.** It shows one line per CPU of the Lima VM (12 on the VM used to check this lab; yours depends on how the VM was sized). `processed` counts run in the hundreds of thousands or more, with small `dropped` and `time_squeeze` counts. All three are running totals since the VM booted, for every lab that has run on it, not just this one. On the VM used to check this lab, `dropped` was 6 to 25 per CPU and `time_squeeze` 77 to 121 after several days of labs.

**Interrupts come from the VM's NIC, not the lab links.** `/proc/interrupts` shows the VM's `virtio0-input.0` (RX) and `virtio0-output.0` (TX) hardware interrupts on `CPU0`. Meanwhile, `client` → `server` traffic crossed `veth` pairs without firing a single hardware IRQ.

**GRO merged the segments.** With `gro on`, `server`'s capture shows coalesced super-skbs (mostly multiples of 1,448 bytes such as `2896`, `4344`, `5792`, `7240`), even though `r1` delivered 1,448-byte segments on the wire:

```text
    596 length 5792
     53 length 1448
     17 length 2896
      6 length 7240
      4 length 4344
```

GRO merged adjacent segments inside the `NET_RX` NAPI poll, *before* `AF_PACKET` (`tcpdump`), IP and TCP saw them. The most common length, `5792`, is four segments (4 × 1,448) in one packet, so IP and TCP handled one packet where four arrived. That is the per-packet receive work GRO saves.

```show
title: GRO merges segments before anyone sees them
text: Simulated. Task 4 with gro on on server eth1.
simplifies: Four frames stand for the whole upload; the less common lengths (2896, 7240, 4344) are not drawn.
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
  - caption: "tcpdump, IP and TCP all see one 5,792-byte packet instead of four, so per-packet receive work drops by four. The table shows the run used to check this lab: length is the packet size tcpdump saw, count how many packets had it. 596 were merged groups of four; 53 stayed single 1,448-byte segments."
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

**Why it exists.** "Packet loss" is a symptom, not a diagnosis. A packet can die in the sender's qdisc before it leaves the host. It can die at the receiver's link layer, in a full CPU backlog queue, or at a socket whose application stopped reading. Each place has its own fix, so checking the wrong counter wastes hours.

**How it works.** Each layer in the Linux stack keeps its own drop counter. Read them in order, and the first one that moves tells you where the packets died:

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

On a full Linux host with `tracefs` and `bpftrace` or `perf`, Linux 5.17+ also tags every `skb:kfree_skb` event with an `enum skb_drop_reason` (such as `SKB_DROP_REASON_QDISC_DROP` or `SKB_DROP_REASON_SOCKET_RCVBUFF`).

That says why the packet was dropped, not only where in the kernel it happened (the kernel still reports "unspecified" for drops nobody has labeled). Containerlab host nodes do not mount `tracefs` or ship `bpftrace`, so inside containers you diagnose drops directly from the four per-layer counters above.

**Why did the reasons come so late?** Dropping a packet is ordinary work for a kernel, and it can happen in very many places. For years, an administrator could at best learn the address in the kernel where a packet was freed, and then had to read the source code to guess what that meant. A change in Linux 5.17 lets the code that drops the packet state its reason.

At first only some TCP and UDP drops did so, and more were added in the versions after it ([LWN, "Better visibility into packet-dropping decisions"](https://lwn.net/Articles/885729/)). So an "unspecified" reason means only that nobody had labeled that spot yet.

<details class="deeper"><summary>Going deeper: who added drop reasons</summary>

The change in Linux 5.17 that lets the kernel state why it dropped a packet is Menglong Dong's ([LWN, "Better visibility into packet-dropping decisions"](https://lwn.net/Articles/885729/)).

</details>

**Why is nothing reported to the application?** UDP adds little more to IP than port numbers and a checksum, and leaves flow control and retransmission to the program that uses it ([RFC 1122 §4.1.1](https://www.rfc-editor.org/rfc/rfc1122.html#page-77)). That keeps it light, and it means that a full buffer is your problem to discover. The counters are often the only witness.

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

| Command | What it does |
|---|---|
| `iperf3 -c 192.168.2.10 -u -b 15M -t 2` | Sends UDP (`-u`) to `server` at 15 Mbit/s for 2 seconds. Its report shows how many datagrams were lost out of how many sent |
| `python3 -c '…'` | Opens a UDP socket and sends 250 datagrams of 1,000 bytes (`b"x"*1000`) to `server` port 9999 as fast as it can |

Inspect the TX qdisc drop counter and link counters on `client`:

```bash on:client
tc -s qdisc show dev eth1
ip -s -s link show eth1
```

`ip -s -s link` prints the interface's statistics; giving `-s` twice adds more detail, including the dropped counts.

Inspect the socket receive-buffer drop counter and link counters on `server`:

```bash on:server
nstat -az UdpRcvbufErrors TcpExtTCPRcvQDrop TcpExtTCPBacklogDrop
ip -s -s link show eth1
```

`nstat` prints the kernel's protocol counters. `-a` shows absolute totals (by default it shows only the change since you last ran it), `-z` includes counters that are zero, and the names after it pick which counters to show.

### What happened

The two drops show up at completely different layers.

**Drop 1: the TX qdisc on `client`.** `tc -s qdisc show dev eth1` reports non-zero `dropped` packets: 1,083 in the run used to check this lab. `iperf3` counted 880 of 2,589 datagrams lost in that run. The 15 Mbit/s UDP stream overflowed the 32 KB `tbf` queue while waiting for 10 Mbit/s tokens.

Unlike TCP, UDP has no congestion control, so nothing slowed the sender down. Notice that `ip -s -s link show eth1` on `client` still reports `TX dropped 0`: qdisc drops are counted at the qdisc, not the link driver. Those packets died inside `client` before ever reaching `r1`.

**Why 1,083 and not 880?** The qdisc counter is a running total since the `tbf` was attached in Task 3, and you read it after *both* bursts. Task 3's TCP upload dropped nothing. But the 250-datagram burst of drop 2 went through the same `tbf`, and it was dropped there too. 1,083 − 880 = 203 of those 250 died in `client`'s qdisc, so only about 47 reached `server`.

**Drop 2: the socket receive buffer on `server`.** `ip -s -s link show eth1` on `server` reports `RX dropped 0`: the link and IP layers delivered every arriving datagram cleanly. Yet `nstat -az UdpRcvbufErrors` jumps (43 drops in the run used to check this lab), because `udp-tiny-sink`'s receive buffer filled after the first few datagrams.

It asks for 4 KB (`SO_RCVBUF` 4096), and the kernel doubles that to leave room for bookkeeping. So `ss -uanm sport = :9999` (`-u` UDP sockets, `-a` all of them, `-n` numbers, `-m` memory) shows `rb8192` with `r9216` queued and `d43`. And UDP, unlike TCP, has no `win 0` flow control to tell the sender to pause.

**The numbers add up.** Of the 250 datagrams, 203 died in `client`'s qdisc and 43 at `server`'s socket. That leaves 4, which fits the few datagrams still sitting in the full buffer (`r9216`).

**The method.** Read the layer counters in order: link (`ip -s -s link`), qdisc (`tc -s qdisc`), CPU backlog (`/proc/net/softnet_stat`), and socket (`nstat`, `ss -tmi`). That separates a network problem from an application that is not reading its socket.

```show
title: Two drops, two layers, two counters
text: Simulated. Task 5's two experiments, with the counters from the run used to check this lab.
simplifies: A few frames stand for 2,589 and 250 datagrams; the order of drops within each burst is not shown.
tables:
  "drop counters":
    columns: [host, counter, value]
    rows:
      - [client, tc qdisc dropped, "0"]
      - [server, ip link RX dropped, "0"]
      - [server, UdpRcvbufErrors, "0"]
simulate:
  - caption: "Drop 1: a 15 Mbit/s UDP burst into client's 10 Mbit/s tbf. UDP has no congestion control, so the 32 KB queue overflows and the qdisc drops. iperf3 reports 880 of 2,589 datagrams lost. These packets never leave client."
    send: [{from: client, to: r1, label: UDP burst, color: "#e8590c", drop: "tbf limit · qdisc drop"}]
    tables: {"drop counters": {set: [[client, tc qdisc dropped, "880"]]}}
  - caption: "Drop 2: 250 datagrams to UDP port 9999. Task 3's tbf is still on client eth1, so 203 of them die there too (the counter reaches 1,083). The 47 that get through cross r1 and reach server; server's link counts no drops."
    send:
      - {from: client, to: r1, label: "UDP · port 9999", color: "#e8590c", drop: "tbf limit · qdisc drop"}
      - {path: [client, r1, server], label: "UDP · dst port 9999", color: "#e8590c", at: 0.3}
    tables: {"drop counters": {set: [[client, tc qdisc dropped, "1083"]]}}
  - caption: udp-tiny-sink never reads, so its buffer (rb8192, double the 4 KB it asked for) fills after a few datagrams. The other 43 die at the socket. UDP has no window to tell client to stop.
    tables: {"drop counters": {set: [[server, UdpRcvbufErrors, "43"]]}}
    ports: {server:eth1: {text: "link fine · socket full", tone: bad}}
  - caption: "The result: one counter moved on each host, and server's link counter stayed at 0. The qdisc counter on client means the sender outran its own shaper; UdpRcvbufErrors on server means the application isn't reading. Same symptom, loss, with two different fixes."
```

```show
title: "Task 5's drop counters, layer by layer"
text: "Step through Task 5's two bursts: the counter at each layer of client and server, read after each one."
simplifies: "Counters from the run used to check this lab, as this README gives them; the CPU backlog column of /proc/net/softnet_stat is left out."
scene: {type: table, from: "hostnet-linux-stack Task 5: tc -s qdisc, ip -s -s link, nstat, iperf3 (this lab's run)"}
tables:
  "where packets died":
    columns: [counter, host, layer, value]
    rows:
      - ["qdisc dropped (tc -s)", client, "qdisc (tbf, 10 Mbit/s)", "0"]
      - ["TX dropped (ip -s -s)", client, link (eth1), "0"]
      - ["RX dropped (ip -s -s)", server, link (eth1), "0"]
      - [UdpRcvbufErrors (nstat), server, "socket (port 9999)", "0"]
simulate:
  - caption: "Before the bursts every counter is 0. Task 3's tbf is on client's eth1: 10 Mbit/s, with a 32 KB queue."
  - caption: "Burst 1: iperf3 sends UDP at 15 Mbit/s for 2 seconds. UDP has no congestion control, so the queue overflows: iperf3 reports 880 of 2,589 datagrams lost. They died in client's qdisc; the link counter stays 0, because qdisc drops are counted at the qdisc."
    tables: {"where packets died": {set: [["qdisc dropped (tc -s)", client, "qdisc (tbf, 10 Mbit/s)", "880"]]}}
    mark: {"where packets died": {"qdisc dropped (tc -s)": bad, "TX dropped (ip -s -s)": ok}}
  - caption: "Burst 2: 250 datagrams to server's port 9999, through the same tbf. 203 more die in client's qdisc, so its counter reads 1,083. About 47 reach server, and server's link drops none of them."
    tables: {"where packets died": {set: [["qdisc dropped (tc -s)", client, "qdisc (tbf, 10 Mbit/s)", "1083"]]}}
  - caption: "udp-tiny-sink never reads, and its buffer (rb8192) fills after a few datagrams. 43 die at the socket: UdpRcvbufErrors moves, the link counter doesn't. Same symptom, loss, at two layers with two different fixes: the sender's shaper, and an application that isn't reading."
    tables: {"where packets died": {set: [[UdpRcvbufErrors (nstat), server, "socket (port 9999)", "43"]]}}
    mark: {"where packets died": {UdpRcvbufErrors (nstat): bad, "RX dropped (ip -s -s)": ok}}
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

## Summary

You traced packets from an application's send call down to the interface and back up to the receiving socket. Along the way you filled a receive buffer, captured super-skbs on both hosts, built a visible queue, and caused two drops at two different layers.

- The path through a host is a series of waiting rooms (socket buffers, the qdisc, the card's rings) and ways of doing the work for many packets at once (NAPI, GRO, GSO).
- Socket memory is counted in truesize, which includes the kernel's bookkeeping. That is why the memory in use on the server was larger than the data waiting in its receive queue.
- When an application stops reading, TCP advertises a zero window, and the unsent data piles up in the sender's send buffer.
- With segmentation offload on, TCP builds one large super-skb, and the cut into wire-sized segments comes later. A capture on the sending host therefore shows packets larger than the wire carries.
- Byte Queue Limits hold down the queue in the card's ring, and TCP Small Queues hold down what one socket may have waiting below it. Both keep the queue where the kernel can manage it.
- NAPI takes one interrupt to start and then polls until the ring is empty, which avoids receive livelock. GRO merges segments during that poll, before IP and TCP see them.
- Each layer keeps its own drop counter: link, qdisc, per-CPU backlog and socket. Reading them in order separates a network problem from an application that isn't reading its socket.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Socket buffer (send or receive) | Memory that holds one connection's data until the network or the application takes it | Part 1 |
| Window probe | A small segment the sender uses to ask whether a zero window has opened | Part 1 |
| sk_buff (skb) | The kernel's container for one packet | Part 2 |
| truesize | The full kernel memory one packet pins, bookkeeping included | Part 2 |
| Super-skb | One sk_buff that carries several segments' worth of data under one set of headers | Part 2 |
| Queuing discipline (qdisc) | The kernel's software queue in front of an interface | Part 3 |
| Byte Queue Limits (BQL) | A self-adjusting limit on the bytes waiting in the card's transmit ring | Part 3 |
| TCP Small Queues (TSQ) | A limit on the bytes one socket may have waiting in the qdisc and driver | Part 3 |
| Receive livelock | A system so busy with interrupts that it makes no progress on anything else | Part 4 |
| New API (NAPI) | One interrupt to start, then polling until no packets are left | Part 4 |
| Generic Receive Offload (GRO) | Merging back-to-back segments of one flow into one packet on arrival | Part 4 |
| Per-CPU backlog | The queue of received packets each processor keeps; overflow shows in the dropped column | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-linux-stack
```

## Further consideration

1. **BQL and AQM together:** If a 10 Gbit/s server NIC has a 4,096-descriptor TX ring and BQL is disabled, why does enabling `fq_codel` on the qdisc fail to prevent bufferbloat for latency-sensitive flows?
2. **`truesize` under small-packet attacks:** An attacker opens a TCP connection and sends 1-byte segments to a slow reader. How does accounting `sk_rmem_alloc` in `truesize` instead of payload `len` protect the host's RAM, and what happens to the advertised receive window?
3. **RX CPU saturation:** On a production Linux box, `ip -s -s link` shows `RX dropped 0`, `nstat` shows zero socket drops, yet application tail latency spikes and column 3 (`time_squeeze`) of `/proc/net/softnet_stat` climbs on CPU 0 while CPUs 1–7 sit idle. Which layer is the bottleneck, and what are your two fixes (hardware vs software)?
4. **TCP Small Queues versus BDP:** What happens to single-flow throughput on a high-BDP path (say 10 Gbit/s, 50 ms Round-Trip Time (RTT)) if an operator sets `net.ipv4.tcp_limit_output_bytes` too low (for example, 16 KB)?

## Reference

- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_rmem`, `tcp_wmem` and `tcp_limit_output_bytes` (Parts 1 and 3); `tcp_min_tso_segs` (TSO autosizing since 3.12, default 2) (Part 2)
- [`net/core/sock.c`](https://github.com/torvalds/linux/blob/master/net/core/sock.c) (`sk_pacing_shift` 10); [iperf3(1)](https://github.com/esnet/iperf/blob/master/src/iperf3.1) (`-l`: 128 KB default buffer for TCP) (Part 2)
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
- [RFC 9293 §3.8.6](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.6): TCP receive window and zero-window flow control (Part 1)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-t`, `-n`, `-m`, `-i`, `-u`, `-a`, the `dst`/`sport` filters and the `skmem` field definitions (Parts 1 and 5)
- [tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html): Token Bucket Filter `rate`, `burst`, `limit`, latency and drop counters (Parts 3 and 5)
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): `-s` given twice for more statistics; [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-a` absolute values, `-z` zero counters (Part 5)
- [socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html): `SO_RCVBUF`, "the kernel doubles this value" (Part 5)
- [ethtool(8)](https://man7.org/linux/man-pages/man8/ethtool.8.html): `-k`/`-K` offloads, `-g` ring parameters and `-l` channels (Parts 2, 3 and 4)
- D. C. Plummer, ["An Ethernet Address Resolution Protocol"](https://www.rfc-editor.org/rfc/rfc826.html), RFC 826, November 1982: why ARP asks on demand, and its author (Concepts and its Going deeper)
- A. Cox, ["Network Buffers and Memory Management"](https://www.linuxjournal.com/article/1312), Linux Journal, October 1996: why memory is counted per connection, one linear buffer instead of BSD's mbuf chains (Introduction, Concepts, Part 2)
- Pittsburgh Supercomputing Center, ["Enabling High Performance Data Transfers"](https://www.psc.edu/research/networking/tcp-tune/): why buffers are autotuned, and where the idea came from (Concepts and its Going deeper)
- D. D. Clark, ["Window and Acknowledgement Strategy in TCP"](https://www.rfc-editor.org/rfc/rfc813.html), RFC 813, July 1982: what the window is for (Part 1)
- [RFC 9293 §3.8.6.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.6.1): why a zero window is probed (Part 1)
- H. Xu, ["GSO: Generic Segmentation Offload"](https://lwn.net/Articles/188489/), patch posting on LWN.net, June 2006: segmentation in software, as late as possible (Part 2)
- J. Corbet, ["JLS2009: Generic receive offload"](https://lwn.net/Articles/358910/), LWN.net, October 2009: the 1,500-byte limit, LRO's flaws, GRO's strict rules (Parts 2 and 4)
- T. Herbert, ["bql: Byte Queue Limits"](https://lwn.net/Articles/469652/), patch posting on LWN.net, November 2011: why bytes, why the limit adjusts itself, the measured overhead (Part 3)
- J. Corbet, ["TCP small queues"](https://lwn.net/Articles/507065/), LWN.net, July 2012: Eric Dumazet's per-socket limit (Part 3)
- J. C. Mogul, K. K. Ramakrishnan, ["Eliminating Receive Livelock in an Interrupt-Driven Kernel"](https://www.usenix.org/legacy/publications/library/proceedings/sd96/mogul.html), USENIX, 1996: receive livelock, interrupts combined with polling (Part 4)
- J. H. Salim, R. Olsson and A. Kuznetsov, ["Beyond Softnet"](https://www.usenix.org/legacy/publications/library/proceedings/als01/full_papers/jamal/jamal_html/index.html), 5th Annual Linux Showcase & Conference, 2001: the authors and their goals (Part 4, Going deeper)
- J. Corbet, ["Better visibility into packet-dropping decisions"](https://lwn.net/Articles/885729/), LWN.net, February 2022: drop reasons in Linux 5.17 (Part 5)
- [RFC 1122 §4.1.1](https://www.rfc-editor.org/rfc/rfc1122.html#page-77): what UDP leaves to the application (Part 5)
