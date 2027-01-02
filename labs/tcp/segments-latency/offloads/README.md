# Offloads: why captures show 64 KB segments

## Introduction

**The problem.** In `tcp-segments-latency-pmtud` and `tcp-segments-latency-mss-clamping` you saw that every segment
crossing our 1,400-byte tunnel carries at most 1,348 bytes of payload (see `tcp-primer` for the
overview). Yet captures taken on modern Linux hosts can show segments of 6,740 bytes, or even
65,000 bytes. Nothing is broken. You are seeing **segmentation offloads**.

**Where it came from.** The problem behind offloads is the work a kernel does for every packet;
*Why modern kernels slice segments as late as possible* explains it, and a fold there tells when
Linux got its software versions of the idea.

**Where this lab fits.** This is the fourth of five labs in the segments and latency series. It
follows `tcp-segments-latency-nagle` and comes before `tcp-segments-latency-keepalives`.

## Before you start

- `tcp-segments-latency-pmtud`: the Maximum Segment Size (MSS) and the path Maximum Transmission Unit (MTU); here, 1,348 bytes of data per segment.

## Scenario

A colleague sends you a capture from a server and asks why it's sending 6,740-byte packets on a
1,500-byte Ethernet. "Isn't that impossible? Is the network card broken?" In this lab you produce the
same capture, and see where in the stack the big packets exist and where they don't.

## Concepts for this lab

### Why modern kernels slice segments as late as possible

The problem is per-packet work. At 10 Gbit/s, 1,500-byte Ethernet frames arrive at over
**800,000 packets per second**. For every single 1,448-byte segment, the kernel walks the full
Transmission Control Protocol (TCP) and Internet Protocol (IP) stack, builds headers and computes
checksums. That burns a lot of processor time.

The fix is to work on one big piece and cut it up at the last moment. Modern Linux does that with
three offloads, which you can switch per interface with ethtool -K. This series switched them off,
so that earlier captures matched the wire.

- **TCP Segmentation Offload (TSO), on send.** TCP builds one large "super-segment", up to 64
  kilobytes (KB), with one TCP/IP header. It passes that down to the Network Interface Card (NIC).
  Right before the wire, the NIC hardware slices it into MSS-sized frames. It advances each
  segment's sequence number, increments the IP ID and computes each checksum. TSO needs transmit
  checksum offload (`tx-checksumming`) turned on too.
- **Generic Segmentation Offload (GSO), on send.** This is the software fallback when a NIC (or a
  virtual Ethernet pair) has no hardware TSO. The kernel still carries one super-segment through
  TCP, routing and filtering. It slices it into MSS-sized packets right before handing it to the
  driver.
- **Generic Receive Offload (GRO), on receive.** The mirror image. Contiguous segments of the same
  TCP flow arrive from the wire, and the driver layer glues them into one large super-segment
  before passing it up to TCP. That cuts the receiver's processor cost a lot.

<details class="deeper"><summary>Going deeper: when Linux got GSO and GRO</summary>

**GSO, 2006.** Herbert Xu proposed GSO for Linux in June 2006. He noted that many people had already
observed where much of TSO's saving comes from ([Xu, June 2006](https://lwn.net/Articles/188489/)).

**GRO** arrived in Linux 2.6.29 ([Corbet, 2009](https://lwn.net/Articles/358910/)).

</details>

```show
title: One super-segment, five frames
text: Simulated. Step through client's stack handing one large segment to the driver, and the cut.
tables:
  "client: one write of 6,740 bytes":
    columns: [layer, what it handles]
    rows:
      - [TCP, "-"]
      - [GSO / TSO, "-"]
      - [wire, "-"]
simulate:
  - caption: With offloads on, client's TCP builds one 6,740-byte super-segment with a single TCP and IP header, five MSS worth of data. Routing and filtering handle it once, not five times.
    tables: {"client: one write of 6,740 bytes": {set: [[TCP, "1 segment, 6,740 B"]]}}
    ports: {client:eth1: {text: "1 × 6740", tone: info}}
  - caption: Just before the driver, GSO (or the card's TSO) cuts it into 1,348-byte segments, copying the header onto each, advancing the sequence number and filling in each checksum.
    tables: {"client: one write of 6,740 bytes": {set: [[GSO / TSO, "cut into 5 × 1,348 B"]]}}
  - caption: Five normal segments cross the LAN and the tunnel. No router ever sees anything bigger than the MTU.
    send:
      - {path: [client, r1, r2, server], label: "5 × 1348 B", color: "#e8590c"}
    ports: {client:eth1: {text: "5 × 1348", tone: ok}}
    tables: {"client: one write of 6,740 bytes": {set: [[wire, "5 frames, 1,348 B of data each"]]}}
```

**Why do it in software too?** Much of TSO's saving comes from walking the network stack once for a
big piece instead of once per packet. The same saving needs no hardware if the piece is cut up as
late as possible ([Xu, June 2006](https://lwn.net/Articles/188489/)).

**Why GRO is so strict.** Its predecessor, Large Receive Offload (LRO), merged nearly everything it
saw and lost the differences between packet headers. That breaks a router or a bridge, which should
pass packets on unchanged. GRO merges only when almost every header field matches, so the original
packets can be rebuilt exactly. The cost is fewer merges ([Corbet,
2009](https://lwn.net/Articles/358910/)).

<details class="deeper"><summary>Going deeper: how big a super-segment Linux builds, and BIG TCP</summary>

Linux doesn't always build the biggest super-segment it can. A 64 KB burst leaving at once would
undo pacing and fill queues. So `tcp_tso_autosize()` sizes each super-segment to about **1 ms of
data at the connection's current pacing rate** (the `sk_pacing_shift` of 10 means 1/1024 s). It
never uses fewer than `net.ipv4.tcp_min_tso_segs` (2) segments. A slow or young connection
therefore builds 2- or 3-segment super-segments, and a fast one goes up to the 64 KB limit.

Since Linux 5.18, connections between very close hosts get a bonus on top: those with a minimum
round-trip time (RTT) of about a millisecond or less. `net.ipv4.tcp_tso_rtt_log` sets it, so they
use bigger super-segments and less processor time.

The 64 KB ceiling itself comes from the 16-bit IP total-length field. The feature called `BIG TCP`
lifts it inside the host (Linux 5.19 for IPv6, 6.3 for IPv4). For IPv6 it uses the jumbogram of
Request for Comments (RFC) 2675: the 16-bit payload length is zero and a hop-by-hop header carries
the real 32-bit length ([LWN, 2022](https://lwn.net/Articles/884104/)).

Many drivers need changes to handle such packets, so what a host gains depends on its driver,
network card and link speed. The patch series' example sets 185,000 bytes. You'd enable it with the
interface's `gso_max_size` and `gro_max_size`
([ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html)). Captures on such hosts can
show packets far larger than 64 KB.

</details>

<details class="deeper"><summary>Going deeper: what GRO will and won't merge</summary>

GRO is careful to be reversible: a merged super-segment must be splittable back into exactly the
packets that arrived, so that forwarding it is safe. Linux's `tcp_gro_receive()` only merges a
segment into the one being built if it belongs to the same flow, follows on contiguously in sequence
numbers, and has identical TCP options and flags (apart from the last segment's `PSH` or `FIN`).
Anything else flushes the super-segment up the stack: a gap from a loss, a different timestamp
value, or a segment with a different size in the middle.

GRO also flushes at the end of each batch the driver hands over (one poll of the driver's New API
(NAPI) loop). So it adds no delay waiting for more packets.

</details>

### Where `tcpdump` taps the stack

Linux's packet capture hook (`AF_PACKET`, used by `tcpdump` and Wireshark) sits **between the
kernel's network stack and the NIC driver**:

- **On send:** `tcpdump` sees packets *before* TSO/GSO slices them. It also sees them before
  transmit checksum offload fills in the TCP checksum, which is why host captures flag outgoing
  checksums as "bad".
- **On receive:** `tcpdump` sees packets *after* GRO has already glued them together.

Only a capture taken on a router, switch span port, or host with offloads turned off shows true
on-the-wire segment sizes.

```show
title: Where tcpdump taps the stack
text: Step down client's send path and see what a capture at each point counted in Task 1.
simplifies: The layers are drawn as one outline; qdiscs and the veth peer are left out. The counts are one run's; the mix of super-segment sizes changes every run.
scene:
  type: tree
  from: "tcp-segments-latency-offloads Task 1, tcpdump on client eth1 and r1 eth2 (README output)"
  nodes:
    - {id: app, label: "socat: 3 MB upload"}
    - {id: tcp, parent: app, label: TCP (MSS 1348)}
    - {id: tap, parent: tcp, label: capture tap (AF_PACKET)}
    - {id: gso, parent: tap, label: cut to packets (GSO/TSO)}
    - {id: drv, parent: gso, label: eth1 driver}
    - {id: wire, parent: drv, label: "wire, r1 eth2"}
simulate:
  - caption: With TSO and GSO on, TCP hands down super-segments, several MSS long.
    mark: {tcp: {text: "big chunks, several MSS", tone: info}}
  - caption: tcpdump taps above the cut, so client's capture counts only multiples of 1,348 bytes.
    mark: {tap: {text: "500 × 2696, 169 × 4044", tone: warn}}
  - caption: The super-segments are cut at the very bottom of the stack, after the tap.
    mark: {gso: {text: cut to 1348 B, tone: info}}
  - caption: On the wire every data packet is one MSS. r1's eth2 counted 2,222 packets of 1,348 bytes and a short tail.
    mark: {wire: {text: "2222 × 1348, 2 × 316", tone: ok}}
```

## Cutting segments late

Think of a parcel depot: the van leaves with one sealed crate, and the last-mile courier splits it
into the individual parcels that actually reach the door.

```mermaid
flowchart TD
  A["TCP: one 6,740-byte segment"] --> B["tcpdump on the sender<br/>sees 6,740"]
  B --> C["network card (TSO)<br/>cuts it into 5 x 1,348"]
  C --> D["the wire, and r1:<br/>5 segments of 1,348"]
```

This series turned offloads off on `client` and `server`, so every capture so far showed one
segment per packet. `server` also runs a sink on TCP 9000 that reads anything you send it. Check
`client`'s starting point:

```bash on:client
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload|generic-receive-offload):'
```

```text
tx-checksumming: off
tcp-segmentation-offload: off
generic-segmentation-offload: off
generic-receive-offload: off
```

Run the upload capture from Task 1 below *before* the `ethtool -K` line, and `client`'s capture
reads like the wire: `2240 length 1348` and a handful of odd sizes, no multiples.

**Predict:** you turn segmentation offload on and upload 3 megabytes (MB). Will `client`'s capture
show one packet size or many, and what will all its sizes have in common? Will `r1` count more,
fewer or the same number of 1,348-byte segments as before?

**Task 1.** Turn on checksum and segmentation offload on `client` (TSO needs both), then capture an
upload, counting each packet length:

```bash on:client
ethtool -K eth1 tx on tso on gso on
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):'
timeout 8 tcpdump -l -n -i eth1 'tcp dst port 9000 and greater 200' 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -5 &
sleep 0.5; head -c 3000000 /dev/zero | socat -u - TCP:192.168.2.10:9000; wait
```

Now start this capture on `r1`; it counts for 20 seconds, so run the `client` block again within
that time:

```bash on:r1
timeout 20 tcpdump -l -n -i eth2 'tcp dst port 9000' 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -3
```

The `timeout` matters: it stops only `tcpdump`, so the rest of the pipeline gets to sort and print
its counts. Stopping the whole pipeline with Ctrl-C or `kill` would stop `sort` too, before it
prints anything.

The `ethtool -K` line itself prints what the driver accepted:

```text
Actual changes:
tx-checksum-ipv4: off [requested on]
tx-checksum-ip-generic: on
tx-checksum-ipv6: off [requested on]
tx-generic-segmentation: on
tx-tcp-segmentation: on
...
```

`tx on` asks for every kind of transmit checksum offload; a virtual Ethernet (veth) interface can
only do the protocol-independent kind (`tx-checksum-ip-generic`), so the IPv4- and IPv6-specific
ones stay `off [requested on]`. One kind is enough for `tx-checksumming: on`, and that is what TSO
needs.

```show
title: "Task 1: one upload, three views"
text: Simulated, Task 1. Counts from one run of this lab; the mix of super-segment sizes changes every run.
tables:
  "packets per length":
    columns: [where, what tcpdump counted]
    rows:
      - [client before, "2240 × 1348"]
      - [client after, "-"]
      - [r1 eth2 after, "-"]
start:
  ports: {client:eth1: {text: "TSO/GSO off", tone: muted}}
simulate:
  - caption: "Before Task 1, client's TCP segments are cut before tcpdump's tap, so its capture matches the wire: 1,348 bytes of data per packet."
    send:
      - {path: [client, r1, r2, server], label: "1348 B", color: "#e8590c"}
  - caption: "ethtool -K eth1 tx on tso on gso on. Now client hands the driver super-segments, and its capture counts sizes that are all multiples of 1,348."
    ports: {client:eth1: {text: "TSO/GSO on", tone: ok}}
    tables: {"packets per length": {set: [[client after, "500 × 2696 · 169 × 4044 · 117 × 5392 · 38 × 6740"]]}}
  - caption: "The super-segments are cut at the very bottom of client's stack. r1's eth2 counts 2222 packets of 1,348 bytes and 2 of 316: the wire is unchanged."
    send:
      - {path: [client, r1, r2, server], label: "1348 B", color: "#e8590c"}
      - {path: [client, r1, r2, server], label: "1348 B", color: "#e8590c", at: 0.3}
    tables: {"packets per length": {set: [[r1 eth2 after, "2222 × 1348 · 2 × 316"]]}}
    ports: {r1:eth2: {text: "only 1348", tone: ok}}
```

```show
title: The upload on the r1–r2 tunnel
text: Live. Run the client upload while the card is active; every packet here is at most 1,348 bytes of data.
live:
  link: r1:eth2
  filter: tcp dst port 9000
  label: "1348 B"
  color: "#e8590c"
```

### What happened

```text
client:                        r1, eth2:
    500 length 2696                2222 length 1348
    169 length 4044                   3 length 0
    117 length 5392                   2 length 316
     51 length 1348
     38 length 6740
```

Every length in `client`'s capture is an exact multiple of `1,348` (`2× = 2,696`,
`3× = 4,044`, `4× = 5,392`, `5× = 6,740`). `tcpdump` tapped the super-segments before GSO/TSO
sliced them. The mix of sizes changes from run to run: another run of this lab reached
`48× = 64,704`, the 64 KB ceiling. The multiples never change.

On `r1 eth2`, every data packet on the wire was `1,348` bytes, plus a short tail and 3 zero-length
control packets. The two halves add up: `client`'s 3 MB left as 2,222 full segments either way.
Only the number of trips through `client`'s stack changed.

`tcpdump -vv` on `client` shows two more traces of the late cut, on one 2,696-byte super-segment
and the next:

```text
IP (tos 0x0, ttl 64, id 58018, offset 0, flags [DF], proto TCP (6), length 2748)
    192.168.1.10.56018 > 192.168.2.10.9000: Flags [P.], cksum 0x8f13 (incorrect -> 0x13ca), seq 2028701609:2028704305, ... length 2696
IP (tos 0x0, ttl 64, id 58020, offset 0, flags [DF], proto TCP (6), length 2748)
    192.168.1.10.56018 > 192.168.2.10.9000: Flags [P.], cksum 0x8f13 (incorrect -> 0x0942), seq 2696:5392, ... length 2696
```

- **`cksum ... (incorrect -> ...)`**: with transmit checksum offload, the stack leaves only a
  partial checksum (over the pseudo-header) in the field. The card, or the kernel at the cut, fills
  in each segment's real one. `tcpdump` taps before that, so it flags every outgoing
  checksum as wrong. The same packets captured on `r1` read `cksum 0x8aec (correct)`.
- **`id 58018`, then `id 58020`**: the IP Identification jumps by 2, once per segment the
  super-segment will become. The cut gives the first segment `58018` and the second `58019`.

That is Further consideration 1 answered from your own capture: an "incorrect checksum" on a
sending host is a capture artifact, not a fault. Here `eth1` is a virtual Ethernet pair, so the
kernel does the cutting. The capture point is the same on physical NICs.

```quiz
question: "client's capture shows 64,704-byte packets, but its link MTU is 1,500. Is the network card broken?"
choices:
  - text: "No: tcpdump on the sender sees the super-segment before GSO or TSO cuts it into 1,348-byte segments"
    correct: true
    why: "Every length is a multiple of 1,348, and r1 saw only 1,348-byte segments on the wire."
  - text: "Yes: the card is sending jumbo frames the tunnel drops"
    why: "r1 received every byte in 1,348-byte segments; nothing oversized reached the wire."
  - text: "No: the tunnel reassembles them into 64,704 bytes"
    why: "The tunnel only ever carries 1,348-byte segments; the big size exists only inside client's stack."
```

```quiz
question: "Why does Linux bother building super-segments at all?"
choices:
  - text: "Routing, filtering and the TCP stack handle one large segment instead of many, which saves processor time per byte"
    correct: true
    why: "At 10 Gbit/s that's over 800,000 packets a second; cutting late means the expensive per-packet work happens once per super-segment."
  - text: "Big segments cross the network faster"
    why: "The wire only ever carries MTU-sized frames; the saving is inside the host."
  - text: "It lets client ignore the path MTU"
    why: "The super-segment is still cut to the connection's MSS, 1,348 bytes here."
```

## The receiving side: GRO

**Predict:** turn GRO on at `client` and download `report.bin`. What sizes will `client`'s capture
show for data coming *in*?

```bash on:client
ethtool -K eth1 gro on
tcpdump -l -n -i eth1 -c 5 'tcp src port 80 and greater 200' 2>/dev/null | grep -o 'length [0-9]*' &
sleep 0.5; curl -s -o /dev/null http://192.168.2.10/report.bin; sleep 1
ethtool -K eth1 gro off
```

```text
length 2696
length 2696
length 2696
```

Two 1,348-byte segments arrived on the wire and were coalesced into one 2,696-byte super-segment
*before* `tcpdump` saw them. Both send-side (TSO/GSO) and receive-side (GRO) captures on a host can
show packets that never existed on the wire. When troubleshooting MTU or segment sizes, always
capture on a router or switch port, or check `ethtool -k` first.

The whole path, send and receive, in one picture:

```mermaid
flowchart TD
  S["client TCP stack"] --> T1["tcpdump tap (send)<br/>sees 6,740 B super-segment"]
  T1 --> TSO["TSO / GSO slices<br/>into MSS-sized frames"]
  TSO --> W["Wire and r1<br/>5 × 1,348 B segments"]
  W --> GRO["GRO on server NIC/driver<br/>glues contiguous segments"]
  GRO --> T2["tcpdump tap (receive)<br/>sees 2,696 B super-segment"]
  T2 --> R["server TCP stack"]
```

```show
title: Three captures, three different sizes
text: Simulated. Step through the same data seen by tcpdump on client, on r1 and on server, with offloads on at both hosts.
start:
  ports:
    client:eth1: {text: tap before GSO, tone: info}
    r1:eth2: {text: tap on the wire, tone: info}
    server:eth1: {text: tap after GRO, tone: info}
simulate:
  - caption: tcpdump on client hooks in above the driver, so it sees the 6,740-byte super-segment before it is cut.
    ports: {client:eth1: {text: "sees 6740", tone: warn}}
  - caption: The cut segments cross r1. A capture on r1's eth2 sees the truth, five segments of 1,348 bytes.
    send:
      - {path: [client, r1, r2], label: "5 × 1348 B", color: "#e8590c"}
    ports: {r1:eth2: {text: "sees 1348", tone: ok}}
  - caption: At server, GRO glues contiguous segments of the flow back together before tcpdump's hook, so server's capture shows 2,696-byte segments that never existed on any wire.
    send:
      - {path: [r2, server], label: "5 × 1348 B", color: "#e8590c"}
    ports: {server:eth1: {text: "sees 2696", tone: warn}}
```

```show
title: GRO glues incoming segments
text: Simulated. Step through the download of report.bin with GRO on at client.
simulate:
  - caption: server sends normal 1,348-byte segments, which cross r2 and r1 one by one.
    send:
      - {path: [server, r2, r1, client], label: "1348 B", color: "#c2255c"}
      - {path: [server, r2, r1, client], label: "1348 B", color: "#c2255c", at: 0.3}
  - caption: client's driver layer sees two contiguous segments of the same flow and joins them into one 2,696-byte segment before passing it up.
    ports: {client:eth1: {text: "GRO: 2 → 1", tone: info}}
  - caption: tcpdump's hook sits above GRO, so the capture shows length 2696. TCP processes one segment instead of two; the wire never carried one that size.
    ports: {client:eth1: {text: "capture: 2696", tone: warn}}
```

```quiz
question: "You are checking whether MSS clamping works. Where should you capture to see true segment sizes?"
choices:
  - text: "On a router in the path, or on a host with offloads turned off"
    correct: true
    why: "A router's capture sees exactly what crosses the link; a host capture may show super-segments built by GSO, TSO or GRO."
  - text: "On the sending host, because it knows what it sent"
    why: "The sender's tap sits above segmentation offload and shows uncut super-segments."
  - text: "On the receiving host, where the data arrives"
    why: "With GRO on, the receiver's tap shows segments already glued together."
```

## Summary

- Handling every small packet separately costs a host a lot of processor time. Offloads let the
  stack handle one large piece and cut it up at the last moment.
- On send, the network card does the cutting (TSO), or the kernel does it just before the driver
  (GSO). On receive, GRO glues neighboring segments of a flow back together.
- The capture tool taps the stack above the cut on send, and after the gluing on receive. A host
  capture can therefore show packets that never existed on the wire.
- You turned the send offloads on and saw lengths that were all multiples of 1,348 bytes at the
  client. At r1 the same upload still crossed as 1,348-byte segments.
- You turned GRO on, and incoming segments showed up in pairs as 2,696 bytes.
- Bad checksums on a sending host's own packets are an artifact of the capture point: the real
  checksum is filled in later.
- To see true segment sizes, capture on a router or a switch port, or turn offloads off on the host.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Super-segment | One large piece of data with a single TCP/IP header, up to 64 KB, that is cut up later | Why modern kernels slice segments as late as possible |
| TCP Segmentation Offload (TSO) | The network card cuts a super-segment into MSS-sized frames | Why modern kernels slice segments as late as possible |
| Generic Segmentation Offload (GSO) | The kernel does the same cut in software, just before the driver | Why modern kernels slice segments as late as possible |
| Generic Receive Offload (GRO) | The receiver's driver layer glues neighboring segments of a flow together before TCP sees them | Why modern kernels slice segments as late as possible |
| Transmit checksum offload | The checksum is filled in after the capture point, so a host capture flags it as wrong | Where tcpdump taps the stack |
| Capture point | Between the network stack and the driver: above the cut on send, after the gluing on receive | Where tcpdump taps the stack |

## Verify

```console
labctl check tcp-segments-latency-offloads
```

## Security lens

- A capture on a host isn't the wire. An intrusion detection system or a lawful-intercept tap that
  reads host captures can miss how the traffic was actually split.
- Notice it: packet lengths bigger than the MTU, or Wireshark flagging outgoing checksums as bad;
  check `ethtool -k` before trusting segment sizes.
- Stop it: for evidence or troubleshooting of segment sizes, capture on a span port or a router, or
  turn offloads off on the host for the test.

## Further consideration

1. With TSO, the card computes every checksum. Why does a host capture then often show "incorrect
   checksum" on outgoing packets?
2. GRO glues segments of one flow. Why must a router that *forwards* packets cut them up again
   before sending them on?

## Reference

- [Linux segmentation offloads](https://docs.kernel.org/networking/segmentation-offloads.html): TSO, GSO and GRO; TSO depends on partial checksum offload; IP ID increment per segment
- [Linux checksum offloads](https://docs.kernel.org/networking/checksum-offloads.html): transmit checksum offload, the pseudo-header sum left in the checksum field
- Live output from this lab (Linux 6.8 veth): `ethtool -k` before and after, the `Actual changes` list, packet-length counts on `client` and `r1`, and the `tcpdump -vv` checksum and IP ID lines
- [ethtool(8)](https://man7.org/linux/man-pages/man8/ethtool.8.html): `-k` and `-K`
- [Wireshark wiki: TCP checksum offload](https://wiki.wireshark.org/CaptureSetup/Offloading): why host captures show big packets and bad checksums
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_min_tso_segs`, `tcp_tso_rtt_log`
- [Linux `net/ipv4/tcp_offload.c`](https://github.com/torvalds/linux/blob/master/net/ipv4/tcp_offload.c): which segments GRO merges
- Dumazet, "BIG TCP", Netdev 0x15 conference (2021): super-segments larger than 64 KB (linked from the Kernelnewbies Linux 5.19 notes)
- [Linux `tcp_output.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_output.c?h=v6.8): `tcp_tso_autosize()`, pacing rate >> `sk_pacing_shift` plus the `tcp_tso_rtt_log` bonus, at least `tcp_min_tso_segs`
- [Kernelnewbies, Linux 5.19](https://kernelnewbies.org/Linux_5.19): BIG TCP for IPv6
- [Kernelnewbies, Linux 6.3](https://kernelnewbies.org/Linux_6.3): BIG TCP for IPv4
- [LWN, "Going big with TCP packets" (2022)](https://lwn.net/Articles/884104/): the 64 KB limit and how BIG TCP lifts it
- Herbert Xu, ["GSO: Generic Segmentation Offload"](https://lwn.net/Articles/188489/), netdev mailing list, June 2006 (LWN copy): the saving comes from crossing the stack once
- Jonathan Corbet, ["JLS2009: Generic receive offload"](https://lwn.net/Articles/358910/), LWN, October 2009: LRO's lossy merging, and GRO in Linux 2.6.29
