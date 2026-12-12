# A method for troubleshooting networks

## Before you start

Read `tshoot-primer` and `tshoot-reading-evidence-and-captures` first, and finish
`ospf-troubleshooting` and `bgp-troubleshooting`. This lab puts the troubleshooting loop to work on
a network running Open Shortest Path First (OSPF) and External Border Gateway Protocol (eBGP), with
three independent tickets and no hints about which protocol, device, or layer holds each fault.

## Scenario

You are on call for an enterprise network (Autonomous System (AS) `65001`) that connects two
offices (`Office A` and `Office B`) across a three-router OSPF backbone (`r1`–`r2`–`r3`) to an
internal web application (`app`) and, over an eBGP peering at `r3`–`r4`, to a partner web service
(`partner` in `AS 65002`). Three tickets arrived after a weekend maintenance window:

1. **Ticket 1, from Office A (`client`):** "I can ping the internal app at `192.168.2.10`, but
   opening `http://192.168.2.10/` hangs until it times out. Colleagues in Office B (`branch`) open
   the same page with no trouble."
2. **Ticket 2, from Office A (`client`):** "We cannot reach the partner service at `192.168.4.10`
   at all—not even ping. Office B (`branch`) reaches it fine."
3. **Ticket 3, from the app team (`app`):** "Our internal server at `192.168.2.10` cannot reach the
   partner service at `192.168.4.10`. Office B reaches the partner fine, and Office B reaches our
   app fine."

The three tickets are independent: work them in any order, and keep Office B's working access to
both `app` and `partner` intact.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `client` | Office A host | — | eth1 `192.168.1.10/24` (gw `192.168.1.1`) |
| `branch` | Office B host | — | eth1 `192.168.3.10/24` (gw `192.168.3.1`) |
| `r1` | AS 65001 office edge (FRR) | `10.255.0.1/32` | eth1 `192.168.1.1/24` → client; eth3 `192.168.3.1/24` → branch; eth2 `10.0.1.0/31` → r2 |
| `r2` | AS 65001 core (FRR) | `10.255.0.2/32` | eth1 `10.0.1.1/31` → r1; eth2 `10.0.2.0/31` → r3 |
| `r3` | AS 65001 border (FRR) | `10.255.0.3/32` | eth1 `10.0.2.1/31` → r2; eth2 `192.168.2.1/24` → app; eth3 `10.0.3.0/31` → r4 |
| `r4` | AS 65002 partner edge (FRR) | `10.255.0.4/32` | eth1 `10.0.3.1/31` → r3; eth2 `192.168.4.1/24` → partner |
| `app` | Internal web server | — | eth1 `192.168.2.10/24` (gw `192.168.2.1`) |
| `partner` | Partner web server | — | eth1 `192.168.4.10/24` (gw `192.168.4.1`) |

## Concepts for this lab

### Hypothesis-driven troubleshooting

Guessing changes a network faster than you can understand it. A disciplined troubleshooting loop
treats every ticket like a short experiment: state the exact symptom, contrast it with something
similar that still works, narrow the fault by layer and by hop, form a hypothesis that makes a
falsifiable prediction, test it, change one thing, and verify against the original complaint. For
the full background, see `tshoot-primer` and `tshoot-reading-evidence-and-captures`.

```mermaid
flowchart TD
  S["Symptom vs working baseline"] --> L["Divide by layer<br/>(L1/L2/L3/L4/L7)"]
  L --> P["Divide by path<br/>(forward and return)"]
  P --> H["Testable hypothesis"]
  H --> T{"Evidence confirms?"}
  T -->|no| P
  T -->|yes| F["One targeted change"]
  F --> V["Verify original symptom<br/>+ write root cause"]
```

Two habits make the loop fast. First, **always run the working comparison** (`branch` here). Any
link, router, or service shared by both the failing flow and the working flow is unlikely to be
globally broken; the fault lives in what differs between them (source subnet, source host, port, or
direction). Second, **try to disprove your hypothesis** rather than confirm it. A single capture
showing a packet arriving where you thought it could not reach eliminates an entire branch of
guesses in seconds.

### Dividing by layer: ICMP, ARP, IP, and transport on the wire

A single `ping` sends an Internet Control Message Protocol (ICMP, Request for Comments (RFC) 792)
**Echo Request** (Type 8, Code 0) and waits for an **Echo Reply** (Type 0, Code 0). Succeeding by
numeric Internet Protocol (IP) address clears three layers at once in **both** directions along
that path: physical link state, Address Resolution Protocol (ARP, RFC 826) on each Ethernet Local
Area Network (LAN), and IP forwarding hop by hop.

When `ping` works and a Hypertext Transfer Protocol (HTTP) request fails, look upward at Layer 4
and Layer 7. A Transmission Control Protocol (TCP, RFC 9293 §3.5) connection opens with a three-way
handshake: **Synchronize (SYN)**, **Synchronize-Acknowledgement (SYN-ACK)**, and **Acknowledgement
(ACK)**. Watching those three frames in a capture distinguishes three different failures at once:

- **Repeated `SYN` with no reply** (current Linux resends it about 1 s apart a few times, then backs off to 2 s, 4 s, 8 s): silent drop on the
  forward or return path, or a failed Layer 2 lookup.
- **`SYN` answered by `RST, ACK` (Reset):** packets reached a host or rejecting device and came
  back, but nothing is listening on that port or a rule actively rejected the connection.
- **`SYN`, `SYN-ACK`, `ACK` succeed, then data stalls:** the handshake passed, so suspect packet
  size limits, a stateful middlebox, or the application itself.

### Dividing by path: forward versus return, and host routing

When `ping` fails, split the journey into two independent halves: the **forward path** (source to
destination) and the **return path** (destination back to source). A packet can cross every router
to the server, trigger an ICMP Echo Reply, and vanish on the way back because a remote router lacks
a return route. `traceroute` reveals forward hops by sending probes with incrementing Time to Live
(TTL) values (1, 2, 3, …) so each router returns an **ICMP Time Exceeded** (Type 11, Code 0)—but a
router with no return route back to the sender prints `* * *` even while forwarding forward packets
normally.

Do not forget the **source host itself**. Every Linux host consults its own routing table using
**longest-prefix match**: a more specific prefix (such as a `/24`) always wins over the default
route (`0.0.0.0/0`). Once the host selects a next-hop IP, it looks up that next hop's Media Access
Control (MAC) address in its ARP neighbor cache (`REACHABLE` means known; `INCOMPLETE` or `FAILED`
means ARP got no answer, so the packet never left the host).

### Control plane versus data plane

Every FRRouting (FRR) node splits its work between two planes:

- **Control plane:** OSPF (RFC 2328) and Border Gateway Protocol (BGP, RFC 4271) exchange control
  messages, build their protocol tables, and feed winning routes into the **Routing Information
  Base (RIB)**. On an eBGP session, FRR 10.4 enforces RFC 8212 (`bgp ebgp-requires-policy`): routes
  are only imported or advertised when an explicit policy permits them.
- **Data plane:** the Linux kernel uses the **Forwarding Information Base (FIB)**, the ARP neighbor
  cache, interface Maximum Transmission Unit (MTU) checks, and kernel packet filters (`nftables`) to
  forward or drop each packet.

```mermaid
flowchart TD
  CP["Control plane:<br/>OSPF + BGP -> RIB"] --> FIB["Kernel FIB"]
  IN["Ingress capture"] --> FIB
  FIB --> ARP["ARP cache +<br/>nftables filters"]
  ARP --> OUT["Egress capture"]
```

A healthy control plane does not guarantee a healthy data plane. The decisive test at any transit
node is a **paired capture**—one on ingress and one on egress while reproducing the fault. If a
packet enters and never leaves, the drop is inside that device; if it leaves, move downstream.
Similarly, for packet counters, always take two readings—before and after a test—to confirm which
counter actually moved.

### Reading the diagnostic commands

Know what each column and flag of your core diagnostic tools means before you start:

- **`show ip route` (FRR):** lists each prefix, its protocol code (`C` connected, `O` OSPF, `B`
  BGP, `S` static), `[administrative distance/metric]`, next-hop IP, and egress interface. `>` marks
  the best route selected in the RIB; `*` marks the route installed in the Linux kernel FIB.
- **`show ip ospf neighbor` (FRR):** shows Neighbor ID, Priority, State (`Full/-` on point-to-point
  links means databases are synchronized), Dead Time, Address, and Interface.
- **`show bgp ipv4 unicast summary` (FRR):** shows each peer's IP, AS number, message counters,
  uptime, and `State/PfxRcd`—a numeric count (`1`, `2`, …) means the session is `Established`,
  whereas `Active` or `Idle` means it is down. `show bgp ipv4 unicast neighbors <ip>
  advertised-routes` and `received-routes` show what crossed a peering boundary.
- **`ip route` and `ip neigh` (Linux shell):** display the kernel FIB and ARP neighbor cache
  (`REACHABLE`, `STALE`, `INCOMPLETE`, `FAILED`).
- **`tcpdump -lni <iface> <filter>` (Linux shell):** prints timestamp, source and destination IP
  and port, TCP flags (`[S]` SYN, `[.]` ACK, `[S.]` SYN-ACK, `[R.]` RST-ACK, `[P.]`
  Push-Acknowledgement), ICMP types, or ARP `Request who-has` / `Reply is-at` frames.
- **`nft list ruleset` (Linux shell):** displays active `nftables` tables, chains, rules, and their
  packet/byte counters.

<details class="deeper"><summary>Going deeper: route selection, administrative distance and OSPF neighbor states</summary>

When two protocols offer a route to the same prefix, the router doesn't compare their metrics,
which mean different things. It compares **administrative distance**, a fixed trust ranking (lower
wins), and only then the metric within the winning protocol. FRR's defaults:

| Source | Distance |
|---|---|
| connected | 0 |
| static | 1 |
| eBGP | 20 |
| OSPF | 110 |
| Intermediate System to Intermediate System (IS-IS) | 115 |
| Routing Information Protocol (RIP) | 120 |
| iBGP | 200 |

Before that comparison, **longest-prefix match** decides which prefix applies at all: a `/24` from
any source beats a `/16` or a default route from any other. Distance only breaks ties between routes
for the *same* prefix length. In `show ip route`, the bracket `[110/20]` is distance 110, metric 20.

An OSPF adjacency passes through a fixed sequence of states (RFC 2328 §10.1): `Down`, `Init`
(I've heard your Hello), `2-Way` (you've heard mine too), `ExStart` and `Exchange` (agreeing who
leads, then swapping database summaries), `Loading` (requesting the link-state advertisements I'm
missing) and `Full`. A neighbour that stays in `Init` points at one-way communication; one that
sticks in `ExStart` or `Exchange` usually points at an MTU disagreement; on a broadcast network,
`2-Way` between two non-designated routers is normal, not a fault.

</details>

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

```on:r4
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

<details class="deeper"><summary>Going deeper: writing a root-cause report</summary>

Fixing the symptom ends the outage; writing up the root cause prevents the next one. Every ticket
close-out should record six facts: **symptom and impact**, **timeline**, **root cause** (why the
broken state existed, not just which packet dropped), **evidence** (the exact command output or
capture proving it), **fix** (the single change applied), and **prevention** (what check or process
stops it recurring).

</details>

## Part 1 — Ticket 1: Office A cannot open the internal app

### Symptom and expected path

Office A (`client`) can ping `app` (`192.168.2.10`), and Office B (`branch`) can fetch
`http://192.168.2.10/`, yet `client`'s HTTP request to `app` hangs until it times out. When the
network works as designed, a TCP connection from `client` crosses `r1`, `r2`, and `r3` to `app`,
completes the three-way handshake, and receives an HTTP `200 OK` response along the same path in
reverse.

```show
title: Expected HTTP flow from client to app
text: "Simulated. Normal TCP handshake and HTTP request between Office A and the internal app."
simulate:
  - {path: [client, r1, r2, r3, app], label: "TCP SYN :80", color: "#e8590c"}
  - {path: [app, r3, r2, r1, client], label: "TCP SYN-ACK", color: "#c2255c", at: 1.5}
  - {path: [client, r1, r2, r3, app], label: "HTTP GET /", color: "#e8590c", at: 3.0}
  - {path: [app, r3, r2, r1, client], label: "HTTP 200 OK", color: "#c2255c", at: 4.5}
```

Reproduce the symptom and the working comparison using **Ticket 1: client → app (ping + HTTP)** and
**Comparison: branch → app (HTTP)** in **Tests**, or run them directly:

```bash on:client
ping -c2 -W1 192.168.2.10
curl -v -m 3 http://192.168.2.10/
```

**Predict:** Because `ping` from `client` to `192.168.2.10` succeeds and `branch` fetches
`http://192.168.2.10/` cleanly, which layers and components are already cleared? How will paired
ingress and egress captures along the path isolate the exact device where `client`'s TCP `SYN`
disappears?

Use the troubleshooting loop: check whether `client`'s TCP `SYN` reaches `app`, then bisect the
path (`r1`, `r2`, `r3`) with paired captures (`tcpdump`) and inspect both control-plane and
data-plane state on the device where packets stop. Remember to compare any counter before and after
a test request so you prove your traffic is hitting it.

**Task 1.** Find why `client` cannot open `http://192.168.2.10/` and apply the minimal fix so
`client` receives HTTP `200`, without disturbing `branch`.

Verify by re-running `curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.2.10/` on
`client`, and confirm that `branch` still receives HTTP `200`.

### What happened

Comparing `ping` (working) and `branch` HTTP (working) against `client` HTTP (timing out) eliminated
physical links, ARP, OSPF routing, and `app`'s web server before you logged into a single router.
Pairing ingress and egress captures along the path isolated the exact hop where the TCP `SYN`
entered and never exited, proving a data-plane drop invisible to `show ip route`. Write a
two-sentence close-out for Ticket 1: the evidence that proved the drop point, and the single change
that restored HTTP.

## Part 2 — Ticket 2: Office A cannot reach the partner service

### Symptom and expected path

Office A (`client`) cannot ping or open `http://192.168.4.10/` on `partner`, while Office B
(`branch`) reaches `partner` cleanly. Across the enterprise and partner boundary, OSPF carries
internal prefixes inside `AS 65001`, `r3` redistributes between OSPF and eBGP, and `r3`–`r4`
exchanges prefixes over eBGP so both autonomous systems have routes in both directions.

```show
title: Expected two-way journey across OSPF and eBGP
text: "Simulated. Forward request from client to partner and return reply across the AS65001–AS65002 border."
simulate:
  - {path: [client, r1, r2, r3, r4, partner], label: "ICMP Echo Request", color: "#e8590c"}
  - {path: [partner, r4, r3, r2, r1, client], label: "ICMP Echo Reply", color: "#c2255c", at: 2.0}
```

Reproduce the ticket with **Ticket 2: client → partner (traceroute + ping)** and **Comparison:
branch → partner (HTTP)** in **Tests**, or run directly on `client`:

```bash on:client
traceroute -n -q1 -w1 192.168.4.10
ping -c2 -W1 192.168.4.10
```

**Predict:** If `client`'s packets actually reach `partner` and `partner` sends Echo Replies back,
what will `tcpdump` on `partner` `eth1` show, and what does that tell you about which half of the
journey (forward or return) holds the fault?

Split the problem in half by checking the forward and return paths independently. Capture at
`partner` while `client` pings `192.168.4.10`, then walk the failing direction hop by hop—checking
both the routing tables (`show ip route`) and the BGP control plane (`show bgp ipv4 unicast`) on
the border routers.

**Task 2.** Restore end-to-end ICMP and HTTP reachability from `client` to `partner`
(`192.168.4.10`), while keeping `branch`'s reachability intact.

Verify from `client` with `ping -c3 -W1 192.168.4.10` and
`curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.4.10/`, and confirm `branch` still
reaches `partner`.

### What happened

A failing `ping` from `client` looks identical from the sender's side whether the request died on
hop 1 or the reply died on the far side of the network. Capturing at `partner` split the problem in
half in one step: seeing whether Echo Requests arrived and Echo Replies left immediately narrowed
the search to one direction and pointed you to the exact control-plane discrepancy at the AS
boundary. Write a short close-out for Ticket 2 naming the evidence that proved the failing
direction and the check you would add to maintenance reviews.

## Part 3 — Ticket 3: The internal app cannot reach the partner service

### Symptom and expected path

The internal application server (`app`, `192.168.2.10`) cannot ping or open `http://192.168.4.10/`
on `partner`, even though `branch` reaches both `app` and `partner` without error. In normal
operation, `app` consults its own routing table, selects its default gateway `192.168.2.1` (`r3`),
resolves `192.168.2.1` via ARP if not cached, and sends the frame to `r3`, which forwards it over
`r3`–`r4` to `partner`.

```show
title: Expected host-to-gateway forwarding from app to partner
text: "Simulated. app resolves its gateway via ARP and forwards traffic through r3 and r4 to partner."
simulate:
  - {from: app, to: r3, label: "ARP Who-has 192.168.2.1?", color: "#1c7ed6"}
  - {from: r3, to: app, label: "ARP Is-at r3", color: "#2b8a3e", at: 0.9}
  - {path: [app, r3, r4, partner], label: "ICMP Echo Request", color: "#e8590c", at: 1.8}
  - {path: [partner, r4, r3, app], label: "ICMP Echo Reply", color: "#c2255c", at: 3.3}
```

Reproduce the ticket with **Ticket 3: app → partner (ping + HTTP)** in **Tests**, or run directly
on `app`:

```bash on:app
ping -c2 -W1 192.168.4.10
```

**Predict:** Because `branch` already reaches `partner` through `r3` and `r4`, you know `r3` and
`r4` have working routes to `192.168.4.0/24`. If you capture on `app` `eth1` (or `r3` `eth2`) while
`app` pings `192.168.4.10`, what will tell you whether the packet is even leaving `app` toward
`r3`?

Apply the same layer-and-path discipline starting from what differs between `branch` (working) and
`app` (failing). Verify whether traffic reaches `r3` at all, inspect both Layer 3 forwarding and
Layer 2 resolution on `app` and `r3`, and check the return path only if forward packets actually
leave the LAN.

**Task 3.** Restore ICMP and HTTP reachability from `app` to `partner` (`192.168.4.10`).

Verify from `app` with `ping -c3 -W1 192.168.4.10` and
`curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.4.10/`.

### What happened

Because `r3` and `r4` were already proven healthy by `branch`'s working path to `partner`, checking
whether traffic even left the source host saved minutes of chasing OSPF and BGP. Inspecting host
forwarding and Layer 2 resolution alongside a LAN capture showed what `app` actually did with the
packet before it ever reached the network. Write a short close-out for Ticket 3 explaining why
host-level checks belong in the layer-and-path method.

## Implementation notes

- **FRR RIB versus Linux kernel FIB:** FRR's `show ip route` marks selected routes with `>` and
  routes installed into the Linux kernel FIB with `*`. On a Linux-based router, kernel packet
  filters (`nftables`), host routes, and neighbor states sit in the Linux data plane outside
  `vtysh`, so isolating a data-plane drop requires checking both `vtysh` and the Linux shell.
- **eBGP policy defaults (RFC 8212):** FRR 10.4 enables `bgp ebgp-requires-policy` by default,
  matching RFC 8212: without an explicit inbound and outbound policy (or `no bgp
  ebgp-requires-policy`), an eBGP peer neither imports nor exports routes. Nokia SR Linux enforces
  the same default-deny rule on eBGP sessions.
- **Management default routes:** Containerised routers and hosts often receive a default route on
  their management interface (`eth0`). In this lab the routers delete that route at boot so packets
  for unknown destinations drop cleanly rather than leaking out `eth0`.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tshoot-method
```

Both **Baseline** checks must remain green alongside Tasks 1–3.

## Further consideration

1. In Ticket 1, `ping` succeeded while HTTP failed. Name three different real-world causes that
   produce the exact same symptom, and the single test that distinguishes each one.
2. When you are troubleshooting an outage across an eBGP boundary owned by another organization, you
   cannot run `show ip route` or `tcpdump` on the far-side router. What evidence can you gather
   strictly from your own border router and hosts to prove where the fault sits?
3. Why is "change one thing and retest" still worth following during a high-pressure outage when
   changing three plausible things at once feels faster?
4. Look at the six fields of a root-cause write-up (symptom, timeline, root cause, evidence, fix,
   prevention). Which field is most often skipped in practice, and what fails six months later
   because it was skipped?

## Reference

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792): Internet Control Message Protocol (ICMP Echo and Time Exceeded)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): Ethernet Address Resolution Protocol (ARP)
- [RFC 2328 §10](https://www.rfc-editor.org/rfc/rfc2328#section-10): OSPF Version 2 neighbor state machine
- [RFC 4271 §9](https://www.rfc-editor.org/rfc/rfc4271#section-9): BGP-4 UPDATE message handling and decision process
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293#section-3.5): Transmission Control Protocol (TCP) connection establishment
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `show bgp` and route-map/prefix-list filtering
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [nft(8)](https://manpages.debian.org/testing/nftables/nft.8.en.html): data-plane capture and packet-filter inspection
- [FRR `lib/frrdistance.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/lib/frrdistance.h): default administrative distances
- [RFC 2328 §10.1](https://www.rfc-editor.org/rfc/rfc2328#section-10.1): OSPF neighbor states
