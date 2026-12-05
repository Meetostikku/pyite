# Evidence, captures, and control vs data plane

The troubleshooting method asks you to replace guesses with evidence. Before you touch a router, you
need to know what your everyday diagnostic tools actually put on the wire, what a healthy exchange
looks like, and how a router's beliefs can diverge from what it does to real packets. This lesson
covers those mechanics in plain English so every capture and table you read in the labs makes
immediate sense.

## What ping actually proves (and what it hides)

A ping sends an Internet Control Message Protocol (ICMP, Request for Comments (RFC) 792) **Echo
Request** (Type 8, Code 0) carrying a 16-bit identifier, a 16-bit sequence number, and a small
payload (56 bytes by default on Linux, making an 84-byte Internet Protocol version 4 (IPv4) packet:
20-byte IPv4 header + 8-byte ICMP header + 56-byte data). The destination swaps the source and
destination IP addresses and returns an **Echo Reply** (Type 0, Code 0) with the same identifier and
sequence number.

```figure
type: header
title: ICMP Echo Request header (RFC 792), as sent by ping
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

1. **Physical and link layers:** every interface along the path is up, and every Ethernet segment
   resolved the next hop's Media Access Control (MAC) address through the Address Resolution
   Protocol (ARP, RFC 826) for IPv4 or Neighbor Discovery (ND, RFC 4861) for IPv6.
2. **Forward IP routing:** every router from source to destination had a route matching the
   destination IP address.
3. **Return IP routing:** the destination and every router on the way back had a route matching the
   source IP address.

A failing ping proves far less. From the sender's chair, a request dropped at hop 1 looks identical
to a reply dropped at the last hop on the way back. Silence never tells you *which* direction
failed; only a capture or a counter on a device along the path splits forward from return.

Equally important: a *working* ping never clears Layer 4 or Layer 7. A firewall can permit ICMP
while dropping Transmission Control Protocol (TCP) port 80, an application server can be powered on
with its web daemon stopped, or a narrow Maximum Transmission Unit (MTU) link can pass 84-byte
pings while silently dropping 1,500-byte data packets.

## How traceroute maps a path—and why it prints stars

Every IPv4 header carries an 8-bit **Time to Live (TTL)** field (IPv6 calls the same field **Hop
Limit**). Each router decrements TTL by 1 before forwarding a packet. If TTL reaches 0, the router
drops the packet and returns an **ICMP Time Exceeded** message (Type 11, Code 0), quoting the
original IP header and the first 8 bytes of its payload so the sender knows which probe expired.

Traceroute turns that loop-prevention mechanism into a path map. It sends a first batch of probes
with TTL 1 (so hop 1 expires them and replies with its own IP address), then TTL 2 (hop 2 replies),
then TTL 3, and so on until the destination answers—with ICMP Port Unreachable (Type 3, Code 3) for
classic User Datagram Protocol (UDP) probes, or Echo Reply for ICMP probes.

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

When a hop prints `* * *`, beginners often assume the router dropped the forward packet. In fact,
four completely different things produce stars at hop N:

| What you see | Possible causes | How to tell them apart |
|---|---|---|
| Stars at hop N, then normal hops at N+1 and beyond | Hop N rate-limits or blocks ICMP Time Exceeded, or has no return route for its own source IP | End-to-end traffic still reaches the destination; hop N is forwarding normally |
| Stars from hop N all the way to the end | Forward packet dropped at hop N, **or** return path broken from hop N onward | Capture at the destination: if probes arrive, the forward path works and the return path is broken |
| A sudden jump in round-trip time at hop N that stays high | Real propagation or queueing delay on the link before hop N | Round-trip time stays elevated for every later hop too |
| A high round-trip time at hop N only, then low again at N+1 | Slow control-plane ICMP generation on hop N (not a data-plane delay) | Later hops are fast, so forwarding through hop N is fast |

Notice the trap in row 2: every ICMP Time Exceeded message is a brand-new packet sourced from the
intermediate router's interface IP address. If that router lacks a route back to Host A, the Time
Exceeded message dies on the way back and prints stars even if Host A's packet sailed straight
through to Server B.

## Reading TCP handshakes in a capture

When ping works but an application fails, the next question is what happens at Layer 4. A TCP
connection (RFC 9293) opens with a three-way handshake using header control flags:

1. **SYN (Synchronize):** the client sends a segment with the SYN flag set and its initial sequence
   number.
2. **SYN-ACK (Synchronize-Acknowledgement):** if the server is listening on that destination port,
   it replies with both SYN and ACK set.
3. **ACK (Acknowledgement):** the client confirms the server's sequence number, and the connection
   enters `ESTABLISHED` so application bytes—such as a Hypertext Transfer Protocol (HTTP) request—can
   flow.

In a packet capture, those three frames and their timing distinguish four distinct failures in
seconds:

| What the capture shows at the client | What it means | Where to look next |
|---|---|---|
| Repeated `SYN` (1 s, 2 s, 4 s apart) with **no reply** | Silent drop on the forward path, silent drop on the return path, or a host sending to a dead gateway | Capture on the server and at intermediate hops to see where `SYN` disappears |
| `SYN` followed immediately by `RST, ACK` (Reset) | Packet reached the server (or a rejecting firewall), but nothing is listening on that port—or a policy actively rejected it | Check the listening service on the server or a reject rule on the path |
| `SYN`, `SYN-ACK`, `ACK` succeed, then data stalls | Handshake works, but larger packets or post-handshake packets are dropped | Suspect an MTU black hole, a stateful device missing one direction, or an application stall |
| `SYN`, `SYN-ACK`, `ACK`, `HTTP GET`, then HTTP `403` / `500` | The network delivered the request and the reply cleanly | The fault is in the application or its configuration, not the network |

A silent timeout and an active Reset are opposites. A Reset proves two-way network reachability:
your packet arrived, and a reply came all the way back. Repeated SYNs with exponential backoff
(roughly 1, 2, 4, 8 seconds on Linux) mean packets are vanishing into a black hole—either a drop
rule, a missing route, or a failed Layer 2 lookup.

## Control plane versus data plane inside a router

Every router runs two distinct halves that talk to each other but do completely different jobs:

- **The control plane** discovers topology and chooses paths. Routing protocols such as Open
  Shortest Path First (OSPF, RFC 2328) and Border Gateway Protocol (BGP, RFC 4271) exchange control
  messages, build protocol tables, and feed winning routes into the **Routing Information Base
  (RIB)**.
- **The data plane** moves each arriving packet at wire speed. It reads the **Forwarding
  Information Base (FIB)**—the kernel's compiled forwarding table distilled from the RIB—along with
  the **neighbor (ARP/ND) cache**, interface MTU limits, and **packet filters** (access control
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

A fault can live purely in the control plane (a missing BGP advertisement or a mismatched OSPF
area), purely in the data plane (a packet filter dropping one TCP port, or a host's neighbor cache
stuck trying to resolve a non-existent gateway), or in the handoff between them (a route present in
the BGP table whose next hop is unreachable, so it is never installed in the FIB).

When a host looks up a destination in its own routing table, it uses **longest-prefix match**: a
more specific route (such as a `/24`) always beats the default route (`0.0.0.0/0`), even if the
specific route points at a dead next-hop address. If that next hop does not answer ARP, the host's
neighbor cache shows `INCOMPLETE` or `FAILED`, and the packet never leaves the Ethernet segment at
all—no matter how healthy the routers are.

## Paired captures and counter deltas

When you suspect a specific transit device, avoid guessing what its tables imply. Prove what it
actually does with two techniques:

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

### A worked isolation example

Suppose Host A (`10.10.1.10`) can ping Server B (`10.10.9.10`) across Router 1 and Router 2, and
Host C (`10.10.2.10`) can open Server B's web page, but Host A's web request hangs:

1. **Compare with the working baseline:** Host C reaches Server B over HTTP, so Server B's web
   daemon is running and listening on TCP port 80.
2. **Divide by layer:** Host A's ping works, clearing L1, L2, and L3 in both directions. The fault
   is L4+ and specific to Host A's source subnet.
3. **Divide by path with paired captures:** Capture TCP port 80 on Router 2's ingress interface
   (facing Router 1) and egress interface (facing Server B) while Host A sends a web request.
   - Suppose Router 2's ingress sees Host A's `SYN` packets, and Router 2's egress sees nothing.
   - That single observation clears Host A, Router 1, and Server B, and pins the drop inside
     Router 2's data plane.
4. **Confirm with counters:** Read Router 2's packet-filter counters before and after one request
   from Host A. One drop rule increments by the exact number of `SYN` retries—proof before you
   change a single line of configuration.

## Red herrings and baselines

Every real network has harmless noise: stale neighbor entries on unused ports, old log messages
from a reboot three days ago, or interface counters that stopped incrementing hours ago. A
**baseline**—either a healthy peer host (like Host C above) or a saved snapshot of normal state—tells
you what is normal so you do not waste twenty minutes "fixing" a symptom that has nothing to do
with the ticket.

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
  routing checks across an OSPF and eBGP network.
- `tshoot-mtu-blackholes`: capturing ICMP errors hop by hop to separate control-plane routing from
  data-plane MTU drops.
- `tshoot-asymmetry-ecmp`: comparing captures across parallel links when a single router's data
  plane or return route breaks only part of the traffic.
- `tshoot-capstone`: triaging a multi-layer incident from underlay to overlay using captures and
  state tables in dependency order.
