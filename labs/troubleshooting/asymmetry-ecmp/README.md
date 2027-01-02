# Asymmetric paths and ECMP

## Introduction

**What this lab is.** This lab applies
layer-and-path isolation to a network where traffic can take more than one equal-cost path. The
forward journey does not always mirror the return journey.

**A quick recap.** The reading `tshoot-reading-ecmp-and-asymmetry` tells this topic's story: how
routers spread flows over parallel paths, where the two directions of a conversation part ways, and
why tools that assume a single path can mislead you. The method is the one from `tshoot-primer` and
`tshoot-method`: state the symptom exactly, compare it with something that still works, narrow it
down by layer and by hop, and test one hypothesis at a time. With more than one path, a useful
comparison is one flow against another.

**Where this lab fits.** It is the troubleshooting module's third lab, after `tshoot-method` and
`tshoot-mtu-blackholes`, and it follows the reading `tshoot-reading-ecmp-and-asymmetry`. The module
ends with `tshoot-capstone`, an incident across several protocols.

## Before you start

Work through these first:

- `tshoot-reading-ecmp-and-asymmetry`: how a router chooses among parallel paths, what traceroute
  shows on them, and how to test one flow at a time.
- `tshoot-method`: the troubleshooting loop, and captures taken hop by hop.

## Scenario

A campus edge router (`r1`) connects to a data center edge router (`r2`) across two parallel
Open Shortest Path First (OSPF) transit routers, `fw1` and `fw2`. All four routers run FRRouting (FRR). Two user subnets sit behind `r1`
(`client` and `corp`). Two services sit behind `r2` (`api` and `web`).

By design, `fw1` runs a stateful firewall, one that remembers each connection. It protects `web` (`192.168.2.10`). Traffic between
`api` (`192.168.3.10`) and `client` (`192.168.1.10`) shares both parallel paths through Equal-Cost
Multi-Path (ECMP) routing. Three tickets are open:

1. **Ticket 1 (intermittent `api` failures):** Users on `client` report that most of their
   Hypertext Transfer Protocol (HTTP) requests to `api` (`192.168.3.10`) succeed at once. The rest
   (one in four, give or take) hang and time out. Standard `traceroute` shows both `fw1` and `fw2`.
2. **Ticket 2 (`corp` cannot open `web`):** Finance users on `corp` (`192.168.4.10`) can ping
   `web` (`192.168.2.10`), yet HTTP requests to `http://192.168.2.10/` hang until timeout. You must
   keep `fw1`'s stateful firewall active.
3. **Ticket 3 (uneven return ECMP load):** Operations reports a problem with traffic from `api`
   (`192.168.3.10`) back to `client` (`192.168.1.10`). `api` opens many separate Transmission
   Control Protocol (TCP) flows on different ports, yet all of them ride a single transit router.
   They don't spread across both ECMP legs (a leg is one of the parallel paths).

The three tickets are independent. Keep both ECMP next hops active on `r1` and `r2`, and keep
`fw1`'s stateful firewall intact.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `client` | User host | — | eth1 `192.168.1.10/24` (gw `192.168.1.1`) |
| `corp` | Finance host | — | eth1 `192.168.4.10/24` (gw `192.168.4.1`) |
| `r1` | Campus edge (FRR) | `10.255.0.1/32` | eth1 `192.168.1.1/24`; eth4 `192.168.4.1/24`; eth2 `10.0.1.0/31` → fw1; eth3 `10.0.2.0/31` → fw2 |
| `fw1` | Upper transit / stateful firewall (FRR) | `10.255.0.2/32` | eth1 `10.0.1.1/31` → r1; eth2 `10.0.3.0/31` → r2 |
| `fw2` | Lower transit (FRR) | `10.255.0.3/32` | eth1 `10.0.2.1/31` → r1; eth2 `10.0.4.0/31` → r2 |
| `r2` | Data center edge (FRR) | `10.255.0.4/32` | eth1 `10.0.3.1/31` → fw1; eth2 `10.0.4.1/31` → fw2; eth3 `192.168.3.1/24` → api; eth4 `192.168.2.1/24` → web |
| `api` | Application Programming Interface (API) server | — | eth1 `192.168.3.10/24` (gw `192.168.3.1`) |
| `web` | Firewalled web server | — | eth1 `192.168.2.10/24` (gw `192.168.2.1`) |

## Concepts for this lab

### Per-flow ECMP hashing and why classic traceroute lies

A router can learn several equal-cost routes to the same destination, for example two OSPF paths
with the same total metric. It installs all of them in its Forwarding Information Base (FIB).

It could split packets round-robin across them, but that would reorder TCP segments and trigger
needless fast retransmits. So the router uses **per-flow hashing** instead (Request for Comments
(RFC) 2991, RFC 2992). It hashes selected header fields. Every packet of one flow then takes the
same link, while different flows spread across all the links. For more detail, see
`tshoot-reading-ecmp-and-asymmetry`.

RFC 2991 (November 2000) gives the reasons for avoiding packet-by-packet splitting: packets arrive out
of order, the largest packet that fits can change from one packet to the next, and tools such as ping
and traceroute become less reliable
([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). Per-flow hashing has a cost too.
By the lesson's own reasoning, it shares out flows, not bytes, so the split is even only on average and only with many flows.

Classic User Datagram Protocol (UDP) `traceroute` raises the destination port on every probe
(`33434`, `33435`, `33436`, …). That is how it matches each returning Internet Control Message
Protocol (ICMP) Time Exceeded message to the probe that caused it. But a router that hashes on
Layer 4 ports sees a new flow with every probe.

Probe 1 (Time to Live (TTL) 2, port `33434`) may
hash onto one transit router, and probe 2 (TTL 2, port `33435`) onto the other. Across several
stages, classic `traceroute` can even invent **phantom links** between routers that are not wired
together.

**Paris traceroute** avoids this. It holds the 5-tuple constant across every probe: source
Internet Protocol (IP) address, destination IP address, protocol, source port and destination port.
It varies only fields the hash doesn't read, such as the UDP checksum or the ICMP sequence number.
If you don't have `paris-traceroute`, pin the source port of your test client instead (`curl
--local-port <port>`). That keeps every attempt in the same flow, and turns an intermittent ECMP
fault into a test that gives the same answer every time.

### Stateful devices and asymmetric routing

Each kind of device makes a trade. Early packet filters ignored connection state, so a remote host
could send packets that claimed to belong to an established connection but did not. Recording the
state of each connection fixed that
([Ingham and Forrest, §3.1.1](http://iar.cs.unm.edu/~forrest/publications/firewalls-05.pdf)). The
cost, by the lesson's own reasoning, is memory for every connection and a view of the whole
conversation; a stateless device needs neither, so it doesn't matter which path packets take.

A stateless router forwards each packet on its destination IP address alone. So an asymmetric path
(forward over one transit router, return over another) works fine for plain routing and for ICMP
pings. A **stateful firewall** is different. It follows every TCP connection through its three-way
handshake, in a connection-tracking (`conntrack`) table:

```mermaid
sequenceDiagram
  participant A as Host A
  participant F as Stateful firewall
  participant B as Bypass router
  participant S as Server B
  A->>F: TCP SYN (creates SYN_SENT state)
  F->>S: TCP SYN forwarded
  S->>B: TCP SYN-ACK (asymmetric return)
  B->>A: TCP SYN-ACK reaches Host A
  A->>F: TCP ACK + HTTP GET
  F--xS: Dropped (firewall never saw SYN-ACK)
```

When the stateful firewall sees the Synchronize (SYN) packet, it opens a half-open entry
(`SYN_SENT`). If the Synchronize-Acknowledgment (SYN-ACK) comes back over a different router, the
firewall never sees the handshake complete. The client then sends the final Acknowledgment (ACK)
and the HTTP request through the firewall. Strict connection tracking won't accept mid-stream TCP
packets without a completed handshake, so it drops them. ICMP pings can keep working, because
each Echo Request passes on its own and needs no completed handshake.

### Layer 3 versus Layer 4 ECMP hashing

Not every ECMP hash reads the same header fields. On Linux, the sysctl
`net.ipv4.fib_multipath_hash_policy` picks them:

| Policy | Fields hashed | Effect on many TCP flows between the same two hosts |
|---|---|---|
| `1`: **Layer 4 (5-tuple)** | Source IP, destination IP, IP protocol, source port, destination port | Flows with different ports spread across **all** equal-cost next hops |
| `3`: **custom** | The fields listed in `net.ipv4.fib_multipath_hash_fields` | Depends on the fields chosen |
| `0`: **Layer 3 (2-tuple)** | Source IP, destination IP | Every flow between the same two hosts hashes to the **same** next hop |
| `2`: **Layer 3, or inner Layer 3** | The inner packet's source and destination IP when it is encapsulated, otherwise the outer ones | Same as Layer 3 for plain traffic |

Why offer a choice? No set of fields is best everywhere. Addresses alone keep packets in order and
keep the fragments of one packet together, and with many different hosts they often balance well.
Adding ports gives the best chance of an even split, but ports can be missing from fragments or
hidden by encryption. Inner headers help with tunnels, at the cost of reading deeper into each packet
([RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1)).

Two equal-cost routes in the table are not a promise that traffic uses both. Several things can
put every flow on one link:

- a policy rule (`ip rule`) sends some sources to another routing table that has a single route;
- the hash reads only fields that all the flows share;
- only one of the next hops is actually installed in the kernel FIB;
- the flows are really one flow on the wire: they all ride one tunnel, so the hash sees only the
  tunnel's outer header.

### Reading the diagnostic commands

Know what each tool shows before you start on the tickets.

- **`show ip route <prefix>` (FRR):** lists every active next hop for `<prefix>`. An
  ECMP entry shows several `*` lines under one prefix: each of those next hops is installed in the
  kernel FIB.
- **`show ip ospf neighbor` (FRR):** confirms OSPF adjacencies (`Full/-`) on all parallel transit
  links.
- **`conntrack -L` (Linux shell):** lists live connection-tracking entries, with their protocol,
  addresses, ports and TCP state (`SYN_SENT`, `SYN_RECV`, `ESTABLISHED`, `TIME_WAIT`).
- **`nft list ruleset` (Linux shell):** shows the active `nftables` tables, chains, rules and
  per-rule packet counters. Compare the counters before and after a single test request.
- **`tcpdump -lni <iface> <filter>` (Linux shell):** captures live packets on each parallel link. It
  proves which transit router saw the forward packets (`SYN`, `ACK`) and which saw the return
  packets (`SYN-ACK`).
- **`sysctl <name>` (Linux shell):** prints a kernel setting, such as the ECMP hash policy above.

<details class="deeper"><summary>Going deeper: asking the kernel which leg a flow takes</summary>

FRR's view of a multipath route is only half the story, because the kernel does the hashing. In the Linux
shell, `ip route show <prefix>` prints a multipath route as one entry with several `nexthop via
<address> dev <interface> weight 1` lines. The weights let a router send unequal shares, though
OSPF only ever installs equal ones.

`ip route get` can run the hash for you. Give it the whole flow:
`ip route get <dst> from <src> iif <interface> ipproto tcp sport <port> dport <port>`. The answer
names the next hop that a packet with exactly that 5-tuple would use. Repeat it with different
flows and you see how the router spreads them, without sending a packet.

A `conntrack -L` line reads in two halves. The first set of `src= dst= sport= dport=` is the
original direction, as the first packet saw it. The second set is the reply the device expects.
Flags at the end tell you what it has seen. `[UNREPLIED]` means no packet has come back in the
reply direction yet. `[ASSURED]` means traffic has flowed both ways, and the entry won't be evicted
early when the table fills.

</details>

```on:r1
show ip route 192.168.3.0/24
```

```vendors
ios-xe:
  cmd: show ip route 192.168.3.0 255.255.255.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
```

```on:r1
show ip ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html#ai9j784lwf
```

```on:r1
show ip route
```

```vendors
ios-xe:
  cmd: show ip route
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
```

## Part 1 — Ticket 1: Some of client's requests to api time out

### Why ECMP turns a hard drop into an intermittent fault

`r1` hashes flows across `fw1` and `fw2`. So a data-plane fault on only one transit router breaks
every new connection that hashes onto that router, and leaves the rest completely healthy.

With two legs you might expect half the flows to fail. But a dozen ephemeral ports rarely split
evenly. In test runs of this lab, between 0 and 7 of the 12 flows failed, about one in four
overall. Now and then a whole run of 12 succeeds, so run the loop more than once before you call it
fixed. Each browser refresh or `curl` call picks a new ephemeral source port. The symptom looks
random until you hold the 5-tuple constant and inspect each parallel leg separately.

```show
title: Per-flow ECMP hashing across fw1 and fw2
text: "Simulated. Two flows from client to api on different source ports hash onto different transit routers."
simulate:
  - {path: [client, r1, fw1, r2, api], label: "flow A (sport 41001)", color: "#2b8a3e"}
  - {path: [client, r1, fw2, r2, api], label: "flow B (sport 41002)", color: "#e8590c", at: 1.4}
```

Reproduce Ticket 1 with **Ticket 1: 12 flows client → api (different ports)** and **Ticket 1:
classic UDP traceroute client → api** in **Tests**. Or run the same commands on `client`:

```bash on:client
traceroute -n -q3 -w1 192.168.3.10
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  code=$(curl -s -o /dev/null -w "%{http_code}" -m 2 http://192.168.3.10/)
  echo "flow $i -> HTTP $code"
done
```

**Predict:** Suppose you find one source port that times out (`curl --local-port <port>`), and you
retest it after `TIME_WAIT` clears. Will it fail every time, or succeed half the time? Why does
holding the 5-tuple constant make an intermittent ECMP fault give the same answer every time?

Capture TCP port 80 on both parallel transit paths while you run requests from `client`. Find which
leg loses traffic. Then inspect both control-plane and data-plane state on that transit router.

**Task 1.** Find why flows hashing onto one ECMP leg fail to reach `api` on TCP port 80. Fix it so
all 12 test flows return HTTP `200`, keeping both ECMP paths active on `r1`.

Verify by re-running the 12-flow loop on `client` and confirming `12/12` return `200`, while `show
ip route 192.168.3.0/24` on `r1` still shows both next hops.

### What happened

Classic UDP `traceroute` changed the destination port on every probe. Its probes bounced between
`fw1` and `fw2`, which hid which leg was broken. Holding the 5-tuple constant turned a random-looking
failure into one that failed the same way every time. Paired captures across both legs then named
the leg. In your close-out, record the source port you pinned, the capture that showed where its
packets stopped, and the state you found on that router.

## Part 2 — Ticket 2: corp can ping web, but HTTP hangs

### Why stateful inspection requires symmetric paths

`corp` (`192.168.4.10`) reaches `web` (`192.168.2.10`) through `fw1`'s stateful firewall. For that
to work, `fw1` must see **both** halves of every TCP conversation:

- the forward `SYN` and `ACK`/`GET` from `corp`;
- the return `SYN-ACK` and `200 OK` from `web`.

If either direction bypasses `fw1`, its connection tracker never moves the flow to `ESTABLISHED`.

```show
title: Symmetric forwarding through stateful firewall fw1
text: "Simulated. Both forward and return packets traverse fw1 so conntrack tracks the full TCP handshake."
simulate:
  - {path: [corp, r1, fw1, r2, web], label: "TCP SYN", color: "#1c7ed6"}
  - {path: [web, r2, fw1, r1, corp], label: "TCP SYN-ACK", color: "#2b8a3e", at: 1.4}
  - {path: [corp, r1, fw1, r2, web], label: "ACK + HTTP GET", color: "#e8590c", at: 2.8}
  - {path: [web, r2, fw1, r1, corp], label: "HTTP 200 OK", color: "#c2255c", at: 4.2}
```

Reproduce Ticket 2 with **Ticket 2: corp → web (ping + HTTP)** in **Tests**. Or run this on
`corp`:

```bash on:corp
ping -c2 -W1 192.168.2.10
curl -v -m 3 http://192.168.2.10/
```

**Predict:** Suppose the return half of the handshake never crossed `fw1`. If you then read `fw1`'s
stateful firewall counters and `conntrack -L` right after `curl` fails, what TCP state would the
flow be stuck in? And how would captures on `fw1` and `fw2` show whether forward and return packets
take the same path?

Compare the forward routing decision on `r1` with the return routing decision on `r2`. Check it
with captures on `fw1` and `fw2`, and with `conntrack -L` and `nft list table ip stateful` on
`fw1`.

**Task 2.** Restore HTTP access from `corp` (`192.168.4.10`) to `web` (`192.168.2.10`) without
disabling or weakening `fw1`'s stateful firewall.

Verify on `corp` with `curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.2.10/`. Then
confirm on `fw1` (`conntrack -L` and `nft list table ip stateful`) that `ct state
established,related` now matches and its counter goes up.

### What happened

A ping that works and a TCP session that hangs point at something that judges TCP state. The
evidence then came from two places. The routing decisions on `r1` and `r2` said where each half
should go. Captures on `fw1` and `fw2` showed where `SYN` and `SYN-ACK` actually went. The
`conntrack` entry on `fw1` showed what the firewall had seen of the handshake. In your close-out,
record those three pieces of evidence and the one change that made them agree, with `fw1`'s
policy untouched.

## Part 3 — Ticket 3: Return ECMP from api to client uses only one link

### Why two routes in the table do not guarantee two-link load sharing

On `r2`, `show ip route 192.168.1.0/24` shows two equal-cost OSPF paths, one via `fw1` and one via
`fw2`. Yet when `api` (`192.168.3.10`) opens several TCP flows to `client` (`192.168.1.10`) from
different source ports, only one transit router sees the packets.

```show
title: Layer 4 ECMP spreading across both return paths
text: "Simulated. With 5-tuple hashing, flows from api to client on different ports use both fw1 and fw2."
simulate:
  - {path: [api, r2, fw1, r1, client], label: "flow 1 (sport 42001)", color: "#2b8a3e"}
  - {path: [api, r2, fw2, r1, client], label: "flow 2 (sport 42002)", color: "#e8590c", at: 1.4}
```

Reproduce Ticket 3 with **Ticket 3: 8 flows api → client (port sweep)** in **Tests**, while you
watch `tcpdump` on `fw1` `eth2` and `fw2` `eth2`. Or run this on `api`:

```bash on:api
for i in 1 2 3 4 5 6 7 8; do
  code=$(curl -s -o /dev/null -w "%{http_code}" -m 2 http://192.168.1.10/)
  echo "flow $i -> HTTP $code"
done
```

**Predict:** `r2` shows two equal-cost next hops. Yet all 8 flows from `192.168.3.10` to
`192.168.1.10` pick the same one, even though every flow uses a different TCP source port. Which
items in the Concepts list could cause that? For each one, how could you test it without sending a
packet?

Check that both equal-cost next hops are in `r2`'s routing table and kernel FIB. Then ask the kernel
which leg each flow takes (`ip route get` with the whole 5-tuple, see **Going deeper**), on `r2`
and on `r1`. Compare the two routers.

**Task 3.** Find why return flows from `api` to `client` all ride one transit router, and fix it so
flows on different ports spread across both `fw1` and `fw2`.

Verify by re-running **Ticket 3: 8 flows api → client (port sweep)** while capturing on `fw1`
`eth2` and `fw2` `eth2` to confirm that flows now land on both links.

### What happened

Two equal-cost next hops in `show ip route` are needed for ECMP, but they don't guarantee that
flows between one pair of hosts spread out. `ip route get` with the full 5-tuple asks the kernel
the real question: which leg does this exact flow take? `r1` already spreads the forward flows, so
it is a working comparison for `r2` on the same kind of traffic. In your close-out, name the
evidence that explained `r2`'s answers, and the change that made them spread.

## Implementation notes

- **Linux IPv4 ECMP hashing defaults:** Linux kernels default IPv4 multipath hashing to Layer 3
  (source and destination IP only). That keeps fragments of one IP packet together, since only the
  first fragment carries Layer 4 ports. Many data center switches and routers default to Layer 4
  (5-tuple) hashing (vendor practice, not set by a standard). They often add a per-device random hash seed to prevent **ECMP polarization**
  across consecutive switch tiers.
- **Enterprise stateful firewalls versus Linux defaults:** Many dedicated enterprise firewalls enforce
  strict TCP handshake tracking by default (vendor-specific). They drop mid-stream packets when they never saw the
  `SYN-ACK`. On Linux, connection tracking can be set for either strict or loose TCP behavior.
  Strict mode reproduces real enterprise firewall behavior under asymmetric routing.
- **FRR OSPF ECMP:** FRR installs all equal-cost OSPF next hops into the Linux kernel as a single
  multipath route (`nexthop via ... nexthop via ...`). The kernel FIB then does the per-flow hash.

## Summary

- With several equal-cost next hops, a router sends every packet of one flow the same way and spreads
  different flows. A fault may then touch some flows and not others.
- Classic traceroute changes the flow with every probe, so the path it prints may mix hops from
  several real ones.
- Hold the 5-tuple constant, by pinning the source port, and an intermittent symptom gives the same
  answer every time.
- Test each parallel path on its own, with captures on both links during the same request.
- The two directions of a conversation are routed separately. Check each router's decision, then
  check with captures where the packets really went.
- The routing table says which next hops exist. Asking the kernel about one exact flow says which of
  them that flow takes.
- You closed three tickets with both next hops still active and the firewall still in place, and
  repeated each ticket's own test to prove it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Equal-Cost Multi-Path (ECMP) | several routes with the same total cost, all installed for one destination | Per-flow ECMP hashing and why classic traceroute lies |
| Per-flow hashing | choosing the next hop from selected header fields, so one flow stays on one link | Per-flow ECMP hashing and why classic traceroute lies |
| 5-tuple | source and destination IP address, protocol, source port and destination port | Per-flow ECMP hashing and why classic traceroute lies |
| Phantom link | a link that traceroute draws between routers that are not wired together | Per-flow ECMP hashing and why classic traceroute lies |
| Paris traceroute | a traceroute that keeps the 5-tuple constant across its probes | Per-flow ECMP hashing and why classic traceroute lies |
| Asymmetric path | forward over one transit router, return over another | Stateful devices and asymmetric routing |
| Connection tracking (conntrack) | the table in which a stateful device records each connection | Stateful devices and asymmetric routing |
| Multipath route | one kernel route entry with several next hops | Reading the diagnostic commands |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tshoot-asymmetry-ecmp
```

All three **Baseline** checks must stay green alongside Tasks 1–3.

## Further consideration

1. Why do data center fabrics assign a different random ECMP hash seed to each switch tier (leaf
   versus spine), and what happens if every switch runs the identical hash function on the identical
   5-tuple?
2. If you run two stateful firewalls in active-active ECMP without path symmetry, what mechanism do
   enterprise firewalls use to survive asymmetric flows, and what latency or failure trade-offs does
   it introduce?
3. Explain why Layer 4 ECMP hashing can split the first fragment of a fragmented UDP packet onto
   one path and subsequent fragments onto another.
4. In a large network with 8-way ECMP, why can `mtr` or classic `traceroute` report packet loss at
   an intermediate hop even when end-to-end loss is 0%?

## Reference

- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html): Multipath Issues in Unicast and Multicast Next-Hop Selection
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html): Analysis of an Equal-Cost Multi-Path Algorithm
- [RFC 6438 §1.1](https://www.rfc-editor.org/rfc/rfc6438.html#section-1.1): which header fields to hash, and what each choice costs
- Kenneth Ingham and Stephanie Forrest, ["Network Firewalls"](http://iar.cs.unm.edu/~forrest/publications/firewalls-05.pdf), University of New Mexico, §3.1.1: why packet filters began to record connection state
- [Linux nf_conntrack sysctl](https://www.kernel.org/doc/Documentation/networking/nf_conntrack-sysctl.txt): the loose-tracking switch, loose versus strict TCP tracking
- [Linux nf_conntrack_common.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/netfilter/nf_conntrack_common.h): the assured flag, never early-expired
- [RFC 2328 §16](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): OSPF Version 2 routing table calculation and equal-cost paths
- [Paris Traceroute](https://paris-traceroute.net/): avoiding ECMP anomalies by keeping flow-identifying header fields constant
- [Linux kernel IP sysctl documentation](https://www.kernel.org/doc/html/latest/networking/ip-sysctl.html): IPv4 multipath hash policies `0`–`3` and `fib_multipath_hash_fields` (Concepts table)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): multipath routes and `ip route get` with flow fields
- [nft(8)](https://manpages.debian.org/testing/nftables/nft.8.en.html) and [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): stateful filtering and connection tracking
