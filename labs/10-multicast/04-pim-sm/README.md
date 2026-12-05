# PIM sparse mode

## Scenario

A company streams two internal channels from `src`: the all-hands meeting on `239.1.1.1` and a
training feed on `239.2.2.2`. Three routers run Open Shortest Path First (OSPF), so unicast works
everywhere, and `h1`, a viewer behind `r3`, has asked for both channels. `r3` heard it: its Internet Group
Management Protocol (IGMP) table lists both groups.

Nothing arrives. The routers run Protocol Independent Multicast (PIM) sparse mode, but nobody told
them where the rendezvous point (RP) is, and the direct `r1`–`r3` link was added last month without
PIM. Your job: make the channels flow, find out why they take the long way, and fix it.

| Node | Role | Addresses |
|---|---|---|
| `src` | the source, always sending (16 kbit/s per channel) | eth1 `192.168.1.10/24` |
| `r1` | the source's router (FRR) | lo `10.255.0.1`; eth1 `192.168.1.1/24` → src; eth2 `10.0.1.0/31` → r2; eth3 `10.0.3.0/31` → r3 (no PIM) |
| `r2` | the rendezvous point (FRR) | lo `10.255.0.2`; eth1 `10.0.1.1/31` → r1; eth2 `10.0.2.0/31` → r3 |
| `r3` | the receiver's router (FRR) | lo `10.255.0.3`; eth1 `10.0.2.1/31` → r2; eth2 `10.0.3.1/31` → r1 (no PIM); eth3 `192.168.3.1/24` → h1 |
| `h1` | a viewer tuned to both channels | eth1 `192.168.3.10/24` |

Every OSPF link costs 10, so the best unicast path from `r3` to `src` is the direct link.

## Concepts for this lab

If you want the full background on Reverse Path Forwarding (RPF), Protocol Independent Multicast —
Sparse Mode (PIM-SM), and Source-Specific Multicast (SSM), read `mcast-reading-pim-and-rpf`.
Everything you need to run and understand this lab is taught here.

### Why PIM needs Reverse Path Forwarding (RPF)

A multicast router replicates one incoming packet out of multiple interfaces. On any topology with a
loop (like the `r1`–`r2`–`r3` triangle here), forwarding a copy out of every interface without a loop
check would multiply packets around the ring until every link saturated.

PIM breaks loops with the **Reverse Path Forwarding (RPF) check** (Request for Comments (RFC) 7761
§4.2). For any packet from source `S` (or any Join toward a Rendezvous Point (RP)), the router looks up
`S` (or the RP) in its unicast Routing Information Base (RIB). The outgoing interface for that unicast
route is the **RPF interface**, and the next hop is the **RPF neighbor**:

- **Data plane:** A multicast packet is accepted *only* if it arrives on the RPF interface; arriving on
  any other interface, it is silently dropped.
- **Control plane:** PIM Join and Prune messages are sent *only* out of the RPF interface, and only if
  a **PIM neighbor** exists on that interface.

PIM is "protocol independent" because it has no routing protocol of its own — it borrows whatever OSPF,
Intermediate System to Intermediate System (IS-IS), Border Gateway Protocol (BGP), or static routes put
in the unicast RIB. If unicast chooses a link that does not run PIM, RPF neighbor lookup fails and the
multicast tree cannot use that link.

### PIMv2 on the wire and router roles

PIM version 2 runs directly over Internet Protocol (IP) **protocol 103**; link-local messages go to
`224.0.0.13` (`ALL-PIM-ROUTERS`) with Time to Live (TTL) `1` (RFC 7761 §4.9).

```figure
type: header
title: "PIMv2 common header (RFC 7761 §4.9)"
fields:
  - {name: "PIM Version", short: "Ver", bits: 4, value: 2, about: "Always 2 for PIMv2"}
  - {name: "Type", bits: 4, highlight: true, about: "Message type: 0 Hello, 1 Register, 2 Register-Stop, 3 Join/Prune, 5 Assert"}
  - {name: "Reserved", bits: 8, value: 0, about: "Set to 0 on transmission, ignored on receipt"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the PIM message (first 8 bytes only for Register)"}
```

- **Hello (type 0):** Sent every `30 s` (Holdtime `105 s`) to discover PIM neighbors and elect a
  **Designated Router (DR)** on multi-access Local Area Networks (LANs) (highest DR Priority, default
  `1`; highest IP breaks ties, §4.3.2).
- **Register (type 1) and Register-Stop (type 2):** Unicast between the source's **First-Hop Router
  (FHR)** and the RP (§4.4).
- **Join/Prune (type 3):** Multicast to `224.0.0.13` every `60 s` (Holdtime `210 s`, §4.11) to build
  and refresh trees.
- **Assert (type 5):** Elects one forwarder if two routers transmit the same stream onto a shared LAN
  (§4.6).

### Shared tree `(*,G)`, Register/Register-Stop and shortest-path tree switchover

In **Any-Source Multicast (ASM)**, receivers ask only for a group `G` via Internet Group Management
Protocol (IGMP) and do not know who sends to it. Every router agrees on a **Rendezvous Point (RP)**:

1. **Shared tree `(*,G)`:** The receiver's **Last-Hop Router (LHR)** sends a PIM **Join `(*,G)`**
   (carrying the RP address with flags `S` Sparse, `W` Wildcard, `R` RP-tree, written `(SWR)`) hop by
   hop toward the RP, forming the **Rendezvous Point Tree (RPT)** or **shared tree**.
2. **Register and Register-Stop:** When `src` starts sending, the FHR encapsulates native multicast
   packets in unicast **PIM Register** messages to the RP. The RP decapsulates them down the shared
   tree, sends a native **PIM Join `(S,G)`** toward the FHR, and once native packets arrive sends a
   **Register-Stop**. The FHR then starts its **Register-Suppression Timer** (`60 s`) and sends a
   **Null-Register** probe `5 s` before it expires to check whether encapsulation is needed again.
3. **Shortest-Path Tree (SPT) switchover:** As soon as the LHR receives the first packet on `(*,G)`, it
   learns the source IP `S`. Unless policy forbids it (`SwitchToSptDesired`, RFC 7761 §4.2.1), the LHR
   sends a **Join `(S,G)`** directly along its RPF path toward `S`. Once native packets arrive on the
   new **Incoming Interface (IIF)** (setting the SPT-bit `T`), the LHR sends a **Prune `(S,G,rpt)`**
   (flags `SR`) toward the RP so duplicates stop flowing down the shared tree while `(*,G)` stays up
   for any future sources.

### Reading the `show` output in this lab

| Command | Field / Flag | Meaning |
|---|---|---|
| `show ip mroute` | `Source` / `Group` | `*` for a shared tree `(*,G)`, or a specific source IP for an SPT `(S,G)` |
| | `Flags` | `S` Sparse, `C` directly Connected receiver, `F` FHR Register flag, `T` SPT-bit (packets received on SPT), `P` Pruned (no active outgoing interface), `R` RPT-bit (pruned on shared tree) |
| | `Proto` | How the outgoing interface was learned: `IGMP`, `PIM`, `STAR` (inherited from `(*,G)`), or `none` (pruned) |
| | `Input` / `Output` | RPF Incoming Interface (`lo` on the RP for `(*,G)`) and Outgoing Interface List (OIL); `pimreg` is FRR's virtual register interface |
| `show ip pim upstream` | `Iif` / `State` | RPF incoming interface (`Unknown` if RPF fails); `J` Joined, `NotJ` Not Joined, `RegP` Register-Pruned (suppressed) |
| | `JoinTimer` / `RSTimer` / `KATimer` | Countdown to next `60 s` Join refresh, Register-Suppression timer, and `(S,G)` Keepalive timer (`210 s`) |

## Before you start

- `mcast-reading-pim-and-rpf`: RPF, PIMv2 messages, shared trees, Register/Register-Stop and SPT
  switchover.
- `mcast-igmp-mld`: how `h1` tells `r3` which groups it wants.
- `ospf-lsdb-spf`: OSPF, which fills the unicast table PIM relies on.

## Part 1 — The rendezvous point and the shared tree

### The idea

`r3` knows `h1` wants `239.1.1.1`, but not who sends it. `r1` knows `src` sends it, but not who
wants it. Neither can find the other: there is no "directory" of sources in the Internet Protocol (IP). Sparse mode's answer
is a meeting place every router agrees on in advance, the rendezvous point. Receivers' routers join
towards it, sources' routers tell it about their traffic, and it brings the two together (Request for
Comments (RFC) 7761 §3.1–3.2).

It's like a lost-and-found desk: you don't know who found your bag, the finder doesn't know you, but
you both know where the desk is.

### How it works

1. **Join.** `r3` sends a PIM *join* for (\*, 239.1.1.1), "any source, this group", one hop towards
   the RP. Each router on the way creates state and passes it on. The result is the **shared tree**,
   rooted at the RP.
2. **Register.** `r1`, the router on the source's local area network (LAN), wraps each of `src`'s packets in a unicast
   *register* message to the RP (§4.4). It does this without knowing whether anyone listens.
3. **Join towards the source.** The RP unwraps the packets and sends them down the shared tree. It
   also joins (S,G) = (192.168.1.10, 239.1.1.1) towards `r1`, so native multicast can flow to it.
4. **Register-stop.** Once native packets arrive, the RP tells `r1` to stop wrapping (§3.2).

A router accepts the group's packets only if it knows the RP for that group. A join for a group
with no RP has nowhere to go, and a register has no address to go to. That's today's problem:

```on:r3
show ip pim rp-info
show ip mroute
```

The table is empty, and `show ip mroute` has no (\*,G) entry despite the IGMP report.

```show
title: Join, register, register-stop
text: Live once you do Task 1 (r1–r2 link, PIM), or press Simulate.
live:
  link: r1:eth2
  filter: pim
  match: Register|Join
simulate:
  - {path: [r3, r2], label: "join (*,239.1.1.1)", color: "#1c7ed6", at: 0}
  - {path: [src, r1], label: "channel 1", color: "#e8590c", at: 1}
  - {path: [r1, r2], label: "register (wrapped)", color: "#e8590c", at: 1.7}
  - {path: [r2, r3, h1], label: "channel 1", color: "#e8590c", at: 2.6}
  - {path: [r2, r1], label: "join (S,G)", color: "#1c7ed6", at: 3.2}
  - {path: [r1, r2], label: "native multicast", color: "#e8590c", at: 4.2}
  - {path: [r2, r1], label: "register-stop", color: "#c92a2a", at: 5}
```

**Predict:** after you configure the RP, which routers will hold (\*,G) state, and which (S,G)?

**Task 1.** Tell all three routers that `r2`'s loopback is the RP for `239.0.0.0/8`. On `r1`:

```on:r1
configure terminal
router pim
 rp 10.255.0.2 239.0.0.0/8
exit
end
show ip pim rp-info
```

```vendors
junos:
  cmd: show pim rps
  doc: https://juniper.net/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html
```

Do the same on `r2` and `r3`. Then look at the tree from each end:

```on:r3
show ip mroute
show ip pim upstream
```

```on:r2
show ip mroute
```

### What happened

```text
r2:
 Source        Group      Flags  Proto  Input  Output  TTL
 *             239.1.1.1  S      PIM    lo     eth2    1
 192.168.1.10  239.1.1.1  ST     STAR   eth1   eth2    1
r3:
 *             239.1.1.1  SC     IGMP   eth1   pimreg  1
                                 IGMP          eth3    1
```

**Watch PIM messages on r1** in **Tests** (or **Flows → History**, which records PIM from the start)
shows the four steps in order: two `Register` messages, a `Join / Prune` from
`r2`, then `Register Stop` for each group. `r2` holds the shared tree (\*,G), entering on `lo`
because the RP is the root, and (S,G) from `r1` on `eth1`. `r3` has only (\*,G), coming in from `r2`.
Channel 1 reaches `h1` (**Watch channel 1 on h1** in **Tests**).

The flags and columns carry the story: on `r2`, `(*, 239.1.1.1)` enters on `lo` (the RP is the root of
the shared tree) with `Proto PIM` and `Output eth2` (toward `r3`), while `(192.168.1.10, 239.1.1.1)`
has `Flags ST` (Sparse, SPT-bit set — native packets arrived on `eth1`) and `Proto STAR` (its outgoing
interface `eth2` was inherited from `(*,G)`). On `r1`, `F` means "I register for this source". On `r3`,
`C` means "a directly connected receiver asked via IGMP", and `pimreg` is FRR's virtual register
interface (used only if `r3` had a local source to register).

## Part 2 — Reverse Path Forwarding, and the switch to the shortest path

### The idea

The shared tree works, but look at the path: `src` → `r1` → `r2` → `r3`, when `r1` and `r3` are
directly connected. Once `r3` has seen a packet, it knows the source's address and can join
straight towards it. That's the **shortest-path tree** (S,G), and FRR, like most routers, switches
to it on the very first packet (RFC 7761 §4.2.1 leaves the policy to the implementation).

### How it works: Reverse Path Forwarding

"Towards the source" means the **Reverse Path Forwarding (RPF)** interface: the one this router's
unicast table would use to reach the source. PIM has no routing of its own (that's the "protocol
independent"); it asks the unicast table. Two jobs depend on the answer (§4.2):

- **Where joins go.** An (S,G) join goes out of the RPF interface, to the PIM neighbor there.
- **Which packets are accepted.** A packet for (S,G) is accepted only on the RPF interface. Arriving
  anywhere else, it is dropped, which is what stops copies looping round a ring forever.

```mermaid
flowchart TD
  A["packet from 192.168.1.10 arrives"] --> B{"on the interface my route to 192.168.1.10 uses?"}
  B -->|yes| C["copy to every outgoing interface"]
  B -->|no| D["drop"]
```

Ask `r3` what its RPF interface for `src` is, and whether PIM runs there:

```on:r3
show ip rpf 192.168.1.10
show ip pim neighbor
show ip pim upstream
```

```vendors
junos:
  cmd: show multicast rpf
  doc: https://juniper.net/documentation/en_US/junos12.3/topics/reference/command-summary/show-multicast-rpf.html
```

```text
(192.168.1.10, 0.0.0.0) --- Nexthop Lookup failed, no usable routes returned.

 Iif      Source        Group      State  Uptime    JoinTimer  RSTimer   KATimer   RefCnt
 eth1     *             239.1.1.1  J      00:00:15  00:00:46   --:--:--  --:--:--  1
 Unknown  192.168.1.10  239.1.1.1  NotJ   00:00:11  --:--:--   --:--:--  00:03:18  1
```

The unicast route to `src` points at `eth2`, the direct link, but `eth2` has no PIM, so FRR finds no
usable RPF neighbor: (S,G) has `Iif Unknown` and stays `NotJ`, not joined. `r3` wanted to switch,
couldn't, and stayed on the shared tree. The stream still flows, the long way round.

**Predict:** you turn PIM on at both ends of the direct link. Which messages cross which links, and
which router stops sending channel 1 to `r3`?

```show
title: The switch to the shortest-path tree
text: Simulated. The steps after Task 2.
tables:
  "r3: where channel 1 comes in":
    columns: [entry, in on]
    rows:
      - ["(*,G)", "eth1 (r2)"]
      - ["(S,G)", "unknown"]
simulate:
  - caption: Today channel 1 follows the shared tree, src → r1 → r2 → r3.
    send:
      - {path: [src, r1, r2, r3, h1], label: "channel 1", color: "#e8590c"}
  - caption: With PIM on the direct link, r3 finds an RPF neighbor and joins (S,G) straight to r1.
    send:
      - {from: r3, to: r1, label: "join (S,G)", color: "#1c7ed6"}
    tables: {"r3: where channel 1 comes in": {set: [["(S,G)", "eth2 (r1)"]]}}
  - caption: r1 now sends a copy on the direct link. Packets reach r3 twice for a moment.
    send:
      - {path: [r1, r3], label: "channel 1", color: "#e8590c"}
      - {path: [r1, r2, r3], label: "channel 1", color: "#e8590c"}
  - caption: r3 prunes this source off the shared tree, and r2, with no one left, prunes itself off r1.
    send:
      - {from: r3, to: r2, label: "prune (S,G,rpt)", color: "#c92a2a"}
      - {from: r2, to: r1, label: "prune (S,G)", color: "#c92a2a", at: 0.8}
  - caption: Channel 1 now takes the short path. The shared tree stays up, ready for new sources.
    send:
      - {path: [src, r1, r3, h1], label: "channel 1", color: "#e8590c"}
```

**Task 2.** Turn on PIM on the direct link, at both ends. On `r1`:

```on:r1
configure terminal
interface eth3
 ip pim
exit
end
```

and on `r3`:

```on:r3
configure terminal
interface eth2
 ip pim
exit
end
show ip pim neighbor
show ip mroute
show ip pim join
```

```vendors
junos:
  cmd: show pim join
  doc: https://juniper.net/documentation/en_US/junos13.1/topics/reference/command-summary/show-pim-join.html
```

Run **Which link carries channel 1?** in **Tests** before and after.

### What happened

```text
r3:
 192.168.1.10  239.1.1.1  ST     STAR   eth2   eth3    1    00:00:20
r2:
 192.168.1.10  239.1.1.1  SRP    none   eth1   none    0    --:--:--
```

A capture on `r3` shows its two messages. First a join out of `eth2`, upstream neighbor `10.0.3.0`
(`r1`), `joined source: 192.168.1.10(S)`. Then, out of `eth1` to `r2`, a join that keeps the shared
tree (`10.255.0.2(SWR)`: the RP, wildcard, RP-tree) together with `pruned source:
192.168.1.10(SR)`: "on the shared tree, I don't want this source any more" (RFC 7761 §3.5). `r2`'s
(S,G) is now `P`runed with `R`: no outgoing interface. On `r1`, the (S,G) output moved from `eth2`
to `eth3`.

The shared tree didn't go away: `r3` still has (\*,G) to `r2`, so a second source for the same group
would be found the same way. The data simply moved to the shorter tree. And the RPF check moved
with the route: `show ip rpf 192.168.1.10` now answers `Nexthop 10.0.3.0 Interface eth2`.

### What if the direct link fails?

PIM follows unicast, so a failure is an OSPF event first. Pull the cable and look:

```console
labctl link mcast-pim-sm r1:eth3 down
```

```on:r3
show ip rpf 192.168.1.10
show ip mroute 239.1.1.1
```

OSPF reroutes `src` via `r2`, the RPF interface becomes `eth1`, and `r3` sends its (S,G) join there:
channel 1 keeps flowing through `r2`, now on a shortest-path tree that happens to pass the RP. Bring
the link back (`labctl link mcast-pim-sm r1:eth3 up`) and it moves back to `eth2`.

## Part 3 — Staying on the shared tree

### The idea

Switching on the first packet suits a few big streams. With thousands of sources that each send a
packet now and then, think stock tickers or sensors, every receiver's router would hold (S,G) state
for each of them. Staying on the shared tree keeps just one (\*,G) per group, at the cost of the
detour through the RP. Routers let you choose per group: the switchover threshold, where "infinity"
means "never switch".

**Predict:** you set the threshold to infinity for `239.2.2.2` on `r3`. Which router must still
forward channel 2, and which (S,G) state does `r3` keep?

**Task 3.** Keep channel 2 on the shared tree. FRR applies the policy when it builds new state, so
clear the old trees and have `r3` ask `h1` again:

```on:r3
configure terminal
ip prefix-list STAY-SHARED seq 5 permit 239.2.2.2/32
router pim
 spt-switchover infinity-and-beyond prefix-list STAY-SHARED
exit
end
clear ip mroute
clear ip igmp interfaces
```

Wait about 15 seconds for `h1`'s reports, then:

```on:r3
show ip mroute
```

```on:r2
show ip mroute
```

### What happened

```text
r3:
 *             239.1.1.1  SC     IGMP   eth1   pimreg  1    00:00:09
                                 IGMP          eth3    1
 192.168.1.10  239.1.1.1  S      STAR   eth2   eth3    1    00:00:09
 *             239.2.2.2  SC     IGMP   eth1   eth3    1    00:00:09
```

Channel 1 rebuilt its shortest-path tree on `eth2`. Channel 2 has only (\*,G): its packets come in on
`eth1` from `r2`, which keeps (S,G) for `239.2.2.2` with `r3` as output, while its (S,G) for
`239.1.1.1` stays pruned. For a while you lost both channels: `clear ip mroute` also dropped the
groups `h1` had reported, which is why you made `r3` query again. Clearing state on a production
router is an outage, so policies like this are best set before the first viewer arrives.

## Implementation notes

- **FRR switches on the first packet** (`SwitchToSptDesired` always true, RFC 7761 §4.2.1) unless
  `spt-switchover infinity-and-beyond` says otherwise. The RFC leaves this policy to each
  implementation, so check the default on other platforms before you rely on it.
- **An RPF interface without PIM.** FRR reports a lookup failure and `Iif Unknown` rather than
  joining out of the interface anyway, and the receiver stays on the shared tree. If the route to
  the RP also pointed at that interface, even the (\*,G) join would fail and nothing would arrive.
- **`pimreg`** is FRR's virtual register interface: (\*,G) lists it so the router could register
  if a local source appeared. **Holdtime 3m30s** in the captured joins is RFC 7761's 210-second
  J/P holdtime, 3.5 × the 60-second join interval (§4.11).

## Verify

```console
labctl check mcast-pim-sm
```

## Further consideration

1. The RP sits on the data path for every new source until receivers switch. Where would you put it
   in a real network, and what happens to traffic during the first second of a new stream if it's
   far away?
2. Two routers share the receivers' LAN and both hear the IGMP report. How does PIM make sure only
   one of them joins and forwards, and what happens if both do for a moment?
3. You add a static unicast route on `r3` for `192.168.1.0/24` pointing at `r2`, for an unrelated
   reason. What changes for multicast, and how would you notice?
4. Why does the shared tree need (S,G,rpt) prunes at all, instead of letting `r3` simply ignore the
   duplicate packets arriving from `r2`?

## Reference

- [RFC 7761 §3.1–3.5](https://www.rfc-editor.org/rfc/rfc7761#section-3): the shared tree, register-stop, the shortest-path tree, and (S,G,rpt) prunes (Parts 1–3)
- [RFC 7761 §4.2, §4.2.1, §4.3, §4.6](https://www.rfc-editor.org/rfc/rfc7761#section-4.2): data forwarding, the RPF check, the last-hop switch to the shortest-path tree, DR election and Assert (Concepts, Parts 2 and 3)
- [RFC 7761 §4.4, §4.5, §4.9](https://www.rfc-editor.org/rfc/rfc7761#section-4.4): register, join/prune and PIMv2 packet formats (Concepts, Parts 1 and 2)
- [RFC 7761 §4.11](https://www.rfc-editor.org/rfc/rfc7761#section-4.11): timer values, the 210-second join/prune holdtime (Implementation notes)
- [FRR: PIM](https://docs.frrouting.org/en/latest/pim.html): `rp`, `spt-switchover`, `show ip mroute`, `show ip rpf`, `clear ip mroute` (Tasks 1–3)
- [Juniper: show pim rps](https://juniper.net/documentation/en_US/junos12.3/topics/reference/command-summary/show-pim-rps.html) and [show multicast rpf](https://juniper.net/documentation/en_US/junos12.3/topics/reference/command-summary/show-multicast-rpf.html): the same views on Junos
