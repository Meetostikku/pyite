# Policy-based routing

## Introduction

**What PBR is.** Policy-Based Routing (PBR) lets a router choose a packet's next hop by more than its destination: its source, the interface it arrived on, or the protocol it carries.

**The problem.** Normal Internet Protocol (IP) forwarding is **destination-based**. Every router looks up only the destination IP address in its Forwarding Information Base (FIB). It ignores who sent the packet, which interface it arrived on, and which transport protocol it carries. So when two tenants share one router and send to the same server (`192.168.2.10`), both go out the same exit.

**An old idea, with an old warning.** In June 1989, H-W. Braun of Merit compared models of policy-based routing in Request for Comments (RFC) 1104. It already described what this lab builds, under the name policy-based packet filtering and forwarding: its goal is to enforce flows of traffic "on a per packet basis", down to single end systems. Its concerns are the trade-off in plain words. For tight policies, "each packet to be forwarded would need to be verified against a policy data base", which was expected to cost router performance. And the sheer number of policies could mean "a very high administrative effort" ([RFC 1104 §5](https://www.rfc-editor.org/rfc/rfc1104.html#section-5)).

**Where this lab fits.** This is the last of the module's three labs on isolation, tunnels and policy, after `routing-vrf-lite` and `routing-tunnels`, and the reading `routing-reading-isolation-tunnels-and-policy` gives the wider background. You steer one tenant's traffic by its source, see why such rules are hard to troubleshoot, and then steer by protocol. After it comes the module's last lab, `routing-troubleshooting`.

## Before you start

This lab assumes two earlier labs:

<!-- only: srl -->
- `routing-static`: how a router reads its route table, how longest match picks a row, and what a next hop is.
- `routing-route-selection`: how a router picks one route for a destination. This lab steps around that choice.
<!-- /only -->
<!-- only: frr -->
- `routing-static-frr`: how a router reads its route table, how longest match picks a row, and what a next hop is.
- `routing-route-selection-frr`: how a router picks one route for a destination. This lab steps
  around that choice.
<!-- /only -->

## Scenario

You run the edge router `r1` for a shared office building. Two customers rent space: customer A
(`h1`, `192.168.1.0/24`) and customer B (`h3`, `192.168.3.0/24`). The building has two exits to
the internet: Internet Service Provider (ISP) A through `r2`, cheap and the default, and ISP B
through `r3`, which customer B pays for. The server `h2` stands in for the internet.

Today `r1` sends everything to ISP A, because routing only looks at where a packet is going. Your
job: send customer B out through ISP B, keep traffic between the two customers inside the
building, and send one kind of customer A's traffic through ISP B too. Along the way you'll see
why policy routing is hard to troubleshoot.

| Node | Role | Addresses |
|---|---|---|
| `h1` | customer A | eth1 `192.168.1.10/24`, gateway `.1` |
| `h3` | customer B | eth1 `192.168.3.10/24`, gateway `.1` |
| `r1` | building edge, FRRouting (FRR) | eth1 `192.168.1.1/24`, eth2 `192.168.3.1/24`, eth3 `10.0.1.0/31` → r2, eth4 `10.0.2.0/31` → r3, lo `10.255.0.1/32` |
| `r2` | ISP A, FRR | eth1 `10.0.1.1/31`, eth2 `10.0.3.0/31` → r4, lo `10.255.0.2/32` |
<!-- only: srl -->
| `r3` | ISP B, Nokia SR Linux | e1-1 `10.0.2.1/31`, e1-2 `10.0.4.0/31` → r4, system0 `10.255.0.3/32` |
<!-- /only -->
<!-- only: frr -->
| `r3` | ISP B, FRR | eth1 `10.0.2.1/31`, eth2 `10.0.4.0/31` → r4, lo `10.255.0.3/32` |
<!-- /only -->
| `r4` | the internet, FRR | eth1 `10.0.3.1/31`, eth2 `10.0.4.1/31`, eth3 `192.168.2.1/24`, lo `10.255.0.4/32` |
| `h2` | server | eth1 `192.168.2.10/24`, gateway `.1` |

Customer B's addresses are announced to the internet by ISP B, so replies to `h3` always come back
through `r3`. Customer A's come back through `r2`.

## Concepts for this lab

For the wider background on Virtual Routing and Forwarding (VRF), tunnels and PBR, read `routing-reading-isolation-tunnels-and-policy`. This lab teaches everything it uses.

### Routing on more than the destination

**The fix.** **PBR** looks at packets arriving on an **ingress interface** *before* the normal FIB lookup runs. It checks an ordered list of rules, lowest sequence number first. A rule can match the source prefix, the destination prefix, the IP protocol or a Layer 4 port. **The first match wins**, just like an Access Control List (ACL). A matching packet is sent to another next hop or routing table instead.

The traps below are the day-to-day side of the second cost that RFC 1104 named (Introduction).

### How FRR's `pbrd` does it on Linux

On FRR, the `pbrd` daemon turns each `pbr-map` sequence into two Linux kernel objects:

1. A **Routing Policy Database (RPDB)** rule (`ip rule`). It matches the ingress interface (`iif`) and the header selectors. It points either to `lookup main` (for a bypass rule) or to a custom kernel routing table, numbered from `10000` upward.
2. A default route inside that custom table (`ip route show table 10000`), pointing at the rule's `set nexthop` address.

```mermaid
flowchart TD
  A["Packet arrives on ingress interface"] --> B{"RPDB rule seq 5<br/>(local bypass?)"}
  B -->|yes| M["lookup main FIB<br/>(normal routing)"]
  B -->|no| C{"RPDB rule seq 10<br/>(policy match?)"}
  C -->|yes| T["lookup table 10000<br/>(PBR next hop)"]
  C -->|no| M
  T -. "next hop unreachable" .-> M
```

Packets that match no rule fall through to the `main` routing table. So do packets whose policy next hop becomes unreachable, because `pbrd` then empties table `10000`.

<details class="deeper"><summary>Going deeper: the Linux routing policy database, rule by rule</summary>

Linux doesn't have one routing table; it has many. The **routing policy database** decides which ones a packet consults. Each packet walks the rule list in priority order, lowest number first. A fresh Linux box has three rules:

| Priority | Rule | Table holds |
|---|---|---|
| 0 | `from all lookup local` | The router's own and broadcast addresses: packets for the router itself are always delivered first |
| 32766 | `from all lookup main` | The normal routes; what `ip route` and FRR's `show ip route` show |
| 32767 | `from all lookup default` | Usually empty |

A rule has **selectors** and one **action**. Selectors include `from` (source prefix), `to` (destination prefix), `iif` (ingress interface), `oif`, `fwmark` (a mark set by the firewall), `tos`/`dsfield`, `ipproto`, `sport`/`dport` (port ranges, since kernel 4.17) and `uidrange` (the local user, for the router's own traffic). The usual action is `lookup TABLE`; others are `blackhole`, `unreachable`, `prohibit` and `goto` another rule.

The detail that makes PBR fail over: **a `lookup` that finds no route isn't the end**. The kernel moves on to the next rule. When `pbrd` empties table 10000, the customer B rule still matches, finds nothing, and the packet carries on to `main` at 32766. The reverse is also true: if table 10000 had held only a `/24` instead of a default route, everything else would quietly fall through to `main`, which can hide a half-working policy.

`pbrd` doesn't write rules itself. It hands each one to `zebra`, which installs it over netlink, and it asks `zebra`'s next-hop tracking to report when `10.0.2.1` stops being reachable. That's the event behind `Installed: no`.

</details>

### Where PBR gets tricky

PBR runs *before* the routing table and knows nothing about connected subnets. That sets three classic traps, and this lab walks you into each one:

| Trap | Where you meet it |
|---|---|
| A policy that also catches traffic for the router's own local subnets, and how a bypass rule fixes it | Part 2 |
| A policy next hop that fails: `pbrd` tracks each one (`Installed: yes/no`) and falls back to `main`, but is that enough? | Part 2 |
| A policy that matches only some protocols, so different traffic, your test tools included, takes different paths | Part 3 |

One habit covers all three. `show ip route` never shows PBR overrides, so an operator who reads only the main Routing Information Base (RIB) sees the wrong path. Always check both FRR's intent (`show pbr map`, `show pbr interface`) and the kernel's data plane (`ip rule`, `ip route show table <N>`).

### PBR or VRF-lite?

<!-- only: srl -->
PBR overrides are invisible in the main routing table, and every local subnet needs a bypass rule by hand. So PBR fits targeted exceptions better than full multi-tenancy. When two tenants need completely separate routing tables, default gateways or overlapping addresses, **VRF-lite** (`routing-vrf-lite`) fits better: each tenant owns its own isolated RIB and FIB, so no policy rule can send one tenant's traffic through another's table.
<!-- /only -->
<!-- only: frr -->
PBR overrides are invisible in the main routing table, and every local subnet needs a bypass rule by hand. So PBR fits targeted exceptions better than full multi-tenancy. When two tenants need completely separate routing tables, default gateways or overlapping addresses, **VRF-lite** (`routing-vrf-lite-frr`) fits better: each tenant owns its own isolated RIB and FIB, so no policy rule can send one tenant's traffic through another's table.
<!-- /only -->

PBR earns its place when packets arrive on the *same* interface and share the *same* routing table, but must still split on something a FIB can't match. Two examples:

- Steering real-time voice or video over User Datagram Protocol (UDP) onto a low-jitter circuit, while bulk Transmission Control Protocol (TCP) transfers stay on the cheaper default uplink.
- Sending specific source subnets through an inline security appliance.

<details class="deeper"><summary>Going deeper: PBR on other platforms, and the options FRR doesn't use here</summary>

Every vendor uses the same match-then-set model, with different parts and different fallbacks:

- **Cisco's Internetwork Operating System (IOS)** attaches a route map to the ingress interface (`ip policy route-map`). These are the Cisco counterparts of this lab's `pbrd` maps:
  - `set ip next-hop` overrides the route table, like Task 1.
  - `set ip default next-hop` does the opposite: it's used only when the route table has *no* explicit route for the destination, which turns a policy into a per-source default route.
  - `set ip next-hop verify-availability` makes the router check that the next hop is reachable before policy routing to it, using the Cisco Discovery Protocol (CDP) or tracked objects (Cisco command reference).
  - Packets the router sends itself need a separate `ip local policy route-map`.
- **Juniper Junos** calls it filter-based forwarding: a firewall filter on the ingress interface sends matching packets to a separate routing instance, which holds the alternative default route. That's close to what Linux does with an extra table.
- **Nokia SR Linux** uses a `policy-forwarding` policy of `type pbr-policy` on the ingress subinterface.
- **FRR** can also point a rule at several next hops: `set nexthop-group NAME` installs a group, and the kernel then spreads matching flows across them as Equal-Cost Multi-Path (ECMP) routing would.

How a platform implements PBR, how many policy entries it holds, and whether PBR costs forwarding speed at all depend on the platform model and its software version: check the vendor's scale figures for that model. This lab measured no forwarding speed.

</details>

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `Installed: yes / no` (`show pbr map`) | Whether `pbrd` has programmed the rule into the kernel (flips to `no` if the next hop is unreachable) |
| `Tableid: 10000` (`show pbr map`) | Linux kernel routing table created for this PBR next hop |
| `iif eth2 lookup main` (`ip rule`) | Kernel policy rule from `set vrf unchanged` sending matching packets to normal routing |
| `iif eth2 lookup 10000` (`ip rule`) | Kernel policy rule diverting matching packets to the PBR next-hop table |
| `show pbr interface` | Lists which `pbr-policy` is bound to each ingress interface |

## Part 1 — Routing on the source

### The idea

A router normally asks one question of every packet: where is it going? The destination address
picks the route, and the route picks the next hop. Who sent the packet doesn't matter.

Sometimes it should. Customer B pays for ISP B, but its packets look exactly like customer A's
from the destination's point of view: both are going to `192.168.2.10`. **PBR** lets a router choose the next hop from something else: the source address, the protocol,
the port. It's like a post room that sends letters from the legal department by courier, whatever
the address on the envelope.

```mermaid
flowchart TD
  P["packet arrives on eth2"] --> M{"matches a PBR rule?"}
  M -->|"yes"| N["use the rule's next hop"]
  M -->|"no"| R["normal routing: look up the destination"]
```

### How it works

On FRR, a **pbr-map** is an ordered list of rules (sequence numbers, lowest first). Each rule has
`match` lines (source prefix, destination prefix, protocol) and one action (`set nexthop`). The map
is attached to the interface packets **arrive** on, so it only touches traffic coming in there.

Underneath, FRR's `pbrd` daemon writes Linux **policy rules** (`ip rule`): "packets from
`192.168.3.0/24` arriving on eth2: look in table 10000", and puts a default route through the
chosen next hop in that table. Packets that match no rule fall through to the main route table.

**Predict:** before you change anything, which ISP does `h3`'s traffic leave through, and which
does the reply come back through?

```bash on:h3
traceroute -I -n -q1 -w1 192.168.2.10
```

The **Traceroute h3 → h2 (ICMP)** test in **Tests** runs the same traceroute, with the
Internet Control Message Protocol (ICMP) echo probes that `-I` asks for. Use it again after each
task.

### What happened

Hop 2 is `10.0.1.1`: ISP A. Hop 3 is `10.0.4.1`, `r4`'s address towards ISP B, because `r4` sends
everything for customer B back through `r3`. The path is asymmetric: out through one ISP, back
through the other. That's the bill customer B is complaining about, and the kind of path a stateful
firewall at either ISP would break.

```show
title: Before PBR - out by ISP A, back by ISP B
text: r1's main table sends everything for 192.168.2.0/24 via 10.0.1.1 (ISP A); r4 sends customer B's replies via r3 (ISP B).
simulate:
  - caption: h3's packet arrives on r1's eth2. With no policy, r1 looks up destination 192.168.2.10 in the main table and it egresses eth3 toward r2.
    send: [{path: [h3, r1, r2, r4, h2], label: "src 192.168.3.10", color: "#e8590c"}]
  - caption: r4's route for 192.168.3.0/24 points at r3, so the reply returns through ISP B. The path is asymmetric.
    send: [{path: [h2, r4, r3, r1, h3], label: "dst 192.168.3.10", color: "#c2255c"}]
```

**Task 1.** On `r1`, send everything that arrives from customer B through ISP B:

```on:r1
configure terminal
pbr-map customer-b seq 10
 match src-ip 192.168.3.0/24
 set nexthop 10.0.2.1
exit
interface eth2
 pbr-policy customer-b
exit
end
show pbr map customer-b
show pbr interface
```

```vendors
ios-xe:
  cmd: |
    route-map customer-b permit 10
     match ip address CUSTOMER-B
     set ip next-hop 10.0.2.1
    interface GigabitEthernet0/0/2
     ip policy route-map customer-b
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/pbr/policy-based-routing-configuration-guide/policy-based-routing.html
```

```bash on:h3
traceroute -I -n -q1 -w1 192.168.2.10
```

### What happened

`show pbr map` says `Installed: yes … Tableid: 10000` and `show pbr interface` lists
`eth2 … with pbr-policy customer-b`. If you ran the `show` commands in the same paste as the
configuration, `show pbr map` may still say `valid: no` and `Installed: no Reason: Invalid NH`.
`pbrd` hadn't yet heard back that `10.0.2.1` is reachable; run it again a second later.

Hop 2 of `h3`'s traceroute is now `10.0.2.1`: ISP B, in both
directions. `h1`'s traffic hasn't changed: it arrives on eth1, which has no policy.

```show
title: The policy decides before the route table
text: After Task 1. pbr-map customer-b is attached to eth2.
tables:
  "r1: ip rule":
    columns: [pref, rule, table]
    rows: [["pbrd rule", "from 192.168.3.0/24 iif eth2", "10000 (default via 10.0.2.1)"], ["32766 (last)", from all, main]]
simulate:
  - caption: h3's packet arrives on eth2 and matches source 192.168.3.0/24. Linux looks in table 10000, whose default route egresses eth4 toward r3 (ISP B).
    send: [{path: [h3, r1, r3, r4, h2], label: "src 192.168.3.10", color: "#c2255c", pdu: {proto: IPv4 + ICMP Echo, Source IP: "192.168.3.10", Destination IP: "192.168.2.10", Ingress: eth2, Rule: "customer-b seq 10"}, tag: [Source IP, Rule]}]
  - caption: h1's packet arrives on eth1, which has no policy. It falls through to the main table and still egresses toward ISP A.
    send: [{path: [h1, r1, r2, r4, h2], label: "src 192.168.1.10", color: "#e8590c"}]
```

```quiz
question: "Why does Task 1's policy leave h1's traffic alone?"
choices:
  - text: "A pbr-map acts only on packets arriving on the interface it's attached to, and it's attached to eth2, customer B's port"
    correct: true
    why: "h1's packets arrive on eth1 and go straight to the main table."
  - text: "Because h1's destination is different"
    why: "Both go to 192.168.2.10; the ingress interface and source make the difference."
  - text: "Because PBR only matches ICMP"
    why: "The rule matches the source prefix, whatever the protocol."
```

```quiz
question: "On Linux, how does pbrd make the policy take effect?"
choices:
  - text: "It adds an ip rule that sends matching packets to table 10000, which holds a default route via the chosen next hop"
    correct: true
    why: "Packets that match no rule fall through to the main table as usual."
  - text: "It edits the main route table's entry for 192.168.2.0/24"
    why: "The main table is untouched; that's why show ip route still says ISP A."
  - text: "It rewrites the packets' destination address to 10.0.2.1"
    why: "PBR picks a next hop; it never changes the packet's addresses."
```

## Part 2 — Why PBR is hard to troubleshoot

### The idea

You've just made the route table lie. Ask `r1` how it reaches the server:

```on:r1
show ip route 192.168.2.0/24
```

```sh on:r1
ip rule
ip route show table 10000
```

`show ip route` still says `via 10.0.1.1, eth3`: ISP A. That's true for every packet except the
ones your policy catches. The real answer is spread over three places: the policy, the interface
it's attached to, and the Linux rule and table behind it. An engineer who only reads the route
table, or a monitoring tool that only collects it, will get the path wrong. The **r1: the
policies** and **r1: the Linux rules behind them** tests in **Tests** show the policy side at any
time.

### A policy catches too much

**Predict:** customer B wants to reach customer A, `192.168.1.10`, one hop away on the same router.
Which way will the packets go?

```bash on:h3
traceroute -I -n -q1 -w1 192.168.1.10
```

Or run **Traceroute h3 → h1 (ICMP)** from **Tests**.

### What happened

Four hops instead of two: `192.168.3.1` (`r1`), `10.0.2.1` (ISP B), then back to `r1` and on to
`h1`. The policy matches on the source alone, so it also caught traffic for the building's own
network and sent it out to ISP B and back. This is a **trombone** (or hairpin): the path goes out and comes back
like the slide of the instrument. It costs ISP B bandwidth, adds delay, and stops working the
moment the ISP B link fails.

<!-- only: srl -->
Step through the trombone, and what Task 2 changes:

```show
title: Out to ISP B and back
text: h3's packets to h1 match the policy, go to r3, and come straight back to r1.
simulate:
  - caption: "Before Task 2: h3, 192.168.3.10, sends to h1, 192.168.1.10. It arrives on r1's eth2, where policy customer-b matches on the source alone, so r1 sends it to ISP B, r3, even though h1 is right next door."
    send:
      - path: [h3, r1, r3]
        label: "h3 → h1 (trombone)"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.3.10, Destination IP: 192.168.1.10, Policy: "customer-b → r3"}
        tag: [Policy]
  - caption: "r3 routes 192.168.1.0/24 back to r1, which delivers it to h1 out of eth1. Out and back like a trombone slide: two extra hops, and it breaks if the ISP B link fails."
    send:
      - {path: [r3, r1, h1], label: "back to r1", color: "#e8590c"}
  - caption: "After Task 2, a rule ahead of the policy exempts 192.168.1.0/24, so r1 uses its main table and delivers h3's packet straight to h1."
    send:
      - path: [h3, r1, h1]
        label: "h3 → h1 (after Task 2)"
        color: "#2b8a3e"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.3.10, Destination IP: 192.168.1.10, Policy: "exempt: main table"}
        new: [Policy]
        tag: [Policy]
```

<!-- /only -->
A PBR rule doesn't know about the route table, so it doesn't know `192.168.1.0/24` is right next
door. You have to tell it.
<!-- only: frr -->

```show
title: Out to ISP B and back
text: h3's packets to h1 match the policy, go to r3, and come straight back to r1.
simulate:
  - caption: h3's packet for 192.168.1.10 arrives on r1's eth2. pbr-map customer-b matches on source 192.168.3.0/24 alone, so it egresses eth4 toward ISP B. r3 routes it straight back to r1, which delivers it to h1. Four hops instead of two.
    send: [{path: [h3, r1, r3, r1, h1], label: "h3 → h1 (trombone)", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: "192.168.3.10", Destination IP: "192.168.1.10", Matched: "seq 10 (source only)"}, tag: [Source IP, Matched]}]
  - caption: After Task 2, seq 5 matches destination 192.168.1.0/24 first and hands the packet to the normal route table, which knows h1's network is connected on eth1. Two hops.
    send: [{path: [h3, r1, h1], label: "h3 → h1 (after Task 2)", color: "#2b8a3e", pdu: {proto: ICMP Echo Request, Source IP: "192.168.3.10", Destination IP: "192.168.1.10", Matched: "seq 5 (destination)"}, new: [Matched], tag: [Destination IP, Matched]}]
```
<!-- /only -->

**Task 2.** Add a rule **before** the existing one that sends traffic for customer A's network to
normal routing. `set vrf unchanged` means "look in the route table this interface normally uses":

```on:r1
configure terminal
pbr-map customer-b seq 5
 match dst-ip 192.168.1.0/24
 set vrf unchanged
exit
end
show pbr map customer-b
```

```bash on:h3
traceroute -I -n -q1 -w1 192.168.1.10
traceroute -I -n -q1 -w1 192.168.2.10
```

### What happened

`h3` reaches `h1` in two hops, and still reaches the server through ISP B (hop 2 `10.0.2.1`). In
`ip rule` on `r1`, a new rule `from all to 192.168.1.0/24 iif eth2 lookup main` sits above the
customer B rule, with the lower number. Rules are checked in order and the first match wins, so
order is part of the policy, as it is in an access list.

In a real network you'd exempt every internal prefix this way (or a summary of them), and review
the list whenever a network is added.

```show
title: The exemption rule comes first
text: Task 2 adds seq 5 to customer-b.
tables:
  "r1: pbr-map customer-b":
    columns: [seq, match, action]
    rows: [["10", "src 192.168.3.0/24", "nexthop 10.0.2.1"]]
simulate:
  - caption: Before Task 2, h3's packet for h1 matches seq 10 on its source alone and egresses toward ISP B, then comes straight back. Four hops instead of two.
    send: [{path: [h3, r1, r3, r1, h1], label: "dst 192.168.1.10", color: "#c92a2a"}]
  - caption: seq 5 matches destination 192.168.1.0/24 and says set vrf unchanged, so the main table decides. Rules are checked lowest first; this one wins.
    tables: {"r1: pbr-map customer-b": {set: [["5", "dst 192.168.1.0/24", "main table"]]}}
    send: [{path: [h3, r1, h1], label: "dst 192.168.1.10", color: "#2b8a3e"}]
  - caption: Traffic for the server doesn't match seq 5, so it still reaches seq 10 and goes out ISP B.
    send: [{path: [h3, r1, r3, r4, h2], label: "dst 192.168.2.10", color: "#c2255c"}]
```

<!-- only: srl -->
```show
title: The rules in the kernel, lowest number first
text: Step through r1's ip rule list after Task 1 and after Task 2. FRR's pbrd writes each pbr-map sequence as a kernel rule.
simplifies: "The rules' proto zebra tag is left out, and table 10000's route is shown without its nhid and metric."
scene:
  type: table
  from: "routing-pbr Tasks 1 and 2, ip rule and ip route on r1 (FRR 10.4), traceroute on h3"
tables:
  "r1: ip rule list":
    columns: [rule, matches, then look in]
    rows:
      - ["0", from all, local]
      - ["309", "from 192.168.3.0/24, in eth2", table 10000]
      - ["32766", from all, main]
      - ["32767", from all, default]
  "r1: table 10000":
    columns: [destination, via]
    rows: [[default, "10.0.2.1 dev eth4 (ISP B)"]]
simulate:
  - caption: "After Task 1, seq 10 is rule 309. h3's packet for h1 matches on its source alone, so table 10000 sends it to ISP B. h3's traceroute: 192.168.3.1, 10.0.2.1, 192.168.3.1, then h1. Four hops for a server next door."
    mark: {"r1: ip rule list": {"309": bad}, "r1: table 10000": {default: bad}}
  - caption: "Task 2 adds seq 5, which pbrd installs as rule 304: to 192.168.1.0/24, look in main. 304 is checked before 309."
    tables: {"r1: ip rule list": {set: [["304", "to 192.168.1.0/24, in eth2", main]]}}
    mark: {"r1: ip rule list": {"304": info}}
  - caption: "Now h3's packet for h1 matches 304 first, and the main table sends it straight out. Traceroute: 192.168.3.1, then h1. Two hops."
    mark: {"r1: ip rule list": {"304": ok, "309": muted}, "r1: table 10000": {default: muted}}
  - caption: "h3's packets for h2 don't match 304, so 309 still sends them to ISP B: 192.168.3.1, 10.0.2.1, 10.0.4.1, then h2."
    mark: {"r1: ip rule list": {"304": muted, "309": ok}, "r1: table 10000": {default: ok}}
```

<!-- /only -->
### When the next hop dies

**Predict:** you pull the cable between `r1` and ISP B. Does customer B fall back to ISP A?

<!-- only: srl -->
```console
labctl link routing-pbr r3:e1-1 down
```
<!-- /only -->
<!-- only: frr -->
```console
labctl link routing-pbr-frr r3:eth1 down
```
<!-- /only -->

```bash on:h3
traceroute -I -n -q1 -w1 -m4 192.168.2.10
```

```on:r1
show pbr map customer-b
```

<!-- only: srl -->
```console
labctl link routing-pbr r3:e1-1 up
```
<!-- /only -->
<!-- only: frr -->
```console
labctl link routing-pbr-frr r3:eth1 up
```
<!-- /only -->

Half of it does. `show pbr map` now says `Installed: no` for the next hop. `pbrd` tracks it and
empties table 10000 when it's unreachable, so the packets fall through to the main table and
leave through ISP A (hop 2 `10.0.1.1`). But the replies still come back through ISP B, which can't reach
`r1` any more, so the traceroute dies at hop 3. The policy failed over; the address plan didn't.

```show
title: The policy fails over; the return path doesn't
text: The r1–r3 cable is pulled while customer B's policy is in place.
tables:
  "r1: show pbr map customer-b":
    columns: [seq, next hop, Installed]
    rows: [["10", "10.0.2.1", "yes"]]
simulate:
  - caption: pbrd sees 10.0.2.1 is unreachable and empties table 10000. h3's packets fall through to the main table and egress toward ISP A.
    links: {r1:eth4: down}
    tables: {"r1: show pbr map customer-b": {set: [["10", "10.0.2.1", "no"]]}}
    send: [{path: [h3, r1, r2, r4, h2], label: "src 192.168.3.10", color: "#e8590c"}]
  - caption: r4 still routes 192.168.3.0/24 via ISP B, which can't reach r1 any more. The replies die there.
    send: [{path: [h2, r4, r3], label: "dst 192.168.3.10", color: "#c92a2a", drop: "r3: link to r1 down"}]
```

```quiz
question: "h3's traceroute to h1 went out to ISP B and back. Why?"
choices:
  - text: "The rule matched on source alone, so it caught customer B's traffic for the building's own network too"
    correct: true
    why: "PBR doesn't consult the route table. Local prefixes must be exempted with an earlier rule."
  - text: "Because r1 has no route to 192.168.1.0/24"
    why: "It's directly connected; the policy simply bypassed the route table."
  - text: "Because ISP B is closer"
    why: "h1 is one hop from r1. The trombone came from the policy."
```

```quiz
question: "show ip route 192.168.2.0/24 on r1 says via 10.0.1.1 (ISP A). Is that where customer B's traffic goes?"
choices:
  - text: "No: the policy sends customer B's traffic to ISP B, and the route table doesn't show it"
    correct: true
    why: "With PBR you have to check the policy, the interface it's on and the ip rule table as well."
  - text: "Yes: the route table always shows the real path"
    why: "Not under PBR; policy rules are checked before the main table."
  - text: "Yes, because seq 5 sends everything to the main table"
    why: "seq 5 only matches destination 192.168.1.0/24."
```

```quiz
question: "When the r1–r3 link fails, pbrd falls back to ISP A. Why does customer B still lose connectivity?"
choices:
  - text: "The replies still come back through ISP B, which can no longer reach r1"
    correct: true
    why: "A policy controls only the outbound direction on one router. The address plan decides the return path."
  - text: "Because PBR never falls back"
    why: "It did: Installed went to no and packets used the main table."
  - text: "Because ISP A drops customer B's packets"
    why: "The outbound packets reach h2 fine; the replies are lost."
```

<details class="deeper"><summary>Going deeper: making failover work in both directions</summary>

The outbound half failed over cleanly. Three things decide whether the whole conversation survives:

1. **Where the replies go.** The internet sends replies for `192.168.3.0/24` to whoever announces it. If only ISP B announces customer B's addresses, ISP B is the only way back in. Two real fixes:
   - Announce the prefix through both ISPs with Border Gateway Protocol (BGP). That needs provider-independent addresses or the ISPs' agreement.
   - On failover, translate customer B's traffic to an ISP A address with Network Address Translation (NAT), so the replies come back through ISP A.
2. **Whether ISP A accepts the packets at all.** An ISP that applies the ingress filtering in Best Current Practice (BCP) 38, Request for Comments (RFC) 2827, or a strict unicast Reverse Path Forwarding (uRPF) check (RFC 3704) drops packets whose source address it didn't assign. Customer B's addresses belong to ISP B, so such an ISP A would discard customer B's failed-over packets at its edge. In this lab `r2` doesn't filter, which is why the outbound half got through.
3. **State along the path.** A stateful firewall or NAT device keeps per-connection state on one path. Moving a connection to the other path mid-flow breaks it even when routing is symmetric again; only new connections recover.

So a PBR failover that only changes the next hop is rarely enough for internet traffic. It works best inside one organization, where both paths lead to networks that route each other's addresses.

</details>

## Part 3 — Routing on the protocol

### The idea

A policy can match what's inside the packet, too: the protocol, and on some routers the port. One
use is to send real-time traffic, such as voice calls, which run over UDP, through the better link, and leave bulk traffic on the cheap one.

Customer A has signed up for that: its UDP traffic goes through ISP B, everything else through
ISP A.

```mermaid
flowchart TD
  A["packet from 192.168.1.0/24 on eth1"] --> U{"UDP?"}
  U -->|"yes"| B["next hop 10.0.2.1 (ISP B)"]
  U -->|"no: TCP, ICMP"| C["route table: 10.0.1.1 (ISP A)"]
```

**Predict:** once that's set up, will `traceroute` and `ping` from `h1` show the same path?

**Task 3.** Send customer A's UDP traffic through ISP B:

```on:r1
configure terminal
pbr-map customer-a seq 10
 match src-ip 192.168.1.0/24
 match ip-protocol udp
 set nexthop 10.0.2.1
exit
interface eth1
 pbr-policy customer-a
exit
end
```

```bash on:h1
ping -c2 -W1 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
traceroute -I -n -q1 -w1 192.168.2.10
```

The **Traceroute h1 → h2 (UDP, the default)** and **Traceroute h1 → h2 (ICMP)** tests in
**Tests** run the two traceroutes side by side.

### What happened

Plain `traceroute` shows hop 2 `10.0.2.1` (ISP B); `traceroute -I` shows `10.0.1.1` (ISP A). Both
are right. Linux `traceroute` sends UDP probes by default, so it follows the UDP policy; `-I`
sends ICMP echo requests, like `ping`, which the policy doesn't
match.

The two probes differ in a single byte of the IPv4 header. The normal route lookup reads only the
32-bit Destination Address, which is the same for both. Task 3's rule reads two other fields: the
Source Address, for `match src-ip 192.168.1.0/24`, and the 8-bit **Protocol** field, 10th byte of the header, for
`match ip-protocol udp`. Protocol says what the payload is: `17` for UDP, `1` for ICMP, `6` for
TCP. This is the first UDP probe from `h1`, as `r1` receives it on eth1:

```figure
type: header
title: IPv4 header of a traceroute UDP probe from h1, the fields the policy reads
note: "Layout from RFC 791 §3.1; protocol numbers from the IANA Protocol Numbers registry."
fields:
  - {name: Version, short: Ver, bits: 4, value: 4}
  - {name: Internet Header Length, short: IHL, bits: 4, value: 5, about: "header length in 32-bit words: 20 bytes, no options"}
  - {name: Type of Service, short: ToS, bits: 8, about: "now the DS field: match dscp would read it"}
  - {name: Total Length, bits: 16}
  - {name: Identification, bits: 16}
  - {name: Flags, bits: 3}
  - {name: Fragment Offset, bits: 13}
  - {name: Time to Live, short: TTL, bits: 8, value: 1, about: "traceroute's first probe; the next probes count up"}
  - {name: Protocol, short: Proto, bits: 8, value: 17, highlight: true, about: "UDP; an ICMP echo carries 1 and misses the rule"}
  - {name: Header Checksum, bits: 16}
  - {name: Source Address, bits: 32, value: 192.168.1.10, highlight: true, about: "matched by src-ip 192.168.1.0/24"}
  - {name: Destination Address, bits: 32, value: 192.168.2.10, about: "the only field the normal route lookup reads"}
```

A port match would have to read past this header into the UDP or TCP header that follows it. The
router finds where that starts from the Internet Header Length (IHL), counted in 4-byte words, so
`5` means the ports start at byte 20. Linux policy rules gained port selectors only in kernel 4.17
(the routing policy fold above), and this FRR build doesn't install them (the fold below).

```show
title: Same source, two protocols, two paths
text: After Task 3. pbr-map customer-a on eth1 matches source 192.168.1.0/24 and UDP.
simulate:
  - caption: Plain traceroute sends UDP probes. They match the rule and egress eth4 toward ISP B; hop 2 is 10.0.2.1.
    send: [{path: [h1, r1, r3, r4, h2], label: "UDP probe", color: "#c2255c", pdu: {proto: IPv4 + UDP, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", IP protocol: 17 (UDP), Dst port: "33434+"}, tag: [IP protocol]}]
  - caption: traceroute -I and ping send ICMP echo requests. The rule doesn't match them, so they use the main table toward ISP A; hop 2 is 10.0.1.1.
    send: [{path: [h1, r1, r2, r4, h2], label: "ICMP echo", color: "#e8590c", pdu: {proto: IPv4 + ICMP Echo, Source IP: "192.168.1.10", Destination IP: "192.168.2.10", IP protocol: 1 (ICMP)}, tag: [IP protocol]}]
```

This is the troubleshooting trap in its purest form: your test tool is part of the traffic, and
under PBR, different traffic takes different paths. When someone says "I traced it and the path is
fine", ask which protocol they traced with, and from which source.

<details class="deeper"><summary>Going deeper: matching on ports (and what this FRR does with them)</summary>

FRR also accepts `match dst-port 80` and `match dscp ef` (a Differentiated Services Code Point (DSCP) value, the priority mark in the IP header) in a pbr-map, and Cisco and Juniper can match
on ports. Try it here and `show pbr map` will list `DST Port Match: 80`, but `ip rule`
shows only `ipproto tcp`, with no port. This FRR build installs the protocol but not the port into
Linux, so the rule catches all of the customer's TCP traffic. With DSCP alone, the rule isn't installed at
all.

It's a good reminder of Part 2: what the router's own command line says it will do and what the forwarding
plane actually does can differ, and with PBR you have to check both.

</details>

```quiz
question: "After Task 3, plain traceroute shows ISP B but traceroute -I shows ISP A. Which is right?"
choices:
  - text: "Both: Linux traceroute sends UDP by default, which the policy steers, while -I sends ICMP, which it doesn't"
    correct: true
    why: "Under PBR, the test tool is part of the traffic. Always ask which protocol was traced."
  - text: "Only -I, because ICMP shows the real path"
    why: "ICMP shows ICMP's path. UDP traffic really does go through ISP B."
  - text: "Neither; traceroute can't see PBR"
    why: "Each probe is forwarded like any packet of its protocol, so each shows its own path."
```

```quiz
question: "You add match dst-port 80 to a rule. show pbr map shows the port, but ip rule shows only ipproto tcp. What happens?"
choices:
  - text: "The rule catches all of the customer's TCP traffic, because this FRR build doesn't install the port into Linux"
    correct: true
    why: "What the control plane says and what the forwarding plane does can differ; with PBR, check both."
  - text: "Only port 80 traffic is steered, as configured"
    why: "The kernel rule has no port, so it can't filter on one."
  - text: "No traffic is steered"
    why: "That happens with DSCP alone; with a port the protocol part is still installed."
```

## Security lens

- **The source address is now a key.** Anyone in customer A's network who sends packets with a
  `192.168.3.x` source gets customer B's premium exit (and customer B's reputation). PBR trusts a
  field the sender writes.
- **How you'd notice:** traffic leaving through ISP B that no policy should have sent there. On
  `r1`, `tcpdump -ni eth4 'src net 192.168.1.0/24 and not udp'` should show nothing: customer A
  only has its UDP on that link.
- **How you'd stop it:** filter each customer interface so only that customer's prefix can enter
<!-- only: srl -->
  (source address validation, `inet-anti-spoofing`), and keep the PBR policy attached only to
<!-- /only -->
<!-- only: frr -->
  (source address validation, `inet-anti-spoofing-frr`), and keep the PBR policy attached only to
<!-- /only -->
  customer interfaces, never to the uplinks.

## Implementation notes

- **FRR's `pbrd`** turns each pbr-map rule into a Linux `ip rule` plus a routing table numbered
  from 10000. `ip rule` and `ip route show table N` show what really happens; `show pbr map` shows
  what FRR intended.
- **No counters.** FRR shows whether a rule is installed, not how many packets matched it. Where a
  platform counts matches per rule, the counter is the first thing to check. On Cisco, `show route-map` displays the configured route maps.
<!-- only: srl -->
- **SR Linux** models the same idea as `network-instance default policy-forwarding` with
  `type pbr-policy`, applied to a subinterface. In this course's container image, a committed
  policy dropped every matching packet, so PBR runs on FRR here and `r3` is SR Linux only as an
  ISP router.
- **Where the policy sits.** Both FRR and SR Linux apply PBR to traffic **arriving** on an
<!-- /only -->
<!-- only: frr -->
- **Other vendors** build the same thing from their own parts. Cisco attaches a route map
  with `set ip next-hop` to an interface (`ip policy route-map`). Nokia SR Linux uses a
  `policy-forwarding` policy of `type pbr-policy` on a subinterface. The match-then-set model is
  the same everywhere.
- **What `pbrd` can't install.** FRR 10.4 has three gaps here:
  - It drops Layer 4 ports from the kernel rule: `match dst-port 80` becomes "any TCP" in `ip rule`.
  - It doesn't install a rule that matches only a Differentiated Services Code Point (DSCP) value.
  - It needs a `src-ip` before it installs a protocol-only rule.

  That's why Task 3 matches customer A's source *and* the protocol.
- **Where the policy sits.** FRR, like Cisco and SR Linux, applies PBR to traffic **arriving** on an
<!-- /only -->
  interface. Traffic the router sends itself (its own pings, routing protocols) isn't policy-routed.

## Summary

- Normal forwarding looks only at the destination address. Policy-based routing checks an ordered list of rules on arriving packets first, and the first match wins.
- FRR turns each rule into a Linux policy rule, plus a separate routing table that holds a default route through the chosen next hop.
- The main route table never shows a policy override. The real answer needs the policy, the interface it is attached to, and the kernel rule and table behind it.
- You sent customer B through its own ISP, and saw that a rule matching on source alone also sent building-internal traffic out and back. An earlier rule that exempts local destinations fixed it.
- When the policy's next hop fails, FRR empties the policy table and packets fall back to the main table. The policy controls only the outbound direction, so the replies can still be lost.
- You routed customer A's UDP traffic differently and saw two traceroutes disagree. A test tool's packets are matched by the policy like any others.
- Policy-based routing fits targeted exceptions. Separate routing tables per tenant fit full separation better.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Destination-based forwarding | choosing the next hop from the destination address alone | Routing on more than the destination |
| Policy-Based Routing (PBR) | choosing the next hop from other fields, such as the source or protocol, before the normal lookup | Routing on more than the destination |
| Routing Policy Database (RPDB) | the ordered list of Linux rules that decides which routing table a packet consults | Part 1 — Routing on the source |
| Policy map | FRR's ordered list of match and action rules, attached to the interface packets arrive on | Part 1 — Routing on the source |
| Bypass rule | an earlier rule that sends local destinations to normal routing | Part 2 — Why PBR is hard to troubleshoot |
| Trombone | a path that goes out to another network and comes straight back | Part 2 — Why PBR is hard to troubleshoot |
| Asymmetric path | a conversation that goes out one way and comes back another | Part 1 — Routing on the source |
| VRF-lite | a separate routing table for each tenant, instead of exceptions to one shared table | PBR or VRF-lite? |

## Verify

<!-- only: srl -->
```console
labctl check routing-pbr
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check routing-pbr-frr
```
<!-- /only -->

## Further consideration

1. Customer B's failover in Part 2 broke because its replies come back through ISP B. What would
   have to change, at `r1` or at the ISPs, for customer B to survive an ISP B outage?
2. PBR could be replaced here by two VRF instances, one per
<!-- only: srl -->
   customer, each with its own default route (`routing-vrf-lite`). Which design is easier to
<!-- /only -->
<!-- only: frr -->
   customer, each with its own default route (`routing-vrf-lite-frr`). Which design is easier to
<!-- /only -->
   troubleshoot, and which scales to fifty customers?
3. Your monitoring collects route tables from every router. How would you make it aware of PBR, or
   would you rather avoid PBR so the route table stays the truth?

## Reference

- [FRR: PBR](https://docs.frrouting.org/en/latest/pbr.html): `pbr-map`, `match src-ip`, `match dst-ip`, `match ip-protocol`, `set nexthop`, `set vrf unchanged`, `show pbr` (Tasks 1–3)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): Linux policy rules, rule priority and lookup tables (Parts 1–2)
- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): IPv4 header layout, the Protocol field and IHL in 32-bit words (Part 3)
- [RFC 2474 §3](https://www.rfc-editor.org/rfc/rfc2474.html#section-3): the DS field replaces the IPv4 Type of Service octet (Part 3)
- [IANA Protocol Numbers](https://www.iana.org/assignments/protocol-numbers/protocol-numbers.xhtml): ICMP 1, TCP 6, UDP 17 (Part 3)
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html): UDP probes by default, `-I` for ICMP echo, first TTL 1 (Part 3)
- [Cisco IOS XE 17: policy-based routing](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/pbr/policy-based-routing-configuration-guide/policy-based-routing.html): `ip policy route-map`, `set ip next-hop` (Task 1)
- [SR Linux 24.10: ACL and policy-based routing guide](https://documentation.nokia.com/srlinux/24-10/books/pdf/ACL_and_Policy-based_Routing_Guide_24.10.pdf): `policy-forwarding`, `pbr-policy` and `apply-forwarding-policy` (Implementation notes)
- [RFC 2827](https://www.rfc-editor.org/rfc/rfc2827.html) (BCP 38): network ingress filtering of spoofed source addresses (failover fold)
- [RFC 3704](https://www.rfc-editor.org/rfc/rfc3704.html): ingress filtering for multihomed networks, strict and loose uRPF (failover fold)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): default rules 0/32766/32767, selectors and actions; [Linux commit bfff4862653b](https://github.com/torvalds/linux/commit/bfff4862653bb96001ab57c1edd6d03f48e5f035): `ipproto`, `sport`, `dport` matches (v4.17) (RPDB fold)
- [FRR: PBR](https://docs.frrouting.org/en/latest/pbr.html): PBR maps translated into `ip rule` entries and per-nexthop tables, `pbr table range` starting at 10000, `set nexthop-group` (RPDB and other-platforms folds)
- [Cisco: PBR commands and configuration example](https://www.cisco.com/c/en/us/support/docs/ip/ip-routed-protocols/47121-pbr-cmds-ce.html): `set ip next-hop` versus `set ip default next-hop` (other-platforms fold)
- [Juniper: Filter-Based Forwarding Overview](https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/firewall-filter-option-filter-based-forwarding-overview.html): firewall filters that send packets to a forwarding routing instance (other-platforms fold)
- [Cisco IOS IP Routing: Protocol-Independent Command Reference, S through T](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html): the verify-availability option of set ip next-hop checks the next hop with CDP or object tracking; show route-map displays the configured route maps (other-platforms fold)
- [Cisco IOS XE: Policy-Based Routing](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/configuration/xe-16/iri-xe-16-book/iri-pbr.html): `ip policy route-map` on the ingress interface and `ip local policy route-map` for router-generated packets (other-platforms fold)
- H-W. Braun, [RFC 1104](https://www.rfc-editor.org/rfc/rfc1104.html), "Models of Policy Based Routing", June 1989, §5: goals and concerns of policy-based packet filtering and forwarding (Introduction: an old idea)
