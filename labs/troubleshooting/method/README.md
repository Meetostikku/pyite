# A method for troubleshooting networks

## Introduction

**What this lab is.** This lab puts the troubleshooting loop to work on
a network running Open Shortest Path First (OSPF) and External Border Gateway Protocol (eBGP). You
get three independent tickets. Nothing tells you which protocol, device or layer holds each fault.

**A quick recap.** The primer, `tshoot-primer`, tells where the method comes from: from science,
not from networking, with habits described and tested between 1890 and 1964. In short: define the
problem, gather evidence, test a hypothesis you could prove wrong, change one thing, and verify
against the original complaint. `tshoot-reading-evidence-and-captures` showed what ping, traceroute
and a capture can and can't prove. This lab is where you use both on a running network.

**Where it's used today.** On-call engineers work this way. Google's Site Reliability Engineering
(SRE) book describes troubleshooting as the hypothetico-deductive method: form hypotheses from what
the system reports and how it should work, then test them until a root cause is found
([Google SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). Its chapter on
postmortems asks for blameless write-ups of what happened
([Google SRE book, Postmortem culture](https://sre.google/sre-book/postmortem-culture/)). Each
ticket here ends with a short close-out in the same spirit.

**Where this lab fits.** It is the troubleshooting module's first lab, after the two readings
`tshoot-primer` and `tshoot-reading-evidence-and-captures`. The method it practices comes back in
`tshoot-mtu-blackholes` and `tshoot-asymmetry-ecmp`, and in `tshoot-capstone`, where one incident
spans several protocols.

## Before you start

Read these two lessons first:

- `tshoot-primer`: the troubleshooting loop, and narrowing down by layer and by path.
- `tshoot-reading-evidence-and-captures`: what ping, traceroute and a packet capture show, and how
  to compare captures and counters.

Then finish two labs, so the routing protocols here are familiar:

- `ospf-troubleshooting`: reading neighbor states and the routing table.
- `bgp-troubleshooting`: reading session states, and a router's table of learned routes.

## Scenario

You are on call for an enterprise network, Autonomous System (AS) `65001`. It connects two
offices (`Office A` and `Office B`) to an internal web application (`app`) across a three-router
OSPF backbone (`r1`–`r2`–`r3`). It also connects them to a partner web service (`partner`, in
`AS 65002`) over an eBGP peering on `r3`–`r4`. The routers run FRRouting (FRR). Three tickets arrived after a weekend maintenance
window:

1. **Ticket 1, from Office A (`client`):** "I can ping the internal app at `192.168.2.10`, but
   opening `http://192.168.2.10/` hangs until it times out. Colleagues in Office B (`branch`) open
   the same page with no trouble."
2. **Ticket 2, from Office A (`client`):** "We cannot reach the partner service at `192.168.4.10`
   at all, not even with ping. Office B (`branch`) reaches it fine."
3. **Ticket 3, from the app team (`app`):** "Our internal server at `192.168.2.10` cannot reach the
   partner service at `192.168.4.10`. Office B reaches the partner fine, and Office B reaches our
   app fine."

The three tickets are independent, so work them in any order. Keep Office B's working access to
both `app` and `partner` intact while you work.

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

Guessing changes a network faster than you can understand it. So treat every ticket like a short
experiment, in this order:

1. State the exact symptom.
2. Contrast it with something similar that still works.
3. Narrow the fault by layer and by hop.
4. Form a hypothesis that makes a prediction you could prove wrong.
5. Test it.
6. Change one thing.
7. Verify against the original complaint.

For the full background, see `tshoot-primer` and `tshoot-reading-evidence-and-captures`.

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

Two habits make the loop fast.

- **Always run the working comparison** (`branch` here). A link, router or service that both the
  failing flow and the working flow use is unlikely to be broken for everyone. The fault lives in
  what differs between the two flows: source subnet, source host, port or direction.
- **Try to disprove your hypothesis** rather than confirm it. One capture that shows a packet
  arriving where you thought it could not reach rules out a whole branch of guesses in seconds.

Working this way costs minutes at the start, and it feels slower than trying a fix. What you get is
a result that means something.

The second habit has a name in science, **strong inference**; John Platt described it under this
name in 1964. It means devising tests whose possible
outcomes, as nearly as possible, each exclude one or more explanations, then repeating with what is
left
([Platt, 1964](https://people.csail.mit.edu/ythomas/InterestingArticles/Strong_Inference.pdf)).

### Dividing by layer: ICMP, ARP, IP, and transport on the wire

You can test one layer at a time because layers were designed to be independent. In the Open Systems
Interconnection (OSI) model, each relies on the service of the layer below, not on how it is done,
which splits one big problem into smaller ones and lets one layer change without the rest
([Zimmermann, 1980](https://doi.org/10.1109/TCOM.1980.1094702)). The cost, by the lesson's own reasoning, is that a layer hides the
details beneath it, so you need a separate test for each.

A `ping` is the quickest test of the lower layers. It sends an Internet Control Message Protocol
(ICMP) **Echo Request** (Type 8, Code 0) and waits for an **Echo Reply** (Type 0, Code 0), as
Request for Comments (RFC) 792 defines them. A ping to a numeric Internet Protocol (IP) address that
succeeds clears three layers at once, in **both** directions along that path:

- the physical links are up;
- Address Resolution Protocol (ARP, RFC 826) works on each Ethernet Local Area Network (LAN);
- IP forwarding works hop by hop.

When `ping` works but a Hypertext Transfer Protocol (HTTP) request fails, look higher up, at
Layer 4 and Layer 7. A Transmission Control Protocol (TCP) connection opens with a three-way
handshake (RFC 9293 §3.5): **Synchronize (SYN)**, **Synchronize-Acknowledgment (SYN-ACK)** and
**Acknowledgment (ACK)**. Watching those three packets in a capture tells three different failures
apart:

- **Repeated `SYN` with no reply:** something drops packets silently on the forward or return
  path, or a Layer 2 lookup failed. Current Linux resends the `SYN` about 1 s apart a few times,
  then backs off to 2 s, 4 s and 8 s.
- **`SYN` answered by `RST, ACK` (Reset):** packets reached a host or rejecting device and came
  back, but nothing is listening on that port or a rule actively rejected the connection.
- **`SYN`, `SYN-ACK`, `ACK` succeed, then data stalls:** the handshake passed, so suspect packet
  size limits, a stateful middlebox (a device on the path that remembers connections), or the application itself.

The handshake takes three packets for one principal reason, to protect against old duplicates. A SYN delayed from an
earlier attempt can look like a new connection, and the third step lets the client confirm that it
meant this one, or refuse it with a Reset
([RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)).

### Dividing by path: forward versus return, and host routing

When `ping` fails, split the journey into two independent halves:

- the **forward path**, from source to destination;
- the **return path**, from destination back to source.

A packet can cross every router to the server and trigger an ICMP Echo Reply. That reply can still
vanish on the way back if some router has no route back to the sender.

`traceroute` shows the forward hops. It sends probes with a rising Time to Live (TTL): 1, 2, 3 and
so on. Each router where the TTL runs out answers with an **ICMP Time Exceeded** (Type 11, Code 0).
A router with no route back to the sender prints `* * *` in that list, even while it forwards your
probes onward normally.

The TTL is there to stop lost packets from circling forever, and traceroute turns the routers' error
messages into a map. Van Jacobson wrote it in 1988 while trying to find a routing problem
([traceroute.c](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c)).
The trade-off, by the lesson's own reasoning, is that the map is only as complete as the routers' willingness to answer.

The forward path starts on the **source host itself**, which is a router of its own. Every Linux
host looks up its own routing table with **longest-prefix match**: a more specific prefix (such as
a `/24`) always wins over the default route (`0.0.0.0/0`). Once the host has picked a next-hop IP,
it looks up that next hop's Media Access Control (MAC) address in its ARP neighbor cache.
`REACHABLE` means the address is known. `INCOMPLETE` or `FAILED` means ARP got no answer, so the
packet never left the host.

### Control plane versus data plane

Every FRR node splits its work between two planes:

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

A router is built as separate parts: control elements are typically general-purpose processors that
run protocols, while forwarding elements are typically specialized hardware that handles each packet
([RFC 3746 §2](https://www.rfc-editor.org/rfc/rfc3746.html#section-2)). The price, by the lesson's own
reasoning, is that each has its own view, so each needs its own evidence.

A healthy control plane does not guarantee a healthy data plane. The deciding test at any transit
node is a **paired capture**: one capture on the way in and one on the way out, while you reproduce
the fault. If a packet enters and never leaves, the drop is inside that device. If it leaves, move
downstream. Packet counters need the same care: take one reading before a test and one after, so
you know which counter your traffic actually moved.

### Reading the diagnostic commands

Know what each column and flag of your main tools means before you start.

- **`show ip route` (FRR):** lists each prefix, its protocol code (`C` connected, `O` OSPF, `B`
  BGP, `S` static), `[administrative distance/metric]`, next-hop IP and egress interface. `>` marks
  the best route selected in the RIB. `*` marks the route installed in the Linux kernel FIB.
- **`show ip ospf neighbor` (FRR):** shows Neighbor ID, Priority, State, Dead Time, Address and
  Interface. `Full/-` on a point-to-point link means the two databases are synchronized.
- **`show bgp ipv4 unicast summary` (FRR):** shows each peer's IP, AS number, message counters,
  uptime and `State/PfxRcd`. A number there (`1`, `2`, …) means the session is `Established` and
  counts the prefixes received. `Active` or `Idle` means the session is down. `show bgp ipv4
  unicast neighbors <ip> advertised-routes` and `received-routes` show what crossed a peering
  boundary.
- **`ip route` and `ip neigh` (Linux shell):** display the kernel FIB and ARP neighbor cache
  (`REACHABLE`, `STALE`, `INCOMPLETE`, `FAILED`).
- **`tcpdump -lni <iface> <filter>` (Linux shell):** prints one line per packet. It shows the
  timestamp, source and destination IP and port, TCP flags (`[S]` SYN, `[.]` ACK, `[S.]` SYN-ACK, `[R.]` RST-ACK, `[P.]`
  Push-Acknowledgment), ICMP types, or ARP `Request who-has` / `Reply is-at` frames.
- **`nft list ruleset` (Linux shell):** displays active `nftables` tables, chains, rules, and their
  packet/byte counters.

Captures are practical on a busy machine because unwanted packets can be thrown away early. That is the
idea of the Berkeley Software Distribution (BSD) Packet Filter: check each packet inside the kernel, and copy only the ones you asked for. Steven McCanne and Van
Jacobson presented it in 1993
([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)). The trade-off, by the lesson's own reasoning, is
that a capture filter that is too narrow hides packets without telling you.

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
missing) and `Full`.

A neighbor that stays in `Init` points at one-way communication; one that
sticks in `ExStart` or `Exchange` can point at an MTU disagreement, because a Database Description packet announcing a larger MTU than the receiver accepts is rejected (RFC 2328 §10.6); on a broadcast network,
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
`http://192.168.2.10/`. Yet `client`'s HTTP request to `app` hangs until it times out.

When the network works as designed, a TCP connection from `client` crosses `r1`, `r2` and `r3` to
`app` and completes the three-way handshake. The HTTP `200 OK` response comes back along the same
path in reverse.

```show
title: Expected HTTP flow from client to app
text: "Normal TCP handshake and HTTP request between Office A and the internal app. For a real healthy flow, run Comparison: branch → app (HTTP) and watch it on branch's link, the working path to compare against."
live: {link: "branch:eth1", filter: "HTTP", label: "branch → app", color: "#2b8a3e"}
simulate:
  - {path: [client, r1, r2, r3, app], label: "TCP SYN :80", color: "#e8590c"}
  - {path: [app, r3, r2, r1, client], label: "TCP SYN-ACK", color: "#c2255c", at: 1.5}
  - {path: [client, r1, r2, r3, app], label: "HTTP GET /", color: "#e8590c", at: 3.0}
  - {path: [app, r3, r2, r1, client], label: "HTTP 200 OK", color: "#c2255c", at: 4.5}
```

```show
title: What a healthy request looks like
text: The baseline to compare your own output against. A throwaway run of this lab with every ticket fixed, running the commands below.
simplifies: curl's progress meter and proxy note are cut. This is the fixed lab, so it shows only what working looks like, not what was broken.
scene: {type: terminal, host: "client / app", prompt: "#", from: "throwaway run of tshoot-method (solved), curl 8.14.1 on client, ss on app"}
simulate:
  - caption: The ping works, as it does in the ticket too.
    run:
      cmd: ping -c2 -W1 192.168.2.10
      out: |
        2 packets transmitted, 2 received, 0% packet loss, time 1007ms
      hl: {"0% packet loss": ok}
  - caption: "curl -v narrates each layer. \"Connected to\" means the three-way handshake completed: the SYN got there and the SYN-ACK came back."
    run:
      cmd: curl -v -m 3 http://192.168.2.10/
      out: |
        *   Trying 192.168.2.10:80...
        * Connected to 192.168.2.10 (192.168.2.10) port 80
        > GET / HTTP/1.1
        > Host: 192.168.2.10
      hl: {"Connected to 192.168.2.10 (192.168.2.10) port 80": ok}
  - caption: Lines with < are the reply. A status line and the body mean the request crossed the path and the answer came all the way back.
    run:
      cmd: ""
      out: |
        < HTTP/1.0 200 OK
        < Server: SimpleHTTP/0.6 Python/3.12.13
        < Content-Length: 15
        hello from app
      hl: {"HTTP/1.0 200 OK": ok}
  - caption: On app, ss shows the listener the request reached, and the finished connection from client waiting out TIME-WAIT.
    run:
      cmd: ss -tlnp; ss -tn state time-wait
      out: |
        State  Recv-Q Send-Q Local Address:Port  Peer Address:Port Process
        LISTEN 0      5            0.0.0.0:80         0.0.0.0:*    users:(("python3",pid=26,fd=3))
        Recv-Q Send-Q Local Address:Port Peer Address:Port
        0      0       192.168.2.10:80   192.168.1.10:54668
      hl: {"0.0.0.0:80": info, "192.168.1.10:54668": info}
```

Reproduce the symptom and the working comparison with **Ticket 1: client → app (ping + HTTP)** and
**Comparison: branch → app (HTTP)** in **Tests**. Or run the same commands yourself:

```bash on:client
ping -c2 -W1 192.168.2.10
curl -v -m 3 http://192.168.2.10/
```

**Predict:** `ping` from `client` to `192.168.2.10` succeeds, and `branch` fetches
`http://192.168.2.10/` cleanly. Which layers and components does that already clear? And how would
paired captures (in and out of each router) find the device where `client`'s TCP `SYN` disappears,
if it disappears at all?

Use the troubleshooting loop. First check whether `client`'s TCP `SYN` reaches `app` at all. Then
split the path (`r1`, `r2`, `r3`) in half with paired `tcpdump` captures. On the device where
packets stop, inspect both control-plane and data-plane state. Read any counter before and after a
test request, so you prove your traffic is the traffic moving it.

**Task 1.** Find why `client` cannot open `http://192.168.2.10/` and apply the minimal fix so
`client` receives HTTP `200`, without disturbing `branch`.

Verify by re-running `curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.2.10/` on
`client`, and confirm that `branch` still receives HTTP `200`.

### What happened

Two working comparisons did most of the work before you logged into a single router. `ping` from
`client` worked, so the links, ARP and routing toward `app` were fine. HTTP from `branch` worked, so
`app`'s web server was fine. What was left was what differed between the flows: HTTP rather than
ping, and Office A rather than Office B. Paired captures then turned "somewhere on the path" into
one named device.

Write a two-sentence close-out for Ticket 1: the evidence that proved where the packets stopped,
and the single change that restored HTTP.

## Part 2 — Ticket 2: Office A cannot reach the partner service

### Symptom and expected path

Office A (`client`) cannot ping or open `http://192.168.4.10/` on `partner`. Office B (`branch`)
reaches `partner` cleanly.

Three pieces carry routes across the enterprise and partner boundary:

- OSPF carries internal prefixes inside `AS 65001`.
- `r3` redistributes routes between OSPF and eBGP.
- `r3` and `r4` exchange prefixes over eBGP, so both autonomous systems have routes in both
  directions.

```show
title: Expected two-way journey across OSPF and eBGP
text: "Forward request from client to partner and return reply across the AS65001–AS65002 border. For a real round trip on the working path, run Comparison: branch → partner (HTTP) and watch branch's link."
live: {link: "branch:eth1", filter: "HTTP", label: "branch → partner", color: "#2b8a3e"}
simulate:
  - {path: [client, r1, r2, r3, r4, partner], label: "ICMP Echo Request", color: "#e8590c"}
  - {path: [partner, r4, r3, r2, r1, client], label: "ICMP Echo Reply", color: "#c2255c", at: 2.0}
```

Reproduce the ticket with **Ticket 2: client → partner (traceroute + ping)** and **Comparison:
branch → partner (HTTP)** in **Tests**. Or run the same commands on `client`:

```bash on:client
traceroute -n -q1 -w1 192.168.4.10
ping -c2 -W1 192.168.4.10
```

**Predict:** Suppose `client`'s packets do reach `partner`, and `partner` sends Echo Replies back.
What will `tcpdump` on `partner` `eth1` show? What does that tell you about which half of the
journey (forward or return) holds the fault?

Split the problem in half by checking the forward and return paths separately. Capture at
`partner` while `client` pings `192.168.4.10`. Then walk the failing direction hop by hop. On each
hop, check the routing table (`show ip route`); on the border routers, also check the BGP control
plane (`show bgp ipv4 unicast`).

**Task 2.** Restore end-to-end ICMP and HTTP reachability from `client` to `partner`
(`192.168.4.10`), while keeping `branch`'s reachability intact.

Verify from `client` with `ping -c3 -W1 192.168.4.10` and
`curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.4.10/`, and confirm `branch` still
reaches `partner`.

### What happened

From the sender's side, a failing `ping` looks the same whether the request died on hop 1 or the
reply died on the far side of the network. One capture at `partner` split the problem in half:
whether Echo Requests arrived, and whether Echo Replies left, told you which direction to walk.
Walking that direction hop by hop then found the first router whose view of the network did not
match the design.

Write a short close-out for Ticket 2. Name the evidence that proved the failing direction, and the
check you would add to maintenance reviews.

## Part 3 — Ticket 3: The internal app cannot reach the partner service

### Symptom and expected path

The internal application server (`app`, `192.168.2.10`) cannot ping or open
`http://192.168.4.10/` on `partner`. Yet `branch` reaches both `app` and `partner` without error.

In normal operation, `app` looks up its own routing table and picks its default gateway
`192.168.2.1` (`r3`). It resolves `192.168.2.1` with ARP if that address isn't cached, and sends
the frame to `r3`. `r3` forwards it over `r3`–`r4` to `partner`.

```show
title: Expected host-to-gateway forwarding from app to partner
text: "Simulated. app resolves its gateway via ARP and forwards traffic through r3 and r4 to partner."
simulate:
  - {from: app, to: r3, label: "ARP Who-has 192.168.2.1?", color: "#1c7ed6"}
  - {from: r3, to: app, label: "ARP Is-at r3", color: "#2b8a3e", at: 0.9}
  - {path: [app, r3, r4, partner], label: "ICMP Echo Request", color: "#e8590c", at: 1.8}
  - {path: [partner, r4, r3, app], label: "ICMP Echo Reply", color: "#c2255c", at: 3.3}
```

Reproduce the ticket with **Ticket 3: app → partner (ping + HTTP)** in **Tests**. Or run this on
`app`:

```bash on:app
ping -c2 -W1 192.168.4.10
```

**Predict:** `branch` already reaches `partner` through `r3` and `r4`, so `r3` and `r4` have working
routes to `192.168.4.0/24`. Suppose you capture on `app` `eth1` (or `r3` `eth2`) while `app` pings
`192.168.4.10`. What in that capture would show whether `app`'s packets reach `r3`?

Apply the same layer-and-path method. Start from what differs between `branch` (working) and `app`
(failing). Check whether traffic reaches `r3` at all. Inspect both Layer 3 forwarding and Layer 2
resolution, on `app` and on `r3`. Check the return path only once you have seen forward packets
cross the LAN.

**Task 3.** Restore ICMP and HTTP reachability from `app` to `partner` (`192.168.4.10`).

Verify from `app` with `ping -c3 -W1 192.168.4.10` and
`curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.168.4.10/`.

### What happened

`branch`'s working path to `partner` had already proven most of the far side healthy. So the
first useful question was a small one: does `app`'s traffic reach `r3`, and in what form? One LAN
capture answers that before you spend minutes on OSPF and BGP. The answer tells you which side of
that LAN to keep digging on.

Write a short close-out for Ticket 3. Explain which evidence decided where to look, and why both
ends of the first link belong in the layer-and-path method.

## Implementation notes

- **FRR RIB versus Linux kernel FIB:** FRR's `show ip route` marks selected routes with `>`, and
  routes installed into the Linux kernel FIB with `*`. On a Linux-based router, kernel packet
  filters (`nftables`), host routes and neighbor states live in the Linux data plane, outside
  `vtysh`, FRR's own command shell. Finding a data-plane drop therefore means checking both `vtysh` and the Linux shell.
- **eBGP policy defaults (RFC 8212):** FRR 10.4 enables `bgp ebgp-requires-policy` by default,
  matching RFC 8212. Without an explicit inbound and outbound policy (or `no bgp
  ebgp-requires-policy`), an eBGP peer neither imports nor exports routes. Nokia SR Linux enforces
  the same default-deny rule on eBGP sessions.
- **Management default routes:** Containerized routers and hosts often get a default route on their
  management interface (`eth0`). In this lab the routers delete that route at boot. Packets for
  unknown destinations then drop cleanly instead of leaking out `eth0`.

## Summary

- You worked three independent tickets with one loop: state the symptom, compare it with something
  that works, narrow it by layer and by hop, test a hypothesis, change one thing, verify.
- The working comparison does much of the narrowing. What a failing flow and a working flow share is
  unlikely to be broken, so look at what differs between them.
- A ping by address clears the physical, link and network layers in both directions on that path. The
  first packets of a TCP connection then tell silence, a refusal and a later stall apart.
- The request and the reply are two separate journeys. One capture at the far end shows which half
  to follow.
- The control plane shows what a router believes. Captures on both sides of a device, and counters
  read before and after a test, show what it does.
- A fix counts when the original complaint is gone and the working comparison still works. The
  close-out then names the evidence, the cause and the single change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Working comparison | a similar flow that succeeds, run beside the failing one | Hypothesis-driven troubleshooting |
| Strong inference | choosing tests whose possible outcomes each exclude one or more explanations | Hypothesis-driven troubleshooting |
| Three-way handshake | SYN, SYN-ACK and ACK, the three packets that open a TCP connection | Dividing by layer: ICMP, ARP, IP, and transport on the wire |
| Forward path, return path | the journey from source to destination, and the separate journey back | Dividing by path: forward versus return, and host routing |
| Time Exceeded | the ICMP message a router sends when a probe's TTL runs out, which gives traceroute its hops | Dividing by path: forward versus return, and host routing |
| Routing Information Base (RIB) | the routing table that the control plane fills with winning routes | Control plane versus data plane |
| Forwarding Information Base (FIB) | the table the Linux kernel forwards packets from | Control plane versus data plane |
| Paired capture | one capture on the way into a device and one on the way out, during the same test | Control plane versus data plane |
| Administrative distance | a fixed trust ranking between route sources, where the lower value wins | Reading the diagnostic commands |
| Root cause | why the broken state existed, not just which packet was dropped | Reading the diagnostic commands |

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

- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): Internet Control Message Protocol (ICMP Echo and Time Exceeded)
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): Ethernet Address Resolution Protocol (ARP)
- [RFC 2328 §10](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): OSPF Version 2 neighbor state machine; [§10.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.1) for the neighbor states in the Concepts fold
- [RFC 4271 §9](https://www.rfc-editor.org/rfc/rfc4271.html#section-9): BGP-4 UPDATE message handling and decision process
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): Default External BGP (EBGP) Route Propagation Behavior without Policies
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): Transmission Control Protocol (TCP) connection establishment
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `show bgp` and route-map/prefix-list filtering
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [nft(8)](https://manpages.debian.org/testing/nftables/nft.8.en.html): data-plane capture and packet-filter inspection
- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328.html#section-10.6): Database Description packets with a too-large Interface MTU are rejected
- [FRR BGP documentation, ebgp-requires-policy](https://docs.frrouting.org/en/stable-10.4/bgp.html): enabled by default in the traditional configuration
- [Nokia SR Linux BGP guide](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/bgp.html): eBGP default import and export reject
- [FRR `lib/frrdistance.h`](https://github.com/FRRouting/frr/blob/frr-10.4.1/lib/frrdistance.h): default administrative distances
- John R. Platt, ["Strong Inference"](https://people.csail.mit.edu/ythomas/InterestingArticles/Strong_Inference.pdf), Science, vol. 146, no. 3642, 16 October 1964: tests that exclude hypotheses (Concepts)
- Hubert Zimmermann, ["OSI Reference Model"](https://doi.org/10.1109/TCOM.1980.1094702), Institute of Electrical and Electronics Engineers (IEEE) Transactions on Communications, vol. COM-28, no. 4, April 1980: the principles of layering (§II)
- Van Jacobson, [traceroute.c header comment](https://github.com/freebsd/freebsd-src/blob/main/usr.sbin/traceroute/traceroute.c) (FreeBSD source), 20 December 1988: why traceroute was written (Concepts)
- [Google SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/): the hypothetico-deductive model (Introduction)
- [Google SRE book, Postmortem culture](https://sre.google/sre-book/postmortem-culture/): blameless write-ups (Introduction)
- [RFC 3746 §2](https://www.rfc-editor.org/rfc/rfc3746.html#section-2): control and forwarding elements in a router
- Steven McCanne and Van Jacobson, ["The BSD Packet Filter"](https://www.tcpdump.org/papers/bpf-usenix93.pdf), USENIX Winter Conference, January 1993: filtering packets in the kernel (Concepts)
