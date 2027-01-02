# QoS over the overlay: marks the provider can't see, and a queue of your own

## Introduction

**What this lab is about.** Quality of service (QoS) when traffic runs inside tunnels: which mark a provider's router can see, and
where the queue that delays voice actually forms. An edge can mark voice Expedited Forwarding (EF) and pick the best path for it, and the calls can
still break up if the queue that matters is somewhere the mark doesn't count.

**The problem it solves.** A tunnel packet has two headers, and a provider's router reads only the outer
one. When a link fills, the queue builds at its narrowest point, the bottleneck, usually in the provider's
equipment. Path selection can't fix a full queue it can't see; shaping at the edge moves the queue to where
the edge's marks still count.

**Where it came from.** The marks themselves come from Differentiated Services (DiffServ), Request for Comments (RFC) 2474 of December 1998, whose story is told in
`paths-primer`. Tunnels came later: in October 2000 David L.
Black wrote RFC 2983 because the DiffServ architecture's discussion of
tunnels "provides insufficient guidance to tunnel designers and implementers" ([RFC 2983](https://www.rfc-editor.org/rfc/rfc2983.html)).
The queueing disciplines this lab uses have their own history, in a fold in the section on where the queue forms.

**Where this lab fits.** This is the eighth and last lab of the `paths-steer` series in the Software-Defined Wide Area Network (SD-WAN) paths
module, after `paths-steer-duplication`. It answers the last of `paths-primer`'s four ways the loop goes
wrong, self-induced congestion. `paths-troubleshooting` follows.

## Before you start

- `paths-steer-duplication`: the last lab's state, which Task 1 cleans up.
- `paths-steer-controller-loop`: voice marked Expedited Forwarding (EF) at the edge, and probes carrying the class's mark.
- `qos`: Differentiated Services Code Points (DSCP), queues, and shaping with `tc`.
- WireGuard tunnels, as in the lab that builds them by hand: an encrypted packet inside a new outer packet.

## Scenario

Since the edges marked voice EF, everyone assumed the providers' queues were looking after it. Then the
private Wide Area Network (WAN) failed one lunchtime, and every call at branch 1 broke up for as long as
the backups ran, on a broadband line that had looked fine all morning. In this lab you look at what a
provider actually sees of the marks, give it one, then put both classes on the broadband line at its real
rate and find out where the queue that hurts voice is, and how to move it somewhere you control.

Everything from the earlier labs is in place: voice prefers the private WAN, bulk the Internet; the
duplication and the 5% loss from `paths-steer-duplication` are still on until Task 1.

## Concepts for this lab

### Two IP headers, two marks

A tunnel packet has two Internet Protocol (IP) headers. The inner one is the packet from the Local Area
Network (LAN), with the DSCP the edge wrote into it; the outer one is the tunnel's, addressed edge to edge,
and that is the only header a provider's router reads: everything after it is encrypted. The DSCP is six bits
of the IP header's DS field (Request for Comments (RFC) 2474 §3), so each header has its own.

What the tunnel does with the inner mark when it builds the outer header is a choice, and RFC 2983 names the
two ways (§3.1):

- The **uniform** model copies it (and copies the outer value back on decapsulation), so the tunnel has no impact on traffic conditioning and the provider's queues see each class.
- The **pipe** model views the tunnel as hiding the nodes between its ends: the egress uses the inner mark and discards the outer one.

The tunnel's ingress may also re-mark the outer header to suit the network it enters (RFC 2983 §4). Comparing two
common Linux tunnel implementations shows both choices in practice:

| Tunnel | Inner DSCP to the outer header | Source |
|---|---|---|
| Linux WireGuard | not copied: only the two Explicit Congestion Notification (ECN) bits are | Part 1's capture; the kernel's `drivers/net/wireguard/send.c` |
| strongSwan IPsec, tunnel mode | copied by default (`copy_dscp = out`) | strongSwan's `swanctl.conf` |

### Where the queue forms

A queue builds where packets arrive faster than they can leave: at the narrowest link on the way, the
**bottleneck**. In this lab the edges' ports are fast and the broadband line toward head office is not, so
the queue that delays voice is in the provider's router, where the packets are tunnel packets with an outer
mark of 0. Whatever priority the edge gave voice, that queue can't honor it. Marks matter only in a queue,
and only in one that can read them.

**Why moving the bottleneck works.** This is the lab's reasoning, built on two sourced facts: packet queues form in the buffers facing the bottleneck link (RFC 8289 §3), and the Cake manual describes its shaper as set "slightly below" an estimated link rate in its autorate mode (tc-cake(8)).

So if the edge sends a little below the line's real rate, the edge becomes the bottleneck and the queue forms there, ahead of the tunnel, where the inner marks are still readable. The provider's unmanaged first-in, first-out queue then stays nearly empty, and the edge's own queueing discipline decides who goes first and drops or signals congestion early before delay spikes. Linux has several queueing disciplines (**qdiscs**) that can do the shaping:

| Shaper | What it does | In this lab |
|---|---|---|
| `tbf` | a token bucket: one rate, one first-in, first-out (FIFO) queue | the provider's line, Part 3 |
| `htb` + `fq_codel` | rate classes, each with fair queueing and Controlled Delay (CoDel) | not used; the classic build |
| `cake` | a shaper, per-flow fairness and DSCP tins in one qdisc | `br1`'s tunnel interface, Part 4 |

`cake bandwidth 1800kbit diffserv4` shapes to 1.8 Mbit/s and sorts packets into four priority tiers called
**tins** by DSCP: EF goes to **Voice**, which gets priority while it uses less than its 25% threshold; CS1 and the Lower-Effort
mark (RFC 8622, in kernel 5.9 and later) to **Bulk**; interactive video marks to **Video**; and the rest to **Best Effort**
(tc-cake(8)). Within each tin, the qdisc combines per-flow fair queueing with active queue management (dropping or marking packets
early, before the queue is full) so one busy transfer cannot fill the queue for everyone else.

<details class="deeper"><summary>Going deeper: where the queueing disciplines came from</summary>

The full-buffer problem is old. RFC 8289, the Controlled Delay (CoDel)
specification by Kathleen Nichols and Van Jacobson, published in January 2018, says the "persistently full
buffer" problem has been discussed in the Internet Engineering Task Force (IETF) "since the early 80s", and
that growing memory sizes made buffers ever larger, the problem it calls bufferbloat ([RFC 8289 §1](https://www.rfc-editor.org/rfc/rfc8289.html#section-1)). FQ-CoDel, which runs CoDel on each queue of a flow
scheduler, was "developed as part of the bufferbloat-fighting community effort" and is in the mainline Linux kernel ([RFC 8290 §1](https://www.rfc-editor.org/rfc/rfc8290.html#section-1)).

Cake, short for Common Applications Kept Enhanced, was described in 2018 by Toke Høiland-Jørgensen, Dave Täht
and Jonathan Morton for home gateways. Their reasoning matches this lab's: the bottleneck queue often sits in
legacy equipment that "cannot be upgraded", so a better queueing algorithm alone is not enough, and Cake
builds bandwidth shaping and DiffServ handling into one qdisc ([Høiland-Jørgensen, Täht and Morton, 2018](https://arxiv.org/abs/1804.07617)). Its manual page names Jonathan Morton as principal author (tc-cake(8)).

</details>

### Shaping the inside of the tunnel

The qdisc goes on the tunnel's interface, `wgi-hq`, not on the port the tunnel leaves by, `eth3`. On
`wgi-hq` the packets are still the inner ones, marks and ports readable; on `eth3` they are already
encrypted and marked 0. The price: the shaper counts inner bytes, and every packet grows by 60 octets on
its way out (an outer IP header of 20, User Datagram Protocol (UDP) 8, WireGuard 32). The rate is set low
enough to leave room for that.

### The herd

When a path fails, every class that preferred it moves to the next path at once, and the next path was
sized, or looked fine, without them. The move itself can make the new path bad: a self-induced congestion
the probes measured as clean a moment ago. If the controller then moves voice away again, the classes
**herd** from path to path. (The primer uses the word for many sites moving at once; here it is one site's classes.)

A policy that knows a path's capacity can hold bulk back, or shape it, when voice
joins it; a policy that only reads probes finds out after the calls break up.

## Part 1: the mark inside, the mark outside

```show
title: One voice packet, two headers
text: Step through a voice packet from pc1 as br1 marks it, then puts it in the tunnel.
simplifies: One packet over the private WAN; the encryption itself is not shown.
simulate:
  - caption: pc1's RTP packet reaches br1. The classify rules write EF (DSCP 46) into its IP header.
    send: [{from: pc1, to: br1, label: "inner: EF", color: "#e8590c"}]
    ports: {br1:eth1: {text: "dscp set ef", tone: info}}
  - caption: wgm-hq encrypts the whole packet and puts a new IP header in front, br1 to hq. What goes in that header's DSCP is WireGuard's choice.
    ports: {br1:eth2: {text: "outer header", tone: warn}}
  - caption: mpls forwards the tunnel packet by its outer header only. That is all a provider can read.
    send: [{path: [br1, mpls, hq], label: "outer: ?", color: "#1c7ed6"}]
```


**Task 1.** Clean up after `paths-steer-duplication`: take the 5% loss off `mpls` and `inet`, and on `ctl`
remove `duplicate: true` from voice and publish.

```bash on:mpls
tc qdisc del dev eth1 root
```

```bash on:inet
tc qdisc del dev eth1 root
```

```bash on:ctl
sed -i '/^    duplicate: true/d' /etc/sdwan/intent.yaml
sdwan-ctl publish
```

**Predict.** `br1` marks voice EF, and voice's probes carry EF too. What DSCP will `mpls` see on the tunnel
packets that carry them?

Inside the tunnel, half of `br1`'s probes are marked EF, DSCP 46: the `dscp` column of `sdwan-agent paths`
shows a 46 and a 0 stream on every tunnel. In the IP header that field is the top six bits of one octet, which
`tcpdump` prints as `tos`: EF is `tos 0xb8`, unmarked is `tos 0x0`. Look outside, on `br1`'s private-WAN
port, where the tunnel packets leave encrypted, addressed to `hq`'s private-WAN address and its WireGuard
port, 51001:

```bash on:br1
tcpdump -nvi eth2 -c 4 'udp and dst host 172.16.0.2'
```

```text
03:16:18.942216 IP (tos 0x0, ttl 64, id 53509, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
03:16:18.958441 IP (tos 0x0, ttl 64, id 53513, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
03:16:18.971598 IP (tos 0x0, ttl 64, id 53520, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
03:16:18.996208 IP (tos 0x0, ttl 64, id 53529, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
4 packets captured
39 packets received by filter
0 packets dropped by kernel
```

### What happened

Every tunnel packet leaves `br1` with `tos 0x0`, EF probe or not. They are all the same size, 140 octets: a
44-octet Simple Two-way Active Measurement Protocol (STAMP) packet with its own IP and UDP headers is 72 octets inside, WireGuard pads it to 80 and adds
32, and a new UDP and IP header add 28. From outside, an EF probe and an unmarked one look exactly alike.

This is the pipe model: Linux's WireGuard builds the outer header with the inner packet's ECN bits only and
a DSCP of 0, on purpose, so a mark can't say anything about what the tunnel carries. `mpls` forwards the
packets by that outer header, so whatever queue a provider runs, voice is in it as best effort.

```quiz
question: "Why does WireGuard leave the outer DSCP at 0 rather than copying voice's EF?"
choices:
  - text: "A copied mark would tell anyone on the path which encrypted packets are calls"
    correct: true
    why: "The DSCP sits in the clear outer header. Copying it leaks the class of every packet; Linux's WireGuard copies only the ECN bits."
  - text: "Providers' routers refuse tunnel packets marked EF"
    why: "Nothing refuses them: Part 2 sends EF outer headers through mpls."
  - text: "The outer header has no DSCP field"
    why: "Every IPv4 header has the DS field; the capture shows it as tos 0x0."
```

## Part 2: a mark on the outside

```show
title: Re-marking the tunnel at the edge
text: Step through an nftables rule giving br1's private-WAN tunnel packets an outer mark.
simplifies: One tunnel packet; every packet to hq's private-WAN address is treated the same.
simulate:
  - caption: WireGuard sends the encrypted packet from br1 itself, so it passes br1's output hook on its way out.
    ports: {br1:eth2: {text: "output hook", tone: info}}
  - caption: The rule matches the destination, hq's private-WAN address, and writes EF into the outer header. It can't see the class inside.
    send: [{path: [br1, mpls], label: "outer: EF", color: "#e8590c"}]
  - caption: mpls now sees EF on everything in the tunnel, voice and whatever else shares it.
    send: [{path: [mpls, hq], label: "outer: EF", color: "#e8590c"}]
    ports: {mpls:eth2: {text: "tos 0xb8", tone: ok}}
```


**Predict.** A rule on `br1` can match the tunnel packets only by their outer header: addresses and ports,
since the rest is encrypted. What else besides voice will it mark?

**Task 2.** On `br1`, mark the outer header of every packet it sends to `hq`'s private-WAN address EF. An
nftables table of your own, `qos`, with a chain on the `output` hook (WireGuard sends the encrypted packets
from `br1` itself, so they pass `output`, not `forward`) at the `mangle` priority, where packets are changed:

```bash on:br1
nft -f - <<'NFT'
table ip qos {
	chain out {
		type filter hook output priority mangle; policy accept;
		ip daddr 172.16.0.2 counter ip dscp set ef
	}
}
NFT
nft list table ip qos
```

```text
table ip qos {
	chain out {
		type filter hook output priority mangle; policy accept;
		ip daddr 172.16.0.2 counter packets 7691 bytes 1076672 ip dscp set ef
	}
}
```

`ip daddr 172.16.0.2` is `hq`'s private-WAN address: from `br1`, only `wgm-hq`'s packets go there. `counter`
counts what the rule matched, and `ip dscp set ef` writes 46 into the outer header. Then look from the
provider's side, on `mpls`, where `br1`'s packets arrive (`eth2`) and where they leave toward `hq` (`eth1`):

```bash on:mpls
tcpdump -nvi eth2 -c 4 'udp and dst host 172.16.0.2'
tcpdump -nvi eth1 -c 4 'udp and dst host 172.16.0.2'
```

```text
03:20:26.422174 IP (tos 0xb8, ttl 64, id 50759, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
03:20:26.422210 IP (tos 0xb8, ttl 64, id 50760, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
…
03:20:44.546886 IP (tos 0xb8, ttl 63, id 60436, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
03:20:44.567200 IP (tos 0xb8, ttl 63, id 60439, offset 0, flags [none], proto UDP (17), length 140)
    172.16.1.2.51000 > 172.16.0.2.51001: UDP, length 112
…
```

### What happened

The provider now sees EF, on the way in and on the way out (the time to live, TTL, dropped by one: `mpls` routed them). But
it sees EF on every packet of the tunnel: the unmarked probes, and whatever else `br1` sends to `hq` over the
private WAN.

In this lab voice is the only class that prefers the private WAN, so the tunnel is in effect
voice's own. The day bulk moves there too, it rides as EF.

That is why products that want the provider's
queues to tell classes apart either copy the inner mark outward per packet (strongSwan's IPsec does by
default, `copy_dscp = out`) or build a tunnel per class, each with its own ports that a rule can mark.

```quiz
question: "Bulk moves to the private WAN while Task 2's rule is in place. What does mpls see?"
choices:
  - text: "Bulk's tunnel packets marked EF too, since the rule marks everything sent to hq's private-WAN address"
    correct: true
    why: "The rule can't see the inner class. Marking by tunnel is marking by class only while one class uses the tunnel."
  - text: "Bulk unmarked, since bulk has no dscp in the intent"
    why: "The inner packet is unmarked, but the outer one gets EF from br1's rule all the same."
  - text: "Nothing: the rule stops matching once bulk shares the tunnel"
    why: "It matches the destination address, which doesn't change."
```

## Part 3: the herd

```show
title: Everyone onto one line
text: Step through the private WAN failing while a bulk transfer runs on the Internet.
simplifies: The provider's 2 Mbit/s line is drawn as one queue at inet's port toward hq.
start:
  ports: {inet:eth1: {text: "2 Mbit/s FIFO", tone: warn}}
simulate:
  - caption: Bulk already uses the Internet. The private WAN's line to hq goes down, and the controller moves voice to the Internet too.
    send: [{path: [br1, inet, hq], label: "bulk", color: "#868e96"}, {path: [br1, inet, hq], label: "voice", color: "#e8590c", at: 0.4}]
    ports: {mpls:eth1: {text: "down", tone: bad}}
  - caption: The transfer sends faster than 2 Mbit/s, so the queue builds in inet, one first-in, first-out line. Voice waits behind bulk's packets.
    ports: {inet:eth1: {text: "queue full", tone: bad}}
  - caption: In that queue every tunnel packet is marked 0. Nothing tells inet that some of them are calls.
    send: [{path: [inet, hq], label: "voice, late", color: "#e8590c"}]
```


**Predict.** The line is 2 Mbit/s and bulk's Transmission Control Protocol (TCP) transfer will try to send faster. Where does the queue form,
and how long will voice's packets wait in it?

**Task 3.** Cut the private WAN's line to `hq`, run the broadband line toward `hq` at 2 Mbit/s, and record a
voice stream beside a bulk transfer.

On `inet`, make its port toward `hq` (`eth1`) a 2 Mbit/s line, the way a broadband provider sells one:
`tbf` (token bucket filter) sends at most `rate`, lets through `burst` bytes at once, and holds what is over
in a first-in, first-out queue for up to `latency` before it drops:

```bash on:inet
tc qdisc replace dev eth1 root tbf rate 2mbit burst 16kbit latency 300ms
```

On `mpls`, take the line to `hq` down, and wait for the controller to move voice:

```bash on:mpls
ip link set eth1 down
```

Both edges must move voice, `br1` toward `srv` and `hq` for the replies. On `ctl`, wait for a line from each,
about ten seconds:

```bash on:ctl
sdwan-ctl log | tail -2
```

```text
03:21:07 br1 voice: mpls -> inet (mpls: loss 12.6 % > 1 %)
03:21:13 hq voice: mpls -> inet (mpls: loss 71.6 % > 1 %)
```

`iperf3` first opens a TCP connection to port 4100 to agree on the test, and voice's class matches only UDP, so that connection gets no mark and
follows `br1`'s main routing table, which Border Gateway Protocol (BGP) fills, not the controller:

```bash on:br1
ip route show 10.0.0.0/24
```

```text
10.0.0.0/24 nhid 35 proto bgp metric 20
	nexthop via 10.201.0.2 dev wgm-hq weight 1
	nexthop via 10.202.0.2 dev wgi-hq weight 1
```

Each connection is hashed onto one of the two next hops; the one through `wgm-hq` leads nowhere, and BGP
keeps it for up to its hold time, 180 seconds here. Expect the first attempts to fail with
`unable to connect to server ... Operation timed out`, and run it again; `--connect-timeout 5000` gives up
after five seconds.

The probes saw the loss in about ten seconds, the
routing table needs up to three minutes: that is why a software-defined wide area network (SD-WAN) steers
by its probes.

<details class="deeper"><summary>Going deeper: where the 180 seconds come from</summary>

BGP notices a dead neighbor only when no message has come for the hold time (RFC 4271 §4.4, §6.5). The
session over the private WAN shows it:

```on:br1
show bgp neighbors 10.201.0.2
```

```text
…
  BGP state = Established, up for 00:12:08
  Hold time is 180 seconds, keepalive interval is 60 seconds
…
```

In a test run, eight connections from `pc1` right after the cut all timed out. Bidirectional Forwarding
Detection (BFD) ends such a session within about a second (`wan-overlay-mesh-mtu` times it, at 300 ms × 3);
this lab leaves BGP on its defaults so the gap shows.

</details>

Then from `pc1`, start a bulk transfer to `srv` in the background, and five seconds later a voice-like
stream: `iperf3 -u` sends UDP, `-b 64k` at 64 kbit/s, `-l 160` in 160-octet payloads (50 a second, like a
G.711 call), to port 4100, inside voice's class:

```bash on:pc1
iperf3 -c 10.0.0.10 -p 5201 -b 10M -t 25 > /tmp/bulk-fifo.log 2>&1 &
sleep 5
iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 10 --connect-timeout 5000 > /tmp/voice-fifo.log 2>&1
tail -4 /tmp/voice-fifo.log
```

```text
[  5]   0.00-10.00  sec  78.1 KBytes  64.0 Kbits/sec  0.000 ms  0/500 (0%)  sender
[  5]   0.00-10.14  sec  78.1 KBytes  63.1 Kbits/sec  7.159 ms  0/500 (0%)  receiver

iperf Done.
```

While a transfer runs, look at the delay itself, with a ping marked EF (`-Q 0xb8`), and at `br1`'s view:

```bash on:pc1
iperf3 -c 10.0.0.10 -p 5201 -b 10M -t 30 >/dev/null 2>&1 &
sleep 12; ping -c 5 -i 0.2 -Q 0xb8 10.0.0.10 | tail -2
```

```text
5 packets transmitted, 5 received, 0% packet loss, time 802ms
rtt min/avg/max/mdev = 163.183/178.774/194.737/12.802 ms
```

```bash on:br1
sdwan-agent paths
```

```text
measured 1 s ago; classes chosen by the controller
tunnel   dscp probes loss % there/back delay there   back jitter there   back
wgi-hq     46     83      0        0/0      209.66   1.26          9.6   1.65
wgi-hq      0     82      0        0/0      209.62    1.3        10.24   1.44
wgl-hq     46     10      0        0/0      227.92  34.71        41.09   8.69
wgl-hq      0     10      0        0/0      229.89  32.67        43.34    6.6
wgm-hq     46     88    100        0/0           -      -            -      -
wgm-hq      0     89    100        0/0           -      -            -      -
class bulk: via inet
class voice: via inet
```

```bash on:inet
tc -s qdisc show dev eth1
```

```text
qdisc tbf 811c: root refcnt 5 rate 2Mbit burst 2Kb lat 300ms 
 Sent 16134548 bytes 26344 pkt (dropped 543, overlimits 34642 requeues 0) 
 backlog 0b 0p requeues 0
```

### What happened

No voice packet was lost, but each waited. With a transfer on the line, a ping took 163 to 195 ms there and
back, against about 2 ms on an idle line, and `br1`'s probes took about 210 ms toward `hq`: over voice's
150 ms delay limit, which comes from the planning figure for a call's whole mouth-to-ear budget in G.114, a recommendation of the International Telecommunication Union. The way back
stayed at about 1 ms: the queue is only on the line toward `hq`.

That is the herd: nothing failed on the
Internet path, but moving voice onto the line bulk already filled made voice wait in bulk's queue, and the
`tbf` queue on `inet` can't tell them apart, since every tunnel packet arrives there marked 0. (`dropped 543`:
`tbf` also dropped bulk's packets over its 300 ms, which is how TCP learns to slow down.)

<details class="deeper"><summary>Going deeper: the controller's view of the same queue</summary>

The queue lasts only as long as the transfer. The agent reports to the controller every 2 s, so `sdwan-ctl paths`
on `ctl` shows the same 200-plus ms while the 30 s transfer runs, and a few milliseconds again once it ends. Read
both views within the transfer, or start it again.

</details>

Look at LTE (Long-Term Evolution, the mobile line) too: about 228 ms toward `hq`. LTE is `br1`'s own line, but it reaches `hq` through `hq`'s one
broadband line, the same 2 Mbit/s queue. No path the controller could pick is better, so steering can't help:
the fix has to stop the queue from forming where marks mean nothing.

```quiz
question: "Why did LTE's delay toward hq rise as well, although bulk never used LTE?"
choices:
  - text: "LTE reaches hq through hq's broadband line, where bulk's queue is"
    correct: true
    why: "The tunnel over LTE ends at hq's Internet address, so its packets wait in inet's queue toward hq, as the Internet tunnel's do."
  - text: "The LTE line itself filled up with probes"
    why: "LTE carries one probe a second per mark here; its own line has room. Its delay rose in the same queue as the Internet's."
  - text: "The controller moved bulk to LTE"
    why: "Bulk's list doesn't have LTE: class bulk stays via inet."
```

## Part 4: a queue of your own

```show
title: The queue moves to the edge
text: Step through cake on br1's tunnel interface, a little under the line's rate.
simplifies: cake's four tins drawn as two lanes, voice and the rest.
start:
  ports: {inet:eth1: {text: "2 Mbit/s FIFO", tone: warn}}
simulate:
  - caption: br1 sends no faster than 1.8 Mbit/s into wgi-hq, so packets queue in br1, before encryption, where voice still reads EF.
    ports: {br1:eth3: {text: "cake on wgi-hq", tone: info}}
  - caption: cake's Voice tin goes first. Bulk waits on the edge, where only bulk is slowed.
    send: [{path: [br1, inet, hq], label: "voice first", color: "#e8590c"}, {path: [br1, inet, hq], label: "bulk", color: "#868e96", at: 0.5}]
  - caption: inet's line never fills, so its queue stays empty for both.
    ports: {inet:eth1: {text: "queue empty", tone: ok}}
```


**Predict.** If `br1` sends into `wgi-hq` a little slower than 2 Mbit/s, where will bulk's packets wait now,
and what will voice's ping show?

**Task 4.** Shape `br1`'s Internet tunnel with `cake`, and record the same test again.

`cake` is a shaper and a scheduler in one: `bandwidth 1800kbit` sends at most 1.8 Mbit/s, a little under the
line's 2, so the line never fills and the queue stays on `br1`; `diffserv4` sorts packets into four tins by
their DSCP, and Voice (EF among them) goes first. On `wgi-hq` the packets are still the inner ones, with
voice's EF; WireGuard adds 60 octets to each later (Concepts), which the 200 kbit/s of room more than covers
for packets this size:

```bash on:br1
tc qdisc replace dev wgi-hq root cake bandwidth 1800kbit diffserv4
```

Run the same test from `pc1`, into `/tmp/bulk-edge.log` and `/tmp/voice-edge.log`, and the ping again:

```text
[  5]   0.00-10.00  sec  78.1 KBytes  64.0 Kbits/sec  0.000 ms  0/500 (0%)  sender
[  5]   0.00-10.01  sec  78.1 KBytes  63.9 Kbits/sec  1.977 ms  0/500 (0%)  receiver

iperf Done.
```

```text
5 packets transmitted, 5 received, 0% packet loss, time 802ms
rtt min/avg/max/mdev = 3.270/5.022/6.406/1.299 ms
```

```bash on:br1
tc -s qdisc show dev wgi-hq
```

```text
qdisc cake 8120: root refcnt 2 bandwidth 1800Kbit diffserv4 triple-isolate nonat nowash no-ack-filter split-gso rtt 100ms raw overhead 0 
 Sent 5744150 bytes 6923 pkt (dropped 140, overlimits 10931 requeues 0) 
 backlog 0b 0p requeues 0
…
                   Bulk  Best Effort        Video        Voice
…
  pk_delay          0us       1.49ms          0us        266us
  av_delay          0us        999us          0us        148us
…
  pkts                0         5292            0         1771
  bytes               0      5757479            0       185471
…
  drops               0          140            0            0
```

### What happened

The ping dropped from about 179 ms to 5 ms, the stream's jitter from 7.2 to 2.0 ms, and bulk still got
1.68 Mbit/s through, against 1.71 before. `cake`'s counters say why. Voice's packets, and the EF probes, went
into the Voice tin (1,771 packets) and waited 148 µs on average; bulk's went into Best Effort, waited about
1 ms, and lost 140 packets there, on `br1`, which slowed its TCP before `inet`'s line could fill. Bulk is still
the one that waits; only now it waits where the waiting can be chosen.

The lab's test run also put the same `cake` on `eth3`, after the tunnel: same rate, same bytes (the
Explore section below lets you try it). There voice's stream had 2.98 ms of jitter, and the counters showed every packet in Best Effort, waiting 51 ms on
average, the Voice tin empty: on `eth3` every packet is a tunnel packet marked 0, and one tunnel looks like
one flow.

```quiz
question: "cake on eth3 shapes the same bytes at the same rate. Why does it put no packet in its Voice tin?"
choices:
  - text: "On eth3 every packet is a WireGuard packet with an outer DSCP of 0"
    correct: true
    why: "Part 1: the outer header doesn't carry voice's EF. On wgi-hq, before encryption, the marks are still there."
  - text: "cake ignores DSCP on Ethernet interfaces"
    why: "diffserv4 reads the DSCP of any IP packet; on eth3 the DSCP it reads is 0."
  - text: "Voice went over LTE during that run"
    why: "Voice stayed via inet; it was in Best Effort with everything else."
```

## Explore: where the queue is

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run sets `br1`'s shaper from the lever, starts a bulk transfer from `pc1` (or not), and five seconds later
sends a 10 s voice-like stream beside it; the tiles are the jitter and loss `srv` measured on the stream.

1. Leave the shaper on **cake on wgi-hq** and run. **Pin** the run.
2. Set **None** and run: the provider's queue is back. Compare jitter and loss with the pinned run.
3. Set **cake on eth3**: the same shaper, after the tunnel instead of before. Why does it protect voice so
   much less, although it shapes the same bytes at the same rate?
4. Turn the bulk transfer **Off** with no shaper. What does that say about where the trouble came from?
5. **Reset** the levers when you're done: Task 4's cake on `wgi-hq` is back.

## Summary

- A tunnel packet has an inner and an outer IP header, each with its own DSCP. A provider's router can read only the outer one.
- Linux's WireGuard leaves the outer DSCP at 0, so an EF probe and an unmarked one looked the same in your capture on the wire.
- A rule on the edge can mark the outer header, but it sees only addresses and ports. It marks the whole tunnel, whichever classes are inside.
- A queue forms at the bottleneck, and marks matter only in a queue that can read them.
- With the private WAN cut, voice joined bulk on a 2 Mbit/s line and waited in the provider's queue: a ping took about 179 ms. Nothing on that path had failed.
- Steering could not fix it, because the LTE tunnel reaches head office through the same queue.
- Shaping the tunnel's interface a little below the line's rate moved the queue onto the edge, before encryption. The ping fell to 5 ms, and bulk still got 1.68 Mbit/s.
- The same shaper on the physical port, after encryption, saw every packet marked 0 and put nothing in its Voice tin.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Inner header, outer header | the original packet's IP header, and the one the tunnel adds in front | Two IP headers, two marks |
| Uniform model | the tunnel copies the mark between the inner and outer headers | Two IP headers, two marks |
| Pipe model | the outer mark is kept apart from the inner one, and discarded at the tunnel's end | Two IP headers, two marks |
| Bottleneck | the narrowest link on the way, where the queue builds | Where the queue forms |
| Shaping | limiting what an interface sends to a set rate, so that the queue forms where you choose | Where the queue forms |
| Queueing discipline (qdisc) | the Linux object that queues, orders and drops what an interface sends | Where the queue forms |
| Tin | one of cake's priority tiers, chosen by DSCP | Where the queue forms |
| Self-induced congestion | a path made bad by the traffic that was moved onto it | The herd |

## Verify

```console
labctl check paths-steer-overlay-qos
```

## Security lens

- WireGuard leaves the outer DSCP at 0 on purpose: a copied mark tells anyone on the path which tunnel
  packets are calls, even though their contents are encrypted. Copying or re-marking trades a little of that
  privacy for the provider's priority; decide it per transport, not by default.
- An outer mark is an instruction to the provider's queues, and a provider honors EF only up to what the
  contract buys. Marking a whole tunnel EF, as Task 2 does, sends bulk as EF too whenever bulk shares that
  tunnel, and spends the EF the contract allows on traffic that didn't need it.
- Never trust marks coming in from the far side: an edge that copies the outer DSCP into the inner packet
  when it decapsulates lets anyone who can reach the tunnel's port decide what is urgent on your LAN
  (strongSwan's reason for copying only outward by default).

## Further consideration

1. Products give each class a tunnel of its own, or copy the inner mark outward, so that a provider's queue
   can tell classes apart. What does each cost in tunnels, keys and state on a hub with a hundred branches?
2. Duplication sends voice twice. On a line that is full, as in Part 3, what would the copies do, and to
   which class first?
3. The shaper's rate is a guess at the line's real rate. What happens when the guess is too high by 10%, and
   when it is too low? How could an edge measure the real rate, and how often?
4. When the private WAN failed, bulk stayed on the Internet and voice joined it. What could the intent say so
   that, at that moment, bulk gave voice room instead?

## Reference

- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): Nichols, Blake, Baker and Black, December 1998; the DS field and the DSCP, §3 (Concepts)
- [RFC 2983](https://www.rfc-editor.org/rfc/rfc2983.html): Black, Differentiated Services and tunnels, October 2000; abstract (insufficient guidance in RFC 2475); the uniform and pipe models, §3.1; re-marking at the ingress, §4 (Introduction, Concepts, Part 2)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): Expedited Forwarding, DSCP 46 (Concepts)
- [RFC 8622](https://www.rfc-editor.org/rfc/rfc8622.html): the Lower-Effort per-hop behavior, a mark for bulk (Concepts)
- [Linux, drivers/net/wireguard/send.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/drivers/net/wireguard/send.c): the outer header gets only the inner packet's ECN bits (Concepts, Part 1)
- [WireGuard protocol](https://www.wireguard.com/protocol/): the data message's 16 octets of header and 16 of authentication tag (Concepts)
- [strongSwan swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `copy_dscp`, `out` by default (Concepts, Security lens)
- [tc-cake(8)](https://man7.org/linux/man-pages/man8/tc-cake.8.html): `bandwidth`, `diffserv4` and its tins, flow isolation, AUTHORS (Jonathan Morton principal author) (Concepts, Part 4)
- Høiland-Jørgensen, Täht and Morton, [Piece of CAKE: A Comprehensive Queue Management Solution for Home Gateways](https://arxiv.org/abs/1804.07617), arXiv, 2018: abstract (bottleneck in legacy systems that cannot be upgraded, shaping and DiffServ in one system) (Concepts, fold)
- [RFC 8289](https://www.rfc-editor.org/rfc/rfc8289.html): Nichols, Jacobson, McGregor and Iyengar, Controlled Delay Active Queue Management, January 2018, §1 (the persistently full buffer since the early 80s, bufferbloat), §3 (queues form facing bottleneck links) (Concepts and its fold)
- [RFC 8290](https://www.rfc-editor.org/rfc/rfc8290.html): Hoeiland-Joergensen, McKenney, Taht, Gettys and Dumazet, FQ-CoDel, January 2018, §1 (developed in the bufferbloat community effort, in the mainline Linux kernel) (Concepts, fold)
- [tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html): `rate`, `burst`, `latency` (Part 3)
- [tc-htb(8)](https://man7.org/linux/man-pages/man8/tc-htb.8.html) and [tc-fq_codel(8)](https://man7.org/linux/man-pages/man8/tc-fq_codel.8.html): the classic shaper and queue (Concepts)
- [nftables wiki: setting packet metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_metainformation): `ip dscp set` (Part 2)
- [iperf3](https://software.es.net/iperf/invoking.html): `-u`, `-b`, `-l`, `--connect-timeout`, the receiver's jitter and loss (Parts 3 and 4)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html) §4.4 and §6.5: the hold time, and the session closed when it runs out with no message (Part 3)
- Lab run on Dec 25: every output above
- Lab run on Dec 26 (dispatch capture): `br1`'s paths.json and the controller's copy of `br1`'s report sampled every 2 s through a 40 s transfer (both rose from about 3 ms to about 260 ms within the same report)
