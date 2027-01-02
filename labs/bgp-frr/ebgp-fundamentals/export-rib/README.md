# Exporting prefixes and the BGP RIB model

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between
separately run networks, each an Autonomous System (AS). Two BGP routers open a session and then
exchange routes over it, each route carrying the list of ASes it has crossed. The first lab of this
series, `bgp-ebgp-fundamentals-fsm-session`, tells BGP's full story.

**The problem: what do you tell the world?** An Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) shares every link it knows with its neighbors. BGP doesn't
advertise anything until you tell it to. That's deliberate: whatever one AS announces, its
neighbors may pass on, so a route you export by mistake can reach networks far beyond your own. The
choice of which of your prefixes leave, and to whom, is the **export policy**, and it is half of
what BGP is for.

**Where it came from.** Policy was part of BGP from the first version. Request for Comments (RFC) 1105 (June 1989) says
the AS list in each route is enough to prune routing loops and to enforce "policy decisions at an
AS level" (§1). The next version stated the basic rule: an AS advertises to its neighbors only the
routes it uses itself (RFC 1163 §1, June 1990).

**Three tables.** The first BGP-4 specification named the three places a route is kept: the
routes learned from each peer, the routes chosen for local use, and the routes to advertise to each
peer: the Adj-RIBs-In, the Loc-RIB and the Adj-RIBs-Out, together the Routing Information Bases (RIBs) (RFC 1654 §3.1, July 1994). Today's RFC 4271
keeps the same model, and this lab walks a route through it.

**A closed gate by default.** For a long time many routers sent and accepted every route on a
session by default, a habit from the early days when operators were permissive so that all networks
could reach each other. RFC 8212 (July 2017) changed that for eBGP: no routes are exported or
imported unless policy allows them, because leaks, software defects and configuration mistakes can
all put wrong routes into BGP (RFC 8212 §1).

**Where this lab fits.** This is the third of four labs in the External BGP (eBGP) fundamentals
series. It keeps the session from `fsm-session` and `timers-liveness`, which is up but carries no
routes, and you write the export policy that lets two prefixes out. The next lab,
`import-rfc8212`, works on the other gate: what a router accepts from its peer.

## Before you start

- `bgp-ebgp-fundamentals-timers-liveness-frr`: Border Gateway Protocol (BGP) keepalives and hold-time negotiation. The lab starts with that session up.
- From the lab before that one: what the UPDATE message is for, and what the Established state means.
- The router's own route table: connected routes appear in it as soon as an interface is up.

## Scenario

Your External Border Gateway Protocol (eBGP) session between `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) is `Established` with 3 s / 9 s timers, yet `show bgp summary` still reads `(Policy)`: nothing sent, nothing accepted. Each router owns a `/32` loopback and a `/24` customer Local Area Network (LAN), and neither is advertising anything yet. In this lab you build a scoped export policy and watch prefixes move across the BGP routing tables.

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | FRR | Border router, AS 65001 | `10.255.0.1/32` (`lo`) | `eth1` `10.0.12.0/31` → `r2`, `eth2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Border router, AS 65002 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.12.1/31` → `r1`, `eth2` `192.168.2.1/24` → `h2` |

## Concepts for this lab

**The problem.** Your eBGP session between `r1` and `r2` is `Established` with negotiated 3 s / 9 s timers (`bgp-ebgp-fundamentals-timers-liveness-frr`), yet no routes are moving. Unlike Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS), BGP never advertises interfaces on its own. Every prefix passes through three tables, each a **Routing Information Base (RIB)**, with a policy gate between them (Request for Comments (RFC) 4271 §3.2):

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

**No policy, no routes.** Under **RFC 8212 §3**, an eBGP peer without an explicit export policy gets **nothing** in its `Adj-RIB-Out`. FRRouting (FRR) implements this as `bgp ebgp-requires-policy`, on by default. A route reaches the BGP table only through `network` (one prefix, `ORIGIN = i`) or `redistribute` (a whole class of routes, `ORIGIN = ?`). The outbound route-map, an ordered list of permit and deny entries, then decides what each peer gets.

**Whom the export gate protects.** An import policy keeps your neighbor's mistakes out of your network. An export policy keeps yours out of theirs. RFC 8212 closes both gates by default because leaks, software defects and configuration slips can all put wrong routes into BGP ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

Its authors also name the limit: nothing protects you from a policy that is explicit but wrong (§4). A policy that lets everything out satisfies the rule and opens the gate again. So the route-map you'll write permits two prefixes and, like every route-map, denies the rest.

**Where you'll see it.** In `show` output, `advertised-routes` displays `Adj-RIB-Out`, what `r1` sends; `r2` will see the path as `65001 ?`. `received-routes` displays `Adj-RIB-In`. FRR keeps an `Adj-RIB-In` copy only when you ask for one with `soft-reconfiguration inbound`. Otherwise it reads a route, applies import policy, and keeps only what passes. See `bgp-reading-sessions-and-ribs` for the full pipeline and attribute table.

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
text: Simulated. 192.168.1.0/24 leaves r1 and lands in r2's Adj-RIB-In, as it will after Task 1.
tables:
  "192.168.1.0/24 on its way":
    columns: [RIB, state]
    rows:
      - ["r1 Loc-RIB", "-"]
      - ["r1 Adj-RIB-Out", "-"]
      - ["r2 Adj-RIB-In", "-"]
      - ["r2 Loc-RIB", "-"]
simulate:
  - caption: redistribute connected brings the LAN into r1's BGP table with ORIGIN incomplete (?). With no outbound route-map, RFC 8212 still blocks it at the export gate, so r1 sends no UPDATE for it.
    ports: {r1:eth1: {text: "export: none", tone: bad}}
    tables: {"192.168.1.0/24 on its way": {set: [["r1 Loc-RIB", "redistributed, ?"]]}}
  - caption: route-map export-local matches the LAN in prefix-list local, so the route enters Adj-RIB-Out with AS_PATH 65001 and NEXT_HOP 10.0.12.0.
    ports: {r1:eth1: {text: export-local, tone: ok}}
    tables: {"192.168.1.0/24 on its way": {set: [["r1 Adj-RIB-Out", "AS_PATH 65001, NH 10.0.12.0"]]}}
  - caption: r1 sends it in an UPDATE. Because of soft-reconfiguration inbound, r2 keeps an untouched copy in its Adj-RIB-In for r1.
    send: [{from: r1, to: r2, label: "UPDATE 192.168.1.0/24", color: "#2b8a3e"}]
    tables: {"192.168.1.0/24 on its way": {set: [["r2 Adj-RIB-In", "received"]]}}
  - caption: r2 has no inbound route-map yet, so the second gate stays closed. show bgp summary says (Policy), and the route never reaches r2's BGP table.
    ports: {r2:eth1: {text: "import: none", tone: bad}}
    tables: {"192.168.1.0/24 on its way": {set: [["r2 Loc-RIB", "blocked (RFC 8212)"]]}}
```

Every prefix leaving `Adj-RIB-Out` carries three **well-known mandatory** path attributes (RFC 4271 §5.1). When `r1` advertises `192.168.1.0/24` to `r2`, those attributes are:

- **`ORIGIN` = `?`:** how the route entered BGP (`i` for Interior Gateway Protocol (IGP) / a `network` statement, `e` for legacy Exterior Gateway Protocol (EGP), `?` for incomplete: redistributed, as here).
- **`AS_PATH` = `[65001]`:** the Autonomous Systems (ASes) crossed so far. `r1` prepends `65001` as the route leaves its AS. If `r1` ever receives a route containing its own Autonomous System Number (ASN) `65001`, it rejects it as a loop (RFC 4271 §9).
- **`NEXT_HOP` = `10.0.12.0`:** the Internet Protocol (IP) address `r2` should forward packets to, to reach `192.168.1.0/24`.

Why are zero routes in `Adj-RIB-Out` right now? **RFC 8212 §3** requires an eBGP speaker to advertise **nothing** until you attach an explicit export policy. Without one, FRR blocks every prefix from leaving the router.

**Predict:** `redistribute connected` will put all four of `r1`'s connected routes into its BGP table: the loopback `10.255.0.1/32`, the LAN `192.168.1.0/24`, the peering link `10.0.12.0/31` and the management network `172.20.20.0/24`. After Task 1, which of them will `r1`'s `advertised-routes` list, and how many `UPDATE` messages will carry them?

**Task 1.** On `r1`, create prefix-list `local` (a named list of prefixes) permitting only `10.255.0.1/32` and `192.168.1.0/24`,
and wrap it in route-map `export-local`. Redistribute connected routes into BGP, and attach the
route-map outbound to peer group `ebgp`. Also turn on `soft-reconfiguration inbound`, so `r1` keeps
a copy of everything `r2` sends (its `Adj-RIB-In`) for you to inspect:

```on:r1
configure terminal
ip prefix-list local seq 10 permit 10.255.0.1/32
ip prefix-list local seq 20 permit 192.168.1.0/24
route-map export-local permit 10
 match ip address prefix-list local
exit
router bgp 65001
 address-family ipv4 unicast
  redistribute connected
  neighbor ebgp soft-reconfiguration inbound
  neighbor ebgp route-map export-local out
end
```

```vendors
ios-xe:
  cmd: |
    ip prefix-list local permit 192.168.1.0/24
    route-map export-local permit 10
     match ip address prefix-list local
    router bgp 65001
     # network statement here in place of redistribute connected
     network 192.168.1.0 mask 255.255.255.0
     neighbor 10.0.12.1 soft-reconfiguration inbound
     neighbor 10.0.12.1 route-map export-local out
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    # use it as the group's export policy
    set policy-options policy-statement export-local term 1 from route-filter 10.255.0.1/32 exact
    set policy-options policy-statement export-local term 1 from route-filter 192.168.1.0/24 exact
    set policy-options policy-statement export-local term 1 then accept
    set policy-options policy-statement export-local term 2 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-route-lists-for-use-in-routing-policy-match-conditions.html
```

Do the mirror image on `r2` with AS 65002's loopback and customer LAN:

```on:r2
configure terminal
ip prefix-list local seq 10 permit 10.255.0.2/32
ip prefix-list local seq 20 permit 192.168.2.0/24
route-map export-local permit 10
 match ip address prefix-list local
exit
router bgp 65002
 address-family ipv4 unicast
  redistribute connected
  neighbor ebgp soft-reconfiguration inbound
  neighbor ebgp route-map export-local out
end
```

Step through the `UPDATE` messages that Task 1's export policies let out, one in each direction:

```show
title: UPDATE messages advertising each AS's prefixes
text: After Task 1 attaches export-local on r1 and r2, each router advertises only its loopback and customer LAN (never the transit /31).
live: {link: "r1:eth1", filter: "tcp port 179", match: UPDATE, label: "UPDATE", color: "#2b8a3e"}
simulate:
  - caption: export-local lets r1's loopback and LAN into Adj-RIB-Out, so r1 sends one UPDATE carrying both prefixes with the three mandatory attributes. The transit link 10.0.12.0/31 matches nothing in the policy and stays home.
    send:
      - {from: r1, to: r2, label: "UPDATE 10.255.0.1/32, 192.168.1.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, ORIGIN: "? (incomplete)", AS_PATH: "65001", NEXT_HOP: 10.0.12.0, NLRI: "10.255.0.1/32, 192.168.1.0/24"}, tag: [NLRI, AS_PATH]}
  - caption: r2 does the same with its own export policy, advertising its loopback and LAN with AS_PATH 65002 and NEXT_HOP 10.0.12.1.
    send:
      - {from: r2, to: r1, label: "UPDATE 10.255.0.2/32, 192.168.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, ORIGIN: "? (incomplete)", AS_PATH: "65002", NEXT_HOP: 10.0.12.1, NLRI: "10.255.0.2/32, 192.168.2.0/24"}, tag: [NLRI, AS_PATH]}
  - caption: Each router now holds the other's two routes in Adj-RIB-In. Without an import policy, though, RFC 8212 keeps them out of the BGP table, as the next lab shows.
    ports:
      r1:eth1: {text: "import: none", tone: warn}
      r2:eth1: {text: "import: none", tone: warn}
```

Then inspect `r1`'s `Adj-RIB-Out` (`advertised-routes`), its `Adj-RIB-In` (`received-routes`) and
its own BGP table (`Loc-RIB`):

```on:r1
show bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes
show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
show bgp ipv4 unicast
show bgp summary
```

```vendors
ios-xe:
  cmd: |
    show ip bgp neighbors 10.0.12.1 advertised-routes
    show ip bgp neighbors 10.0.12.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show route advertising-protocol bgp 10.0.12.1
    show route receive-protocol bgp 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: |
    show router bgp neighbor 10.0.12.1 advertised-routes
    show router bgp neighbor 10.0.12.1 received-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```

`r1` advertises exactly its two prefixes, and `r2`'s two have arrived in `Adj-RIB-In`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?

Total number of prefixes 2
     Network          Next Hop            Metric LocPrf Weight Path
 *> 10.255.0.2/32    10.0.12.1                0             0 65002 ?
 *> 192.168.2.0/24   10.0.12.1                0             0 65002 ?

Total number of prefixes 2
```

But `r1`'s own BGP table holds only its four connected routes, and the summary still says
`(Policy)` for what it accepts, while `PfxSnt` is now `2`:

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.12.0/31     0.0.0.0                  0         32768 ?
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  172.20.20.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        36        37        4    0    0 00:01:02     (Policy)        2 N/A
```

Reading the columns:

| Column | What it shows |
|---|---|
| status codes | `*` (valid) and `>` (best), for each entry within the table being shown |
| `Network` | the prefix |
| `Next Hop` | `0.0.0.0` for routes `r1` originated itself; `r2`'s peering address (`10.0.12.1`) for routes learned from it |
| `Metric` | the Multi-Exit Discriminator (MED), here the connected route's metric `0` |
| `LocPrf` | blank, because Local Preference is not carried on eBGP |
| `Weight` | FRR's own local preference for routes this router originated (`32768`) |
| `Path` | the `AS_PATH` followed by the `ORIGIN` code (`65002 ?`) |

In `advertised-routes`, the path shows as `?` alone because `r1` adds `65001` as the route leaves.

### What happened

Here is the path `r1`'s routes took once Task 1 was in place:

1. **Originate:** `redistribute connected` copies every connected route on `r1` into its BGP table (`Loc-RIB`) with `ORIGIN = ?` (incomplete: learned from outside BGP): `10.0.12.0/31`, `10.255.0.1/32`, `192.168.1.0/24`, and the lab's management network `172.20.20.0/24` on `eth0`.
2. **Match:** for each route, `r1` runs route-map `export-local` toward `r2`. `10.255.0.1/32` and `192.168.1.0/24` match prefix-list `local` in sequence 10, so they are permitted. `10.0.12.0/31` and `172.20.20.0/24` match nothing, and a route-map denies whatever no sequence permits.
3. **Stamp and pack:** as the two routes leave AS `65001` across eBGP, `r1` keeps `ORIGIN = ?`, prepends `65001` to `AS_PATH`, and sets `NEXT_HOP = 10.0.12.0` (its own peering interface). Both prefixes share identical attributes. So `r1` places them in `Adj-RIB-Out` and packs both NLRIs into a single `UPDATE`, after its Minimum Route Advertisement Interval (MRAI, `0` s for eBGP on FRR). If one prefix carried a different MED or community, BGP would have to send a second `UPDATE`.
4. **Receive:** `r2` stores both routes in `Adj-RIB-In`.

`r2` did the mirror image, so both of AS 65002's prefixes arrived in `r1`'s `Adj-RIB-In`.

```show
title: Only the named prefixes leave r1
text: Simulated. export-local permits two prefixes and its implicit deny catches the rest.
tables:
  "r1: export-local result":
    columns: [prefix, result]
    rows:
      - ["10.255.0.1/32", "-"]
      - ["192.168.1.0/24", "-"]
      - ["10.0.12.0/31", "-"]
simulate:
  - caption: Sequence 10 matches the loopback and the LAN in prefix-list local, so both are permitted. They share every attribute, so one UPDATE carries both.
    send: [{from: r1, to: r2, label: "UPDATE .1/32 + 192.168.1/24", color: "#2b8a3e"}]
    tables: {"r1: export-local result": {set: [["10.255.0.1/32", "permit (seq 10)"], ["192.168.1.0/24", "permit (seq 10)"]]}}
  - caption: The peering link 10.0.12.0/31 is in r1's BGP table too, but no sequence matches it, so the route-map's implicit deny keeps it out of Adj-RIB-Out.
    send: [{from: r1, to: r2, label: "10.0.12.0/31", color: "#c92a2a", drop: "implicit deny"}]
    tables: {"r1: export-local result": {set: [["10.0.12.0/31", "deny (implicit)"]]}}
```

Yet they never reached `r1`'s BGP table, and `show bgp summary` still says `(Policy)`. The routes arrived safely, and then hit the inbound half of RFC 8212 — the subject of the next lab.

<details class="deeper"><summary>Going deeper: `UPDATE` packing, MRAI, and how routes get into BGP</summary>

A BGP `UPDATE` message separates path attributes from the list of prefixes, the NLRI (RFC 4271 §4.3). Because `10.255.0.1/32` and `192.168.1.0/24` share the exact same `ORIGIN`, `AS_PATH`, and `NEXT_HOP`, `r1` packs both prefixes into a single `UPDATE` packet instead of sending two.

**Prefix origination:** FRR, like Cisco routers, puts a route into BGP only through `network` (one prefix, which must already be in the routing table, `ORIGIN i`) or `redistribute` (every route of a kind, `ORIGIN ?`); the outbound route-map then filters per peer.

A `network` statement names exactly the prefixes you mean to announce, so a new connected interface can't leak by accident (the lesson's own reasoning). SR Linux works differently: its export policy reads the routing table directly, so matching a connected prefix in the policy is enough to originate it (Nokia SR Linux BGP documentation).

**Default MRAI:** RFC 4271 §10 recommends 30 s for eBGP peers; FRR uses `0` s for eBGP (SR Linux uses `5` s). A value of `0` sends each change as soon as it's ready.

</details>

<details class="deeper"><summary>Going deeper: what each mandatory attribute really says on export</summary>

**`ORIGIN`** is a one-byte code from BGP's early days: 0 (`i`, the route came from an interior
protocol or a `network`-style origination), 1 (`e`, learned from the old EGP) or 2
(`?`, incomplete: redistributed from somewhere BGP can't vouch for). It means little today, but it
still counts: best path prefers `i` over `e` over `?` when everything above it ties, so two copies
of the same prefix originated in different ways can lose or win on it.

FRR stamps `i` on a `network` route and `?` on a redistributed one, which is why this lab's routes show `?`; `set origin` in a route-map changes it.

**`AS_PATH`** grows only on eBGP. When r1 sends a route to r2, it puts its own ASN at the front
(the *leftmost* position): r2 sees `65001`. If r2 passed the route to a third AS, that AS would
see `65002 65001`. The rightmost ASN is always the **origin AS**, the network that first announced
the prefix, and that is what route-origin validation checks in module 09.

A route r1 originates
itself has an empty `AS_PATH` inside AS 65001; that's why FRR's `advertised-routes` view on r1
shows only `?`: it lists the route before the prepend.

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

**How FRR runs a route-map.** A `route-map` is a list of numbered entries, each `permit` or
`deny`, tried in sequence order. The first entry whose `match` lines all fit the route decides; a
`permit` entry may also `set` attributes. A route that no entry matches is **denied**: every
route-map ends in an invisible deny, which is exactly what kept `10.0.12.0/31` and the management
network home. A route-map entry with no `match` line matches everything, a common way to write
"permit the rest".

A `prefix-list` line is a prefix plus optional `ge` and `le` bounds. Without them it matches that
exact prefix and length only; `permit 192.168.0.0/16 le 24` would also match every prefix inside
the /16 up to /24. Like route-maps, a prefix-list ends in an implicit deny.

**When you change a policy.** The session does not have to drop. FRR's documentation describes a soft clear in either direction, which re-applies policy without resetting the session. Inbound changes need the peer's routes again: from the `soft-reconfiguration
inbound` copy if you kept one, otherwise by sending a `ROUTE-REFRESH`.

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
question: "After Task 1, `r2`'s prefixes are in `r1`'s `received-routes`, yet `show bgp summary` says `(Policy)`. Where exactly are they stuck?"
choices:
  - text: "In `r2`'s Adj-RIB-Out, never sent"
    why: "They were sent: they show up in `r1`'s `received-routes`, which is `r1`'s Adj-RIB-In copy for `r2`."
  - text: "In `r1`'s Adj-RIB-In, because `r1` has no inbound route-map"
    correct: true
    why: "RFC 8212 (FRR's `bgp ebgp-requires-policy`) stops routes on an eBGP session with no import policy from entering the BGP table."
  - text: "In `r1`'s BGP table, but not in its routing table"
    why: "If they were in the BGP table, `show bgp ipv4 unicast` would list them. It shows only `r1`'s own routes."
```

```quiz
question: "Why didn't `r1` advertise the peering link `10.0.12.0/31`, though `redistribute connected` put it in the BGP table?"
choices:
  - text: "BGP never advertises connected routes"
    why: "It does here: `192.168.1.0/24` is a connected route, redistributed and advertised with ORIGIN `?`."
  - text: "No sequence in `export-local` matched it, so the route-map's implicit deny kept it out"
    correct: true
    why: "A route-map permits only what a sequence matches. Everything else is denied without a line saying so."
  - text: "`r2` filtered it on import"
    why: "It never left `r1`: it isn't in `r1`'s `advertised-routes`."
```

```quiz
question: "`r1`'s routes show ORIGIN `?` instead of `i`. Why?"
choices:
  - text: "They came into BGP through `redistribute connected`, which marks them incomplete"
    correct: true
    why: "`i` is for routes originated with a `network` statement; redistributed routes get `?`. ORIGIN is a best-path step, lower is better."
  - text: "`r2` hasn't confirmed them yet"
    why: "ORIGIN is set where the route enters BGP, on `r1`, and never changes on the way."
  - text: "The `?` means the route failed policy"
    why: "It's an attribute value, not a status. The routes were advertised normally."
```

## Summary

- BGP doesn't advertise interfaces on its own. A route must enter BGP and then pass an export policy.
- A BGP router has three views of its routes: the Adj-RIB-In from each peer, the Loc-RIB, and the Adj-RIB-Out to each peer. When a route is missing, ask the three in order.
- Under RFC 8212, an eBGP peer without an export policy is sent nothing, and nothing from a peer without an import policy is used.
- Every announced route carries three mandatory attributes: the BGP ORIGIN path attribute, AS_PATH and NEXT_HOP. The sender adds its own ASN to the AS_PATH as the route leaves its AS.
- Prefixes that share all their attributes travel in one UPDATE.
- You redistributed the connected routes and wrote a route-map that permits two prefixes. r1 advertised its loopback and its LAN in one UPDATE. The peering link and the management network met the implicit deny and stayed out.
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
| Implicit deny | What a route-map does with a route that no entry permits | What happened |
| Minimum Route Advertisement Interval (MRAI) | A timer that spaces a router's updates to a peer; a non-zero value gives it time to pack several prefixes into one UPDATE | What happened (Going deeper: UPDATE packing, MRAI, and how routes get into BGP) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-export-rib-frr
```

## Security lens

- An overly broad export policy (or redistributing connected routes without a prefix-list) leaks internal infrastructure prefixes like `10.0.12.0/31` — or worse, another provider's routes (a route leak).
- Advertising point-to-point peering links can make router interface addresses reachable from other networks, where they could be probed or flooded in a Distributed Denial of Service (DDoS) attack (the lesson's own reasoning, not a rule from the RFCs).
- Notice it: audit outbound announcements with `show bgp ipv4 unicast neighbors 10.0.12.1 advertised-routes`.
- Stop it: always pair `redistribute` with an outbound route-map that permits explicit prefix-lists and denies the rest (and valley-free export policies in `bgp-policy-communities-valley-free`).

## Further consideration

1. Why did we explicitly exclude `10.0.12.0/31` from `export-local`? What happens to an Internet Service Provider's (ISP's) routing table and attack surface when operators advertise point-to-point peering links into BGP?
2. How does packing multiple NLRIs into one `UPDATE` message depend on path attributes, and what happens to `UPDATE` packing when you attach a different community or MED to one prefix?
3. A new customer interface comes up on `r1` next month. With the policy you wrote, does it get advertised? What would you change if you wanted new LANs announced automatically, and what risk does that bring back?

## Reference

- [RFC 4271 §3.1, §3.2, §4.3, §5.1, §9, §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-3.2): BGP RIB model, UPDATE messages, well-known mandatory attributes and their rules on export (§5.1.1–5.1.3), loop detection, implicit withdraw (§3.1, Going deeper), and the suggested MRAI
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989, §1: the AS list used to prune loops and enforce AS-level policy; [RFC 1163 §1](https://www.rfc-editor.org/rfc/rfc1163.html), June 1990: an AS advertises to its neighbors only the routes it uses itself (Introduction)
- [RFC 1654 §3.1](https://www.rfc-editor.org/rfc/rfc1654.html), July 1994: the first BGP-4 specification names the Adj-RIBs-In, Loc-RIB and Adj-RIBs-Out (Introduction)
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1), July 2017: permissive defaults from the early Internet, and routes neither imported nor exported on eBGP unless configured (Introduction)
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212.html#section-4): the limit of the rule, an explicit but incorrect policy; [§1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1): why routes are blocked by default; [§3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): default eBGP export-reject behavior without explicit policy
- [FRR documentation: BGP](https://docs.frrouting.org/en/latest/bgp.html): `redistribute`, `network`, `soft-reconfiguration inbound`, and `advertised-routes` / `received-routes`
- [FRR documentation: route-maps](https://docs.frrouting.org/en/latest/routemap.html) and [prefix-lists](https://docs.frrouting.org/en/latest/filter.html): how a route-map's sequences and implicit deny work
- [RFC 7947 §2.2.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.1): route servers pass NEXT_HOP unmodified (Going deeper)
- [RFC 4451 §4.1](https://www.rfc-editor.org/rfc/rfc4451.html#section-4.1): MED often derived from the IGP metric (Going deeper)
- [FRR source, bgpd/bgp_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_route.c) and [bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): the inbound copy is recorded only when soft reconfiguration is on; the default eBGP MRAI is 0
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/) and YANG models v25.10.1 (srl_nokia-bgp.yang): SR Linux export policy covers imported non-BGP routes; its default MRAI is 5 s
- [FRR source, bgpd/bgp_advertise.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_advertise.h): outgoing advertisements grouped by attribute (Going deeper)
