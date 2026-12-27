# IS-IS operations, convergence, BFD, and authentication

Getting Intermediate System to Intermediate System (IS-IS) adjacencies up is only half of running a backbone. In production you also need to:

- take routers down for upgrades without dropping traffic;
- keep the map fresh, and know who deleted a piece of it;
- stop flapping optics from burning 100% of the Central Processing Unit (CPU);
- detect silent link failures in milliseconds with Bidirectional Forwarding Detection (BFD);
- stop anyone on a wire from injecting fake Link State Protocol Data Units (LSPs).

This lesson covers the five operational mechanisms that do those jobs.

## Draining transit traffic: the Overload Bit (OL)

Before the overload bit was a maintenance tool, it was a way to survive running out of memory. A
router has room for only so many Link State Protocol Data Units (LSPs). The network can simply grow
too big for it, or the database can swell for a while. IS-IS's designers at Digital Equipment
Corporation (DEC) gave an example: when the router that speaks for a big shared LAN fails, the new
one gives the LAN a new name and purges the old pseudonode LSP, and until that purge is done every
router holds that LAN's information twice.

So what should a router do with an LSP it has no room for? Every obvious answer was bad. It could
stop and wait for an operator, staying down longer than the problem lasted. It could crash and
reboot, and overload again once it relearned the database. Or it could carry on with an incomplete
map, which can misroute traffic widely and cause routing loops.

Their decision was **a flag in the router's own LSP that says "route to me, but not through me"**.
The others treat the router as if it were a host: it stays reachable for management, and traffic
flows around it. Once the router hasn't had to refuse an LSP for a minute (or a configured time), it
clears the flag itself. Setting the flag doesn't change the size of anyone's database, so it can't
cause the overload to come and go in a cycle.

```show
title: A router runs out of room for LSPs
text: r2 is a transit router with a full database. Step through why the flag was invented.
simplifies: Four routers; a full database is shown as one refused LSP, and the minute r2 waits before clearing the flag is squeezed into one step.
stage:
  nodes:
    r1: {at: [40, 130]}
    r2: {at: [260, 30], label: database full}
    r3: {at: [260, 230]}
    r4: {at: [480, 130]}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m20}, {r3-r4: m20}]
tables:
  "r2's choices":
    columns: [choice, result]
    rows:
      - [stop for an operator, "-"]
      - [crash and reboot, "-"]
      - [route on a partial map, "-"]
simulate:
  - caption: An LSP reaches r2, which has no room left to store it.
    send: [{from: r1, to: r2, label: LSP, color: "#2b8a3e", drop: no room}]
  - caption: "Every obvious choice is bad: down longer than the problem lasts, a reboot that overloads again, or a partial map that can misroute traffic and cause loops."
    tables: {"r2's choices": {set: [[stop for an operator, down too long], [crash and reboot, overloads again], [route on a partial map, misrouting and loops]]}}
  - caption: Instead r2 sets the overload flag in its own LSP. The others route to r2 but not through it, so traffic for r4 goes through r3, and r2 stays reachable for management.
    send:
      - {from: r2, to: r1, label: "r2.00-00 OL=1", color: "#1c7ed6"}
      - {path: [r1, r3, r4], label: dst r4, color: "#e8590c", at: 0.8}
    ports: {r2:r1: {text: OL=1, tone: warn}, r2:r4: {text: OL=1, tone: warn}}
  - caption: After a minute with no LSP refused, r2 clears the flag by itself, and transit traffic returns. Today operators set the same bit on purpose, as the rest of this Part shows.
    send: [{from: r2, to: r1, label: "r2.00-00 OL=0", color: "#1c7ed6"}]
    ports: {r2:r1: {text: OL=0, tone: ok}, r2:r4: {text: OL=0, tone: ok}}
```

Suppose you need to upgrade software on transit router `r2`. Shutting its interfaces causes an immediate hit and cuts off Secure Shell (SSH) access to `r2`'s loopback. Raising interface metrics works, but means editing both ends of every link.

The reboot brings a second problem. When `r2` comes back, IS-IS is usually up well before Border Gateway Protocol (BGP) has re-learned its full tables. (How long BGP takes depends on the number of peers and prefixes, the processor and the platform.) Meanwhile, peers already send transit traffic into `r2`, before `r2` knows how to forward it. That gap is a **transient blackhole** (Request for Comments (RFC) 3277).

The **Overload (OL) bit** solves both problems with a single bit in the flags byte of a router's own (non-pseudonode) LSP header (`ATT/P/OL = 0/0/1`). It was first meant for the memory problem above: a router whose full Link-State Database (LSDB) no longer fits. Today operators set it on purpose (RFC 3787 §4):
- When Shortest Path First (SPF) sees `OL = 1` on `r2.00-00`, it **refuses to traverse `r2`'s outgoing Type-Length-Value (TLV) 22 links** — so no transit traffic crosses `r2`.
- SPF **still installs `r2`'s own TLV 135 prefixes** (such as loopback `10.255.0.2/32`), so SSH and telemetry to `r2` keep working normally.
- Configuring **on-boot / on-startup overload** (for example, `180 s` or `wait-for-bgp`) automatically holds `OL = 1` after a reboot until BGP or Label Distribution Protocol (LDP) finishes converging.

**Contrast with OSPF:** Open Shortest Path First (OSPF) Stub Router Advertisement (RFC 6987) advertises transit links at maximum cost `65535`, so OSPF *will* still use the router as a last resort if no alternate path exists. IS-IS's `OL = 1` is stricter: if `r2` is the *only* path to a remote destination, IS-IS excludes `r2` from transit completely and drops that route. Forgetting to clear `OL = 1` after maintenance is a classic outage cause.

Step through a maintenance window on `r2`, including the case where it's the only way through:

```show
title: r2 sets the overload bit
text: r1 normally reaches r4 through r2 (cost 20) rather than r3 (cost 40).
simplifies: Four routers; LSP floods and SPF runs squeezed into one step each.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [260, 30], label: north}
    r3: {at: [260, 230], label: south}
    r4: {at: [480, 130], label: east}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m20}, {r3-r4: m20}]
tables:
  "r1's routes":
    columns: [destination, via]
    rows:
      - [r4 loopback, "r2 (20)"]
      - [r2 loopback, "r2 (10)"]
simulate:
  - caption: r2 sets OL = 1 in r2.00-00 and floods it. Nothing else about the LSP changes.
    send:
      - {from: r2, to: r1, label: "r2.00-00 OL=1", color: "#1c7ed6"}
      - {from: r2, to: r4, label: "r2.00-00 OL=1", color: "#1c7ed6"}
    ports: {r2:r1: {text: OL=1, tone: warn}, r2:r4: {text: OL=1, tone: warn}}
  - caption: r1's SPF won't follow r2's links onward, so traffic for r4 moves to r3 at 40. r2's own loopback is still installed, so SSH to r2 keeps working.
    tables: {"r1's routes": {set: [[r4 loopback, "r3 (40)"], [r2 loopback, "r2 (10), still"]]}}
    send:
      - {path: [r1, r3, r4], label: "dst r4", color: "#e8590c"}
      - {from: r1, to: r2, label: "SSH dst r2 lo", color: "#e8590c", at: 0.5}
  - caption: Now suppose r3–r4 also fails. r2 is the only way left to r4, but IS-IS won't transit an overloaded router, so r1 loses its route to r4. OSPF's max-metric stub router would still have used r2 as a last resort.
    links: {r3:r4: down}
    tables: {"r1's routes": {set: [[r4 loopback, "none!"]]}}
    send: [{path: [r1, r2, r4], label: "dst r4", color: "#c92a2a", drop: "r2 overloaded"}]
```

```quiz
question: "r2 has OL = 1 and is the only path between r1 and r4. What happens to r1's route to r4?"
choices:
  - text: "It's removed: IS-IS never uses an overloaded router for transit"
    correct: true
    why: "SPF refuses to follow r2's outgoing links at all, even as a last resort. That strictness is why forgetting to clear OL causes outages."
  - text: "It stays, through r2, because there's no alternative"
    why: "That's OSPF's stub-router behavior, which only raises the cost. IS-IS excludes the router completely."
  - text: "It stays, but at maximum metric"
    why: "The overload bit doesn't change metrics; it removes r2's links from transit calculations."
```

<details class="deeper"><summary>Going deeper: the exact Overload rules, and where they surprise people</summary>

RFC 3787 §4 pins down what the bit means for Internet Protocol (IP) routers:

- It is set in the router's own LSP **number 0** (fragment 0 of `r2.00`). A bit set in another
  fragment means nothing.
- It **SHOULD NOT** be set in a pseudonode LSP, and receivers ignore it there. An overloaded Designated Intermediate System (DIS) therefore doesn't cut its shared Local Area Network (LAN) in two: the other routers still reach each other through the
  pseudonode, which is not overloaded.
- Receivers treat the overloaded router's IP prefixes as **directly connected** to it: reachable,
  but never via a path that continues through it. So an overloaded router should be careful what it
  advertises: a default route or a redistributed prefix it originates still attracts traffic to
  itself.

**On-startup overload, precisely.** RFC 3277 describes the restart blackhole: IS-IS usually finishes first, Border Gateway Protocol needs longer, and in between the router attracts transit traffic for
destinations it hasn't learned yet. With `set-overload-bit on-startup 180` (FRR) the router
originates its first LSP with OL already set and clears it after 180 s. A timer is a guess; some
implementations instead clear it when BGP signals it has converged ("wait for BGP").

**Per topology.** With Multi-Topology the header bit covers only MT-ID 0. IPv6 (MT-ID 2) has its
own **O** bit in TLV 229 (RFC 5120 §4), so a router can be drained for one family and not the other,
and forgetting the second bit is an easy mistake during maintenance.

</details>

## LSP lifetime, refresh, purges, and RFC 6232 POI

OSPF Link-State Advertisements (LSAs) count their age *up*, from `0` to `3600 s`. IS-IS LSPs do the opposite. They carry a 16-bit **`Remaining Lifetime`** that counts **down** from `max-lsp-lifetime` (default `1200 s`) to `0`. The rule is in ISO/IEC 10589 §7.3.16, the International Organization for Standardization (ISO) standard.

```mermaid
flowchart LR
  O["Originate LSP<br/>Lifetime = 3600 s"] -->|"counts down 1800 s"| R["Refresh LSP<br/>Seq++, reset 3600 s"]
  R --> O
  O -->|"withdraw early"| P["Purge: Lifetime = 0<br/>+ TLV 13"]
  P -->|"ZeroAgeLifetime (60 s)"| D["Delete from LSDB"]
```

- **Refresh interval:** Long before an LSP reaches zero, its owner raises the Sequence Number and floods it again. It does this every `lsp-refresh-interval`: by default `900 s` on FRRouting (FRR) and `600 s` on Nokia Service Router Linux (SR Linux). On large backbones, operators raise `max-lsp-lifetime` to **`3600 s`** (the 16-bit field allows up to 65,535 s) and `lsp-refresh-interval` to **`1800 s`**. That halves the background flooding from FRR's default (a third from SR Linux's) and keeps a wide safety margin. Always keep `lsp-refresh` well below `max-lsp-lifetime` (at least `300 s` lower), or LSPs expire before refreshes arrive.
- **Purges and ZeroAgeLifetime:** To withdraw an LSP early, a router floods a **purge**: the header with `Remaining Lifetime = 0` and no TLVs. An example is an old pseudonode LSP after a Designated Intermediate System (DIS) handover. SR Linux shows and re-floods purges with checksum `0`; FRR writes a computed checksum. Every router keeps that purged header for **`ZeroAgeLifetime` (`60 s`)** before deleting it, so a delayed copy cannot bring it back. SR Linux 25.10 holds a received purge longer: in `isis-broadcast-dis-dis-election-preemption` it counted a purged pseudonode down from about 1,200 s, while FRR dropped it after 60 s. A purge FRR sends itself, when a copy it holds runs out, stays longer still: in one run of `isis-operations-convergence-lsp-lifetime-poi`, `r2` still listed an expired `r4.00-00` more than 3 minutes after purging it, its Holdtime in parentheses counting down from about 3600.
- **RFC 6232 Purge Originator Identification (POI):** A purge used to carry only the *victim's* LSP ID, never who sent it. If a buggy or rogue router purged someone else's LSP, operators had no idea which box caused the outage. **RFC 6232 §3** added **TLV 13 (*POI*)**. It stamps the purging router's 6-byte System ID onto every `Remaining Lifetime = 0` purge, so captures and LSDB logs name the culprit at once.

Step through a real LSP running out of lifetime, and the purge that names its sender:

```show
title: Lifetime running out, and a purge with TLV 13
text: r2's copy of r4.00-00 in a throwaway run of isis-operations-convergence-lsp-lifetime-poi. After Task 1, r4 got max-lsp-lifetime 350 s and was then stopped, so its LSP was never refreshed again.
simplifies: Readings of r2's show isis database about 30 s apart, and the purge from a capture on r2's link to r1. Stopping a router to make its LSP expire is the test, not a normal operation.
scene:
  type: lanes
  from: "isis-operations-convergence-lsp-lifetime-poi, throwaway run, FRR 10.4.1 and SR Linux 25.10.1"
  lanes: [{seq: "sequence"}, {hold: "time left on r2"}, {by: "purged by"}]
  slots: [{a: "Task 1"}, {b: "r4 at 350 s"}, {c: "r4 stops"}, {d: "+5 min"}, {e: "purge"}, {f: "+25 s"}, {g: "+3.5 min"}]
simulate:
  - caption: After Task 1 r4 rebuilt its LSP with the new 3600 s lifetime. r2 holds version 0x00000005 with 3572 s left.
    pins: {now: a}
    mark: {seq.a: {text: "0x00000005", tone: info}, hold.a: {text: "3572 s", tone: ok}, by.a: {text: "-", tone: muted}}
  - caption: r4 is set to max-lsp-lifetime 350 and rebuilds its LSP again, version 0x00000006. r2's copy now has only 327 s left.
    pins: {now: b}
    mark: {seq.b: {text: "0x00000006", tone: info}, hold.b: {text: "327 s", tone: warn}, by.b: {text: "-", tone: muted}}
  - caption: r4 is stopped, so no refresh will come. Thirty seconds later r2's copy reads 288 s, counting down as before.
    pins: {now: c}
    mark: {seq.c: {text: "0x00000006", tone: muted}, hold.c: {text: "288 s", tone: warn}, by.c: {text: "-", tone: muted}}
  - caption: Five minutes after the stop the copy is at 8 s. The 1800 s refresh r4 would normally send is never going to arrive in time.
    pins: {now: d}
    mark: {seq.d: {text: "0x00000006", tone: muted}, hold.d: {text: "8 s", tone: bad}, by.d: {text: "-", tone: muted}}
  - caption: The copy reaches 0. r2 purges it, flooding a 40-byte header with Remaining Lifetime 0, TLV 13 naming r2's System ID 0000.0000.0002, and its hostname. 7 ms later r1 (SR Linux) floods the same purge back with checksum 0, still naming r2.
    pins: {now: e}
    mark: {seq.e: {text: "0x00000006", tone: muted}, hold.e: {text: "0 s (purged)", tone: bad}, by.e: {text: "r2 (TLV 13)", tone: info}}
  - caption: r2 keeps the purged header. show isis database prints its Holdtime in parentheses, here (3575), counting down from about 3600 rather than from ZeroAgeLifetime's 60 s.
    pins: {now: f}
    mark: {seq.f: {text: "0x00000006", tone: muted}, hold.f: {text: "(3575)", tone: muted}, by.f: {text: "r2 (TLV 13)", tone: info}}
  - caption: Three and a half minutes after the purge it is still there at (3381). show isis database detail r4.00-00 shows only Purge Originator Identification, Generator 0000.0000.0002, and the hostname r2.
    pins: {now: g}
    mark: {seq.g: {text: "0x00000006", tone: muted}, hold.g: {text: "(3381)", tone: muted}, by.g: {text: "r2 (TLV 13)", tone: info}}
```

```quiz
question: "Someone sets lsp-refresh-interval to 3600 s and max-lsp-lifetime to 3600 s. What goes wrong?"
choices:
  - text: "LSPs reach Remaining Lifetime 0 before the refresh arrives, so neighbors purge them"
    correct: true
    why: "The lifetime counts down at every router and floods take time. The refresh must come well before zero, at least 300 s earlier."
  - text: "Nothing: the refresh resets the lifetime exactly on time"
    why: "Exactly on time is too late: copies further away have already aged a little, and expire first."
  - text: "LSPs are refreshed twice as often"
    why: "The refresh interval sets how often; here it's once an hour, not more often."
```

## Fast convergence without meltdown: SPF backoff and LSP throttling

Operators want two opposite things from SPF: react in **tens of milliseconds** to a single fiber cut, yet refuse to thrash the CPU and Forwarding Information Base (FIB) if a dying optic flaps 20 times in 5 seconds.

**RFC 8405** (*SPF Back-Off Delay Algorithm*) achieves both with a three-state finite state machine (implemented by FRR's `spf-delay-ietf`):

```mermaid
stateDiagram-v2
  [*] --> QUIET
  QUIET --> SHORT_WAIT: First event (SPF in INITIAL_SPF_DELAY, 50 ms)
  SHORT_WAIT --> SHORT_WAIT: More events before TIME_TO_LEARN (SPF in 200 ms)
  SHORT_WAIT --> LONG_WAIT: TIME_TO_LEARN expires (SPF in 5000 ms)
  SHORT_WAIT --> QUIET: No events for HOLDDOWN (10 s)
  LONG_WAIT --> QUIET: No events for HOLDDOWN (10 s)
```

- **`QUIET` → `SHORT_WAIT`:** The first topology event starts the `TIME_TO_LEARN` timer (for example, `500 ms`) and schedules SPF after `INITIAL_SPF_DELAY` (`50 ms`). That is short next to the detection and table-update time, yet long enough to gather the LSPs from both ends of a cut link.
- **`SHORT_WAIT`:** Additional events before `TIME_TO_LEARN` expires schedule SPF after `SHORT_SPF_DELAY` (`200 ms`), absorbing multi-link Shared Risk Link Group (SRLG) failures cleanly.
- **`LONG_WAIT`:** When the `TIME_TO_LEARN` timer expires, the router moves to `LONG_WAIT`, and any further event waits `LONG_SPF_DELAY` (`5000 ms`). Every event restarts the `HOLDDOWN_INTERVAL` timer (`10 s`); only when it expires with no new event does the router return to `QUIET` (RFC 8405 §5).

Note a real vendor difference. FRR's `spf-delay-ietf` runs RFC 8405's exact three-step table (`50 / 200 / 5000 ms`). SR Linux's `timers spf initial-wait / second-wait / max-wait` runs classic exponential backoff (`50 → 200 → 400 → 800 → … → 5000 ms`).

**LSP generation throttling** applies the same kind of backoff before a router originates and floods a new version of its own LSP. Keep backoff timers aligned across all routers in an area. Otherwise one router can converge, say, 950 ms ahead of its neighbor, and the two briefly disagree: a transient micro-loop.

Step through one router's SPF timer in a real run, through one failure and one repair:

```show
title: RFC 8405 backoff on r4
text: FRR router r4 in isis-operations-convergence-spf-backoff-throttling, timers 50 / 200 / 5000 ms, time-to-learn 500 ms, holddown 10 s. One link fails, then comes back.
simplifies: Seven readings of show isis spf-delay-ietf, one per column; the times between them are rounded to whole seconds.
scene:
  type: lanes
  from: "isis-operations-convergence-spf-backoff-throttling, r4 show isis spf-delay-ietf, FRR 10.4"
  lanes: [{st: "state"}, {spf: "next SPF run"}, {hd: "holddown left"}, {runs: "SPF runs so far"}]
  slots: [{a: "before"}, {b: "link down"}, {c: "+1 s"}, {d: "link up"}, {e: "+2 s"}, {f: "+6 s"}, {g: "+18 s"}]
simulate:
  - caption: Before the failure r4 is calm (QUIET). Nothing is scheduled and no timer runs. The next event gets the fast 50 ms delay.
    pins: {now: a}
    mark: {st.a: {text: "calm (QUIET)", tone: ok}, spf.a: {text: not scheduled, tone: muted}, hd.a: {text: inactive, tone: muted}, runs.a: {text: "11", tone: info}}
  - caption: The r3–r4 link fails. Two LSP changes arrive close together, so SPF runs twice, after 50 ms and then 200 ms, and the count goes from 11 to 13. r4 is in the short wait (SHORT_WAIT) and holddown has started.
    pins: {now: b}
    mark: {st.b: {text: "short wait", tone: warn}, spf.b: {text: not scheduled, tone: muted}, hd.b: {text: "9730 ms", tone: info}, runs.b: {text: "13", tone: info}}
  - caption: One second later nothing new has happened, but time-to-learn (500 ms) has run out. r4 is now in the long wait (LONG_WAIT).
    pins: {now: c}
    mark: {st.c: {text: "long wait", tone: bad}, spf.c: {text: not scheduled, tone: muted}, hd.c: {text: "8031 ms", tone: info}, runs.c: {text: "13", tone: info}}
  - caption: The link comes back. That event lands in the long wait, so SPF is put off for the long delay, 5000 ms, and holddown starts again. For those seconds r4 routes around a link that is already up.
    pins: {now: d}
    mark: {st.d: {text: "long wait", tone: bad}, spf.d: {text: "in 4693 ms", tone: warn}, hd.d: {text: "9793 ms", tone: info}, runs.d: {text: "13", tone: info}}
  - caption: Two seconds later the run is still pending.
    pins: {now: e}
    mark: {st.e: {text: "long wait", tone: bad}, spf.e: {text: "in 1948 ms", tone: warn}, hd.e: {text: "8974 ms", tone: info}, runs.e: {text: "13", tone: info}}
  - caption: Six seconds after the repair SPF has run (14) and the link is used again. r4 stays in the long wait until holddown runs out.
    pins: {now: f}
    mark: {st.f: {text: "long wait", tone: bad}, spf.f: {text: not scheduled, tone: muted}, hd.f: {text: "6862 ms", tone: info}, runs.f: {text: "14", tone: ok}}
  - caption: Ten calm seconds after the last event holddown has expired. r4 is calm again (QUIET), ready to react in 50 ms.
    pins: {now: g}
    mark: {st.g: {text: "calm (QUIET)", tone: ok}, spf.g: {text: not scheduled, tone: muted}, hd.g: {text: inactive, tone: muted}, runs.g: {text: "14", tone: info}}
```

```quiz
question: "Why does RFC 8405 wait 50 ms before the first SPF instead of running it instantly?"
choices:
  - text: "To collect the LSPs from both ends of a failed link, so one SPF run sees the whole change"
    correct: true
    why: "A cut link is reported by two routers. A short wait lets both LSPs arrive, avoiding a second SPF a moment later."
  - text: "Because SPF can't run more than 20 times a second"
    why: "The wait is a design choice for batching, not a hard limit."
  - text: "To give BFD time to confirm the failure"
    why: "BFD reports the failure before this point; the 50 ms is about gathering LSPs afterwards."
```

## Sub-second failure detection: BFD for IS-IS (RFC 6213)

Fast SPF only helps *after* a router realizes a link is dead. Say a Layer 2 switch fails silently: it drops frames, but the physical carrier stays up. IS-IS then waits its full Hello Holding Time (`27–30 s`) before tearing down the adjacency. Shrinking IS-IS Hellos to `100 ms` does not scale, because the routing daemon handles Hellos in software, alongside LSPs and SPF.

Instead, operators leave IS-IS Hellos conservative (`3–9 s`) and bind **BFD** to IS-IS (RFC 5880, RFC 5881). BFD runs over the User Datagram Protocol (UDP), port `3784`, and single-hop packets carry Time to Live (TTL) `255`. At a `300 ms` transmit and receive interval with detection multiplier `3`, BFD detects a silent failure in `900 ms`: **30× faster** than IS-IS Hellos. It can also be offloaded to line-card hardware.

**RFC 6213** adds **TLV 148 (*BFD-Enabled*)** to IS-IS Hellos. It lists each `(MT-ID, NLPID)` pair for which the sender runs BFD. The problem it solves (§2): IS-IS Hellos don't ride in IPv4 or IPv6, so they can keep flowing while IPv4 forwarding to a neighbor is broken. Without TLV 148, a router that restarts can't tell "this neighbor doesn't do BFD" from "this neighbor's BFD session can't come up". So it brings the adjacency up and sends IPv4 traffic into the broken path. With TLV 148 on both sides, the adjacency may not move from Initializing to Up until the BFD session is Up (§3.2). It goes Down whenever BFD does.

Step through a silent failure on `r3–r4` with and without BFD:

```show
title: BFD sees a silent failure 30 times sooner
text: A switch in the middle of r3–r4 starts dropping frames; the optical carrier stays up.
simplifies: The switch isn't drawn; timings are shown in the table rather than played out.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [260, 30], label: north}
    r3: {at: [260, 230], label: south}
    r4: {at: [480, 130], label: east}
  links: [{r1-r2: m10}, {r2-r4: m10}, {r1-r3: m20}, {r3-r4: m20}]
tables:
  "Time to notice on r3":
    columns: [mechanism, interval, gives up after]
    rows:
      - [IS-IS Hellos, "9 s", "27 s"]
      - [BFD, "300 ms", "-"]
simulate:
  - caption: Both routers advertise TLV 148 in their Hellos, so each knows the other wants BFD on this link. Their BFD session (UDP port 3784, TTL 255) is up.
    send:
      - {from: r3, to: r4, label: "IIH: TLV 148", color: "#1c7ed6", pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0003", "BFD-Enabled": "MT 0, NLPID 0xcc"}}
      - {from: r4, to: r3, label: "BFD Up", color: "#2b8a3e", pdu: {proto: "BFD Control", State: "Up"}}
    ports: {r3:r4: {text: BFD Up, tone: ok}}
  - caption: Frames start vanishing silently. The link light stays on, so nothing tells the routers directly.
    send:
      - {from: r4, to: r3, label: BFD, color: "#c92a2a", drop: silent loss}
      - {from: r4, to: r3, label: IIH, color: "#c92a2a", drop: silent loss, pdu: {proto: "IS-IS P2P IIH", "Source ID": "0000.0000.0004"}}
  - caption: After three missed BFD packets, 900 ms, BFD declares the session down and IS-IS drops the adjacency at once. Hellos alone would have waited up to 27 s.
    ports: {r3:r4: {text: BFD Down, tone: bad}}
    tables: {"Time to notice on r3": {set: [[BFD, "300 ms", "900 ms"]]}}
  - caption: r3 floods an LSP without r4, and traffic moves to the north path in well under a second.
    send: [{path: [r3, r1, r2, r4], label: "traffic", color: "#e8590c"}]
```

```quiz
question: "Why not just set IS-IS Hellos to 100 ms instead of using BFD?"
choices:
  - text: "Hellos are handled in software by the routing process, which also floods LSPs and runs SPF; BFD is light and can run in hardware"
    correct: true
    why: "Fast Hellos on many links would load the busiest process on the router. BFD is built for exactly this job."
  - text: "IS-IS Hellos can't be sent faster than once a second"
    why: "Many routers allow faster Hellos; the issue is the load, not a hard limit."
  - text: "Fast Hellos would break the three-way handshake"
    why: "The handshake works at any rate; it's the scaling cost that makes fast Hellos a poor choice."
```

<details class="deeper"><summary>Going deeper: what a BFD session is, packet by packet</summary>

A BFD session is two routers sending each other small control packets at an agreed rate, over UDP
port 3784 for single-hop sessions (RFC 5881). Each packet is 24 bytes and carries, among others:

| Field | Size | What it does |
|---|---|---|
| State | 2 bits | AdminDown, Down, Init or Up |
| Detect Mult | 1 byte | how many packets may be missed (3 here) |
| My Discriminator | 4 bytes | the sender's session number |
| Your Discriminator | 4 bytes | the neighbor's number, echoed (0 until known) |
| Desired Min TX Interval | 4 bytes (µs) | how fast the sender wants to send |
| Required Min RX Interval | 4 bytes (µs) | how fast it can receive |

The session comes up with its own three-way handshake (RFC 5880 §6.2): Down → Init when a packet
saying Down arrives, Init → Up when one saying Init or Up arrives. The rate each side uses is the
slower of its own transmit wish and the neighbor's receive limit, so a slow line card slows the
whole session safely. Detection time is that rate times the *neighbor's* Detect Mult.

The **TTL 255** rule (RFC 5881 §5) is a cheap anti-spoofing check: a single-hop BFD packet must arrive with TTL 255 when BFD authentication is off, which only a sender on the same link can produce, because every router hop
lowers it.

BFD only *reports*. When the session goes Down, IS-IS drops the adjacency at once instead of
waiting for its Holding Time; everything after that (new LSP, SPF) is ordinary IS-IS. A link that
flaps BFD repeatedly therefore causes repeated SPF runs, which is why SPF backoff and BFD are tuned
together.

</details>

## Cryptographic authentication (RFC 5304 and RFC 5310)

Without authentication, any host on an Ethernet segment can inject a spoofed Hello, a forged LSP with low metrics, or a `Remaining Lifetime = 0` purge that tears down a router's routes across the entire domain.

**RFC 5304** replaces cleartext passwords with **Hash-based Message Authentication Code using Message Digest 5 (HMAC-MD5)** carried in **TLV 10 (*Authentication*)** with Authentication Type **`54` (`0x36`)** followed by a 16-byte digest.

```figure
type: header
title: "TLV 10 Authentication, HMAC-MD5"
note: "Layout from RFC 5304 §2."
fields:
  - {name: "Type", bits: 8, value: "10"}
  - {name: "Length", bits: 8, value: "17", about: "Bytes that follow: 1 for the type plus 16 for the digest"}
  - {name: "Authentication Type", bits: 8, value: 54, highlight: true, about: "54 (0x36) means HMAC-MD5"}
  - {name: "Authentication Value", short: "HMAC-MD5 Digest", bits: 128, about: "Keyed hash of the PDU; computed with this field, the lifetime and the checksum zeroed"}
```

IS-IS separates authentication into two scopes:
- **Per-link Hello authentication:** protects Intermediate System Hellos (IIHs) on an individual interface so neighboring routers can use different link keys.
- **Area- or domain-wide authentication:** protects LSPs, Complete Sequence Numbers PDUs (CSNPs) and Partial Sequence Numbers PDUs (PSNPs) across the whole Level 1 area or Level 2 domain. Every router in the level must share the same key, because LSPs flood hop by hop untouched.

**How RFC 5304 signs an aging LSP:** An LSP's `Remaining Lifetime` ticks down every second at every router. Its `Checksum` is computed over the finished PDU, digest included. If routers hashed the raw bytes on the wire, every LSP's signature would fail one second after it was sent. **RFC 5304 §2** solves this by **zeroing three fields that change** before computing HMAC-MD5: `Remaining Lifetime`, `Checksum`, and the 16-byte digest slot inside TLV 10. Every receiver does the exact same zeroing before checking the digest.

Step through a signed LSP crossing two hops, and a forged purge from a device without the key:

```show
title: Signing an LSP that keeps changing
text: All four routers share the Level 2 key; x1 is a laptop plugged into r4's segment without it.
simplifies: The hash is shown as a short label; real digests are 16 bytes.
stage:
  nodes:
    r1: {at: [40, 130], label: west}
    r2: {at: [260, 30], label: north}
    r3: {at: [260, 230], label: south}
    r4: {at: [480, 130], label: east}
    x1: {at: [700, 130], kind: host, label: no key}
  links: [r1-r2, r2-r4, r1-r3, r3-r4, x1-r4]
tables:
  "r4 checks r1.00-00":
    columns: [field on the wire, value, hashed as]
    rows:
      - [Remaining Lifetime, "-", "0"]
      - [Checksum, "-", "0"]
      - [digest slot, "-", "0"]
simulate:
  - caption: r1 builds its LSP, zeroes Remaining Lifetime, Checksum and the digest slot, hashes the rest with the key, and writes the digest into TLV 10 type 54.
    send: [{from: r1, to: r2, label: "LSP r1 + HMAC #a7", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", "Auth Type": "54 (HMAC-MD5)"}}]
  - caption: By the time it reaches r4 its Remaining Lifetime has dropped by a second or two. Hashing it as received would give a different digest.
    send: [{from: r2, to: r4, label: "LSP r1 + HMAC #a7", color: "#2b8a3e", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", "Auth Type": "54 (HMAC-MD5)"}}]
    tables: {"r4 checks r1.00-00": {set: [[Remaining Lifetime, "1198 s", "0"], [Checksum, "0x5b6b", "0"], [digest slot, "#a7", "0"]]}}
  - caption: "r4 zeroes the same three fields, hashes with its key, gets #a7 and accepts the LSP."
    ports: {r4:r2: {text: HMAC ok, tone: ok}}
  - caption: x1 sends a forged purge of r1's LSP. Without the key it can't compute a valid digest, so r4 drops it and r1's routes stay put.
    send: [{from: x1, to: r4, label: "purge r1.00-00", color: "#c92a2a", drop: "bad HMAC", pdu: {proto: "IS-IS LSP", "LSP ID": "r1.00-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
```

```quiz
question: "Why must every router in a Level 2 domain share the same LSP authentication key, while Hello keys can differ per link?"
choices:
  - text: "LSPs are flooded unchanged across many hops, so every router must verify the originator's digest; Hellos only cross one link"
    correct: true
    why: "No router re-signs another router's LSP. A Hello, by contrast, is only ever checked by the neighbor on the same link."
  - text: "Hellos aren't authenticated at all"
    why: "They can be: per-link Hello authentication is one of the two scopes."
  - text: "Different keys would change the LSP's sequence number"
    why: "Keys have nothing to do with sequence numbers; a wrong key just makes the digest check fail."
```

**Limitation and RFC 5310:** RFC 5304 has two weaknesses. First, MD5 is cryptographically aged. Second, TLV 10 Type 54 has **no Key ID field**. Unless an implementation can try several keys (RFC 5304 §2 allows it), rotating a shared secret means relaxing verification for a while (such as SR Linux's `check-received loose` mode) or bouncing adjacencies. **RFC 5310** fixes both with **TLV 10 Type `3`**. It adds a 2-byte **Key ID** and supports Secure Hash Algorithm (SHA) **HMAC-SHA-256** keychains for hitless key rollover.

<details class="deeper"><summary>Going deeper: the authentication rules that are easy to get wrong</summary>

**Three key scopes, not two.** ISO/IEC 10589 and RFC 5304 let a router authenticate three things
separately, and each scope has its own key:

| Scope | Covers | FRR command |
|---|---|---|
| Circuit | Hellos on one interface | `isis password` |
| Area (Level 1) | Level 1 LSPs, CSNPs, PSNPs | `area-password` |
| Domain (Level 2) | Level 2 LSPs, CSNPs, PSNPs | `domain-password` |

FRR only signs CSNPs and PSNPs when asked (`authenticate snp send-only`), and only checks them with `authenticate snp validate`. A router set to `validate` drops the unsigned sequence-number PDUs of a neighbor that doesn't sign them. LSP flooding still works, but the database repair mechanism quietly doesn't. Signed ones arriving at a router that doesn't validate are accepted.

**Purges.** RFC 5304 §2 says a router using HMAC-MD5 MUST NOT accept an unauthenticated purge,
and a router that purges MUST strip the LSP body and add the authentication TLV. Without that rule,
anyone on a link could delete any router's LSP from the whole domain with one forged header.

**What is hashed.** For an LSP, Remaining Lifetime and Checksum are set to 0 first, and the 16-byte
digest slot is zeroed (RFC 5304 §2). The TLV's length is 17: one byte of type (54) and 16 of digest.

**What it doesn't do.** Authentication proves a PDU came from someone with the key; it doesn't
encrypt anything, and it doesn't stop a router that *has* the key from lying. A replayed old LSP is
rejected only because its sequence number is lower than the current one.

**Rolling the key.** Type 54 has no key number, so a receiver holding several keys has to try each in turn (RFC 5304 §2 allows checking a set of passwords). RFC 5310
adds a 2-byte Key ID and the SHA family (SHA-1 to SHA-512) as the hash, so
routers can hold two keys during a change and roll over without a gap.

</details>

## Seen in a running lab

In `isis-operations-convergence-overload-bit`, `r4` (FRR) reaches `h1`'s LAN `192.168.1.0/24`
through `r2` at the start:

```text
r4# show ip route 192.168.1.0/24
Routing entry for 192.168.1.0/24
  Known via "isis", distance 115, metric 30, best
  Last update 00:00:17 ago
  * 10.0.3.0, via eth1, weight 1
```

Task 1 runs `set-overload-bit` on `r2`. Its LSP changes only in the flags byte, and r4's route moves:

```text
r4# show isis database
Area core:
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00                  146   0x00000007  0x4353    1168    0/0/0
r2.00-00                  112   0x00000003  0x2f3b     934    0/0/1
r3.00-00                  134   0x00000005  0xbdc9     964    0/0/0
r4.00-00             *    120   0x00000002  0xb713     950    0/0/0
    4 LSPs

r4# show ip route 192.168.1.0/24
Routing entry for 192.168.1.0/24
  Known via "isis", distance 115, metric 50, best
  Last update 00:03:31 ago
  * 10.0.4.0, via eth2, weight 1

r4# show isis database detail r2.00-00
...
r2.00-00                  112   0x00000003  0x2f3b     933    0/0/1
...
  Extended Reachability: 0000.0000.0001.00 (Metric: 10)
  Extended Reachability: 0000.0000.0004.00 (Metric: 10)
  IPv4 Interface Address: 10.255.0.2
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
  Extended IP Reachability: 10.0.3.0/31 (Metric: 10)
```

`r2.00-00` now shows `0/0/1`. Its TLV 22 links to r1 and r4 are still there at metric 10, so nothing
about the topology changed; r4's SPF just won't continue through r2. The route to `192.168.1.0/24`
moved to r3 (`10.0.4.0`) at metric 50 instead of 30, while r2's own loopback stays reachable. The
same task configures on-boot overload (180 s) on `r1` (SR Linux). In our run, committing it also set
`r1`'s overload bit at once (`instance-is-in-overload true`), and `r1.00-00` showed `0/0/1` until
the 180 s had passed; the output above was taken after that.

Step through r4's view before and after r2 sets its overload bit:

```show
title: r2's overload bit, seen from r4
text: isis-operations-convergence-overload-bit, before and after Task 1 sets the bit on r2.
simplifies: The outputs above; the database banner and LSP count, and r2's other TLVs, are left out.
scene: {type: terminal, host: "r4 (FRR 10.4)", prompt: "r4#", from: "isis-operations-convergence-overload-bit, FRR 10.4 on pyite/frr (README output)"}
simulate:
  - caption: At the start r4 reaches h1's LAN through r2, at metric 30.
    run:
      cmd: show ip route 192.168.1.0/24
      out: |
        Routing entry for 192.168.1.0/24
          Known via "isis", distance 115, metric 30, best
          * 10.0.3.0, via eth1, weight 1
      hl: {"metric 30": info, "10.0.3.0, via eth1": info}
  - caption: After Task 1, r2's LSP differs only in the flags byte. ATT/P/OL reads 0/0/1, the overload bit.
    run:
      cmd: show isis database
      out: |
        LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
        r1.00-00                  146   0x00000007  0x4353    1168    0/0/0
        r2.00-00                  112   0x00000003  0x2f3b     934    0/0/1
        r3.00-00                  134   0x00000005  0xbdc9     964    0/0/0
        r4.00-00             *    120   0x00000002  0xb713     950    0/0/0
      hl: {"0/0/1": bad}
  - caption: r2's links to r1 and r4 are still in its LSP at metric 10, so the topology didn't change. r4's SPF just won't continue through r2.
    run:
      cmd: show isis database detail r2.00-00
      out: |
        r2.00-00                  112   0x00000003  0x2f3b     933    0/0/1
          Extended Reachability: 0000.0000.0001.00 (Metric: 10)
          Extended Reachability: 0000.0000.0004.00 (Metric: 10)
          Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
      hl: {"(Metric: 10)": info}
  - caption: The route moved to r3 (10.0.4.0) at metric 50 instead of 30. r2's own loopback stays reachable.
    run:
      cmd: show ip route 192.168.1.0/24
      out: |
        Routing entry for 192.168.1.0/24
          Known via "isis", distance 115, metric 50, best
          * 10.0.4.0, via eth2, weight 1
      hl: {"metric 50": warn, "10.0.4.0, via eth2": warn}
```

## Check your understanding

1. Transit router `r2` sets `OL = 1` for maintenance. Can an operator still SSH to `r2`'s loopback `10.255.0.2/32`, and what happens to transit traffic if `r2` is the *only* path to a remote subnet?

   <details class="deeper"><summary>Answer</summary>

   SSH to `10.255.0.2/32` still works because SPF still installs an overloaded router's own TLV 135 prefixes. However, IS-IS excludes `r2` from all transit calculations, so if `r2` is the *only* path to a remote subnet, that subnet becomes unreachable (unlike OSPF's RFC 6987 max-metric, which still uses the router as a last resort).

   </details>

2. Why must `lsp-refresh-interval` always be set substantially lower than `max-lsp-lifetime` (for example, `1800 s` vs `3600 s`)?

   <details class="deeper"><summary>Answer</summary>

   Because `Remaining Lifetime` counts down toward `0` on every router. If the refresh interval is too close to or larger than `max-lsp-lifetime`, the LSP expires (`0`) and is purged from neighbors' LSDBs before the originator's refresh arrives.

   </details>

3. A link protected by BFD (`300 ms` tx/rx, multiplier `3`) suffers a silent switch drop without losing physical carrier. Roughly how long does it take BFD to notify IS-IS compared to default IS-IS Hellos (`27–30 s`)?

   <details class="deeper"><summary>Answer</summary>

   About `900 ms` (`300 ms × 3`) — roughly 30× faster than waiting `27–30 s` for the IS-IS Hello Holding Time to expire.

   </details>

4. Why does RFC 5304 zero out `Remaining Lifetime` and `Checksum` before computing an LSP's HMAC-MD5 digest?

   <details class="deeper"><summary>Answer</summary>

   Because `Remaining Lifetime` decrements every second as the LSP sits in each router's LSDB and floods across hops. Zeroing those mutable fields ensures every router in the domain hashes the exact same immutable bytes.

   </details>

## Where you'll see this

- `isis-operations-convergence-overload-bit`: draining `r2` with `OL = 1` and configuring `on-boot` reload protection on `r1`.
- `isis-operations-convergence-lsp-lifetime-poi`: raising LSP lifetime to `3600 s`, refresh to `1800 s`, and enabling RFC 6232 POI (TLV 13).
- `isis-operations-convergence-spf-backoff-throttling`: configuring RFC 8405 SPF backoff (`50 / 200 / 5000 ms`) and LSP generation throttling across SR Linux and FRR.
- `isis-operations-convergence-bfd-for-isis`: binding `300 ms × 3` BFD sessions to IS-IS with RFC 6213 TLV 148.
- `isis-operations-convergence-hmac-md5-auth`: enabling strict RFC 5304 HMAC-MD5 authentication (TLV 10 type 54) across all PDUs on SR Linux and FRR.
- `isis-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: database overload, the failed-designated-router example, the three bad strategies, the overload flag (route to but not through), clearing it after a minute, and why it doesn't oscillate (§8)
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): the IS-IS standard (free download from ISO)
- [RFC 3277](https://www.rfc-editor.org/rfc/rfc3277): IS-IS Transient Blackhole Avoidance
- [RFC 3787 §4](https://www.rfc-editor.org/rfc/rfc3787): Recommendations for Interoperable IP Networks using IS-IS
- [RFC 5120 §4](https://www.rfc-editor.org/rfc/rfc5120): M-ISIS: Multi Topology Routing in IS-IS
- [RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304): IS-IS Cryptographic Authentication
- [RFC 5310](https://www.rfc-editor.org/rfc/rfc5310): IS-IS Generic Cryptographic Authentication
- [RFC 5880 §6.2, §6.8.2, §6.8.4](https://www.rfc-editor.org/rfc/rfc5880): Bidirectional Forwarding Detection (state machine, timer negotiation, detection time)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881): Bidirectional Forwarding Detection for IPv4 and IPv6 (Single Hop)
- [RFC 6213](https://www.rfc-editor.org/rfc/rfc6213): IS-IS BFD-Enabled TLV
- [RFC 6232 §3](https://www.rfc-editor.org/rfc/rfc6232): Purge Originator Identification TLV for IS-IS
- [RFC 6987](https://www.rfc-editor.org/rfc/rfc6987): OSPF Stub Router Advertisement
- [RFC 8405 §5](https://www.rfc-editor.org/rfc/rfc8405): Shortest Path First Back-Off Delay Algorithm for Link-State IGPs
- [FRR isisd source, isis_lsp.c `lsp_purge()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults such as MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s, Hello 3 s × 10, priority 64
- [FRR isisd documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR IS-IS commands
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): SR Linux IS-IS configuration and defaults
- [RFC 1142 §7.2.5](https://www.rfc-editor.org/rfc/rfc1142) (the ISO/IEC 10589 text): Overload, IS Type and Area Addresses are read only from LSP number 0
- [FRR isisd source, isis_pdu.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_pdu.c): sequence-number PDUs are checked only with `authenticate snp validate`
- [FRR 10.4.1 frr-isisd.yang](https://github.com/FRRouting/frr/blob/frr-10.4.1/yang/frr-isisd.yang): defaults: Hello padding `always`, LSP refresh 900 s, max-lsp-lifetime 1200 s and at least refresh + 300 s, lsp-gen-interval 30 s, spf-interval 1 s
