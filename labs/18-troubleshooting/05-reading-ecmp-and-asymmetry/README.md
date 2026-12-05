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
