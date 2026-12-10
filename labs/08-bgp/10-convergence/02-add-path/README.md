# Eliminating Route-Reflector path hiding with ADD-PATH

## Scenario

Both `pe2` and `pe3` now monitor `ce` with sub-second Bidirectional Forwarding Detection (BFD), yet `pe1` (Nokia SR Linux, Autonomous System (AS) 65000) still sees only **one** path to `192.168.2.0/24` (via `pe2`) because Route Reflector (RR) `rr1` (FRRouting (FRR)) hides `pe3`'s equal-cost backup. In this lab you enable Border Gateway Protocol (BGP) `ADD-PATH` (Request for Comments (RFC) 7911) between `rr1` and `pe1` and install both exits as 2-way Internal Border Gateway Protocol (iBGP) Equal-Cost Multi-Path (ECMP).

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `pe1` | SR Linux | West Provider Edge (PE), AS 65000 | `10.255.0.1/32` | `e1-1` → `rr1`, `e1-2` → `pe2`, `e1-3` → `pe3` |
| `rr1` | FRR | Route reflector, AS 65000 | `10.255.0.10/32` | `eth1` → `pe1`, `eth2` → `pe2`, `eth3` → `pe3` |
| `pe2`, `pe3` | FRR | North / South exit PEs, AS 65000 | `10.255.0.2/32`, `.3/32` | Both reach `ce` (`192.168.2.0/24`) |

## Concepts for this lab

With sub-second BFD protecting `pe2–ce` and `pe3–ce` (`bgp-convergence-bfd`), `pe2` withdraws `192.168.2.0/24` in under a second if its customer link dies. Yet `pe1` still cannot load-share across `pe2` and `pe3` — and still suffers a control-plane convergence delay on failure — because of **Route-Reflector path hiding**.

Why does a Route Reflector hide backup paths? In standard BGP (Request for Comments (RFC) 4271), every route in an `UPDATE` is keyed solely by its Network Layer Reachability Information (NLRI, the prefix). If `rr1` sent a second `UPDATE` for `192.168.2.0/24`, `pe1` would treat it as an implicit replacement and overwrite the first path. Therefore `rr1` reflects **only its single best path** (`pe2`, winning on lower `ORIGINATOR_ID 10.255.0.2 < 10.255.0.3`) and hides `pe3`. If `pe2–ce` dies, `pe1` must wait for `pe2 → rr1` withdrawal, `rr1` best-path re-computation, `rr1 → pe1` new `UPDATE`, and `pe1` Forwarding Information Base (FIB) reprogramming.

**BGP Advertisement of Multiple Paths (`ADD-PATH`, RFC 7911)** eliminates path hiding in three steps:

1. **Negotiate Capability Code `69` (`ADD_PATH`) in `OPEN`:** Each peer advertises `(AFI, SAFI, Send/Receive)` flags (`1` = receive, `2` = send, `3` = both). Here `pe1` advertises `1` (*receive*, from `add-paths receive true`) and `rr1` advertises `3` (*both*: FRR offers receive by default, and `addpath-tx-all-paths` adds send) for Internet Protocol version 4 (IPv4) unicast.
2. **Prepend a 4-byte Path Identifier (`Path-ID`) to every NLRI:** `rr1` assigns a locally unique 32-bit `Path-ID` to each candidate path. In one run of this lab it sent `(Path-ID 2, 192.168.2.0/24, NH=10.255.0.2)` and `(Path-ID 3, 192.168.2.0/24, NH=10.255.0.3)`; the numbers are `rr1`'s own choice, so yours may differ. Because the keys differ, `pe1` stores **both** paths in `Adj-RIB-In` and can later receive a withdrawal for `pe2`'s Path-ID without disturbing `pe3`'s.
3. **Install multiple exits in the FIB:** Because `pe1`'s Intermediate System to Intermediate System (IS-IS) cost to `pe2` (`20`) and `pe3` (`20`) is equal, enabling `ibgp maximum-paths 2` installs both exits for Equal-Cost Multi-Path (ECMP) load sharing (and in active/standby designs with different `LOCAL_PREF`, `ADD-PATH` feeds BGP Prefix Independent Convergence (PIC) Edge, which pre-installs the backup so failover happens locally; how fast depends on the platform's forwarding hardware).

```figure
type: header
title: One ADD-PATH NLRI entry
note: "Layout from RFC 7911 §3."
fields:
  - {name: Path Identifier, bits: 32, highlight: true, about: "Number that tells apart several paths to the same prefix"}
  - {name: Length, bits: 8, about: "Prefix length in bits"}
  - {name: Prefix, bits: var, about: "The prefix itself, padded to a whole number of bytes"}
```

Keep the memory trade-off in mind: `addpath-tx-all-paths` multiplies Routing Information Base (RIB) state by the number of redundant exits, so large networks use `addpath-tx-bestpath-per-AS` or `send-max 2` to capture failover diversity without flooding every client with 20 identical paths. Remember also that changing `ADD-PATH` capability requires renegotiating `OPEN`, so `pe1–rr1` briefly resets to exchange Capability `69` before both paths arrive. In `pe1`'s `show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail`, watch `Received Paths` rise from `1` to `2` (with `Tie Break Reason : originator-id` on `Path 2`), and verify both `ethernet-1/2.0` and `ethernet-1/3.0` appear in `route-table ipv4-unicast`. See `bgp-reading-mpbgp-and-convergence` for the full convergence toolkit.

## Before you start

- `bgp-convergence-bfd`: BFD for BGP.

## Route-reflector path hiding and `ADD-PATH` (Advertisement of Multiple Paths)

Inspect `192.168.2.0/24` on `pe1` before changing anything:

```on:pe1
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail
```

Even though `pe2` and `pe3` both advertise `192.168.2.0/24` to `rr1` with identical attributes, `pe1` sees **`Received Paths: 1`** (`10.255.0.2` only). Standard BGP (RFC 4271) keys each route solely by its Network Layer Reachability Information (NLRI, the prefix), so sending a second `UPDATE` for the same prefix overwrites the first. `rr1` therefore picks one winner (`pe2`, lowest `ORIGINATOR_ID 10.255.0.2 < 10.255.0.3`) and hides `pe3`.

Step through what the reflector knows and what it can tell `pe1`, before Task 1:

```show
title: rr1 knows two exits, pe1 hears of one
text: Simulated. The starting state, without ADD-PATH.
tables:
  "192.168.2.0/24 paths":
    columns: [router, via pe2, via pe3]
    rows:
      - [rr1, "-", "-"]
      - [pe1, "-", "-"]
simulate:
  - caption: pe2 and pe3 both learn 192.168.2.0/24 from ce and send it to rr1 with themselves as next hop.
    send:
      - {from: pe2, to: rr1, label: "NH 10.255.0.2", color: "#2b8a3e"}
      - {from: pe3, to: rr1, label: "NH 10.255.0.3", color: "#2b8a3e"}
    tables: {"192.168.2.0/24 paths": {set: [[rr1, "yes (best)", "yes"]]}}
  - caption: rr1 picks pe2 on the lower ORIGINATOR_ID. Without Path Identifiers, a second UPDATE for the same prefix would overwrite the first, so rr1 reflects only its best.
    send: [{from: rr1, to: pe1, label: "NH .2 only", color: "#2b8a3e"}]
    tables: {"192.168.2.0/24 paths": {set: [[pe1, "yes", "hidden"]]}}
```

**BGP `ADD-PATH` (RFC 7911)** fixes path hiding by attaching a 4-byte **Path Identifier (`Path-ID`)** to every advertised prefix, so multiple paths for `192.168.2.0/24` coexist in `pe1`'s `Adj-RIB-In` (Adjacent Routing Information Base In):

```mermaid
flowchart LR
  PE2["pe2 (.2)"] -->|NH=.2| RR["rr1 (ADD-PATH tx)"]
  PE3["pe3 (.3)"] -->|NH=.3| RR
  RR -->|"id=2 NH=.2<br/>id=3 NH=.3"| PE1["pe1 (ADD-PATH rx)<br/>2-way iBGP ECMP"]
```

With both paths in `pe1`'s Routing Information Base (RIB) and `ibgp maximum-paths 2` enabled, `pe1` installs both `pe2` and `pe3` in its Forwarding Information Base (FIB) at once — delivering both ECMP load sharing and instant local failover if either exit fails.

Step through the UPDATE messages once `rr1` can send more than one path:

```show
title: ADD-PATH eliminates RR path hiding (rr1 sends pe2's and pe3's paths under two Path-IDs)
text: After Task 1, rr1 advertises both pe2 and pe3 to pe1 simultaneously, allowing pe1 to install both exits in its FIB.
tables:
  "pe1: 192.168.2.0/24":
    columns: [Path-ID, next hop, in FIB]
    rows: []
simulate:
  - caption: pe2 and pe3 each learn h2's LAN from ce and send it to rr1 over iBGP, with next-hop-self putting their own loopbacks in NEXT_HOP.
    send:
      - {from: pe2, to: rr1, label: "UPDATE 192.168.2.0/24 NH=.2", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65100", NEXT_HOP: 10.255.0.2}, tag: [NLRI, NEXT_HOP]}
      - {from: pe3, to: rr1, label: "UPDATE 192.168.2.0/24 NH=.3", color: "#1c7ed6", at: 0.3, pdu: {proto: BGP UPDATE, NLRI: 192.168.2.0/24, AS_PATH: "65100", NEXT_HOP: 10.255.0.3}, tag: [NLRI, NEXT_HOP]}
  - caption: Without ADD-PATH, a second UPDATE for the same prefix would replace the first. With it, each NLRI carries a 4-byte Path-ID, so rr1 sends pe2's path as one Path-ID (2 in our run)...
    send:
      - {from: rr1, to: pe1, label: "ADD-PATH id=2 NH=.2", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Path-ID: "2", NLRI: 192.168.2.0/24, NEXT_HOP: 10.255.0.2}, tag: [Path-ID, NEXT_HOP]}
    tables: {"pe1: 192.168.2.0/24": {set: [["2", 10.255.0.2, "yes"]]}}
  - caption: ...and pe3's as another (3 in our run). pe1 keeps both, and with ibgp maximum-paths 2 it installs both next hops in its FIB.
    send:
      - {from: rr1, to: pe1, label: "ADD-PATH id=3 NH=.3", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Path-ID: "3", NLRI: 192.168.2.0/24, NEXT_HOP: 10.255.0.3}, tag: [Path-ID, NEXT_HOP]}
    tables: {"pe1: 192.168.2.0/24": {set: [["3", 10.255.0.3, "yes"]]}}
```

**Predict:** Once `rr1` sends both paths to `pe1`, what `Tie Break Reason` will SR Linux print on `Path 2` (`10.255.0.3`)?

**Task 1.** Enable `ADD-PATH` transmit on `rr1` toward `pe1` (`addpath-tx-all-paths`), and enable `ADD-PATH` receive plus 2-way iBGP multipath on `pe1` (SR Linux):

```on:rr1
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.1 addpath-tx-all-paths
 exit-address-family
exit
end
```

```on:pe1
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast add-paths receive true
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ibgp maximum-paths 2
commit now
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 unicast
      bgp additional-paths select all
      neighbor 10.255.0.1 additional-paths send
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-neighbor-0.html
```

Inspect `192.168.2.0/24` in `pe1`'s BGP RIB and system route table:

```on:pe1
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

`pe1` now reports `Received Paths: 2` (`10.255.0.2` and `10.255.0.3`, with `Tie Break Reason : originator-id` on `Path 2`) and installs both `ethernet-1/2.0` and `ethernet-1/3.0` in its FIB.

**Try breaking it (optional):** Start **Steady ping h1 → h2 (60 s)** in **Tests**, right-click `pe2–ce` to **Take link down (pull the cable)**, watch traffic stay alive via `pe3`, then **Bring link up** before checking.

### What happened

`rr1` and `pe1` renegotiated `OPEN` with Capability 69 (`ADD_PATH`) and `rr1` sent two separate `UPDATE` NLRIs with distinct 4-byte Path-IDs so `pe1` kept both in `Adj-RIB-In`. Because `pe1`'s Intermediate System to Intermediate System (IS-IS) cost to `10.255.0.2` (`20`) and `10.255.0.3` (`20`) is equal, `ibgp maximum-paths 2` installed both exits into the FIB immediately.

```show
title: Two paths in pe1's FIB, and a local failover
text: Simulated. ADD-PATH after Task 1, then the optional link-down test.
tables:
  "pe1: FIB for 192.168.2.0/24":
    columns: [next hop, interface]
    rows: []
simulate:
  - caption: rr1 sends both paths, each under its own Path-ID (2 via pe2 and 3 via pe3 in our run). Both IS-IS costs are 20, so pe1 installs both.
    send:
      - {from: rr1, to: pe1, label: "id 2 NH .2", color: "#2b8a3e"}
      - {from: rr1, to: pe1, label: "id 3 NH .3", color: "#2b8a3e", at: 0.4}
    tables: {"pe1: FIB for 192.168.2.0/24": {set: [["10.255.0.2", "ethernet-1/2.0"], ["10.255.0.3", "ethernet-1/3.0"]]}}
  - caption: Flows from h1 are hashed across both exits.
    send:
      - {path: [h1, pe1, pe2, ce, h2], label: flow A, color: "#e8590c"}
      - {path: [h1, pe1, pe3, ce, h2], label: flow B, color: "#e8590c", at: 0.4}
  - caption: You pull the pe2–ce cable. pe2 loses its eBGP route and withdraws it; pe1 drops pe2's Path-ID and keeps the path via pe3 it already had, with no new best path to wait for.
    links: {pe2:eth3: down}
    send: [{from: rr1, to: pe1, label: "WITHDRAW id 2", color: "#c92a2a"}]
    tables: {"pe1: FIB for 192.168.2.0/24": {del: ["10.255.0.2"]}}
  - caption: Every flow now leaves through pe3. Bring the link back up before checking.
    send: [{path: [h1, pe1, pe3, ce, h2], label: "all flows", color: "#e8590c"}]
    links: {pe2:eth3: up}
```

<details class="deeper"><summary>Going deeper: ADD-PATH capability negotiation</summary>

Peers agree on `ADD-PATH` in their `OPEN` messages, one direction at a time. Each side lists, per Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI), whether it can receive extra paths, send them, or both. Capability Code `69` carries one 4-byte entry per address family (RFC 7911 §4):

```figure
type: header
title: The ADD-PATH capability entry rr1 sends in its OPEN
note: "Layout from RFC 7911 §4; value captured with tcpdump on rr1 eth1 in a run of this lab."
fields:
  - {name: Address Family Identifier, short: AFI, bits: 16, value: "1 (IPv4)", about: "same numbering as Multiprotocol BGP (RFC 4760)"}
  - {name: Subsequent Address Family Identifier, short: SAFI, bits: 8, value: "1 (unicast)"}
  - {name: Send/Receive, bits: 8, value: "3 (both)", highlight: true, about: "1 = can receive, 2 = can send, 3 = both"}
```

In the capture, `rr1`'s entry is `00 01 01 03` and `pe1`'s is `00 01 01 01`: `pe1` says only "I can receive" (from `add-paths receive true`). Any Send/Receive value other than 1, 2 or 3 makes the receiver treat the whole capability as not understood and ignore it. A speaker that supports several address families puts all their entries in one Capability 69, not one capability each.

The rule for one direction (RFC 7911 §5): a speaker may send several paths only if it advertised `2` or `3` **and** the peer advertised `1` or `3` for that AFI/SAFI. Here `rr1` → `pe1` qualifies (`3` and `1`), so `rr1` sends Path IDs. `pe1` → `rr1` does not: `pe1` never offered to send, so its UPDATE messages to `rr1` carry plain NLRI without Path IDs. Each direction of one session can use a different NLRI format.

Three more rules from §5 matter in practice:

- A new advertisement for the same prefix **and** the same Path ID replaces the old one, just as a plain UPDATE replaces a plain prefix in RFC 4271.
- A withdrawal for a Path ID the receiver has never seen should be silently ignored.
- When a speaker sends several paths, it should include its own best path among them, unless that path came from the same neighbor.

Turning the capability on changes what was agreed in `OPEN`, so it needs a new session. In the capture, `rr1`'s change and `pe1`'s commit each reset the `rr1`–`pe1` session, and the reflected routes arrived again once it was back up.

</details>

<details class="deeper"><summary>Going deeper: the same prefix twice, byte by byte</summary>

Without ADD-PATH, IPv4 NLRI is a length byte and the prefix bytes: `192.168.2.0/24` is `18 C0 A8 02` (4 bytes). With ADD-PATH negotiated for IPv4 unicast, every entry starts with the 4-byte Path Identifier (RFC 7911 §3). These are the bytes `rr1` sent in a captured run of this lab (the IDs change from run to run):

| Path | Bytes on the wire |
| --- | --- |
| Path-ID 2 via `pe2` | `00 00 00 02` `18 C0 A8 02` |
| Path-ID 3 via `pe3` | `00 00 00 03` `18 C0 A8 02` |

The two paths have different next hops, so they can't share one UPDATE message: an UPDATE has exactly one set of attributes, and the next hop is one of them. `rr1` sends two UPDATE messages, each with its own `NEXT_HOP`, `ORIGINATOR_ID` and `CLUSTER_LIST`. In the capture both were 88 bytes and both also carried `198.51.100.0/24`, under Path IDs 4 and 5: one UPDATE holds every prefix that shares the same attributes, and each prefix in it has its own Path ID.

Withdrawals name the Path ID too. When `pe2` loses `ce`, `rr1` withdraws `pe2`'s entry (`00 00 00 02 18 C0 A8 02` with the IDs above) and `pe1` removes only that path, keeping `pe3`'s.

The receiver can't tell from the bytes whether a Path ID is present, so the encoding is fixed by the capability exchange in `OPEN` (RFC 7911 §3–4). In standard BGP, changing it means a new session; FRR's optional `neighbor PEER capability dynamic` can enable or disable ADD-PATH without a reset (FRR BGP documentation).

</details>

<details class="deeper"><summary>Going deeper: which paths a reflector should send</summary>

RFC 7911 defines how to carry several paths, not which ones. RFC 7964 discusses sending all available paths (§3) or the best path per neighboring AS (§4); implementations add a best-N option:

| Mode | What clients get | Cost |
| --- | --- | --- |
| All paths (RFC 7964 §3; FRR `addpath-tx-all-paths`, used here) | Every path `rr1` has | Grows with the number of exits for every prefix |
| Best N (FRR `addpath-tx-best-selected N`; SR Linux `send-max N`) | The N best paths | Fixed and small; enough for one backup |
| Best per neighboring AS (RFC 7964 §4 "group best"; FRR `addpath-tx-bestpath-per-AS`) | One path per neighboring Autonomous System (AS) | Gives diversity across providers, not across exits to the same one |

Two rules hold whatever the mode. The client still runs its own best-path selection over the paths it receives, so extra paths only help if they survive that selection or serve as backups. And ECMP across them still needs `maximum-paths` for iBGP on the client, which is why the lab sets both.

</details>

<details class="deeper"><summary>Going deeper: what PIC Edge does with the second path</summary>

Having the backup path in BGP isn't enough on its own; the forwarding table has to switch to it quickly. BGP Prefix Independent Convergence (PIC) Edge, described in the IETF draft `draft-ietf-rtgwg-bgp-pic`, does that with a shared, hierarchical forwarding chain:

1. Many prefixes point at one shared forwarding object for their BGP next hops, here `{pe2 primary, pe3 backup}`, instead of each prefix holding its own next hop.
2. When `pe2` becomes unreachable (the Interior Gateway Protocol (IGP) or BFD reports it), the router updates that one object to use `pe3`.
3. Every prefix behind it moves at once, without BGP running best-path again and without rewriting each prefix.

The draft's goal is convergence in a time that doesn't depend on the number of BGP prefixes. The total time still includes how long the router takes to notice the failure (BFD timers or IGP convergence) and how the platform's forwarding table is built; the draft has a section on platforms with limited levels of hierarchy. BGP then converges in the background and settles on the same answer.

</details>

```quiz
question: "Before Task 1, why did `pe1` show `Received Paths: 1` though both `pe2` and `pe3` advertise `192.168.2.0/24`?"
choices:
  - text: "`pe3`'s path failed the next-hop check on `pe1`"
    why: "`pe1` never received `pe3`'s path at all; `rr1` didn't send it."
  - text: "`rr1` can send only its best path: without Path-IDs a second path for the same prefix would overwrite the first"
    correct: true
    why: "Standard BGP keys a route by prefix alone, so the reflector hides every path but its best. ADD-PATH adds a Path-ID to tell them apart."
  - text: "`pe1` keeps only one path per prefix in its Adj-RIB-In"
    why: "Once ADD-PATH is negotiated, `pe1` keeps both in its Adj-RIB-In. The limit was in what it received."
```

```quiz
question: "With both paths installed on `pe1`, the `pe2–ce` link fails. What does `pe1` need to wait for before using `pe3` alone?"
choices:
  - text: "A new best-path run on `rr1` and a fresh UPDATE carrying `pe3`'s path"
    why: "That's the slow way, needed without ADD-PATH. Here `pe1` already holds `pe3`'s path."
  - text: "Only the withdrawal of `pe2`'s path; `pe3`'s path is already in its FIB"
    correct: true
    why: "Removing one ECMP member is a local change, so traffic keeps flowing through `pe3` without a new path arriving."
  - text: "The IS-IS timers to expire"
    why: "IS-IS is unaffected: `pe2`'s loopback is still reachable. It's the BGP route through `pe2` that goes away."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-add-path
```

## Security lens

- Sending `addpath-tx-all-paths` on a route reflector multiplies RIB memory and update volume by the number of redundant exits; an attacker flapping routes on one edge can amplify control-plane churn across every `ADD-PATH` receiver.
- Notice it: inspect received path counts with `show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail` on `pe1`.
- Stop it: cap advertised paths per prefix (such as `addpath-tx-bestpath-per-AS` or `send-max 2`) and never enable `ADD-PATH` on untrusted External Border Gateway Protocol (eBGP) sessions without strict `prefix-limit-received` caps.

## Further consideration

1. Sending `addpath-tx-all-paths` on a route reflector with 20 redundant exit routers sends each client up to 20 paths per prefix instead of one. How does `addpath-tx-bestpath-per-AS` (or `send-max 2` on SR Linux) capture most of the failover benefit at a fraction of the cost?
2. When `pe2` has `LOCAL_PREF 200` and `pe3` has `LOCAL_PREF 100` (active/standby, not ECMP), how does BGP Prefix Independent Convergence (PIC) Edge use `ADD-PATH` to fail over every prefix behind `pe2` at once, and what decides how fast that is on a given platform?

## Reference

- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911): Advertisement of Multiple Paths in BGP (`ADD-PATH`, Capability Code 69)
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `add-paths` and `multipath ibgp`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `addpath-tx-all-paths`
- [RFC 7964](https://www.rfc-editor.org/rfc/rfc7964): Solutions for BGP Persistent Route Oscillation, including ADD-PATH send modes
- [RFC 7911 §3–5](https://www.rfc-editor.org/rfc/rfc7911#section-4): Path Identifier encoding, the ADD-PATH capability tuple and Send/Receive values, the per-direction rule, replacement and unknown-withdrawal handling (Concepts, Going deeper)
- Packet capture of this lab (tcpdump on `rr1` `eth1`, December 2026): Capability 69 entries `00 01 01 03` and `00 01 01 01`, UPDATE NLRI with Path IDs 2 and 3 (Going deeper)
- [FRR BGP documentation, `disable-addpath-rx`](https://docs.frrouting.org/en/latest/bgp.html): FRR accepts additional paths unless told not to (Going deeper)
- [FRR BGP documentation, `neighbor PEER capability dynamic`](https://docs.frrouting.org/en/latest/bgp.html): changes some capabilities without a session reset
- [draft-ietf-rtgwg-bgp-pic](https://datatracker.ietf.org/doc/draft-ietf-rtgwg-bgp-pic/) (revision 24, November 2026, still a draft): BGP Prefix Independent Convergence, §5 platforms with limited levels of hierarchy
- [FRR BGP documentation, ADD-PATH commands](https://docs.frrouting.org/en/latest/bgp.html): `addpath-tx-all-paths`, `addpath-tx-best-selected`, `addpath-tx-bestpath-per-AS`
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `add-paths send-max`
