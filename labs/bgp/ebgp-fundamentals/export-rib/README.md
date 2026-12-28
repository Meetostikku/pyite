# Exporting prefixes and the BGP RIB model

## Before you start

- `bgp-ebgp-fundamentals-timers-liveness`: Border Gateway Protocol (BGP) keepalives and hold-time negotiation. The lab starts with that session up.
- From the lab before that one: what the UPDATE message is for, and what the Established state means.
- The router's own route table: connected routes appear in it as soon as an interface is up.

## Scenario

Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is `established` with 3 s / 9 s timers, yet `[Rx/Active/Tx]` still reads `[0/0/0]`. Each router owns a `/32` loopback and a `/24` customer Local Area Network (LAN), and neither is advertising anything yet. In this lab you build a scoped export policy and watch prefixes move across the BGP routing tables.

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1`, `e1-2` `192.168.2.1/24` → `h2` |

## Concepts for this lab

**The problem.** Your eBGP session between `r1` and `r2` is `established` with negotiated 3 s / 9 s timers (`bgp-ebgp-fundamentals-timers-liveness`), yet no routes are moving. Unlike Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS), BGP never advertises interfaces on its own. Every prefix passes through three tables, each a **Routing Information Base (RIB)**, with a policy gate between them (Request for Comments (RFC) 4271 §3.2):

- **`Adj-RIB-In`:** the raw routes received from one peer, before import policy runs.
- **`Loc-RIB`:** the routes that passed import policy and won best-path selection.
- **`Adj-RIB-Out`:** the routes export policy lets out, to be sent to one peer in `UPDATE` messages.

The section below walks one route through all three.

**What an `UPDATE` carries.** Routes travel in **`UPDATE`** messages (RFC 4271 §4.3). Each has three sections: **Withdrawn Routes**, **Path Attributes**, and **Network Layer Reachability Information (NLRI)**, the advertised prefixes. The attributes appear once per `UPDATE` and apply to every prefix in it. So BGP can pack several prefixes into one message, as long as they share identical attributes.

```figure
type: header
title: BGP UPDATE message body
note: "Layout from RFC 4271 §4.3."
fields:
  - {name: Withdrawn Routes Length, short: Withdrawn Len, bits: 16, about: "Length in bytes of the withdrawn routes"}
  - {name: Withdrawn Routes, bits: var, about: "Prefixes that are no longer reachable"}
  - {name: Total Path Attribute Length, short: Attr Len, bits: 16, about: "Length in bytes of the path attributes"}
  - {name: Path Attributes, bits: var, about: "Properties shared by every prefix announced in this message", highlight: true}
  - {name: Network Layer Reachability Information, short: NLRI, bits: var, about: "The prefixes being announced, as length and prefix pairs", highlight: true}
```

**Four kinds of attribute.** BGP sorts path attributes into four categories:

| Category | Rule |
|---|---|
| **well-known mandatory** | every router understands it, and it must appear in every `UPDATE` that announces a route |
| **well-known discretionary** | every router understands it, but it's optional |
| **optional transitive** | passed on even by a router that doesn't recognize it |
| **optional non-transitive** | dropped by a router that doesn't recognize it |

Every eBGP `UPDATE` that announces a route carries the three well-known mandatory attributes: **`ORIGIN`**, **`AS_PATH`** and **`NEXT_HOP`**. One that only withdraws routes carries no path attributes (RFC 4271 §4.3, §5.1). The section below shows what each attribute says on this lab's routes.

**No policy, no routes.** Under **RFC 8212 §3**, an eBGP peer without an explicit export policy gets **nothing** in its `Adj-RIB-Out`. On SR Linux, BGP's `export-policy` reads the active routes in the network-instance route table directly. So matching a connected prefix in `export-local` is enough to originate it into BGP. FRRouting (FRR) needs a `network` or `redistribute` line first.

**Whom the export gate protects.** An import policy keeps your neighbor's mistakes out of your network. An export policy keeps yours out of theirs. RFC 8212 closes both gates by default because leaks, software defects and configuration slips can all put wrong routes into BGP ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

Its authors also name the limit: nothing protects you from a policy that is explicit but wrong (§4). A policy that lets everything out satisfies the rule and opens the gate again. So the policy you'll write names two prefixes and rejects the rest.

**Where you'll see it.** In `show` output, `advertised-routes` displays `Adj-RIB-Out`, what `r1` sent. `received-routes` displays `Adj-RIB-In`, what arrived from the peer. See `bgp-reading-sessions-and-ribs` for the full pipeline and attribute table.

## The BGP RIB model and outbound policy

Unlike OSPF or IS-IS, BGP doesn't advertise your interfaces just because a neighbor is up. A BGP router keeps three separate RIBs, with policy gates between them (RFC 4271 §3.2):

```mermaid
flowchart TD
  IN["Peer UPDATE"] --> ARI["Adj-RIB-In<br/>raw received routes"]
  ARI -->|import policy| LOC["Loc-RIB<br/>best active routes"]
  LOC -->|export policy| ARO["Adj-RIB-Out<br/>routes to advertise"]
  ARO --> OUT["Peer UPDATE"]
```

- **Adj-RIB-In (Adjacent RIB In):** untouched routes received from one peer, before your import filter runs.
- **Loc-RIB (Local RIB):** routes that passed import policy and won best-path selection.
- **Adj-RIB-Out (Adjacent RIB Out):** routes allowed by export policy to be sent to one peer in `UPDATE` messages (RFC 4271 §4.3).

These are three ways of looking at routes, not necessarily three copies in memory. The RFC leaves a router free to keep one copy with pointers ([RFC 4271 §3.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2)). Read each table as the answer to a question: what did this peer send me, what did I choose, and what am I sending to that peer? When a route is missing, ask the three in order, and the first "no" tells you which gate to look at.

Step through one prefix going through all three RIBs and both gates, using this lab's routers:

```show
title: A route passes three RIBs and two policy gates
text: 192.168.1.0/24 on its way from r1 to r2, before and after Task 1, from one VM run.
simplifies: One prefix of the two r1 sends; r2's own routes and the UPDATE r2 sends back are left out.
scene:
  type: lanes
  from: "bgp-ebgp-fundamentals-export-rib, VM run before and after Task 1, capture on r1 e1-1"
  lanes: [{r1: "r1 (sends)"}, {r2: "r2 (receives)"}]
  slots: [{loc1: "Loc-RIB"}, {exp: "export gate"}, {out: "Adj-RIB-Out"}, {in: "Adj-RIB-In"}, {imp: "import gate"}, {loc2: "Loc-RIB"}]
simulate:
  - caption: "Before Task 1. 192.168.1.0/24 is r1's connected LAN, so it sits in r1's Loc-RIB as u*>, next hop 0.0.0.0 (its own). But there is no export policy, so RFC 8212's default (export-reject-all) stops it at the gate."
    pins: {now: exp}
    mark: {r1.loc1: {text: "u*> (r1's own)", tone: ok}, r1.exp: {text: "no policy: reject", tone: bad}, r1.out: {text: "0 advertised", tone: muted}, r2.in: {text: "0 received", tone: muted}}
  - caption: "Task 1 attaches export-local, which matches the LAN and r1's loopback exactly. Both enter r1's Adj-RIB-Out for 10.0.12.1, with AS_PATH 65001 added on the way out."
    pins: {now: out}
    mark: {r1.exp: {text: "export-local: accept", tone: ok}, r1.out: {text: "2 advertised, [65001]", tone: ok}}
  - caption: "r1 sends one UPDATE carrying both prefixes: ORIGIN IGP, AS_PATH 65001, NEXT_HOP 10.0.12.0. r2 stores them untouched in its Adj-RIB-In: received-routes 2."
    pins: {now: in}
    mark: {r2.in: {text: "received 2", tone: ok}}
  - caption: "r2 has no import policy yet, so the second gate is still shut. Both routes are rejected (Invalid Reason: Rejected_Route), r2's Loc-RIB doesn't use them, and its route table has no 192.168.1.0/24."
    pins: {now: imp}
    mark: {r2.imp: {text: "no policy: rejected 2", tone: bad}, r2.loc2: {text: "not used (<>)", tone: muted}}
```

Every prefix leaving `Adj-RIB-Out` carries three **well-known mandatory** path attributes (RFC 4271 §5.1). When `r1` advertises `192.168.1.0/24` to `r2`, those attributes are:

- **`ORIGIN` = `i`:** how the route entered BGP (`i` for Interior Gateway Protocol (IGP) / locally originated, `e` for legacy Exterior Gateway Protocol (EGP), `?` for incomplete/redistributed).
- **`AS_PATH` = `[65001]`:** the Autonomous Systems (ASes) crossed so far. `r1` prepends `65001` as the route leaves its AS. If `r1` ever receives a route containing its own Autonomous System Number (ASN) `65001`, it rejects it as a loop (RFC 4271 §9).
- **`NEXT_HOP` = `10.0.12.0`:** the Internet Protocol (IP) address `r2` should forward packets to, to reach `192.168.1.0/24`.

Why are zero routes in `Adj-RIB-Out` right now? **RFC 8212 §3** requires an eBGP speaker to advertise **nothing** until you attach an explicit export policy. Without one, SR Linux blocks every prefix from leaving the router.

**Predict:** `r1` has three routes of its own: its loopback `10.255.0.1/32`, its LAN `192.168.1.0/24` and the peering link `10.0.12.0/31`. After Task 1, which of them will `r1`'s `advertised-routes` list, and how many `UPDATE` messages will carry them?

**Task 1.** On `r1`, create prefix-set `local` (a named list of prefixes) matching only `10.255.0.1/32` and `192.168.1.0/24` (`exact`). Wrap it in policy `export-local` with `default-action` `reject`, and attach the policy to peer-group `ebgp`:

```on:r1
enter candidate
set / routing-policy prefix-set local prefix 10.255.0.1/32 mask-length-range exact
set / routing-policy prefix-set local prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy policy export-local statement 10 match prefix prefix-set local
set / routing-policy policy export-local statement 10 action policy-result accept
set / routing-policy policy export-local default-action policy-result reject
set / network-instance default protocols bgp group ebgp export-policy [ export-local ]
commit now
```

```vendors
ios-xe:
  cmd: |
    # network statements; each prefix must be in the routing table
    router bgp 65001
     address-family ipv4 unicast
      network 10.255.0.1 mask 255.255.255.255
      network 192.168.1.0 mask 255.255.255.0
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    set policy-options policy-statement export-local term 1 from route-filter 10.255.0.1/32 exact
    set policy-options policy-statement export-local term 1 from route-filter 192.168.1.0/24 exact
    set policy-options policy-statement export-local term 1 then accept
    set policy-options policy-statement export-local term 2 then reject
    set protocols bgp group ebgp export export-local
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/basic-routing-policies.html
sros:
  cmd: |
    /configure policy-options prefix-list "local" prefix 10.255.0.1/32
    /configure policy-options prefix-list "local" prefix 192.168.1.0/24
    /configure policy-options policy-statement "export-local" entry 10 from prefix-list ["local"]
    /configure policy-options policy-statement "export-local" entry 10 action action-type accept
    /configure policy-options policy-statement "export-local" default-action action-type reject
    /configure router "Base" bgp neighbor "10.0.12.1" export policy ["export-local"]
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```

Do the mirror image on `r2` with AS 65002's loopback and customer LAN:

```on:r2
enter candidate
set / routing-policy prefix-set local prefix 10.255.0.2/32 mask-length-range exact
set / routing-policy prefix-set local prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy policy export-local statement 10 match prefix prefix-set local
set / routing-policy policy export-local statement 10 action policy-result accept
set / routing-policy policy export-local default-action policy-result reject
set / network-instance default protocols bgp group ebgp export-policy [ export-local ]
commit now
```

Step through the `UPDATE` messages that Task 1's export policies let out, one in each direction:

```show
title: UPDATE messages advertising each AS's prefixes
text: After Task 1 attaches export-local on r1 and r2, each router advertises only its loopback and customer LAN (never the transit /31).
live: {link: "r1:e1-1", filter: "tcp port 179", match: UPDATE, label: "UPDATE", color: "#2b8a3e"}
simulate:
  - caption: export-local lets r1's loopback and LAN into Adj-RIB-Out, so r1 sends one UPDATE carrying both prefixes with the three mandatory attributes. The transit link 10.0.12.0/31 matches nothing in the policy and stays home.
    send:
      - {from: r1, to: r2, label: "UPDATE 10.255.0.1/32, 192.168.1.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, ORIGIN: "i (IGP)", AS_PATH: "65001", NEXT_HOP: 10.0.12.0, NLRI: "10.255.0.1/32, 192.168.1.0/24"}, tag: [NLRI, AS_PATH]}
  - caption: r2 does the same with its own export policy, advertising its loopback and LAN with AS_PATH 65002 and NEXT_HOP 10.0.12.1.
    send:
      - {from: r2, to: r1, label: "UPDATE 10.255.0.2/32, 192.168.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, ORIGIN: "i (IGP)", AS_PATH: "65002", NEXT_HOP: 10.0.12.1, NLRI: "10.255.0.2/32, 192.168.2.0/24"}, tag: [NLRI, AS_PATH]}
  - caption: Each router now holds the other's two routes in Adj-RIB-In. Without an import policy, though, RFC 8212 keeps them out of the BGP table, as the next lab shows.
    ports:
      r1:e1-1: {text: "import: none", tone: warn}
      r2:e1-1: {text: "import: none", tone: warn}
```

Wait about 5 seconds (SR Linux's default Minimum Route Advertisement Interval (MRAI) is 5 s), then inspect `r1`'s `Adj-RIB-Out` (`advertised-routes`) and `Adj-RIB-In` (`received-routes`):

```on:r1
show network-instance default protocols bgp neighbor 10.0.12.1 advertised-routes ipv4
show network-instance default protocols bgp neighbor 10.0.12.1 received-routes ipv4
```

```vendors
ios-xe:
  cmd: |
    show ip bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes
    show ip bgp ipv4 unicast neighbors 10.0.12.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show route advertising-protocol bgp 10.0.12.1
    show route receive-protocol bgp 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-advertising-protocol.html
sros:
  cmd: show router bgp neighbor 10.0.12.1 advertised-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```

`r1` advertises its two exact prefixes with `Next Hop 10.0.12.0`, `AsPath [65001]`, `Origin i`, and receives `r2`'s two prefixes with **blank status flags** (`0 used 0 valid`):

```text
Status codes: u=used, *=valid, >=best, x=stale, b=backup, w=unused-weight-only
Origin codes: i=IGP, e=EGP, ?=incomplete
+--------+----------------+---------+-----------+-----+---------+---------+--------+
| Status | Network        | Path-id | Next Hop  | MED | LocPref | AsPath  | Origin |
+========+================+=========+===========+=====+=========+=========+========+
|        | 10.255.0.2/32  | 0       | 10.0.12.1 | -   |         | [65002] | i      |
|        | 192.168.2.0/24 | 0       | 10.0.12.1 | -   |         | [65002] | i      |
+--------+----------------+---------+-----------+-----+---------+---------+--------+
2 received BGP routes : 0 used 0 valid
```

Reading the columns:

| Column | Here | Why |
|---|---|---|
| `Status` | blank | neither route is valid (`*`), best (`>`), or used in the Forwarding Information Base (`u`) |
| `Path-id` | `0` | `ADD-PATH` is not in use |
| `Next Hop` | `10.0.12.1` | `r2`'s peering IP |
| `MED` | `-` | none received |
| `LocPref` | blank | not carried on eBGP |
| `AsPath` | `[65002]` | the AS the route crossed |
| `Origin` | `i` | IGP / locally originated |

The routes have arrived in `Adj-RIB-In`, but blank flags (`0 used 0 valid`) mean `r1` isn't using them.

### What happened

Here is the path `r1`'s routes took once `export-local` was attached:

1. **Match:** `r1` checks its active route table against `export-local`. `10.255.0.1/32` and `192.168.1.0/24` match statement 10 (`exact`). `10.0.12.0/31` falls through to `default-action reject`, so it stays out of BGP.
2. **Stamp:** as the two routes leave AS `65001` across eBGP, `r1` sets `ORIGIN = i`, prepends `65001` to `AS_PATH`, and sets `NEXT_HOP = 10.0.12.0` (its own peering interface).
3. **Pack and pace:** both prefixes share identical attributes. `r1` places them in `Adj-RIB-Out`, waits up to its MRAI (default `5` s on SR Linux), and packs both NLRIs into a single `UPDATE`. If one prefix carried a different Multi-Exit Discriminator (MED) or community, BGP would have to send a second `UPDATE`.
4. **Receive:** `r2` stores both routes in `Adj-RIB-In`.

`r2` did the mirror image, so both of AS 65002's prefixes arrived in `r1`'s `Adj-RIB-In`.

The card below replays what the default-action did to the one route that policy didn't name.

```show
title: Only the named prefixes leave r1
text: Simulated. export-local accepts two exact prefixes and rejects everything else.
tables:
  "r1: export-local result":
    columns: [prefix, result]
    rows:
      - ["10.255.0.1/32", "-"]
      - ["192.168.1.0/24", "-"]
      - ["10.0.12.0/31", "-"]
simulate:
  - caption: Statement 10 matches the loopback and the LAN in prefix-set local, so both are accepted. They share every attribute, so one UPDATE carries both.
    send: [{from: r1, to: r2, label: "UPDATE .1/32 + 192.168.1/24", color: "#2b8a3e"}]
    tables: {"r1: export-local result": {set: [["10.255.0.1/32", "accept (stmt 10)"], ["192.168.1.0/24", "accept (stmt 10)"]]}}
  - caption: The peering link 10.0.12.0/31 matches no statement, so default-action reject keeps it out of Adj-RIB-Out. r2 never hears of it.
    send: [{from: r1, to: r2, label: "10.0.12.0/31", color: "#c92a2a", drop: "default-action reject"}]
    tables: {"r1: export-local result": {set: [["10.0.12.0/31", "reject (default)"]]}}
```

Yet `r1` left their status flags blank: `0 used 0 valid`. The routes arrived safely, and then hit the inbound half of RFC 8212 — the subject of the next lab.

<details class="deeper"><summary>Going deeper: `UPDATE` packing, MRAI, and SR Linux vs FRR origination</summary>

A BGP `UPDATE` message separates path attributes from the list of prefixes, the NLRI (RFC 4271 §4.3). Because `10.255.0.1/32` and `192.168.1.0/24` share the exact same `ORIGIN`, `AS_PATH`, and `NEXT_HOP`, `r1` packs both prefixes into a single `UPDATE` packet instead of sending two.

**Prefix origination (SR Linux vs FRR):** SR Linux evaluates BGP `export-policy` directly against active routes in the network-instance route table, so matching `10.255.0.1/32` and `192.168.1.0/24` in `export-local` originates them into BGP with `ORIGIN i` without a separate `network` command. FRR requires routes to be explicitly originated via `network` or `redistribute` before outbound `route-map` policy runs.

**Default MRAI:** RFC 4271 §10 recommends 30 s for eBGP peers; SR Linux 25.10 defaults `minimum-advertisement-interval` to `5` seconds.

</details>

<details class="deeper"><summary>Going deeper: what each mandatory attribute really says on export</summary>

**`ORIGIN`** is a one-byte code from BGP's early days: 0 (`i`, the route came from an interior
protocol or a `network`-style origination), 1 (`e`, learned from the old EGP) or 2
(`?`, incomplete: redistributed from somewhere BGP can't vouch for). It means little today, but it
still counts: best path prefers `i` over `e` over `?` when everything above it ties, so two copies
of the same prefix originated in different ways can lose or win on it.

SR Linux's export policy stamps `i` on routes it originates from the route table, as you saw; a policy action can set it to anything.

**`AS_PATH`** grows only on eBGP. When r1 sends a route to r2, it puts its own ASN at the front
(the *leftmost* position): r2 sees `65001`. If r2 passed the route to a third AS, that AS would
see `65002 65001`. The rightmost ASN is always the **origin AS**, the network that first announced
the prefix, and that is what route-origin validation checks in module 09.

A route r1 originates
itself has an empty `AS_PATH` inside AS 65001; SR Linux's `advertised-routes` shows the path as
sent, `[65001]`, with the prepend already applied.

**`NEXT_HOP`** on eBGP is normally the sender's own address on the session (RFC 4271 §5.1.3), here
`10.0.12.0`. There is one exception worth knowing: if the route's real next hop is on the same
subnet as the receiving peer, the sender may pass it on unchanged (**third-party next hop**). On a
shared Internet exchange LAN, a route server must pass the `NEXT_HOP` on unmodified (RFC 7947
§2.2.1), so you get the announcing member's router as next hop and traffic goes straight there
instead of through the route server.

**What goes out and what never does.** On eBGP, `LOCAL_PREF` is never sent, and a MED learned
from another AS is never passed on to a third. A MED set by this
router *is* sent to the direct eBGP neighbor; RFC 4451 §4.1 notes that speakers often derive it
from their IGP metric to the next hop.

</details>

<details class="deeper"><summary>Going deeper: export policy semantics, withdrawals and replacement</summary>

**How SR Linux runs an export policy.** A `policy` is a list of numbered `statement`s, tried in
order. The first statement whose `match` fits the route decides: `accept` or `reject` ends the
evaluation (a statement can also just change attributes and let evaluation continue).
A route that no statement matches gets the policy's `default-action`.

A `prefix-set` entry is a
prefix plus a `mask-length-range`: `exact` matches that one prefix and length only, while a range
such as `24..32` also matches every more-specific prefix inside it up to /32. `exact` is what keeps
a later, more-specific route (say, a `/25` carved out of the LAN) from leaking out under the same
policy.

**When you change a policy.** The router re-runs export policy and sends only the difference
(you'll watch this in `bgp-policy-communities-valley-free`): new `UPDATE`s for routes that are now allowed, withdrawals for routes that no longer
are. The session stays up.

**Withdrawing and replacing.** To withdraw a route, a router lists just the prefix in the
**Withdrawn Routes** field: no attributes are needed, because the receiver identifies the route by
prefix and peer. To change a route's attributes it doesn't withdraw first: it simply sends a new
`UPDATE` for the same prefix, and the receiver replaces the old copy (an **implicit withdraw**, RFC
4271 §3.1). That is why one `UPDATE` can move traffic without a moment of "no route".

**Packing, in practice.** Packing isn't free to achieve: the sender has to group prefixes by their
exact attribute set before it can fill a message. FRR, for example, queues outgoing prefixes per
update subgroup under their shared attribute set (`struct bgp_advertise_attr` in its source), and a
non-zero MRAI gives a router time to collect several prefixes for one message.

Whether a full table travels in far fewer `UPDATE`s than it has prefixes depends on how many prefixes share an attribute set; the lesson's own reasoning is that prefixes from one origin often do.

</details>

```quiz
question: "After Task 1, `r2`'s prefixes sit in `r1`'s `received-routes` with blank status flags. Where exactly are they stuck?"
choices:
  - text: "In `r2`'s Adj-RIB-Out, never sent"
    why: "They were sent: they show up in `r1`'s `received-routes`, which is `r1`'s Adj-RIB-In for `r2`."
  - text: "In `r1`'s Adj-RIB-In, because `r1` has no import policy"
    correct: true
    why: "RFC 8212 stops routes on an eBGP session with no import policy from entering Loc-RIB, so they're neither valid nor best."
  - text: "In `r1`'s Loc-RIB, but not in its forwarding table"
    why: "A route in Loc-RIB would show as valid and best (`*>`). Blank flags mean it never got past import."
```

```quiz
question: "Why didn't `r1` advertise the peering link `10.0.12.0/31`, though it's a connected route?"
choices:
  - text: "BGP never advertises connected routes"
    why: "It can: SR Linux's export policy originated the connected LAN `192.168.1.0/24` with ORIGIN i."
  - text: "No statement in `export-local` matched it, so `default-action reject` kept it out"
    correct: true
    why: "The prefix-set names only the loopback and the LAN. Anything else falls through to the default action, reject."
  - text: "`r2` filtered it on import"
    why: "The prefix never reached `r2`: it isn't in `r1`'s `advertised-routes`, so it was stopped on `r1`'s side."
```

```quiz
question: "When `r1` advertises `192.168.1.0/24` to `r2`, what does the AS_PATH contain, and why?"
choices:
  - text: "Empty, because the route starts in AS 65001"
    why: "A route is empty only inside its own AS. Crossing eBGP, the sender adds its own ASN."
  - text: "`65001`, added by `r1` as the route leaves its AS"
    correct: true
    why: "Each AS prepends its number on eBGP export. `r2` sees `[65002]` on its own routes in the same way."
  - text: "`65001 65002`, both ends of the session"
    why: "Only the ASes the route has crossed are listed. `r2` adds 65002 only if it passes the route on to another AS."
```

## Summary

- BGP doesn't advertise interfaces on its own. A route must enter BGP and then pass an export policy.
- A BGP router has three views of its routes: the Adj-RIB-In from each peer, the Loc-RIB, and the Adj-RIB-Out to each peer. When a route is missing, ask the three in order.
- Under RFC 8212, an eBGP peer without an export policy is sent nothing, and nothing from a peer without an import policy is used.
- Every announced route carries three mandatory attributes: the BGP ORIGIN path attribute, AS_PATH and NEXT_HOP. The sender adds its own ASN to the AS_PATH as the route leaves its AS.
- Prefixes that share all their attributes travel in one UPDATE.
- You wrote a policy that names two prefixes exactly and rejects the rest. r1 advertised its loopback and its LAN in one UPDATE, and the peering link stayed out.
- r2's two prefixes arrived in r1's Adj-RIB-In but are not used yet, because r1 has no import policy.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Routing Information Base (RIB) | A table of routes | Concepts for this lab |
| Adj-RIB-In | The raw routes received from one peer, before import policy runs | The BGP RIB model and outbound policy |
| Loc-RIB | The routes that passed import policy and won best-path selection | The BGP RIB model and outbound policy |
| Adj-RIB-Out | The routes that export policy lets out to one peer | The BGP RIB model and outbound policy |
| Network Layer Reachability Information (NLRI) | The prefixes an UPDATE advertises | Concepts for this lab |
| Well-known mandatory attribute | An attribute every router understands and every route announcement must carry | Concepts for this lab |
| ORIGIN | How the route entered BGP: i, e or ? | The BGP RIB model and outbound policy |
| NEXT_HOP | The address the receiver should forward packets to for that route | The BGP RIB model and outbound policy |
| Default action | What a policy does with a route that no statement matches; here, reject | What happened (Going deeper) |
| Minimum Route Advertisement Interval (MRAI) | The pause that paces outgoing updates and lets prefixes be packed together | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-export-rib
```

## Security lens

- An overly broad export policy (or redistributing connected routes without a prefix-set) leaks internal infrastructure prefixes like `10.0.12.0/31` — or worse, another provider's routes (a route leak).
- Advertising point-to-point peering links can make router interface addresses reachable from other networks, where they could be probed or flooded in a Distributed Denial of Service (DDoS) attack (the lesson's own reasoning, not a rule from the RFCs).
- Notice it: audit outbound announcements with `show network-instance default protocols bgp neighbor 10.0.12.1 advertised-routes ipv4`.
- Stop it: always pair `export-policy` with explicit `exact` prefix-sets and `default-action policy-result reject` (and valley-free export policies in `bgp-policy-communities-valley-free`).

## Further consideration

1. Why did we explicitly exclude `10.0.12.0/31` from `export-local`? What happens to an Internet Service Provider's (ISP's) routing table and attack surface when operators advertise point-to-point peering links into BGP?
2. How does packing multiple NLRIs into one `UPDATE` message depend on path attributes, and what happens to `UPDATE` packing when you attach a different community or MED to one prefix?
3. A new customer interface comes up on `r1` next month. With the policy you wrote, does it get advertised? What would you change if you wanted new LANs announced automatically, and what risk does that bring back?

## Reference

- [RFC 4271 §3.1, §3.2, §4.3, §5.1, §9, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): BGP RIB model, UPDATE messages, well-known mandatory attributes and their rules on export (§5.1.1–5.1.3), loop detection, implicit withdraw (§3.1, Going deeper), and the suggested MRAI
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4): the limit of the rule, an explicit but incorrect policy; [§1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): why routes are blocked by default; [§3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): default eBGP export-reject behavior without explicit policy
- [Nokia SR Linux 25.10 BGP & Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `prefix-set`, `routing-policy`, `export-policy` evaluation, and the default `minimum-advertisement-interval`
- [Nokia SR Linux YANG models, v25.10.1, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): the minimum-advertisement-interval leaf, default 5 seconds
- [RFC 7947 §2.2.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.1): route servers pass NEXT_HOP unmodified (Going deeper)
- [RFC 4451 §4.1](https://www.rfc-editor.org/rfc/rfc4451.html#section-4.1): MED often derived from the IGP metric (Going deeper)
- [FRR source, bgpd/bgp_advertise.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_advertise.h): outgoing advertisements grouped by attribute (Going deeper)
