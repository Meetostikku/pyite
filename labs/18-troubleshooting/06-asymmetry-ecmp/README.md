# Asymmetric paths and ECMP

## Before you start

Read `tshoot-reading-ecmp-and-asymmetry` and finish `tshoot-method` first. This lab applies
layer-and-path isolation to a network where traffic can take more than one equal-cost path and
where the forward journey does not always mirror the return journey.

## Scenario

A campus edge router (`r1`) connects to a data center edge router (`r2`) across two parallel
Open Shortest Path First (OSPF) transit routers (`fw1` and `fw2`). Two user subnets sit behind `r1`
(`client` and `corp`) and two services sit behind `r2` (`api` and `web`). By design, `fw1` runs a
stateful firewall protecting `web` (`192.168.2.10`), while `api` (`192.168.3.10`) and `client`
(`192.168.1.10`) share both parallel paths via Equal-Cost Multi-Path (ECMP) routing. Three tickets
are open:

1. **Ticket 1 (intermittent `api` failures):** Users on `client` report that most of their
   Hypertext Transfer Protocol (HTTP) requests to `api` (`192.168.3.10`) succeed immediately while
   the rest (one in four, give or take) hang and time out. Standard `traceroute` shows both `fw1` and `fw2`.
2. **Ticket 2 (`corp` cannot open `web`):** Finance users on `corp` (`192.168.4.10`) can ping
   `web` (`192.168.2.10`), yet HTTP requests to `http://192.168.2.10/` hang until timeout. You must
   keep `fw1`'s stateful firewall active.
3. **Ticket 3 (uneven return ECMP load):** Operations reports that when `api` (`192.168.3.10`)
   opens many separate Transmission Control Protocol (TCP) flows back to `client` (`192.168.1.10`)
   on different ports, 100% of the return traffic rides a single transit router instead of spreading
   across both ECMP legs.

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

When a router learns multiple equal-cost routes to the same destination (for example, two OSPF
paths with equal total metric), it installs all of them in its Forwarding Information Base (FIB).
Rather than splitting packets round-robin—which would reorder TCP segments and trigger spurious
fast retransmits—the router uses **per-flow hashing** (Request for Comments (RFC) 2991, RFC 2992).
Selected header fields are hashed so every packet in one flow takes the same link while distinct
flows spread across all links. For more detail, see `tshoot-reading-ecmp-and-asymmetry`.

Classic User Datagram Protocol (UDP) `traceroute` increments the destination port (`33434`,
`33435`, `33436`, …) on every probe to match returning Internet Control Message Protocol (ICMP)
Time Exceeded messages to the probe that caused them. When a router hashes on Layer 4 ports,
changing the UDP destination port changes the hash output on every probe: probe 1 (Time to Live
(TTL) 2, port `33434`) may hash onto one transit router while probe 2 (TTL 2, port `33435`) hashes
onto the other. Across multiple stages, classic `traceroute` can even invent **phantom links**
between routers that are not wired together.

**Paris traceroute** avoids this by holding the 5-tuple (source Internet Protocol (IP) address,
destination IP address, protocol, source port, destination port) constant across every probe,
varying only unhashed fields such as the UDP checksum or ICMP sequence number. When you do not have
`paris-traceroute` installed, pinning the source port of your test client (`curl --local-port
<port>`) achieves the same constant-flow isolation and turns an intermittent ECMP fault into a
100% reproducible test.

### Stateful devices and asymmetric routing

Stateless routers forward each packet based solely on its destination IP address, so an asymmetric
path (forward over one transit router, return over another) works fine for stateless routing and
ICMP pings. A **stateful firewall**, however, tracks every TCP connection through its three-way
handshake in a connection-tracking (`conntrack`) table:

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
(`SYN_SENT`). If the Synchronize-Acknowledgement (SYN-ACK) returns over a different router, the
firewall never sees the handshake complete. When the client sends the final Acknowledgement (ACK)
and HTTP request back through the firewall, strict connection tracking refuses to accept mid-stream
TCP packets without a completed handshake and drops them—while stateless ICMP pings continue to
succeed.

### Layer 3 versus Layer 4 ECMP hashing

Not every ECMP hash reads the same header fields:

| Hash policy | Fields hashed | Effect on multiple TCP flows between the same two hosts |
|---|---|---|
| **Layer 3 (2-tuple)** | Source IP, destination IP | Every flow between Host A and Server B hashes to the **same** single next hop |
| **Layer 4 (5-tuple)** | Source IP, destination IP, IP protocol, source port, destination port | Flows with different source or destination ports spread across **all** equal-cost next hops |

Under Layer 3 hashing, `show ip route` displays two equal-cost next hops, yet multiple TCP
connections between the same pair of hosts share the exact same source and destination IP and
therefore collapse onto a single link while the parallel link stays idle.

### Reading the diagnostic commands

Know what each tool reveals before investigating the tickets:

- **`show ip route <prefix>` (FRRouting (FRR)):** lists every active next hop for
  `<prefix>`. An ECMP entry shows multiple `*` lines under one prefix, indicating that all listed
  next hops are installed in the kernel FIB.
- **`show ip ospf neighbor` (FRR):** confirms OSPF adjacencies (`Full/-`) on all parallel transit
  links.
- **`conntrack -L` (Linux shell):** displays live connection-tracking entries, their protocol,
  addresses, ports, and TCP state (`SYN_SENT`, `SYN_RECV`, `ESTABLISHED`, `TIME_WAIT`).
- **`nft list ruleset` (Linux shell):** shows active `nftables` tables, chains, rules, and
  per-rule packet counters; compare counters before and after a single test request.
- **`tcpdump -lni <iface> <filter>` (Linux shell):** captures live packets on each parallel link to
  prove which transit router saw forward packets (`SYN`, `ACK`) and which saw return packets
  (`SYN-ACK`).

<details class="deeper"><summary>Going deeper: asking the kernel which leg a flow takes</summary>

FRR's view of a multipath route is only half the story; the kernel does the hashing. In the Linux
shell, `ip route show <prefix>` prints a multipath route as one entry with several `nexthop via
<address> dev <interface> weight 1` lines. The weights let a router send unequal shares, though
OSPF only ever installs equal ones.

`ip route get` can run the hash for you. Give it the whole flow:
`ip route get <dst> from <src> iif <interface> ipproto tcp sport <port> dport <port>`. The answer
names the next hop that a packet with exactly that 5-tuple would use. Repeat it with different
flows and you see how the router spreads them, without sending a packet.

A `conntrack -L` line reads in two halves. The first set of `src= dst= sport= dport=` is the
original direction, as the first packet saw it; the second set is the reply the device expects.
Flags at the end tell you what it has seen: `[UNREPLIED]` means no packet has come back in the
reply direction yet, and `[ASSURED]` means traffic has flowed both ways and the entry won't be
evicted early when the table fills.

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

When `r1` hashes flows across `fw1` and `fw2`, any data-plane fault affecting only one transit
router breaks every new connection that hashes onto that router while leaving the rest completely
healthy. With two legs you might expect half, but a dozen ephemeral ports rarely split evenly: in
test runs of this lab between 0 and 7 of the 12 flows failed, about one in four overall. Now and
then a whole run of 12 succeeds, so run the loop more than once before you call it fixed.
Because each browser refresh or `curl` invocation picks a new ephemeral source port, the symptom
looks random until you hold the 5-tuple constant and inspect each parallel leg separately.

```show
title: Per-flow ECMP hashing across fw1 and fw2
text: "Simulated. Two flows from client to api on different source ports hash onto different transit routers."
simulate:
  - {path: [client, r1, fw1, r2, api], label: "flow A (sport 41001)", color: "#2b8a3e"}
  - {path: [client, r1, fw2, r2, api], label: "flow B (sport 41002)", color: "#e8590c", at: 1.4}
```

Reproduce Ticket 1 with **Ticket 1: 12 flows client → api (different ports)** and **Ticket 1:
classic UDP traceroute client → api** in **Tests**, or run them directly on `client`:

```bash on:client
traceroute -n -q3 -w1 192.168.3.10
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  code=$(curl -s -o /dev/null -w "%{http_code}" -m 2 http://192.168.3.10/)
  echo "flow $i -> HTTP $code"
done
```

**Predict:** If you find one source port that times out (`curl --local-port <port>`) and retest it
after `TIME_WAIT` clears, will it fail every time or succeed half the time? Why does holding the
5-tuple constant make an intermittent ECMP fault 100% reproducible?

Capture TCP port 80 on both parallel transit paths while running requests from `client`, isolate
which leg drops traffic, and inspect both control-plane and data-plane state on the failing transit
router.

**Task 1.** Find why flows hashing onto one ECMP leg fail to reach `api` on TCP port 80 and fix it
so all 12 test flows return HTTP `200`, keeping both ECMP paths active on `r1`.

Verify by re-running the 12-flow loop on `client` and confirming `12/12` return `200`, while `show
ip route 192.168.3.0/24` on `r1` still shows both next hops.

### What happened

Classic UDP `traceroute` varied the destination port on every probe, bouncing between `fw1` and
`fw2` and hiding which leg was broken. Holding the 5-tuple constant and pairing captures across
both legs turned an apparently random failure into a deterministic reproducer that isolated the exact
transit router dropping TCP port 80.

## Part 2 — Ticket 2: corp can ping web, but HTTP hangs

### Why stateful inspection requires symmetric paths

For `corp` (`192.168.4.10`) to reach `web` (`192.168.2.10`) through `fw1`'s stateful firewall,
`fw1` must observe **both** halves of every TCP conversation: the forward `SYN` and `ACK`/`GET`
from `corp`, and the return `SYN-ACK` and `200 OK` from `web`. If either direction bypasses `fw1`,
its connection tracker never transitions the flow to `ESTABLISHED`.

```show
title: Symmetric forwarding through stateful firewall fw1
text: "Simulated. Both forward and return packets traverse fw1 so conntrack tracks the full TCP handshake."
simulate:
  - {path: [corp, r1, fw1, r2, web], label: "TCP SYN", color: "#1c7ed6"}
  - {path: [web, r2, fw1, r1, corp], label: "TCP SYN-ACK", color: "#2b8a3e", at: 1.4}
  - {path: [corp, r1, fw1, r2, web], label: "ACK + HTTP GET", color: "#e8590c", at: 2.8}
  - {path: [web, r2, fw1, r1, corp], label: "HTTP 200 OK", color: "#c2255c", at: 4.2}
```

Reproduce Ticket 2 with **Ticket 2: corp → web (ping + HTTP)** in **Tests**, or run directly on
`corp`:

```bash on:corp
ping -c2 -W1 192.168.2.10
curl -v -m 3 http://192.168.2.10/
```

**Predict:** If you inspect `fw1`'s stateful firewall counters and `conntrack -L` right after
`curl` fails, what TCP state will the flow be stuck in if the return half of the handshake never
crossed `fw1`? How will captures on `fw1` and `fw2` prove whether forward and return packets take
the same path?

Compare the forward routing decision on `r1` against the return routing decision on `r2`, and
verify with captures on `fw1` and `fw2` plus `conntrack -L` and `nft list table ip stateful` on
`fw1`.

**Task 2.** Restore HTTP access from `corp` (`192.168.4.10`) to `web` (`192.168.2.10`) without
disabling or weakening `fw1`'s stateful firewall.

Verify on `corp` with `curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.2.10/`, and
confirm on `fw1` (`conntrack -L` and `nft list table ip stateful`) that `ct state
established,related` now matches and increments.

### What happened

Comparing the forward routing decision on `r1` against the return routing decision on `r2`—and
verifying which transit router carried `SYN` versus `SYN-ACK`—proved whether both halves of the TCP
handshake traversed the stateful firewall. Restoring symmetric forwarding through `fw1` resolved
the hang without weakening the security policy.

## Part 3 — Ticket 3: Return ECMP from api to client uses only one link

### Why two routes in the table do not guarantee two-link load sharing

On `r2`, `show ip route 192.168.1.0/24` shows two equal-cost OSPF paths—one via `fw1` and one via
`fw2`. Yet when `api` (`192.168.3.10`) opens multiple TCP flows to `client` (`192.168.1.10`) across
different source ports, only one transit router sees the packets.

```show
title: Layer 4 ECMP spreading across both return paths
text: "Simulated. With 5-tuple hashing, flows from api to client on different ports use both fw1 and fw2."
simulate:
  - {path: [api, r2, fw1, r1, client], label: "flow 1 (sport 42001)", color: "#2b8a3e"}
  - {path: [api, r2, fw2, r1, client], label: "flow 2 (sport 42002)", color: "#e8590c", at: 1.4}
```

Reproduce Ticket 3 with **Ticket 3: 8 flows api → client (port sweep)** in **Tests** while watching
`tcpdump` on `fw1` `eth2` and `fw2` `eth2`, or run directly on `api`:

```bash on:api
for i in 1 2 3 4 5 6 7 8; do
  code=$(curl -s -o /dev/null -w "%{http_code}" -m 2 http://192.168.1.10/)
  echo "flow $i -> HTTP $code"
done
```

**Predict:** `r2` has two equal-cost next hops, yet all 8 flows from `192.168.3.10` to
`192.168.1.10` pick the same one even though every flow uses a different TCP source port. Which
header fields could a hash be reading for that to happen, and how could you test it without
sending a packet?

Verify that both equal-cost next hops are present in `r2`'s routing table and kernel FIB, then ask
the kernel which leg each flow takes (`ip route get` with the whole 5-tuple, see **Going deeper**)
on `r2` and on `r1`, and compare the two routers.

**Task 3.** Find why return flows from `api` to `client` all ride one transit router, and fix it so
flows on different ports spread across both `fw1` and `fw2`.

Verify by re-running **Ticket 3: 8 flows api → client (port sweep)** while capturing on `fw1`
`eth2` and `fw2` `eth2` to confirm that flows now land on both links.

### What happened

Having two equal-cost next hops in `show ip route` is necessary for ECMP, but not sufficient for
per-flow load sharing between a single pair of hosts. Comparing how `r1` and `r2` hashed multipath
flows explained why all return connections collapsed onto one leg, and switching to 5-tuple hashing
distributed distinct flows across both transit routers.

## Implementation notes

- **Linux IPv4 ECMP hashing defaults:** Linux kernels default IPv4 multipath hashing to Layer 3
  (source and destination IP only) to avoid reordering fragmented IP packets (since only the first
  fragment carries Layer 4 ports). Modern data center switches and routers default to Layer 4
  (5-tuple) hashing—and often add a per-device random hash seed to prevent **ECMP polarization**
  across consecutive switch tiers.
- **Enterprise stateful firewalls versus Linux defaults:** Dedicated enterprise firewalls enforce
  strict TCP handshake tracking by default—dropping mid-stream packets when they never saw the
  `SYN-ACK`. On Linux, connection tracking can be configured for either strict or loose TCP
  behaviour; strict mode reproduces real enterprise firewall behaviour under asymmetric routing.
- **FRR OSPF ECMP:** FRR installs all equal-cost OSPF next hops into the Linux kernel as a single
  multipath route (`nexthop via ... nexthop via ...`), delegating per-flow hash selection to the
  kernel Forwarding Information Base (FIB).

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

- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991): Multipath Issues in Unicast and Multicast Next-Hop Selection
- [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992): Analysis of an Equal-Cost Multi-Path Algorithm
- [RFC 2328 §16](https://www.rfc-editor.org/rfc/rfc2328#section-16): OSPF Version 2 routing table calculation and equal-cost paths
- [Paris Traceroute](https://paris-traceroute.net/): avoiding ECMP anomalies by keeping flow-identifying header fields constant
- [Linux kernel IP sysctl documentation](https://www.kernel.org/doc/html/latest/networking/ip-sysctl.html): IPv4 multipath hash policy behaviour
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): multipath routes and `ip route get` with flow fields
- [nft(8)](https://manpages.debian.org/testing/nftables/nft.8.en.html) and [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): stateful filtering and connection tracking
