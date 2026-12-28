# Inbound policy, RFC 8212 default-deny, and forwarding

## Before you start

- `bgp-ebgp-fundamentals-export-rib`: Border Gateway Protocol (BGP) Routing Information Base (RIB) model and export policy. You need the three RIBs, AS_PATH and NEXT_HOP, and how a policy matches a prefix.
- Internet Protocol (IP) forwarding: a router uses the longest matching prefix, and a ping needs a route in each direction.

## Scenario

Both `r1` (Autonomous System (AS) 65001) and `r2` (AS 65002) now export their loopbacks and customer Local Area Networks (LANs), and each router sees the other's prefixes sitting in `Adj-RIB-In`. Yet neither router has installed them, so `h1` still cannot reach `h2`. In this lab you add explicit Request for Comments (RFC) 8212 inbound policies and verify end-to-end forwarding across both Autonomous Systems (ASes).

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `r1` | SR Linux | Border router, AS 65001 | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.12.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | Border router, AS 65002 | `10.255.0.2/32` (`system0`) | `e1-1` `10.0.12.1/31` → `r1`, `e1-2` `192.168.2.1/24` → `h2` |
| `h1` | Host | Customer host (AS 65001) | — | `eth1` `192.168.1.10/24` → `r1` (gw `192.168.1.1`) |
| `h2` | Host | Customer host (AS 65002) | — | `eth1` `192.168.2.10/24` → `r2` (gw `192.168.2.1`) |

## Concepts for this lab

**The problem.** In the previous lab (`bgp-ebgp-fundamentals-export-rib`), `r1` and `r2` attached export policies, so both prefixes crossed `r1–r2` into each router's `Adj-RIB-In`. Yet neither router installed them. That's the inbound half of **RFC 8212**: without an explicit import policy, routes from an External BGP (eBGP) peer are blocked before `Loc-RIB`. On SR Linux the switch is `ebgp-default-policy import-reject-all true`; on FRRouting (FRR) `traditional` it is `bgp ebgp-requires-policy`.

**Why deny by default.** BGP's historical default was to accept everything. Now imagine an operator brings up an eBGP session and forgets the inbound filter. A misconfigured customer or peer can then advertise thousands of more-specific prefixes, or another provider's table, and pull global traffic through the wrong network. With default-deny, a session does nothing until you declare which prefixes may come in and go out.

**What the safer default costs.** A forgotten policy now gives you a session that looks healthy and carries nothing, which is what you're about to look at.

The change can also bite on an upgrade: a router that relied on the old behavior could come back with no routes. The authors of RFC 8212 expected surprised operators. Their appendix suggests that vendors take two steps: one release that adds the setting and warns about incomplete configuration, and a later one that changes the default for new installations ([RFC 8212 Appendix A](https://www.rfc-editor.org/rfc/rfc8212.html#appendix-A)).

```mermaid
flowchart LR
  ARI["Adj-RIB-In<br/>raw received"] -->|import-policy| LOC["Loc-RIB<br/>u*> best path"]
  LOC -->|pref 170| RT["Route Table<br/>active route"]
  RT -->|next-hop lookup| FIB["FIB<br/>e1-1 -> 10.0.12.1"]
```

**From accepted route to forwarding.** Passing the import policy is only the first step. The diagram above shows the rest:

1. **Best path:** an accepted route competes in best-path selection, and the winner enters `Loc-RIB`.
2. **Route preference:** `Loc-RIB` offers the route to the main route table. There it competes with static and Interior Gateway Protocol (IGP) routes by **route preference**, called administrative distance on FRR and Cisco. SR Linux gives BGP routes preference `170`, for both eBGP and Internal BGP (iBGP); FRR uses `20` for eBGP and `200` for iBGP.
3. **Next hop:** the router resolves the route's `NEXT_HOP`. If that works, the route is programmed into the **Forwarding Information Base (FIB)**, the table the router actually forwards with.

**BGP only steers.** BGP is strictly a **control-plane** protocol. It never adds a header to user packets or wraps them. It simply installs `192.168.2.0/24 → 10.0.12.1` into `r1`'s FIB, so plain Internet Protocol (IP) packets from `h1` flow hop by hop to `h2`. See `bgp-reading-sessions-and-ribs` for the full three-RIB pipeline.

## RFC 8212 default-deny and end-to-end forwarding

For most of the Internet's history, BGP speakers sent and accepted every route on an eBGP session that had no policy attached. RFC 8212 §1 says the practice "dates back to the early days of the Internet", when operators were permissive so that all networks could reach each other.

Missing inbound filters still cause major outages. In June 2019 a customer network passed one provider's routes to another, Verizon, which accepted them and passed them on to the whole Internet. They were more-specific routes, which always win in forwarding, so traffic for services such as Amazon, Linode and Cloudflare was pulled toward the networks that leaked them. Filters on import at either of the two hops that accepted the routes would have stopped it. (Background has the details.)

**RFC 8212** changed the rule in 2017. Its §3 adds a rule to the BGP decision process: routes in an `Adj-RIB-In` from an eBGP peer "shall not be considered eligible in the Decision Process if no explicit Import Policy has been applied" (capitals in the original).

So they never reach `Loc-RIB`. The same section says no routes go into an eBGP peer's `Adj-RIB-Out` without an explicit export policy: that's the half you met in the previous lab. Inspect `r1`'s route counters right now to see it in action:

```on:r1
info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast
```

```text
    received-routes 2
    sent-routes 2
    active-routes 0
    rejected-routes 2
```

Both prefixes arrived from `r2` (`received-routes 2`), and SR Linux's default blocked both before `Loc-RIB` (`active-routes 0`, `rejected-routes 2`). That default is visible in state:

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

Step through why the routes stop, and what the import policy you're about to write will change:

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

The same gate in r1's own output, next to the two routes it holds back:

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

**Predict:** Task 1 starts on `r1` alone. With `r1`'s import policy in place but not yet `r2`'s, will `h1`'s ping to `h2` get any replies? If not, where does it break? And why would disabling `import-reject-all` instead be dangerous at a real Internet border?

**Task 1.** On `r1`, create prefix-set `from-as65002` (`10.255.0.2/32` and `192.168.2.0/24`, `exact`). Wrap it in policy `import-as65002`, and attach the policy to peer-group `ebgp`:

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

Now do the mirror image on `r2`, accepting only AS 65001's loopback and customer LAN:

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

The counters are not instant. In our runs `active-routes` changed 7 to 9 s after the `commit`. The routes were in `show network-instance default route-table ipv4-unicast summary` within about a second. If you still see `active-routes 0` straight after committing, wait a few seconds and look again.

Inspect `r1`'s BGP `Loc-RIB` and active route table:

```on:r1
show network-instance default protocols bgp routes ipv4 summary
show network-instance default route-table ipv4-unicast summary
```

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

Both `10.255.0.2/32` and `192.168.2.0/24` now appear as `u*>` (used, valid, best) in the BGP RIB and `Active: True` with route preference `170` in the route table:

```text
+--------+----------------+-----------+-----+---------+-----------+
| Status | Network        | Next Hop  | MED | LocPref | Path Val  |
+========+================+===========+=====+=========+===========+
| u*>    | 10.255.0.2/32  | 10.0.12.1 |     |         | i[65002]  |
| u*>    | 192.168.2.0/24 | 10.0.12.1 |     |         | i[65002]  |
+--------+----------------+-----------+-----+---------+-----------+
```

In that summary table, `u*>` means the route is **used** in the FIB (`u`), **valid** (`*`), and **best** (`>`). `Path Val` combines the `ORIGIN` code (`i` = IGP) with the `AS_PATH` (`[65002]`). The four `afi-safi ipv4-unicast` counters you checked earlier map onto the RIBs like this:

| Counter | What it counts |
|---|---|
| `received-routes` | `Adj-RIB-In` |
| `sent-routes` | `Adj-RIB-Out` |
| `active-routes` | the subset promoted to `Loc-RIB` (now `2`) |
| `rejected-routes` | the subset dropped by import policy (now `0`) |

Now test end-to-end Internet Control Message Protocol (ICMP) forwarding from **Tests** (**Traceroute h1 → h2** and **Traceroute h2 → h1**), or directly on `h1`:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
ping -c3 -W1 192.168.2.10
```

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

Step through one ping and its reply, as the traceroutes showed them:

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

### What happened

Follow `192.168.2.0/24` through what you just did on `r1`:

1. **Re-evaluation in memory:** SR Linux keeps raw received routes in `Adj-RIB-In`. So attaching `import-as65002` re-evaluated them at once. It didn't drop the Transmission Control Protocol (TCP) session or send `r2` a `ROUTE-REFRESH`, the message that asks a peer for its routes again (RFC 2918). A router that throws rejected routes away on arrival has to send a `ROUTE-REFRESH`, or tear down TCP, to get them back.
2. **Statement matching:** `192.168.2.0/24` matches statement 10 (`prefix-set from-as65002`, `mask-length-range exact`), so it is accepted. A more-specific `/25` or an unexpected prefix would miss statement 10 and hit `default-action reject`.
3. **Best path and `Loc-RIB`:** both prefixes entered `Loc-RIB` (`active-routes 2`, `rejected-routes 0`), marked `u*>`.
4. **Route table and FIB:** `NEXT_HOP 10.0.12.1` resolves directly over `ethernet-1/1.0`, so both routes were programmed into the FIB.

**Nothing crossed the wire.** We checked with a capture on `r1`'s link (`tcp port 179`) across both commits. In 16 seconds the only BGP messages either way were `KEEPALIVE`s, three seconds apart. No `UPDATE`, no `ROUTE-REFRESH` (message type 5, RFC 2918): the change was entirely local.

If a peer ever advertises an unexpected prefix, for instance a more-specific `/25` inside `192.168.2.0/24`, it still appears in `received-routes` (`Adj-RIB-In`) while `rejected-routes` goes up by one. That makes policy audits easy without packet captures.

BGP is strictly a control-plane protocol: it never encapsulates user packets. Once both routers resolved the remote LAN's `NEXT_HOP` into their FIBs, `h1`'s packets crossed `r1 → r2 → h2` and `h2`'s replies returned along `r2 → r1 → h1`.

<details class="deeper"><summary>Going deeper: RFC 8212 and route preference across vendors</summary>

**RFC 8212 defaults:** SR Linux 25.10 enables `ebgp-default-policy import-reject-all true` and `export-reject-all true` by default. FRR 10.4 with `frr defaults traditional` likewise enforces RFC 8212 (`bgp ebgp-requires-policy` on by default), whereas `frr defaults datacenter` disables it.

**Route preference / administrative distance:** SR Linux installs BGP routes in the route table with preference `170` (the `Pref` column of `r1`'s route table above) for both eBGP and iBGP, whereas FRR uses administrative distances `20` for eBGP and `200` for iBGP (`ZEBRA_EBGP_DISTANCE_DEFAULT` and `ZEBRA_IBGP_DISTANCE_DEFAULT` in FRR 10.4's `lib/frrdistance.h`; `show ip route` on an FRR router prints `distance 20` for an eBGP route).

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
accepting a leak.

On SR Linux the per-family `prefix-limit-received` `max-received-routes` (which counts routes accepted *and* rejected by import policy) tears the session down when exceeded, or only logs if `prevent-teardown` is `true`; the `prefix-limit-restart-timer` you saw in the timers lab sets when the session comes back by itself (SR Linux 25.10 Yet Another Next Generation (YANG) data model).

</details>

<details class="deeper"><summary>Going deeper: from Loc-RIB to the forwarding table</summary>

Winning best path isn't the last step. A BGP route only forwards packets once the router knows how
to reach its `NEXT_HOP`:

1. **Resolve the next hop.** The router looks `10.0.12.1` up in its main route table. Here it's on
   a connected `/31`, so it resolves at once to the interface toward `r2`. For an iBGP route the
   next hop is often a loopback many hops away, and the lookup lands on an IGP route instead: that
   is **recursive** resolution, and later labs depend on it.
2. **Check it's usable.** A route whose next hop resolves to nothing is kept in the BGP table but is
   not valid, never best, and never installed. SR Linux shows the result in the BGP route table: `u*>` means used, valid and best; a route whose next hop can't be resolved loses its `*` and `u`, and the route table never sees it.
3. **Compete with other protocols.** The best BGP route is offered to the main route table, where a
   static or IGP route for the same prefix may beat it on preference (administrative distance).
4. **Program the forwarding table.** The winner is written to the FIB
   with the resolved outgoing interface and the neighbor's Media Access Control (MAC) address.

If the next hop later becomes unreachable (the IGP route to it disappears), the router re-runs this
chain for every BGP route using that next hop and withdraws them all, without any message from the
peer. FRR, for example, tracks next hops rather than individual prefixes (zebra next-hop tracking), so
one IGP change is evaluated once per next hop, however many BGP routes use it.

</details>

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

## Summary

- A route from an eBGP peer waits in the Adj-RIB-In until an import policy accepts it. RFC 8212 makes that the default.
- An accepted route must still win best path, beat other protocols in the main route table, and have a NEXT_HOP the router can resolve. Then it reaches the forwarding table.
- You saw 2 routes received, 0 active and 2 rejected. After you attached a policy naming two exact prefixes, both routes became active.
- With only r1's policy in place, h1's ping reached h2 but the replies had no route back. Forwarding needs a route in each direction, so r2 needed its policy too.
- r1 had kept the received routes, so the new policy ran on that copy. Nothing but KEEPALIVE messages crossed the link.
- BGP only fills in the routes. The packets from h1 to h2 crossed the two ASes as plain IP.
- The missing import filters behind the June 2019 leak show what the default protects against. A real border policy checks much more than two exact prefixes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Default-deny (RFC 8212) | An eBGP session exchanges no routes in a direction until a policy allows it | Concepts for this lab |
| Import policy | The rules that decide which received routes may enter the Loc-RIB | Concepts for this lab |
| Route preference | SR Linux's ranking of protocols for the same prefix, called administrative distance on FRR and Cisco; SR Linux gives BGP 170 | Concepts for this lab |
| Forwarding Information Base (FIB) | The table the router forwards packets with | Concepts for this lab |
| Control plane | The part that builds the routes; BGP belongs here and never touches user packets | Concepts for this lab |
| More-specific route | A longer prefix inside a larger one; it always wins in forwarding | RFC 8212 default-deny and end-to-end forwarding |
| ROUTE-REFRESH | The message that asks a peer to send its routes again | What happened |
| Bogon | A prefix or ASN that should never appear on the Internet, such as private space | What happened (Going deeper) |
| Maximum prefixes | A limit on the number of routes from a peer; exceeding it closes the session | What happened (Going deeper) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ebgp-fundamentals-import-rfc8212
```

## Security lens

- Turning off RFC 8212 (`import-reject-all false`) or accepting `0.0.0.0/0` lets a peer hijack traffic by announcing more-specific subnets (such as `192.168.1.0/25` inside your own `/24`) or leaking thousands of unrelated routes.
- A peer flooding millions of random prefixes can exhaust router memory and crash BGP.
- Notice it: watch `rejected-routes` and `received-routes` in `info from state network-instance default protocols bgp neighbor 10.0.12.1 afi-safi ipv4-unicast`.
- Stop it: enforce explicit `exact` prefix-sets, configure `prefix-limit-received` (max-prefix), and validate origins with Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (`inet-rpki-rov`).

## Further consideration

1. Suppose `r2` suddenly advertised `192.168.2.0/25` (a more-specific subnet inside `192.168.2.0/24`). Would `import-as65002` accept or reject it, and why did the 2019 Verizon leak depend on more-specific announcements (for example, `/24`s carved out of a larger block)?
2. Beyond a static `prefix-set`, what additional controls belong in an inbound policy at a real Internet Exchange Point (IXP) — bogon filtering, max-prefix limits, Internet Routing Registry (IRR) prefix lists, and RPKI ROV — and what failure mode does each prevent?
3. Your import policy names two exact prefixes. What happens on the day AS 65002 legitimately adds a third LAN, and how would you keep the policy current without going back to accepting everything?

## Background

**The June 2019 leak, step by step.** On 24 June 2019 a Pennsylvania Internet provider, DQE Communications (AS 33154), ran a "BGP optimizer". It split routes it learned into more-specifics for internal traffic steering: Cloudflare's `104.20.0.0/20`, for example, became `104.20.0.0/21` and `104.20.8.0/21`. Those routes reached its customer Allegheny Technologies (AS 396531), which passed them to its other transit provider, Verizon (AS 701). Verizon accepted them and passed them on.

At the worst point Cloudflare lost about 15% of its global traffic.

## Reference

- [RFC 8212 §1, §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default External BGP (EBGP) Route Propagation Behavior without Policies; the permissive history (§1); "SHALL NOT be considered eligible in the Decision Process" without an import policy, and no Adj-RIB-Out without an export policy (§3); [Appendix A](https://www.rfc-editor.org/rfc/rfc8212.html#appendix-A): the two-release transition
- [Nokia SR Linux 25.10 BGP & Routing Policy Documentation](https://documentation.nokia.com/srlinux/): `ebgp-default-policy` and `import-policy`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp ebgp-requires-policy`
- Cloudflare, [How Verizon and a BGP Optimizer Knocked Large Parts of the Internet Offline Today](https://blog.cloudflare.com/how-verizon-and-a-bgp-optimizer-knocked-large-parts-of-the-internet-offline-today/) (24 June 2019): AS 33154's optimizer more-specifics, leaked via AS 396531 to AS 701; Amazon, Linode, Cloudflare affected; about 15% of Cloudflare's traffic (Background)
- [RFC 7454 §6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3): BGP operations and security, prefix and AS-path filtering guidance, /24 and /48 practice (Going deeper)
- [RFC 4271 §6.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.3): optional first-AS check (Going deeper)
- [FRR documentation: Next-Hop Tracking](https://docs.frrouting.org/en/latest/zebra.html): zebra tracks BGP next hops (Going deeper)
- [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html): special-purpose IP address registries (bogons) (Going deeper)
- [RFC 7454 §9](https://www.rfc-editor.org/rfc/rfc7454.html#section-9): AS path filtering, private ASNs and the first-AS check; [RFC 7607](https://www.rfc-editor.org/rfc/rfc7607.html): AS 0 processing; [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html): AS_TRANS 23456; [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html#section-4): Cease subcodes, Maximum Number of Prefixes Reached (Going deeper)
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `prefix-limit-received`, `max-received-routes`, `prevent-teardown`, `prefix-limit-restart-timer` (Going deeper)
- [Mutually Agreed Norms for Routing Security](https://manrs.org/): routing security norms for network operators (Going deeper)
- [RFC 2918](https://www.rfc-editor.org/rfc/rfc2918.html): ROUTE-REFRESH, BGP message type 5
- [FRR 10.4 source, lib/frrdistance.h](https://github.com/FRRouting/frr/blob/stable/10.4/lib/frrdistance.h): default distances eBGP 20, iBGP 200
- Live output from this lab (SR Linux 25.10): `ebgp-default-policy` state, the rejected routes with empty status, counters before and after, the half-done ping, the traceroute, and the capture showing only KEEPALIVEs while the policies were attached
