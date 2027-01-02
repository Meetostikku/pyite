# A PMTUD black hole and MSS clamping

## Introduction

**The problem.** In `tcp-segments-latency-pmtud` you saw a sender learn the smallest Maximum Transmission Unit (MTU)
along a path: Path MTU Discovery (PMTUD). It relies on one Internet Control Message Protocol (ICMP) message, Type 3 Code 4 ("fragmentation needed"), to shrink a
Transmission Control Protocol (TCP) sender's segments to fit the 1,400-byte tunnel. (For the TCP
overview, see `tcp-primer`.) Block that single message and TCP breaks in an odd, confusing way.

**Where it came from.** **An old trap.** By September 2000, when Kevin Lahey cataloged TCP's problems with PMTUD, he could
already call the black hole "long-standing" ([Request for Comments (RFC) 2923
§2.1](https://www.rfc-editor.org/rfc/rfc2923.html)).

**PLPMTUD, 2007.** The redesign that needs no ICMP at all, Packetization Layer Path MTU Discovery
(PLPMTUD), came later. Matt Mathis and John Heffner of the Pittsburgh Supercomputing Center published it
in March 2007 ([RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html)).

**Where this lab fits.** This is the second of five labs in the segments and latency series. It
follows `tcp-segments-latency-pmtud` and comes before `tcp-segments-latency-nagle`.

## Before you start

- `tcp-segments-latency-pmtud`: the Maximum Segment Size (MSS), and how "fragmentation needed" tells a sender the path Maximum Transmission Unit (MTU).
- The timeout lab earlier in this module: a sender that gets no answer resends the same segment, and
  doubles its wait each time.

## Scenario

A security review at the data center says "block Internet Control Message Protocol (ICMP), it's used
for scanning". The next morning, the office can open the web server's home page but every download
of `report.bin` hangs. Nothing else changed. In this lab you make that mistake on purpose, see why
only big transfers break, and fix it so that it no longer matters.

## Concepts for this lab

### The PMTUD black hole (Request for Comments (RFC) 2923 §2.1)

Say a firewall drops ICMP Type 3 Code 4 (or ICMPv6 Packet Too Big) on its way back to the sender.
The sender never learns that a link ahead is narrower than 1,500 bytes. What happens next depends
on packet size:

- **Small packets get through.** The three-way handshake (`SYN`/`SYN-ACK`/`ACK`, about 60 bytes
  each), Secure Shell (SSH) logins and tiny Hypertext Transfer Protocol (HTTP) responses (18 bytes)
  are well under 1,400 bytes. They cross the tunnel with no trouble.
- **Full-size packets vanish.** The sender sends a 1,500-byte Internet Protocol (IP) packet with
  Don't Fragment (`DF`) set. `r2` drops it and sends an ICMP error, which the firewall silently
  throws away.
- **The sender tries again, the same way.** Its retransmission timeout (RTO) expires and it resends
  the **exact same 1,500-byte packet**. That is dropped too, again and again, until the application
  gives up with 0 bytes delivered.

**Why it is hard to debug.** Pings and some interactive sessions work, while bulk transfers fail
with the first large packet. There are also several ways to end up in a black hole: routers that
fail to send the message (from kernel bugs to configuration problems), and firewalls misconfigured
to suppress all ICMP messages ([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html)).

### MSS clamping and Packetization Layer Path MTU Discovery (PLPMTUD)

The cleanest fix is always to allow ICMP Type 3 Code 4 (and ICMPv6 Type 2, per RFC 4890 §4.3.1).
But you often don't control every firewall on the Internet. So networks use two defenses that work
even when the message is blocked:

1. **MSS clamping.** A router at the tunnel edge looks at every TCP synchronize (`SYN`) packet it
   forwards. If the advertised MSS is bigger than `tunnel_MTU − 40` (here `1,400 − 40 = 1,360`
   bytes), the router rewrites it down to that.
   - Why it works: the MSS a host *receives* caps what it *sends*. Clamping `client`'s `SYN` to
     1,360 means `server` never sends packets larger than 1,400 bytes. PMTUD is never needed.
   - In this lab: on a Linux router, `nftables` or `iptables` `TCPMSS` rules do the clamping. FRR
     itself is a routing daemon, so here `client` sets `advmss 1360` on its route instead. That
     produces exactly the same `SYN`.
2. **PLPMTUD (RFC 4821).** On Linux you turn it on with `net.ipv4.tcp_mtu_probing`. It spots a
   black hole from repeated timeouts, then probes smaller segment sizes. It needs no ICMP at all.

**Workaround and redesign.** Clamping is frankly a workaround. The Linux kernel's own help text for
it blames providers and servers that block the ICMP message, and lists the symptoms: web browsers
connect and then hang, and remote logins work while file copies stall ([Linux netfilter
Kconfig](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/Kconfig)).

PLPMTUD is the other route. It asks nothing of routers or of the other host, because the sender
learns the size from its own acknowledgments and losses ([RFC 4821
§1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)). The price is time spent probing.

<details class="deeper"><summary>Going deeper: how a Linux router clamps, and what it rewrites</summary>

On a Linux router the clamp is a packet-filter rule that matches forwarded SYNs and rewrites the MSS
option in place. Two common forms (not used in this lab, where FRR routers have no filter rules):

- `iptables -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu`
  sets the MSS to the outgoing route's MTU minus 40 (iptables-extensions(8), `TCPMSS`);
- `nft add rule inet filter forward tcp flags syn tcp option maxseg size set rt mtu` does the same in
  nftables.

Both forms only ever *lower* the MSS, never raise it, and both fix the TCP checksum after editing
the option. They differ when a SYN carries no MSS option at all: iptables' `TCPMSS` adds one (no
larger than 536 bytes for IPv4, the value the receiver would assume anyway), while the nftables rule
leaves the SYN alone, so the receiving host assumes 536 bytes.

Clamping is strictly a TCP fix: it changes nothing for any other protocol crossing the same tunnel.

</details>

<details class="deeper"><summary>Going deeper: how Linux's MTU probing finds the size</summary>

`net.ipv4.tcp_mtu_probing` has three values: 0 (off, the default), 1 (off until a black hole is
suspected) and 2 (always on). With 1, Linux treats repeated retransmission timeouts of full-size
segments as a hint: it drops the connection's segment size to `net.ipv4.tcp_base_mss` (1,024 bytes)
and carries on (another round of timeouts halves it again, down to a floor; v6.8 tcp_mtu_probing()).

Then it searches upward: it sends a single **probe segment** sized halfway between the largest size
known to work and the smallest known to fail. If the probe is acknowledged, the lower bound moves
up; if it is lost, the upper bound moves down. Probing stops once the bounds are within
`tcp_probe_threshold` (8 bytes) and restarts every `tcp_probe_interval` (600 s) in case the path
improved.

Because a lost probe is a normal loss to TCP, the probe is sent only when the congestion window has
room, so it costs little. RFC 8899 applies the same idea to datagram-based transports.

</details>

```mermaid
sequenceDiagram
  participant C as client
  participant R as r2 (MTU 1400)
  participant S as server
  Note over C,S: PMTUD black hole (ICMP Type 3 Code 4 blocked)
  S->>R: 1,500 B data (DF=1)
  R--xS: ICMP frag needed (dropped)
  Note over S: RTO expires, retries same 1,500 B
  S->>R: 1,500 B retry (dropped again)
  Note over C,S: With MSS clamping (mss=1360)
  C->>S: SYN (mss=1360)
  S->>R: 1,400 B data
  R->>C: delivered (no ICMP needed)
```

```show
title: Probing for a size that fits, without ICMP
text: Simulated. Step through PLPMTUD (tcp_mtu_probing) in the same black hole.
simplifies: The probe sizes are simplified; Linux starts from tcp_base_mss and searches between known-good and known-bad sizes.
start:
  ports: {r2:eth2: {text: drops ICMP 3/4, tone: bad}}
simulate:
  - caption: server's 1,500-byte segment is dropped at r2 and the ICMP never arrives, exactly as before.
    send:
      - {path: [server, r2], label: "1500 B", color: "#e8590c", drop: need to frag}
  - caption: With mtu probing on, repeated timeouts on full-size segments make server suspect a black hole. It tries a much smaller segment.
    send:
      - {path: [server, r2, r1, client], label: smaller segment, color: "#2b8a3e"}
      - {path: [client, r1, r2, server], label: ACK, color: "#c2255c", at: 2.1}
  - caption: The small segment is acknowledged, so the path carries at least that much. server probes upward between that size and 1,500 and settles on the largest size that is acknowledged.
    ports: {server:eth1: {text: size found by probing, tone: ok}}
```

## A black hole

Think of the lorry again: the bridge's height sign has been taken down, so every lorry turns back at
the bridge, and the depot never hears why.

**Predict:** you'll drop "fragmentation needed" on its way to `server`. The home page is 18 bytes;
`report.bin` is 300,000. What will `curl` print for each: an error, or a status code and a byte
count? And how many ICMP messages will `r2`'s filter count?

**Task 1.** On `r2`, drop ICMP type 3 code 4 heading to `server`, and clear what `server` learned in
the last lab:

```bash on:r2
tc qdisc replace dev eth2 clsact
tc filter replace dev eth2 egress pref 10 protocol ip flower ip_proto icmp type 3 code 4 action drop
```

```bash on:server
ip route flush cache
```

Then try both downloads, and count what the filter dropped:

```bash on:client
curl -s -m 8 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/
curl -s -m 8 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/report.bin
```

```bash on:r2
tc -s filter show dev eth2 egress | grep -E 'action|Sent'
```

### What happened

```text
200 18 0.043578
200 0 8.008001
	action order 1: gact action drop
	Sent 10030 bytes 17 pkt (dropped 17, overlimits 0 requeues 0)
```

Reading those lines together:

- `200 18 0.043578`: the tiny home page returned HTTP 200 and all 18 bytes in 44 ms.
- `200 0 8.008001`: for `report.bin`, the small HTTP response header crossed (`200`), then the
  first full 1,500-byte data segment hit `r2`'s 1,400-byte link and vanished; `curl` timed out after
  8 seconds with **0 bytes** of file body.
- `dropped 17`: `r2` generated 17 ICMP "fragmentation needed" errors (one for each initial segment
  and retransmission), and the egress `tc` filter dropped every single one before it reached
  `server`.

```show
title: A PMTUD black hole
text: Simulated. Step through a download when the ICMP message never reaches server.
start:
  ports: {r2:eth2: {text: drops ICMP 3/4, tone: bad}}
simulate:
  - caption: The handshake and the small HTTP header are well under 1,400 bytes, so they cross the tunnel and the download seems to start.
    send:
      - {path: [client, r1, r2, server], label: "SYN, GET (small)", color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "200 header (small)", color: "#c2255c", at: 2.1}
  - caption: server's first full 1,500-byte data packet, Don't Fragment set, can't fit r2's 1,400-byte link. r2 drops it and sends ICMP fragmentation needed.
    send:
      - {path: [server, r2], label: "1500 B, DF", color: "#e8590c", drop: need to frag}
  - caption: The ICMP message leaves r2 through eth2, facing server, where a filter drops it. server never hears why its packet vanished.
    send:
      - {path: [r2, server], label: "ICMP mtu 1400", color: "#c92a2a", drop: filter}
  - caption: server's RTO expires and it resends exactly the same 1,500-byte packet, which meets the same fate, again and again, until curl gives up with 0 bytes of the file.
    send:
      - {path: [server, r2], label: "1500 B again", color: "#e8590c", drop: need to frag}
    ports: {client:eth1: {text: 0 bytes · timeout, tone: bad}}
```

**Where did the 17 come from?** Run the `report.bin` download again with a capture on `server`
(`tcpdump -n -tt -i eth1 'tcp src port 80 and greater 1000'`). Cut to the sequence numbers and
lengths, with the time since the first data packet:

```text
0.000  seq 1:1448         length 1448
0.000  seq 1448:2896      length 1448
  ...  (12 new segments in the first flight, up to seq 17376: 9 at 0.000, the rest by 0.063)
0.298  seq 0:1448         length 1448
0.746  seq 0:1448         length 1448
1.649  seq 0:1448         length 1448
3.441  seq 0:1448         length 1448
7.026  seq 0:1448         length 1448
```

Twelve full-size segments (1,448 bytes of data, a 1,500-byte packet) went out in the first 63 ms.
Nine of them left at once: the opening flight of the congestion window. Then `server` heard nothing
back. It resent only the first one, five times, each gap about twice the one before: about 0.45 s,
0.9 s, 1.8 s, 3.6 s. That doubling is the retransmission timeout backing off (RFC 6298 §5, rule
5.5). Twelve plus five is seventeen packets that `r2` refused, and seventeen ICMP messages the
filter dropped. Timings are per run.

`ss -tin sport = :80` on `server`, three seconds into the hang, shows the sender's side of it:

```text
ESTAB 0      108600  192.168.2.10:80   192.168.1.10:58284
	 cubic wscale:7,7 rto:1776 backoff:3 rtt:21.174/7.959 ato:40 mss:1448 pmtu:1500 ... cwnd:1 ssthresh:7 ... unacked:12 retrans:1/3 lost:12 ...
```

- **`mss:1448 pmtu:1500`**: `server` still believes the path carries 1,500 bytes. Nothing has told
  it otherwise; in the previous lab the ICMP message set `pmtu:1400` here.
- **`backoff:3`, `rto:1776`**: three timeouts so far, and the next one is set at 1,776 ms.
- **`cwnd:1`, `unacked:12`, `lost:12`**: after a timeout TCP shrinks its window to one segment and
  marks the whole flight lost, so all it may do is resend the first segment.
- **`Send-Q 108600`**: the rest of the 300,000-byte file waits in the socket buffer behind a packet
  that can never arrive.

```show
title: "Task 1: the same 1,500 bytes, again and again"
text: Simulated, Task 1. Counts and gaps from this lab's capture; timings vary per run.
tables:
  "server: socket (ss -tin)":
    columns: [field, value]
    rows:
      - [pmtu, "1500"]
      - [backoff, "0"]
      - [cwnd, "10"]
  "r2: ICMP filter":
    columns: [counter, value]
    rows:
      - [dropped, "0"]
start:
  ports: {r2:eth2: {text: drops ICMP 3/4, tone: bad}}
simulate:
  - caption: "The handshake, the GET and the 205-byte HTTP header are small, so they cross. curl sees 200 and waits for the body."
    send:
      - {path: [client, r1, r2, server], label: "SYN · GET", color: "#1c7ed6"}
      - {path: [server, r2, r1, client], label: "200 header (205 B)", color: "#c2255c", at: 2.1}
  - caption: "server sends its first flight: 12 segments of 1,448 bytes of data, 1,500-byte packets with DF. r2's eth1 carries only 1,400, so r2 drops all 12 and answers each with ICMP fragmentation needed."
    send:
      - {path: [server, r2], label: "12 × 1500 B, DF", color: "#e8590c", drop: "need to frag (MTU 1400)", pdu: {proto: TCP, Length: "1448 data", Flags: "DF", Destination: 192.168.1.10}, tag: [Length]}
  - caption: "Each ICMP message is addressed to server and leaves r2 through eth2, where the tc filter drops it. server never learns the path MTU."
    send:
      - {path: [r2, server], label: "ICMP 3/4 · mtu 1400", color: "#c92a2a", drop: "tc filter", pdu: {proto: ICMP, Type: "3 (unreachable)", Code: "4 (frag needed)", Next-hop MTU: "1400"}, tag: [Code, Next-hop MTU]}
    tables: {"r2: ICMP filter": {set: [[dropped, "12"]]}}
  - caption: "No ACK arrives. The retransmission timer fires, cwnd drops to 1, and server resends seq 0:1448, still 1,500 bytes, still pmtu 1500 in its socket."
    send:
      - {path: [server, r2], label: "retry 1500 B", color: "#e8590c", drop: "need to frag"}
    tables: {"server: socket (ss -tin)": {set: [[backoff, "1"], [cwnd, "1"]]}, "r2: ICMP filter": {set: [[dropped, "13"]]}}
  - caption: "Four more retries, each wait about twice the last. After 8 seconds curl gives up with 0 bytes: 12 + 5 = 17 packets refused, 17 ICMP messages dropped."
    send:
      - {path: [server, r2], label: "retry 1500 B", color: "#e8590c", drop: "need to frag"}
    tables: {"server: socket (ss -tin)": {set: [[backoff, "5"]]}, "r2: ICMP filter": {set: [[dropped, "17"]]}}
    ports: {client:eth1: {text: "0 bytes · timeout", tone: bad}}
```

```show
title: server's full-size packets arriving at r2
text: Live. Run the report.bin download while the card is active; the same 1,448-byte segment comes back with growing gaps.
live:
  link: r2:eth2
  filter: tcp src port 80 and greater 1400
  label: "1500 B, DF"
  color: "#e8590c"
```

**What if the sender could find the size itself?** Linux's PLPMTUD (the Concepts fold on MTU
probing) needs no ICMP. Turn it on at `server`, keep `r2`'s filter, and download again:

```bash on:server
sysctl -w net.ipv4.tcp_mtu_probing=1
ip route flush cache
```

```text
200 300000 3.994122
```

All 300,000 bytes, in about 4 seconds instead of a hang (3.99 and 4.02 s in our two runs). The
capture on `server` shows how, data lengths in time order (one run; the other was within 40 ms):

```text
0.000   15 × 1448     first flight, then timeouts
3.438   63 × 1024     black hole suspected: drop to tcp_base_mss and carry on at 1,024
3.684   1236          probe: acknowledged
3.705   1342          next probe: acknowledged, new size
3.725   1395          probe: too big, lost
3.767   1368          probe: too big, lost
3.808   1354          probe: too big, lost
3.869   66 × 1347     settled
```

(Counts summarized.) Reading it in order:

- After about 3.5 s of timeouts, `server` falls back to `tcp_base_mss` (1,024), and the transfer
  moves at once.
- Then it probes upward, between what got through and what didn't. 1,236 and 1,342 are
  acknowledged. 1,395, 1,368 and 1,354 vanish into the black hole.
- It settles at 1,347 bytes of data. That is one short of the real limit of 1,348, and within
  `tcp_probe_threshold`.
- `r2`'s filter dropped another 18 or 19 ICMP messages this time; none were needed. (Its counter
  keeps the first hang's 17, so it reads about 36.)

Exact probe sizes and timings vary per run. Turn probing off again before Task 2
(`sysctl -w net.ipv4.tcp_mtu_probing=0`), so the fix you build next is the only thing that helps.

```quiz
question: "With ICMP 'fragmentation needed' blocked, the 18-byte home page loaded but `report.bin` got 0 bytes. Why?"
choices:
  - text: "Small packets fit the 1,400-byte link; the first full-size data packet was dropped, and server never learned why"
    correct: true
    why: "Without the ICMP message server keeps resending the same 1,500-byte packet, which can never cross r2."
  - text: "r2's filter dropped the file's data packets"
    why: "The filter dropped only the ICMP messages; the data packets were dropped by r2 for being bigger than the link."
  - text: "report.bin is too big for HTTP"
    why: "HTTP has no such limit; the same file downloaded fine in the previous lab."
```

```quiz
question: "r2's filter dropped 17 ICMP messages. Where did they all come from?"
choices:
  - text: "One for each full-size segment server sent or resent towards the 1,400-byte link"
    correct: true
    why: "Every 1,500-byte DF packet that reaches r2 is dropped and answered, so each retransmission produced another ICMP message."
  - text: "From client, complaining about missing data"
    why: "client never received the big packets and sends no ICMP about them."
  - text: "From server, one per second"
    why: "The ICMP messages are generated by r2, the router that couldn't forward the packets."
```

## The fix: announce a smaller MSS

```mermaid
flowchart TD
  A["client SYN: mss 1460"] --> B{"router clamps<br/>MSS?"}
  B -->|no| C["server sends 1,500-byte packets"]
  C --> D["dropped at the tunnel,<br/>ICMP blocked: hang"]
  B -->|yes| E["SYN now says mss 1360"]
  E --> F["server sends 1,400-byte packets:<br/>they fit"]
```

```show
title: MSS clamping on a router
text: Simulated. How a router that clamps would do it. FRR can't, so in this lab client announces the smaller MSS itself.
simulate:
  - caption: client's SYN offers an MSS of 1,460, from its own 1,500-byte link.
    send:
      - {path: [client, r1], label: "SYN mss 1460", color: "#1c7ed6"}
  - caption: r1 knows its tunnel carries 1,400. It rewrites the MSS option in the SYN to 1,360 and forwards it.
    send:
      - {path: [r1, r2, server], label: "SYN mss 1360", color: "#2b8a3e"}
    ports: {r1:eth2: {text: "clamp 1360", tone: info}}
  - caption: server now never sends client a segment bigger than 1,360 bytes of data, so its packets fit the tunnel with no ICMP needed.
    send:
      - {path: [server, r2, r1, client], label: "1400 B packets", color: "#e8590c"}
```

**Task 2.** Make `client` announce an MSS of 1,360 on its default route, then capture the handshake
and download again:

```bash on:client
ip route replace default via 192.168.1.1 advmss 1360
tcpdump -l -n -i eth1 -c 2 'tcp port 80 and tcp[tcpflags] & tcp-syn != 0' &
sleep 0.5; curl -s -m 8 -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' http://192.168.2.10/report.bin
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip tcp adjust-mss 1360
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp/command/iap-cr-book/iap-i2.html
junos:
  cmd: set interfaces ge-0/0/1 unit 0 family inet tcp-mss 1360
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/tcp-mss-edit-interfaces-unit-family.html
eos:
  cmd: |
    interface Ethernet2
     tcp mss ceiling ipv4 1360
  doc: https://www.arista.com/en/um-eos/eos-section-28-9-tcp-mss-clamping
```

### What happened

```text
IP 192.168.1.10.49306 > 192.168.2.10.80: Flags [S], ... options [mss 1360,...]
IP 192.168.2.10.80 > 192.168.1.10.49306: Flags [S.], ... options [mss 1460,...]
200 300000 0.158268
```

`client`'s `SYN` now advertises `mss 1360` (`1,400 − 20 IP − 20 TCP`). So `server` caps every
outgoing segment at 1,360 bytes: 1,348 bytes of payload plus 12 bytes of timestamps, a 1,400-byte
IP packet. All 300,000 bytes arrived in 0.16 s with the ICMP drop filter still active. Not one ICMP
message was needed.

```show
title: Task 2, a smaller MSS from the start
text: Simulated, from the capture above. Step through the download with client announcing mss 1360.
start:
  ports: {r2:eth2: {text: drops ICMP 3/4, tone: bad}}
simulate:
  - caption: client's route has advmss 1360, so its SYN says mss 1360 instead of 1460.
    send:
      - {path: [client, r1, r2, server], label: "SYN mss 1360", color: "#1c7ed6"}
  - caption: server's SYN-ACK still offers 1460 for its own receiving, but what server sends is capped by the MSS it received, 1,360.
    send:
      - {path: [server, r2, r1, client], label: "SYN-ACK mss 1460", color: "#1c7ed6"}
    ports: {server:eth1: {text: send ≤ 1360 B, tone: ok}}
  - caption: Each segment is 1,348 bytes of data plus 12 of timestamps, 20 of TCP and 20 of IP, exactly 1,400. It fits the tunnel, r2 never needs to send ICMP, and the blocking filter no longer matters. 300,000 bytes arrive in 0.16 s.
    send:
      - {path: [server, r2, r1, client], label: "1400 B segments", color: "#2b8a3e"}
```

```quiz
question: "client announces `mss 1360`. Why does that change the size of the packets `server` sends?"
choices:
  - text: "A host never sends segments larger than the MSS its peer advertised"
    correct: true
    why: "The MSS option tells the other side how much it may send; client's smaller value caps server's segments at 1,360 bytes including options."
  - text: "server copies client's MSS into its own SYN-ACK"
    why: "server's SYN-ACK still said mss 1460; it only governs what client sends."
  - text: "r2 now fragments server's packets"
    why: "server's packets carry DF and now fit; nothing is fragmented."
```

```quiz
question: "On a real network, where would MSS clamping normally be configured, and why there?"
choices:
  - text: "On the router at the tunnel edge, which rewrites the MSS in every SYN it forwards"
    correct: true
    why: "The router knows the tunnel's MTU; clamping there fixes every host behind it without touching them."
  - text: "On every web server on the Internet"
    why: "Servers can't know every client's path; the edge router that owns the narrow link can."
  - text: "On the firewall, by allowing larger packets"
    why: "The link's MTU is a physical limit; no firewall rule makes 1,500-byte packets fit a 1,400-byte tunnel."
```

## Summary

- Path MTU discovery depends on one ICMP message reaching the sender. Block it, and the sender never
  learns that a link ahead is narrower.
- The result is a black hole: small exchanges work, and the first full-size segment vanishes again
  and again.
- You dropped that message on r2. The 18-byte home page loaded, and the 300,000-byte file delivered
  nothing before curl gave up.
- The sender's socket showed the cause: it still believed in a 1,500-byte path, and its timeout kept
  doubling.
- The MSS a host receives caps what it sends. When the client announced 1,360 bytes, the server's
  packets fit the tunnel, and the file arrived with the filter still in place.
- Clamping is a workaround, normally done on the router at the tunnel edge, and it helps only TCP.
  The clean fix is to let the ICMP message through.
- With MTU probing on, Linux finds a size that fits from its own timeouts and ACKs, with no ICMP at
  all. The price is time: about 4 seconds here.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Path MTU discovery (PMTUD) | Learning the smallest MTU along a path from ICMP messages | Concepts for this lab |
| Fragmentation needed | The ICMP message, Type 3 Code 4, that shrinks a sender's segments to fit the path | Concepts for this lab |
| PMTUD black hole | That message is blocked, so full-size packets vanish and the sender never hears why | The PMTUD black hole (Request for Comments (RFC) 2923 §2.1) |
| MSS clamping | A router lowers the MSS in the SYNs it forwards so that later segments fit the tunnel | MSS clamping and Packetization Layer Path MTU Discovery (PLPMTUD) |
| Packetization Layer Path MTU Discovery (PLPMTUD) | Finding the size by probing with segments of different sizes, without ICMP | MSS clamping and Packetization Layer Path MTU Discovery (PLPMTUD) |
| Advertised MSS | The value a host puts in its SYN, which caps what the other side sends to it | MSS clamping and Packetization Layer Path MTU Discovery (PLPMTUD) |

## Verify

```console
labctl check tcp-segments-latency-mss-clamping
```

## Security lens

- Blocking all ICMP looks safe and breaks things that need it. RFC 4890 §4.3.1 lists ICMPv6 "Packet
  Too Big" (type 2) among the messages that must not be dropped, and the kernel's MSS clamping help
  text names blocked "Fragmentation Needed" packets as the cause of the symptoms in this lab.
- Notice it: small requests work and big ones hang; a capture on the sender shows the same
  full-size segment retransmitted again and again.
- Stop it: allow ICMP type 3 code 4 through firewalls, and clamp the MSS on tunnel interfaces.
  Linux also has `tcp_mtu_probing`, which finds the path MTU with no ICMP at all (RFC 4821).

## Further consideration

1. MSS clamping only changes TCP. What happens to a big User Datagram Protocol (UDP) packet, such as
   a Domain Name System (DNS) reply, crossing the same black hole?
2. A router clamps the MSS in SYNs it forwards. Why does it need to see both directions of the
   connection to do that?

## Reference

- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2.1): the PMTUD black hole; by K. Lahey, September 2000: its causes, and why it is hard to debug
- [RFC 6298 §5](https://www.rfc-editor.org/rfc/rfc6298.html#section-5): rule 5.5, the retransmission timer doubles after each timeout
- Live output from this lab (Linux 6.8): the retransmission capture and `ss -tin` on `server` with the filter on, and the `tcp_mtu_probing=1` run with its probe sizes
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html): packetization layer path MTU discovery, without ICMP; the method behind `tcp_mtu_probing`; by M. Mathis and J. Heffner, March 2007
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1): ICMPv6 messages that must not be dropped
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `advmss`
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): the filter on `r2`
- [iptables-extensions(8)](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): the `TCPMSS` target and `--clamp-mss-to-pmtu`
- [nftables wiki: mangling TCP options](https://wiki.nftables.org/wiki-nftables/index.php/Mangling_packet_headers): `tcp option maxseg size set rt mtu`
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_mtu_probing`, `tcp_base_mss`, `tcp_probe_threshold`, `tcp_probe_interval`
- [RFC 8899](https://www.rfc-editor.org/rfc/rfc8899.html): packetization layer PMTUD for datagram transports
- [Linux `xt_TCPMSS.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/xt_TCPMSS.c?h=v6.8): lowers an existing MSS only, and inserts an option of at most 536 bytes (IPv4) when there is none
- [Linux `nft_exthdr.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nft_exthdr.c?h=v6.8): `nft_exthdr_tcp_set_eval()` rewrites an existing MSS option only if the new value is lower
- [Linux `tcp_timer.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/tcp_timer.c?h=v6.8): `tcp_mtu_probing()`, black-hole detection after repeated timeouts
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): a sender assumes an MSS of 536 when no option is received
- [Linux netfilter Kconfig v6.8](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/Kconfig): the help text for the MSS clamping target, with its list of symptoms
