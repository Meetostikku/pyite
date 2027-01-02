# Graceful Restart (RFC 4724) and MRAI tuning

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between separately run networks, each an Autonomous System (AS). Routers exchange routes over long-lived sessions, and when a session ends, the neighbor deletes every route it learned there. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `bgp-convergence-bfd` tells why convergence time matters.

**Why Graceful Restart exists.** A router's BGP software can restart while its forwarding hardware keeps moving packets. Without help, its neighbors see the session go down and come up: a routing flap. It makes them recompute routes, send updates and churn their forwarding tables, it could spread across several routing domains, and it may cause brief blackholes or loops ([Request for Comments (RFC) 4724 §1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1)). In January 2007 Srihari Sangli, Enke Chen, Rex Fernando, John Scudder and Yakov Rekhter published RFC 4724, which lets a router say it can keep forwarding through a restart, and lets its neighbors keep its routes meanwhile.

**Why update pacing exists.** A route can change several times in quick succession. The Minimum Route Advertisement Interval (MRAI) of the base specification sets a minimum time between updates for the same prefix to one peer ([RFC 4271 §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1)). How long that time should be is a trade-off, and a fold in Part 1 tells what simulations found.

**Where this lab fits.** This is the third of four labs in the scale and convergence series of the BGP module. `bfd` made failure detection fast and `add-path` gave `pe1` a second path ready. Here you make a software restart harmless and tune MRAI. The last lab, `route-flap-damping`, holds back routes that keep changing.

## Before you start

- `bgp-convergence-add-path-frr`: Border Gateway Protocol (BGP) `ADD-PATH` and route-reflector path hiding.
- The difference between a router's control plane, which runs the routing protocols, and its forwarding plane, which moves the packets.
- What happens without this lab's feature: when a BGP session ends, the neighbor deletes every route it learned there.

## Scenario

`pe1` and `rr1`, two FRRouting (FRR) routers in Autonomous System (AS) 65000, now run `ADD-PATH` with 2-way Internal Border Gateway Protocol (iBGP) multipath. Yet `pe1–rr1` still runs Graceful Restart only in **helper** mode: each side would help the other through a restart, but can't ask for help itself. And `pe2` sends updates to customer `ce` the instant anything changes.

In this lab you negotiate full BGP Graceful Restart (Request for Comments (RFC) 4724) between `pe1` and `rr1`. You also set a 1-second Minimum Route Advertisement Interval (MRAI) on `pe2` toward `ce`.

| Node | Platform | Role / AS | What you tune |
|---|---|---|---|
| `pe1` | FRR | West Provider Edge (PE), AS 65000 | `bgp graceful-restart` (`stalepath-time 180`) |
| `rr1` | FRR | Route reflector, AS 65000 | `bgp graceful-restart` (`restart-time 120`, `preserve-fw-state`) |
| `pe2` | FRR | North exit PE, AS 65000 | `advertisement-interval 1` toward `ce` (`10.0.6.1`) |

## Concepts for this lab

**Where this lab starts.** Bidirectional Forwarding Detection (BFD) (`bgp-convergence-bfd-frr`) and `ADD-PATH` (`bgp-convergence-add-path-frr`) speed up recovery from real link failures. This lab adds two more tools. One keeps traffic flowing while a router's BGP software restarts (**hitless control-plane restarts**). The other paces how often updates go out (**update pacing**). See `bgp-reading-mpbgp-and-convergence` for the wider picture.

**The problem Graceful Restart solves.** A modern router has two halves. The control plane is the Central Processing Unit (CPU) running `bgpd`. The forwarding plane moves the packets: a hardware Application-Specific Integrated Circuit (ASIC), or the Linux kernel's Forwarding Information Base (FIB). During a software upgrade or a routing-daemon restart, the FIB can keep forwarding. But without help, neighbors flush every route the moment the Transmission Control Protocol (TCP) session resets. A harmless daemon restart becomes a network-wide outage.

**BGP Graceful Restart (GR, RFC 4724)** asks the neighbors to wait instead. Peers agree on it with **Capability Code `64`** in `OPEN`. The capability carries:

- 4-bit `Restart Flags`, including the `R` bit, which says "I have restarted".
- A 12-bit **`Restart Time`**: how long to wait for me (`120` s on `rr1`).
- Per Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI), a **Forwarding State (`F`) bit**: `1` means the data plane survived.

A restart then takes four steps:

1. **TCP drops.** The restarting peer's BGP process restarts, and TCP closes.
2. **Routes are kept, marked stale.** The **helper** (`pe1`) doesn't delete routes. It marks every route from `rr1` as **`stale`** in its routing table and starts its `Restart Time` timer. Once the session is back, a second timer, `stalepath-time` (`180` s on `pe1`), caps how long stale routes may wait for a refresh.
3. **Reconnect and re-sync.** `rr1` reconnects with `F=1` and re-sends its current table.
4. **End-of-RIB sweep.** `rr1` sends End-of-RIB (EoR), short for End of Routing Information Base: an empty `UPDATE` (23 bytes for IPv4 unicast, RFC 4724 §2). `pe1` clears `stale` on every refreshed prefix, and purges any route that wasn't re-sent.

**The bet behind it.** Without GR, one restart looks like a failure followed by a recovery: a routing flap. It makes peers recompute routes, send updates and churn their forwarding tables, and it could spread across several routing domains ([RFC 4724 §1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1)).

In this lesson's own words, GR bets on two things: that the restarting router really is still forwarding, and that nothing else changes meanwhile. RFC 4724 §6 warns of transient routing loops or blackholes if routing information changes before the routers finish updating, or if a router restarts without preserving its forwarding state ([RFC 4724 §6](https://www.rfc-editor.org/rfc/rfc4724.html#section-6)).

The timers above limit how long a helper keeps stale routes.

**GR and BFD pull in opposite directions.** GR keeps routes when BGP drops; BFD removes them fast when a link dies. BFD's **Control Plane Independent (`C`) bit** (RFC 5882 §4.3) lets the two work together. Hardware BFD can stay `Up` across a clean BGP restart, yet still tear down at once if the fiber actually breaks.

**The problem MRAI solves.** A route can change several times within a second or two. **MRAI** (RFC 4271 §9.2.1.1) paces how often a router sends updates for the same prefix to one peer. Rapid churn is then batched into fewer UPDATE messages.

MRAI limits how often a router speaks, not how often it thinks. The router goes on choosing best paths while it waits, and sends the last one chosen when the timer ends. RFC 4271 also wants the timer shorter toward iBGP peers than toward eBGP peers, or not used there at all, because routers inside one AS need to agree quickly ([RFC 4271 §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1)).

**How long to wait is a trade-off.** RFC 4271 §10 suggested `30` s for External BGP (eBGP) and `5` s for iBGP, values that can hold a change back that long at every hop. FRR 10.4 goes to the other extreme and defaults to `0` s for both: every change goes out at once. That is fastest, but a flapping prefix then generates a stream of updates. A small MRAI such as `1` s batches simultaneous changes into one update, while adding at most a second of delay.

A shorter timer isn't always faster. In simulations of simple networks, each one had its own best value (Part 1, Going deeper: is a shorter MRAI always faster?).

**FRR's three Graceful Restart modes.** By default every session runs in **helper** mode. FRR advertises Capability 64 (so `R bit` and the restart time appear in `show bgp neighbors`) and will keep a restarting neighbor's routes. But it never asks its neighbors to do the same for it.

`bgp graceful-restart` switches the router to **restart** mode, and `bgp graceful-restart-disable` turns GR off. Changing the mode changes what goes in `OPEN`. FRR prints a note that peers must be reset to take effect, and in our runs it reset the affected sessions itself. Part 1 shows `pe1`'s state before and after.

## Part 1 — Graceful Restart and MRAI tuning

### Graceful Restart: keep forwarding through a restart

During a software upgrade, a router's BGP daemon restarts while its hardware keeps forwarding packets. Normally, neighbors flush every route the moment TCP drops. With Graceful Restart negotiated, they keep the restarting router's routes, marked **`stale`**, for up to `Restart Time` (`120` s here). BGP reconnects, re-sends its table and ends with an empty `UPDATE`, **End-of-RIB**. Only the routes that weren't refreshed are purged.

Here is the helper's side of a restart, step by step, on the `pe1–rr1` session:

```show
title: pe1 helps rr1 through a restart
text: Simulated. A what-if; rr1's BGP process restarts with Graceful Restart negotiated in both directions.
tables:
  "pe1: routes learned from rr1":
    columns: [prefix, state]
    rows:
      - ["192.168.2.0/24", active]
      - ["198.51.100.0/24", active]
simulate:
  - caption: Both OPENs carried capability 64 in restart mode. rr1 gave a Restart Time of 120 seconds, its estimate of how long it needs to come back.
    ports: {pe1:eth1: {text: "GR restart mode", tone: ok}}
  - caption: rr1's BGP process restarts and the TCP session drops. Instead of flushing, pe1 marks every route from rr1 stale and keeps forwarding with them.
    ports: {pe1:eth1: {text: "rr1 restarting", tone: warn}}
    tables: {"pe1: routes learned from rr1": {set: [["192.168.2.0/24", stale], ["198.51.100.0/24", stale]]}}
  - caption: h1's traffic keeps flowing. rr1 isn't on the data path, and pe1 still knows where 192.168.2.0/24 goes.
    send: [{path: [h1, pe1, pe2, ce, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: rr1 comes back, re-sends its routes and ends with an empty UPDATE, End-of-RIB.
    send:
      - {from: rr1, to: pe1, label: "UPDATE 192.168.2.0/24", color: "#2b8a3e"}
      - {from: rr1, to: pe1, label: "End-of-RIB", color: "#2b8a3e", at: 0.5}
    ports: {pe1:eth1: {text: established, tone: ok}}
    tables: {"pe1: routes learned from rr1": {set: [["192.168.2.0/24", active]]}}
  - caption: Any route still stale after End-of-RIB was not re-sent, so pe1 removes it. Here that's 198.51.100.0/24, as if it had disappeared during the restart.
    tables: {"pe1: routes learned from rr1": {del: ["198.51.100.0/24"]}}
```

The same restart, as the messages that cross the `pe1–rr1` session:

```show
title: BGP Graceful Restart timeline (stale routes preserved until End-of-RIB)
text: Simulated. How Graceful Restart keeps forwarding through a control-plane restart, instead of flushing routes at once.
simulate:
  - caption: When the session first comes up, rr1's OPEN carries capability 64 with a Restart Time of 120 s, its estimate of how long it needs to come back.
    send:
      - {from: rr1, to: pe1, label: "OPEN (GR Cap 64, restart=120 s)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: 10.255.0.10, Destination IP: 10.255.0.1, Capability: 64 (Graceful Restart), Restart time: 120 s}, tag: [Capability, Restart time]}
  - caption: pe1's OPEN carries capability 64 too, so both sides know the other will keep routes through a restart.
    send:
      - {from: pe1, to: rr1, label: "OPEN (GR Cap 64, restart mode)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Source IP: 10.255.0.1, Destination IP: 10.255.0.10, Capability: 64 (Graceful Restart)}, tag: [Capability]}
  - caption: rr1's BGP process restarts and the TCP session drops. No message says goodbye. pe1 marks rr1's routes stale, keeps forwarding with them, and starts counting down the 120 s.
    ports: {pe1:eth1: {text: "stale · 120 s", tone: warn}}
  - caption: rr1 is back. Its new OPEN sets the R bit, meaning "I restarted", and pe1 answers. The session is up again within the Restart Time.
    send:
      - {from: rr1, to: pe1, label: "OPEN (Cap 64, R bit)", color: "#1c7ed6", pdu: {proto: BGP OPEN, Capability: 64 (Graceful Restart), R bit: "1", Restart time: 120 s}, new: [R bit], tag: [R bit]}
      - {from: pe1, to: rr1, label: "OPEN (Cap 64)", color: "#1c7ed6", at: 0.4}
  - caption: rr1 re-sends its routes and ends with End-of-RIB, an empty UPDATE. pe1 replaces the stale copies and deletes any still stale, and forwarding never stopped.
    send:
      - {from: rr1, to: pe1, label: "Re-sync UPDATEs + End-of-RIB", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: none (End-of-RIB)}}
    ports: {pe1:eth1: {text: established, tone: ok}}
```

### MRAI: batch updates without stalling

MRAI caps how often a router sends updates for the same prefix to one peer. RFC 4271's suggested 30 s on eBGP delays failover on modern links. FRR's default of 0 s sends every change at once. `1` s batches simultaneous changes without stalling convergence.

```show
title: MRAI batches changes for one peer
text: Simulated. Three quick changes reach pe2, and what ce receives with MRAI at 1 second.
tables:
  "pe2: pending for ce":
    columns: [change, sent]
    rows: []
simulate:
  - caption: pe2 sends an UPDATE to ce, which starts its 1-second MRAI timer for that peer. With FRR's default of 0, every change would go out on its own.
    send: [{from: pe2, to: ce, label: UPDATE, color: "#2b8a3e"}]
    ports: {pe2:eth3: {text: "MRAI 1 s", tone: info}}
  - caption: Within that second, three more changes reach pe2 from rr1. pe2 holds them instead of sending three UPDATEs to ce.
    send: [{from: rr1, to: pe2, label: "3 changes", color: "#1c7ed6"}]
    tables: {"pe2: pending for ce": {set: [["change 1", waiting], ["change 2", waiting], ["change 3", waiting]]}}
  - caption: When the timer ends, pe2 sends the latest state in one batch. With RFC 4271's suggested 30 seconds the same batch would have waited half a minute.
    send: [{from: pe2, to: ce, label: "one UPDATE, 3 changes", color: "#2b8a3e"}]
    tables: {"pe2: pending for ce": {set: [["change 1", sent], ["change 2", sent], ["change 3", sent]]}}
```

<details class="deeper"><summary>Going deeper: is a shorter MRAI always faster?</summary>

A year later Tim Griffin and Brian Premore simulated MRAI itself. They found that for each simple network they simulated, there was an optimal value of the timer that minimized convergence time, so a shorter timer isn't always faster ([Griffin and Premore, 2001](https://www.ieee-icnp.org/2001/papers/2001-6.pdf)).

</details>

### Task 1: full Graceful Restart and a 1-second MRAI

Before Task 1, look at Graceful Restart on `pe1`:

```on:pe1
show bgp neighbors 10.255.0.10 graceful-restart
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.255.0.10
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-nsf-awareness.html
junos:
  cmd: show bgp neighbor 10.255.0.10
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.255.0.10
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```

```text
Global BGP GR Mode :  Helper

BGP neighbor is 10.255.0.10
    Local GR Mode: Helper*
    Remote GR Mode: Helper
    R bit: True
    N bit: True
    Timers:
      Configured Restart Time(sec): 120
      Received Restart Time(sec): 120
      Configured LLGR Stale Path Time(sec): 0
    IPv4 Unicast:
      F bit: False
      End-of-RIB sent: Yes
      End-of-RIB sent after update: Yes
      End-of-RIB received: Yes
      Timers:
        Configured Stale Path Time(sec): 360
        LLGR Stale Path Time(sec): 0
```

Both ends are helpers. The `*` after `Helper` means the neighbor inherits the router-wide mode. The `End-of-RIB` lines show the marker that ends every initial table exchange, GR or not. The default stale-path time is `360` s.

`F bit: False` says that if `rr1` restarted, its forwarding state wouldn't be preserved. In this lab's containers the kernel FIB does survive a `bgpd` restart, but FRR only sets the bit when it's configured to (`bgp graceful-restart preserve-fw-state`). That matters. A helper that gets a restarted peer's `OPEN` with F = 0 for a family must delete that peer's stale routes at once (RFC 4724 §4.2). So the routes it kept through the restart are gone just when the session comes back.

**Predict:** After enabling Graceful Restart on both `pe1` and `rr1`, what will `pe1` report for `Local GR Mode` and `Remote GR Mode`, and will the session stay up while you configure it?

**Task 1.** Switch `pe1` (with a `180` s stale-path time) and `rr1` (with a `120` s restart time) to Graceful Restart restart mode. Have `rr1` set the F bit (`preserve-fw-state`). Then set a `1` s MRAI on `pe2` toward `ce`:

```on:pe1
configure terminal
router bgp 65000
 bgp graceful-restart
 bgp graceful-restart stalepath-time 180
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp graceful-restart
     bgp graceful-restart stalepath-time 180
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-nsf-awareness.html
junos:
  cmd: |
    set routing-options graceful-restart
    set protocols bgp graceful-restart stale-routes-time 180
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/high-availability/topics/topic-map/graceful-restart-configuring.html
```

```on:rr1
configure terminal
router bgp 65000
 bgp graceful-restart
 bgp graceful-restart restart-time 120
 bgp graceful-restart preserve-fw-state
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp graceful-restart
     bgp graceful-restart restart-time 120
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-nsf-awareness.html
junos:
  cmd: |
    set routing-options graceful-restart
    set protocols bgp graceful-restart restart-time 120
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/high-availability/topics/topic-map/graceful-restart-configuring.html
```

```on:pe2
configure terminal
router bgp 65000
 neighbor 10.0.6.1 advertisement-interval 1
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     neighbor 10.0.6.1 advertisement-interval 1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
sros:
  cmd: |
    config router bgp group "ce"
        neighbor 10.0.6.1
            min-route-advertisement 1
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/bgp-unicast-routing-protocols.html
```

Look at Graceful Restart on `pe1` and the update timer on `pe2`:

```on:pe1
show bgp summary
show bgp neighbors 10.255.0.10 graceful-restart
```

```on:pe2
show bgp neighbors 10.0.6.1
```

```text
Global BGP GR Mode :  Restart

BGP neighbor is 10.255.0.10
    Local GR Mode: Restart*
    Remote GR Mode: Restart
    ...
    Timers:
      Configured Restart Time(sec): 120
      Received Restart Time(sec): 120
    IPv4 Unicast:
      F bit: True
      ...
      Timers:
        Configured Stale Path Time(sec): 180
        Configured Selection Deferral Time(sec): 360
```

Both ends are now in restart mode. `show bgp summary` shows the session's `Up/Down` timer restarted a few seconds ago: FRR reset it to send the new capability. `F bit: True` is what `rr1` sent in its new `OPEN`: it says its forwarding state survives a restart.

The order in Task 1 matters here. `preserve-fw-state` on its own doesn't reset the session, so the bit only reaches `pe1` in the next `OPEN`. The mode change in the same block is what resets it. (Added later, it needs `clear bgp 10.255.0.1` on `rr1`; we saw `F bit: False` until then.)

`Selection Deferral Time` is new. After its own restart, a router in restart mode waits (up to `360` s) for End-of-RIB from its neighbors before running best-path selection. So it doesn't install a half-learned table. On `pe2`, `show bgp neighbors 10.0.6.1` now reports `Minimum time between advertisement runs is 1 seconds` (it was `0` before Task 1).

### What happened

Enabling Graceful Restart on `pe1` and `rr1` moved the session from helper to restart mode. FRR reset it, in our run, to renegotiate Capability 64. That confirmed `rr1`'s 120 s restart time and, with `preserve-fw-state`, the F bit for IPv4 unicast. With MRAI at `1` s toward `ce`, `pe2` combines simultaneous changes into at most one update per second, instead of sending each change the moment it happens.

### Restart rr1's BGP process

The checks only read configuration. To watch `pe1` help, restart `rr1`'s `bgpd` yourself. This part
is optional and has no check.

**1. Save `rr1`'s configuration.** FRR's `watchfrr` starts the new `bgpd` from the saved
configuration. Without this, the Task 1 lines are gone and the restart isn't graceful:

```on:rr1
write memory
```

It may print `Error renaming /etc/frr/frr.conf to /etc/frr/frr.conf.sav: Resource busy` before `[OK]`. The lab mounts `frr.conf` into the container as a single file, so `vtysh` can't keep a backup copy. It still writes the configuration (`Integrated configuration saved to /etc/frr/frr.conf`).

**Predict:** while `rr1`'s `bgpd` is down, what does `pe1` show for `192.168.2.0/24`, and does the
route ever leave `pe1`'s kernel table?

**2. Restart it,** then run the `pe1` commands a few times over the next ten seconds:

```bash on:rr1
kill -TERM $(pidof bgpd)
```

```on:pe1
show bgp ipv4 unicast
show bgp summary
```

```bash on:pe1
ip route show 192.168.2.0/24
```

### What happened

In our run, `rr1`'s new `bgpd` was back about 6 s after the kill. Until then `show bgp summary` on
`pe1` said `Idle`, then `Active`, and `rr1`'s routes stayed, marked `S` (stale):

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.1.0/24   0.0.0.0                  0         32768 i
 S>i 192.168.2.0/24   10.255.0.2               0    100      0 65100 i
 S=i                  10.255.0.3               0    100      0 65100 i
 S>i 198.51.100.0/24  10.255.0.2               0    100      0 65100 i
 S=i                  10.255.0.3               0    100      0 65100 i
```

`rr1`'s new `OPEN`, captured on `pe1:eth1` (Wireshark's decode):

```text
Type: Graceful Restart capability (64)
Restart Timers: 0xc078, Restart state, Graceful notification
    1... .... .... .... = Restart state: Yes
    .... 0000 0111 1000 = Time: 120
AFI: IPv4 (1)
SAFI: Unicast (1)
Flag: 0x80, Preserve forwarding state
```

`Restart state: Yes` is the R bit ("I restarted"), and the IPv4 unicast entry has F = 1, so `pe1`
kept the stale routes through the new session. About 1.2 s after the `OPEN`, `rr1` re-sent the
routes and ended with a 23-byte `UPDATE`, End-of-RIB, and `pe1` dropped the `S`. `192.168.2.0/24`
stayed in `pe1`'s kernel table the whole time, at every one of our 50 looks over 30 s.

We ran the same restart without `preserve-fw-state` first. `rr1`'s `OPEN` still listed IPv4 unicast,
but with `Flag: 0x00` (F = 0). `pe1` kept the stale routes while `rr1` was down. Then it deleted them
the moment the session came back, as RFC 4724 §4.2 requires. For about 1.2 s, until `rr1` re-sent
them, `pe1` had no BGP route to `192.168.2.0/24`, and the route left the kernel table. Graceful Restart was
negotiated both times; only the F bit decided whether the restart was hitless.

```quiz
question: "rr1 restarts with Graceful Restart negotiated, but its new OPEN has F = 0 for IPv4 unicast. What does pe1 do with the stale routes it kept?"
choices:
  - text: "Deletes them as soon as the OPEN arrives, before rr1 re-sends anything"
    correct: true
    why: "RFC 4724 §4.2: F = 0 says rr1's forwarding didn't survive, so the stale copies may point nowhere. We measured about 1.2 s with no route."
  - text: "Keeps them until End-of-RIB, as with F = 1"
    why: "That's what F = 1 buys. With F = 0 the helper can't trust the old routes."
  - text: "Keeps them for the full 120 s Restart Time"
    why: "The Restart Time only covers the time until the session is back."
```

<details class="deeper"><summary>Going deeper: Capability 64, F bit, and vendor defaults</summary>

Graceful Restart uses **Capability Code `64`** in `OPEN`, carrying a 12-bit `Restart Time` and a per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) **Forwarding State (`F`) bit** telling the helper whether forwarding survived the restart.

**Vendor defaults:** FRR 10.4 runs every session as a GR helper by default and, in our runs, reset sessions itself when the mode changed; Nokia SR Linux 25.10 also defaults to helper-only. MRAI defaults differ more: FRR uses `0` s for iBGP and eBGP, SR Linux `5` s, and Cisco Internetwork Operating System (IOS) keeps RFC 4271's `30` s for eBGP. Check the platform before you assume how quickly a change will reach a neighbor.

</details>

<details class="deeper"><summary>Going deeper: Graceful Restart step by step</summary>

The Graceful Restart capability (code `64`, RFC 4724 §3) carries 4 flag bits, a 12-bit Restart Time (so at most 4095 seconds), then one 4-byte entry per address family: AFI (2 bytes), SAFI (1 byte) and a flags byte whose top bit is F, "I kept forwarding state for this family".

```figure
type: header
title: rr1's Graceful Restart capability in the OPEN it sends after restarting, with Task 1 applied
note: "Capability header from RFC 5492 §4; value from RFC 4724 §3; the N bit from RFC 8538 §2."
fields:
  - {name: Capability Code, short: Code, bits: 8, value: 64}
  - {name: Capability Length, short: Length, bits: 8, value: 6, about: "2 bytes of flags and time, plus one 4-byte family entry"}
  - {name: Restart State, short: R, bits: 1, value: 1, highlight: true, about: "I have restarted: don't wait for my End-of-RIB before sending me routes"}
  - {name: Graceful Notification, short: N, bits: 1, value: 1, about: "Graceful Restart also covers a session closed by a NOTIFICATION"}
  - {name: Reserved, short: Rsv, bits: 2, value: 0}
  - {name: Restart Time, bits: 12, value: "120 (0x078)", about: "seconds the helper waits for the session to return; 12 bits, so at most 4095"}
  - {name: Address Family Identifier, short: AFI, bits: 16, value: "1 (IPv4)"}
  - {name: Subsequent AFI, short: SAFI, bits: 8, value: "1 (unicast)"}
  - {name: Forwarding State, short: F, bits: 1, value: 1, highlight: true, about: "set by preserve-fw-state: forwarding for this family survived"}
  - {name: Reserved, short: Rsv, bits: 7, value: 0}
```

The first two fields are the header every BGP capability has (RFC 5492 §4). A capability with no
family entry at all, length 2, means "I can help a restarting neighbor, but I can't keep my own
forwarding state" (RFC 4724 §3).

What the helper does when the restarting router's session drops:

1. Keep the routes, mark them `stale`, and start a timer of the peer's Restart Time. If the session isn't back before it runs out, delete the stale routes.
2. When the new `OPEN` arrives, check F per family. F = 0 means the peer lost its forwarding table for that family, so delete those stale routes now.
3. Accept the re-sent routes. Each one replaces its stale copy.
4. Wait for End-of-RIB per family, bounded by a local stale-path timer, then delete whatever is still stale.

End-of-RIB is an `UPDATE` with nothing in it. For IPv4 unicast that is 23 bytes: the 19-byte header plus two zero length fields. For other families it is an `UPDATE` whose only attribute is an empty `MP_UNREACH_NLRI` naming the AFI/SAFI.

The restarting router defers its own best-path decision until it has End-of-RIB from its peers (or a deferral timer runs out), so it doesn't choose a path from half a table.

The risk is the real failure that looks like a restart. If the router actually died, the helper keeps forwarding into it until Restart Time runs out. That's the reason for the BFD C-bit rule in this lab's Concepts, and why RFC 8538 later extended GR to cover a session reset by a NOTIFICATION while keeping a "Hard Reset" that means "flush now".

**Why GR was extended to NOTIFICATIONs.** RFC 4724 kept the routes when TCP simply dropped, but told routers to follow the normal rules after a NOTIFICATION, which means flushing. So an error that BGP itself detected still caused the flap GR was meant to prevent. With RFC 8538 (March 2019), both sides keep each other's routes after a NOTIFICATION or an expired hold time, unless one of them asks for a Hard Reset ([RFC 8538 §1](https://www.rfc-editor.org/rfc/rfc8538.html#section-1)).

</details>

```quiz
question: "With Graceful Restart negotiated, `rr1`'s BGP process restarts. What happens to the routes `pe1` learned from `rr1`?"
choices:
  - text: "`pe1` deletes them at once and waits for `rr1` to come back"
    why: "That's normal behavior without Graceful Restart, and it would cause an outage during a routine upgrade."
  - text: "`pe1` keeps them, marked stale, until `rr1` re-sends them and ends with End-of-RIB, or Restart Time runs out"
    correct: true
    why: "The helper keeps forwarding on the old routes. End-of-RIB tells it which stale routes weren't refreshed and can go."
  - text: "`pe1` asks `pe2` and `pe3` for copies"
    why: "BGP has no such mechanism; `pe1` relies on its own stale copy."
```

```quiz
question: "Why set MRAI to 1 s on `pe2` rather than leave FRR's default of 0?"
choices:
  - text: "A short pause lets several simultaneous changes go out as one UPDATE without noticeably delaying failover"
    correct: true
    why: "MRAI trades a little delay for fewer messages. One second is short enough for convergence and long enough to batch."
  - text: "0 disables BGP updates entirely"
    why: "0 means no pacing at all: every change is sent immediately, which is FRR's default."
  - text: "RFC 4271 forbids values below 1 second"
    why: "RFC 4271 suggests values but doesn't forbid 0; implementations commonly allow it."
```

```quiz
question: "Before Task 1, `pe1` reported GR mode `Helper`. What did that mean?"
choices:
  - text: "`pe1` would keep `rr1`'s routes during `rr1`'s restart, but `pe1`'s own restart wasn't protected"
    correct: true
    why: "A helper preserves its neighbor's routes. To be protected itself, a router must advertise that it can restart gracefully: restart mode."
  - text: "Graceful Restart was fully off"
    why: "FRR runs every session as a helper by default; only the restarting side was missing."
  - text: "Only `rr1` could help, never `pe1`"
    why: "It's the reverse: `pe1` could help `rr1`, but couldn't ask for help itself."
```

## Summary

- Without Graceful Restart, a restart of the BGP software looks like a failure followed by a recovery: neighbors delete the routes and learn them again.
- With Graceful Restart, a helper keeps the restarting router's routes, marked stale, and goes on forwarding with them until they are re-sent.
- The End-of-RIB marker, an empty UPDATE, ends the exchange. Routes that are still stale then are deleted.
- The F bit says whether forwarding survived the restart. With F = 0, the helper must delete that family's stale routes as soon as the new session opens.
- Graceful Restart is a bet that the restarting router still forwards. If it doesn't, stale routes send traffic into a black hole, and BFD's C bit helps tell the two cases apart.
- MRAI paces how often a router sends updates for one prefix to one peer. A small value batches changes, and a large one delays them.
- You moved pe1 and rr1 from helper to restart mode, saw rr1's 120-second Restart Time and F bit arrive, and set MRAI to 1 second on pe2 toward ce.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Graceful Restart (GR) | An agreement that neighbors keep a router's routes while its BGP software restarts | Concepts for this lab |
| Helper | The neighbor that keeps the restarting router's routes | Concepts for this lab |
| Stale route | A route kept from before the restart and not yet re-sent | Concepts for this lab |
| Restart Time | How long the restarting router asks its neighbors to wait for the session to return | Concepts for this lab |
| F (Forwarding State) bit | Says, per address family, that the forwarding table survived the restart | Concepts for this lab |
| R bit | Says that the sender has just restarted | Concepts for this lab |
| End-of-RIB (EoR) | An empty UPDATE that says every route has been sent | Concepts for this lab |
| MRAI | Minimum Route Advertisement Interval: the minimum time between updates for the same prefix to one peer | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-graceful-restart-mrai-frr
```

## Security lens

- Suppose a restarting peer's data plane actually died, not just its control plane. Graceful Restart then holds stale routes in your FIB for up to `restart-time` seconds, turning a failure into a silent black hole.
- An external peer that advertises an absurdly long `restart-time` (or abuses Long-Lived Graceful Restart) can pin stale routes in your network after it loses connectivity.
- Notice it: audit negotiated Graceful Restart modes and timers with `show bgp neighbors 10.255.0.10 graceful-restart`.
- Stop it: cap `stalepath-time` locally. Pair GR with BFD using the Control Plane Independent (`C`) bit (RFC 5882 §4.3), so real link failures flush routes at once.

## Further consideration

1. BFD detects a dead neighbor in 900 ms and tears down BGP. Graceful Restart tries to *preserve* routes when BGP drops. How does the BFD Control Plane Independent (`C`) bit (RFC 5882 §4.3) distinguish a clean BGP restart from a cut fiber?
2. Why might an operator pair Graceful Restart with Long-Lived Graceful Restart (LLGR, RFC 9494), and when is keeping stale routes worse than withdrawing them?
3. MRAI is set per peer. Would you choose the same value toward a route reflector as toward a customer, and why?

## Reference

- [RFC 4724 §2–4](https://www.rfc-editor.org/rfc/rfc4724.html): Graceful Restart Mechanism for BGP: End-of-RIB as the minimum-length UPDATE, Capability Code 64 with its R and F bits and a capability with no families, restarting and receiving speaker procedures; [§4.2](https://www.rfc-editor.org/rfc/rfc4724.html#section-4.2): the receiving speaker deletes stale routes at once when the new `OPEN` omits the family or has F = 0, and End-of-RIB clears the rest; [§1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1) and [§6](https://www.rfc-editor.org/rfc/rfc4724.html#section-6): what a restart costs without it (Introduction, Concepts), and the risk of loops if routes change meanwhile; S. Sangli, E. Chen, R. Fernando, J. Scudder and Y. Rekhter, January 2007 (Introduction)
- [RFC 8538 §2](https://www.rfc-editor.org/rfc/rfc8538.html#section-2) and §3: the N bit, second bit of the Restart Flags; Hard Reset; [§1](https://www.rfc-editor.org/rfc/rfc8538.html#section-1): why it was written
- [RFC 5492 §4](https://www.rfc-editor.org/rfc/rfc5492.html#section-4): capability code, length and value (Going deeper: Graceful Restart step by step)
- [RFC 4271 §9.2.1.1 & §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1): Minimum Route Advertisement Interval (MRAI)
- T. G. Griffin and B. J. Premore, ["An Experimental Analysis of BGP Convergence Time"](https://www.ieee-icnp.org/2001/papers/2001-6.pdf), IEEE ICNP 2001: abstract: for each simple topology simulated, an optimal MRAI value minimizes convergence time (Part 1, Going deeper: is a shorter MRAI always faster?)
- [RFC 5882 §4.3](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.3): BFD and Graceful Restart
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp graceful-restart`, and `advertisement-interval` (default 0); [Graceful Restart](https://docs.frrouting.org/en/latest/bgp.html#graceful-restart): the modes, and BGP-GR Preserve-Forwarding State (`bgp graceful-restart preserve-fw-state` sets the F flag for every supported AFI/SAFI)
- [Cisco IOS XE BGP command reference, neighbor advertisement-interval](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html): default 30 seconds for eBGP sessions not in a VRF (Going deeper: vendor defaults)
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `minimum-advertisement-interval` default 5, `HELPER_ONLY` mode (Going deeper: vendor defaults)
- Live output from this lab (Dec 2026): `rr1`'s `OPEN` captured on `pe1:eth1` with and without `preserve-fw-state`, `pe1`'s table and kernel route polled every 0.6 s through each restart
