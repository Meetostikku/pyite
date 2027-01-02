# What a tunnel hides: a smaller MTU, and a path that dies quietly

## Introduction

**Where the series stands.** The `wan-overlay-mesh` series builds a Software-Defined Wide Area
Network (SD-WAN) overlay on six sites; its first lab, `wan-overlay-mesh-hub-spoke`, tells the
series' story. The overlay now carries staff and guests, and a controller runs it.

**The problem this lab solves.** A tunnel hides two things from the networks around it. Every packet
in it is bigger than the one that went in, so the tunnel carries smaller packets than the Local Area
Networks (LANs) on either side: its maximum transmission unit (MTU) is smaller. And a tunnel never
goes down by itself, so when a provider silently stops delivering, the edges keep sending into it
until the routing protocol's timers run out.

**Where it came from.** The fixes are old. The case against chopping packets into fragments, path
MTU discovery and the Transmission Control Protocol's (TCP) maximum segment size all date from the
1980s and 1990 (their story is in `wan-reading-overlay-scale`), and fast failure detection from 2010
(in `wan-reading-sd-wan`). A fold in Concepts adds what one of path MTU discovery's authors wrote
about fragmentation nearly thirty years later.

**Where this lab fits.** This is the seventh and last lab of the series, after
`wan-overlay-mesh-segments`. You break large downloads, fix them on the edges, and let the
controller turn on fast failure detection. `wan-overlay-troubleshooting` then closes the SD-WAN
overlays module.

## Before you start

- The labs of this series so far: the overlay between six sites, run by the controller, with staff traffic on hub and spoke.
- The reading on Software-Defined Wide Area Networks (SD-WAN): the headers a WireGuard tunnel adds to each packet.
- Transmission Control Protocol (TCP) basics: the opening handshake, segments, and resending what is lost.
- The lab on building SD-WAN by hand helps for Part 3, which uses the same fast failure detection.

## Scenario

The overlay carries staff and guests, and the controller runs it. Two things a tunnel hides are left. Every
packet in a tunnel is bigger than the one that went in, so the tunnel carries smaller packets than the Local Area Networks
(LANs) around it. And a tunnel never goes down: when a provider silently stops delivering, the edges keep sending
into it until Border Gateway Protocol (BGP) gives up.

In this lab head office's server `srv` gets a host firewall that breaks large
downloads to branch 1, you fix that on the edges, and then the controller turns on Bidirectional Forwarding Detection (BFD) so a dead path leaves
the routing table without waiting minutes for BGP's own timers.

`srv` (`10.0.0.10`) serves a 2-megabyte file, `http://10.0.0.10/report.bin`. The staff segment is hub and spoke
since the controller lab: `pc1`'s traffic to `srv` crosses `br1`'s tunnels to `hq`, `wgm-hq` over the
private Wide Area Network (WAN) and `wgi-hq` over the Internet.

## Concepts for this lab

### MTU: the largest packet a link carries

A link's **maximum transmission unit** (MTU) is the largest Internet Protocol (IP) packet it carries in one piece: 1500 bytes on
most Ethernet links, and 9500 on this lab's links (`ip link show eth1` on `pc1` says `mtu 9500`). A tunnel adds its own headers around each packet, and the result has to fit the
link below.

For WireGuard over IPv4 that is 60 bytes: an outer IPv4 header (20), User Datagram Protocol (UDP) (8), WireGuard's data
header (16) and the authentication tag (16), as in `wan-reading-sd-wan`. Linux gives a new WireGuard
interface an MTU of 1420, which is 1500 minus 80: room for an outer IPv6 header too (40 bytes instead of 20),
so the tunnel fits a 1500-byte underlay.

So `pc1` may send 9500-byte packets on its LAN, but `br1` can put at
most 1420 bytes into a tunnel.

### Path MTU Discovery, and how it breaks

Why not just let intermediate routers chop oversized packets into fragments? Request for Comments (RFC) 8900 lists the trouble:
only the first fragment carries the transport ports, so stateless firewalls must either accept or block
all later fragments, and equal-cost multipath and stateless load balancers lose the ports they hash on.

**Path MTU Discovery** (PMTUD, RFC 1191) avoids fragmentation by finding the largest size that fits. TCP on
Linux does it by default, which means its segments carry the **Don't Fragment** (DF) bit
([IP_MTU_DISCOVER(2const)](https://man7.org/linux/man-pages/man2/IP_MTU_DISCOVER.2const.html)). The router that
can't forward the packet drops it and sends the sender an Internet Control Message Protocol (ICMP)
"destination unreachable, fragmentation needed" message (type 3, code 4) with the MTU of its next link. The
sender remembers that MTU for the destination and sends smaller packets from then on. The whole repair
rides on one ICMP message getting back to the sender.

If something on the way drops that message, a firewall that drops every ICMP "destination unreachable" for
instance, the sender never learns. It sends a full-size segment, the router drops it, it sends it again after
a timeout, the same size: a **PMTUD black hole** (RFC 2923 §2.1). The handshake and small requests work,
because their packets are small, and the big transfer hangs. Users say "the page starts and never finishes".

<details class="deeper"><summary>Going deeper: path MTU discovery, then and later</summary>

RFC 1191's story, from Kent and Mogul's 1987 paper to the Working Group of 1990, is in
`wan-reading-overlay-scale`. Its acknowledgements add a detail: two short paragraphs by Geof Cooper
set out the basic ideas that took the group months to reinvent
([RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html)).

Looking back in 2019, Mogul and Kantarjiev wrote that approaches such as PMTUD reduced how often
fragmentation happens, but that fragmentation's issues still lurk
([Mogul and Kantarjiev, 2019](https://ccronline.sigcomm.org/2019/ccr-october-2019/retrospective-on-fragmentation-considered-harmful/)).

</details>

You can measure a path's MTU yourself with `ping -M do -s <size>`: `-M do` sets DF and never fragments, `-s`
is the size of the ICMP data, and the packet on the wire is that plus 28 bytes (an 8-byte ICMP header and a
20-byte IP header).

### MSS clamping: tell TCP in the handshake

TCP announces its **maximum segment size** (MSS) in its first packet, the synchronize (SYN): the largest data
it will accept in one segment, normally the MTU minus 40 bytes of IP and TCP headers (RFC 9293 §3.7.1). On this lab's
LANs it is 9460, and `srv` sends `pc1` segments far bigger than any tunnel takes.

An edge that forwards the handshake can lower the MSS it carries to what its own tunnel fits; both ends
then send small enough segments from the first byte, and no ICMP is needed. That is **MSS clamping**. In
nftables the rule is `tcp flags syn tcp option maxseg size set rt mtu`: on a handshake packet
(`tcp flags syn`), set the MSS option (`tcp option maxseg size set`) from the MTU of the route the packet
takes (`rt mtu`, minus the 40 bytes of headers).

Clamping fixes the problem at the edge, without changing the servers behind it, but its trade-off is scope:
MSS exists only in TCP, so anything else (such as UDP datagram traffic) still needs PMTUD.

Packetization
Layer PMTUD (RFC 4821 for TCP, RFC 8899 for datagram protocols) is the other cure: it doesn't depend on
ICMP, which RFC 8899 notes can be rate limited or filtered by firewalls, and which an on-path attacker could
forge. Instead the sender probes with larger packets itself and learns from the transport protocol whether
they arrived.

### BFD: noticing a path that went quiet

A WireGuard interface has no link state: it stays up whether or not anything comes back. When a provider
stops delivering, BGP over the tunnel notices only when its **hold time** runs out with no keepalive: 180
seconds with the traditional defaults of FRRouting (FRR), keepalives every 60. BGP's timers are coarse: RFC 4271 §4.4
calls one third of the hold time a reasonable maximum gap between keepalives, and forbids sending them more
than once per second. The RFC doesn't say why.

RFC 5880 §1 says routing protocols' hello mechanisms detect failures no faster than about a second, and
that they detect a failure between the routing protocol engines rather than the forwarding path. **BFD**
(RFC 5880; over one IP hop, RFC 5881) was written as a low-overhead detector for the forwarding path that
any protocol can share.

It sends small packets in both directions, by default every 300 ms in FRR, and declares the path
down after a **detect multiplier** of 3 intervals with none: 900 ms. It then tells BGP, which drops the session
and its routes.

Detection is not the whole failover time. In FRR 10.4.1, a neighbor with no hold time of its own configured
first waits a **BFD hold time**, 30 seconds by default, and only then does BGP close the session
([FRR 10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c)). The lab on building
SD-WAN by hand saw that wait and shortened it. The controller here sets neither timer, so the Explore at the end of this lab times the wait in this setup.

In an overlay the BFD packets run inside the tunnel, so they test exactly the path
the traffic takes.

## Part 1: the tunnel's MTU, and a black hole

```show
title: A packet too big for the tunnel
text: Step through a full-size packet from srv meeting hq's tunnel to br1, with and without srv's firewall.
simplifies: One tunnel is drawn; both of hq's tunnels to br1 have an MTU of 1420.
simulate:
  - caption: srv sends a full-size segment with DF set to pc1. hq would have to put it into wgi-br1, whose MTU is 1420.
    send:
      - {from: srv, to: hq, label: "too big, DF", color: "#e8590c", pdu: {proto: "TCP segment", Size: "up to 9500 bytes", DF: "set"}}
    ports: {hq:eth3: {text: "wgi-br1: MTU 1420", tone: warn}}
  - caption: hq drops it and answers with ICMP type 3, code 4, carrying the MTU 1420. srv remembers it and sends 1420-byte packets from now on.
    send:
      - {from: hq, to: srv, label: "frag needed, mtu 1420", color: "#1c7ed6", pdu: {proto: "ICMP", Type: "3 (destination unreachable)", Code: "4 (fragmentation needed)", Next-hop MTU: "1420"}}
  - caption: With srv's firewall dropping destination unreachable, the message never arrives. srv resends the same size, and hq drops it again.
    send:
      - {from: hq, to: srv, label: "frag needed", color: "#1c7ed6", drop: "srv's firewall"}
      - {from: srv, to: hq, label: "same size again", color: "#e8590c", at: 1, drop: "too big"}
```

**Predict.** `pc1` pings `srv` with 1472 bytes of data and DF set: a 1500-byte packet. Who answers, and with
what?

**Task 1.** On `pc1`, find the largest packet that crosses `br1`'s tunnels, then write it (data plus 28) to
`/root/answers/tunnel-mtu`:

```bash on:pc1
ping -M do -c2 -W1 -s 1472 10.0.0.10
ping -M do -c2 -W1 -s 1392 10.0.0.10
ping -M do -c2 -W1 -s 1393 10.0.0.10
ip route get 10.0.0.10
```

```text
ping: local error: message too long, mtu=1420
PING 10.0.0.10 (10.0.0.10) 1472(1500) bytes of data.
From 10.1.0.1 icmp_seq=1 Frag needed and DF set (mtu = 1420)
…
PING 10.0.0.10 (10.0.0.10) 1392(1420) bytes of data.
1400 bytes from 10.0.0.10: icmp_seq=1 ttl=62 time=2.21 ms
…
ping: local error: message too long, mtu=1420
ping: local error: message too long, mtu=1420
PING 10.0.0.10 (10.0.0.10) 1393(1421) bytes of data.
…
10.0.0.10 via 10.1.0.1 dev eth1 src 10.1.0.10 uid 0
    cache expires 575sec mtu 1420
```

Each `local error` line is `pc1` itself refusing to send: it has already learned the path MTU from `br1`'s
answer. `ping` writes those lines to its error output, which is why they appear above the `PING` line.

```bash on:pc1
mkdir -p /root/answers && echo 1420 > /root/answers/tunnel-mtu
```

### What happened

`br1` answered the 1500-byte ping itself, "Frag needed", with the MTU of the tunnel. 1392 bytes of data
(1420 on the wire) got replies; 1393 didn't fit. `ip route get` shows that `pc1` now remembers `mtu 1420` for
`srv`, for a while (`expires`): that is PMTUD working, from the router nearest the sender.

**Task 2.** Now the other direction. IT rolls out a host firewall to `srv` that drops every ICMP "destination
unreachable". Apply it, make `srv` forget any path MTU it has learned, and ping `pc1` the same way from `srv`:

```bash on:srv
nft add table inet hostfw
nft 'add chain inet hostfw input { type filter hook input priority filter; policy accept; }'
nft add rule inet hostfw input icmp type destination-unreachable counter drop
ip route flush cache
ping -M do -c2 -W1 -s 1472 10.1.0.10
ping -M do -c2 -W1 -s 1392 10.1.0.10
nft list chain inet hostfw input
```

```text
PING 10.1.0.10 (10.1.0.10) 1472(1500) bytes of data.

--- 10.1.0.10 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1089ms
PING 10.1.0.10 (10.1.0.10) 1392(1420) bytes of data.
1400 bytes from 10.1.0.10: icmp_seq=1 ttl=62 time=2.23 ms
…
		icmp type destination-unreachable counter packets 186 bytes 107136 drop
```

Then download the report from `pc1` (or run **pc1 downloads report.bin** from **Tests**):

```bash on:pc1
curl -s -o /dev/null -m 10 -w 'bytes %{size_download} in %{time_total} s\n' http://10.0.0.10/report.bin
```

```text
bytes 0 in 10.001899 s
```

`tcpdump -nni eth1` on `hq` during the download shows why (trimmed):

```text
10.0.0.10.80 > 10.1.0.10.39216: Flags [S.], … options [mss 9460,sackOK,TS val 1917499010 ecr 3339965652,nop,wscale 7], length 0
10.0.0.10.80 > 10.1.0.10.39216: Flags [P.], seq 1:207, … length 206: HTTP: HTTP/1.0 200 OK
10.0.0.10.80 > 10.1.0.10.39216: Flags [.], seq 207:9655, … length 9448: HTTP
10.0.0.1 > 10.0.0.10: ICMP 10.1.0.10 unreachable - need to frag (mtu 1420), length 556
10.0.0.10.80 > 10.1.0.10.39216: Flags [.], seq 9655:19103, … length 9448: HTTP
10.0.0.1 > 10.0.0.10: ICMP 10.1.0.10 unreachable - need to frag (mtu 1420), length 556
```

### What happened

From `srv`, the big ping got no answer at all: `hq` sent its "fragmentation needed", and the firewall's
counter shows it dropped it. The 1392-byte ping, which fits, came back. The download is the same story at
TCP's scale: the handshake and the request are small and pass, and every full-size segment from `srv` dies at
`hq`. Silence is the symptom of a black hole: no error, just nothing.

```quiz
question: "pc1's SYN to srv carries an MSS of 9460. What size are the packets srv sends back with the report?"
choices:
  - text: "Up to 9500 bytes: 9460 of data plus 40 of IP and TCP headers, too big for hq's tunnel to br1"
    correct: true
    why: "srv sends what pc1 said it accepts. Only an ICMP message, or a lower MSS in the handshake, makes it send less."
  - text: "1420 bytes, because srv knows about the tunnel"
    why: "srv knows only its own LAN's MTU and what the handshake or an ICMP message tells it."
  - text: "9440 bytes: 9500 minus WireGuard's 60"
    why: "Nobody tells srv about WireGuard's overhead, and the tunnel's MTU is 1420."
```

## Part 2: MSS clamping on the edges

```show
title: The edges lower the MSS in the handshake
text: Step through pc1's handshake with srv crossing two edges that clamp the MSS.
simulate:
  - caption: pc1's SYN says MSS 9460. br1 forwards it into a tunnel with MTU 1420 and rewrites the MSS to 1420 − 40 = 1380.
    send:
      - {path: [pc1, br1, inet, hq, srv], label: "SYN, MSS 9460 → 1380", color: "#2b8a3e", pdu: {proto: "TCP SYN", MSS: "1380"}, new: [MSS]}
  - caption: srv's SYN-ACK says 9460. hq forwards it into its tunnel to br1 and rewrites it to 1380 too.
    send:
      - {path: [srv, hq, inet, br1, pc1], label: "SYN-ACK, MSS 9460 → 1380", color: "#2b8a3e"}
  - caption: Both ends now send at most 1380 bytes of data, 1420-byte packets, which fit. No ICMP is needed, so srv's firewall doesn't matter any more.
    send:
      - {path: [srv, hq, inet, br1, pc1], label: "report.bin, 1420-byte packets", color: "#e8590c"}
```

**Predict.** A clamp on `br1` alone: which direction of a transfer does it fix, `srv` to `pc1` or `pc1` to
`srv`?

**Task 3.** On every edge (`hq`, `hub2`, `br1`, `br2`, `br3`, `br4`), clamp the MSS of every handshake it
forwards. On `br1`:

```bash on:br1
nft add table inet mss
nft 'add chain inet mss forward { type filter hook forward priority mangle; policy accept; }'
nft add rule inet mss forward tcp flags syn counter tcp option maxseg size set rt mtu
```

The same three lines on the other five edges. `priority mangle` runs the chain before the filter chains, as
the nftables wiki does for packet changes. Download again, and catch `srv`'s SYN-ACK as it reaches `pc1`:

```bash on:pc1
rm -f /tmp/synack; timeout 12 tcpdump -lc1 -nvi eth1 'src host 10.0.0.10 and tcp[13] & 2 != 0' > /tmp/synack 2>/dev/null & sleep 1; curl -s -o /dev/null -m 10 -w 'bytes %{size_download} in %{time_total} s\n' http://10.0.0.10/report.bin; wait; cat /tmp/synack
```

```text
bytes 2000000 in 0.176312 s
21:50:46.805992 IP (tos 0x0, ttl 62, id 0, offset 0, flags [DF], proto TCP (6), length 60)
    10.0.0.10.80 > 10.1.0.10.47620: Flags [S.], cksum 0xd20b (correct), seq 2029475502, ack 3212715539, win 56688, options [mss 1380,sackOK,TS val 2711166975 ecr 1651503386,nop,wscale 7], length 0
```

`tcpdump` waits in the background for one packet (`-c1`) from `srv` with the SYN flag set (`tcp[13] & 2 != 0`:
byte 13 of the TCP header holds the flags) and writes it to a file; `curl` downloads meanwhile; `wait` lets
`tcpdump` finish, and `cat` prints what it caught.
`nft list table inet mss` on `br1` counts the handshake packets it changed:

```text
		tcp flags syn counter packets 4 bytes 240 tcp option maxseg size set rt mtu
```

### What happened

The whole report arrived with `srv`'s firewall still in place. The clamp on `br1` lowered the MSS in `pc1`'s
SYN, so `srv` sends segments that fit `hq`'s tunnel: that fixes downloads (the Predict's answer). The clamp on
`hq` lowered it in `srv`'s SYN-ACK, so `pc1`'s uploads fit `br1`'s tunnel. `rt mtu` reads the route each
packet takes: on `hq` a SYN going to `srv` leaves by `eth1`, MTU 9500, and is left alone.

```quiz
question: "After the clamp, a branch user's video call (UDP) to head office uses 1500-byte packets. What happens?"
choices:
  - text: "The clamp doesn't touch UDP; those packets still depend on fragmentation or PMTUD"
    correct: true
    why: "MSS is a TCP option. UDP applications need PMTUD, or their own probing (RFC 8899), or smaller packets."
  - text: "The clamp shrinks the UDP packets to 1420 bytes"
    why: "nftables changes the MSS option in TCP handshakes only; it can't resize a datagram."
  - text: "The edges fragment them, as for TCP"
    why: "The edges dropped the TCP segments because DF was set; whether a datagram is fragmented depends on its own DF bit."
```

## Part 3: BFD over the overlay, rendered by the controller

```show
title: A silent private WAN, with BFD
text: Step through mpls dropping everything between br1 and hq while every link stays up.
simplifies: hq's side is drawn once; it detects the silence the same way.
simulate:
  - caption: br1 and hq send each other a BFD packet every 300 ms inside wgm-hq, beside BGP's keepalives every 60 s.
    send:
      - {path: [br1, mpls, hq], label: "BFD", color: "#1c7ed6", pdu: {proto: "BFD Control", Dst port: "UDP 3784", Interval: "300 ms", Detect mult: "3"}}
  - caption: mpls drops everything between br1's and hq's private-WAN addresses. Every interface stays up.
    send:
      - {path: [br1, mpls], label: "BFD", color: "#1c7ed6", drop: "silent provider"}
    links: {mpls:eth2: blocked}
  - caption: After three intervals with nothing from hq, br1's BFD declares the session down and tells BGP. Once BGP closes the session over wgm-hq, the route to 10.0.0.0/24 keeps only wgi-hq.
    ports: {br1:eth2: {text: "BFD down", tone: bad}, br1:eth3: {text: "wgi-hq only", tone: ok}}
  - caption: Without BFD, BGP keeps sending into wgm-hq until its hold time of 180 s runs out since the last keepalive.
    ports: {br1:eth2: {text: "hold timer", tone: warn}}
```

**Task 4.** On `ctl`, turn BFD on in the intent, look at what `br1` would get, and publish:

```bash on:ctl
echo 'bfd: true' >> /etc/sdwan/intent.yaml
sdwan-ctl render br1
sdwan-ctl publish
```

`bfd: true` is a key of this lab's controller: it adds `neighbor <address> bfd` to every BGP session of the
default segment, which runs a BFD session over that session's tunnel with FRR's default timers. Within a few
seconds every agent has applied it:

```on:br1
show bfd peers brief
show bfd peers
```

```text
 neighbor 10.201.0.2 timers connect 5
 neighbor 10.201.0.2 bfd
…
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
3897218260 10.202.0.3                               10.202.0.2                              up
2724965580 10.201.0.3                               10.201.0.2                              up
…
	peer 10.201.0.2 local-address 10.201.0.3 vrf default interface wgm-hq
		Status: up
		Local timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
```

The first two lines are from `sdwan-ctl render br1`, the rest from `br1`.

**Predict.** If `mpls` drops everything between `br1` and `hq`, how long until `br1` stops using `wgm-hq`?
And `hq`, which also hears nothing from `br1`?

**Task 5.** Silence the private WAN between `br1` and `hq` on `mpls` (every link stays up), look at `br1`,
then give the path back:

```bash on:mpls
nft add table ip cut
nft 'add chain ip cut silence { type filter hook forward priority -10; policy accept; }'
nft add rule ip cut silence ip saddr 172.16.1.2 ip daddr 172.16.0.2 drop
nft add rule ip cut silence ip saddr 172.16.0.2 ip daddr 172.16.1.2 drop
```

```bash on:br1
vtysh -c 'show bfd peers brief'
ip route show 10.0.0.0/24
```

```bash on:mpls
nft delete table ip cut
```

```bash on:br1
vtysh -c 'show bfd peers counters'
```

### What happened

Nothing on `br1` changed state when `mpls` went silent: both tunnel interfaces stayed up. BFD on `br1` heard
nothing from `hq` over `wgm-hq` for three 300 ms intervals, declared the session down and told BGP, which
drops its session over that tunnel once FRR's BFD hold time is over; the route to `10.0.0.0/24` then keeps
only `wgi-hq`. `hq` does the same from
its side. If you looked right after the cut, the route may still have had both tunnels.

The counters keep the evidence: `Session down events` for `10.201.0.2`. Explore below times both
ends, with BFD and without.

```quiz
question: "Why does the controller render BFD with each BGP neighbor, instead of the edges watching their WireGuard handshakes?"
choices:
  - text: "BFD tells BGP directly, so the session and its routes go together, long before the hold time runs out"
    correct: true
    why: "A handshake age is only a hint that something else would have to act on; BFD's down event makes BGP close the session."
  - text: "WireGuard handshakes stop when the path is idle, and BFD keeps the tunnel busy"
    why: "Keeping the tunnel busy is not the point; BFD's value is detecting a dead path fast and reporting it."
  - text: "BFD encrypts BGP"
    why: "BGP is already inside the WireGuard tunnel; BFD encrypts nothing."
```

## Explore: a silent path, with BFD and without

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run sets BFD in the controller's intent, silences the private WAN between `br1` and `hq` 15 seconds in, and
reads each end's route once a second until it no longer uses the dead tunnel. A run takes about four minutes.

1. Leave **BFD in the controller's intent** **On** and run. **Pin** the run.
2. Set it **Off** and run again. Compare the two ends' times with the hold time in the tiles.
3. **Reset** the lever when you're done: BFD on, as Task 4 left it.

## Summary

- A WireGuard tunnel adds 60 bytes over IPv4, and Linux gives its interface an MTU of 1420 to leave room for an IPv6 outer header too.
- You found the largest packet with ping and the Don't Fragment bit: 1392 bytes of data plus 28 of headers is 1420.
- Path MTU Discovery depends on one ICMP message reaching the sender. When a firewall drops it, big packets vanish without an error.
- The symptom of the black hole was a download that got no data, though the handshake and the small packets passed.
- MSS clamping lowers the segment size in the handshake, so both ends send packets that fit and no ICMP is needed. It works for TCP only.
- The clamp on one edge fixes one direction: an edge that forwards a SYN limits what the other end will send back.
- A tunnel stays up when its path goes silent. BFD inside the tunnel notices after three missed intervals, about 0.9 seconds, and tells BGP.
- The controller turned BFD on for every session from one line of the intent.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Maximum transmission unit (MTU) | The largest IP packet a link carries in one piece | MTU: the largest packet a link carries |
| Don't Fragment (DF) | The bit that tells routers to drop a too-big packet instead of splitting it | Path MTU Discovery, and how it breaks |
| Path MTU Discovery (PMTUD) | Learning the path's largest packet from the ICMP message of the router that couldn't forward one | Path MTU Discovery, and how it breaks |
| PMTUD black hole | Big packets vanish because that ICMP message never reaches the sender | Path MTU Discovery, and how it breaks |
| Maximum segment size (MSS) | The largest amount of data a TCP end accepts in one segment, announced in its SYN | MSS clamping: tell TCP in the handshake |
| MSS clamping | An edge lowering that value to what its own tunnel fits | MSS clamping: tell TCP in the handshake |
| Hold time | How long BGP waits without a keepalive before it ends the session | BFD: noticing a path that went quiet |
| BFD | A low-overhead detector for the forwarding path that BGP and other protocols can share | BFD: noticing a path that went quiet |
| Detect multiplier | The number of intervals with no packet after which BFD calls the path down | BFD: noticing a path that went quiet |

## Verify

```console
labctl check wan-overlay-mesh-mtu
```

## Security lens

- Dropping all ICMP "destination unreachable" looks like hardening and breaks PMTUD. Allow type 3 code 4
  (and ICMPv6 "packet too big") through; the clamp on the edges covers TCP even where someone doesn't.
- A forged "fragmentation needed" with a tiny MTU could make a host send tiny packets. Linux ignores MTUs
  below `net.ipv4.route.min_pmtu` (552 bytes by default); `sysctl net.ipv4.route.min_pmtu` shows it.
- BFD can make BGP close a session, so a forged BFD Down could too. Here it runs inside the
  WireGuard tunnel, where only the two edges can put packets; single-hop BFD also requires a Time To Live (TTL) of 255
  (RFC 5881 §5), so nothing from farther away is accepted.

## Further consideration

1. The clamp uses the route's MTU, 1420. Over a provider whose own MTU is smaller than 1500, which number
   would you clamp to, and how would you find it?
2. BFD reacts in under a second to three lost packets. On a lossy Internet link, what would a too-eager BFD
   do to the BGP sessions, and which of FRR's settings would you change?

## Reference

- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): Path MTU Discovery, the DF bit and the "fragmentation needed" message with the next hop's MTU (Concepts, Part 1)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html) header and Acknowledgements: J. Mogul (DECWRL) and S. Deering, November 1990; "a product of the IETF MTU Discovery Working Group"; first suggested by Geof Cooper "in two short paragraphs"; reference [5], Kent and Mogul, "Fragmentation Considered Harmful", 1987 (Going deeper: path MTU discovery, then and later)
- J. C. Mogul and C. A. Kantarjiev, ["Retrospective on 'Fragmentation Considered Harmful'"](https://ccronline.sigcomm.org/2019/ccr-october-2019/retrospective-on-fragmentation-considered-harmful/), ACM SIGCOMM Computer Communication Review, October 2019: abstract (Going deeper: path MTU discovery, then and later)
- [IP_MTU_DISCOVER(2const)](https://man7.org/linux/man-pages/man2/IP_MTU_DISCOVER.2const.html) and [Linux ip-sysctl, ip_no_pmtu_disc](https://docs.kernel.org/networking/ip-sysctl.html): Linux does RFC 1191 path MTU discovery on TCP sockets when enabled, and it is enabled by default (Concepts)
- [FRR: basic settings, frr defaults](https://docs.frrouting.org/en/latest/basic.html): traditional profile BGP keepalive 60 s and hold time 180 s (Concepts)
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2.1): PMTUD black holes when ICMP is filtered (Concepts, Part 1)
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html): Packetization Layer Path MTU Discovery, probing without ICMP (Concepts)
- [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): Datagram PLPMTUD, the same for datagram protocols; ICMP filtering and rate limiting (Section 1.1) and forged PTB messages (Section 8) (Concepts, Part 2)
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): TCP's MSS option in the SYN (Concepts, Part 2)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): BFD; [§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1) (why BFD exists: hello times and what they detect) and [§6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4) (detection time) (Concepts, Part 3)
- [RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): BGP KEEPALIVE one-third interval as a reasonable maximum and one-per-second limit (Concepts)
- [RFC 8900](https://www.rfc-editor.org/rfc/rfc8900.html): IP fragmentation considered fragile, §3.4 stateless firewalls and §3.5 multipath and load balancers (Concepts)
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881.html): BFD over one IP hop; [§5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5): TTL 255 (Security lens)
- [WireGuard protocol](https://www.wireguard.com/protocol/): the data message, its header and 16-byte tag (Concepts)
- [Linux drivers/net/wireguard/device.c](https://github.com/torvalds/linux/blob/master/drivers/net/wireguard/device.c): a new interface's MTU, 1500 minus the overhead with an IPv6 outer header (Concepts)
- [nftables wiki: Mangling packet headers](https://wiki.nftables.org/wiki-nftables/index.php/Mangling_packet_headers): `tcp option maxseg size set rt mtu` (Part 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `rt mtu`, chain priorities such as `mangle` (Part 2)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-M do`, `-s` (Concepts, Part 1)
- [Linux ip-sysctl: `min_pmtu`](https://docs.kernel.org/networking/ip-sysctl.html): the smallest path MTU Linux accepts (Security lens)
- [FRR: BFD](https://docs.frrouting.org/en/latest/bfd.html): `neighbor … bfd`, default intervals 300 ms and multiplier 3 (Concepts, Part 3)
- [FRR source, bgpd/bgpd.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `BGP_DEFAULT_HOLDTIME` 180 s, `BGP_DEFAULT_KEEPALIVE` 60 s (Concepts); [bgpd/bgp_bfd.c (10.4.1)](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c): the wait between BFD going down and BGP closing, for a neighbor with no hold time of its own (Concepts, Part 3)
- Lab runs on Dec 25: every output above
