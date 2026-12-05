# Policy-based routing

## Before you start

- `routing-static-frr`: route tables, longest match and next hops.
- `routing-route-selection-frr`: how a router picks one route for a destination. This lab steps
  around that choice.

## Scenario

You run the edge router `r1` for a shared office building. Two customers rent space: customer A
(`h1`, `192.168.1.0/24`) and customer B (`h3`, `192.168.3.0/24`). The building has two exits to
the internet: Internet Service Provider (ISP) A through `r2`, cheap and the default, and ISP B
through `r3`, which customer B pays for. The server `h2` stands in for the internet.

Today `r1` sends everything to ISP A, because routing only looks at where a packet is going. Your
job: send customer B out through ISP B, keep traffic between the two customers inside the
building, and send one kind of customer A's traffic through ISP B too. Along the way you'll see
why every network engineer sighs when they hear "it's policy-routed".

| Node | Role | Addresses |
|---|---|---|
| `h1` | customer A | eth1 `192.168.1.10/24`, gateway `.1` |
| `h3` | customer B | eth1 `192.168.3.10/24`, gateway `.1` |
| `r1` | building edge, FRRouting (FRR) | eth1 `192.168.1.1/24`, eth2 `192.168.3.1/24`, eth3 `10.0.1.0/31` → r2, eth4 `10.0.2.0/31` → r3, lo `10.255.0.1/32` |
| `r2` | ISP A, FRR | eth1 `10.0.1.1/31`, eth2 `10.0.3.0/31` → r4, lo `10.255.0.2/32` |
| `r3` | ISP B, FRR | eth1 `10.0.2.1/31`, eth2 `10.0.4.0/31` → r4, lo `10.255.0.3/32` |
| `r4` | the internet, FRR | eth1 `10.0.3.1/31`, eth2 `10.0.4.1/31`, eth3 `192.168.2.1/24`, lo `10.255.0.4/32` |
| `h2` | server | eth1 `192.168.2.10/24`, gateway `.1` |

Customer B's addresses are announced to the internet by ISP B, so replies to `h3` always come back
through `r3`. Customer A's come back through `r2`.

## Concepts for this lab

If you want the full background on Virtual Routing and Forwarding (VRF), tunnels, and Policy-Based Routing (PBR), read `routing-reading-isolation-tunnels-and-policy`. Everything you need for this lab is taught here.

### Overriding destination-based forwarding with PBR

Standard Internet Protocol (IP) forwarding is strictly **destination-based**: every router looks up only the destination IP in its Forwarding Information Base (FIB), ignoring who sent the packet, which interface it arrived on, or which transport protocol it carries. When two tenants share one router and send packets to the same server (`192.168.2.10`), normal routing sends both out the same exit.

**Policy-Based Routing (PBR)** intercepts packets arriving on an **ingress interface** before the normal FIB lookup runs. It evaluates an ordered list of match rules (source prefix, destination prefix, IP protocol, or Layer 4 port) from lowest sequence number to highest—**first match wins**, just like an Access Control List (ACL)—and redirects matching packets to an alternate next hop or routing table.

### How FRR `pbrd` and the Linux RPDB execute PBR

On FRRouting (FRR), the `pbrd` daemon translates each `pbr-map` sequence into two Linux kernel objects:

1. A **Routing Policy Database (RPDB)** rule (`ip rule`) matching the ingress interface (`iif`) and header selectors, pointing to either `lookup main` (for a bypass rule) or a custom kernel routing table (numbered from `10000` upward).
2. A default route inside that custom table (`ip route show table 10000`) pointing at the rule's `set nexthop` address.

```mermaid
flowchart TD
  A["Packet arrives on ingress interface"] --> B{"RPDB rule seq 5<br/>(local bypass?)"}
  B -->|yes| M["lookup main FIB<br/>(normal routing)"]
  B -->|no| C{"RPDB rule seq 10<br/>(policy match?)"}
  C -->|yes| T["lookup table 10000<br/>(PBR next hop)"]
  C -->|no| M
  T -. "next hop unreachable" .-> M
```

Packets that match no rule—or whose policy next hop becomes unreachable so `pbrd` empties table `10000`—fall through automatically to the `main` routing table.


### The trombone trap, bypass rules, and diagnostic hazards

Because PBR runs *before* the routing table and knows nothing about connected subnets, it creates three classic operational traps:

- **Trombone (hairpin) routing and bypass rules:** **Worked example.** Suppose an office router has two local subnets (`198.51.100.0/24` and `203.0.113.0/24`) and a `seq 10` PBR rule matching `src-ip 203.0.113.0/24` that forces packets to an external Internet Service Provider (ISP). Any packet from `203.0.113.5` to `198.51.100.5` matches `seq 10`, gets sent out to the ISP, and bounces right back into the office—wasting Wide Area Network (WAN) bandwidth and breaking local traffic if the ISP link drops. Placing an earlier `seq 5` rule matching `dst-ip 198.51.100.0/24` with `set vrf unchanged` inserts a higher-priority `ip rule ... lookup main`, delegating local traffic back to normal routing before `seq 10` ever runs.
- **Next-hop reachability vs return routing:** `pbrd` tracks each policy next hop (`Installed: yes/no`) and removes the custom table's route if the next hop fails so outbound packets fall back to `main`. However, PBR only controls the *outbound* hop—if the upstream internet still routes return traffic via the failed ISP, failover stays one-way.
- **Hidden paths and test-tool bias:** `show ip route` never displays PBR overrides, so an operator reading only the main Routing Information Base (RIB) sees the wrong path. Worse, under a protocol-specific policy (such as User Datagram Protocol (UDP) only), default Linux `traceroute` (which sends UDP probes) and `traceroute -I` or `ping` (which send Internet Control Message Protocol (ICMP) echo probes) follow **different paths**. Always inspect both FRR's intent (`show pbr map`, `show pbr interface`) and the kernel's data plane (`ip rule`, `ip route show table <N>`).

### Choosing between PBR and VRF-lite

Because PBR overrides are invisible in the main routing table and require manual bypass rules for every local subnet, operators treat PBR as a targeted exception rather than a full multi-tenancy architecture. When two tenants need completely separate routing tables, default gateways, or overlapping addresses, **Virtual Routing and Forwarding (VRF-lite)** (covered in `routing-vrf-lite-frr`) is cleaner and safer because each tenant owns its own isolated RIB and FIB with zero risk of cross-tenant tromboning.

PBR earns its place when packets arriving on the *same* interface and sharing the *same* routing table must split based on attributes a FIB cannot match—such as steering real-time voice or video over UDP onto a low-jitter circuit while bulk Transmission Control Protocol (TCP) transfers stay on the cheaper default uplink, or redirecting specific source subnets through an inline security appliance.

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
from the destination's point of view: both are going to `192.168.2.10`. **Policy-based routing
(PBR)** lets a router choose the next hop from something else: the source address, the protocol,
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

### What happened

Hop 2 is `10.0.1.1`: ISP A. Hop 3 is `10.0.4.1`, `r4`'s address towards ISP B, because `r4` sends
everything for customer B back through `r3`. The path is asymmetric: out through one ISP, back
through the other. That's the bill customer B is complaining about, and the kind of path a stateful
firewall at either ISP would break.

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
`eth2 … with pbr-policy customer-b`. Hop 2 of `h3`'s traceroute is now `10.0.2.1`: ISP B, in both
directions. `h1`'s traffic hasn't changed: it arrives on eth1, which has no policy.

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
table, or a monitoring tool that only collects it, will get the path wrong.

### A policy catches too much

**Predict:** customer B wants to reach customer A, `192.168.1.10`, one hop away on the same router.
Which way will the packets go?

```bash on:h3
traceroute -I -n -q1 -w1 192.168.1.10
```

### What happened

Four hops instead of two: `192.168.3.1` (`r1`), `10.0.2.1` (ISP B), then back to `r1` and on to
`h1`. The policy matches on the source alone, so it also caught traffic for the building's own
network and sent it out to ISP B and back. This is a **trombone**: the path goes out and comes back
like the slide of the instrument. It costs ISP B bandwidth, adds delay, and stops working the
moment the ISP B link fails.

A PBR rule doesn't know about the route table, so it doesn't know `192.168.1.0/24` is right next
door. You have to tell it.

```show
title: Out to ISP B and back
text: h3's packets to h1 match the policy, go to r3, and come straight back to r1.
simulate:
  - {path: [h3, r1, r3, r1, h1], label: "h3 → h1 (trombone)", color: "#e8590c", at: 0}
  - {path: [h3, r1, h1], label: "h3 → h1 (after Task 2)", color: "#2b8a3e", at: 4}
```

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

### When the next hop dies

**Predict:** you pull the cable between `r1` and ISP B. Does customer B fall back to ISP A?

```console
labctl link routing-pbr-frr r3:eth1 down
```

```bash on:h3
traceroute -I -n -q1 -w1 -m4 192.168.2.10
```

```on:r1
show pbr map customer-b
```

```console
labctl link routing-pbr-frr r3:eth1 up
```

Half of it does. `show pbr map` now says `Installed: no` for the next hop: `pbrd` tracks it and
empties table 10000 when it's unreachable, so the packets fall through to the main table and leave
through ISP A (hop 2 `10.0.1.1`). But the replies still come back through ISP B, which can't reach
`r1` any more, so the traceroute dies at hop 3. The policy failed over; the address plan didn't.

## Part 3 — Routing on the protocol

### The idea

A policy can match what's inside the packet, too: the protocol, and on many routers the port. A
common use is to send real-time traffic, such as voice calls, which run over the User Datagram
Protocol (UDP), through the better link, and leave bulk traffic on the cheap one.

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

### What happened

Plain `traceroute` shows hop 2 `10.0.2.1` (ISP B); `traceroute -I` shows `10.0.1.1` (ISP A). Both
are right. Linux `traceroute` sends UDP probes by default, so it follows the UDP policy; `-I`
sends Internet Control Message Protocol (ICMP) echo requests, like `ping`, which the policy doesn't
match.

This is the troubleshooting trap in its purest form: your test tool is part of the traffic, and
under PBR, different traffic takes different paths. When someone says "I traced it and the path is
fine", ask which protocol they traced with, and from which source.

<details class="deeper"><summary>Going deeper: matching on ports (and what this FRR does with them)</summary>

FRR also accepts `match dst-port 80` and `match dscp ef` (a Differentiated Services Code Point (DSCP) value, the priority mark in the Internet Protocol (IP) header) in a pbr-map, and Cisco and Juniper match
on ports routinely. Try it here and `show pbr map` will list `DST Port Match: 80`, but `ip rule`
shows only `ipproto tcp`, with no port. This FRR build installs the protocol but not the port into
Linux, so the rule catches all of the customer's Transmission Control Protocol (TCP) traffic. With DSCP alone, the rule isn't installed at
all.

It's a good reminder of Part 2: what the router's own command line says it will do and what the forwarding
plane actually does can differ, and with PBR you have to check both.

</details>

## Security lens

- **The source address is now a key.** Anyone in customer A's network who sends packets with a
  `192.168.3.x` source gets customer B's premium exit (and customer B's reputation). PBR trusts a
  field the sender writes.
- **How you'd notice:** traffic leaving through ISP B that no policy should have sent there. On
  `r1`, `tcpdump -ni eth4 'src net 192.168.1.0/24 and not udp'` should show nothing: customer A
  only has its UDP on that link.
- **How you'd stop it:** filter each customer interface so only that customer's prefix can enter
  (source address validation, `inet-anti-spoofing-frr`), and keep the PBR policy attached only to
  customer interfaces, never to the uplinks.

## Implementation notes

- **FRR's `pbrd`** turns each pbr-map rule into a Linux `ip rule` plus a routing table numbered
  from 10000. `ip rule` and `ip route show table N` show what really happens; `show pbr map` shows
  what FRR intended.
- **No counters.** FRR shows whether a rule is installed, not how many packets matched it. On
  routers that count matches (Cisco's `show route-map` does), the counter is the first thing to
  check.
- **Other vendors** build the same thing from their own parts: Cisco attaches a route map
  with `set ip next-hop` to an interface (`ip policy route-map`), and Nokia SR Linux uses a
  `policy-forwarding` policy of `type pbr-policy` on a subinterface. The match-then-set model is
  the same everywhere.
- **What `pbrd` can't install.** FRR 10.4 drops Layer 4 ports from the kernel rule (`match
  dst-port 80` becomes "any TCP" in `ip rule`), doesn't install a rule that matches only a
  Differentiated Services Code Point (DSCP) value, and needs a `src-ip` before it installs a
  protocol-only rule. That's why Task 3 matches customer A's source *and* the protocol.
- **Where the policy sits.** FRR, like Cisco and SR Linux, applies PBR to traffic **arriving** on an
  interface. Traffic the router sends itself (its own pings, routing protocols) isn't policy-routed.

## Verify

```console
labctl check routing-pbr-frr
```

## Further consideration

1. Customer B's failover in Part 2 broke because its replies come back through ISP B. What would
   have to change, at `r1` or at the ISPs, for customer B to survive an ISP B outage?
2. PBR could be replaced here by two Virtual Routing and Forwarding (VRF) instances, one per
   customer, each with its own default route (`routing-vrf-lite-frr`). Which design is easier to
   troubleshoot, and which scales to fifty customers?
3. Your monitoring collects route tables from every router. How would you make it aware of PBR, or
   would you rather avoid PBR so the route table stays the truth?

## Reference

- [FRR: PBR](https://docs.frrouting.org/en/latest/pbr.html): `pbr-map`, `match src-ip`, `match dst-ip`, `match ip-protocol`, `set nexthop`, `set vrf unchanged`, `show pbr` (Tasks 1–3)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): Linux policy rules, rule priority and lookup tables (Parts 1–2)
- [Cisco IOS XE 17: policy-based routing](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/pbr/policy-based-routing-configuration-guide/policy-based-routing.html): `ip policy route-map`, `set ip next-hop` (Task 1)
- [SR Linux 24.10: ACL and policy-based routing guide](https://documentation.nokia.com/srlinux/24-10/books/pdf/ACL_and_Policy-based_Routing_Guide_24.10.pdf): `policy-forwarding`, `pbr-policy` and `apply-forwarding-policy` (Implementation notes)
