# Source address validation: BCP 38 and uRPF

## Scenario

You run `pe` (Autonomous System (AS) 65001), an Internet Service Provider (ISP) edge router.
Two kinds of customer connect to it. Broadband users sit on a local area network (LAN), `198.51.100.0/24`, and one of them is
`attacker`. And `cust` (AS 65010) is a business that buys from you *and* from `up` (AS 65002), so
it's **multihomed**. Its web server, `server`, lives on `203.0.113.0/24`.

This morning `cust` called: `server` is being flooded with replies to pings it never sent. The
replies come from `reflector`, an ordinary public server. Your job is to find out how that's
possible, make sure none of the forged traffic starts in your network, and do it without breaking
`cust`'s multihoming.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `pe` | your edge router (FRR) | 65001 | lo `10.255.0.1`, eth1 `198.51.100.1/24` → attacker, eth2 `10.0.1.0/31` → cust, eth3 `10.0.2.0/31` → up |
| `cust` | multihomed business (FRR) | 65010 | lo `10.255.0.10`, eth1 `10.0.1.1/31` → pe, eth2 `10.0.3.1/31` → up, eth3 `203.0.113.1/24` → server |
| `up` | another provider, the rest of the Internet (FRR) | 65002 | lo `10.255.0.2`, eth1 `10.0.2.1/31` → pe, eth2 `10.0.3.0/31` → cust, eth3 `192.0.2.1/24` → reflector |
| `attacker` | one of your broadband users | | `198.51.100.10` |
| `server` | cust's web server | | `203.0.113.10` |
| `reflector` | any public server that answers pings | | `192.0.2.10` |

`cust` has its own traffic engineering: it prepends toward `up`, so traffic for `203.0.113.0/24`
*arrives* via `pe`. Its own outbound traffic takes the shortest path, so traffic to `reflector`
*leaves* via `up`. Remember this asymmetry for Part 3.

## Concepts for this lab

For the full background on source address validation and Distributed Denial of Service (DDoS)
mitigation, read `inet-reading-spoofing-and-ddos`. Everything you need for this lab is taught here.

### Source spoofing, reflection and amplification

Standard Internet Protocol (IP) forwarding is stateless and destination-driven: a router looks up
only the **destination** address in its Forwarding Information Base (FIB) and never checks whether
the **source** address belongs to the interface where the packet arrived. Any host that can craft
raw packets can therefore place a victim's IP in the source field (**source spoofing**).

Spoofing powers **reflection attacks**: an attacker (`198.51.100.10`) sends stateless requests—such
as Internet Control Message Protocol (ICMP) pings, Domain Name System (DNS) queries, or Network
Time Protocol (NTP) queries—to public servers (`192.0.2.10`) with the victim's IP (`203.0.113.10`)
as the source. Every public server obediently replies to the victim, hiding the attacker's real
address. When a small User Datagram Protocol (UDP) request triggers a much larger reply (for
example, a 60-byte DNS query producing a 3,000-byte response), reflection becomes
**amplification**, multiplying the attacker's bandwidth dozens of times over.

### Ingress filtering: BCP 38 (RFC 2827)

Once a spoofed packet enters the Internet core, transit routers carry traffic for thousands of
prefixes on every link and can no longer tell which source address belongs on which interface.
**Best Current Practice (BCP) 38** (Request for Comments (RFC) 2827 §3) stops spoofing at the only
place that knows the truth—the customer access edge.

An inbound **Access Control List (ACL)** on each customer-facing interface evaluates numbered rules
from top to bottom (first match wins): it accepts packets whose source IP falls inside that
customer's assigned prefix(es) and drops everything else. On a single-homed broadband Local Area
Network (LAN) (`198.51.100.0/24`), two entries suffice. On a routed Border Gateway Protocol (BGP)
customer link, you must also permit the point-to-point link subnet (here `10.0.1.0/31`) so the
customer's BGP session and router-originated control packets are not dropped when the ACL activates.

FRR itself has no interface ACLs: it is the routing software, and the Linux kernel underneath does
the forwarding. So on `pe` you build the ACL in the kernel, with **tc** (traffic control) and its
**flower** classifier. A `clsact` queueing discipline gives an interface an `ingress` hook, and each
`tc filter` on it is one ACL entry: a `pref` (the entry number, lowest first), a match such as
`src_ip 198.51.100.0/24`, and an action, `pass` or `drop`. The first entry that matches decides.

### Unicast Reverse Path Forwarding (uRPF, RFC 3704 & RFC 8704)

Maintaining manual ACLs for hundreds of BGP customers whose prefixes change is error-prone.
**Unicast Reverse Path Forwarding (uRPF)** automates ingress filtering by flipping the FIB lookup
around: before forwarding a packet by its destination, the router looks up the packet's **source**
IP in the FIB and asks whether that source is reachable via the interface where the packet arrived.

```mermaid
flowchart TD
  A["Packet from 203.0.113.10 arrives on up:eth2"] --> B["FIB lookup for 203.0.113.10"]
  B --> C["Best route points out up:eth1 (via pe)"]
  C --> D["Strict uRPF: eth2 != eth1 -> DROP"]
  C --> E["Loose uRPF: route exists -> ACCEPT"]
```

That lookup has four standardized strengths, each trading precision against multihoming tolerance:

- **Strict uRPF (RFC 3704 §2.2)** requires the *best* route back to the source to exit the exact
  interface the packet arrived on. On a single-homed link it is automatic BCP 38. On a multihomed
  customer with asymmetric routing—like `cust` prepending toward `up`, so `up`'s best route to
  `203.0.113.0/24` points out `eth1` via `pe` while `cust`'s outbound traffic arrives on `eth2`—
  strict uRPF falsely drops every legitimate packet.
- **Feasible-path uRPF (RFC 3704 §2.3)** accepts a packet if *any* feasible (alternate) BGP route
  to the source points out the arrival interface, allowing symmetric multihomed announcements even
  when another path won best-path selection.
- **Enhanced Feasible-Path uRPF (EFP-uRPF, RFC 8704 §3.1.1)** builds an allow-list from *all*
  prefixes originated by that customer's Autonomous System (AS) across any interface, handling
  partial announcements, though router support remains limited.
- **Loose uRPF (RFC 3704 §2.4)** accepts any source that has *any* route in the FIB on *any*
  interface. It never breaks asymmetry, but it only drops unrouted or bogon sources—and becomes
  completely ineffective if the router holds a default route `0.0.0.0/0` (§2.5).

| Mode | RFC | Accepts packet when… | Trade-off |
|---|---|---|---|
| **Strict** | RFC 3704 §2.2 | Best route to source points out the arrival interface | Exact BCP 38 on single-homed links; **breaks multihomed asymmetric traffic** |
| **Feasible-path** | RFC 3704 §2.3 | Any feasible (alternate) BGP route to source points out the arrival interface | Handles symmetric multihomed announcements; misses prefixes announced only to another provider |
| **Enhanced Feasible-Path (EFP-uRPF)** | RFC 8704 §3.1.1 | Source matches any prefix announced by that customer's AS on *any* interface | Handles partial announcements on multihomed links; limited router support |
| **Loose** | RFC 3704 §2.4 | *Any* route to source exists in the FIB (any interface) | Never breaks asymmetry; only drops unrouted/bogon sources (useless with a default route, §2.5) |

On Linux (which FRR uses for its data plane), uRPF is controlled per interface by
`net.ipv4.conf.<iface>.rp_filter` (`0` = off, `1` = strict, `2` = loose). The kernel applies the
maximum of `all` and the interface setting, and increments `TcpExtIPReversePathFilter` on every
drop.

### Reading the `show` and shell output in this lab

- `ip route get <ip>` prints the exact FIB lookup Linux uses to reach `<ip>`, including
  `via <next-hop> dev <iface>`—the exact arrival interface strict uRPF demands.
- `nstat -az TcpExtIPReversePathFilter` prints the cumulative count of packets dropped by Linux
  reverse-path filtering.
- `show bgp ipv4 unicast neighbors 10.0.1.1 received-routes` on `pe` lists every prefix `cust`
  advertised to `pe`, which serves as the source of truth for a prefix-derived ingress ACL.
- `tc -s filter show dev <iface> ingress` lists the filter entries on an interface with a counter
  each: `Sent <bytes> <n> pkt (dropped <n>, …)`. On a `pass` entry, `Sent` counts the packets it
  let through; on a `drop` entry, `dropped` counts the packets it threw away.

## Before you start

- `inet-session-hardening-frr`: protecting the Border Gateway Protocol (BGP) session itself, and why the edge is where you
  enforce rules.
- `inet-multihoming-te`: AS-path prepending and why inbound and outbound paths differ.

## Part 1 — A forged return address

### The idea

Every Internet Protocol (IP) packet carries a **source address**, and nothing in IP checks it. The sender writes it,
like the return address on a letter. Anyone who can send raw packets can write someone else's
address there. That's **spoofing**.

On its own, a spoofed packet is a one-way shout: the answer goes to the forged address, not to the
attacker. Attackers use exactly that. In a **reflection attack**, the attacker sends requests to
lots of public servers with the victim's address as the source. Every server answers the victim.

```mermaid
sequenceDiagram
    participant attacker
    participant reflector
    participant server
    attacker->>reflector: echo request, source 203.0.113.10
    reflector->>server: echo reply
    Note over server: replies to pings it never sent
```

The attacker stays hidden: the victim only sees the reflectors. With services that answer a small
question with a big reply, such as Domain Name System (DNS) or Network Time Protocol (NTP), this
also becomes **amplification**: a few bytes from the attacker turn into many times more at the
victim.

### See it happen

```show
title: A spoofed ping, reflected
text: The request carries server's address, so the reply goes to server.
simulate:
  - {path: [attacker, pe, up, reflector], label: "echo, src 203.0.113.10", color: "#e8590c"}
  - {path: [reflector, up, pe, cust, server], label: "echo reply", color: "#c2255c", at: 2.4}
```

**Predict:** `attacker` sends five pings to `reflector` with `server`'s address as the source. Where
do the replies go, and does `attacker` see any of them?

Start the capture on `server` first; it stops by itself after 15 seconds:

```bash on:server
timeout 15 tcpdump -lni eth1 icmp
```

Within those 15 seconds, send the forged pings from `attacker` with Scapy, a packet-crafting tool:

```bash on:attacker
python3 -c "from scapy.all import *; send(IP(src='203.0.113.10', dst='192.0.2.10')/ICMP(), count=5, inter=0.2)"
```

### What happened

`server`'s capture shows five lines like `IP 192.0.2.10 > 203.0.113.10: ICMP echo reply`, and no
requests. `reflector` did nothing wrong: it answered a ping. `pe` did nothing wrong by today's rules
either: it routes packets by their *destination* and never looked at the source. That's the gap.
The **Tests** panel has both steps as buttons.

## Part 2 — Ingress filtering: BCP 38

### The idea

The forged packets entered the Internet through *your* network. Only one place knows for sure which
addresses `attacker` may use: the router that connects it. `pe` knows its broadband LAN is
`198.51.100.0/24`. Anything arriving from that LAN with another source address is forged.

Dropping it there is **ingress filtering**, written up in 2000 as Best Current Practice (BCP) 38
(Request for Comments (RFC) 2827 §3). It's like a post office that refuses letters with a return address from another town.
It doesn't protect *you*; it stops your customers from attacking everyone else. That's why it only
works when most networks do it.

`pe` does it with an Access Control List (ACL): a numbered list of rules, checked in order until one
matches. On `pe` the list lives in the Linux kernel as `tc` filters (see Concepts), and the entry
number is the filter's `pref`.

| Entry (`pref`) | Matches | Action |
|---|---|---|
| 10 | source in `198.51.100.0/24` | pass |
| 20 | any IPv4 packet | drop |

```mermaid
flowchart TD
    A["packet in on eth1"] --> B{"source in 198.51.100.0/24?"}
    B -->|"yes: entry 10"| C["accept, route as usual"]
    B -->|"no: entry 20"| D["drop"]
```

**Predict:** once the filter is on, what will Scapy on `attacker` report, and what will `server`
capture?

**Task 1.** On `pe`'s **Shell** tab, give the broadband interface `eth1` an ingress hook and add
the two entries:

```bash on:pe
tc qdisc add dev eth1 clsact
tc filter add dev eth1 ingress pref 10 protocol ip flower src_ip 198.51.100.0/24 action pass
tc filter add dev eth1 ingress pref 20 protocol ip flower action drop
tc filter show dev eth1 ingress
```

```text
filter protocol ip pref 10 flower chain 0 handle 0x1
  eth_type ipv4
  src_ip 198.51.100.0/24
  not_in_hw
	action order 1: gact action pass
...
filter protocol ip pref 20 flower chain 0 handle 0x1
  eth_type ipv4
  not_in_hw
	action order 1: gact action drop
```

`protocol ip` limits each entry to IPv4, so Address Resolution Protocol (ARP), which the LAN needs
to find `pe` at all, passes untouched. `not_in_hw` means the kernel does the matching in software;
on a router with a hardware data plane the same list would be programmed into the forwarding chip.

Repeat the experiment: start the capture on `server`, then send the forged pings from `attacker`.

```bash on:server
timeout 15 tcpdump -lni eth1 icmp
```

```bash on:attacker
python3 -c "from scapy.all import *; send(IP(src='203.0.113.10', dst='192.0.2.10')/ICMP(), count=5, inter=0.2)"
ping -c3 -W1 192.0.2.10
```

Then read the counters on `pe`:

```bash on:pe
tc -s filter show dev eth1 ingress
```

```text
filter protocol ip pref 10 flower chain 0 handle 0x1
  src_ip 198.51.100.0/24
	action order 1: gact action pass
	Sent 252 bytes 3 pkt (dropped 0, overlimits 0 requeues 0)
...
filter protocol ip pref 20 flower chain 0 handle 0x1
	action order 1: gact action drop
	Sent 140 bytes 5 pkt (dropped 5, overlimits 0 requeues 0)
```

### What happened

Scapy still reports `Sent 5 packets`, but `server` captures `0 packets`: `pe` dropped them on the way
in. Entry 20's counter says exactly that: `5 pkt (dropped 5)`. Entry 10 counted the three normal
pings from `attacker`'s own address, which still got their replies. The filter costs honest users
nothing.

This was easy because the broadband LAN is **single-homed**: one way in, one known prefix. Writing a
list per customer gets harder when customers announce several prefixes, change them, or have more
than one provider. Part 3 tries to let the routing table do it instead.

## Part 3 — uRPF: let the routing table decide

### The idea

**Unicast Reverse Path Forwarding (uRPF)** turns the routing table around. For each arriving packet
the router asks: "if I were sending *to* this source, which way would I go?" (RFC 3704 §2). There
are two common strengths:

| Mode | Accept the packet if… | Question it answers |
|---|---|---|
| **Strict** (§2.2) | the best route back to the source uses the interface it arrived on | "Is this the way I'd reach you?" |
| **Loose** (§2.4) | there is any route back to the source at all | "Does your address exist?" |

```mermaid
flowchart TD
    A["packet arrives on an interface"] --> B{"route back to its source?"}
    B -->|"none"| D["strict: drop, loose: drop"]
    B -->|"yes, same interface"| C["strict: accept, loose: accept"]
    B -->|"yes, another interface"| E["strict: drop, loose: accept"]
```

On a single-homed link, strict uRPF is BCP 38 with no list to maintain: the only route to the LAN is
that interface. On a multihomed customer it's a trap. Recall `cust`'s traffic engineering: its
packets to `reflector` leave via `up`, but `up`'s best route *back* to `203.0.113.0/24` goes via
`pe`, because `cust` prepends toward `up`.

The asymmetry shows up on `up`, so run this experiment there. Like `pe`, `up` forwards with the
Linux kernel, which has uRPF built in as `rp_filter` (1 = strict, 2 = loose). You're playing `up`'s
operator, who just turned it on after a security audit.

### See it happen

**Predict:** with strict uRPF on `up`'s link to `cust`, can `server` still ping `reflector`?

```bash on:up
ip route get 203.0.113.10
sysctl -w net.ipv4.conf.eth2.rp_filter=1
nstat -az TcpExtIPReversePathFilter
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:server
ping -c3 -W1 192.0.2.10
```

```bash on:up
nstat -az TcpExtIPReversePathFilter
```

`100% packet loss`, and the kernel's `TcpExtIPReversePathFilter` counter has gone up by 3. Now try
loose mode:

```bash on:up
sysctl -w net.ipv4.conf.eth2.rp_filter=2
```

```bash on:server
ping -c3 -W1 192.0.2.10
```

Loose mode lets `server` through. But does it stop a spoof? Pretend `server` is compromised and
forges the address of one of *your* broadband users. Capture on `attacker`, then send from `server`:

```bash on:attacker
timeout 15 tcpdump -lni eth1 icmp
```

```bash on:server
python3 -c "from scapy.all import *; send(IP(src='198.51.100.10', dst='192.0.2.10')/ICMP(), count=3, inter=0.2)"
```

Finally, put `up` back the way it was:

```bash on:up
sysctl -w net.ipv4.conf.eth2.rp_filter=0
```

### What happened

`ip route get` showed `up` reaching `203.0.113.10` `via 10.0.2.0 dev eth1`, through `pe`. Strict mode
saw `server`'s packets arrive on `eth2`, not `eth1`, and dropped every one: `cust`'s legitimate
traffic broke, and nobody was spoofing. That's the classic way strict uRPF breaks multihoming:
traffic is often asymmetric, and strict mode treats asymmetry as forgery.

Loose mode fixed `cust`, but `attacker` received three `echo reply` packets it never asked for. The
forged source `198.51.100.10` is a real, routed address, so loose mode had no objection. Loose uRPF
only drops sources with no route at all, such as unallocated space. A router with a default route has
a route to everything, so loose mode on it drops nothing (RFC 3704 §2.5).

## Part 4 — Filter by what the customer announces

### The idea

Strict uRPF asks the wrong question for a multihomed customer: "is my *best* path to you through
this interface?" The useful question is: "did you *announce* this prefix to me on this interface?"
`cust` announces `203.0.113.0/24` to both providers, so it may send from it to both, whichever
path either provider prefers.

That's **feasible-path uRPF** (RFC 3704 §2.3): accept a source if the customer *offered* a route to
it on that interface, even if the router didn't pick that route as best. RFC 8704 improves it as
Enhanced Feasible-Path uRPF (EFP-uRPF), which builds the allowed list from all the prefixes in the
customer's announcements, including those that reach you over other links (§3.1.1).

Linux, which forwards for FRR, offers only strict and loose, and many routers offer no more. The
common way to get the same result is the one you used in Part 2: an ACL built from the customer's
announced prefixes, regenerated when they change. Check what `cust` announces:

```on:pe
show bgp ipv4 unicast neighbors 10.0.1.1 received-routes
```

```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.1.1 received-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route receive-protocol bgp 10.0.1.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *> 203.0.113.0/24   10.0.1.1                 0             0 65010 i

Total number of prefixes 1
```

**Predict:** besides `203.0.113.0/24`, which source addresses will `cust`'s router itself use when
it talks to `pe`?

**Task 2.** Filter `cust`'s link by its announced prefix, and keep the link itself working:

| Entry (`pref`) | Matches | Action |
|---|---|---|
| 10 | source in `203.0.113.0/24`, the prefix `cust` announces | pass |
| 20 | source in `10.0.1.0/31`, the link itself: BGP, traceroute replies | pass |
| 30 | any IPv4 packet | drop |

```bash on:pe
tc qdisc add dev eth2 clsact
tc filter add dev eth2 ingress pref 10 protocol ip flower src_ip 203.0.113.0/24 action pass
tc filter add dev eth2 ingress pref 20 protocol ip flower src_ip 10.0.1.0/31 action pass
tc filter add dev eth2 ingress pref 30 protocol ip flower action drop
```

Test both kinds of traffic from `server`: a normal ping into your network, then a forged one.
Capture on `attacker` first:

```bash on:attacker
timeout 15 tcpdump -lni eth1 icmp
```

```bash on:server
ping -c3 -W1 198.51.100.10
python3 -c "from scapy.all import *; send(IP(src='192.0.2.77', dst='198.51.100.10')/ICMP(), count=3, inter=0.2)"
```

```on:pe
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp summary
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

### What happened

`attacker`'s capture shows the three normal pings and their replies, and nothing from `192.0.2.77`.
`server` can reach your network from the address `cust` announces, and nothing else. In the BGP
summary, `10.0.1.1` still shows an up time and `1` prefix received, because entry 20 allows the
link's own addresses. `tc -s filter show dev eth2 ingress` shows it: entry 20 counts `cust`'s BGP
packets, and entry 30 shows `3 pkt (dropped 3)`, the forged pings.

This filter doesn't care which path `pe` prefers for `203.0.113.0/24`. If `cust` changes its
prepending tomorrow, or a link fails and traffic shifts, nothing breaks. If `cust` starts announcing
a new prefix, the filter must change too, which is why providers generate these lists from the same
data as their BGP prefix filters.

## Implementation notes

- **FRR has no interface ACLs.** It programs routes into the Linux kernel, and the kernel
  forwards. Filtering packets is the kernel's job, so the ACLs here are `tc` flower filters on a
  `clsact` ingress hook. nftables (`nft` is in the image) would work too; tc flower was chosen
  because it keeps the shape of a router ACL: numbered entries, each with one match, one action and
  its own counter.
- **A tc ingress filter also sees traffic to the router.** It checks everything arriving on the
  interface, including BGP to `pe` itself. Leave out entry 20 in Task 2 and entry 30's drop counter
  climbs as `cust`'s BGP keepalives are thrown away; the session goes down when its 180-second hold
  timer runs out. Routers with hardware data planes usually protect their own control plane with a
  separate filter as well.
- **ARP isn't IP.** Every entry says `protocol ip`, so ARP passes. A catch-all drop for every
  protocol would also drop ARP, and the LAN would lose `pe` entirely.
- **tc filters aren't FRR configuration.** They don't appear in `show running-config` and are lost
  when the node restarts; a real Linux router would load them from a boot script.
- **Feasible-path uRPF isn't available.** Linux `rp_filter` has only strict and loose modes, so
  Part 4 builds the feasible-path result by hand.
- **Linux `rp_filter`.** The kernel uses the higher of `conf/all/rp_filter` and the interface's own
  value, so `all=1` would override the per-interface 0. Drops show in `nstat` as
  `TcpExtIPReversePathFilter`.

## Verify

```console
labctl check inet-anti-spoofing-frr
```

## Further consideration

1. BCP 38 has been best practice since 2000, yet spoofing still works from many networks. Filtering
   protects everyone *except* the network that does it. How would you persuade a network to spend
   effort on it?
2. A customer announces a prefix to you that it also announces to another provider, and later stops
   announcing it to you but keeps sending traffic from it. Should your filter follow its BGP
   announcements exactly, or its registered address space? What goes wrong either way?
3. Your network has 20,000 business customers. How would you build, deploy and audit per-customer
   source filters, and what happens on the day the generator has a bug?
4. RFC 8704's EFP-uRPF works on a provider's interface toward its customers. Why is uRPF of any kind
   much less useful on a link to a peer or a transit provider?

## Reference

- [RFC 2827 §3](https://www.rfc-editor.org/rfc/rfc2827#section-3) (BCP 38): ingress filtering, allowing only the downstream network's own sources (Part 2)
- [RFC 3704 §2](https://www.rfc-editor.org/rfc/rfc3704#section-2) (BCP 84): ingress filtering methods: strict (§2.2), feasible path (§2.3), loose (§2.4), loose with a default route (§2.5) (Parts 3–4)
- [RFC 3704 §4](https://www.rfc-editor.org/rfc/rfc3704#section-4): ingress filtering with multihoming (Part 3)
- [RFC 8704 §3.1.1](https://www.rfc-editor.org/rfc/rfc8704#section-3.1.1): Enhanced Feasible-Path uRPF, Algorithm A (Part 4)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` 0, 1 (strict) and 2 (loose), and how `all` and the interface value combine (Part 3)
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html) and [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): the flower classifier, `clsact` ingress hooks, `pref` order and `-s` statistics (Parts 2, 4)
