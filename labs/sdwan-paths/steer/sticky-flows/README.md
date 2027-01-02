# Sticky flows: move the class, not the running transfers

## Introduction

**What flow stickiness is.** Keeping each running connection on the path it started on, and sending only new
connections to a new choice. An edge that steers by class can then move a class without moving everything
in it at once.

**The problem it solves.** Spreading one flow's packets over two paths with different delays delivers them
out of order, and the Transmission Control Protocol (TCP) can take that for loss. Steering whole flows avoids the reordering, but a class
change still moves every running connection at the same moment, with a jump in delay and a burst of
reordering for each of them.

**Where it came from.** Why per-packet multipath backfires (Request for Comments (RFC) 2991, November 2000) and how today's Linux TCP copes
with reordering (RACK-TLP, RFC 8985, February 2021) are told, with their authors, in `paths-primer`. This lab's
own tool is Linux's connection tracking, whose history is in a fold in the section on connection marks.

**Where this lab fits.** This is the fifth lab of the `paths-steer` series in the Software-Defined Wide Area Network (SD-WAN) paths module, after
`paths-steer-hysteresis`. The next lab, `paths-steer-three-transports`, adds a third, metered transport.

## Before you start

- `paths-steer-hysteresis`: classes, return limits and a hold time.
- `paths-reading-policy`: steering flows, not packets; connection marks.
- How TCP, the Transmission Control Protocol, notices loss: duplicate acknowledgments, resending, and a smaller sending window.

## Scenario

Branch 1 sends its nightly backups to head office's server `srv`: long Transmission Control Protocol (TCP) transfers in the `bulk` class,
which prefers the Internet. Someone suggests using both tunnels, over the Internet and the private Wide Area Network (WAN), at once, packet by packet, to make the
backups faster. Try it, then do what `paths-reading-policy` recommends instead: keep each connection on one path, and
when the controller moves the class, move only the new connections.

The Internet path gets 30 ms of extra delay toward head office in this lab, so the two paths differ the way
real ones do.

## Concepts for this lab

### Per packet and per flow

**The problem.** When a branch has two working tunnels, spraying packets alternately across both looks like an easy way to double a single backup's speed. Request for Comments (RFC) 2991 §2 explains why per-packet multipath backfires in practice:

- When two paths have different delays, packets of one flow arrive out of order.
- When their Maximum Transmission Units (MTUs) differ, the effective Path MTU fluctuates and breaks Path MTU Discovery.
- Diagnostic tools like ping and traceroute scatter across paths and report misleading results.

The table compares the two designs:

| Spreading | How | Good | Bad |
|---|---|---|---|
| per packet | each packet takes the next path in turn | uses both links' capacity for one flow | packets of one flow arrive out of order when the paths' delays differ |
| per flow | every packet of a connection takes the same path | no reordering | one flow can use one link's capacity only |

TCP treats out-of-order packets as a sign of loss: three duplicate acknowledgments make the sender resend
and slow down (RFC 5681). Two paths with different delays reorder almost every other packet.

Linux's TCP is gentler than that rule alone: it also runs RACK-TLP (RFC 8985, on by default through the
`net.ipv4.tcp_recovery` sysctl), which judges a packet lost by how long ago it was sent rather than by
counting duplicates, and widens its reordering window when it learns that a path reorders (RFC 8985 §6.2).
It still has to learn that first, and every packet it wrongly takes for lost costs a resend and a smaller
sending window; Part 1 measures what is left of the throughput.

### A connection mark

**What stickiness buys us, and the trade-off.** Even when an edge steers per flow, changing a class's routing table moves every active connection at once, causing a sudden delay jump, a burst of reordering, and potential drops at stateful firewalls. **Flow stickiness** keeps running connections on the path they started on and sends only new connections to the new choice.

The trade-off is visible in Part 4: if the old path degrades sharply without dying completely, a stuck transfer rides it out until it finishes unless an operator or policy explicitly clears its mark.

Linux's connection tracking (conntrack) keeps an entry per connection, and the entry can carry a mark of its own. The agent's rules for a `sticky` class do this for every packet from the Local Area Network (LAN):

| Rule | Does |
|---|---|
| `tcp dport 5201-5202 ct mark != 0 meta mark set ct mark` | a known connection: give the packet the mark its connection already has |
| `tcp dport 5201-5202 meta mark set 0x20 ct mark set meta mark map @pin meta mark set ct mark` | a new connection: look up the class's current path in the map `pin`, store it on the connection, and use it |

The packet's mark (1 for `mpls`, 2 for `inet`) then picks the path's own table: rules `fwmark 0x1 lookup 101`
and `fwmark 0x2 lookup 102`, which `ip rule` on `br1` lists just before the class rules `fwmark 0x10 lookup 201`
and `fwmark 0x20 lookup 202` you met in `paths-steer-controller-loop`. When the controller moves the class, the agent changes one element of `pin`:
new connections get the new path, and every running one keeps the mark it was born with.

<details class="deeper"><summary>Going deeper: where connection tracking came from</summary>

The netfilter project was founded by Paul "Rusty" Russell to
redesign Linux 2.2's ipchains, and its project history credits Rusty with rewriting the original connection
tracking code and Jozsef Kadlecsik with its TCP window tracking ([netfilter project](https://www.netfilter.org/about.html)).

</details>

## Part 1: packet by packet

```show
title: One transfer over two paths
text: Step through four packets of one TCP transfer spread packet by packet over paths with different delays.
simplifies: Four packets; the real transfer sent about 7,600, resends included.
start:
  ports: {inet:eth1: {text: "netem 30 ms", tone: warn}}
simulate:
  - caption: br1's rule takes turns. Packets 1 and 3 go into wgi-hq, through 30 ms of delay; packets 2 and 4 into wgm-hq, with none.
    send: [{path: [br1, inet, hq], label: "1", color: "#1c7ed6"}, {path: [br1, mpls, hq], label: "2", color: "#e8590c", at: 0.2}]
  - caption: srv receives 2 before 1, and 4 before 3. To TCP a gap looks like a loss; duplicate acknowledgments make pc1 resend and slow down.
    send: [{path: [br1, mpls, hq], label: "4", color: "#e8590c"}, {path: [br1, inet, hq], label: "3", color: "#1c7ed6", at: 0.6}]
    ports: {hq:eth1: {text: "out of order", tone: bad}}
```

**Predict.** Two paths at once: will one transfer go faster than over one path?

**Task 1.** On `inet`, add 30 ms toward `hq`:

```bash on:inet
tc qdisc replace dev eth1 root netem delay 30ms
```

On `ctl`, change `bulk` in `/etc/sdwan/intent.yaml` to match both of `srv`'s iperf3 ports and to spread its
packets, and publish:

```yaml
  bulk:
    match: {tcp: 5201-5202}       # iperf3 transfers (srv listens on both)
    prefer: [inet, mpls]
    leave: {loss: 5}
    spread: packet                # take turns between the first two paths, packet by packet
```

```bash on:ctl
sdwan-ctl publish
```

Look at `br1`'s rule, then send for ten seconds from `pc1` and count where the packets went:

```bash on:br1
nft list chain ip sdwan classify
nft reset counters table ip sdwan
```

```bash on:pc1
iperf3 -c 10.0.0.10 -p 5201 -t 10 -b 20M
```

```bash on:br1
nft list counters table ip sdwan
```

```text
		tcp dport 5201-5202 meta mark set numgen inc mod 2 map { 0 : 0x00000002, 1 : 0x00000001 } accept
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-10.00  sec  5.12 MBytes  4.30 Mbits/sec  3776             sender
[  5]   0.00-10.00  sec  4.88 MBytes  4.09 Mbits/sec                  receiver
	counter bulk_wgm_hq {
		packets 3807 bytes 5391101
	counter bulk_wgi_hq {
		packets 3807 bytes 5392643
```

`numgen inc mod 2` counts packets 0, 1, 0, 1, and the map turns each count into a path's mark. `Retr` is the
number of segments the sender sent again. `-b 20M` asks for 20 Mbit/s.

### What happened

Not faster: much slower. Exactly half of the packets went each way (3807 each), and the sender
retransmitted 3776 segments in ten seconds, reaching 4.3 Mbit/s of the 20 it asked for. Every packet over the Internet arrived 30 ms
after the private-WAN packet sent just after it, so the receiver saw a gap at almost every packet, and the
sender took each gap for a loss and slowed down. Per-packet spreading only works over paths with near-equal
delay, or with a reordering buffer at the far end, which this lab's edges don't have.

```quiz
question: "Why did spreading one transfer over two paths make it slower?"
choices:
  - text: "The 30 ms difference reordered the packets, and TCP treats reordering as loss"
    correct: true
    why: "Duplicate acknowledgments trigger fast retransmit and cut the congestion window. The sender sent 3776 segments again here."
  - text: "Each path got only half the capacity"
    why: "Each path had far more capacity than 4 Mbit/s. The limit was TCP slowing itself down."
  - text: "nftables can't count fast enough"
    why: "The counters show every packet; the time went to retransmissions."
```

## Part 2: one path per connection

```show
title: A connection keeps its mark
text: Step through the first packet of a connection and a later one under sticky rules.
simplifies: One connection; the controller's choice for bulk is the Internet.
simulate:
  - caption: A new connection's first packet has no connection mark. The rule looks up bulk's path in the map pin (0x20 → 2, the Internet) and stores 2 on the connection.
    send: [{path: [pc1, br1, inet, hq, srv], label: "SYN · ct mark 2", color: "#1c7ed6"}]
    ports: {br1:eth1: {text: "pin: 0x20 → 2", tone: info}}
  - caption: Every later packet of the connection finds ct mark 2 and copies it. The whole transfer takes one path, in order.
    send: [{path: [pc1, br1, inet, hq, srv], label: "data · ct mark 2", color: "#1c7ed6"}]
```

**Task 2.** On `ctl`, replace `spread: packet` with `sticky: true` and publish, then look at `br1`'s rules
and map, and send again:

```yaml
    sticky: true                  # a flow keeps the path it started on (its connection mark)
```

```bash on:ctl
sdwan-ctl publish
```

```bash on:br1
nft list chain ip sdwan classify
nft list map ip sdwan pin
nft reset counters table ip sdwan
```

```bash on:pc1
iperf3 -c 10.0.0.10 -p 5201 -t 10 -b 20M
```

```text
		tcp dport 5201-5202 ct mark != 0x00000000 meta mark set ct mark accept
		tcp dport 5201-5202 meta mark set 0x00000020 ct mark set meta mark map @pin meta mark set ct mark accept
	map pin {
		type mark : mark
		elements = { 0x00000010 : 0x00000001, 0x00000020 : 0x00000002 }
	}
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-10.00  sec  23.9 MBytes  20.0 Mbits/sec   42             sender
[  5]   0.00-10.03  sec  23.9 MBytes  20.0 Mbits/sec                  receiver
	counter bulk_wgm_hq {
		packets 0 bytes 0
	counter bulk_wgi_hq {
		packets 18345 bytes 25989265
```

### What happened

The full 20 Mbit/s, with 42 retransmissions in ten seconds (against 3776 before), and every packet took `wgi-hq`: one path per
connection kept the packets in order, and TCP ran as fast as it was asked to, over the slower of the two paths. `pin` holds each class's current path: `0x10` (voice) → 1, `0x20` (bulk) → 2.

```quiz
question: "Where is the path of a running sticky connection kept?"
choices:
  - text: "In the connection's conntrack entry, as its mark"
    correct: true
    why: "ct mark set ... stores it once; every later packet copies it back with meta mark set ct mark."
  - text: "In the map pin"
    why: "pin holds the class's current path, used only for new connections."
  - text: "In the routing table 202"
    why: "Table 202 is the class's route; sticky packets use the path tables 101 and 102 by their mark."
```

## Part 3: a long transfer

```show
title: A backup that runs for minutes
text: Step through a long transfer starting on bulk's current path.
simplifies: The transfer is limited to 2 Mbit/s so it runs alongside everything else.
simulate:
  - caption: pc1 starts a 60-second transfer to srv's port 5201. Its connection is marked 2 when it starts, and conntrack shows it.
    send: [{path: [pc1, br1, inet, hq, srv], label: "backup · mark 2", color: "#1c7ed6"}]
  - caption: It keeps running through the next part.
    send: [{path: [pc1, br1, inet, hq, srv], label: "backup · mark 2", color: "#1c7ed6"}]
```

**Task 3.** On `pc1`, start a long transfer in the background, then look at `br1`'s connections:

```bash on:pc1
iperf3 -c 10.0.0.10 -p 5201 -t 60 -b 2M > /tmp/long.log 2>&1 &
```

```bash on:br1
conntrack -L -p tcp | grep ESTABLISHED
```

```text
tcp      6 431992 ESTABLISHED src=10.1.0.10 dst=10.0.0.10 sport=57254 dport=5201 src=10.0.0.10 dst=10.1.0.10 sport=5201 dport=57254 [ASSURED] mark=2 use=1
tcp      6 431999 ESTABLISHED src=10.1.0.10 dst=10.0.0.10 sport=57260 dport=5201 src=10.0.0.10 dst=10.1.0.10 sport=5201 dport=57260 [ASSURED] mark=2 use=1
tcp      6 431984 ESTABLISHED src=10.202.0.2 dst=10.202.0.3 sport=33926 dport=179 src=10.202.0.3 dst=10.202.0.2 sport=179 dport=33926 [ASSURED] mark=0 use=1
tcp      6 431984 ESTABLISHED src=10.201.0.2 dst=10.201.0.3 sport=56644 dport=179 src=10.201.0.3 dst=10.201.0.2 sport=179 dport=56644 [ASSURED] mark=0 use=1
```

### What happened

iperf3 opens two connections to port 5201: one to control the test and one for the data. Both carry
`mark=2`, the Internet. The Border Gateway Protocol (BGP) sessions (port 179), one per tunnel, have no mark: it isn't in a class, and it runs inside one
tunnel anyway.

```quiz
question: "pc1 sends to srv. Why does br1, not hq, decide which path this transfer takes?"
choices:
  - text: "br1 sends the transfer's data into a tunnel; each edge steers what it sends"
    correct: true
    why: "hq steers only the acknowledgments it sends back, by its own rules."
  - text: "hq has no conntrack"
    why: "Both edges track connections. Each steers its own direction."
  - text: "The controller sends the transfer"
    why: "The controller chooses; the edges forward."
```

## Part 4: the class moves, the transfer stays

```show
title: New connections take the new path
text: Step through the Internet going bad while the backup runs.
simplifies: The numbers are from one run; conntrack's other lines are left out.
start:
  ports: {inet:eth1: {text: "loss 20%", tone: bad}}
simulate:
  - caption: br1's unmarked probes on wgi-hq pass 5% loss, bulk's limit. The controller moves bulk to the private WAN, and br1 sets pin's 0x20 to 1.
    ports: {br1:eth1: {text: "pin: 0x20 → 1", tone: info}}
  - caption: A new transfer to port 5202 gets mark 1 and takes the private WAN. The running backup keeps mark 2 and stays on the lossy Internet.
    send: [{path: [pc1, br1, mpls, hq, srv], label: "new · mark 1", color: "#2b8a3e"}, {path: [pc1, br1, inet, hq, srv], label: "backup · mark 2", color: "#1c7ed6"}]
```

**Predict.** Bulk moves while the backup runs. Which path will the backup's packets take afterward?

**Task 4.** On `inet`, add 20% loss toward `hq` on top of the delay. When the controller has moved bulk,
start a second transfer, to `srv`'s port 5202:

```bash on:inet
tc qdisc replace dev eth1 root netem delay 30ms loss 20%
```

```bash on:ctl
sdwan-ctl log | tail -1
sdwan-ctl paths br1
```

```text
09:08:13 br1 bulk: inet -> mpls (inet: loss 7.8 % > 5 %)
br1: report 1 s ago
  tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
  wgi-hq     46   22.8    30.36      0.11
  wgi-hq      0   11.8    30.36      0.14
  wgm-hq     46      0     0.24      0.06
  wgm-hq      0      0     0.26      0.05
  class bulk: via mpls, 1 moves in the last 60 s
  class voice: via mpls, 0 moves in the last 60 s
```

(In this run the loss started at 09:08:08: bulk moved five seconds later.)

```bash on:pc1
iperf3 -c 10.0.0.10 -p 5202 -t 30 -b 2M > /tmp/new.log 2>&1 &
```

```bash on:br1
nft list map ip sdwan pin
conntrack -L -p tcp | grep ESTABLISHED
```

```text
		elements = { 0x00000010 : 0x00000001, 0x00000020 : 0x00000001 }
tcp      6 431958 ESTABLISHED src=10.1.0.10 dst=10.0.0.10 sport=57254 dport=5201 src=10.0.0.10 dst=10.1.0.10 sport=5201 dport=57254 [ASSURED] mark=2 use=1
tcp      6 431986 ESTABLISHED src=10.1.0.10 dst=10.0.0.10 sport=44174 dport=5202 src=10.0.0.10 dst=10.1.0.10 sport=5202 dport=44174 [ASSURED] mark=1 use=1
tcp      6 299 ESTABLISHED src=10.1.0.10 dst=10.0.0.10 sport=57260 dport=5201 src=10.0.0.10 dst=10.1.0.10 sport=5201 dport=57260 [ASSURED] mark=2 use=1
tcp      6 431999 ESTABLISHED src=10.1.0.10 dst=10.0.0.10 sport=44176 dport=5202 src=10.0.0.10 dst=10.1.0.10 sport=5202 dport=44176 [ASSURED] mark=1 use=1
```

(The two BGP sessions' entries, mark 0, are left out.) When both have finished, about a minute after the
backup started, compare them on `pc1`:

```bash on:pc1
tail -4 /tmp/long.log
tail -4 /tmp/new.log
```

```text
[  5]   0.00-60.00  sec  5.88 MBytes   821 Kbits/sec  511             sender
[  5]   0.00-60.03  sec  5.38 MBytes   751 Kbits/sec                  receiver
[  5]   0.00-30.00  sec  7.25 MBytes  2.03 Mbits/sec   33             sender
[  5]   0.00-30.00  sec  7.25 MBytes  2.03 Mbits/sec                  receiver
```

### What happened

The move changed one element of `pin`, and from then on new connections (port 5202) got mark 1 and the
private WAN, while the backup's two connections kept mark 2. (The `299` on one of them is
conntrack's shorter timeout, 300 s by default, for a connection with data not yet acknowledged or with too
many retransmissions, both common on a path losing 20%.)

The new transfer got its 2 Mbit/s. The backup, which spent most of its minute on a path losing 20%, delivered 751
kbit/s and retransmitted 511 segments: it stayed where it started, as it was told to.

That is the cost of stickiness. An edge can rewrite a running
connection's mark when its path gets bad enough, a policy the reading describes; this lab's agent keeps it
simple and never does.

```quiz
question: "The backup stayed on the lossy Internet after bulk moved. What would move it as well?"
choices:
  - text: "Rewriting its connection mark to the new path's mark"
    correct: true
    why: "Its packets copy the conntrack mark; change the mark and the next packet takes the new path."
  - text: "Publishing the intent again"
    why: "A publish changes pin, which only new connections read."
  - text: "Nothing: a TCP connection can never change path"
    why: "It can, with some reordering at the moment of the change. Stickiness is a policy, not a limit."
```

## Summary

- Spreading one flow packet by packet over paths with different delays delivers its packets out of order, and TCP takes the gaps for loss.
- In Part 1 a transfer over both tunnels reached 4.3 of the 20 Mbit/s it asked for and sent 3776 segments again. In Part 2, on one path, it got the full 20 Mbit/s with 42 resends.
- Connection tracking keeps an entry per connection, and the mark stored there names the path the connection started on.
- The map from class to path is read only for new connections, so changing one element of it moves the class and leaves running transfers alone.
- You moved the class while a backup ran. New connections took the private WAN, and the backup kept its mark and stayed on the Internet.
- Stickiness has a cost: the backup rode out 20% loss at 751 kbit/s, because nothing in this lab rewrites a running connection's mark.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Per-packet spreading | each packet takes the next path in turn | Per packet and per flow |
| Per-flow steering | every packet of a connection takes the same path | Per packet and per flow |
| Reordering | packets of one flow arriving in another order than they were sent | Per packet and per flow |
| Flow stickiness | running connections keep their path, and only new ones take the new choice | A connection mark |
| Connection tracking (conntrack) | the kernel's table with an entry for each connection | A connection mark |
| Connection mark | a number stored in a connection's entry, here the path it uses | A connection mark |
| Path table | a routing table per path, picked by the packet's mark | A connection mark |

## Verify

```console
labctl check paths-steer-sticky-flows
```

The checks look for the two transfers in `br1`'s conntrack table, so they work after the transfers have ended:
this lab's `br1` keeps a closed connection's entry, mark included, for an hour instead of the kernel's default
two minutes (`nf_conntrack_tcp_timeout_time_wait`). In `conntrack -L` such an entry shows `TIME_WAIT` instead
of `ESTABLISHED`.

## Security lens

- Connection marks are state on the edge. A flood of new connections fills the conntrack table, and an edge
  with a full table can't track (or steer) new flows. Watch `conntrack -C` against `nf_conntrack_max`.
- Per-packet spreading puts every flow on both paths: a capture on either one sees only half of each
  conversation, which hinders monitoring and some intrusion detection.

## Further consideration

1. When would you rewrite running flows' marks after a move: on any move, or only when the old path breaks a
   much higher limit?
2. Two paths with equal delay could take per-packet spreading. How equal is equal enough for TCP?

## Reference

- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2): Thaler and Hopps, November 2000, Multipath Issues in Unicast and Multicast Next-Hop Selection (reordering, variable Path MTU, diagnostic scatter) (Introduction, Concepts)
- [RFC 5681](https://www.rfc-editor.org/rfc/rfc5681.html): TCP congestion control, fast retransmit after three duplicate acknowledgments (Concepts, Part 1)
- [RFC 8985](https://www.rfc-editor.org/rfc/rfc8985.html): Cheng, Cardwell, Dukkipati and Jha (Google), February 2021, RACK-TLP Loss Detection Algorithm for TCP, §3.3.1 and §6.2 (time-based reordering window) (Introduction, Concepts)
- [nftables wiki: Load balancing](https://wiki.nftables.org/wiki-nftables/index.php/Load_balancing): `numgen inc mod` for load balancing (Part 1)
- [nftables wiki: Setting packet connection tracking metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_connection_tracking_metainformation): `ct mark set` (Concepts, Part 2)
- [The netfilter.org project](https://www.netfilter.org/about.html): founded by Paul "Rusty" Russell to redesign ipchains; Rusty rewrote ip_conntrack, Jozsef Kadlecsik's TCP window tracking (Concepts, fold)
- [conntrack(8)](https://man7.org/linux/man-pages/man8/conntrack.8.html): listing connections and their marks (Parts 3 and 4)
- [Linux kernel: Netfilter Conntrack Sysfs variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_timeout_time_wait`, 120 seconds by default (Verify), and the 300-second `nf_conntrack_tcp_timeout_unacknowledged` and `nf_conntrack_tcp_timeout_max_retrans` (Part 4)
- [iperf3](https://software.es.net/iperf/invoking.html): `-t`, `-b`, `-p` and the `Retr` column (Parts 1 to 4)
- Lab runs on Dec 24 and 25: every output above
