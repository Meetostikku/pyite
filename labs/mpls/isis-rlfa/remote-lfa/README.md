# Remote LFA: a tunnel to the PQ node

## Introduction

**Where the series stands.** `mpls-isis-rlfa-lfa-gap` told the fast reroute story and measured the gap it leaves on a ring. Cut the `r1–r2` link and Intermediate System to Intermediate System (IS-IS) takes about 2 seconds to reroute. Classic loop-free alternates (LFA) can't help `h2`'s network, because `r1`'s only other neighbor, `r6`, would send the packet straight back.

**What Remote LFA is.** Remote Loop-Free Alternate (RLFA), defined in Request for Comments (RFC) 7490, extends the LFA idea to such cases. Instead of handing the packet to a direct neighbor, the router tunnels it to a router that it can reach safely and that can itself reach the destination safely ([RFC 7490 §1](https://www.rfc-editor.org/rfc/rfc7490.html#section-1)). In a Multiprotocol Label Switching (MPLS) network the tunnel is simply a Label Distribution Protocol (LDP) label for that router's loopback.

**Where it came from.** RFC 7490 appeared in April 2015, nearly seven years after classic LFA ([RFC 5286](https://www.rfc-editor.org/rfc/rfc5286.html), September 2008), by Stewart Bryant, Clarence Filsfils, Stefano Previdi, Mike Shand and Ning So. The idea is older than either document. A historical note says its basic concepts were invented in 2002 and went into a draft submitted in 2004 ([RFC 7490 §11](https://www.rfc-editor.org/rfc/rfc7490.html#section-11)).

That draft aimed for 100% coverage in any topology. The mechanisms this needed on top made it "very complex and computationally intensive", and the working group didn't take it up. The Internet Engineering Task Force (IETF) went for the simple cases first instead. Classic LFA was the first step, and the RFC calls Remote LFA "a natural second step". A network that needs full coverage at any cost already had an answer: MPLS fast reroute with explicitly routed tunnels.

**Where this lab fits.** This is the second of four labs in the Remote LFA series of the MPLS module. You find the router at the tunnel's far end, turn RLFA on, and give it the targeted LDP session it needs. `mpls-isis-rlfa-failover` then protects the other direction and measures the outage, and `mpls-isis-rlfa-session-protection` keeps the `r1–r2` LDP session through the cut.

## Before you start

- The LFA gap lab, the first in this series: what a Point of Local Repair is, the loop-free alternate rule, and why it fails for h2's network on a ring.
- Label Distribution Protocol (LDP) basics: how two neighbors find each other with Hellos, open a session and exchange labels, and what implicit null and penultimate hop popping do.

## Scenario

The ring from the last lab is unchanged: six routers, `r1` to `r6`, running Intermediate System to Intermediate System (IS-IS) and the Label Distribution Protocol (LDP), with `h1` behind `r1` and `h2` behind `r2`. Classic loop-free alternates (LFA) are on for `r1`'s `eth1`, the link to `r2`, and they protect only two routes, not `h2`'s network 192.168.2.0/24. A cut of the `r1–r2` link still costs about 2 seconds of outage.

The way out is Remote Loop-Free Alternate (RLFA), defined in Request for Comments (RFC) 7490. Instead of handing the packet to a direct neighbor, `r1` tunnels it with a Multiprotocol Label Switching (MPLS) label to a router further round the ring. From that router, the normal shortest path to `r2` no longer comes back through `r1`. In this lab you find that router, turn RLFA on, and give it the LDP session it needs.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `h1` | customer site | — | `eth1` 192.168.1.10/24 |
| `r1` | Point of Local Repair (PLR) for the `r1–r2` link | 10.255.0.1 | `eth1` 10.0.1.0/31 (to `r2`), `eth2` 10.0.6.1/31 (to `r6`), `eth3` 192.168.1.1/24 |
| `r2` | ring router, attaches `h2` | 10.255.0.2 | `eth1` 10.0.1.1/31, `eth2` 10.0.2.0/31, `eth3` 192.168.2.1/24 |
| `r3` | ring router | 10.255.0.3 | `eth1` 10.0.2.1/31, `eth2` 10.0.3.0/31 |
| `r4` | ring router, opposite `r1` | 10.255.0.4 | `eth1` 10.0.3.1/31, `eth2` 10.0.4.0/31 |
| `r5` | ring router | 10.255.0.5 | `eth1` 10.0.4.1/31, `eth2` 10.0.5.0/31 |
| `r6` | ring router | 10.255.0.6 | `eth1` 10.0.5.1/31, `eth2` 10.0.6.0/31 |
| `h2` | customer site | — | `eth1` 192.168.2.10/24 |

All ring links have metric 10.

## Concepts for this lab

### Send it far enough, then let normal routing finish

Classic LFA failed because `r6`, `r1`'s only other neighbor, sends anything for `r2` straight back to `r1`. But some router further round the ring would forward towards `r2` the other way, never touching the broken link. If `r1` could deliver the packet to that router directly, past `r6`'s not-yet-updated route, that router would just forward it normally.

MPLS makes that delivery easy. `r1` pushes the LDP label for that router's loopback, and the label carries the packet there along the ring. It doesn't matter what `r6`'s route for `r2` says: `r6` switches on the label and never looks at the Internet Protocol (IP) destination. This is a **repair tunnel**. The router at its tail end must pass two tests, and RFC 7490 names them after two sets of routers.

The tunnel costs little to have. Every LDP router already holds a label for every other router's loopback, so the path to the tail end exists before anyone needs it, and no new protocol is involved ([RFC 7490 §4.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-4.2)). Only repair traffic uses it. And only the PLR computes anything, so like classic LFA it can be switched on router by router, as long as the tail end accepts the LDP session you will meet below. What it does cost is one extra LDP session per tail-end router, some extra Shortest Path First (SPF) runs, and up to two labels on each repaired packet.

It buys a lot of coverage. The authors of RFC 7490 computed both methods on 14 real provider networks. In the first of them, classic LFA protected 78.5% of the destinations and Remote LFA raised that to 99.7%; in 11 of the 14, Remote LFA came close to 100% ([RFC 7490 §9.4](https://www.rfc-editor.org/rfc/rfc7490.html#section-9.4)).

### P-space: where r1 can get to without the link

`r1`'s **P-space** for the `r1–r2` link is the set of routers `r1` reaches on its normal shortest paths without using that link. With all metrics 10:

- `r6` (10 via `eth2`) and `r5` (20) are in it.
- `r4` is 30 both ways round the ring: 30 via `r2` and `r3`, 30 via `r6` and `r5`. One of its equal-cost paths uses the broken link, so `r4` is **not** in `r1`'s strict P-space.

RFC 7490 widens this with the **extended P-space**: the union of the P-spaces of `r1`'s neighbors, here `r6`'s. `r6` reaches `r4` in 20 through `r5`, without the broken link. So a packet that `r1` hands to `r6`, labeled for `r4`, gets to `r4` safely. `r4` is in the extended P-space.

Why is it fair to use the neighbor's set? Because the PLR doesn't have to follow its own routing table for a repair packet. It picks the first hop itself, so its own equal-cost choice towards the tail end no longer matters. Only what happens after that first hop counts ([RFC 7490 §5.2.1.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.1.2)). On this ring that small freedom decides everything: without it there would be no usable router at all.

### Q-space: who reaches r2 without the link

The **Q-space** is the other side: the routers whose normal shortest path **to `r2`** doesn't use the `r1–r2` link.

- `r3` (10) and `r4` (20, via `r3`) are in it.
- `r5` reaches `r2` in 30 either way: via `r4` and `r3`, or via `r6` and `r1` and the broken link. A tie that includes the link means it is out.

Strictly, the question should be asked for each destination: which routers reach *that* network without the link? That would take one more SPF run per destination, which RFC 7490 doesn't consider scalable. So it uses the router at the far end of the link as a stand-in for everything behind it ([RFC 7490 §5.2.1.3](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.1.3)).

### The PQ node

A router in both sets is a **PQ node** (P-space and Q-space intersection): `r1` can tunnel to it safely, and it forwards to `r2` safely. Here the only one is `r4`, the router opposite `r1` on the ring. That is also why the lab uses six routers. In a trial on a ring of five, FRRouting (FRR), the routing software on these routers, found a PQ node but logged `missing LDP label to reach PQ node` and built no backup. Six routers give a clean case.

```show
title: "Finding the PQ node for the r1–r2 link"
text: Simulated. The sets are what r1 computes in its extra SPF runs; nothing is sent.
start:
  links: {r1:eth1: down}
  ports:
    r1:eth1: {text: "assumed down", tone: warn}
tables:
  "r1: repair candidates":
    columns: [router, extended P-space, Q-space]
    rows:
      - [r6, "?", "?"]
      - [r5, "?", "?"]
      - [r4, "?", "?"]
      - [r3, "?", "?"]
simulate:
  - caption: "P-space: r1 assumes eth1 has failed and asks which routers its neighbor r6 reaches without that link. r6 itself, r5, and r4 (20 via r5) all qualify; r3 is 30 via r5 and r4, or 30 via r1 and the dead link, so it does not."
    send:
      - {path: [r1, r6, r5, r4], label: "P-space", color: "#1c7ed6"}
    tables: {"r1: repair candidates": {set: [[r6, "yes", "?"], [r5, "yes", "?"], [r4, "yes", "?"], [r3, "no", "?"]]}}
  - caption: "Q-space: r1 runs SPF from r2's point of view, in reverse. r3 and r4 reach r2 without the link. r5 has a tie that includes it, and r6 needs it."
    send:
      - {path: [r2, r3, r4], label: "Q-space", color: "#2b8a3e"}
    tables: {"r1: repair candidates": {set: [[r6, "yes", "no"], [r5, "yes", "no"], [r4, "yes", "yes"], [r3, "no", "yes"]]}}
  - caption: "r4 is in both sets: the PQ node. r1 will tunnel protected traffic to r4's loopback, 10.255.0.4."
    ports: {r4:eth1: {text: "PQ node", tone: ok}}
```

<details class="deeper"><summary>Going deeper: how a router computes P-space and Q-space</summary>

Both sets come from shortest-path trees the PLR can compute from its own link-state database, since every router has the same map:

- **P-space** is read off `r1`'s *normal* SPF tree: every router whose shortest path(s) from `r1` don't use the protected link. The **extended P-space** needs one forward SPF rooted at each neighbor (here `r6`), done the same way.
- **Q-space** needs a **reverse SPF** rooted at `r2`: the tree of shortest paths *towards* `r2` from everyone else, computed with each link's metric in the reverse direction. Every router whose path to `r2` in that tree avoids the protected link is in Q-space.

With symmetric metrics, as here, a reverse SPF gives the same tree as a forward one. With asymmetric metrics the two differ, which is why RFC 7490 is careful to say "reverse".

When several PQ nodes exist, any of them would deliver the packets. RFC 7490 §5.2.2 recommends the one closest to the PLR (shortest metric) as the default: traffic released from the tunnel early has the most chance to be load balanced. On a tie, the router with the lowest identifier should win. Each distinct PQ node costs one targeted LDP session. On a large ring with many protected links, the number of targeted sessions per router is worth watching.

</details>

### Targeted LDP: asking the PQ node for its label

Tunneling to `r4` gets the packet to `r4`, but `r4` must then know what to do with it. The simple way would be to push only the outer label, with the plain IP packet under it. With Penultimate Hop Popping (PHP), `r5` would remove the outer label, and `r4` would receive plain IP for 192.168.2.10 and route it.

RFC 7490 §8 shows that a transit packet keeps being label-switched: the PLR swaps the top label for the PQ node's label for the destination, then pushes the tunnel label. The destination label keeps the packet labeled all the way, which a bare outer label would not do (the lesson's own reasoning).

For LDP networks RFC 7490 describes a stack of two labels, and FRR builds exactly that. Under the tunnel label sits a second one, **`r4`'s own LDP label for the destination** ([RFC 7490 §4.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-4.2)). Then `r4` can label-switch the packet without an IP lookup, and the repair works for labeled traffic too.

`r1` and `r4` aren't neighbors, so `r1` doesn't know `r4`'s labels. It asks: RLFA starts a **targeted LDP session** to the PQ node. Targeted hellos go unicast to the remote loopback, on User Datagram Protocol (UDP) port 646, instead of multicast on a link. Once both sides agree, they open the usual Transmission Control Protocol (TCP) session on port 646 and exchange all their label bindings. A router only answers targeted hellos it has been told to accept. Otherwise anyone who can route to its loopback could make it hold a session.

RFC 5036 §2.4.2 describes how discovery differs for targeted sessions: the Hello goes to a specific address, and the exchange is asymmetric, because the targeted router decides whether to answer.

The Hello hold time also defaults to 45 seconds instead of 15 (§3.5.2: "15 seconds for Link Hellos and 45 seconds for Targeted Hellos").

Once the session is OPERATIONAL, `r4` sends `r1` a Label Mapping for every Forwarding Equivalence Class (FEC) it has, just as it would to a direct neighbor. `r1` keeps them in its Label Information Base (LIB) under peer `10.255.0.4`. There, IS-IS's RLFA code can look up "`r4`'s label for 192.168.2.0/24".

<details class="deeper"><summary>Going deeper: the targeted Hello's fields, and who opens the session</summary>

A targeted Hello is the same LDP Hello message as a link Hello, in the same Common Hello Parameters type-length-value (TLV) field, with two flag bits doing the work (RFC 5036 §3.5.2):

- **T (Targeted)**: `1` means this Hello is targeted, `0` a link Hello.
- **R (Request)**: `1` "requests the receiver to send periodic Targeted Hellos to the source of this Hello". A receiver that isn't configured for it "ignores the request".
- **Hold Time**: how long the sender keeps the adjacency without hearing a Hello. Each side proposes one, and "the hold time used is the minimum" of the two. RFC 5036 §3.5.2.1 recommends sending Hellos at most every third of the hold time.

Whether a router answers at all is local policy: a targeted Hello is "acceptable" if the router is configured to accept targeted Hellos, or is itself configured to send them to that source (§3.5.2.1). Otherwise it ignores it, silently: no error goes back. That is why `r1` shows `(no adjacencies)` and nothing else.

Once both sides hear each other, one of them opens the TCP connection. RFC 5036 §2.5.2 settles which by comparing the two transport addresses "as unsigned integers": the higher one plays the **active** role and connects, the other listens on port 646. Between `r1` (10.255.0.1) and `r4` (10.255.0.4), `r4` connects.

</details>

<details class="deeper"><summary>Going deeper: what Remote LFA still can't do</summary>

- **Node protection.** The repair above protects against the *link* failing. If `r2` itself dies, the tunnel to `r4` still forwards towards `r2`, and the traffic is lost. For destinations behind `r2` nothing can help. For destinations *through* `r2`, a node-protecting PQ node is needed, defined separately in RFC 8102.
- **No PQ node at all.** In some topologies P-space and Q-space don't overlap: the router `r1` can reach safely is still too close to `r1` to forward towards `r2` safely. Remote LFA then has nothing to offer. Topology-Independent Loop-Free Alternate (TI-LFA) closes that gap by using segment routing to steer the packet through a chosen *path*, not just to a single PQ node (`srmpls-ti-lfa-ti-lfa-basics`). RFC 9855, published in October 2025, guarantees a repair in any two-connected network, one that no single failure can split, and needs no targeted LDP sessions ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)).
- **Post-convergence path.** The repair path is whatever P-space and Q-space allow, not necessarily the path the network will settle on after SPF. Traffic can move twice: onto the repair, then onto the final path. TI-LFA picks the post-convergence path deliberately.

</details>

## Part 1 — Turn on Remote LFA

**Predict.** Concepts found the PQ node, `r4`. Will `r1` have a backup for 192.168.2.0/24 right after Task 1, before anything else changes? If not, what is still missing, and on which router?

**Task 1.** On `r1`, enable Remote LFA for Level 2 on `eth1`, with an LDP tunnel to the PQ node. FRR runs it only where classic LFA is enabled too, which the previous lab did.

```on:r1
configure terminal
interface eth1
 isis fast-reroute remote-lfa tunnel mpls-ldp level-2
exit
end
```

Look at what LDP is now doing:

```on:r1
show mpls ldp discovery detail
```

```text
Discovery Sources:
  Interfaces:
    eth1:
      LSR Id: 10.255.0.2:0
    ...
  Targeted Hellos:
    10.255.0.1 -> 10.255.0.4: (no adjacencies)
```

`r1` is sending them. A capture on `r1` shows one every 5 seconds, and shows something surprising about the path they take:

```bash on:r1
tcpdump -ni eth1 -vv "mpls and udp port 646"
```

```text
18:13:33.962879 MPLS (label 22, tc 0, [S], ttl 64)
	IP (tos 0xc0, ttl 64, id 12405, offset 0, flags [DF], proto UDP (17), length 70)
    10.255.0.1.646 > 10.255.0.4.646: [udp sum ok]
	LDP, Label-Space-ID: 10.255.0.1:0, pdu-length: 38
	  Hello Message (0x0100), length: 28, Message ID: 0x0000008f, Flags: [ignore if unknown]
	    Common Hello Parameters TLV (0x0400), length: 4, Flags: [ignore and don't forward if unknown]
	      Hold Time: 45s, Flags: [Targeted Hello, Request for targeted Hellos]
	    IPv4 Transport Address TLV (0x0401), length: 4, Flags: [ignore and don't forward if unknown]
	      IPv4 Transport Address: 10.255.0.1
18:13:38.976758 MPLS (label 22, tc 0, [S], ttl 64)
	IP (tos 0xc0, ttl 64, id 12614, offset 0, flags [DF], proto UDP (17), length 70)
    10.255.0.1.646 > 10.255.0.4.646: [udp sum ok]
```

(Shortened.) Read it from the top:

- **`MPLS (label 22 …)`, captured on `eth1`.** The Hello is an ordinary IP packet to `r4`'s loopback, so it follows `r1`'s ordinary route to 10.255.0.4. That route has two equal next hops, because `r4` is 30 away both ways round the ring: `ip route show 10.255.0.4` on `r1` lists `via 10.0.6.0 dev eth2` and `via 10.0.1.1 dev eth1`. The kernel's hash put this flow on `eth1`, the very link the tunnel is meant to protect. Label 22 is `r2`'s LDP label for 10.255.0.4/32 in this run.
- **The hash can as well pick `eth2`.** In another run the Hellos left on `eth2` with `r6`'s label 23, and `eth1` showed none. If your capture on `eth1` stays empty, run it on `eth2`. A plain `udp port 646` filter misses these packets: the label sits in front of the IP header, which is why the filter starts with `mpls`.
- **`Hold Time: 45s`** and the two flags **Targeted Hello** and **Request for targeted Hellos**: the T and R bits described above.
- **5 seconds apart** (`18:13:33.96`, `18:13:38.98`): a third of the hold time or less, as RFC 5036 recommends.

Does it matter that the session rides the protected link? Not for the repair. The backup is already computed, with its labels, when the link fails. The next SPF then reroutes the session's Hellos and TCP segments. This lab delays SPF by 2 seconds, well inside the 45-second hold time.

```show
title: "Task 1 as measured: r1 asks, r4 ignores"
text: Simulated from this lab's capture and log. Only r1 and r4 take part; the routers between just forward labeled packets.
simulate:
  - caption: "IS-IS on r1 runs its extra SPFs for a failure of eth1, finds 10.255.0.4 in both sets, and registers 192.168.2.0/24@10.255.0.4 with LDP."
    ports: {r4:eth1: {text: "PQ node", tone: ok}}
  - caption: "LDP on r1 starts targeted Hellos to 10.255.0.4. Its route to r4 is an equal-cost pair, and this flow hashed onto eth1, so the Hello leaves with r2's label 22 for r4's loopback."
    send:
      - {path: [r1, r2, r3, r4], label: "targeted Hello · label 22", color: "#1c7ed6", pdu: {proto: MPLS + LDP Hello, label: "22", source address: 10.255.0.1, destination: 10.255.0.4, port: UDP 646, flags: "T=1, R=1", hold time: 45 s}, tag: [label, flags]}
  - caption: "r4 is not configured to accept targeted Hellos, so the Hello is not acceptable and r4 ignores it. Nothing goes back."
    send:
      - {path: [r1, r2, r3, r4], label: "targeted Hello", color: "#1c7ed6", drop: "ignored"}
  - caption: "r1 repeats every 5 seconds. With no session, it has no label from r4 for 192.168.2.0/24, so IS-IS installs no backup."
    ports: {r1:eth1: {text: "no backup", tone: warn}}
```

```on:r1
show ip route 192.168.2.0/24
```

```text
Routing entry for 192.168.2.0/24
  Known via "isis", distance 115, metric 20, best
  * 10.0.1.1, via eth1, label implicit-null, weight 1
```

### What happened

`r1` picked `r4` and started sending targeted hellos to 10.255.0.4, but `r4` doesn't answer: `(no adjacencies)`. With IS-IS's LFA debugging on (`debug isis lfa`), `r1`'s log said what it was doing:

```text
ISIS-LFA: computing remote LFAs for r2.0's failure (link protection)
ISIS-LFA: found PQ node: 10.255.0.4
ISIS-LFA: registering RLFA 192.168.2.0/24@10.255.0.4 with LDP
```

The RLFA is registered, but LDP has no label from `r4` for 192.168.2.0/24, so IS-IS can't build the repair path. The route still has one next hop and no `b` line, and `show isis fast-reroute summary level-2` still counts 0 under Remote LFA.

This is worth remembering outside the lab. The computation succeeded, the configuration on the PLR is complete, and yet nothing is protected. RFC 7490 warns about it: until the targeted session is up and the label has arrived, there is no protection, and the router should tell the operator so ([RFC 7490 §8](https://www.rfc-editor.org/rfc/rfc7490.html#section-8)). A failed repair is silent until the day the fiber breaks, so check the installed backup, not the configuration.

```quiz
question: "Why is r4, and not r5, the PQ node for r1's link to r2?"
choices:
  - text: "r5 is not in r1's extended P-space"
    why: "r5 is: r6 reaches it in 10 without the broken link."
  - text: "r5's shortest path to r2 can run through r1 and the broken link, so r5 is not in the Q-space"
    correct: true
    why: "r5 reaches r2 in 30 both ways; one of the equal paths uses r1–r2, so a packet released at r5 might go straight back towards the failure."
  - text: "The PQ node must be exactly opposite the PLR on the ring"
    why: "That is how it worked out on this six-router ring with equal metrics, not a rule; the sets decide."
```

## Part 2 — Let r4 accept the session

**Predict.** Once the targeted session is up, how many labels will `r1` push on a packet for 192.168.2.10 when it uses the backup, and whose label is each?

**Task 2.** On `r4`, the PQ node, accept targeted LDP hellos.

```on:r4
configure terminal
mpls ldp
 address-family ipv4
  discovery targeted-hello accept
 exit-address-family
exit
end
```

Wait a few seconds, then look on `r1` again:

```on:r1
show mpls ldp neighbor
```

```text
AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.2      OPERATIONAL 10.255.0.2      00:00:50
ipv4 10.255.0.4      OPERATIONAL 10.255.0.4      00:00:48
ipv4 10.255.0.6      OPERATIONAL 10.255.0.6      00:09:50
```

The session came up quickly. In our run:

- `r4` accepted at 18:15:01, and `r1`'s next Hello left at 18:15:04.123.
- 1 millisecond later `r1` was answering `r4`'s TCP connection (`r1`'s `SYN-ACK` at 18:15:04.124, source port 646). `r4`, with the higher transport address, opened it.
- Within another 3 milliseconds both sides had sent their label mappings. 2 seconds after the accept, `r1`'s backup route was in place.

The card below steps through that exchange. `r4` lists the new adjacency next to its two link ones:

```on:r4
show mpls ldp discovery
```

```text
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.1      Targeted 10.255.0.1             45
ipv4 10.255.0.3      Link     eth1                   15
ipv4 10.255.0.5      Link     eth2                   15
```

```show
title: "The targeted LDP session between r1 and its PQ node r4"
text: Simulated. The hellos travel as normal IP packets round the ring; only r1 and r4 take part. They are drawn through r6 and r5, but both ways round cost the same, so yours may go through r2 and r3.
simulate:
  - caption: Remote LFA on r1 registers the PQ node with LDP. r1 starts sending targeted hellos, UDP port 646, source 10.255.0.1, destination 10.255.0.4.
    send:
      - {path: [r1, r6, r5, r4], label: "targeted Hello", color: "#1c7ed6", pdu: {proto: LDP targeted Hello, source address: 10.255.0.1, destination: 10.255.0.4, port: UDP 646, T bit: "1 (targeted)", hold time: 45 s}}
  - caption: Without `discovery targeted-hello accept`, r4 ignores them. r1 shows "(no adjacencies)" for 10.255.0.4 and has no label from r4, so no backup can be built.
    send:
      - {path: [r1, r6, r5, r4], label: "targeted Hello", color: "#1c7ed6", drop: "not accepted"}
  - caption: Once r4 accepts targeted hellos, it answers, and the two open an LDP session over TCP port 646, loopback to loopback.
    send:
      - {path: [r4, r5, r6, r1], label: "targeted Hello", color: "#1c7ed6", pdu: {proto: LDP targeted Hello, source address: 10.255.0.4, destination: 10.255.0.1, port: UDP 646, hold time: 45 s}}
      - {path: [r1, r6, r5, r4], label: "TCP 646: Init", color: "#1c7ed6", pdu: {proto: LDP Initialization, source address: 10.255.0.1, destination: 10.255.0.4, port: TCP 646, LSR ID: "10.255.0.4:0"}}
  - caption: r4 sends its label mappings, among them label 26 for 192.168.2.0/24. r1 now has everything for the backup.
    send:
      - {path: [r4, r5, r6, r1], label: "Label Mapping 192.168.2.0/24 → 26", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, LSR ID: "10.255.0.4:0", FEC: 192.168.2.0/24, label: 26}, tag: [FEC, label]}
```

```show
title: "Task 2 as captured on r4: the targeted session, twice"
text: "A real run: tcpdump on r4's two links while Task 2 went in. Only the LDP messages between r1 and r4 are drawn; they crossed the ring through r6 and r5."
scene:
  type: ladder
  parties: [{r1: "r1 (10.255.0.1)"}, {r4: "r4 (10.255.0.4)"}]
  from: "mpls-isis-rlfa-remote-lfa, tcpdump -v on r4 eth1 and eth2, port 646, Task 2"
simplifies: "TCP handshakes and ACKs are one arrow each; of about 26 Label Mappings each way only 192.168.2.0/24 is shown. Times are from one run."
simulate:
  - caption: "Before Task 2: every 5 seconds r1 sends a targeted Hello, unicast to 10.255.0.4 on UDP 646, with two flags set: Targeted, and Request for targeted Hellos. r4 does not accept targeted Hellos yet, so nothing comes back."
    send:
      - {from: r1, to: r4, label: "Hello (T, R): no answer", color: "#868e96", pdu: {proto: LDP Hello, source address: 10.255.0.1, destination: 10.255.0.4, hold time: 45 s, flags: "Targeted, Request"}, tag: [flags]}
  - caption: "Task 2 is in. r1's next Hello is answered: r4 sends targeted Hellos back (flag Targeted only, since r4 is accepting, not asking)."
    send:
      - {from: r1, to: r4, label: "targeted Hello (T, R)", color: "#1c7ed6"}
      - {from: r4, to: r1, label: "targeted Hello (T)", at: 0.4, color: "#1c7ed6", pdu: {proto: LDP Hello, source address: 10.255.0.4, destination: 10.255.0.1, hold time: 45 s, flags: "Targeted"}, tag: [flags]}
  - caption: "Within a millisecond r4, the higher address, opens TCP from port 55191 to r1's port 646. Initialization, KeepAlive and Address messages follow both ways."
    send:
      - {from: r4, to: r1, label: "TCP 55191 → 646, Init", color: "#2b8a3e"}
      - {from: r1, to: r4, label: "Init, KeepAlive, Address", at: 0.4, color: "#2b8a3e"}
  - caption: "Both send their Label Mappings. Among r4's: 192.168.2.0/24 → label 26."
    send:
      - {from: r4, to: r1, label: "192.168.2.0/24 → 26 (Mapping)", color: "#e8590c", pdu: {proto: LDP Label Mapping, LDP ID: "10.255.0.4:0", FEC: 192.168.2.0/24, label: 26}, tag: [FEC, label]}
  - caption: "0.29 seconds later r1 ends this first session: a Notification with status 0x0a (Shutdown, RFC 5036 §3.9), then TCP FIN. Its next Hello has only the Targeted flag."
    send:
      - {from: r1, to: r4, label: "Notification: Shutdown", color: "#c92a2a", pdu: {proto: LDP Notification, LDP ID: "10.255.0.1:0", status: "0x0a (Shutdown)"}, tag: [status]}
  - caption: "5 seconds later r1 asks again (T, R), and the same exchange runs, this time from r4's port 48437. This session stays up, and r1's LIB keeps label 26 from 10.255.0.4 for 192.168.2.0/24."
    send:
      - {from: r1, to: r4, label: "targeted Hello (T, R)", color: "#1c7ed6"}
      - {from: r4, to: r1, label: "TCP 48437 → 646, Init …", at: 0.4, color: "#2b8a3e"}
      - {from: r4, to: r1, label: "192.168.2.0/24 → 26 (Mapping)", at: 0.8, color: "#e8590c"}
    mark: {r1: {text: "26 from r4", tone: ok}}
```

```on:r1
show isis route level-2 backup
```

```text
IS-IS L2 IPv4 routing table:

 Prefix          Metric  Interface  Nexthop   Label(s)
 -------------------------------------------------------
 10.0.1.0/31     30      eth2       10.0.6.0  -
 10.0.2.0/31     50      eth2       10.0.6.0  23/17
 10.0.3.0/31     40      eth2       10.0.6.0  -
 10.255.0.2/32   60      eth2       10.0.6.0  23/21
 10.255.0.3/32   50      eth2       10.0.6.0  23/22
 192.168.2.0/24  60      eth2       10.0.6.0  23/26
```

FRR prints the IS-IS path table (`IS-IS paths to level-2 routers that speak IP`) above this routing table; the backup labels are in the routing table. Label numbers depend on the order in which LDP allocated them, so yours can differ. Another run gave `22/26` for 192.168.2.0/24, with `r6`'s Local Label for 10.255.0.4/32 at 22. To see where the two labels come from, compare LDP's bindings on `r6` and `r4`:

```on:r6
show mpls ldp binding 10.255.0.4/32
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 10.255.0.4/32        10.255.0.1      23          22                no
ipv4 10.255.0.4/32        10.255.0.5      23          23               yes
```

```on:r4
show mpls ldp binding 192.168.2.0/24
```

```text
AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.1      26          25                no
ipv4 192.168.2.0/24       10.255.0.3      26          26               yes
ipv4 192.168.2.0/24       10.255.0.5      26          26                no
```

### What happened

The targeted session to 10.255.0.4 is OPERATIONAL next to the two link sessions, and `r1` now has a backup for every route beyond the broken link, with a two-label stack. For 192.168.2.0/24 the stack is `23/26`, outer label first:

- **23** is `r6`'s label for `r4`'s loopback (`r6`'s Local Label for 10.255.0.4/32). It carries the packet round the ring to `r4`. `r6` swaps it to 23, `r5`'s label, and `r5`, the penultimate hop to `r4`, pops it.
- **26** is `r4`'s own label for 192.168.2.0/24, learned only over the targeted session (`r4`'s Local Label). `r4` receives the packet with 26 on top and switches it the normal way: swap to `r3`'s label (also 26), and `r3`, the penultimate hop to `r2`, pops it.

The backup also covers 10.255.0.2/32, 10.255.0.3/32 and 10.0.2.0/31, all through the same PQ node with different inner labels. The two links that classic LFA already protected keep their single-hop backups with no labels. `show isis fast-reroute summary level-2` agrees: the Unprotected row fell from 9 to 2, and Protection coverage rose from 25% to 83.33%.

Taking the accept away works just as fast. With `no discovery targeted-hello accept` on `r4`, the session to 10.255.0.4 was gone from `r1`'s `show mpls ldp neighbor` within 5 seconds, and with it every Remote LFA backup.

```show
title: "The repair path: one echo request after the r1–r2 link fails"
text: Simulated, then live. For the live view, start the Probe test, pull the r1–r2 cable, and watch r1's eth2 (bring the link back up afterwards).
live: {link: "r1:eth2", filter: "mpls", color: "#e8590c"}
start:
  ports:
    r1:eth1: {text: "primary", tone: ok}
    r1:eth2: {text: "backup 23/26", tone: info}
simulate:
  - caption: The r1–r2 link fails. r1 doesn't wait for SPF; it switches 192.168.2.0/24 to its pre-computed backup at once.
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "down", tone: bad}, r1:eth2: {text: "repair", tone: warn}}
  - caption: "h1's echo request arrives at r1, source 192.168.1.10, destination 192.168.2.10. r1 pushes two labels, 26 (r4's label for 192.168.2.0/24) and on top 23 (r6's label for r4's loopback), and sends it out eth2."
    send:
      - {from: h1, to: r1, label: "IP", color: "#e8590c"}
      - {from: r1, to: r6, label: "[23|26] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "23, TTL 63", inner label: "26, S=1, TTL 63", source address: 192.168.1.10, destination: 192.168.2.10}, tag: [outer label, inner label]}
  - caption: r6 switches on the outer label only. Its entry for 23 says "swap to 23, out to r5". The IP destination, whose route at r6 still points back at r1, is never looked at.
    send:
      - {from: r6, to: r5, label: "[23|26] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, outer label: "23 (r5's for r4)", inner label: "26, S=1", destination: 192.168.2.10}, new: [outer label]}
  - caption: r5 is the penultimate hop to r4, which advertised implicit null for its loopback, so r5 pops the outer label.
    send:
      - {from: r5, to: r4, label: "[26] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, inner label: "26, S=1", popped: "23 (PHP at r5)", destination: 192.168.2.10}, new: [popped]}
  - caption: r4 is the PQ node. Its own label 26 means 192.168.2.0/24, so it swaps it to r3's label and forwards on its normal shortest path, away from r1.
    send:
      - {from: r4, to: r3, label: "[26] IP", color: "#e8590c", pdu: {proto: MPLS + IPv4, label: "26 (r3's), S=1", destination: 192.168.2.10}}
  - caption: r3, the penultimate hop to r2, pops the last label, and r2 delivers the plain IP packet to h2. The tunnel ended at r4; ordinary forwarding did the rest.
    send:
      - {from: r3, to: r2, label: "IP", color: "#e8590c", pdu: {proto: IPv4, popped: "26 (PHP at r3)", destination: 192.168.2.10}}
      - {from: r2, to: h2, label: "IP", color: "#e8590c"}
```

```figure
type: stack
title: "The echo request on the repair path, hop by hop"
layers:
  - {name: Ethernet, bytes: 14}
  - {name: "Outer label (to PQ node)", bytes: 4}
  - {name: "Inner label (PQ node's label)", bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "h1 → r1", values: {Ethernet: "h1 → r1"}, drop: ["Outer label (to PQ node)", "Inner label (PQ node's label)"]}
  - {at: "r1 → r6", values: {Ethernet: "r1 → r6", "Outer label (to PQ node)": "23", "Inner label (PQ node's label)": "26"}}
  - {at: "r6 → r5", values: {Ethernet: "r6 → r5", "Outer label (to PQ node)": "23", "Inner label (PQ node's label)": "26"}}
  - {at: "r5 → r4", values: {Ethernet: "r5 → r4", "Inner label (PQ node's label)": "26"}, drop: ["Outer label (to PQ node)"]}
  - {at: "r4 → r3", values: {Ethernet: "r4 → r3", "Inner label (PQ node's label)": "26"}, drop: ["Outer label (to PQ node)"]}
  - {at: "r3 → r2", values: {Ethernet: "r3 → r2"}, drop: ["Outer label (to PQ node)", "Inner label (PQ node's label)"]}
```

```quiz
question: "On r1's repair path for 192.168.2.0/24, the stack in the run shown above is 23/26. What does r6 do with label 26?"
choices:
  - text: "It swaps 26 for its own label for 192.168.2.0/24"
    why: "r6 only looks at the top label, 23. Label 26 is r4's label and means nothing to r6."
  - text: "Nothing; it is under the top label and r6 never reads it"
    correct: true
    why: "Label switching works on the top of the stack only. r6 swaps 23 and passes 26 on untouched."
  - text: "It pops it, because it is the penultimate hop"
    why: "r6 is two hops from r4. The penultimate hop to r4 is r5, and it pops the outer label, 23, not 26."
```

```quiz
question: "Why does the Remote LFA tunnel need a targeted LDP session at all?"
choices:
  - text: "To carry the protected traffic between r1 and r4"
    why: "LDP never carries traffic; it only distributes labels. The traffic rides labels on the normal ring links."
  - text: "So r1 learns r4's label for the protected destination, which only a direct LDP peer advertises to it"
    correct: true
    why: "LDP neighbors only exchange their own bindings. r1 is not r4's link neighbor, so it needs a session to learn r4's label 26 for 192.168.2.0/24."
  - text: "So r4 knows r1 has a failure"
    why: "r4 learns nothing about the failure from the session; the repair works precisely because nobody else needs to know."
```

## Security lens

- `discovery targeted-hello accept` lets any router that can send unicast UDP to the loopback start an LDP session, and LDP sessions hand over the whole label table.
- What can go wrong: a rogue or misconfigured device inside the core opens a session, learns every label, or floods the router with sessions. RFC 5036 itself rates this risk higher for targeted Hellos than for link Hellos, since they can come from far away ([RFC 5036 §5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-5.3)).
- Notice it: `show mpls ldp discovery` lists every targeted hello source; `show mpls ldp neighbor` lists sessions you didn't expect.
- Stop it: restrict the accept to known PLR loopbacks (`discovery targeted-hello accept from <access-list>`). Use LDP TCP authentication with a key (`neighbor <address> password …`, a test value in a lab). And filter UDP and TCP port 646 from outside the core at the edge.

## Summary

- Remote LFA tunnels a packet past the neighbors that would send it back, to a router whose own shortest path to the destination avoids the failed link.
- That router, the PQ node, must pass two tests: the repairing router can reach it without the link (P-space), and it reaches the far end without the link (Q-space).
- The extended P-space counts what the repairing router's neighbors can reach. On this ring, only that extension makes a PQ node available.
- The repair packet carries two labels. The outer one takes it to the PQ node, and the inner one is the PQ node's own label for the destination.
- The repairing router learns the inner label over a targeted LDP session, which the PQ node must be configured to accept.
- You turned Remote LFA on at r1, and nothing was protected until r4 accepted the session. Check the installed backup, not only the configuration.
- With the session up, r1 had a two-label backup for h2's network, and coverage rose from 25% to 83.33%.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Repair tunnel | The labeled path that carries a packet from the PLR to the PQ node | Send it far enough, then let normal routing finish |
| P-space | The routers the PLR reaches on its shortest paths without using the protected link | P-space: where r1 can get to without the link |
| Extended P-space | The union of the P-spaces of the PLR's neighbors | P-space: where r1 can get to without the link |
| Q-space | The routers whose shortest path to the far end of the link doesn't use the link | Q-space: who reaches r2 without the link |
| PQ node | A router in both sets, so it can be the tail end of the repair tunnel | The PQ node |
| Targeted LDP session | An LDP session between routers that aren't neighbors, started with unicast Hellos | Targeted LDP: asking the PQ node for its label |
| Outer label | The label that carries the repair packet to the PQ node | Targeted LDP: asking the PQ node for its label |
| Inner label | The PQ node's own label for the destination | Targeted LDP: asking the PQ node for its label |
| Reverse SPF | A tree of shortest paths toward a router, used to compute the Q-space | The PQ node |

## Verify

```console
labctl check mpls-isis-rlfa-remote-lfa
```

## Further consideration

1. Raise the metric of the `r4–r5` link to 20 in your head. Recompute r1's extended P-space and the Q-space. Is there still a PQ node?
2. If `r3`, not `r4`, had been the PQ node, r1's repair packets would have passed `r4` on the way. Why does that not matter to the outer label?
3. Every protected link needs a targeted session to its PQ node. How many targeted sessions would a ring of 20 routers carry if every link is protected in both directions?

## Reference

- [RFC 8102](https://www.rfc-editor.org/rfc/rfc8102.html): Remote-LFA node protection and manageability (Going deeper: what Remote LFA still can't do)
- [RFC 7490](https://www.rfc-editor.org/rfc/rfc7490.html): Remote Loop-Free Alternate (LFA) Fast Reroute, §2 (the PQ node), §4.2 (the tunnel and its two labels), §5.2.1.1 to §5.2.1.3 (P-space, extended P-space, Q-space), §8 (no protection before the session is up), §9.4 (measured coverage), §1 (why rings need it) and §11 (history) (Introduction, Concepts, Part 1); [§5.2.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.2), selecting the repair tunnel endpoint, closest PQ node (Going deeper)
- [RFC 5036 §2.4.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.4.2): LDP extended discovery with targeted hellos (Concepts, Part 2)
- [RFC 5286](https://www.rfc-editor.org/rfc/rfc5286.html): Basic Specification for IP Fast Reroute: Loop-Free Alternates, September 2008 (Introduction)
- [RFC 5036 §3.5.2 and §3.5.2.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.2): Hello T and R bits, hold time defaults 15/45 s and the minimum rule, acceptable targeted Hellos, Hello interval at most a third of the hold time (Concepts, Part 1)
- [RFC 5036 §2.5.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.2): the higher transport address plays the active role (Going deeper, Part 2)
- [RFC 5036 §5.3](https://www.rfc-editor.org/rfc/rfc5036.html#section-5.3): denial of service through Extended Hellos (Security lens)
- [RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1): TI-LFA, October 2025, coverage and no targeted LDP sessions (Going deeper: what Remote LFA still can't do)
- Live output from this lab (FRR 10.4): targeted Hello capture on `r1`'s `eth1`, `r1`'s equal-cost route to 10.255.0.4, the session bring-up and teardown timing, `r4`'s discovery table
- [FRR IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis fast-reroute remote-lfa tunnel mpls-ldp`, `show isis route backup` (Part 1)
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `discovery targeted-hello accept` (Part 2)
