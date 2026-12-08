# ECMP hashing, asymmetry, and stateful devices

When only one path exists between two hosts, troubleshooting is linear: walk the chain until
packets stop. Real networks rarely have just one path. They run **Equal-Cost Multi-Path (ECMP)**
links for capacity and redundancy, and their forward and return routes do not always mirror each
other. This lesson explains how routers choose among parallel paths, why standard tools mislead you
when they do, and why a stateful firewall turns harmless routing asymmetry into a hard outage.

## Why per-flow hashing beats per-packet load balancing

Suppose a router learns two equal-cost routes to the same prefix—for example, two Open Shortest
Path First (OSPF) paths with the same total cost—and installs both next hops in its Forwarding
Information Base (FIB). How should it pick which next hop gets each packet?

A tempting idea is **per-packet round-robin**: send packet 1 on the upper link, packet 2 on the
lower link, packet 3 on the upper link. In practice, per-packet splitting wrecks Transmission
Control Protocol (TCP) performance. If the two paths differ by even a millisecond of delay,
packets from the same connection arrive out of order. The receiver sends duplicate acknowledgements
(ACKs), the sender mistakes reordering for packet loss, triggers fast retransmit, and cuts its
congestion window in half.

Instead, routers use **per-flow hashing** (Request for Comments (RFC) 2991, RFC 2992). The router
feeds selected header fields from each packet into a fast hash function and maps the result to one
of the N equal-cost next hops. Every packet belonging to the same flow carries the same header
fields, produces the same hash, and rides the exact same link—preserving packet order while
spreading *different* flows across all parallel links.

```show
title: Per-packet splitting reorders a flow; per-flow hashing doesn't
text: One TCP connection crosses a router with two equal-cost paths, one slightly slower than the other.
simplifies: Generic stage; three packets of one connection, and the delay difference is exaggerated to make the reordering visible.
stage:
  nodes:
    src: {at: [60, 160], kind: host, label: Host A}
    edge: {at: [300, 160], label: edge router}
    up: {at: [560, 50], label: upper path}
    lo: {at: [560, 270], label: "lower path (slower)"}
    far: {at: [800, 160], label: far edge}
    dst: {at: [960, 160], kind: host, label: Server B}
  links: [src-edge, edge-up, edge-lo, up-far, lo-far, far-dst]
simulate:
  - caption: "Per-packet round-robin: segment 1 goes up, segment 2 down, segment 3 up. Segment 2 takes the slower path and arrives after segment 3."
    send:
      - {path: [src, edge, up, far, dst], label: "seg 1", color: "#e8590c"}
      - {path: [src, edge, lo, far, dst], label: "seg 2", color: "#c2255c", at: 0.2}
      - {path: [src, edge, up, far, dst], label: "seg 3", color: "#e8590c", at: 0.3}
  - caption: Server B sees 1, 3, 2 and sends duplicate ACKs. Host A takes the reordering for loss, retransmits and halves its sending rate.
    send: [{path: [dst, far, up, edge, src], label: "dup ACK", color: "#1c7ed6"}]
  - caption: "Per-flow hashing: every segment has the same addresses and ports, so the same hash, so the same path. They arrive in order."
    send:
      - {path: [src, edge, up, far, dst], label: "seg 1", color: "#2b8a3e"}
      - {path: [src, edge, up, far, dst], label: "seg 2", color: "#2b8a3e", at: 0.2}
      - {path: [src, edge, up, far, dst], label: "seg 3", color: "#2b8a3e", at: 0.4}
```

```quiz
question: "Why does a router hash per flow rather than alternate packets across equal-cost paths?"
choices:
  - text: "Hashing is faster to compute than alternating"
    why: "Speed isn't the point; alternating is trivial to compute too. The problem is what alternating does to TCP."
  - text: "So every packet of one flow takes the same path and arrives in order"
    correct: true
    why: "Reordering makes TCP see duplicate ACKs, retransmit and slow down; per-flow hashing avoids it while still spreading different flows."
  - text: "So both paths carry exactly the same amount of traffic"
    why: "Per-flow hashing spreads flows, not bytes; one big flow can still load one path more than the other."
```

## Layer 3 versus Layer 4 hashing

Which header fields go into the hash changes how traffic spreads across parallel links:

| Hash policy | Header fields hashed | What happens to 10 TCP connections between Host A and Server B? |
|---|---|---|
| **Layer 3 (2-tuple)** | Source Internet Protocol (IP), destination IP | Every connection has the same two IP addresses, so **all 10** hash to the same single link while the other link sits idle |
| **Layer 4 (5-tuple)** | Source IP, destination IP, IP protocol, source port, destination port | Each connection uses a different ephemeral source port, so the 10 connections spread across **all** parallel links |

Layer 3 hashing has one narrow advantage: it keeps **fragmented IP packets** together, because
only the first fragment carries the Layer 4 port numbers. Under Layer 4 hashing, fragment 1 hashes
on the full 5-tuple while fragments 2 and 3 lack ports and may hash onto a different link. For
modern unfragmented TCP traffic, however, Layer 3 hashing causes severe load imbalance whenever a
few host pairs (such as an application server talking to a database, or a storage replication pair)
generate many parallel connections.

### ECMP polarization

In a multi-stage fabric (such as leaf-spine switches), if two consecutive routers use the **exact
same hash function and seed** on the exact same 5-tuple, every flow that hashed to "odd" at stage 1
also hashes to "odd" at stage 2—leaving half the downstream links unused. Real switches avoid this
**ECMP polarization** by mixing a per-device random hash seed into the calculation at each hop.

<details class="deeper"><summary>Going deeper: what happens to flows when a path is added or lost</summary>

The simplest mapping takes the hash modulo N, the number of next hops. It spreads flows well, but
when N changes almost every flow lands on a different link: going from 4 to 3 next hops keeps only
about a quarter of flows where they were. For plain routing that costs a few reordered packets. For
anything that keeps state per flow, such as a load balancer or a firewall pair, it breaks
connections that were never on the failed link.

RFC 2992 compares modulo-N with **hash-threshold**, where the hash space is split into N
contiguous regions, one per next hop. Removing one next hop then moves its own flows and some of its neighbours' as the boundaries
shift: between a quarter and a half of all flows, against (N−1)/N for modulo-N (RFC 2992 §4). **Resilient hashing** goes further: the router keeps a fixed table of many
buckets, each pointing at a next hop, and on a failure rewrites only the buckets that pointed at the
lost link. Linux offers this as a next-hop group of `type resilient` (kernel 5.13 and later), and
most data-centre switches have an equivalent.

</details>

```show
title: Same two hosts, three connections, two hash policies
text: A backup client opens three TCP connections to one server across two equal-cost paths.
simplifies: Generic stage; which path a hash picks is illustrative, the point is what changes between the two policies.
stage:
  nodes:
    cli: {at: [60, 160], kind: host, label: backup client}
    edge: {at: [320, 160], label: edge router}
    up: {at: [580, 50], label: upper path}
    lo: {at: [580, 270], label: lower path}
    srv: {at: [880, 160], kind: host, label: server}
  links: [cli-edge, edge-up, edge-lo, up-srv, lo-srv]
tables:
  "edge router: hash input":
    columns: [policy, fields]
    rows:
      - [Layer 3, "source IP, destination IP"]
simulate:
  - caption: "Layer 3 hashing: all three connections have the same two IP addresses, so the same hash. All three ride the upper path; the lower one idles."
    send:
      - {path: [cli, edge, up, srv], label: "port 50001", color: "#e8590c"}
      - {path: [cli, edge, up, srv], label: "port 50002", color: "#c2255c", at: 0.2}
      - {path: [cli, edge, up, srv], label: "port 50003", color: "#1c7ed6", at: 0.4}
    ports: {edge:lo: {text: idle, tone: warn}}
  - caption: "Layer 4 hashing adds the protocol and both ports. Each connection has its own source port, so the hashes differ and the connections spread."
    tables: {"edge router: hash input": {set: [[Layer 4, "+ protocol, source port, destination port"]]}}
    send:
      - {path: [cli, edge, up, srv], label: "port 50001", color: "#e8590c"}
      - {path: [cli, edge, lo, srv], label: "port 50002", color: "#c2255c", at: 0.2}
      - {path: [cli, edge, up, srv], label: "port 50003", color: "#1c7ed6", at: 0.4}
    ports: {edge:lo: {text: busy, tone: ok}}
```

```quiz
question: "Under Layer 4 hashing, why can the fragments of one large UDP datagram take different paths?"
choices:
  - text: "Fragments have different source addresses"
    why: "All fragments carry the same source and destination addresses as the original packet."
  - text: "Only the first fragment carries the UDP ports, so the others hash on different input"
    correct: true
    why: "The later fragments have no ports to hash, so their hash can differ from the first one's. Layer 3 hashing keeps them together."
  - text: "Routers send fragments round-robin on purpose"
    why: "Routers hash fragments like any other packet; the input to the hash is what differs."
```

## Why classic traceroute lies under ECMP

Classic User Datagram Protocol (UDP) traceroute increments the destination port (`33434`, `33435`,
`33436`, …) on every single probe so it can match each returning Internet Control Message Protocol
(ICMP) Time Exceeded message to the probe that triggered it.

Under Layer 4 ECMP hashing, changing the UDP destination port changes the 5-tuple on every probe:

- Probe 1 (Time to Live (TTL) 2, port `33434`) hashes onto the **upper** router.
- Probe 2 (TTL 2, port `33435`) hashes onto the **lower** router.
- Probe 3 (TTL 3, port `33436`) may take the upper router at hop 2 and report a router on the upper
  leg, while Probe 4 (TTL 4, port `33437`) takes the lower leg—making it look as if a direct link
  exists between an upper-leg router and a lower-leg router that are not even wired together (a
  **phantom link**).

```mermaid
flowchart TD
  S["Source"] --> R1["Edge router<br/>(L4 ECMP hash)"]
  R1 -->|"port 33434 -> upper"| U["Upper transit"]
  R1 -->|"port 33435 -> lower"| L["Lower transit"]
  U --> R2["Far edge"]
  L --> R2
  U -. "phantom link<br/>(never exists!)" .-> L
```

**Paris traceroute** fixes this by holding all five flow-identifying fields (source IP, destination
IP, protocol, source port, destination port) constant across every probe, varying only fields that
ECMP routers ignore (such as the UDP payload checksum or ICMP sequence number). Even without Paris
traceroute, you can apply the same principle when troubleshooting: **pin the source port** of your
test client so the 5-tuple stays fixed. A "50% random failure" where one ECMP leg is broken then
becomes a 100% reproducible test: one pinned source port always succeeds, another always fails,
and captures on the parallel links immediately name the broken leg.

<details class="deeper"><summary>Going deeper: where the entropy comes from in tunnels and IPv6</summary>

A hash can only spread what differs between flows. Tunnels hide it: every packet in a Generic
Routing Encapsulation (GRE) tunnel between two routers carries the same outer source and destination
address and no ports, so transit routers see one flow however many connections ride inside.

Encapsulations designed for data centres put the entropy back. Virtual Extensible LAN (VXLAN)
computes the outer UDP source port from a hash of the inner headers (RFC 7348 §5, suggesting the
range 49152–65535), so transit routers hashing on the outer 5-tuple still spread inner flows.
GRE-in-UDP (RFC 8086) and Multiprotocol Label Switching (MPLS) entropy labels (RFC 6790) do the same job
for their encapsulations.

IPv6 adds a 20-bit **flow label** in the fixed header. A sender sets it per flow (RFC 6437), and
a router may hash on source, destination and flow label alone, which works even for fragments and
encrypted traffic where ports are invisible. RFC 6438 recommends that tunnel endpoints set the
outer flow label from the inner flow for the same reason.

</details>

```show
title: Classic traceroute draws a link that doesn't exist
text: UDP traceroute changes the destination port on every probe, and the edge router hashes on ports.
simplifies: Generic stage, one probe per TTL; which leg each port hashes onto is illustrative.
stage:
  nodes:
    src: {at: [60, 160], kind: host, label: source}
    edge: {at: [300, 160], label: edge router}
    up: {at: [560, 50], label: upper transit}
    lo: {at: [560, 270], label: lower transit}
    far: {at: [820, 160], label: far edge}
  links: [src-edge, edge-up, edge-lo, up-far, lo-far]
tables:
  "traceroute output":
    columns: [hop, prints]
    rows:
      - [1, edge router]
simulate:
  - caption: The TTL 2 probe uses port 33435 and hashes onto the upper leg. Hop 2 prints the upper transit router.
    send: [{path: [src, edge, up], label: "TTL 2, port 33435", color: "#e8590c", pdu: {proto: UDP probe, TTL: 2, destination port: 33435}, tag: [destination port]}]
    tables: {"traceroute output": {set: [[2, upper transit]]}}
  - caption: The TTL 3 probe uses port 33436 and hashes onto the lower leg. It expires at the far edge, reached through the lower transit router.
    send: [{path: [src, edge, lo, far], label: "TTL 3, port 33436", color: "#c2255c", pdu: {proto: UDP probe, TTL: 3, destination port: 33436}, tag: [destination port]}]
    tables: {"traceroute output": {set: [[3, far edge]]}}
  - caption: With more legs or more hops, the printed path mixes hops from different legs, suggesting links that aren't cabled. Holding every flow field constant, as Paris traceroute does, keeps all probes on one leg.
```

```quiz
question: "On a two-way ECMP path, about half of the connections to a server fail. How do you turn that into a test that fails every time?"
choices:
  - text: "Run classic traceroute until it shows the broken hop"
    why: "Its probes change ports, so they wander across both legs and can't pin down one."
  - text: "Fix the 5-tuple, for example by pinning the client's source port, and capture on each parallel link"
    correct: true
    why: "A fixed 5-tuple always hashes onto the same leg, so one pinned port always fails, another always works, and the captures name the broken leg."
  - text: "Send more traffic until the failure rate is clearer"
    why: "More random flows still spread across both legs; you learn the rate, not the leg."
```

## Asymmetric routing and stateful firewalls

Stateless IP routers make each forwarding decision independently based on the destination IP
address. If packets from Host A to Server B travel via Router U, and replies from Server B to Host
A return via Router L, stateless routers do not care—the conversation works normally.

A **stateful firewall** (or a Network Address Translation (NAT) gateway) is different. It tracks
every TCP connection in a **connection-tracking (`conntrack`)** table and only permits mid-stream
packets that belong to a handshake it watched complete:

```mermaid
stateDiagram-v2
  [*] --> SYN_SENT: Forward SYN seen
  SYN_SENT --> ESTABLISHED: Return SYN-ACK seen
  ESTABLISHED --> CLOSED: FIN / RST
  SYN_SENT --> DROPPED: Forward ACK arrives<br/>without prior SYN-ACK
```

Watch what happens when routing is asymmetric around a strict stateful firewall:

1. Host A sends `TCP SYN` toward Server B. The forward path sends it through **Firewall U**, which
   creates a half-open `SYN_SENT` entry and forwards the `SYN` to Server B.
2. Server B replies with `TCP SYN-ACK`. Because of an asymmetric return route, the reply travels
   through **Router L**, bypassing Firewall U completely.
3. Host A receives the `SYN-ACK`, completes its own handshake, and sends `TCP ACK` plus its
   application request (for example, `HTTP GET`) along the forward path—back into **Firewall U**.
4. Firewall U never saw the `SYN-ACK`, so its table still has the flow stuck in `SYN_SENT` (or has
   no established state at all). Under strict TCP tracking, Firewall U refuses to guess mid-stream
   state and **drops** the `ACK` and data packets.

The symptom is unmistakable: stateless pings (or UDP probes that do not require a TCP handshake)
may still succeed, while TCP connections stall right after the handshake. The fix is almost never
"turn off the firewall" or "make the firewall loose"; the fix is to make the forward and return
paths **symmetric** through the stateful device (or deploy active-active state synchronization
between redundant firewalls).

<details class="deeper"><summary>Going deeper: how Linux connection tracking handles a half-seen connection</summary>

Linux `conntrack` follows TCP more finely than the diagram. A `SYN` creates an entry in
`SYN_SENT`; the `SYN-ACK` in the reply direction moves it to `SYN_RECV`; the final `ACK` moves it
to `ESTABLISHED`. Each state has its own timeout: 120 seconds for `SYN_SENT`, 60 for `SYN_RECV`,
and five days (432,000 seconds) for `ESTABLISHED`. A packet that doesn't fit the state machine,
such as an `ACK` in the original direction while the entry is still `SYN_SENT`, is classed
`invalid`, and a ruleset that drops `ct state invalid` drops it.

What happens to a mid-stream packet with *no* entry depends on `nf_conntrack_tcp_loose`. At its
default of 1, Linux "picks up" the connection and creates an entry from the middle; at 0 it refuses.
Pick-up exists so a firewall can be restarted without killing every session, not to excuse
asymmetric paths.

Asymmetry breaks other checks too. Strict unicast Reverse Path Forwarding (uRPF, RFC 3704 §2.2)
drops a packet when the route back to its source doesn't point out the interface it arrived on,
which is the normal case for return traffic on an asymmetric path. Linux implements it as
`rp_filter = 1`.

</details>

```show
title: The firewall never sees the SYN, ACK
text: The forward path crosses Firewall U; the return path bypasses it through Router L.
simplifies: Generic stage with strict TCP connection tracking on Firewall U; timeouts and the loose pick-up option are in the "Going deeper" fold on connection tracking.
stage:
  nodes:
    hosta: {at: [60, 160], kind: host, label: Host A}
    edge: {at: [300, 160], label: edge router}
    fwu: {at: [560, 50], label: Firewall U}
    rl: {at: [560, 270], label: Router L}
    srvb: {at: [880, 160], kind: host, label: Server B}
  links: [hosta-edge, edge-fwu, edge-rl, fwu-srvb, rl-srvb]
tables:
  "Firewall U: connection table":
    columns: [connection, state]
    rows: []
simulate:
  - caption: Host A's SYN goes through Firewall U, which records a new connection in SYN_SENT and passes it on.
    send: [{path: [hosta, edge, fwu, srvb], label: "SYN", color: "#e8590c", pdu: {proto: TCP, flags: SYN}, tag: [flags]}]
    tables: {"Firewall U: connection table": {set: [["Host A → Server B", SYN_SENT]]}}
  - caption: Server B's route back to Host A goes through Router L. The SYN, ACK reaches Host A without crossing Firewall U.
    send: [{path: [srvb, rl, edge, hosta], label: "SYN, ACK", color: "#2b8a3e", pdu: {proto: TCP, flags: "SYN, ACK"}, tag: [flags]}]
  - caption: Host A completes the handshake and sends its ACK and request the forward way. Firewall U never saw the SYN, ACK, so to it this ACK doesn't fit the connection, and it drops it.
    send: [{path: [hosta, edge, fwu], label: "ACK + GET", color: "#e8590c", drop: "doesn't fit SYN_SENT"}]
  - caption: Pings still work, because they need no handshake state. The fix is to make both directions cross the same stateful device, not to loosen the firewall.
```

```quiz
question: "Pings between Host A and Server B work, but TCP connections stall right after the handshake. A stateful firewall sits on one of two parallel paths. What do you check first?"
choices:
  - text: "Whether the firewall allows ICMP"
    why: "The pings already work. The question is what happens to TCP's later packets."
  - text: "Which path the SYN, ACK took back, compared with the SYN's path"
    correct: true
    why: "If the SYN crossed the firewall and the SYN, ACK didn't, the firewall never saw the handshake complete and drops what follows."
  - text: "Whether the server's application is listening"
    why: "A completed handshake shows something is listening; the stall comes after it."
```

## How to isolate ECMP and asymmetry faults

1. **Intermittent failures (~50% on 2-way ECMP, ~25% on 4-way ECMP):** suspect a single broken leg.
   Hold the 5-tuple constant (pin the source port) and capture on every parallel link to see which
   leg drops traffic.
2. **Ping works, TCP stalls through a firewall:** check *both* directions independently. Inspect the
   forward routing decision on the source-side edge router and the return routing decision on the
   destination-side edge router. Capture `SYN` and `SYN-ACK` on each parallel path to verify
   whether both halves cross the same stateful device.
3. **All flows between two hosts ride one ECMP link:** verify that both next hops are truly
   installed in the FIB, then check whether the hashing router is using Layer 3 (2-tuple) or Layer
   4 (5-tuple) hashing across multiple source ports.

```quiz
question: "Through a router with four equal-cost next hops, roughly one connection in four fails, and the same connection fails every time you retry it with the same ports. What does that pattern suggest?"
choices:
  - text: "The whole destination is overloaded"
    why: "Overload would hit connections at random, not the same ones every time, and not in a steady one-in-four share."
  - text: "One of the four legs is broken, and flows that hash onto it fail"
    correct: true
    why: "Hashing sends about a quarter of flows to each leg, and a given 5-tuple always to the same one. Pin the 5-tuple and capture on each leg to find which."
  - text: "The router is load balancing per packet"
    why: "Per-packet splitting would put every connection partly on the bad leg, so nearly all of them would suffer, not a fixed quarter."
```

## Check your understanding

1. Why do routers avoid per-packet round-robin load balancing across equal-cost paths?

   <details class="deeper"><summary>Answer</summary>

   Small delay differences between parallel paths cause packets of the same TCP flow to arrive out
   of order. TCP interprets out-of-order arrivals as packet loss via duplicate ACKs, triggering
   unnecessary fast retransmits and shrinking the congestion window.

   </details>

2. Ten clients on different source IP addresses talk to one server, and traffic spreads evenly across
   two ECMP links. Yet when one backup server opens ten parallel TCP connections to that same
   server, all ten ride one link. Which hash policy is the router using?

   <details class="deeper"><summary>Answer</summary>

   Layer 3 (2-tuple) hashing on source and destination IP addresses. Different client IPs produce
   different hashes, but ten connections between the same pair of IP addresses produce the exact
   same hash every time.

   </details>

3. Classic UDP traceroute shows two different routers at hop 2. Does that mean the network is
   broken?

   <details class="deeper"><summary>Answer</summary>

   No. Classic UDP traceroute changes the destination port on every probe, so Layer 4 ECMP hashing
   sends probes down different valid equal-cost paths. Use constant-flow probing (like Paris
   traceroute or pinned source ports) to isolate a single path.

   </details>

4. A host can ping a web server, and the web server's capture shows both `SYN` arriving and
   `SYN-ACK` leaving, yet the client's `HTTP GET` never reaches the server. A stateful firewall
   sits on one of two parallel paths. What should you check?

   <details class="deeper"><summary>Answer</summary>

   Check which path the `SYN-ACK` took on the way back. If the `SYN` crossed the stateful firewall
   while the `SYN-ACK` returned on the bypass path, the firewall never saw the handshake complete
   and dropped the client's subsequent `ACK` and `HTTP GET`.

   </details>

## Where you'll see this

- `tshoot-asymmetry-ecmp`: diagnosing a single-leg ECMP black hole, a stateful firewall broken by
  asymmetric return routing, and Layer 3 versus Layer 4 ECMP hash imbalance.
- `tshoot-capstone`: verifying dual-path OSPF ECMP across a redundant core as the foundation for
  Border Gateway Protocol (BGP) and an overlay tunnel.

## Reference

- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991) and [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992): multipath issues, and modulo-N vs hash-threshold
- [RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704#section-2.2): strict reverse-path forwarding
- [RFC 6437](https://www.rfc-editor.org/rfc/rfc6437) and [RFC 6438](https://www.rfc-editor.org/rfc/rfc6438): the IPv6 flow label, and its use for ECMP in tunnels
- [RFC 6790](https://www.rfc-editor.org/rfc/rfc6790): MPLS entropy labels
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN outer UDP source port
- [RFC 8086](https://www.rfc-editor.org/rfc/rfc8086): GRE-in-UDP encapsulation
- Augustin et al., [Avoiding traceroute anomalies with Paris traceroute](https://paris-traceroute.net/), IMC 2006
- [Linux nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): TCP timeouts and `nf_conntrack_tcp_loose`
- [ip-nexthop(8)](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): next-hop groups, including `type resilient`
- [Linux nf_conntrack_proto_tcp.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/netfilter/nf_conntrack_proto_tcp.c): the TCP state table, including an original-direction ACK in `SYN_SENT` as invalid
