# Inbound policy, RFC 8212 default-deny, and forwarding

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between
separately run networks, each an Autonomous System (AS). Two BGP routers open a session and then
exchange routes over it, and each decides by policy what it sends and what it accepts. The first lab
of this series, `bgp-ebgp-fundamentals-fsm-session`, tells BGP's full story.

**The problem: believing your neighbor.** A route from a neighbor is a claim: "send me traffic for
this prefix." An import policy decides which claims a router believes. Without one, a single
mistake in another network becomes your mistake, and then your other neighbors' too.

**Why deny by default.** BGP's historical default was to accept everything. Now imagine an operator brings up an External BGP (eBGP) session and forgets the inbound filter. A misconfigured customer or peer can then advertise thousands of more-specific prefixes, or another provider's table, and pull global traffic through the wrong network. With default-deny, a session does nothing until you declare which prefixes may come in and go out.

**Where RFC 8212 came from.** Request for Comments (RFC) 8212, "Default External BGP (EBGP) Route
Propagation Behavior without Policies", was published in July 2017 by Jared Mauch (Akamai), Job
Snijders (NTT) and Greg Hankins (Nokia). Its introduction names the causes it guards against: route
leaks, software defects and operator misconfiguration. It explains the old default: many routers
sent and accepted every route, a practice from the early Internet, when operators were permissive
so that all networks could reach each other. As the Internet became more densely interconnected,
one misbehaving router became a serious risk. RFC 8212 requires explicit import and export policies
on every eBGP session, and gives operators the same behavior on every implementation (RFC 8212 §1).

**Why it still matters: the June 2019 leak.** On 24 June 2019 a Pennsylvania Internet provider, DQE Communications (AS 33154), ran a "BGP optimizer". It split routes it learned into more-specifics for internal traffic steering: Cloudflare's `104.20.0.0/20`, for example, became `104.20.0.0/21` and `104.20.8.0/21`. Those routes reached its customer Allegheny Technologies (AS 396531), which passed them to its other transit provider, Verizon (AS 701). Verizon accepted them and passed them on.

At the worst point Cloudflare lost about 15% of its global traffic.

**Where this lab fits.** This is the last of four labs in the eBGP fundamentals series. The session
from `fsm-session` and `timers-liveness` is up, and `export-rib` made both routers send their
prefixes. Here you write the import policy that lets them in, and follow an accepted route all the
way to forwarding. Checking who may originate a prefix, a further defense, is the topic of `inet-rpki-rov`.

## Before you start

<!-- only: srl -->
- `bgp-ebgp-fundamentals-export-rib`: Border Gateway Protocol (BGP) Routing Information Base (RIB) model and export policy. You need the three RIBs, AS_PATH and NEXT_HOP, and how a policy matches a prefix.
<!-- /only -->
<!-- only: frr -->
- `bgp-ebgp-fundamentals-export-rib-frr`: Border Gateway Protocol (BGP) Routing Information Base (RIB) model and export policy. You need the three RIBs, AS_PATH and NEXT_HOP, and how a policy matches a prefix.
<!-- /only -->
- Internet Protocol (IP) forwarding: a router uses the longest matching prefix, and a ping needs a route in each direction.

## Scenario

Both `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) now export their loopbacks and customer Local Area Networks (LANs), and each router sees the other's prefixes sitting in `Adj-RIB-In`. Yet neither router has installed them, so `h1` still cannot reach `h2`. In this lab you add explicit Request for Comments (RFC) 8212 inbound policies and verify end-to-end forwarding across both Autonomous Systems (ASes).

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
<!-- only: srl -->
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1`, `e1-2` `192.168.2.1/24` → `h2` |
<!-- /only -->
<!-- only: frr -->
| `r1` | FRR | Border router, AS 65001 | `10.255.0.1/32` (`lo`) | `eth1` `10.0.12.0/31` → `r2`, `eth2` `192.168.1.1/24` → `h1` |
| `r2` | FRR | Border router, AS 65002 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.12.1/31` → `r1`, `eth2` `192.168.2.1/24` → `h2` |
<!-- /only -->
| `h1` | Host | Customer host (AS 65001) | — | `eth1` `192.168.1.10/24` → `r1` (gw `192.168.1.1`) |
| `h2` | Host | Customer host (AS 65002) | — | `eth1` `192.168.2.10/24` → `r2` (gw `192.168.2.1`) |

## Concepts for this lab

<!-- only: srl -->
**The problem.** In the previous lab (`bgp-ebgp-fundamentals-export-rib`), `r1` and `r2` attached export policies, so both prefixes crossed `r1–r2` into each router's `Adj-RIB-In`. Yet neither router installed them. That's the inbound half of **RFC 8212**: without an explicit import policy, routes from an External BGP (eBGP) peer are blocked before `Loc-RIB`. On SR Linux the switch is `ebgp-default-policy import-reject-all true`; on FRRouting (FRR) `traditional` it is `bgp ebgp-requires-policy`.
<!-- /only -->
<!-- only: frr -->
**The problem.** In the previous lab (`bgp-ebgp-fundamentals-export-rib-frr`), `r1` and `r2` attached export policies, so both prefixes crossed `r1–r2` into each router's `Adj-RIB-In`. Yet neither router installed them. That's the inbound half of **RFC 8212**: without an explicit import policy, routes from an External BGP (eBGP) peer are blocked before `Loc-RIB`. On FRRouting (FRR) the switch is `bgp ebgp-requires-policy`, on by default.
<!-- /only -->

**What the safer default costs.** A forgotten policy now gives you a session that looks healthy and carries nothing, which is what you're about to look at.

The change can also bite on an upgrade: a router that relied on the old behavior could come back with no routes. The authors of RFC 8212 expected surprised operators. Their appendix suggests that vendors take two steps: one release that adds the setting and warns about incomplete configuration, and a later one that changes the default for new installations ([RFC 8212 Appendix A](https://www.rfc-editor.org/rfc/rfc8212.html#appendix-A)).

<!-- only: srl -->
```mermaid
flowchart LR
  ARI["Adj-RIB-In<br/>raw received"] -->|import-policy| LOC["Loc-RIB<br/>u*> best path"]
  LOC -->|pref 170| RT["Route Table<br/>active route"]
  RT -->|next-hop lookup| FIB["FIB<br/>e1-1 -> 10.0.12.1"]
```
<!-- /only -->
<!-- only: frr -->
**How FRR handled that upgrade.** FRR changed its default in version 7.4. It reads a saved configuration with the defaults of the version that wrote it, and writes the old value out when you save. So a router upgraded from an older version keeps its open behavior until someone changes it ([FRR documentation, Basic Setup](https://docs.frrouting.org/en/latest/basic.html)). A new FRR version alone doesn't prove that eBGP needs a policy on that router; look for the word Policy in the summary, or check the configuration.

```mermaid
flowchart LR
  ARI["Adj-RIB-In<br/>raw received"] -->|route-map in| LOC["Loc-RIB<br/>*> best path"]
  LOC -->|distance 20| RT["Routing table (zebra)<br/>B>* route"]
  RT -->|next-hop lookup| FIB["Kernel FIB<br/>eth1 -> 10.0.12.1"]
```
<!-- /only -->

**From accepted route to forwarding.** Passing the import policy is only the first step. The diagram above shows the rest:

1. **Best path:** an accepted route competes in best-path selection, and the winner enters `Loc-RIB`.
<!-- only: srl -->
2. **Route preference:** `Loc-RIB` offers the route to the main route table. There it competes with static and Interior Gateway Protocol (IGP) routes by **route preference**, called administrative distance on FRR and Cisco. SR Linux gives BGP routes preference `170`, for both eBGP and Internal BGP (iBGP); FRR uses `20` for eBGP and `200` for iBGP.
3. **Next hop:** the router resolves the route's `NEXT_HOP`. If that works, the route is programmed into the **Forwarding Information Base (FIB)**, the table the router actually forwards with.
<!-- /only -->
<!-- only: frr -->
2. **Administrative distance:** `Loc-RIB` offers the route to the main route table. There FRR's `zebra` compares it with static and Interior Gateway Protocol (IGP) routes by **administrative distance**: `20` for eBGP and `200` for Internal BGP (iBGP). SR Linux calls it route preference and uses `170` for both.
3. **Next hop:** `zebra` resolves the route's `NEXT_HOP`. If that works, it programs the route into the Linux kernel's **Forwarding Information Base (FIB)**, the table the router actually forwards with.
<!-- /only -->

**BGP only steers.** BGP is strictly a **control-plane** protocol. It never adds a header to user packets or wraps them. It simply installs `192.168.2.0/24 → 10.0.12.1` into `r1`'s FIB, so plain Internet Protocol (IP) packets from `h1` flow hop by hop to `h2`. See `bgp-reading-sessions-and-ribs` for the full three-RIB pipeline.

## RFC 8212 default-deny and end-to-end forwarding

<!-- only: srl -->
For most of the Internet's history, BGP speakers sent and accepted every route on an eBGP session that had no policy attached. RFC 8212 §1 says the practice "dates back to the early days of the Internet", when operators were permissive so that all networks could reach each other.
<!-- /only -->
<!-- only: frr -->
Many routers have long sent and accepted every route on eBGP sessions with no policy attached. RFC 8212 §1 traces the habit to "the early days of the Internet", when operators were permissive so that all networks could reach each other.
<!-- /only -->

Missing inbound filters still cause major outages. In June 2019 a customer network passed one provider's routes to another, Verizon, which accepted them and passed them on to the whole Internet. They were more-specific routes, which always win in forwarding, so traffic for services such as Amazon, Linode and Cloudflare was pulled toward the networks that leaked them. Filters on import at either of the two hops that accepted the routes would have stopped it. (The Introduction has the details.)

**RFC 8212** changed the rule in 2017. Its §3 adds a rule to the BGP decision process: routes in an `Adj-RIB-In` from an eBGP peer "shall not be considered eligible in the Decision Process if no explicit Import Policy has been applied" (capitals in the original).

So they never reach `Loc-RIB`. The same section says no routes go into an eBGP peer's `Adj-RIB-Out` without an explicit export policy: that's the half you met in the previous lab. Inspect `r1`'s route counters right now to see it in action:

<!-- only: srl -->
```on:r1
info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show bgp summary
show bgp ipv4 unicast neighbors 10.0.12.1 received-routes
```
<!-- /only -->

<!-- only: srl -->
```text
    received-routes 2
    sent-routes 2
    active-routes 0
    rejected-routes 2
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    show ip bgp summary
    show ip bgp neighbors 10.0.12.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: |
    show bgp summary
    show route receive-protocol bgp 10.0.12.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp neighbor 10.0.12.1 received-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

<!-- only: srl -->
Both prefixes arrived from `r2` (`received-routes 2`), and SR Linux's default blocked both before `Loc-RIB` (`active-routes 0`, `rejected-routes 2`). That default is visible in state:
<!-- /only -->
<!-- only: frr -->
```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        36        37        4    0    0 00:01:02     (Policy)        2 N/A
```
<!-- /only -->

<!-- only: srl -->
```on:r1
info from state network-instance default protocols bgp ebgp-default-policy
show network-instance default protocols bgp routes ipv4 summary
```

```text
    import-reject-all true
    export-reject-all true
...
| Status | Network        | Next Hop  | MED | LocPref | Path Val  |
| u*>    | 10.0.12.0/31   | 0.0.0.0   |     |         |  i        |
| u*>    | 10.255.0.1/32  | 0.0.0.0   |     |         |  i        |
|        | 10.255.0.2/32  | 10.0.12.1 |     |         |  i[65002] |
| u*>    | 192.168.1.0/24 | 0.0.0.0   |     |         |  i        |
|        | 192.168.2.0/24 | 10.0.12.1 |     |         |  i[65002] |
```

(Columns narrowed.) Both switches are on: no import and no export without a policy, the two halves of RFC 8212 §3. The rejected routes are still listed, with an empty `Status`: not used, not valid, not best. `r1` keeps them so that a later policy can be run on them. Your own three routes (`0.0.0.0` next hop) are `u*>`.
<!-- /only -->
<!-- only: frr -->
Both prefixes arrived from `r2` (they're in `received-routes`), and FRR's default
`bgp ebgp-requires-policy` blocked both before `Loc-RIB`: `(Policy)` instead of a count. `r1`'s
BGP table, `show bgp ipv4 unicast`, lists only its own four routes, and `show bgp neighbors
10.0.12.1` sums it up as `0 accepted, 2 sent prefixes`: `r1` sends because it has an export policy
from the previous lab, and accepts nothing because it has no import policy yet.
<!-- /only -->

Step through why the routes stop, and what the import policy you're about to write will change:

<!-- only: srl -->
```show
title: The inbound gate of RFC 8212
text: Simulated. The same two routes before and after an import policy on r1.
tables:
  "r1: neighbor 10.0.12.1 counters":
    columns: [counter, value]
    rows:
      - [received-routes, "2"]
      - [active-routes, "0"]
      - [rejected-routes, "2"]
simulate:
  - caption: r2 sends its loopback and LAN in an UPDATE. They land in r1's Adj-RIB-In for r2.
    send: [{from: r2, to: r1, label: "UPDATE 192.168.2.0/24 +1", color: "#2b8a3e"}]
    ports: {r1:e1-1: {text: "import-reject-all", tone: bad}}
  - caption: With no import policy, r1's default import-reject-all blocks both. Without a route, h1's packets for h2 have nowhere to go at r1.
    send: [{path: [h1, r1, r2], label: "ping 192.168.2.10", color: "#e8590c", drop: "no route"}]
  - caption: Task 1 attaches import-as65002 accepting exactly those two prefixes. r1 re-evaluates what it already holds, without resetting the session.
    ports: {r1:e1-1: {text: import-as65002, tone: ok}}
    tables: {"r1: neighbor 10.0.12.1 counters": {set: [[active-routes, "2"], [rejected-routes, "0"]]}}
  - caption: Both routes enter Loc-RIB and the forwarding table, with next hop 10.0.12.1. h1's packets now cross r1 and r2 to reach h2.
    send: [{path: [h1, r1, r2, h2], label: "ping 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->
<!-- only: frr -->
```show
title: The inbound gate of RFC 8212
text: Simulated. The same two routes before and after an inbound route-map on r1.
tables:
  "r1: neighbor 10.0.12.1":
    columns: [what, value]
    rows:
      - [received-routes, "2"]
      - [State/PfxRcd, "(Policy)"]
simulate:
  - caption: r2 sends its loopback and LAN in an UPDATE. They land in r1's Adj-RIB-In copy for r2.
    send: [{from: r2, to: r1, label: "UPDATE 192.168.2.0/24 +1", color: "#2b8a3e"}]
    ports: {r1:eth1: {text: "ebgp-requires-policy", tone: bad}}
  - caption: With no inbound route-map, FRR keeps both out of its BGP table. Without a route, h1's packets for h2 have nowhere to go at r1.
    send: [{path: [h1, r1, r2], label: "ping 192.168.2.10", color: "#e8590c", drop: "no route"}]
  - caption: Task 1 attaches import-as65002 permitting exactly those two prefixes. r1 re-reads its saved Adj-RIB-In copy, without resetting the session or asking r2 to resend.
    ports: {r1:eth1: {text: import-as65002, tone: ok}}
    tables: {"r1: neighbor 10.0.12.1": {set: [[State/PfxRcd, "2"]]}}
  - caption: Both routes enter the BGP table and the kernel FIB at distance 20, with next hop 10.0.12.1. h1's packets now cross r1 and r2 to reach h2.
    send: [{path: [h1, r1, r2, h2], label: "ping 192.168.2.10", color: "#e8590c"}]
```
<!-- /only -->

<!-- only: srl -->
The same gate in r1's own output, next to the two routes it holds back:
<!-- /only -->
<!-- only: frr -->
**Predict:** Task 1 starts on `r1` alone. With `r1`'s inbound route-map in place but not yet `r2`'s, will `h1`'s ping to `h2` get any replies? If not, where does it break? And why would `no bgp ebgp-requires-policy` instead be dangerous at a real Internet border?
<!-- /only -->

<!-- only: srl -->
```show
title: "r1's own words: received 2, active 0"
text: r1's counters and BGP table before Task 1, then the table after it.
simplifies: The counter lines and the routes from r2; r1's own three routes are cut from the table.
scene:
  - {type: terminal, host: "r1 (SR Linux 25.10.1)", prompt: "A:r1#", from: "bgp-ebgp-fundamentals-import-rfc8212, r1 before and after Task 1 (this README)"}
  - {type: table, from: "bgp-ebgp-fundamentals-import-rfc8212, r1's BGP routes summary (this README)"}
tables:
  "r1: routes from r2":
    columns: [prefix, next hop, AS path, status]
    rows:
      - ["10.255.0.2/32", "10.0.12.1", "65002", "(blank)"]
      - ["192.168.2.0/24", "10.0.12.1", "65002", "(blank)"]
simulate:
  - caption: "Both of r2's routes arrived (received-routes 2), and both were rejected on the way in: active-routes 0, rejected-routes 2."
    run:
      cmd: info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast
      out: |
        received-routes 2
        sent-routes 2
        active-routes 0
        rejected-routes 2
      hl: {"received-routes 2": info, "active-routes 0": bad, "rejected-routes 2": bad}
  - caption: "Why: SR Linux's default for eBGP is on in both directions. No import policy means nothing comes in; no export policy means nothing goes out (RFC 8212)."
    run:
      cmd: info from state network-instance default protocols bgp ebgp-default-policy
      out: |
        import-reject-all true
        export-reject-all true
      hl: {"import-reject-all true": bad}
  - caption: "The rejected routes are kept, with a blank status: not used, not valid, not best. r1 keeps them so a later policy can be run on them."
    mark: {"r1: routes from r2": {"10.255.0.2/32": {status: warn}, "192.168.2.0/24": {status: warn}}}
  - caption: "After Task 1's import policy, both routes are u*>: used in forwarding, valid and best."
    tables: {"r1: routes from r2": {set: [["10.255.0.2/32", "10.0.12.1", "65002", "u*>"], ["192.168.2.0/24", "10.0.12.1", "65002", "u*>"]]}}
    mark: {"r1: routes from r2": {"10.255.0.2/32": ok, "192.168.2.0/24": ok}}
```
<!-- /only -->
<!-- only: frr -->
**Task 1.** On `r1`, create prefix-list `from-as65002` (`10.255.0.2/32` and `192.168.2.0/24`). Wrap it in route-map `import-as65002`, and attach the route-map inbound to peer group `ebgp`:
<!-- /only -->

<!-- only: srl -->
**Predict:** Task 1 starts on `r1` alone. With `r1`'s import policy in place but not yet `r2`'s, will `h1`'s ping to `h2` get any replies? If not, where does it break? And why would disabling `import-reject-all` instead be dangerous at a real Internet border?
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
ip prefix-list from-as65002 seq 10 permit 10.255.0.2/32
ip prefix-list from-as65002 seq 20 permit 192.168.2.0/24
route-map import-as65002 permit 10
 match ip address prefix-list from-as65002
exit
router bgp 65001
 address-family ipv4 unicast
  neighbor ebgp route-map import-as65002 in
end
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `r1`, create prefix-set `from-as65002` (`10.255.0.2/32` and `192.168.2.0/24`, `exact`). Wrap it in policy `import-as65002`, and attach the policy to peer-group `ebgp`:
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    ip prefix-list from-as65002 permit 10.255.0.2/32
    ip prefix-list from-as65002 permit 192.168.2.0/24
    route-map import-as65002 permit 10
     match ip address prefix-list from-as65002
    router bgp 65001
     neighbor 10.0.12.1 route-map import-as65002 in
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-basic-net-0.html
junos:
  cmd: |
    # use it as the group's import policy
    set policy-options policy-statement import-as65002 term 1 from route-filter 10.255.0.2/32 exact
    set policy-options policy-statement import-as65002 term 1 from route-filter 192.168.2.0/24 exact
    set policy-options policy-statement import-as65002 term 1 then accept
    set policy-options policy-statement import-as65002 term 2 then reject
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-configuring-route-lists-for-use-in-routing-policy-match-conditions.html
```
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / routing-policy prefix-set from-as65002 prefix 10.255.0.2/32 mask-length-range exact
set / routing-policy prefix-set from-as65002 prefix 192.168.2.0/24 mask-length-range exact
set / routing-policy policy import-as65002 statement 10 match prefix prefix-set from-as65002
set / routing-policy policy import-as65002 statement 10 action policy-result accept
set / routing-policy policy import-as65002 default-action policy-result reject
set / network-instance default protocols bgp group ebgp import-policy [ import-as65002 ]
commit now
```

```vendors
ios-xe:
  cmd: |
    ip prefix-list FROM-AS65002 seq 10 permit 10.255.0.2/32
    ip prefix-list FROM-AS65002 seq 20 permit 192.168.2.0/24
    router bgp 65001
     address-family ipv4 unicast
      neighbor 10.0.12.1 prefix-list FROM-AS65002 in
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m_irg-external-sp-0.html
junos:
  cmd: |
    set policy-options policy-statement import-as65002 term 1 from route-filter 10.255.0.2/32 exact
    set policy-options policy-statement import-as65002 term 1 from route-filter 192.168.2.0/24 exact
    set policy-options policy-statement import-as65002 term 1 then accept
    set policy-options policy-statement import-as65002 term 2 then reject
    set protocols bgp group ebgp import import-as65002
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/basic-routing-policies.html
```

**Try it half done.** Before you configure `r2`, ping `h2` from `h1` (`ping -c3 -W1 192.168.2.10`). In our run, with only `r1`'s policy in place and `active-routes 2` on `r1`, it gave `3 packets transmitted, 0 received, 100% packet loss`. The echo requests reached `h2`. The replies had no route back, because `r2` was still rejecting `192.168.1.0/24`.
<!-- /only -->
<!-- only: frr -->
**Try it half done.** Before you configure `r2`, ping `h2` from `h1` (`ping -c3 -W1 192.168.2.10`) and compare the result with your prediction.
<!-- /only -->

Now do the mirror image on `r2`, accepting only AS 65001's loopback and customer LAN:

<!-- only: srl -->
```on:r2
enter candidate
set / routing-policy prefix-set from-as65001 prefix 10.255.0.1/32 mask-length-range exact
set / routing-policy prefix-set from-as65001 prefix 192.168.1.0/24 mask-length-range exact
set / routing-policy policy import-as65001 statement 10 match prefix prefix-set from-as65001
set / routing-policy policy import-as65001 statement 10 action policy-result accept
set / routing-policy policy import-as65001 default-action policy-result reject
set / network-instance default protocols bgp group ebgp import-policy [ import-as65001 ]
commit now
```
<!-- /only -->
<!-- only: frr -->
```on:r2
configure terminal
ip prefix-list from-as65001 seq 10 permit 10.255.0.1/32
ip prefix-list from-as65001 seq 20 permit 192.168.1.0/24
route-map import-as65001 permit 10
 match ip address prefix-list from-as65001
exit
router bgp 65002
 address-family ipv4 unicast
  neighbor ebgp route-map import-as65001 in
end
```
<!-- /only -->

<!-- only: srl -->
The counters are not instant. In our runs `active-routes` changed 7 to 9 s after the `commit`. The routes were in `show network-instance default route-table ipv4-unicast summary` within about a second. If you still see `active-routes 0` straight after committing, wait a few seconds and look again.
<!-- /only -->
<!-- only: frr -->
Inspect `r1`'s session, its BGP table (`Loc-RIB`) and the BGP routes in its routing table:
<!-- /only -->

<!-- only: srl -->
Inspect `r1`'s BGP `Loc-RIB` and active route table:
<!-- /only -->
<!-- only: frr -->
```on:r1
show bgp summary
show bgp ipv4 unicast
show ip route bgp
```
<!-- /only -->

<!-- only: srl -->
```on:r1
show network-instance default protocols bgp routes ipv4 summary
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-protocol.html
sros:
  cmd: show router bgp routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route protocol bgp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/bgp-peering-sessions.html
sros:
  cmd: show router bgp routes
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1224-ebgp-def-reject-policy-md-cli.html
```
<!-- /only -->
<!-- only: frr -->
`PfxRcd` is now `2`, and both `10.255.0.2/32` and `192.168.2.0/24` appear as `*>` in the BGP table
and as `B>*` in the routing table with distance `20`:
<!-- /only -->

<!-- only: srl -->
Both `10.255.0.2/32` and `192.168.2.0/24` now appear as `u*>` (used, valid, best) in the BGP RIB and `Active: True` with route preference `170` in the route table:
<!-- /only -->
<!-- only: frr -->
```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.12.1       4      65002        64        65        6    0    0 00:02:27            2        2 N/A

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.0.12.0/31     0.0.0.0                  0         32768 ?
 *>  10.255.0.1/32    0.0.0.0                  0         32768 ?
 *>  10.255.0.2/32    10.0.12.1                0             0 65002 ?
 *>  172.20.20.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.1.0/24   0.0.0.0                  0         32768 ?
 *>  192.168.2.0/24   10.0.12.1                0             0 65002 ?

B>* 10.255.0.2/32 [20/0] via 10.0.12.1, eth1, weight 1, 00:00:12
B>* 192.168.2.0/24 [20/0] via 10.0.12.1, eth1, weight 1, 00:00:12
```
<!-- /only -->

<!-- only: srl -->
```text
+--------+----------------+-----------+-----+---------+-----------+
| Status | Network        | Next Hop  | MED | LocPref | Path Val  |
+========+================+===========+=====+=========+===========+
| u*>    | 10.255.0.2/32  | 10.0.12.1 |     |         | i[65002]  |
| u*>    | 192.168.2.0/24 | 10.0.12.1 |     |         | i[65002]  |
+--------+----------------+-----------+-----+---------+-----------+
```
<!-- /only -->
<!-- only: frr -->
In the BGP table, `*>` means **valid** (`*`) and **best** (`>`), and `65002 ?` is the `AS_PATH`
followed by the `ORIGIN` code. In the routing table, `B` is the source (BGP), `>` marks the
selected route, and `*` means it's installed in the kernel's FIB; `[20/0]` is the administrative
distance (`20` for eBGP) and the metric.
<!-- /only -->

<!-- only: srl -->
In that summary table, `u*>` means the route is **used** in the FIB (`u`), **valid** (`*`), and **best** (`>`). `Path Val` combines the `ORIGIN` code (`i` = IGP) with the `AS_PATH` (`[65002]`). The four `afi-safi ipv4-unicast` counters you checked earlier map onto the RIBs like this:

| Counter | What it counts |
|---|---|
| `received-routes` | `Adj-RIB-In` |
| `sent-routes` | `Adj-RIB-Out` |
| `active-routes` | the subset promoted to `Loc-RIB` (now `2`) |
| `rejected-routes` | the subset dropped by import policy (now `0`) |
<!-- /only -->
<!-- only: frr -->
`show bgp neighbors 10.0.12.1` now lists both
`Route map for incoming advertisements is *import-as65002` and the outgoing `*export-local`, and
its `Route Refresh` count hasn't moved (`3` sent, `3` received, left over from the lab's setup,
before and after): `r1` re-read its own `Adj-RIB-In` copy instead of asking `r2` to send everything
again. A capture on `r1`'s `eth1` across the commit agreed: nothing but `KEEPALIVE`s, one each way
every 3 seconds, and no `UPDATE` or `ROUTE-REFRESH`.
<!-- /only -->

Now test end-to-end Internet Control Message Protocol (ICMP) forwarding from **Tests** (**Traceroute h1 → h2** and **Traceroute h2 → h1**), or directly on `h1`:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c3 -W1 192.168.2.10
```

<!-- only: srl -->
```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.919 ms
 2  10.0.12.1  1.244 ms
 3  192.168.2.10  0.579 ms
3 packets transmitted, 3 received, 0% packet loss, time 2064ms
```

Three hops (`r1`'s LAN address, `r2`'s link address, `h2`), and `0% packet loss`. Times differ per run.

```show
title: h1's pings crossing the AS boundary
text: Live. Ping h2 from h1 with this card active. Before r2 has its policy you see only echo requests here; after, replies too.
live:
  link: r1:e1-1
  filter: icmp
  label: ICMP
  color: "#e8590c"
```

Start **Steady ping h1 → h2 (60 s)** and open **Flows** to watch bidirectional packets cross `h1–r1–r2–h2`.
<!-- /only -->
<!-- only: frr -->
You should see three hops (`192.168.1.1` → `10.0.12.1` → `192.168.2.10`) and `0% packet loss`. Start **Steady ping h1 → h2 (60 s)** and open **Flows** to watch bidirectional packets cross `h1–r1–r2–h2`.
<!-- /only -->

Step through one ping and its reply, as the traceroutes showed them:

<!-- only: srl -->
```show
title: End-to-end ICMP between h1 (AS65001) and h2 (AS65002)
text: After Task 1 installs both BGP routes into each router's FIB, forward traffic crosses r1 → r2 and replies return via r2 → r1.
simulate:
  - caption: h1 sends an echo request with destination address 192.168.2.10 to its gateway r1. r1's FIB now has 192.168.2.0/24 from BGP with next hop 10.0.12.1, so it forwards the packet out e1-1 to r2, which delivers it to h2.
    send:
      - {path: [h1, r1, r2, h2], label: "ICMP echo", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: h2 replies with destination address 192.168.1.10. r2 has accepted r1's routes too, so it has 192.168.1.0/24 with next hop 10.0.12.0 and the reply comes back. A route in each direction is what makes the ping work.
    send:
      - {path: [h2, r2, r1, h1], label: "echo reply", color: "#c2255c", pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: End-to-end ICMP between h1 (AS65001) and h2 (AS65002)
text: After Task 1 installs both BGP routes into each router's FIB, forward traffic crosses r1 → r2 and replies return via r2 → r1.
simulate:
  - caption: h1 sends an echo request with destination address 192.168.2.10 to its gateway r1. r1's FIB now has 192.168.2.0/24 from BGP with next hop 10.0.12.1, so it forwards the packet out eth1 to r2, which delivers it to h2.
    send:
      - {path: [h1, r1, r2, h2], label: "ICMP echo", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10}}
  - caption: h2 replies with destination address 192.168.1.10. r2 has accepted r1's routes too, so it has 192.168.1.0/24 with next hop 10.0.12.0 and the reply comes back. A route in each direction is what makes the ping work.
    send:
      - {path: [h2, r2, r1, h1], label: "echo reply", color: "#c2255c", pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10}}
```
<!-- /only -->

### What happened

Follow `192.168.2.0/24` through what you just did on `r1`:

<!-- only: srl -->
1. **Re-evaluation in memory:** SR Linux keeps raw received routes in `Adj-RIB-In`. So attaching `import-as65002` re-evaluated them at once. It didn't drop the Transmission Control Protocol (TCP) session or send `r2` a `ROUTE-REFRESH`, the message that asks a peer for its routes again (RFC 2918). A router that throws rejected routes away on arrival has to send a `ROUTE-REFRESH`, or tear down TCP, to get them back.
2. **Statement matching:** `192.168.2.0/24` matches statement 10 (`prefix-set from-as65002`, `mask-length-range exact`), so it is accepted. A more-specific `/25` or an unexpected prefix would miss statement 10 and hit `default-action reject`.
3. **Best path and `Loc-RIB`:** both prefixes entered `Loc-RIB` (`active-routes 2`, `rejected-routes 0`), marked `u*>`.
4. **Route table and FIB:** `NEXT_HOP 10.0.12.1` resolves directly over `ethernet-1/1.0`, so both routes were programmed into the FIB.
<!-- /only -->
<!-- only: frr -->
1. **Re-evaluation in memory:** `soft-reconfiguration inbound` (from the previous lab) keeps raw received routes in `Adj-RIB-In`. So attaching the inbound route-map re-evaluated them at once. It didn't drop the Transmission Control Protocol (TCP) session or send `r2` a `ROUTE-REFRESH`, the message that asks a peer for its routes again (RFC 2918). A router that throws rejected routes away on arrival has to send a `ROUTE-REFRESH`, or tear down TCP, to get them back.
2. **Sequence matching:** both prefixes matched prefix-list `from-as65002` (`192.168.2.0/24` in sequence 20, an exact match), so route-map sequence 10 permitted them. A more-specific `/25` or an unexpected prefix would miss it and hit the route-map's implicit deny.
3. **Best path and `Loc-RIB`:** both entered `Loc-RIB` (`PfxRcd 2`), marked `*>` (valid, best).
4. **Routing table and FIB:** `NEXT_HOP 10.0.12.1` resolved directly over `eth1`, so `zebra` programmed both routes into the kernel's FIB.
<!-- /only -->

<!-- only: srl -->
**Nothing crossed the wire.** We checked with a capture on `r1`'s link (`tcp port 179`) across both commits. In 16 seconds the only BGP messages either way were `KEEPALIVE`s, three seconds apart. No `UPDATE`, no `ROUTE-REFRESH` (message type 5, RFC 2918): the change was entirely local.
<!-- /only -->
<!-- only: frr -->
In `show` output the change shows in two places: `show bgp summary` changed `State/PfxRcd` from `(Policy)` to `2`, and the two prefixes appeared in `show bgp ipv4 unicast`.
<!-- /only -->

<!-- only: srl -->
If a peer ever advertises an unexpected prefix, for instance a more-specific `/25` inside `192.168.2.0/24`, it still appears in `received-routes` (`Adj-RIB-In`) while `rejected-routes` goes up by one. That makes policy audits easy without packet captures.
<!-- /only -->
<!-- only: frr -->
**Without the stored copy.** We tried it on `r2`: `no neighbor ebgp soft-reconfiguration inbound`, then attached `import-as65001` while capturing on `r2`'s `eth1`. This time `r2` had nothing to re-read, so it asked. It sent one 23-byte `ROUTE-REFRESH` for IPv4 unicast. `r1` answered at once with a `ROUTE-REFRESH` of subtype 1, its two `UPDATE`s (`10.255.0.1/32`, `192.168.1.0/24`), and a `ROUTE-REFRESH` of subtype 2.

Those two subtypes are the Enhanced Route Refresh markers (RFC 7313 §3.2), Beginning and End of Route Refresh. Both routers advertise the capability (`Enhanced Route Refresh: advertised and received` in `show bgp neighbors`). So `r1` brackets the resend, and `r2` can tell when it has everything. The session stayed up; only the routes were sent again.

```figure
type: header
title: "ROUTE-REFRESH from r2 for IPv4 unicast, 23 bytes"
note: "Layout from RFC 2918 §3 and RFC 7313 §3.2."
fields:
  - {name: Marker, bits: 128, value: "all ones", about: "Every BGP message starts with 16 bytes of 0xff"}
  - {name: Length, bits: 16, value: 23, about: "The whole message, header included"}
  - {name: Type, bits: 8, value: "5 (ROUTE-REFRESH)", highlight: true}
  - {name: AFI, bits: 16, value: "1 (IPv4)"}
  - {name: Subtype, bits: 8, value: "0 (request)", highlight: true, about: "RFC 2918's Reserved byte; RFC 7313 uses it: 1 = BoRR, 2 = EoRR"}
  - {name: SAFI, bits: 8, value: "1 (unicast)"}
```

```show
title: r1's BGP session to r2
text: Live. Keep this card active while you attach the import policy on r1. With soft-reconfiguration inbound only KEEPALIVEs cross; on a router without it, you would see ROUTE-REFRESH and UPDATEs.
live:
  link: r1:eth1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

**What the filter does to a surprise.** We then made `r2` advertise one more route, `192.168.2.128/25`, a more-specific inside its own LAN. On `r1`, `received-routes` listed three routes and ended `Total number of prefixes 3 (1 filtered)`; `show bgp ipv4 unicast neighbors 10.0.12.1 routes`, the accepted ones, listed two; `PfxRcd` stayed `2`; and `h1`'s traceroute to `h2` still went `192.168.1.1`, `10.0.12.1`, `192.168.2.10`.

The `/25` matched neither sequence of `from-as65002`, an exact-match list, and fell to the route-map's implicit deny. In `received-routes` it still shows `*>`: that listing is the raw `Adj-RIB-In`, before policy, so the flags there don't mean it was used.
<!-- /only -->

BGP is strictly a control-plane protocol: it never encapsulates user packets. Once both routers resolved the remote LAN's `NEXT_HOP` into their FIBs, `h1`'s packets crossed `r1 → r2 → h2` and `h2`'s replies returned along `r2 → r1 → h1`.

<details class="deeper"><summary>Going deeper: RFC 8212 and route preference across vendors</summary>

<!-- only: srl -->
**RFC 8212 defaults:** SR Linux 25.10 enables `ebgp-default-policy import-reject-all true` and `export-reject-all true` by default. FRR 10.4 with `frr defaults traditional` likewise enforces RFC 8212 (`bgp ebgp-requires-policy` on by default), whereas `frr defaults datacenter` disables it.
<!-- /only -->
<!-- only: frr -->
**RFC 8212 defaults:** FRR 10.4 with `frr defaults traditional` enforces RFC 8212 (`bgp ebgp-requires-policy`, on by default), whereas `frr defaults datacenter` disables it. SR Linux has the same default as `ebgp-default-policy import-reject-all true` and `export-reject-all true`.
<!-- /only -->

<!-- only: srl -->
**Route preference / administrative distance:** SR Linux installs BGP routes in the route table with preference `170` (the `Pref` column of `r1`'s route table above) for both eBGP and iBGP, whereas FRR uses administrative distances `20` for eBGP and `200` for iBGP (`ZEBRA_EBGP_DISTANCE_DEFAULT` and `ZEBRA_IBGP_DISTANCE_DEFAULT` in FRR 10.4's `lib/frrdistance.h`; `show ip route` on an FRR router prints `distance 20` for an eBGP route).
<!-- /only -->
<!-- only: frr -->
**Route preference / administrative distance:** FRR uses Cisco-style administrative distances (`20` for eBGP, `200` for iBGP), whereas SR Linux installs BGP routes with preference `170` for both.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: what a real Internet-border import policy contains</summary>

This lab's import policy names two exact prefixes. That works for a customer whose prefixes you
know. A real border policy layers several checks, each stopping a different failure, roughly in
this order:

| Check | What it rejects | Failure it prevents |
|---|---|---|
| **Bogon prefixes** | special-use and unallocated space: `0.0.0.0/8`, `10.0.0.0/8`, `127.0.0.0/8`, `169.254.0.0/16`, `172.16.0.0/12`, `192.168.0.0/16`, `224.0.0.0/4`, `240.0.0.0/4` and the documentation ranges (RFC 6890 lists most of these; the multicast block belongs to a separate Internet Assigned Numbers Authority registry) | a peer leaking its private addressing into yours |
| **Too specific** | IPv4 longer than `/24`, IPv6 longer than `/48` | table bloat; RFC 7454 §6.1.3 notes they are generally neither announced nor accepted, so they wouldn't work anyway |
| **Your own space** | your own prefixes coming back from outside | someone hijacking your addresses toward themselves |
| **Bogon Autonomous System Numbers (ASNs)** | `AS_PATH`s containing private ASNs, `0` or `23456` (RFC 7454 §9 on private ASNs, RFC 7607 on AS 0, RFC 6793 on 23456, the placeholder AS_TRANS) | leaked internal routes |
| **First AS** | paths whose leftmost ASN isn't the peer's | a peer pretending a route came from elsewhere (RFC 4271 §6.3 allows this check) |
| **Per-customer prefix list** | anything the customer hasn't registered, built from Internet Routing Registry (IRR) objects with tools like `bgpq4` | a customer leaking its other providers' routes, as in the 2019 Verizon incident |
| **Route Origin Validation (ROV)** | routes whose origin AS a signed Resource Public Key Infrastructure (RPKI) record says is wrong (`inet-rpki-rov`) | origin hijacks and mistaken originations |
| **Maximum prefixes** | the whole session, if the peer sends more than an agreed number | a full-table leak overwhelming you |

The Mutually Agreed Norms for Routing Security program lists filtering of your own and
your customers' announcements, anti-spoofing, up-to-date contact data and publishing routing data
so others can validate it among the steps it asks network operators to take.

**Maximum prefixes in detail.** Exceeding the limit closes the session with `NOTIFICATION` 6/1
(Cease, Maximum Number of Prefixes Reached, RFC 4486 §4). That is deliberate: a hard stop is better than
<!-- only: srl -->
accepting a leak.

On SR Linux the per-family `prefix-limit-received` `max-received-routes` (which counts routes accepted *and* rejected by import policy) tears the session down when exceeded, or only logs if `prevent-teardown` is `true`; the `prefix-limit-restart-timer` you saw in the timers lab sets when the session comes back by itself (SR Linux 25.10 Yet Another Next Generation (YANG) data model).
<!-- /only -->
<!-- only: frr -->
accepting a leak. On FRR, `neighbor … maximum-prefix N` tears the session down when the peer sends more than N routes (add `warning-only` to just log, or `restart M` to retry after M minutes); `show bgp summary` then shows `Idle (PfxCt)`.
<!-- /only -->

</details>

<details class="deeper"><summary>Going deeper: from Loc-RIB to the forwarding table</summary>

Winning best path isn't the last step. A BGP route only forwards packets once the router knows how
to reach its `NEXT_HOP`:

1. **Resolve the next hop.** The router looks `10.0.12.1` up in its main route table. Here it's on
   a connected `/31`, so it resolves at once to the interface toward `r2`. For an iBGP route the
   next hop is often a loopback many hops away, and the lookup lands on an IGP route instead: that
   is **recursive** resolution, and later labs depend on it.
2. **Check it's usable.** A route whose next hop resolves to nothing is kept in the BGP table but is
<!-- only: srl -->
   not valid, never best, and never installed. SR Linux shows the result in the BGP route table: `u*>` means used, valid and best; a route whose next hop can't be resolved loses its `*` and `u`, and the route table never sees it.
<!-- /only -->
<!-- only: frr -->
   not valid, never best, and never installed. FRR marks such a route `inaccessible` in `show bgp ipv4 unicast <prefix>` and leaves out the `*`, so it never reaches zebra or the kernel.
<!-- /only -->
3. **Compete with other protocols.** The best BGP route is offered to the main route table, where a
   static or IGP route for the same prefix may beat it on preference (administrative distance).
4. **Program the forwarding table.** The winner is written to the FIB
   with the resolved outgoing interface and the neighbor's Media Access Control (MAC) address.

If the next hop later becomes unreachable (the IGP route to it disappears), the router re-runs this
chain for every BGP route using that next hop and withdraws them all, without any message from the
peer. FRR, for example, tracks next hops rather than individual prefixes (zebra next-hop tracking), so
one IGP change is evaluated once per next hop, however many BGP routes use it.

</details>

<!-- only: srl -->
```quiz
question: "Suppose only `r1` had its import policy, so only `r1` installs `192.168.2.0/24`. Would `h1`'s ping to `h2` succeed?"
choices:
  - text: "Yes: `r1` has the route, so the echo reaches `h2` and the reply comes back"
    why: "The echo reaches `h2`, but `r2` needs a route for the reply's destination `192.168.1.10`, and it has none until its own import policy accepts `r1`'s routes."
  - text: "No: the echo gets there, but `r2` can't route the reply until it has its own import policy"
    correct: true
    why: "Forwarding works one direction at a time. Both routers need the other side's prefix in their forwarding table, which is why Task 1 has a mirror on `r2`."
  - text: "No: the echo never leaves `r1`"
    why: "With `192.168.2.0/24` active on `r1`, the echo is forwarded out `ethernet-1/1` with next hop `10.0.12.1`."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Suppose only `r1` had its inbound route-map, so only `r1` installs `192.168.2.0/24`. Would `h1`'s ping to `h2` succeed?"
choices:
  - text: "Yes: `r1` has the route, so the echo reaches `h2` and the reply comes back"
    why: "The echo reaches `h2`, but `r2` needs a route for the reply's destination `192.168.1.10`, and it has none until its own import policy accepts `r1`'s routes."
  - text: "No: the echo gets there, but `r2` can't route the reply until it has its own import policy"
    correct: true
    why: "Forwarding works one direction at a time. Both routers need the other side's prefix, which is why Task 1 has a mirror on `r2`."
  - text: "No: the echo never leaves `r1`"
    why: "With `192.168.2.0/24` installed on `r1`, the echo is forwarded out `eth1` toward `10.0.12.1`."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "What changed on the wire when you attached the import policy on `r1`?"
choices:
  - text: "`r1` reset the session and `r2` resent its routes"
    why: "There was no reset: the routes were already in `r1`'s Adj-RIB-In, so SR Linux could run the new policy on them locally."
  - text: "Nothing: `r1` re-ran the new policy on routes already in its Adj-RIB-In"
    correct: true
    why: "Keeping the unfiltered Adj-RIB-In means a policy change takes effect without a new UPDATE or a route refresh."
  - text: "`r1` sent a ROUTE_REFRESH asking `r2` for its routes again"
    why: "That's needed only by routers that don't keep the unfiltered routes. SR Linux did keep them here."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why did `r1` not need to ask `r2` to resend its routes after you attached the route-map?"
choices:
  - text: "`soft-reconfiguration inbound` kept an unfiltered copy of `r2`'s routes, so `r1` could re-run the policy locally"
    correct: true
    why: "That's why the Route Refresh counter didn't move. Without the stored copy, FRR would send a ROUTE-REFRESH to get the routes again."
  - text: "BGP resends every route every 60 seconds"
    why: "BGP never refreshes routes on a timer; it sends an UPDATE only when something changes."
  - text: "Attaching a route-map resets the session"
    why: "The session stayed up; the uptime in `show bgp summary` kept counting."
```
<!-- /only -->

<!-- only: srl -->
```quiz
question: "Why is turning off `import-reject-all` a poor fix at a real Internet border?"
choices:
  - text: "It would accept whatever the neighbor sends, including leaked or hijacked routes"
    correct: true
    why: "That's how the 2019 Verizon leak spread: more-specific routes nobody should have accepted were accepted on import and passed on."
  - text: "It would stop the session coming up"
    why: "The session is already Established; the setting only decides which routes enter Loc-RIB."
  - text: "It would stop `r1` advertising its own routes"
    why: "Export is controlled separately by the export policy and `export-reject-all`."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why is turning off `bgp ebgp-requires-policy` a poor fix at a real Internet border?"
choices:
  - text: "The router would accept whatever the neighbor sends, including leaked or hijacked routes"
    correct: true
    why: "That's how the 2019 Verizon leak spread: more-specific routes nobody should have accepted were accepted on import and passed on."
  - text: "The session would stop coming up"
    why: "The session is Established either way; the setting only decides whether routes are exchanged without a policy."
  - text: "It would only affect IPv6"
    why: "It applies to every address family on eBGP sessions."
```
<!-- /only -->

## Summary

- A route from an eBGP peer waits in the Adj-RIB-In until an import policy accepts it. RFC 8212 makes that the default.
- An accepted route must still win best path, beat other protocols in the main route table, and have a NEXT_HOP the router can resolve. Then it reaches the forwarding table.
<!-- only: srl -->
- You saw 2 routes received, 0 active and 2 rejected. After you attached a policy naming two exact prefixes, both routes became active.
<!-- /only -->
<!-- only: frr -->
- You saw r2's two routes arrive while the summary said Policy instead of a count. After you attached a route-map naming two exact prefixes, the count became 2.
<!-- /only -->
- With only r1's policy in place, h1's ping reached h2 but the replies had no route back. Forwarding needs a route in each direction, so r2 needed its policy too.
- r1 had kept the received routes, so the new policy ran on that copy. Nothing but KEEPALIVE messages crossed the link.
- BGP only fills in the routes. The packets from h1 to h2 crossed the two ASes as plain IP.
- The missing import filters behind the June 2019 leak show what the default protects against. A real border policy checks much more than two exact prefixes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Default-deny (RFC 8212) | An eBGP session exchanges no routes in a direction until a policy allows it | Concepts for this lab |
| Import policy | The rules that decide which received routes may enter the Loc-RIB | Concepts for this lab |
<!-- only: srl -->
| Route preference | SR Linux's ranking of protocols for the same prefix, called administrative distance on FRR and Cisco; SR Linux gives BGP 170 | Concepts for this lab |
<!-- /only -->
<!-- only: frr -->
| Administrative distance | The ranking of protocols for the same prefix, called route preference on SR Linux; eBGP has 20 and iBGP 200 | Concepts for this lab |
<!-- /only -->
| Forwarding Information Base (FIB) | The table the router forwards packets with | Concepts for this lab |
| Control plane | The part that builds the routes; BGP belongs here and never touches user packets | Concepts for this lab |
| More-specific route | A longer prefix inside a larger one; it always wins in forwarding | RFC 8212 default-deny and end-to-end forwarding |
| ROUTE-REFRESH | The message that asks a peer to send its routes again | What happened |
| Bogon | A prefix or ASN that should never appear on the Internet, such as private space | What happened (Going deeper) |
| Maximum prefixes | A limit on the number of routes from a peer; exceeding it closes the session | What happened (Going deeper) |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-ebgp-fundamentals-import-rfc8212
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-ebgp-fundamentals-import-rfc8212-frr
```
<!-- /only -->

## Security lens

<!-- only: srl -->
- Turning off RFC 8212 (`import-reject-all false`) or accepting `0.0.0.0/0` lets a peer hijack traffic by announcing more-specific subnets (such as `192.168.1.0/25` inside your own `/24`) or leaking thousands of unrelated routes.
<!-- /only -->
<!-- only: frr -->
- Turning off RFC 8212 (`no bgp ebgp-requires-policy`) or accepting `0.0.0.0/0` lets a peer hijack traffic by announcing more-specific subnets (such as `192.168.1.0/25` inside your own `/24`) or leaking thousands of unrelated routes.
<!-- /only -->
- A peer flooding millions of random prefixes can exhaust router memory and crash BGP.
<!-- only: srl -->
- Notice it: watch `rejected-routes` and `received-routes` in `info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast`.
- Stop it: enforce explicit `exact` prefix-sets, configure `prefix-limit-received` (max-prefix), and validate origins with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`).
<!-- /only -->
<!-- only: frr -->
- Notice it: compare `received-routes` with `PfxRcd` in `show bgp summary` for 10.0.12.1.
- Stop it: enforce explicit prefix-lists, configure `neighbor … maximum-prefix`, and validate origins with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`).
<!-- /only -->

## Further consideration

1. Suppose `r2` suddenly advertised `192.168.2.0/25` (a more-specific subnet inside `192.168.2.0/24`). Would `import-as65002` accept or reject it, and why did the 2019 Verizon leak depend on more-specific announcements (for example, `/24`s carved out of a larger block)?
<!-- only: srl -->
2. Beyond a static `prefix-set`, what additional controls belong in an inbound policy at a real Internet Exchange Point (IXP) — bogon filtering, max-prefix limits, Internet Routing Registry (IRR) prefix lists, and RPKI ROV — and what failure mode does each prevent?
<!-- /only -->
<!-- only: frr -->
2. Beyond a static prefix-list, what additional controls belong in an inbound policy at a real Internet Exchange Point (IXP) — bogon filtering, max-prefix limits, Internet Routing Registry (IRR) prefix lists, and RPKI ROV — and what failure mode does each prevent?
<!-- /only -->
3. Your import policy names two exact prefixes. What happens on the day AS 65002 legitimately adds a third LAN, and how would you keep the policy current without going back to accepting everything?

## Reference

<!-- only: srl -->
- [RFC 8212 §1, §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default External BGP (EBGP) Route Propagation Behavior without Policies; the permissive history (§1); "SHALL NOT be considered eligible in the Decision Process" without an import policy, and no Adj-RIB-Out without an export policy (§3); [Appendix A](https://www.rfc-editor.org/rfc/rfc8212.html#appendix-A): the two-release transition
- [Nokia SR Linux 25.10 BGP & Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `ebgp-default-policy` and `import-policy`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`
<!-- /only -->
<!-- only: frr -->
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): Default External BGP (EBGP) Route Propagation Behavior without Policies; §1 (history), §3 (import and export rules); [Appendix A](https://www.rfc-editor.org/rfc/rfc8212.html#appendix-A): the two-release transition
- [RFC 2918 §3](https://www.rfc-editor.org/rfc/rfc2918.html#section-3) and [RFC 7313 §3.2](https://www.rfc-editor.org/rfc/rfc7313.html#section-3.2): the `ROUTE-REFRESH` message and its BoRR/EoRR subtypes (the figure)
- [FRR 10.4 source, lib/frrdistance.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/frrdistance.h): default distances eBGP 20, iBGP 200
- Live output from this lab (FRR 10.4.1): `(Policy)` and `0 accepted, 2 sent prefixes` before Task 1, the KEEPALIVE-only capture and Route Refresh counters, the refresh exchange without soft reconfiguration, and the filtered `/25`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`, `soft-reconfiguration inbound` and route-maps
<!-- /only -->
- Cloudflare, [How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/) (24 June 2019): AS 33154's optimizer more-specifics, leaked via AS 396531 to AS 701; Amazon, Linode, Cloudflare affected; about 15% of Cloudflare's traffic (Introduction)
- J. Mauch, J. Snijders and G. Hankins, [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html), July 2017, header and §1: authors and affiliations; route leaks, software defects and misconfiguration; the permissive early-Internet default; explicit import and export policies for consistent behavior across implementations (Introduction)
- [RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3): BGP operations and security, prefix and AS-path filtering guidance, /24 and /48 practice (Going deeper)
- [RFC 4271 §6.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.3): optional first-AS check (Going deeper)
- [FRR documentation: Next-Hop Tracking](https://docs.frrouting.org/en/latest/zebra.html): zebra tracks BGP next hops (Going deeper)
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html): special-purpose IP address registries (bogons) (Going deeper)
- [RFC 7454 §9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9): AS path filtering, private ASNs and the first-AS check; [RFC 7607](https://www.rfc-editor.org/rfc/rfc7607.html): AS 0 processing; [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html): AS_TRANS 23456; [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html#section-4): Cease subcodes, Maximum Number of Prefixes Reached (Going deeper)
<!-- only: srl -->
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `prefix-limit-received`, `max-received-routes`, `prevent-teardown`, `prefix-limit-restart-timer` (Going deeper)
<!-- /only -->
<!-- only: frr -->
- [FRR source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `maximum-prefix … warning-only` and `restart` (minutes); `Idle (PfxCt)` (Going deeper); the eBGP policy default changed in 7.4
- [FRR documentation, Basic Setup](https://docs.frrouting.org/en/latest/basic.html): saved configurations keep the defaults of the version that wrote them
<!-- /only -->
- [Mutually Agreed Norms for Routing Security](https://manrs.org/): routing security norms for network operators (Going deeper)
<!-- only: srl -->
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): ROUTE-REFRESH, BGP message type 5
- [FRR 10.4 source, lib/frrdistance.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/frrdistance.h): default distances eBGP 20, iBGP 200
- Live output from this lab (SR Linux 25.10): `ebgp-default-policy` state, the rejected routes with empty status, counters before and after, the half-done ping, the traceroute, and the capture showing only KEEPALIVEs while the policies were attached
<!-- /only -->
