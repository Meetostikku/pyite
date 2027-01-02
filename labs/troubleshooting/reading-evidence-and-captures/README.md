# Evidence, captures, and control vs data plane

## Introduction

**What this lesson is about.** The troubleshooting method asks you to replace guesses with evidence. To read that evidence, you need
three things. What do your everyday tools, ping and traceroute, actually put on the wire? What does a
healthy exchange look like in a capture? And how can a router's beliefs differ from what it does to
real packets? This lesson covers those mechanics in plain English, so the captures and tables in the
labs make sense on sight.

**A quick recap.** The primer, `tshoot-primer`, set out the loop: define the problem, gather
evidence, test a hypothesis, change one thing and verify. This lesson is about the middle of that
loop, the evidence: for each tool, what its result shows, and what it hides.

**Where the tools came from.** The word ping is older than the tool most people know. In December 1983 David Mills wrote that his
measurement hosts had been running a program called PING, for "Packet InterNet Groper", for about
six years ([Request for Comments (RFC) 889 §1](https://www.rfc-editor.org/rfc/rfc889.html#section-1)). In the same month
Mike Muuss, at the U.S. Army Ballistic Research Laboratory, wrote the Unix ping, and its source code
still carries his name and that date
([ping.c, FreeBSD](https://github.com/freebsd/freebsd-src/blob/main/sbin/ping/ping.c)).

Traceroute and tcpdump have their own origin stories. Each is told in a fold inside the section that
teaches the tool, because the story only makes sense once you know how the tool works.

**Where this lesson fits.** It is the second lesson of the troubleshooting module, after the primer
`tshoot-primer`. The lab `tshoot-method` comes next and uses every tool here on three tickets. The
readings `tshoot-reading-mtu-and-pmtud` and `tshoot-reading-ecmp-and-asymmetry` build on the
captures and traceroute covered here.

## Before you start

- The troubleshooting primer: the loop from problem statement to verified fix, and narrowing down by
  layer and by path.
- How a router picks a route by longest matching prefix, and how a host finds the hardware address
  of its next hop on an Ethernet segment.
- What a port number is, and that a web server listens on one. The three-way handshake is explained
  again here.

## What ping actually proves (and what it hides)

Ping is a question and an answer: "are you there?", "yes". Both are messages of the Internet Control
Message Protocol (ICMP), defined in Request for Comments (RFC) 792. The question is an **Echo
Request** (Type 8, Code 0). It carries a 16-bit identifier, a 16-bit sequence number and a small
payload.

On Linux the payload is 56 bytes by default, which makes an 84-byte Internet Protocol
version 4 (IPv4) packet: a 20-byte IPv4 header, an 8-byte ICMP header and 56 bytes of data. The
destination swaps the source and destination IP addresses and sends back an **Echo Reply** (Type 0,
Code 0) with the same identifier and sequence number.

```figure
type: header
title: ICMP Echo Request header, as sent by ping
note: "Layout from RFC 792."
fields:
  - {name: Type, bits: 8, value: 8, highlight: true, about: "Message kind: 8 is Echo Request, 0 is Echo Reply"}
  - {name: Code, bits: 8, value: 0, about: "Subtype of the message; always 0 for echo"}
  - {name: Checksum, bits: 16, about: "Error check over the whole ICMP message"}
  - {name: Identifier, bits: 16, highlight: true, about: "Tells one ping process from another; copied into the reply"}
  - {name: Sequence Number, bits: 16, short: Seq, about: "Counts probes so replies can be matched; copied into the reply"}
  - {name: Data, bytes: var, value: "56 bytes by default", about: "Payload the destination echoes back unchanged"}
```

When a single ping succeeds to a numeric IP address, it clears three layers in both directions along
that one path:

1. **Physical and link layers:** every interface along the path is up. On every Ethernet segment,
   the sender found the next hop's Media Access Control (MAC) address. IPv4 does that with the
   Address Resolution Protocol (ARP, RFC 826), IPv6 with Neighbor Discovery (ND, RFC 4861).
2. **Forward IP routing:** every router from source to destination had a route matching the
   destination IP address.
3. **Return IP routing:** the destination and every router on the way back had a route matching the
   source IP address.

A failing ping proves far less. From the sender's chair, a request dropped at hop 1 looks identical
to a reply dropped at the last hop on the way back. Silence never tells you *which* direction
failed; only a capture or a counter on a device along the path splits forward from return.

Just as important: a *working* ping never clears Layer 4 (transport) or Layer 7 (application). Three
examples show why. A firewall can permit ICMP while dropping Transmission Control Protocol (TCP)
port 80. A server can be powered on with its web server program stopped. And a link with a small
Maximum Transmission Unit (MTU), the largest packet it carries, can pass 84-byte pings while
silently dropping 1,500-byte data packets.

### Why ICMP promises so little

IP never promised to deliver anything, and ICMP doesn't change that. RFC 792, from September 1981,
says ICMP exists to give feedback about problems, not to make IP reliable. A packet can be lost with
no report at all, and a report can be lost too
([RFC 792](https://www.rfc-editor.org/rfc/rfc792.html)). That is why silence tells you so little.

The designers also had to stop the reports from becoming a problem themselves. An ICMP error is
never sent about another ICMP error, so there can be no endless chain of messages about messages.
None is sent about a broadcast packet either, because one broadcast could make every device on a
segment answer at once, and storms like that had already happened
([RFC 1812 §4.3.2.7](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.7)). The cost is that
some failures go unreported by design (the lesson's own reading of those rules).

Ping works on nearly every host because answering is part of the standard: every Internet host must
be able to reply to an Echo Request
([RFC 1122 §3.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#section-3)). That doesn't
oblige a busy router to answer every time. Routers are allowed to limit how often they send Echo
Replies ([RFC 1812 §4.3.2.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.8)), so a few
lost pings to a router don't prove that it loses the traffic passing through it.

<details class="deeper"><summary>Going deeper: the knobs that make ping a sharper test</summary>

A default ping tests one thing: small ICMP packets, from the address the sending host picks, once a
second. Each option changes what it proves:

| Option (Linux ping) | What it changes | What it tests |
|---|---|---|
| packet size | the payload length, so the packet can be 1,500 bytes instead of 84 | whether full-size packets cross the path |
| "don't fragment" | sets the IPv4 Don't Fragment (DF) bit, so no router may split the packet | the smallest link MTU on the path, exactly |
| source address or interface | which of the host's addresses goes in the source field | the return route *to that address*, which may differ from the default one |
| Time to Live (TTL) | how many hops the request may cross | reachability to a given depth, as traceroute does |
| count and interval | how many and how often | loss over time, for faults that come and go |

The source address matters more than it looks. A router pinging from its loopback tests a different
return route than one pinging from the egress interface's address; "ping works from the router" and
"ping works from the host" are two different statements.

</details>

```show
title: A failed ping can't say which way it failed
text: Host A pings Server B twice. The first time the request is lost, the second time the reply is.
simplifies: Generic stage with one path; each case is one Echo Request and its Echo Reply.
stage:
  nodes:
    hosta: {at: [40, 160], kind: host, label: Host A}
    rx: {at: [330, 160], label: Router X}
    ry: {at: [620, 160], label: Router Y}
    srvb: {at: [910, 160], kind: host, label: Server B}
  links: [hosta-rx, rx-ry, ry-srvb]
tables:
  "what Host A sees":
    columns: [case, result]
    rows: []
simulate:
  - caption: "Case 1: the Echo Request is lost at the first hop. Server B never hears it."
    send: [{path: [hosta, rx], label: "Echo Request", color: "#e8590c", drop: "lost going out", pdu: {proto: ICMP Echo Request, Type: 8, Identifier: same in reply, Sequence: 1}, tag: [Type]}]
    tables: {"what Host A sees": {set: [[request lost, "timeout"]]}}
  - caption: "Case 2: the request reaches Server B, which answers. The Echo Reply is lost at the last hop on the way back."
    send:
      - {path: [hosta, rx, ry, srvb], label: "Echo Request", color: "#e8590c"}
      - {path: [srvb, ry], label: "Echo Reply", color: "#2b8a3e", drop: "lost coming back", pdu: {proto: ICMP Echo Reply, Type: 0, Sequence: 1}, tag: [Type], at: 0.6}
    tables: {"what Host A sees": {set: [[reply lost, "timeout"]]}}
  - caption: Host A sees the same timeout both times. Only a capture or a counter on a device along the path tells the two cases apart.
```

```quiz
question: "Host A pings Server B by address and gets replies, but Host A's web request to Server B hangs. What has the ping ruled out?"
choices:
  - text: "Everything on the network; the fault must be in the web server"
    why: "A ping never tests Layer 4. A filter on TCP port 80, or an MTU limit that 84-byte pings fit under, would still break the web request."
  - text: "The physical, link and IP routing layers, both ways, on that one path"
    correct: true
    why: "Echo Request and Echo Reply both crossed the path, so interfaces, neighbor resolution and both routes work there. TCP and the application are still untested."
  - text: "Nothing, because ping uses ICMP and the web uses TCP"
    why: "The IP layer is shared: the ping proved addresses, routes and links in both directions, just not the TCP port."
```

## How traceroute maps a path—and why it prints stars

Every packet carries a countdown, so a packet caught in a routing loop can't circle forever. In IPv4
it is the 8-bit **Time to Live (TTL)** field; IPv6 calls the same field **Hop Limit**. Each router
lowers TTL by 1 before forwarding a packet. If TTL reaches 0, the router drops the packet and sends
back an **ICMP Time Exceeded** message (Type 11, Code 0). That message quotes the original IP header
and the first 8 bytes of its payload, so the sender knows which probe expired.

The name says "time" because TTL began as a clock, counted in seconds. But every router must
subtract at least 1 however quickly it passes the packet on, so in practice the field counts hops.
The standard for routers calls that hop count critical: without it, a routing mistake could send
packets round forever and overwhelm the network
([RFC 1812 §5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1)).

Traceroute turns that loop protection into a path map. Its first batch of probes has TTL 1, so hop 1
expires them and replies from its own IP address. The next batch has TTL 2, and hop 2 replies. Then
TTL 3, and so on, until the destination itself answers. For classic User Datagram Protocol (UDP)
probes it answers with ICMP Port Unreachable (Type 3, Code 3); for ICMP probes, with an Echo Reply.

```mermaid
sequenceDiagram
  participant H as Host A
  participant R1 as Router 1
  participant R2 as Router 2
  participant S as Server B
  H->>R1: Probe (TTL=1)
  R1->>H: ICMP Time Exceeded (from R1)
  H->>R1: Probe (TTL=2)
  R1->>R2: Forwarded (TTL=1)
  R2->>H: ICMP Time Exceeded (from R2)
  H->>R1: Probe (TTL=3)
  R1->>R2: Forwarded (TTL=2)
  R2->>S: Forwarded (TTL=1)
  S->>H: ICMP Port Unreachable (from S)
```

When a hop prints `* * *`, it is tempting to think the router dropped the forward packet. In fact,
four quite different situations show up at hop N, and only some of them are a fault:

| What you see | Possible causes | How to tell them apart |
|---|---|---|
| Stars at hop N, then normal hops at N+1 and beyond | Hop N rate-limits or blocks ICMP Time Exceeded, or has no return route for its own source IP | End-to-end traffic still reaches the destination; hop N is forwarding normally |
| Stars from hop N all the way to the end | Forward packet dropped at hop N, **or** return path broken from hop N onward | Capture at the destination: if probes arrive, the forward path works and the return path is broken |
| A sudden jump in round-trip time at hop N that stays high | Real propagation or queueing delay on the link before hop N | Round-trip time stays elevated for every later hop too |
| A high round-trip time at hop N only, then low again at N+1 | Slow control-plane ICMP generation on hop N (not a data-plane delay) | Later hops are fast, so forwarding through hop N is fast |

The last row uses two terms that a later section explains. The control plane is the router's own
software, which writes the reply. The data plane is what forwards passing packets.

Notice the trap in row 2. Every ICMP Time Exceeded message is a brand-new packet, sent from the
router's own interface address. If that router has no route back to Host A, its message dies on the
way back. Traceroute prints stars, even though Host A's packet may have gone straight through to
Server B.

What comes back is worth reading closely in a capture. A Time Exceeded message is a new IPv4 packet
whose source is the router that dropped the probe and whose destination is Host A. Inside, after the
8-byte ICMP header (Type 11, Code 0, a checksum and four unused bytes), it quotes the expired
probe's own IPv4 header and the first 8 bytes after it (RFC 792).

For a UDP probe that is the whole
UDP header, so the quoted destination port tells traceroute which probe this answer belongs to. A
capture tool decodes the quoted part too, which is how one Time Exceeded can show two sets of
addresses.

Why 8 bytes? The sending host has to match the error to the program whose packet failed, and RFC 792
expects the port numbers to be in those first 8 bytes. That was enough until tunnels put a second
header where the ports used to be. Since 1995 routers have been asked to quote as much of the
original packet as fits in a 576-byte message
([RFC 1812 §4.3.2.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.3)).

So 8 bytes is
the least you should see, and many devices quote more. The capture near the end of this lesson
quotes the whole 60-byte probe.

```figure
type: stack
title: An ICMP Time Exceeded message from Router Y, answering Host A's TTL 2 probe
layers:
  - {name: IPv4 header, bytes: 20, note: "source Router Y, destination Host A"}
  - {name: ICMP header, bytes: 8, note: "type 11, code 0, checksum, 4 unused bytes"}
  - {name: Quoted IPv4 header, bytes: 20, group: quoted from the expired probe, note: "source Host A, destination Server B"}
  - {name: Quoted UDP header, bytes: 8, group: quoted from the expired probe, highlight: true, note: "the probe's ports: identifies which probe expired"}
```

<details class="deeper"><summary>Going deeper: why a router may print stars even when it is fine</summary>

Routers limit how fast they generate ICMP errors, so a flood of expiring probes can't overload them.
The Linux kernel does it per destination with a small token bucket, an allowance of messages that refills at a fixed rate: by default it lets a short
burst through, then one message per second to the same destination (`icmp_ratelimit`, 1,000 ms),
plus a host-wide cap (`icmp_msgs_per_sec`, 10,000). In the kernel source the burst is six intervals'
worth of tokens. The limit applies to the message types in `icmp_ratemask`, which by default are
Destination Unreachable, Source Quench, Time Exceeded and Parameter Problem, not Echo Reply.

The standard for routers names two costs that limiting saves: bandwidth on the way back to the
sender, and the router's own memory and processor time
([RFC 1812 §4.3.2.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.8)). For IP version 6
a limit is required, and the specification thought about traceroute. It says that a plain timer, one
error every so many milliseconds, is not reasonable because it can't cope with a burst of probes,
and it recommends a token bucket instead
([RFC 4443 §2.4](https://www.rfc-editor.org/rfc/rfc4443.html#section-2.4)). The price of any limit
is the one you meet here: a healthy router that sometimes doesn't answer.

Source Quench is on that list for historical reasons. It was meant to tell a sender to slow down,
but it proved ineffective and unfair. Routers were told to stop sending it in 1995, and hosts to
ignore it in 2012 ([RFC 6633 §1](https://www.rfc-editor.org/rfc/rfc6633.html#section-1)).

The Linux `traceroute` tool sends up to 16 probes at once by default (its `-N` option), three per
hop. When many of them expire at the same router in the same moment, the router answers the first
few and stays silent for the rest, and those print as stars.

So scattered stars at one hop, with
later hops answering, are usually rate limiting, not loss. Slow the probes down (`-N 1`, or a wait
between probes) and the stars often disappear; the `traceroute` manual itself warns that too many
simultaneous probes can lose responses to routers that throttle ICMP. Other router platforms have
their own, vendor-specific limits on generating ICMP.

</details>

<details class="deeper"><summary>Going deeper: traceroute's three probe types, and multipath</summary>

Classic Unix traceroute sends **UDP** probes to destination ports starting at 33434, one port higher
per probe, so each Time Exceeded can be matched to its probe by the quoted port. Windows `tracert`
sends **ICMP Echo Requests** ([Microsoft Learn, tracert](https://learn.microsoft.com/windows-server/administration/windows-commands/tracert)). A third kind sends **TCP synchronize (SYN) segments** to a real
service port, such as 443 ([traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html)). Because the probes look like
the traffic you care about, they may get through filters that drop the other two: useful when the
question is "does traffic to my web server get through".

Varying the port per probe has a side effect on networks with equal-cost multipath, where a router
spreads traffic over several equally good paths. Many routers pick the path from the ports, so successive probes can take different paths, and the printed "path" mixes hops from
several real paths, sometimes showing links that don't exist. **Paris traceroute** keeps every
field the hash uses constant and varies something the hash ignores (the UDP checksum for UDP probes;
the ICMP identifier and sequence number together, chosen so the ICMP checksum stays the same, for
ICMP probes), so all probes follow one path
([Augustin and others, 2006](https://arxiv.org/abs/0904.2733)).

</details>

```show
title: Stars at hop 2, and the path still works
text: traceroute from client to web in a throwaway run of tshoot-mtu-blackholes, before and after one rule on r2 (hop 2) that drops the ICMP Time Exceeded messages r2 sends itself.
simplifies: One probe per hop (-q1). Dropping r2's own Time Exceeded stands in for any of the causes in the table above (rate limiting, a filter, no route back for r2's own address); the client can't tell which.
scene: {type: terminal, host: "client", prompt: "$", from: "throwaway run of tshoot-mtu-blackholes (solved), traceroute 2.1.5 on client"}
simulate:
  - caption: Healthy. Each router answers the probe whose TTL runs out there with Time Exceeded from its own address, and web answers the last probe.
    run:
      cmd: traceroute -n -q1 -w1 192.168.2.10
      out: |
        traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
         1  192.168.1.1  0.235 ms
         2  10.0.1.1  0.098 ms
         3  10.0.2.1  0.092 ms
         4  192.168.2.10  0.124 ms
      hl: {"10.0.1.1": info}
  - caption: Now r2 drops its own Time Exceeded messages. Hop 2 prints a star, yet hops 3 and 4 answer, so r2 is forwarding normally.
    run:
      cmd: traceroute -n -q1 -w1 192.168.2.10
      out: |
        traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
         1  192.168.1.1  0.082 ms
         2  *
         3  10.0.2.1  0.069 ms
         4  192.168.2.10  0.056 ms
      hl: {" 2  *": warn, "192.168.2.10  0.056 ms": ok}
  - caption: End-to-end traffic agrees. The ping crosses r2 both ways; only r2's own messages were missing.
    run:
      cmd: ping -c 2 -W 1 192.168.2.10
      out: |
        2 packets transmitted, 2 received, 0% packet loss, time 1012ms
      hl: {"0% packet loss": ok}
```

```quiz
question: "Traceroute prints stars at hop 2, then normal hops 3 and 4 up to the destination. What does that tell you about hop 2?"
choices:
  - text: "Hop 2 drops the forward traffic"
    why: "Then no probe could get past it, and hops 3 and 4 would print stars too."
  - text: "Hop 2 forwards normally; its own Time Exceeded messages don't reach the sender"
    correct: true
    why: "Later probes crossed hop 2 fine. Hop 2 may rate-limit or block Time Exceeded, or have no route back for its own source address."
  - text: "Hop 2 is overloaded and the path is slow"
    why: "Stars mean no answer at all, not a slow one; a slow hop prints a high round-trip time."
```

### One more cause of stars

The table above leaves out a cause that sits at the destination. An old host may copy the leftover
TTL of the arriving probe into its own reply, so the reply expires on the way back. Traceroute
prints an exclamation mark after a reply that arrives with a TTL of 1 or less: a hint that the stars
come from the return path. The fold below steps through the trace where this was first
described.

<details class="deeper"><summary>Going deeper: where traceroute came from, and its first stars</summary>

Traceroute was written by Van Jacobson at Lawrence Berkeley Laboratory, and his sign-off in the
source is dated 20 December 1988. His header comment, still in the BSD source today, says he was
trying to find a routing problem when the code popped out after 48 hours without sleep.

He credits
the idea to Steve Deering, and adds that Guy Almes and Matt Mathis had it too. **The idea was to build a
path map out of what routers already did: probes with a small TTL, and the ICMP Time Exceeded each
router sends when one expires.** Routers needed no change, because they already sent that message.
The source says only that BSD kernels older than 4.4 had to be modified before the tool could send
its probes.

Matching answers to probes was a puzzle of its own. An error quoted only 8 bytes beyond the probe's
IP header, exactly the size of a UDP header, so any label had to fit inside that. Jacobson put his
program's process number in the source port and raised the destination port by one for every probe.
He called the result bizarre himself
([traceroute.c](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c)).
It is why the port numbers climb in the captures in this lesson.

The same comment has the first lesson about stars. A trace to a host 7 hops away printed 12
gateways, the last half of them `* * *`, then the host at hop 13. That host, a Sun-3 named rip, copied the TTL
left in the arriving probe into its own reply, so the reply expired on the way back.

That reply
was itself an ICMP error, and routers send no ICMP error about another one, so nothing reported it. Only probes with at least twice the path
length got an answer home. Traceroute still prints a `!` after a reply that arrives with a TTL of 1
or less: a hint that the stars come from the return path, a cause the stars table doesn't list.

```show
title: Jacobson's 1988 stars, shortened to two hops
text: The destination copies the probe's leftover TTL into its reply, so early replies die on the way back.
simplifies: The 1988 trace had 7 hops and 12 printed gateways; this one has 2, with one probe per TTL instead of three.
stage:
  nodes:
    host: {at: [80, 200], kind: host, label: traceroute}
    gw1: {at: [450, 200]}
    rip: {at: [820, 200], kind: host, label: "rip (Sun-3)"}
  links: [host-gw1, gw1-rip]
tables:
  "traceroute output":
    columns: [hop, answer]
    rows: []
simulate:
  - caption: TTL 1. gw1 lowers the TTL to 0, drops the probe and sends ICMP Time Exceeded home.
    send:
      - {path: [host, gw1], label: probe TTL 1, color: "#1c7ed6"}
      - {path: [gw1, host], label: Time Exceeded, color: "#2b8a3e", at: 0.8}
    tables: {"traceroute output": {set: [[1, gw1]]}}
  - caption: TTL 2. The probe reaches rip with TTL 1 left. rip copies that 1 into its reply, so gw1 drops the reply, and no ICMP error is sent about another ICMP error.
    send:
      - {path: [host, gw1, rip], label: probe TTL 2, color: "#1c7ed6"}
      - {path: [rip, gw1], label: "reply TTL 1", color: "#c92a2a", drop: TTL expired, at: 1.2}
    tables: {"traceroute output": {set: [[2, "* * *"]]}}
  - caption: TTL 3. The probe arrives with TTL 2, and this reply survives the trip home with TTL 1.
    send:
      - {path: [host, gw1, rip], label: probe TTL 3, color: "#1c7ed6"}
      - {path: [rip, gw1, host], label: "reply TTL 2", color: "#2b8a3e", at: 1.2}
    tables: {"traceroute output": {set: [[3, "rip !"]]}}
  - caption: "In the end, rip is really 2 hops away, not 3. The stars were a return-path problem, and the ! after rip's time, a reply that arrived with TTL 1, is traceroute's hint."
    ports: {host:gw1: {text: "! = TTL ≤ 1", tone: info}}
```

</details>

## Reading TCP handshakes in a capture

When ping works but an application fails, the next question is what happens at Layer 4. A TCP
connection (RFC 9293) opens with a three-way handshake using header control flags:

1. **SYN (Synchronize):** the client sends a segment with the SYN flag set and its initial sequence
   number.
2. **SYN-ACK (Synchronize-Acknowledgment):** if the server is listening on that destination port,
   it replies with both SYN and ACK set.
3. **ACK (Acknowledgment):** the client confirms the server's sequence number, and the connection
   enters `ESTABLISHED` so application bytes—such as a Hypertext Transfer Protocol (HTTP) request—can
   flow.

Why three segments, when two would tell each side that the other is there? The main reason given in
the specification is old duplicates. A SYN from an earlier attempt can be delayed in the network and
arrive late, looking like a new connection.

The server's SYN-ACK asks, in effect, "did you mean
this?". A client that didn't answers with a Reset, a message created for exactly this kind of
confusion, and the server drops the attempt
([RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)). By the lesson's own reasoning, the cost is a full round
trip before the client can normally send data.

In a packet capture, those three frames and their timing distinguish four distinct failures in
seconds:

| What the capture shows at the client | What it means | Where to look next |
|---|---|---|
| Repeated `SYN` with **no reply** (on the lab's Linux: 1 s apart a few times, then 2 s, 4 s…) | Silent drop on the forward path, silent drop on the return path, or a host sending to a dead gateway | Capture on the server and at intermediate hops to see where `SYN` disappears |
| `SYN` followed immediately by `RST, ACK` (Reset) | Packet reached the server (or a rejecting firewall), but nothing is listening on that port—or a policy actively rejected it | Check the listening service on the server or a reject rule on the path |
| `SYN`, `SYN-ACK`, `ACK` succeed, then data stalls | Handshake works, but larger packets or post-handshake packets are dropped | Suspect an MTU black hole (large packets vanish with no error), a stateful device (one that remembers connections) missing one direction, or an application stall |
| `SYN`, `SYN-ACK`, `ACK`, `HTTP GET`, then HTTP `403` / `500` | The network delivered the request and the reply cleanly | The fault is in the application or its configuration, not the network |

A silent timeout and an active Reset are opposites. A Reset proves the network works both ways:
your packet arrived, and a reply came all the way back. Repeated SYNs with growing gaps mean packets
are vanishing into a black hole: a drop rule, a missing route, or a failed Layer 2 lookup. On
current Linux the SYNs come 1 s apart five times, then 2, 4 and 8 seconds apart; the fold below
explains why.

<details class="deeper"><summary>Going deeper: how long TCP keeps trying, and what the retries tell you</summary>

Linux starts with a retransmission timeout of 1 second for a SYN and doubles it each time. The
`tcp_syn_retries` setting (default 6) caps the attempts, so on older kernels an unanswered
connection gives up after 1 + 2 + 4 + 8 + 16 + 32 + 64 = 127 seconds.

Newer kernels, including
the lab host's, first retry a few times at a steady 1 second (`tcp_syn_linear_timeouts`, 4), and
the kernel documentation gives about 131 seconds in all. Applications often set a shorter timeout
of their own, such as `curl --connect-timeout`; curl's built-in connect limit is 300 seconds.

Once a connection is established, a lost data segment is retransmitted after a timeout computed
from the measured round-trip time (at least 200 ms on Linux, per [tcp.h](https://github.com/torvalds/linux/blob/master/include/net/tcp.h)), again doubling on each failure, up to
`tcp_retries2` (default 15) attempts, roughly 15 minutes. So a connection whose path dies *after*
the handshake can hang for many minutes before the application hears about it: the "it froze" kind
of ticket, rather than "it won't connect". In a capture, a stream of retransmissions of the same
sequence number, with growing gaps, is the signature.

</details>

```show
title: Silence or a Reset
text: Two failed connections seen in a capture on the client. They fail for opposite reasons.
simplifies: Generic stage; the retries are drawn as one step and their timing is in the caption.
stage:
  nodes:
    client: {at: [60, 160], kind: host}
    rx: {at: [460, 160], label: router}
    srv: {at: [860, 160], kind: host, label: server}
  links: [client-rx, rx-srv]
simulate:
  - caption: "First connection: the SYN vanishes somewhere. The client retries, about once a second at first on newer Linux kernels, then with doubling gaps, and never hears a thing. Something on the path, forward or return, is dropping packets silently."
    send: [{path: [client, rx], label: "SYN (again)", color: "#e8590c", drop: "silence", pdu: {proto: TCP, flags: SYN, destination port: 80}, tag: [flags]}]
  - caption: "Second connection: the SYN reaches the server, nothing listens on port 80, and a RST, ACK comes straight back."
    send:
      - {path: [client, rx, srv], label: "SYN", color: "#e8590c", pdu: {proto: TCP, flags: SYN, destination port: 80}, tag: [flags]}
      - {path: [srv, rx, client], label: "RST, ACK", color: "#c2255c", at: 0.6, pdu: {proto: TCP, flags: "RST, ACK", source port: 80}, tag: [flags]}
  - caption: The Reset proves both directions work, because it came all the way back. The fault is a closed port or a rejecting rule, not a route.
```

```show
title: Silence and a Reset, timed by tcpdump
text: The same two failures in a throwaway run of tshoot-mtu-blackholes. client connects to web's port 8081, which a rule on web drops, then to port 8082, where nothing listens. The capture is on client.
simplifies: Times are from the first SYN. socat gave up after its 7-second connect timeout; the rule on web was added for this lesson only.
scene:
  type: ladder
  parties: [{client: client 192.168.1.10}, {web: web 192.168.2.10}]
  from: "throwaway run of tshoot-mtu-blackholes, tcpdump 4.99.4 and socat 1.8.0.0 on client"
simulate:
  - caption: The first SYN to port 8081 reaches web, whose rule drops it without a word. Nothing comes back.
    send:
      - {from: client, to: web, label: "SYN to 8081", time: "+0 s"}
    mark: {web: {text: "dropped, no answer", tone: bad}}
  - caption: "The kernel resends the same SYN (same sequence number, 1108144490) about once a second: at +1.02, +2.04, +3.07, +4.09 and +5.12 s on this 6.8 kernel."
    send:
      - {from: client, to: web, label: "SYN again (seq 1108144490)", time: "+1.02 s"}
      - {from: client, to: web, label: "SYN again", time: "+5.12 s"}
  - caption: socat gives up at its 7-second timeout and reports "Operation timed out". Silence says nothing about which direction lost the packet.
    mark: {client: {text: "Operation timed out", tone: warn}}
  - caption: "Second connection, to port 8082: the SYN reaches web, nothing listens there, and the Reset comes straight back, half a millisecond later. socat reports \"Connection refused\"."
    send:
      - {from: client, to: web, label: "SYN to 8082", time: "+7.02 s"}
      - {from: web, to: client, label: "RST, ACK", time: "+7.02 s"}
    mark: {client: {text: "Connection refused", tone: info}, web: null}
  - caption: The Reset proves both directions work, because it came all the way back. The fault is a closed port or a rejecting rule, not a route.
    mark: {web: {text: "port closed", tone: ok}}
```

```quiz
question: "The client's capture shows SYN, then SYN, ACK from the server, then ACK, then an HTTP GET answered with HTTP 500. Where is the fault?"
choices:
  - text: "In the network's return path"
    why: "The SYN, ACK and the HTTP answer both came back, so the return path works."
  - text: "In the server's application or its configuration"
    correct: true
    why: "The network delivered the request and the reply cleanly; the 500 is the application's own answer."
  - text: "In a firewall dropping TCP"
    why: "A dropping firewall gives silence or a stalled stream, not a complete exchange with an HTTP status."
```

## Control plane versus data plane inside a router

Every router has two halves. They talk to each other, but they do very different jobs:

- **The control plane** learns the network and chooses paths. Routing protocols do this work, such
  as Open Shortest Path First (OSPF, RFC 2328) and Border Gateway Protocol (BGP, RFC 4271). They
  exchange messages, build their own tables, and feed the winning routes into the **Routing
  Information Base (RIB)**.
- **The data plane** moves each arriving packet, at full speed. It reads the **Forwarding
  Information Base (FIB)**, the kernel's compact forwarding table built from the RIB. It also uses
  the **neighbor (ARP/ND) cache**, the interface MTU limits, and **packet filters** (access control
  lists or firewall chains).

```mermaid
flowchart TD
  CP["Control plane:<br/>OSPF, BGP, static config"] --> RIB["RIB<br/>(best routes chosen)"]
  RIB --> FIB["FIB<br/>(kernel forwarding table)"]
  P["Packet arrives"] --> F1["Ingress filter /<br/>interface check"]
  F1 --> FIB
  FIB --> ARP["Neighbor cache<br/>(ARP / ND)"]
  ARP --> F2["Forward filter /<br/>MTU check"]
  F2 --> OUT["Packet leaves<br/>egress interface"]
```

The split has a consequence for what a healthy session proves. Routing protocols send small Hello
messages to check that a neighbor is still there. The designers of Bidirectional Forwarding
Detection (BFD) pointed out that a Hello tests the path between two routing processes, which is not
quite the same as the path that forwarded packets take. BFD was created to test between the
forwarding engines themselves, as far as possible, and to do it faster
([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). By the lesson's own reasoning, the price is one more
protocol to run on both ends.

A fault can live in either half, or in the handoff between them:

- **Control plane only:** a missing BGP advertisement, or a mismatched OSPF area.
- **Data plane only:** a packet filter dropping one TCP port, or a host's neighbor cache stuck
  trying to resolve a gateway that doesn't exist.
- **The handoff:** a route in the BGP table whose next hop is unreachable, so it is never installed
  in the FIB.

Hosts make forwarding decisions too. A host looks up a destination in its own routing table with
**longest-prefix match**: the most specific route wins. A `/24` always beats the default route
(`0.0.0.0/0`), even if the `/24` points at a dead next-hop address. If that next hop doesn't answer
ARP, the host's neighbor cache shows `INCOMPLETE` or `FAILED`. The packet never leaves the Ethernet
segment at all, however healthy the routers are.

Longest-prefix match comes from the way addresses are grouped. Classless Inter-Domain Routing (CIDR)
lets one short prefix stand for many networks, which keeps routing tables small. A smaller piece of
that block can still have a route of its own, so several routes may cover one address, and routers
must use the most specific
([RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2)).

<details class="deeper"><summary>Going deeper: the neighbor cache states</summary>

ARP exists because Ethernet and IP number things differently. David Plummer described the problem in
November 1982: Ethernet needs a 48-bit address, IP uses 32 bits, and the two need have no relation
to each other. He had each machine ask only when it needed an answer. Regular announcements would
have filled every table with entries for machines it would never talk to
([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)). By the lesson's own reasoning, the cost is a short wait before the first
packet to a new neighbor.

A stored answer can go out of date, when a card is swapped or a machine fails. Neighbor Discovery
therefore tracks how fresh each entry is, and only for neighbors it is sending to. It also waits a
moment before probing, because a reply to ordinary traffic may prove the neighbor is there and save
the probe ([RFC 4861 §7.3](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.3)).

Linux uses the same state machine for ARP (IPv4) and Neighbor Discovery (IPv6), from RFC 4861
§7.3.2:

| State | Meaning |
|---|---|
| `INCOMPLETE` | a request was sent; no answer yet. Packets for this neighbor wait in a short queue |
| `REACHABLE` | an answer, or traffic proving two-way contact, arrived recently (about 30 s by default) |
| `STALE` | the entry is old but still used; the next packet sent moves it to `DELAY` |
| `DELAY` | waiting a few seconds for upper-layer proof (such as a TCP acknowledgment) before probing |
| `PROBE` | sending unicast requests to confirm the neighbor is still there |
| `FAILED` | (Linux) probes went unanswered; packets for it are dropped |
| `PERMANENT` | (Linux) configured by hand; never expires |

`STALE` is normal and harmless: most entries on a quiet host sit there. `INCOMPLETE` that never
turns `REACHABLE`, or `FAILED`, means nothing answered for that address on that segment, and every
packet routed through that next hop is lost before it leaves the host. A neighbor entry with the
*wrong* MAC address, by contrast, can be `REACHABLE` and still send traffic to the wrong machine.

</details>

```quiz
question: "A host has a default route and a more specific /24 route whose next hop doesn't answer ARP. Where does a packet to an address in that /24 go?"
choices:
  - text: "Out of the default route, since the /24's next hop is dead"
    why: "Longest-prefix match picks the /24 regardless of whether its next hop answers."
  - text: "Nowhere: the host waits on ARP for the dead next hop, and the packet never leaves the segment"
    correct: true
    why: "The /24 wins the lookup, the neighbor entry stays INCOMPLETE or FAILED, and the packet is lost before any router sees it."
  - text: "To the default gateway, which redirects it"
    why: "The host never sends it to the default gateway; the /24 route wins first."
```

## Paired captures and counter deltas

When you suspect one device in the middle of the path, don't guess from its tables. Prove what it
actually does, with two techniques:

1. **Paired ingress and egress captures.** Capture on the interface where the packet should arrive
   and on the interface where the FIB says it should leave, while sending a known test flow:
   - Arrives at ingress, leaves at egress: **this device forwarded it.** Move downstream.
   - Arrives at ingress, **never leaves** egress: **this device dropped or misrouted it.** Check
     its FIB lookup, neighbor cache, and packet-filter rules.
   - Never arrives at ingress: **the drop happened upstream.** Move toward the source.
2. **Counter deltas.** A single counter reading ("4,120 drops") could be from last Tuesday. Read the
   counter before your test, send a fixed number of packets (say, 3 pings or 1 HTTP request), and
   read it again immediately after. If a rule's drop counter jumps by exactly the number of packets
   you sent, you have a direct hit.

The advice about two readings is built into the way counters are defined. The standard for network
management data gives a counter no fixed starting value, and says that a single value of one has, in
general, no information content. It also wraps back to zero when it reaches its maximum
([RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6)). Only the difference
between two readings means something.

### What a capture filter does, and what it hides

A capture tool runs as an ordinary program, so each packet must be copied to it from the operating
system's kernel. Copying packets nobody wanted is wasted work. The Berkeley Software Distribution
(BSD) Packet Filter therefore tests each packet where it already lies in memory, before copying
anything ([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)). Tcpdump
turns the filter you type into a small program for it.

That design has a catch for you. A packet your filter rejects is never copied, so it leaves no trace
in the capture. If a capture is empty, widen the filter before you conclude that nothing arrived.

<details class="deeper"><summary>Going deeper: where tcpdump and its filters came from</summary>

Tcpdump was first written by Van Jacobson, the author of traceroute, during research into how well
TCP and Internet gateways performed. It was loosely based on Sun's etherfind, and Steven McCanne of
Lawrence Berkeley Laboratory later rewrote the parts that had come from it
([tcpdump README](https://web.mit.edu/freebsd/head/contrib/tcpdump/README)).

Filtering in the kernel was not new. An earlier kernel filter had been designed for the small
computers of 1980 and suited newer processors badly. McCanne and Jacobson presented the BSD Packet
Filter in January 1993
([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)).

</details>

<details class="deeper"><summary>Going deeper: where a capture taps the packet</summary>

On Linux, `tcpdump` receives a copy of every packet at a fixed point in the kernel's path, and that
point is not the same in both directions
([Linux net/core/dev.c](https://github.com/torvalds/linux/blob/master/net/core/dev.c)):

- **Receive:** the copy is taken as the packet arrives from the driver, *before* traffic control,
  netfilter (the kernel's packet filter) and routing. So an ingress capture shows packets the router is about to drop: seeing
  a packet arrive proves it reached the device, not that the device accepted it.
- **Transmit:** the copy is taken as the packet is handed to the driver, *after* routing, netfilter
  and the egress queue. So an egress capture shows only packets the router really sent.

That asymmetry is what makes paired captures conclusive: "in the ingress capture, missing from the
egress capture" means the device itself discarded it. Many hardware routers are different. Their
forwarding hardware typically handles transit packets itself
([RFC 3746 §2](https://www.rfc-editor.org/rfc/rfc3746.html#section-2)), so a
capture on the central processing unit (CPU) may see only traffic to and from the router itself.
There you may need port mirroring or the hardware's own drop counters instead; check your platform.

</details>

### A worked isolation example

Suppose Host A (`10.10.1.10`) and Host C (`10.10.2.10`) both open `http://server-b/`. Host C gets
the page; Host A gets "Connection refused" at once:

1. **Compare with the working baseline:** Host C reaches Server B over HTTP, so Server B is up and
   its web server program is running.
2. **Divide by layer:** Host A can ping Server B, which clears the physical, link and network
   layers in both directions. An immediate "refused", rather than a timeout, already says something
   answered.
3. **Divide by path with paired captures:** Capture TCP port 80 on Router 2's egress interface
   (facing Server B) and on Server B itself while Host A sends one request.
   - Suppose both captures show Host A's `SYN` arriving, and Server B answering it with
     `RST, ACK`.
   - That clears every router on the path: the request got there and an answer came back. The
     reason is on Server B, and the capture shows which destination address the `SYN` carried.
4. **Confirm on the host:** Compare that address with what the web server program listens on
   (`ss -ltn` on Server B), and with what each client resolved (`getent hosts server-b` on Host A
   and Host C). If Host A's `SYN` went to an address with no listener, the kernel answers `RST`
   (RFC 9293 §3.10.7.1). The evidence then points at name resolution or the address the web server
   program listens on, not the network. And you know that before you change a single line of
   configuration.

```show
title: In at ingress, missing at egress
text: Capture on both sides of Router Y while Host A sends a known test flow.
simplifies: Generic stage. The cause of the drop is left out; the point is how the two captures locate it.
stage:
  nodes:
    hosta: {at: [40, 160], kind: host, label: Host A}
    rx: {at: [330, 160], label: Router X}
    ry: {at: [620, 160], label: Router Y}
    srvb: {at: [910, 160], kind: host, label: Server B}
  links: [hosta-rx, rx-ry, ry-srvb]
tables:
  "Router Y captures":
    columns: [interface, test packets seen]
    rows:
      - [ingress (from Router X), 0]
      - [egress (to Server B), 0]
simulate:
  - caption: Host A sends three SYNs. All three show up in the capture on Router Y's ingress interface, so Host A and Router X are cleared.
    send: [{path: [hosta, rx, ry], label: "3 × SYN", color: "#e8590c"}]
    ports: {ry:rx: {text: "in: 3", tone: ok}}
    tables: {"Router Y captures": {set: [["ingress (from Router X)", 3]]}}
  - caption: The egress capture towards Server B stays empty. The packets entered Router Y and never left, so Router Y itself discarded them.
    send: [{from: ry, to: srvb, label: "3 × SYN", color: "#e8590c", drop: "never left"}]
    ports: {ry:srvb: {text: "out: 0", tone: bad}}
  - caption: Next, read Router Y's drop counters before and after one more test. A counter that moves by exactly the packets you sent names the reason.
```

```quiz
question: "A capture on Router Y's ingress interface shows no test packets at all. What does that tell you?"
choices:
  - text: "Router Y is dropping them"
    why: "A packet dropped inside Router Y would still show in its ingress capture, because the receive copy is taken before filtering and routing."
  - text: "The packets are lost before Router Y: move towards the source"
    correct: true
    why: "They never arrived, so the drop is upstream, at Router X, the link, or the sender."
  - text: "The capture is broken, so captures can't be trusted here"
    why: "Possible, but test the capture with traffic you know arrives before blaming it."
```

```quiz
question: "Why is a single reading of 4,120 on a drop counter weak evidence?"
choices:
  - text: "Counters on routers are often wrong"
    why: "They count fine; the trouble is that one reading has no time attached."
  - text: "It may come from any time since the last reset; only a change during your test ties it to your traffic"
    correct: true
    why: "Read it before and after sending a known number of packets. A jump by that number is a direct hit."
  - text: "4,120 is too small to matter"
    why: "Size doesn't matter here; whether it moves with your test does."
```

## Red herrings and baselines

Every real network has harmless noise: stale neighbor entries on unused ports, old log messages
from a reboot three days ago, interface counters that stopped climbing hours ago. A **baseline**
tells you what is normal. It can be a healthy peer host (like Host C above) or a saved snapshot of
normal state. With one, you don't waste twenty minutes "fixing" something that has nothing to do
with the ticket.

Some things look wrong on every healthy network, and are worth recognizing on sight:

- **`STALE` neighbor entries.** Normal for any neighbor that hasn't been talked to recently (see
  the neighbor-state fold above). Only `INCOMPLETE` that never resolves, or `FAILED`, is a problem.
- **Stars at one hop of a traceroute** while later hops answer: ICMP rate limiting or a router that
  doesn't answer from that address, as the stars table explains.
- **A large error or drop counter** that doesn't move while you test: history, not the fault.
- **A routing protocol log full of old neighbor flaps** from a maintenance window last week.
- **A higher round-trip time to one router** than to the router after it: the router is slow to
  *generate* replies, not to forward.

The test for each is the same: does it differ between the failing case and the working one, and
does it change while you reproduce the fault? If it is the same on the healthy host, or doesn't move
during the test, set it aside.

```show
title: Compare with a baseline before you chase anything
text: Host A fails, Host C works. Line up what each one shows and keep only the differences.
simplifies: Generic stage; each check is one row in the table, not a real command's output.
stage:
  nodes:
    hosta: {at: [60, 80], kind: host, label: Host A (fails)}
    hostc: {at: [60, 260], kind: host, label: Host C (works)}
    rx: {at: [400, 170], label: Router X}
    srvb: {at: [760, 170], kind: host, label: Server B}
  links: [hosta-rx, hostc-rx, rx-srvb]
tables:
  "Host A vs Host C":
    columns: [check, Host A, Host C]
    rows:
      - [gateway neighbor entry, STALE, STALE]
      - [interface error counter, 12, 9]
simulate:
  - caption: Both hosts show a STALE entry for the gateway and a few old interface errors. These look odd, but they are the same on the healthy host, so they are noise.
  - caption: Both hosts ping Server B by address and get replies. Same again, so the route there and back is not the difference.
    send:
      - {path: [hosta, rx, srvb], label: ping, color: "#e8590c"}
      - {path: [hostc, rx, srvb], label: ping, color: "#e8590c", at: 0.3}
    tables: {"Host A vs Host C": {set: [[ping by address, replies, replies]]}}
  - caption: Each host looks up server-b's address. The answers differ. That is the one row that differs, and it is where to dig.
    tables: {"Host A vs Host C": {set: [[server-b resolves to, other address, Server B]]}}
```

## Seen in a running lab

In the `tshoot-method` lab, a traceroute from the client towards the app server crosses r1, r2 and
r3. A capture on the client while it runs shows each hop's Time Exceeded message, with the quoted
probe inside it:

```text
client# traceroute -n 192.168.2.10
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.273 ms  0.010 ms  0.007 ms
 2  10.0.1.1  0.046 ms  0.011 ms  0.008 ms
 3  10.0.2.1  0.050 ms  0.014 ms  0.012 ms
 4  192.168.2.10  0.097 ms  0.027 ms  0.016 ms
client# tcpdump -nni eth1 -vv icmp
...
04:50:25.241757 IP (tos 0xc0, ttl 63, id 52907, offset 0, flags [none], proto ICMP (1), length 88)
    10.0.1.1 > 192.168.1.10: ICMP time exceeded in-transit, length 68
	IP (tos 0x0, ttl 1, id 21094, offset 0, flags [none], proto UDP (17), length 60)
    192.168.1.10.39232 > 192.168.2.10.33437: [udp sum ok] UDP, length 32
...
    192.168.2.10 > 192.168.1.10: ICMP 192.168.2.10 udp port 33443 unreachable, length 68
	IP (tos 0x0, ttl 1, id 37160, offset 0, flags [none], proto UDP (17), length 60)
    192.168.1.10.59998 > 192.168.2.10.33443: [udp sum ok] UDP, length 32
...
```

Linux traceroute sends three UDP probes per hop, to destination ports counting up from 33434, and
the first hop's three probes use 33434 to 33436. The Time Exceeded shown answers the first probe for
hop 2. Its outer source, `10.0.1.1`, is r2's address towards r1, which traceroute prints as hop 2.

The indented lines are the quote: the start of the probe that expired. It shows `ttl 1` (the probe
arrived at r2 with one hop left) and destination port 33437, which tells traceroute which probe this
answer belongs to. The outer `ttl 63` says the reply itself crossed one router, r1, on its way back.

At hop 4 the probe reaches the app server, which has no program on that port, so it answers Port
Unreachable instead, and traceroute stops.

Read the outer source address to learn the hop, and the quoted destination port to match it to its
probe.

## Summary

- A ping by address that works clears the physical, link and network layers, both ways, on that one
  path. It says nothing about TCP or the application.
- A ping that fails doesn't say which direction failed. ICMP never promised a report, so silence
  proves little.
- Traceroute finds hops by letting probes expire. Stars at one hop with answers from later hops mean
  that hop is still forwarding.
- In a capture, repeated SYNs with no reply mean packets vanish silently, and a Reset proves both
  directions work.
- The control plane builds the RIB, and the data plane forwards with the FIB, the neighbor cache and
  the packet filters. A fault can sit in either, or in the handoff between them.
- A host makes forwarding decisions too. The most specific route wins, even if its next hop never
  answers.
- Capture on both sides of a device with a known test flow. A packet that arrives and never leaves
  was dropped or misrouted there.
- One counter reading means nothing. Read it before and after a known number of test packets, and
  set aside whatever looks the same on a healthy host.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Echo Request, Echo Reply | the ICMP question and answer that ping sends and waits for | What ping actually proves (and what it hides) |
| Time to Live (TTL) | a countdown in each packet, lowered by 1 at every router; at 0 the packet is dropped | How traceroute maps a path—and why it prints stars |
| Time Exceeded | the ICMP error a router sends when a packet's TTL runs out; it quotes the start of that packet | How traceroute maps a path—and why it prints stars |
| SYN, SYN-ACK, ACK | the three segments that open a TCP connection | Reading TCP handshakes in a capture |
| Reset (RST) | an active refusal; it shows that packets cross both ways | Reading TCP handshakes in a capture |
| Routing Information Base (RIB) | the table of winning routes that the control plane builds | Control plane versus data plane inside a router |
| Forwarding Information Base (FIB) | the kernel's compact forwarding table, built from the RIB | Control plane versus data plane inside a router |
| Neighbor cache | the table of next hops and their hardware addresses, filled by ARP or Neighbor Discovery | Control plane versus data plane inside a router |
| Longest-prefix match | the rule that the most specific route covering an address wins | Control plane versus data plane inside a router |
| Paired captures | captures on the way in and the way out of one device, during the same test | Paired captures and counter deltas |
| Counter delta | the change in a counter between two readings taken around a test | Paired captures and counter deltas |
| Baseline | a healthy peer or a saved snapshot that shows what normal looks like | Red herrings and baselines |

## Check your understanding

1. Host A cannot ping Server B, and traceroute from Host A prints `* * *` starting at hop 2. Does
   that prove hop 2 is dropping Host A's packets?

   <details class="deeper"><summary>Answer</summary>

   No. Hop 2 might be forwarding the packets normally while either blocking ICMP Time Exceeded or
   lacking a return route back to Host A. Capturing at Server B tells you immediately whether the
   forward packets are arriving.

   </details>

2. A client's web request to a server fails immediately with a TCP `RST, ACK` in the capture. Why
   does that rule out a missing return route?

   <details class="deeper"><summary>Answer</summary>

   A `RST, ACK` had to travel back from the server (or an intermediate device) to the client. Both
   the forward and return IP paths worked; something actively rejected the connection, such as a
   stopped web service or a reject rule.

   </details>

3. A router's routing table shows a valid route to `10.10.9.0/24` via `eth2`, yet paired captures
   show TCP port 80 packets entering `eth1` and never leaving `eth2`. Which plane holds the fault?

   <details class="deeper"><summary>Answer</summary>

   The data plane. The control plane has the route, but something in the forwarding path—such as a
   packet filter, a failed ARP lookup on `eth2`, or an MTU drop—is discarding the packets before
   they leave.

   </details>

4. Why is a single snapshot of a firewall drop counter weak evidence compared to two readings taken
   around a test?

   <details class="deeper"><summary>Answer</summary>

   A single reading shows cumulative history since the last reboot or counter reset. Taking a
   before-and-after delta while sending a known number of test packets proves that *your* failing
   traffic is hitting that exact rule right now.

   </details>

## Where you'll see this

- `tshoot-method`: paired captures, working baselines, forward-versus-return isolation, and host
  routing checks across a network running OSPF and external BGP (eBGP).
- `tshoot-mtu-blackholes`: capturing ICMP errors hop by hop to separate control-plane routing from
  data-plane MTU drops.
- `tshoot-asymmetry-ecmp`: comparing captures across parallel links when only part of the traffic
  fails, or the return path differs from the forward one.
- `tshoot-capstone`: triaging a multi-layer incident from underlay to overlay using captures and
  state tables in dependency order.

## Reference

- Van Jacobson, [traceroute.c header comment](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c) (FreeBSD source), signed 20 December 1988: how probes and Time Exceeded map the path, the 48-hour origin, credit to Steve Deering, Guy Almes and Matt Mathis, the required kernel change, the Sun-3 trace with the last half of the gateways missing and the `!` for replies with TTL ≤ 1 (One more cause of stars, Going deeper: where traceroute came from, and its first stars)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP Echo, Time Exceeded, Destination Unreachable
- [RFC 9293 §3.5 and §3.8](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): the handshake and retransmission
- [RFC 9293 §3.10.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.10.7.1): a segment for a connection that does not exist gets a reset (worked isolation example)
- [RFC 6298](https://www.rfc-editor.org/rfc/rfc6298.html): computing TCP's retransmission timer
- [RFC 4861 §7.3.2](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.3.2): neighbor cache states
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_syn_retries`, `tcp_syn_linear_timeouts`, `tcp_retries2`; and for ICMP, `icmp_ratelimit` (default 1000 ms), `icmp_msgs_per_sec` (10000), `icmp_ratemask` (default: Destination Unreachable, Source Quench, Time Exceeded, Parameter Problem)
- Brice Augustin and others, ["Avoiding traceroute anomalies with Paris traceroute"](https://arxiv.org/abs/0904.2733), Internet Measurement Conference, 2006: keeping the flow identifier constant; the UDP checksum and the ICMP identifier and sequence number trick. Project home page: [Paris traceroute](https://paris-traceroute.net/)
- [Microsoft Learn, tracert](https://learn.microsoft.com/windows-server/administration/windows-commands/tracert): Windows tracert uses ICMP Echo Requests
- [Linux net/core/dev.c](https://github.com/torvalds/linux/blob/master/net/core/dev.c): packet-capture taps on receive (before traffic control and netfilter) and in the transmit path
- [Linux include/net/tcp.h](https://github.com/torvalds/linux/blob/master/include/net/tcp.h): minimum retransmission timeout (a fifth of a second) and initial timeout (one second)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): default 56 data bytes
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): Linux neighbor-cache defaults, including the small queue for unresolved addresses
- [RFC 3746 §2](https://www.rfc-editor.org/rfc/rfc3746.html#section-2): forwarding elements are typically specialized hardware
- [curl, CURLOPT_CONNECTTIMEOUT](https://curl.se/libcurl/c/CURLOPT_CONNECTTIMEOUT.html): the 300-second default connect timeout
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html): UDP probes from port 33434, ICMP and TCP methods
- [Linux net/ipv4/inetpeer.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/ipv4/inetpeer.c): `inet_peer_xrlim_allow()`, the per-destination token bucket with a burst of six intervals (`XRLIM_BURST_FACTOR`)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): Linux neighbor states, including `failed` and `permanent`
- [RFC 889 §1](https://www.rfc-editor.org/rfc/rfc889.html#section-1): David Mills, "Internet Delay Experiments", December 1983: the earlier PING program (Introduction)
- Mike Muuss, [ping.c header comment](https://github.com/freebsd/freebsd-src/blob/main/sbin/ping/ping.c) (FreeBSD source), dated December 1983 (Introduction)
- [RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3): no ICMP error about an ICMP error
- [RFC 1122 §3.2.2.6](https://www.rfc-editor.org/rfc/rfc1122.html#section-3): every host must answer Echo Requests
- [RFC 1812 §4.3.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2): how much an ICMP error quotes (§4.3.2.3), when none is sent (§4.3.2.7) and rate limiting (§4.3.2.8); also [§2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2) for longest-prefix match and [§5.3.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.3.1) for TTL
- [RFC 4443 §2.4](https://www.rfc-editor.org/rfc/rfc4443.html#section-2.4): required rate limiting of ICMP errors in IPv6, and the token bucket
- [RFC 6633 §1](https://www.rfc-editor.org/rfc/rfc6633.html#section-1): why Source Quench was retired
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): what routing protocol Hellos do and don't test, and the goals of BFD
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): why ARP exists, and why it asks on demand
- [RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6): a single counter value has no information content
- [tcpdump README](https://web.mit.edu/freebsd/head/contrib/tcpdump/README) (FreeBSD source, copy at the Massachusetts Institute of Technology): who wrote tcpdump, and why (Going deeper: where tcpdump and its filters came from)
- Steven McCanne and Van Jacobson, ["The BSD Packet Filter: A New Architecture for User-level Packet Capture"](https://www.tcpdump.org/papers/bpf-usenix93.pdf), USENIX Winter Conference, January 1993: filtering in the kernel before copying (§1, §2)
