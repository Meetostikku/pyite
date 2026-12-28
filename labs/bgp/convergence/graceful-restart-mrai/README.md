# Graceful Restart (RFC 4724) and MRAI tuning

## Before you start

- `bgp-convergence-add-path`: Border Gateway Protocol (BGP) `ADD-PATH` and route-reflector path hiding.
- The difference between a router's control plane, which runs the routing protocols, and its forwarding plane, which moves the packets.
- What happens without this lab's feature: when a BGP session ends, the neighbor deletes every route it learned there.

## Scenario

`pe1` (Nokia SR Linux) and `rr1` (FRRouting (FRR)) in Autonomous System (AS) 65000 now run `ADD-PATH` with 2-way Internal Border Gateway Protocol (iBGP) multipath. Yet `pe1–rr1` still runs Graceful Restart in `HELPER_ONLY` mode: it would help a restarting neighbor, but doesn't ask for help itself. And `pe1` waits up to SR Linux's 5-second Minimum Route Advertisement Interval (MRAI) between updates.

In this lab you negotiate bilateral BGP Graceful Restart (Request for Comments (RFC) 4724), in which each side can both help and be helped, and tune MRAI to `1` second on `pe1` and `pe2`.

| Node | Platform | Role / AS | What you tune |
|---|---|---|---|
| `pe1` | SR Linux | West Provider Edge (PE), AS 65000 | Bilateral Graceful Restart (`stale-routes-time 180`), MRAI `1` s toward `rr1` |
| `rr1` | FRR | Route reflector, AS 65000 | `bgp graceful-restart` (`restart-time 120`, `preserve-fw-state`) |
| `pe2` | FRR | North exit PE, AS 65000 | `advertisement-interval 1` toward `ce` (`10.0.6.1`) |

## Concepts for this lab

**Where this lab starts.** Bidirectional Forwarding Detection (BFD) (`bgp-convergence-bfd`) and `ADD-PATH` (`bgp-convergence-add-path`) speed up recovery from real link failures. This lab adds two more tools. One keeps traffic flowing while a router's BGP software restarts (**hitless control-plane restarts**). The other paces how often updates go out (**update pacing**). See `bgp-reading-mpbgp-and-convergence` for the wider picture.

**The problem Graceful Restart solves.** A modern router has two halves. The control plane is the Central Processing Unit (CPU) running `bgpd`. The forwarding plane moves the packets: a hardware Application-Specific Integrated Circuit (ASIC), or the Linux kernel's Forwarding Information Base (FIB). During a software upgrade or a routing-daemon restart, the FIB can keep forwarding. But without help, neighbors flush every route the moment the Transmission Control Protocol (TCP) session resets. A harmless daemon restart becomes a network-wide outage.

**BGP Graceful Restart (GR, RFC 4724)** asks the neighbors to wait instead. Peers agree on it with **Capability Code `64`** in `OPEN`. The capability carries:

- 4-bit `Restart Flags`, including the `R` bit, which says "I have restarted".
- A 12-bit **`Restart Time`**: how long to wait for me (`120` s on `rr1`).
- Per Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI), a **Forwarding State (`F`) bit**: `1` means the data plane survived.

A restart then takes four steps:

1. **TCP drops.** The restarting peer's BGP process restarts, and TCP closes.
2. **Routes are kept, marked stale.** The **helper** (`pe1`) doesn't delete routes. It marks every route from `rr1` as **`stale`** in its routing table and starts its `Restart Time` / `stale-routes-time` timer (`180` s cap on `pe1`).
3. **Reconnect and re-sync.** `rr1` reconnects with `F=1` and re-sends its current table.
4. **End-of-RIB sweep.** `rr1` sends End-of-RIB (EoR), short for End of Routing Information Base: an empty `UPDATE` (23 bytes for IPv4 unicast, RFC 4724 §2). `pe1` clears `stale` on every refreshed prefix, and purges any route that wasn't re-sent.

**The bet behind it.** Without GR, one restart looks like a failure followed by a recovery: a routing flap. It makes peers recompute routes, send updates and churn their forwarding tables, and it could spread across several routing domains ([RFC 4724 §1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1)).

In this lesson's own words, GR bets on two things: that the restarting router really is still forwarding, and that nothing else changes meanwhile. RFC 4724 §6 warns of transient routing loops or blackholes if routing information changes before the routers finish updating, or if a router restarts without preserving its forwarding state ([RFC 4724 §6](https://www.rfc-editor.org/rfc/rfc4724.html#section-6)).

The timers above limit how long a helper keeps stale routes.

**GR and BFD pull in opposite directions.** GR keeps routes when BGP drops; BFD removes them fast when a link dies. BFD's **Control Plane Independent (`C`) bit** (RFC 5882 §4.3) lets the two work together. Hardware BFD can stay `Up` across a clean BGP restart, yet still tear down at once if the fiber actually breaks.

**The problem MRAI solves.** A route can change several times within a second or two. **MRAI** (RFC 4271 §9.2.1.1) paces how often a router sends updates for the same prefix to one peer. Rapid churn is then batched into fewer UPDATE messages.

MRAI limits how often a router speaks, not how often it thinks. The router goes on choosing best paths while it waits, and sends the last one chosen when the timer ends. RFC 4271 also wants the timer shorter toward iBGP peers than toward eBGP peers, or not used there at all, because routers inside one AS need to agree quickly ([RFC 4271 §9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1)).

**How long to wait is a trade-off.** RFC 4271 §10 suggested `30` s for External BGP (eBGP), a value that can hold a change back that long at every hop. SR Linux 25.10 defaults to `5` s (its BGP Yet Another Next Generation (YANG) data model), and FRR to `0` s (FRR BGP documentation). Setting MRAI to `1` s still batches changes made close together, at the cost of holding each change back up to a second.

A shorter timer isn't always faster. In simulations of simple networks, each one had its own best value (Background).

**The platforms start differently.** SR Linux and FRR both act as GR helpers by default, and, in our runs, each reset the session by itself when we changed its GR mode. Part 1 shows `pe1`'s starting state; a fold there compares the defaults.

## Part 1 — Graceful Restart and MRAI tuning

### Graceful Restart: keep forwarding through a restart

During a software upgrade, a router's BGP daemon restarts while its hardware keeps forwarding packets. Normally, neighbors flush every route the moment TCP drops. With Graceful Restart negotiated, they keep the restarting router's routes, marked **`stale`**, for up to `Restart Time` (`120` s here). BGP reconnects, re-sends its table and ends with an empty `UPDATE`, **End-of-RIB**. Only the routes that weren't refreshed are purged.

Here is the helper's side of a restart, step by step, on the `pe1–rr1` session:

```show
title: pe1 helps rr1 through a restart
text: Simulated. rr1's BGP process restarts with Graceful Restart negotiated in both directions.
tables:
  "pe1: routes learned from rr1":
    columns: [prefix, state]
    rows:
      - ["192.168.2.0/24", active]
      - ["198.51.100.0/24", active]
simulate:
  - caption: Both OPENs carried capability 64. rr1 promised a Restart Time of 120 seconds.
    ports: {pe1:e1-1: {text: "GR bilateral", tone: ok}}
  - caption: rr1's BGP process restarts and the TCP session drops. Instead of flushing, pe1 marks every route from rr1 stale and keeps forwarding with them.
    ports: {pe1:e1-1: {text: "rr1 restarting", tone: warn}}
    tables: {"pe1: routes learned from rr1": {set: [["192.168.2.0/24", stale], ["198.51.100.0/24", stale]]}}
  - caption: h1's traffic keeps flowing. rr1 isn't on the data path, and pe1 still knows where 192.168.2.0/24 goes.
    send: [{path: [h1, pe1, pe2, ce, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: rr1 comes back, re-sends its routes and ends with an empty UPDATE, End-of-RIB.
    send:
      - {from: rr1, to: pe1, label: "UPDATE 192.168.2.0/24", color: "#2b8a3e"}
      - {from: rr1, to: pe1, label: "End-of-RIB", color: "#2b8a3e", at: 0.5}
    ports: {pe1:e1-1: {text: established, tone: ok}}
    tables: {"pe1: routes learned from rr1": {set: [["192.168.2.0/24", active]]}}
  - caption: Any route still stale after End-of-RIB was not re-sent, so pe1 removes it. Here that's 198.51.100.0/24, as if it had disappeared during the restart.
    tables: {"pe1: routes learned from rr1": {del: ["198.51.100.0/24"]}}
```

The same restart, as the messages that cross the `pe1–rr1` session:

```show
title: BGP Graceful Restart timeline (stale routes preserved until End-of-RIB)
text: Step through a real restart of rr1's BGP daemon after Task 1, as we captured it on the pe1–rr1 session.
simplifies: The re-sent routes are drawn as one message each way; TCP segments are left out. Times are from one run, counted from the kill.
scene:
  type: ladder
  from: "bgp-convergence-graceful-restart-mrai, kill -9 of rr1's bgpd after Task 1 (this lab's captured run)"
  parties: [{rr1: "rr1 (restarts)"}, {pe1: "pe1 (helper)"}]
start: {mark: {rr1: {text: "up, GR 120 s", tone: ok}, pe1: {text: "up, helper", tone: ok}}}
simulate:
  - caption: "rr1's BGP daemon is killed. No BGP message says goodbye: the daemon is gone, and rr1's kernel closes its TCP connection with a FIN."
    send: [{from: rr1, to: pe1, label: "TCP FIN (no NOTIFICATION)", time: "0 s", color: "#868e96"}]
    mark: {rr1: {text: "BGP restarting", tone: bad}}
  - caption: "pe1 doesn't flush rr1's routes. It keeps them, marked stale, and keeps forwarding with them: helper-active true, 5 stale routes, still used (ux*>, x is stale). Its clock is rr1's Restart Time, 120 s."
    mark: {pe1: {text: "helping: 5 stale", tone: warn}}
  - caption: "rr1's new bgpd connects and sends an OPEN. Its Graceful Restart capability sets the R bit (\"I have restarted\"), Restart Time 120 s, and the F bit for IPv4 unicast (\"I kept forwarding\"). pe1 answers with its own."
    send:
      - {from: rr1, to: pe1, label: "OPEN: GR, restarted (R), kept FIB (F)", time: "6.0 s", color: "#1c7ed6", pdu: {proto: BGP OPEN, Capability: 64 (Graceful Restart), R bit: "1", Restart time: 120 s, IPv4 unicast F: "1"}, new: [R bit], tag: [R bit, IPv4 unicast F]}
      - {from: pe1, to: rr1, label: "OPEN: GR, restart time 300 s", time: "6.0 s", color: "#1c7ed6", pdu: {proto: BGP OPEN, Capability: 64 (Graceful Restart), Restart time: 300 s, IPv4 unicast F: "1"}}
    mark: {rr1: {text: "back (Established)", tone: ok}, pe1: {text: "keeps 5 stale", tone: warn}}
  - caption: "Both send their routes, each ending with End-of-RIB, an empty 23-byte UPDATE. Each refreshed route replaces its stale copy."
    send:
      - {from: pe1, to: rr1, label: "routes + End-of-RIB", time: "7.0 s", color: "#2b8a3e"}
      - {from: rr1, to: pe1, label: "reflected routes + End-of-RIB", time: "7.2 s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Length: 23 bytes, NLRI: none (End-of-RIB)}}
    mark: {pe1: {text: "3 stale (7.4 s)", tone: warn}}
  - caption: "9.2 s after the kill pe1 reads 0 stale: every route was refreshed, and forwarding never stopped. A route still stale after End-of-RIB would have been deleted."
    mark: {pe1: {text: "0 stale (9.2 s)", tone: ok}}
```

### MRAI: batch updates without stalling

MRAI caps how often a router sends updates for the same prefix to one peer. Long values (30 s on eBGP) delay failover on modern links. Setting MRAI to `1` s batches simultaneous changes without stalling convergence.

```show
title: MRAI batches changes for one peer
text: Three quick changes on pe2, sent to ce before and after Task 1, from one captured run. In Task 1 you set MRAI on pe1 toward rr1 and on pe2 toward ce.
simplifies: We added three test networks (10.99.x.0/24) on pe2, about 0.4 s apart; times count from the first, and an add's time is when its command returned.
scene:
  type: lanes
  from: "bgp-convergence-graceful-restart-mrai, VM run, 3 networks added on pe2, capture on pe2 eth3"
  lanes: [{bin: "before: added"}, {bout: "before: sent"}, {ain: "after: added"}, {aout: "after: sent"}]
  slots: [{s0: "0 s"}, {s1: "0.4 s"}, {s2: "0.8 s"}, {s3: "1.4 s"}]
simulate:
  - caption: "Before Task 1, pe2's minimum time between advertisement runs toward ce is 0 seconds. Each new network goes out in its own UPDATE about 45 ms after it appears: three changes, three UPDATEs."
    pins: {now: s2}
    mark: {bin.s0: {text: 10.99.1.0/24, tone: info}, bin.s1: {text: 10.99.2.0/24, tone: info}, bin.s2: {text: 10.99.3.0/24, tone: info}, bout.s0: {text: "UPDATE .1 (+0.05 s)", tone: ok}, bout.s1: {text: "UPDATE .2 (+0.40 s)", tone: ok}, bout.s2: {text: "UPDATE .3 (+0.78 s)", tone: ok}}
  - caption: "After Task 1 it is 1 second. The first change still goes out at once, and that UPDATE starts the timer for this peer."
    pins: {now: s0}
    mark: {ain.s0: {text: 10.99.4.0/24, tone: info}, aout.s0: {text: "UPDATE .4 (+0.04 s)", tone: ok}}
  - caption: "The next two changes arrive while the timer runs, so pe2 holds them instead of sending."
    pins: {now: s2}
    mark: {ain.s1: {text: 10.99.5.0/24, tone: info}, ain.s2: {text: 10.99.6.0/24, tone: info}, aout.s1: {text: holding, tone: warn}, aout.s2: {text: holding, tone: warn}}
  - caption: "When the timer ends, both held changes leave in one UPDATE, 1.43 s after the first change. With RFC 4271's suggested 30 s for eBGP, they would have waited half a minute."
    pins: {now: s3}
    mark: {aout.s3: {text: "1 UPDATE: .5 and .6", tone: ok}}
```

### Task 1: bilateral Graceful Restart and a 1-second MRAI

Before Task 1, run `info from state network-instance default protocols bgp neighbor 10.255.0.10 graceful-restart` on `pe1`. It starts in `mode HELPER_ONLY` (`admin-state disable`), with `minimum-advertisement-interval 5`.

**Predict:** After enabling Graceful Restart on both `pe1` and `rr1`, what `mode` and `neighbor-capability restart-time` will `pe1` report?

**Task 1.** Enable bilateral Graceful Restart on `pe1` (SR Linux, `stale-routes-time 180`) and on `rr1` (FRR, `restart-time 120`). On `rr1`, also set `preserve-fw-state`, so its `OPEN` sets the Forwarding State bit. Then lower MRAI to `1` s on `pe1` (toward `rr1`) and on `pe2` (toward `ce`):

```on:pe1
enter candidate
set / network-instance default protocols bgp group rr graceful-restart admin-state enable
set / network-instance default protocols bgp group rr graceful-restart stale-routes-time 180
set / network-instance default protocols bgp group rr timers minimum-advertisement-interval 1
commit now
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp graceful-restart stalepath-time 180
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-nsf-awareness.html
junos:
  cmd: |
    set routing-options graceful-restart
    set protocols bgp group rr graceful-restart stale-routes-time 180
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/graceful-restart-edit-protocols-bgp.html
sros:
  cmd: /configure router "Base" bgp group "rr" min-route-advertisement 1
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```

```on:rr1
configure terminal
router bgp 65000
 bgp graceful-restart restart-time 120
 bgp graceful-restart preserve-fw-state
 bgp graceful-restart
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp graceful-restart restart-time 120
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-nsf-awareness.html
junos:
  cmd: |
    set routing-options graceful-restart
    set protocols bgp graceful-restart restart-time 120
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/graceful-restart-edit-protocols-bgp.html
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
  cmd: /configure router "Base" bgp group "ebgp" min-route-advertisement 1
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```

Look at the Graceful Restart and timer state on `pe1`:

```on:pe1
info from state network-instance default protocols bgp neighbor 10.255.0.10 graceful-restart
info from state network-instance default protocols bgp neighbor 10.255.0.10 timers
```

`pe1` now reports `mode BILATERAL`, `neighbor-capability { restart-time 120 afi-safi ipv4-unicast { forwarding-preserved true } }`, and `minimum-advertisement-interval 1`. `forwarding-preserved true` is the F bit from `rr1`'s new `OPEN`. `preserve-fw-state` alone doesn't reset the session, but the mode change (`bgp graceful-restart`) does, and the new `OPEN` goes out within milliseconds. That's why `preserve-fw-state` comes first in the block: in a run with the mode change first, `pe1` reconnected 11 ms after the reset, before `preserve-fw-state` was applied, and got an `OPEN` with F set to `0`.

### What happened

Enabling Graceful Restart on `pe1` moved the session from `HELPER_ONLY` to `BILATERAL`. SR Linux reset the session by itself to renegotiate Capability 64 with `rr1`, which confirmed `rr1`'s 120 s `restart-time`. Lowering MRAI to `1` s on `pe1` and `pe2` cut the worst-case batching delay. Simultaneous updates are still combined into single TCP segments.

<details class="deeper"><summary>Going deeper: Capability 64, F bit, and SR Linux vs FRR defaults</summary>

Graceful Restart uses **Capability Code `64`** in `OPEN`, carrying a 12-bit `Restart Time` and a per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) **Forwarding State (`F`) bit** telling the helper whether forwarding survived the restart.

**SR Linux vs FRR:** SR Linux 25.10 enables Graceful Restart in `HELPER_ONLY` mode by default and, in our runs, reset the session automatically when `admin-state enable` was committed. FRR 10.4 also runs every session as a GR helper by default (`Local GR Mode: Helper*` in `show bgp neighbors <peer> graceful-restart`); `bgp graceful-restart` moves it to restart mode. FRR prints a note that peers must be reset to take effect, and in our runs it reset the affected sessions itself.

For MRAI, SR Linux defaults to `5` s globally while FRR defaults `advertisement-interval` to `0` s.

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

<details class="deeper"><summary>Going deeper: a real restart of rr1, captured</summary>

After Task 1 we killed `rr1`'s BGP daemon outright (`kill -9 $(pidof bgpd)` in `rr1`'s shell; FRR's `watchfrr` starts it again) and captured the `pe1–rr1` session on `rr1`, reading `pe1`'s route summary about every half second. Run `write memory` on `rr1` first: `watchfrr` starts `bgpd` again from the saved configuration. Times from the kill:

| Time | What happened |
|---|---|
| 0 s | `rr1`'s kernel closes the dead process's TCP connection with a FIN (finish) segment. No BGP `NOTIFICATION`: the daemon is gone. |
| 0.6 s, first reading | `pe1` is helping: `helper-active true`, and its route summary reads `5 stale`, still used (`ux*>`; `x` is stale) |
| 6.0 s | the new `bgpd` opens a new TCP connection and sends its `OPEN`; `pe1` keeps the stale routes |
| 7.0–7.2 s | `pe1` sends its routes and End-of-RIB; `rr1` sends its reflected routes and End-of-RIB |
| 7.4 s | `pe1`: `3 stale` (the refreshed routes replaced their stale copies) |
| 9.2 s | `pe1`: `0 stale` |

The two `OPEN` messages show the capability as RFC 4724 §3 lays it out (Wireshark's decode, shortened):

```text
rr1 → pe1  Graceful Restart capability (64), Length: 6
             Restart state: Yes, Graceful notification: Yes, Time: 120
             AFI: IPv4 (1), SAFI: Unicast (1), Flag: 0x80, Preserve forwarding state
pe1 → rr1  Graceful Restart capability (64), Length: 6
             Restart Time 300s
             AFI IPv4 (1), SAFI Unicast (1), Forwarding state preserved: yes
```

- **The flags nibble.** `rr1`'s first byte, `c`, is `1100`: the R bit, "this BGP speaker has restarted", and next to it the N bit, which RFC 8538 §2 added to say "Graceful Restart applies to NOTIFICATION messages too". `pe1`'s are `0100`: N only. Then 12 bits of Restart Time: `0x078` is 120 seconds, `rr1`'s setting from Task 1; `pe1` offers SR Linux's default 300.
- **The per-family list.** Both list IPv4 unicast with F set: "I kept my forwarding state for this family". That's what lets `pe1` keep `rr1`'s stale routes past the `OPEN` until End-of-RIB. RFC 4724 §4.2 is strict otherwise: for a family "not included in the newly received Graceful Restart Capability", or with F clear, the receiver "MUST immediately remove all the stale" routes.
- **What an unsaved restart looks like.** In our first try we skipped `write memory`. The new `bgpd` came back without Task 1's lines (`show running-config` had no `bgp graceful-restart`), so in FRR's default helper mode, and its capability was only 2 bytes long: R bit, N bit and Restart Time 120 (FRR's default), but **no** address family (Wireshark: "supported in Helper mode only"). By §4.2, `pe1` then has to drop `rr1`'s stale routes at the `OPEN`. Without `preserve-fw-state` the list does name IPv4 unicast, but with F = 0 (we measured that on the FRR twin, `bgp-convergence-graceful-restart-mrai-frr`), and the result is the same.
- **Repeated kills slow `watchfrr` down.** In our runs, after several kills within a few minutes, one restart took about 200 s, longer than the 120 s Restart Time. Give it a minute between tries.
- **End-of-RIB is 23 bytes** (`Update Message (2), length: 23`, `End-of-Rib Marker (empty NLRI)`): the minimum-length `UPDATE` that RFC 4724 §2 uses as the marker for IPv4 unicast.
- **A reflection back to its source.** Among `rr1`'s re-sent routes was `192.168.1.0/24` with `Originator ID 10.255.0.1`: `pe1`'s own route, reflected back to `pe1`. A router "SHOULD ignore a route received with its BGP Identifier as the ORIGINATOR_ID" (RFC 4456 §8).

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
question: "Why lower MRAI to 1 s rather than 0?"
choices:
  - text: "A short pause lets several simultaneous changes go out as one UPDATE without noticeably delaying failover"
    correct: true
    why: "MRAI trades a little delay for fewer messages. One second is short enough for convergence and long enough to batch."
  - text: "0 disables BGP updates entirely"
    why: "0 means no pacing at all: every change is sent immediately. FRR uses 0 by default."
  - text: "RFC 4271 forbids values below 1 second"
    why: "RFC 4271 suggests values but doesn't forbid 0; implementations commonly allow it."
```

```quiz
question: "Before Task 1, `pe1` reported Graceful Restart `mode HELPER_ONLY`. What did that mean?"
choices:
  - text: "`pe1` would keep `rr1`'s routes during `rr1`'s restart, but `pe1`'s own restart wasn't protected"
    correct: true
    why: "A helper preserves its neighbor's routes. To be protected itself, `pe1` must also advertise that it can restart gracefully: BILATERAL."
  - text: "Graceful Restart was fully off"
    why: "Helper mode is on by default on SR Linux and FRR; only the restarting side was missing."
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
- You moved pe1's session with rr1 from helper-only to bilateral Graceful Restart, saw rr1's 120-second Restart Time and F bit arrive, and set MRAI to 1 second on pe1 and pe2.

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
labctl check bgp-convergence-graceful-restart-mrai
```

## Security lens

- Suppose a restarting peer's data plane actually died, not just its control plane. Graceful Restart then holds stale routes in your FIB for up to `restart-time` seconds, turning a failure into a silent black hole.
- An external peer that advertises an absurdly long `restart-time` (or abuses Long-Lived Graceful Restart) can pin stale routes in your network after it loses connectivity.
- Notice it: audit negotiated Graceful Restart modes and timers with `info from state network-instance default protocols bgp neighbor 10.255.0.10 graceful-restart`.
- Stop it: cap `stale-routes-time` locally. Pair GR with BFD using the Control Plane Independent (`C`) bit (RFC 5882 §4.3), so real link failures flush routes at once.

## Further consideration

1. BFD detects a dead neighbor in 900 ms and tears down BGP. Graceful Restart tries to *preserve* routes when BGP drops. How does the BFD Control Plane Independent (`C`) bit (RFC 5882 §4.3) distinguish a clean BGP restart from a cut fiber?
2. Why might an operator pair Graceful Restart with Long-Lived Graceful Restart (LLGR, RFC 9494), and when is keeping stale routes worse than withdrawing them?
3. MRAI is set per peer. Would you choose the same value toward a route reflector as toward a customer, and why?

## Background

**What researchers measured about convergence.** In 2000, Craig Labovitz and colleagues reported a two-year study that included fault-injection machines at major Internet exchange points and several hundred thousand injected routing faults. They found that inter-domain routers can take tens of minutes to reach a consistent view of the network after a fault ([Labovitz et al., 2000](http://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf)).

A year later Tim Griffin and Brian Premore simulated MRAI itself. They found that for each simple network they simulated, there was an optimal value of the timer that minimized convergence time, so a shorter timer isn't always faster ([Griffin and Premore, 2001](https://www.ieee-icnp.org/2001/papers/2001-6.pdf)).

## Reference

- [RFC 4724 §2–4](https://www.rfc-editor.org/rfc/rfc4724.html): Graceful Restart Mechanism for BGP: End-of-RIB as the minimum-length UPDATE, Capability Code 64 with its R and F bits and a capability with no families, restarting and receiving speaker procedures; [§4.2](https://www.rfc-editor.org/rfc/rfc4724.html#section-4.2): the receiving speaker deletes stale routes at once when the new `OPEN` omits the family or has F = 0 (Going deeper); [§1](https://www.rfc-editor.org/rfc/rfc4724.html#section-1) and [§6](https://www.rfc-editor.org/rfc/rfc4724.html#section-6): what a restart costs without it, and the risk of loops if routes change meanwhile
- [RFC 8538 §2](https://www.rfc-editor.org/rfc/rfc8538.html#section-2) and §3: the N bit, second bit of the Restart Flags; Hard Reset; [§1](https://www.rfc-editor.org/rfc/rfc8538.html#section-1): why it was written
- [RFC 5492 §4](https://www.rfc-editor.org/rfc/rfc5492.html#section-4): capability code, length and value (Going deeper: Graceful Restart step by step)
- [RFC 4271 §9.2.1.1 & §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1): Minimum Route Advertisement Interval (MRAI)
- C. Labovitz, A. Ahuja, A. Bose and F. Jahanian, ["Delayed Internet Routing Convergence"](http://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf), ACM SIGCOMM 2000: abstract: two-year study, fault injection, convergence in tens of minutes (Background)
- T. G. Griffin and B. J. Premore, ["An Experimental Analysis of BGP Convergence Time"](https://www.ieee-icnp.org/2001/papers/2001-6.pdf), IEEE ICNP 2001: abstract: for each simple topology simulated, an optimal MRAI value minimizes convergence time (Background)
- [RFC 5882 §4.3](https://www.rfc-editor.org/rfc/rfc5882.html#section-4.3): BFD and Graceful Restart
- [RFC 4456 §8](https://www.rfc-editor.org/rfc/rfc4456.html#section-8): ignore a route carrying your own ORIGINATOR_ID
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `graceful-restart` and `minimum-advertisement-interval`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `minimum-advertisement-interval` default 5, `HELPER_ONLY` mode
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp graceful-restart`, and `advertisement-interval` (default 0); [Graceful Restart, BGP-GR Preserve-Forwarding State](https://docs.frrouting.org/en/latest/bgp.html#graceful-restart): `bgp graceful-restart preserve-fw-state` sets the F flag for every supported AFI/SAFI
- Live output from this lab (SR Linux 25.10, FRR 10.4.1, Dec 2026): `rr1`'s `bgpd` killed after Task 1 (saved, with `preserve-fw-state`; and once unsaved), capture of the `pe1–rr1` session on `rr1`, and `pe1`'s Graceful Restart state and stale-route count about every half second; a capture of Task 1 applied with `bgp graceful-restart` before `preserve-fw-state` (rr1's `OPEN` to `pe1` with F = 0, 11 ms after the reset)
