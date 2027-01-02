# Keeping an LDP session through a link failure

## Introduction

**Where the series stands.** `mpls-isis-rlfa-lfa-gap` told the fast reroute story, and the labs since gave both ends of the `r1–r2` link a Remote Loop-Free Alternate (RLFA) repair. When the fiber is cut, packets switch at once onto Multiprotocol Label Switching (MPLS) tunnels round the ring, and Intermediate System to Intermediate System (IS-IS) converges two seconds later.

**The problem this lab takes on.** The Label Distribution Protocol (LDP) session between `r1` and `r2` is a separate thing from the packets. LDP finds its neighbors with Hellos and exchanges labels over a Transmission Control Protocol (TCP) session, and it closes that session when the last Hello adjacency to the peer is gone ([Request for Comments (RFC) 5036 §2.5.5](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.5)). A closed session means its labels are deleted, and when the link comes back they all have to be learned again.

**Where the fix comes from.** Session protection adds no new protocol. It uses a rule already in the LDP specification: one session can be backed by several Hello adjacencies at once. The RFC's own example is two routers joined by parallel links, where losing one link shouldn't cost the labels (RFC 5036 §2.5.5). Commercial routers package the idea as one command, `session protection` on Cisco's service-provider Internetwork Operating System, IOS XR, and `session-protection` on Juniper Junos; in FRRouting (FRR) you build it by hand, as this lab does. LDP's own story is in `mpls-reading-mpls-and-ldp`.

**Where this lab fits.** This is the last of four labs in the RLFA series of the MPLS module. You watch an unprotected session drop during a cut, then keep it up with a targeted Hello over the long way round the ring. A related fix, synchronization between LDP and the Interior Gateway Protocol (IGP), works from the routing side; `mpls-ldp-ldp-igp-sync` teaches it.

## Before you start

- The earlier labs of this series: Remote Loop-Free Alternate (LFA) repair, its targeted sessions to the P-space and Q-space intersection (PQ) nodes, and the repair that both ends of the r1–r2 link now have.
- Label Distribution Protocol (LDP) basics: Hellos find a neighbor, a session carries the labels, and the label table keeps what each peer sent.

## Scenario

Both ends of the `r1–r2` link now have Remote Loop-Free Alternate (RLFA) protection. When the fiber is cut, packets switch at once onto the repair tunnels to `r4` and `r5`, the PQ nodes (the P-space and Q-space intersection). Intermediate System to Intermediate System (IS-IS) converges round the ring two seconds later.

What you haven't looked at yet is the Label Distribution Protocol (LDP) session between `r1` and `r2` itself. What happens to it during that same cut, and what does it cost when the link comes back? In this lab you find out, and then keep the session up through the cut.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `h1` | customer site | — | `eth1` 192.168.1.10/24 |
| `r1` | Point of Local Repair (PLR), protects `r1–r2` | 10.255.0.1 | `eth1` 10.0.1.0/31 (to `r2`), `eth2` 10.0.6.1/31 (to `r6`), `eth3` 192.168.1.1/24 |
| `r2` | PLR, protects `r2–r1` | 10.255.0.2 | `eth1` 10.0.1.1/31 (to `r1`), `eth2` 10.0.2.0/31 (to `r3`), `eth3` 192.168.2.1/24 |
| `r3` | ring router | 10.255.0.3 | `eth1` 10.0.2.1/31, `eth2` 10.0.3.0/31 |
| `r4` | ring router, `r1`'s PQ node | 10.255.0.4 | `eth1` 10.0.3.1/31, `eth2` 10.0.4.0/31 |
| `r5` | ring router, `r2`'s PQ node | 10.255.0.5 | `eth1` 10.0.4.1/31, `eth2` 10.0.5.0/31 |
| `r6` | ring router | 10.255.0.6 | `eth1` 10.0.5.1/31, `eth2` 10.0.6.0/31 |
| `h2` | customer site | — | `eth1` 192.168.2.10/24 |

Every ring link has IS-IS metric 10 and runs Multiprotocol Label Switching (MPLS) with LDP.

## Concepts for this lab

### One TCP session, one or more Hello adjacencies

LDP separates **finding a peer** from **exchanging labels**. Discovery uses Hellos on User Datagram Protocol (UDP) port 646 to build **Hello adjacencies**. The actual label exchange runs over a single Transmission Control Protocol (TCP) session on port 646, between the two routers' transport addresses (here, their loopbacks `10.255.0.1` and `10.255.0.2`).

Why two mechanisms? They answer different questions. A Hello says that a peer still intends to use a label space, and its hold timer is how LDP notices that it no longer does ([Request for Comments (RFC) 5036 §2.5.5](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.5)). The label exchange needs reliable, in-order delivery, so LDP runs it over TCP ([RFC 5036 §1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2)). The TCP session has its own KeepAlive timer on top, so LDP watches the neighbor and the session separately ([RFC 5036 §2.5.6](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.6)).

RFC 5036 defines two kinds of discovery:

- **Basic Discovery (RFC 5036 §2.4.1):** Link Hellos sent to the all-routers multicast address `224.0.0.2` on each LDP-enabled interface, with a default hold time of 15 seconds (§3.5.2). These only cross one link.
- **Extended Discovery (RFC 5036 §2.4.2):** Targeted Hellos sent unicast to a peer's loopback address, with a default hold time of 45 seconds. You already used these in the earlier labs for the RLFA sessions to `r4` and `r5`.

Here is the rule that makes session protection possible (RFC 5036 §2.5.5): **one LDP session can be backed by several Hello adjacencies at once. The session stays up as long as at least one Hello adjacency to that peer is alive.** A router only sends a Notification message and closes the TCP connection when the *last* Hello adjacency for that peer disappears.

The RFC's own example is two routers joined by parallel links: one session, and one adjacency for each link, so losing a single link shouldn't cost the labels. And why close a session whose TCP connection still works? Because LDP reads silence as an answer: when the hold timer expires, it concludes that the peer no longer wishes to label switch on that link, or that the peer has failed (RFC 5036 §2.5.5).

The lesson's own reasoning: that is sensible for a direct neighbor, and less sensible here, where the neighbor is healthy and only the cable is gone. A targeted Hello keeps an adjacency alive that doesn't depend on that cable.

```mermaid
flowchart LR
  subgraph Adjacencies["Hello adjacencies on r1 for 10.255.0.2"]
    L["Link Hello · eth1<br/>224.0.0.2 · hold 15 s"]
    T["Targeted Hello · 10.255.0.2<br/>unicast via ring · hold 45 s"]
  end
  L --> S["One TCP session<br/>10.255.0.1:646 ↔ 10.255.0.2<br/>keeps LIB bindings alive"]
  T --> S
```

Think of two people on a phone call (the TCP session) who check in by waving across the street (Link Hello) and also by text message (Targeted Hello). If a truck blocks the street, the waving stops. But as long as the texts still arrive, nobody hangs up the phone. (The analogy stops there: in LDP, if every check-in stops, the call is hung up on purpose.)

### Why losing the session hurts on recovery

If the `r1–r2` session closes, `r1` deletes every label binding `r2` ever advertised from its Label Information Base (LIB). When the link comes back, IS-IS restores the `r1–r2` shortest path right away, but `r1` has no labels from `r2` yet. LDP has to rediscover `r2`, open a new TCP session, negotiate capabilities, and re-learn every Forwarding Equivalence Class (FEC) binding: 32 messages on this tiny ring, thousands in a real core. Until those labels arrive, MPLS forwarding over the restored link can blackhole traffic.

The cause is that the two protocols don't wait for each other. LDP follows the paths of the Interior Gateway Protocol (IGP), but nothing tells the IGP whether LDP is ready on a link. RFC 5443 describes the problem and treats it from the IGP side. The IGP advertises the link with maximum cost until LDP is operational on it, so traffic stays away for a while ([RFC 5443 §2](https://www.rfc-editor.org/rfc/rfc5443.html#section-2)).

That is LDP-IGP synchronization. Session protection works from the other side: it leaves the link attractive and makes sure the labels never went away. In the lesson's own comparison, the first hides the gap and the second shortens it, and a network can use both.

### Keeping the bindings: Liberal Label Retention

A targeted Hello adjacency between `r1` and `r2` can keep their TCP session alive over the long way round the ring (`r1–r6–r5–r4–r3–r2`) while `eth1` is down. But what happens to `r2`'s labels while `r1` is actually forwarding via `r6`?

The answer is **Liberal Label Retention** (RFC 5036 §2.6.2). It is the mode used by FRRouting (FRR), the routing software on these Label Switching Routers (LSRs). A router keeps every label binding received from every operational peer in its LIB, even when that peer is *not* the current IGP next hop. In `show mpls ldp binding`, those standby bindings stay in the table marked `In Use: no`. The moment `eth1` returns and IS-IS points back at `r2`, `r1` flips `In Use` to `yes`, with no LDP reconvergence at all.

The alternative, conservative retention, keeps only the labels from the current next hop. It made sense for Asynchronous Transfer Mode (ATM) switches used as label switches, which had room for few labels. The cost shows up when routing changes: a new label must be obtained before labeled packets can flow again. Liberal retention trades memory for time. The router distributes and stores many labels it may never use, and can react to a change at once ([RFC 5036 §2.6.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2)). Fast reroute depends on the same trade: a backup next hop is only useful if its label is already in the table ([RFC 5286 §5](https://www.rfc-editor.org/rfc/rfc5286.html#section-5)).

### How FRR differs from Cisco and Juniper

FRR 10.4 has no single `session protection` command. Instead, you build the same RFC 5036 mechanism by hand. Configure a targeted LDP neighbor (`neighbor <peer-loopback> targeted`) on both ends of the link. (Or configure one end as `targeted` and the other with `discovery targeted-hello accept`.)

Commercial routers package this into one knob. Cisco's service-provider Internetwork Operating System, IOS XR, has `session protection`; Juniper Junos has `session-protection`. On IOS XR it is off by default.

Once enabled it covers all LDP peers, or the ones an access list names, and after link discovery is lost it lasts 24 hours unless you set another duration or the infinite keyword. Junos keeps the session up without any link Hellos, for an optional timeout you set, as long as the two routers keep Internet Protocol (IP) connectivity.

The knob hides a choice you make by hand here: which peers to protect. The lesson's own reasoning: each protected peer adds a targeted Hello stream between the two routers, sent whether or not a link ever fails, and the benefit grows with the number of labels that would have to be learned again.

<details class="deeper"><summary>Going deeper: link-down speed and the two withdrawn bindings</summary>

RFC 5036 §2.5.5 describes deleting a Hello adjacency when its hold timer expires (15 seconds for Link Hellos). On a real router, losing carrier on `eth1` doesn't wait 15 seconds: `zebra` notifies `ldpd` that the interface went down, and `ldpd` removes the link adjacency immediately. FRR's source keeps the two cases apart: when it removes the last adjacency, the Notification status is Shutdown if the interface was reset, and Hold Timer Expired if Hellos stopped coming.

When the session survives via targeted Hellos, `r1` and `r2` still exchange two small clean-up messages over the surviving TCP connection. One is an **Address Withdraw** for the downed `10.0.1.0/31` interface address; the other is a **Label Withdraw** for the `10.0.1.0/31` prefix itself. Every other binding (`10.255.0.2/32`, `192.168.2.0/24`, and the rest of the ring) stays untouched in the LIB.

</details>

## Part 1 — Watch an unprotected session drop

Before protecting anything, see what happens to the `r1–r2` LDP session when `eth1` fails today.

**Predict.** When you pull the `r1–r2` link down, will the LDP session to `10.255.0.2` stay up using the ring path, or disappear? And what will happen to its `Uptime` when you bring the link back up?

Check the baseline on `r1` first:

```on:r1
show mpls ldp discovery
show mpls ldp neighbor
show mpls ldp binding 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: |
    show mpls ldp discovery
    show mpls ldp neighbor
    show mpls ldp bindings 192.168.2.0 24
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-3/command_reference/b_173_9500_cr/mpls_commands.html
sros:
  cmd: |
    show router ldp discovery
    show router ldp session
    show router ldp bindings active prefixes prefix 192.168.2.0/24
  doc: https://documentation.nokia.com/html/0_add-h-f/93-0075-HTML/7750_SR_OS_MPLS_Guide/LDP-CLI-Show-CLI.html
```

```text
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.2      Link     eth1                   15
ipv4 10.255.0.4      Targeted 10.255.0.4             45
ipv4 10.255.0.6      Link     eth2                   15

AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.2      OPERATIONAL 10.255.0.2      00:00:49
ipv4 10.255.0.4      OPERATIONAL 10.255.0.4      00:00:10
ipv4 10.255.0.6      OPERATIONAL 10.255.0.6      00:00:49

AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.2      25          imp-null         yes
ipv4 192.168.2.0/24       10.255.0.4      25          26                no
ipv4 192.168.2.0/24       10.255.0.6      25          26                no
```

Notice the three `show mpls ldp discovery` lines: `10.255.0.2` has only a `Link` adjacency on `eth1`. Now take the `r1–r2` link down (right-click it and choose **Take link down**, or run `labctl link mpls-isis-rlfa-session-protection r1:eth1 down`), wait a few seconds, and run the same three commands on `r1`.

```text
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.6      Link     eth2                   15

AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.6      OPERATIONAL 10.255.0.6      00:01:31

AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.6      25          26               yes
```

Bring the `r1–r2` link back up (**Bring link up**, or `labctl link mpls-isis-rlfa-session-protection r1:eth1 up`), wait 10 seconds, and check `show mpls ldp neighbor` on `r1` again:

```text
AF   ID              State       Remote Address    Uptime
ipv4 10.255.0.2      OPERATIONAL 10.255.0.2      00:00:09
ipv4 10.255.0.4      OPERATIONAL 10.255.0.4      00:00:07
ipv4 10.255.0.6      OPERATIONAL 10.255.0.6      00:02:09
```

```show
title: "Unprotected failure: the r1–r2 session drops and flushes its labels"
text: Simulated. With only a link Hello adjacency on eth1, cutting r1–r2 ends the TCP session at once.
start:
  ports:
    r1:eth1: {text: "Link Hello", tone: ok}
    r2:eth1: {text: "Link Hello", tone: ok}
tables:
  "r1: LDP state for 10.255.0.2":
    columns: [item, state]
    rows:
      - [adjacencies, "Link (eth1)"]
      - [TCP session, "OPERATIONAL · 00:00:49"]
      - ["binding 192.168.2.0/24", "imp-null (In Use: yes)"]
simulate:
  - caption: "The r1–r2 link fails. r1 loses carrier on eth1 and immediately deletes its Link Hello adjacency to 10.255.0.2."
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "down", tone: bad}, r2:eth1: {text: "down", tone: bad}}
    tables: {"r1: LDP state for 10.255.0.2": {set: [[adjacencies, "none"]]}}
  - caption: "Because that was the last Hello adjacency for 10.255.0.2 (RFC 5036 §2.5.5), r1 tears down the TCP session and deletes every label binding learned from r2."
    tables: {"r1: LDP state for 10.255.0.2": {set: [[TCP session, "gone"], ["binding 192.168.2.0/24", "deleted"]]}}
  - caption: "When r1–r2 returns, Link Hellos (224.0.0.2) resume, a brand-new TCP connection opens, uptime resets to 00:00:00, and all 32 Label Mappings must be re-exchanged."
    links: {r1:eth1: up}
    ports: {r1:eth1: {text: "Link Hello", tone: ok}, r2:eth1: {text: "Link Hello", tone: ok}}
    send:
      - {from: r1, to: r2, label: "Link Hello 224.0.0.2", color: "#1c7ed6", pdu: {proto: LDP Link Hello, destination: 224.0.0.2, port: UDP 646, hold time: 15 s}, tag: [destination, hold time]}
      - {from: r2, to: r1, label: "new TCP 646 + 32 mappings", color: "#2b8a3e", pdu: {proto: LDP Label Mapping, LSR ID: "10.255.0.2:0", FEC: 192.168.2.0/24, label: imp-null}, tag: [FEC, label]}
    tables: {"r1: LDP state for 10.255.0.2": {set: [[adjacencies, "Link (eth1)"], [TCP session, "OPERATIONAL · 00:00:09"], ["binding 192.168.2.0/24", "imp-null (relearned)"]]}}
```

### What happened

`r1` could still reach `r2`'s loopback `10.255.0.2` round the ring via `r6`, yet LDP did not keep the session alive. `eth1` was the sole Hello adjacency to `10.255.0.2`. Losing `eth1` dropped the session immediately and wiped `10.255.0.2` from `show mpls ldp binding 192.168.2.0/24`. It also reset the session uptime: `00:00:09`, against `r6`'s uninterrupted `00:02:09`.

Notice that `10.255.0.4` also disappeared while `eth1` was down. Once `eth1` failed and IS-IS converged, `r1` no longer needed an RLFA tunnel for `eth1`, so it withdrew its targeted session to `r4`.

```quiz
question: "r1 still had an IP route to r2's loopback 10.255.0.2 round the ring while eth1 was down. Why did the LDP session to 10.255.0.2 still drop?"
choices:
  - text: "LDP TCP sessions only run over link-local interface addresses, never loopbacks"
    why: "The TCP session already ran between loopbacks 10.255.0.1 and 10.255.0.2; TCP itself could have rerouted round the ring."
  - text: "eth1 was the only Hello adjacency for 10.255.0.2, and RFC 5036 §2.5.5 closes the session when the last Hello adjacency is deleted"
    correct: true
    why: "An LDP session lives only as long as at least one Hello adjacency backs it. With no targeted adjacency, losing eth1 left zero adjacencies."
  - text: "IS-IS shut down ldpd when eth1 lost carrier"
    why: "ldpd kept running normally; its session to r6 stayed operational the whole time."
```

## Part 2 — Build session protection with targeted Hellos

Now give the `r1–r2` session a second Hello adjacency: a targeted one between `10.255.0.1` and `10.255.0.2`.

**Predict.** If you configure `neighbor 10.255.0.2 targeted` on `r1` alone, will the targeted adjacency come up right away? And once both sides are configured, will `r1` open a *second* TCP session to `r2`, or attach the new adjacency to the existing one?

**Task 1.** On `r1`, configure a targeted LDP neighbor to `r2`'s loopback (`10.255.0.2`).

```on:r1
configure terminal
mpls ldp
 address-family ipv4
  neighbor 10.255.0.2 targeted
 exit-address-family
exit
end
```

```vendors
ios-xr:
  cmd: |
    mpls ldp
     session protection
  doc: https://www.cisco.com/c/en/us/td/docs/routers/asr9000/software/26xx/mpls/configuration/guide/b-mpls-cg-asr9000-26xx.pdf
ios-xe:
  cmd: mpls ldp session protection
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m2.html
junos:
  cmd: |
    set protocols ldp interface lo0.0
    set protocols ldp session-protection
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/information-products/pathway-pages/ex9200/mpls.html
```

Check `show mpls ldp discovery detail` on `r1`:

```on:r1
show mpls ldp discovery detail
```

```text
  Targeted Hellos:
    10.255.0.1 -> 10.255.0.2: (no adjacencies)
    10.255.0.1 -> 10.255.0.4:
      LSR Id: 10.255.0.4:0
```

Just like in the Remote LFA lab, `r2` silently ignores targeted Hellos from peers it hasn't been configured to talk to (RFC 5036 §3.5.2.1). You could run `discovery targeted-hello accept` on `r2`, which accepts targeted Hellos from *any* router. Naming `r1` explicitly with `neighbor 10.255.0.1 targeted` is tighter: `r2` only answers `r1`.

**Task 2.** On `r2`, configure the matching targeted LDP neighbor to `r1`'s loopback (`10.255.0.1`).

```on:r2
configure terminal
mpls ldp
 address-family ipv4
  neighbor 10.255.0.1 targeted
 exit-address-family
exit
end
```

Wait a few seconds, then check both discovery and the neighbor detail on `r1`:

```on:r1
show mpls ldp discovery
show mpls ldp neighbor 10.255.0.2 detail
```

```text
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.2      Link     eth1                   15
ipv4 10.255.0.2      Targeted 10.255.0.2             45
ipv4 10.255.0.4      Targeted 10.255.0.4             45
ipv4 10.255.0.6      Link     eth2                   15

Peer LDP Identifier: 10.255.0.2:0
  TCP connection: 10.255.0.1:646 - 10.255.0.2:36809
  Session Holdtime: 180 secs; KeepAlive interval: 60 secs
  State: OPERATIONAL; Downstream-Unsolicited
  Up time: 00:00:52
  Messages sent/rcvd:
   - Label Mapping Messages: 32/32
  LDP Discovery Sources:
    IPv4:
      Interface: eth1
      Targeted Hello: 10.255.0.2
```

```show
title: "Task 1 and Task 2: a second Hello adjacency joins the existing session"
text: Simulated. Adding targeted Hellos does not open a second TCP connection or reset uptime.
start:
  ports:
    r1:eth1: {text: "Link Hello", tone: ok}
    r2:eth1: {text: "Link Hello", tone: ok}
tables:
  "r1: 10.255.0.2 session":
    columns: [field, value]
    rows:
      - [TCP connection, "10.255.0.1:646 - 10.255.0.2:36809"]
      - [discovery sources, "Interface: eth1"]
simulate:
  - caption: "Task 1: r1 starts sending unicast targeted Hellos (UDP 646, T=1, R=1, hold 45 s) to 10.255.0.2. Because r2 is not configured for targeted Hellos from r1, it ignores them."
    send:
      - {from: r1, to: r2, label: "targeted Hello", color: "#1c7ed6", drop: "ignored", pdu: {proto: LDP Targeted Hello, source: 10.255.0.1, destination: 10.255.0.2, flags: "T=1, R=1", hold time: 45 s}, tag: [destination, flags]}
  - caption: "Task 2: r2 adds neighbor 10.255.0.1 targeted and answers. Both routers now maintain a Targeted Hello adjacency alongside the Link Hello adjacency on eth1."
    send:
      - {from: r1, to: r2, label: "targeted Hello", color: "#1c7ed6"}
      - {from: r2, to: r1, label: "targeted Hello", color: "#2b8a3e", pdu: {proto: LDP Targeted Hello, source: 10.255.0.2, destination: 10.255.0.1, flags: "T=1, R=1", hold time: 45 s}, tag: [source, hold time]}
    tables: {"r1: 10.255.0.2 session": {set: [[discovery sources, "eth1 + Targeted 10.255.0.2"], [uptime, "00:00:52 (never reset)"]]}}
```

The same change in `r1`'s own output:

```show
title: "r1's view: one more Hello source, the same session"
text: Step through show mpls ldp discovery on r1 before Task 1 and after Task 2, then the session detail.
simplifies: "Output from one run (this README); the neighbor detail is trimmed to the lines that matter. The first output is from Part 1, before any cut."
scene: {type: terminal, host: "r1 (vtysh)", prompt: "#", from: "mpls-isis-rlfa-session-protection, show mpls ldp on r1 (this README)"}
simulate:
  - caption: "Before Task 1, r1 hears r2 (10.255.0.2) only by link Hellos on eth1, held for 15 seconds. The targeted line for 10.255.0.4 is the remote-LFA tunnel from the last lab."
    run:
      cmd: show mpls ldp discovery
      out: |
        AF   ID              Type     Source           Holdtime
        ipv4 10.255.0.2      Link     eth1                   15
        ipv4 10.255.0.4      Targeted 10.255.0.4             45
        ipv4 10.255.0.6      Link     eth2                   15
      hl: {"10.255.0.2      Link     eth1": info}
  - caption: "After Task 2, r2 answers r1's targeted Hellos. r2 now shows up twice: by link Hellos on eth1, and by targeted Hellos to its loopback, held for 45 seconds."
    run:
      cmd: show mpls ldp discovery
      out: |
        AF   ID              Type     Source           Holdtime
        ipv4 10.255.0.2      Link     eth1                   15
        ipv4 10.255.0.2      Targeted 10.255.0.2             45
        ipv4 10.255.0.4      Targeted 10.255.0.4             45
        ipv4 10.255.0.6      Link     eth2                   15
      hl: {"10.255.0.2      Targeted 10.255.0.2             45": ok}
  - caption: "Still one session: the same TCP connection (port 36809 on r2's side) and an uptime that never reset. Both Hello sources now keep it alive."
    run:
      cmd: show mpls ldp neighbor 10.255.0.2 detail
      out: |
        Peer LDP Identifier: 10.255.0.2:0
          TCP connection: 10.255.0.1:646 - 10.255.0.2:36809
          State: OPERATIONAL; Downstream-Unsolicited
          Up time: 00:00:52
          LDP Discovery Sources:
            IPv4:
              Interface: eth1
              Targeted Hello: 10.255.0.2
      hl: {"10.255.0.2:36809": ok, "Interface: eth1": info, "Targeted Hello: 10.255.0.2": ok}
```

### What happened

Look closely at `show mpls ldp neighbor 10.255.0.2 detail`:

- **`TCP connection: 10.255.0.1:646 - 10.255.0.2:36809`** and **`Up time: 00:00:52`**: the same TCP socket as before Task 1, and an uptime that never reset. Adding a targeted adjacency never starts a second session for the same peer label space (`10.255.0.2:0`).
- **`LDP Discovery Sources`** now lists two entries: `Interface: eth1` (holdtime 15 s) and `Targeted Hello: 10.255.0.2` (holdtime 45 s).

Note the port number `36809`, picked by the operating system for this connection. You will check it again after failing the link in Part 3.

```quiz
question: "After Task 2, r1 lists both Link and Targeted adjacencies for 10.255.0.2. How many LDP TCP sessions run between r1 and r2?"
choices:
  - text: "Two — one for the link adjacency and one for the targeted adjacency"
    why: "LDP uses one TCP session per peer label space (10.255.0.2:0). Multiple Hello adjacencies share that single session."
  - text: "One — both Hello adjacencies bind to the same existing TCP session"
    correct: true
    why: "RFC 5036 §2.5.5 maps one or more Hello adjacencies onto a single LDP session, so uptime and the TCP socket stay unchanged."
  - text: "None until eth1 fails, when the targeted session activates"
    why: "The targeted Hello adjacency is already active and exchanging Hellos every 5 seconds before any failure occurs."
```

## Part 3 — Fail the link again and watch it survive

Now repeat the exact same link cut from Part 1, with session protection in place.

**Predict.** While `r1–r2` is down for 20 seconds (longer than the 15-second link hold time), which interface will `r1`'s targeted Hellos to `10.255.0.2` leave on? Will `10.255.0.2` still appear in `show mpls ldp binding 192.168.2.0/24`, and what will its `In Use` column say?

**Try it.** Take `r1–r2` down (`labctl link mpls-isis-rlfa-session-protection r1:eth1 down`), wait 20 seconds, and inspect `r1`:

```on:r1
show mpls ldp discovery
show mpls ldp neighbor 10.255.0.2 detail
show mpls ldp binding 192.168.2.0/24
```

```text
AF   ID              Type     Source           Holdtime
ipv4 10.255.0.2      Targeted 10.255.0.2             45
ipv4 10.255.0.6      Link     eth2                   15

Peer LDP Identifier: 10.255.0.2:0
  TCP connection: 10.255.0.1:646 - 10.255.0.2:36809
  State: OPERATIONAL; Downstream-Unsolicited
  Up time: 00:01:18
  Messages sent/rcvd:
   - Address Withdraw Messages: 1/1
   - Label Withdraw Messages: 1/1
  LDP Discovery Sources:
    IPv4:
      Targeted Hello: 10.255.0.2

AF   Destination          Nexthop         Local Label Remote Label  In Use
ipv4 192.168.2.0/24       10.255.0.2      25          imp-null          no
ipv4 192.168.2.0/24       10.255.0.6      25          26               yes
```

While the link is still down, capture the targeted Hellos riding round the ring on `r1`'s `eth2`:

```bash on:r1
tcpdump -ni eth2 -c 2 -vv "mpls and udp port 646"
```

```text
03:37:33.067660 MPLS (label 21, tc 0, [S], ttl 64)
	IP (tos 0xc0, ttl 64, id 7487, offset 0, flags [DF], proto UDP (17), length 70)
    10.255.0.1.646 > 10.255.0.2.646: [udp sum ok]
	LDP, Label-Space-ID: 10.255.0.1:0, pdu-length: 38
	  Hello Message (0x0100), length: 28, Message ID: 0x0000028d, Flags: [ignore if unknown]
	    Common Hello Parameters TLV (0x0400), length: 4
	      Hold Time: 45s, Flags: [Targeted Hello, Request for targeted Hellos]
	    IPv4 Transport Address TLV (0x0401), length: 4
	      IPv4 Transport Address: 10.255.0.1
```

Now bring `r1–r2` back up (`labctl link mpls-isis-rlfa-session-protection r1:eth1 up`), wait 10 seconds, and run `show mpls ldp neighbor 10.255.0.2 detail` on `r1` once more:

```text
Peer LDP Identifier: 10.255.0.2:0
  TCP connection: 10.255.0.1:646 - 10.255.0.2:36809
  State: OPERATIONAL; Downstream-Unsolicited
  Up time: 00:01:46
  LDP Discovery Sources:
    IPv4:
      Interface: eth1
      Targeted Hello: 10.255.0.2
```

```show
title: "Targeted Hellos keep the session alive round the ring"
text: Simulated, then live. Take r1–r2 down and watch live on r1's eth2 as targeted Hellos to 10.255.0.2 reroute round the ring inside r6's MPLS label. Bring r1–r2 back up afterwards.
live: {link: "r1:eth2", filter: "mpls and udp port 646", color: "#1c7ed6"}
start:
  ports:
    r1:eth1: {text: "Link Hello", tone: ok}
    r2:eth1: {text: "Link Hello", tone: ok}
tables:
  "r1: 10.255.0.2 session":
    columns: [field, value]
    rows:
      - [TCP socket, "10.255.0.1:646 - 10.255.0.2:36809"]
      - [discovery sources, "eth1 + Targeted 10.255.0.2"]
      - ["binding 192.168.2.0/24", "imp-null (In Use: yes)"]
simulate:
  - caption: "r1–r2 fails. eth1's Link Hello adjacency is deleted immediately, but Targeted Hello 10.255.0.2 remains."
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: "down", tone: bad}, r2:eth1: {text: "down", tone: bad}}
    tables: {"r1: 10.255.0.2 session": {set: [[discovery sources, "Targeted 10.255.0.2 only"]]}}
  - caption: "After IS-IS converges, r1's targeted Hellos to 10.255.0.2 ride out eth2 wrapped in r6's label 21 for r2's loopback. The 45-second hold time easily spans the 2-second SPF delay."
    send:
      - {path: [r1, r6, r5, r4, r3, r2], label: "[21] Targeted Hello", color: "#1c7ed6", pdu: {proto: MPLS + LDP Targeted Hello, outer label: "21 (r6's for r2)", source: 10.255.0.1, destination: 10.255.0.2, hold time: 45 s}, tag: [outer label, destination]}
    tables: {"r1: 10.255.0.2 session": {set: [["binding 192.168.2.0/24", "imp-null (In Use: no — retained)"]]}}
  - caption: "r1–r2 returns. Link Hellos rejoin the same TCP socket (port 36809), uptime never reset, and r2's bindings are already in r1's LIB ready for forwarding."
    links: {r1:eth1: up}
    ports: {r1:eth1: {text: "Link Hello", tone: ok}, r2:eth1: {text: "Link Hello", tone: ok}}
    tables: {"r1: 10.255.0.2 session": {set: [[discovery sources, "eth1 + Targeted 10.255.0.2"], ["binding 192.168.2.0/24", "imp-null (In Use: yes)"]]}}
```

### What happened

Every piece of the mechanism showed up in the output:

- **Same TCP socket, continuous uptime:** `10.255.0.1:646 - 10.255.0.2:36809` stayed `OPERATIONAL` straight through the 20-second cut (`00:00:52` → `00:01:18` → `00:01:46`).
- **Targeted Hellos rerouted round the ring:** `tcpdump` on `r1`'s `eth2` caught `10.255.0.1.646 > 10.255.0.2.646` wrapped in `r6`'s MPLS label `21` for `10.255.0.2/32`. The targeted hold time is 45 seconds and IS-IS converged in 2 seconds, so the targeted adjacency never came close to expiring.
- **Liberal Label Retention worked as designed:** while `r1` forwarded `192.168.2.0/24` through `r6` (`In Use: yes`), `r2`'s `imp-null` binding stayed in `r1`'s LIB (`In Use: no`). Only the dead `10.0.1.0/31` subnet was withdrawn (`Address Withdraw: 1/1`, `Label Withdraw: 1/1`).
- **The link rejoined the old session:** when `eth1` came back, `Interface: eth1` joined the surviving session again, and the labels were already waiting.

Make sure `r1–r2` is back up before running `labctl check`.

```quiz
question: "While r1–r2 is down with session protection active, what does r1 do with the label binding for 192.168.2.0/24 that it learned from r2?"
choices:
  - text: "It deletes the binding because r2 is no longer the IGP next hop"
    why: "That would be Conservative Label Retention. FRR uses Liberal Label Retention (RFC 5036 §2.6.2) and keeps bindings from all operational peers."
  - text: "It keeps the binding in its LIB with In Use set to no, ready to reactivate when eth1 returns"
    correct: true
    why: "Because the LDP session to 10.255.0.2 stayed operational, liberal retention keeps r2's binding in standby while r6's binding is In Use: yes."
  - text: "It continues forwarding 192.168.2.0/24 packets using r2's binding"
    why: "Forwarding follows the IGP next hop (r6 while eth1 is down). r2's binding is retained in the control plane, not installed as active in the forwarding table."
```

## Security lens

- Session protection relies on unicast targeted LDP Hellos (UDP port 646) and loopback-to-loopback TCP port 646 sessions that cross transit routers, not just a single wire.
- What can go wrong: suppose you enable `discovery targeted-hello accept` globally instead of naming specific peers with `neighbor <ip> targeted`. Then any host or compromised router that can route to the loopback can open an LDP session, and read or inject label bindings.
- Notice it: `show mpls ldp discovery` lists every active targeted peer; unexpected `Targeted` rows or unknown peers in `show mpls ldp neighbor` flag unauthorized sessions.
- Stop it: prefer explicit `neighbor <loopback> targeted` pairs (or `discovery targeted-hello accept from <access-list>`), protect LDP TCP sessions with authentication (`neighbor <loopback> password <key>`), and block UDP/TCP port 646 from outside the MPLS core at the edge.

## Summary

- LDP finds peers with Hellos and exchanges labels over one TCP session. Several Hello adjacencies can back the same session.
- The session closes only when the last Hello adjacency for that peer is gone.
- With a link Hello as the only adjacency, a cut ends the session at once, even though the peer can still be reached another way.
- Losing the session deletes every label learned from the peer. All of them must be learned again after the repair, and labeled traffic can be lost in the meantime.
- A targeted Hello travels round the failure and keeps the session up. Liberal retention then keeps the peer's labels ready for the moment the link returns.
- FRR has no single command for session protection. You built it with a targeted neighbor on both ends, and the existing session simply gained a second adjacency.
- In the second cut the session kept its TCP connection and its uptime, and r2's label waited in the table, not in use, until the link came back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hello adjacency | The state kept while a peer's Hellos arrive, one per link or targeted peer | One TCP session, one or more Hello adjacencies |
| Basic Discovery | Multicast link Hellos that cross one link, with a default hold time of 15 seconds | One TCP session, one or more Hello adjacencies |
| Extended Discovery | Unicast targeted Hellos to a peer's loopback, with a default hold time of 45 seconds | One TCP session, one or more Hello adjacencies |
| LDP session | The one TCP connection that carries all label messages between two peers | One TCP session, one or more Hello adjacencies |
| Session protection | Keeping the session up through a link failure with a targeted Hello adjacency | How FRR differs from Cisco and Juniper |
| Liberal Label Retention | Keeping every peer's labels, even when the peer isn't the current next hop | Keeping the bindings: Liberal Label Retention |
| Conservative retention | Keeping only the labels from the current next hop | Keeping the bindings: Liberal Label Retention |
| LDP-IGP synchronization | The other remedy: the IGP keeps the link at maximum cost until LDP is ready on it | Why losing the session hurts on recovery |

## Verify

```console
labctl check mpls-isis-rlfa-session-protection
```

## Further consideration

1. Session protection keeps LDP bindings alive when a *link* fails and another path exists round the ring. What happens if `r2` itself reboots instead of just `eth1` failing — does session protection help, or do you also need LDP-IGP synchronization (RFC 5443)?
2. Cisco IOS XR and Juniper Junos let you set a finite `duration` on session protection (for example, 60 seconds) rather than keeping the targeted adjacency forever. Why might an operator prefer a finite timer on a link that stays down for hours?
3. While `r1–r2` is down, the targeted Hellos to `r2` ride round the ring through `r6`, `r5`, `r4` and `r3`. What happens to the protected session if a second link on that path fails before `r1–r2` is repaired?

## Reference

- [RFC 5036 §2.4.1 and §2.4.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.4.1): Basic Discovery (Link Hellos to 224.0.0.2) and Extended Discovery (Targeted Hellos) (Concepts, Parts 1–2)
- [RFC 5036 §2.5.5](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.5): Maintaining Hello Adjacencies — one LDP session sustained by one or more Hello adjacencies, torn down only when the last adjacency is deleted (Introduction, Concepts, Parts 1–3)
- [RFC 5036 §2.6.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.6.2): Liberal vs Conservative Label Retention Mode (Concepts, Part 3)
- [RFC 5036 §2.5.6](https://www.rfc-editor.org/rfc/rfc5036.html#section-2.5.6): Maintaining LDP Sessions, the KeepAlive timer (Concepts)
- [RFC 5286 §5](https://www.rfc-editor.org/rfc/rfc5286.html#section-5): loop-free alternates need liberal retention (Concepts)
- [FRR source ldpd/adjacency.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/adjacency.c) and [ldpd/interface.c](https://github.com/FRRouting/frr/blob/stable/10.4/ldpd/interface.c) (stable/10.4): the session ends with the last adjacency, and with which status (Going deeper)
- [RFC 5036 §3.5.2 and §3.5.2.1](https://www.rfc-editor.org/rfc/rfc5036.html#section-3.5.2): Hello Message format, T/R flags, default hold times (15 s link, 45 s targeted), and acceptable targeted Hellos (Concepts, Part 2)
- [RFC 5443](https://www.rfc-editor.org/rfc/rfc5443.html): LDP IGP Synchronization, March 2009, §1 for the blackhole, §2 for the maximum-cost remedy (Concepts, Further consideration)
- [FRR LDP documentation](https://docs.frrouting.org/en/latest/ldpd.html): `neighbor A.B.C.D targeted`, `discovery targeted-hello accept`, `show mpls ldp discovery`, `show mpls ldp neighbor` (Parts 1–3)
- [Cisco IOS XR MPLS Configuration Guide (ASR 9000)](https://www.cisco.com/c/en/us/td/docs/routers/asr9000/software/26xx/mpls/configuration/guide/b-mpls-cg-asr9000-26xx.pdf): `session protection` under `mpls ldp` (Introduction, Part 2)
- [Cisco IOS XR MPLS LDP commands (NCS 5500 command reference)](https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/mpls/b-mpls-cr-ncs5500/b-ncs5500-mpls-ldp.html): session protection is disabled by default; without a peer list or duration it covers all peers for 24 hours after link discovery is lost; the infinite keyword lasts forever (Concepts)
- [RFC 5036 §1.2](https://www.rfc-editor.org/rfc/rfc5036.html#section-1.2): LDP needs reliable, in-order delivery, so it uses TCP (Concepts)
- [Cisco IOS MPLS Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/mpls/command/mp-cr-book/mp-m2.html): `mpls ldp session protection` (Part 2)
- [Juniper Junos OS MPLS Documentation](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/information-products/pathway-pages/ex9200/mpls.html): `session-protection` under `protocols ldp` (Introduction, Part 2)
- [Junos OS LDP Configuration](https://networkingdocs.hpe.com/documentation/us/en/software/junos/mpls/topics/topic-map/ldp-configuration.html): the session stays up without link Hello adjacencies, optional timeout (Concepts)
- Live output from this lab (FRR 10.4.1): unprotected vs protected link cuts on `r1–r2`, `show mpls ldp neighbor 10.255.0.2 detail`, `show mpls ldp binding 192.168.2.0/24`, and `tcpdump` capture on `r1:eth2`
