# How a Linux host picks a route

## Introduction

**The problem.** Every packet a Linux host sends, and every packet it forwards, needs an answer to one question: **which way out?** The answer has three parts: the interface to send it on, the next router (if the destination isn't on that link), and the source address to put on it.

Most of the time one table answers it, and the rule is simple: the most specific route wins. But a Linux host can keep many tables, and an ordered list of rules decides which table each packet reads. That is how a server with two Internet connections sends each reply out of the connection its request came in on. On the receiving side, the kernel can also check that a packet arrived on the interface it would use to reply, and drop it if not. That check protects against forged source addresses, and it is also the reason many two-uplink setups fail.

**Where it came from.** The Linux Advanced Routing and Traffic Control (LARTC) guide explains that from version 2.2 on, the kernel had a completely redesigned network layer, and that the older commands for the job, ifconfig, route and arp, behaved unexpectedly on top of it. A new tool set, iproute2, was needed to express what the kernel could now do ([LARTC, §3.1](https://lartc.org/howto/lartc.iproute2.html)). Its original author was Alexey Kuznetsov ([iproute2 CREDITS file](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/CREDITS)), who also created Netlink, as `hostnet-primer` tells. The guide says the new code is more featureful than that of many dedicated routers and firewalls. The cost is that "look at the routing table" is no longer the whole answer, and the rest of this lesson is about what else to look at.

**Where this lesson fits.** This reading comes after the `hostnet-config-*` labs, which stored a server's addresses and routes, and before `hostnet-reading-netfilter`, which follows the same packets through the kernel's filters. `hostnet-linux-namespaces` has you build routing tables, rules and a Virtual Routing and Forwarding (VRF) device yourself, and `hostnet-troubleshooting` puts the commands to work.

## Before you start

Read `hostnet-primer` first: it shows that the kernel holds the running network configuration and a network manager rebuilds it from files. Two other lessons help:

- `basics-linux-network-commands` is where you first ran `ip route` and `ip route get`; this lesson reads their answers in depth.
- `routing-primer` covers the same decision from a router's side: longest match and next hops.

You should be comfortable with IPv4 addresses and prefix lengths, and know that the source address of a packet is where the reply goes.

This is a reading, not a lab. A routing decision happens inside the kernel in a fraction of a moment, and the interesting cases need a host with two uplinks, two providers and a filter that drops packets.

So the commands here are shown and explained, not run. Every example output is quoted from a manual or from a real PYITE lab run, and named where it appears. You build tables, rules and a VRF device yourself in `hostnet-linux-namespaces`.

## Concepts for this lesson

- **Route**: one line of a routing table. It says "for destinations in this range, send this way."
- **Prefix**: a range of addresses written as an address and a length, such as `10.0.0.0/8`. The length counts the fixed leading bits: `/8` is a big range, `/32` is a single Internet Protocol version 4 (IPv4) address.
- **Routing table**: a list of routes. Linux has several, each with a number and often a name: `main` (254), `local` (255) and `default` (253) exist from the start (ip-rule(8)).
- **Next hop**: the router a packet is handed to when the destination isn't on a link the host is attached to. `ip route` calls it `via`.
- **Policy rule**: a line of the **routing policy database (RPDB)**. It says "for packets like this, read that table" (ip-rule(8)).
- **Reverse path filter**: a check on arriving packets: would a reply to this source leave by the interface the packet came in on? (ip-sysctl, `rp_filter`)

```mermaid
flowchart TD
  P["packet to send<br/>or to forward"] --> R["walk the rules<br/>lowest number first"]
  R --> T["read the rule's table"]
  T --> M{"a route<br/>matches?"}
  M -->|no| R
  M -->|yes| L["longest prefix,<br/>then lowest metric"]
  L --> O["interface, next hop<br/>and source address"]
```

## Reading a route, field by field

**The plain idea.** A route is a sentence: "to reach these addresses, go out of this interface, through this router, and sign the letter with this return address." Each field of an `ip route` line fills in one part of that sentence.

Here is a real routing table, from host `h1` in `basics-linux-network-commands`. You run this on any Linux machine:

```text
ip route
```

- `ip` is the iproute2 tool; `route` is the object it works on. With no verb, `ip route` means `ip route show`, which lists table `main` (ip-route(8)).

```text
default via 192.168.1.1 dev eth1 
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.8 
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 
```

Reading the fields, with what ip-route(8) says about each:

| Field | Example | What it says |
|---|---|---|
| destination | `192.168.1.0/24`, `default` | The prefix this route covers. `default` is the prefix that covers everything, `0.0.0.0/0` in IPv4 |
| `via` | `via 192.168.1.1` | "the address of the nexthop router". No `via` means the destination is on the link itself |
| `dev` | `dev eth1` | "the output device name" |
| `proto` | `proto kernel` | Who installed it. `kernel` means "installed by the kernel during autoconfiguration": here, when the address was set |
| `scope` | `scope link` | How far the destinations are. `ip` assumes `link` for direct routes, `global` for routes through a gateway and `host` for local ones |
| `src` | `src 192.168.1.10` | "the source address to prefer when sending to the destinations" this route covers |
| `metric` | (none here) | A number for choosing between equal routes; "routes with lower values are preferred" |

Other `proto` values you will meet are `static`, "installed by the administrator", `boot`, which `ip` uses when you add a route without naming one, and `ra`, installed by the Router Discovery protocol. In `hostnet-config-netplan-networkd` you saw the same routes change from NetworkManager's `metric 100` and `metric 101` to systemd-networkd's `proto static` with no metric: the field tells you which program made each route.

**Why should a route remember who made it?** The following is the lesson's own reading: several programs write to the same table, and each needs to know which lines are its own to change. Picture a shared kitchen where nobody labels their food: sooner or later, someone clears out your lunch.

The manual describes exactly that. A routing daemon that starts up removes every route marked as made at boot, but respects the ones an administrator marked as static ([ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html)). Since a route added without a label counts as made at boot, a hand-typed route can disappear the day someone installs a routing daemon on the server.

A route can also have a type before the destination. `unicast` is the normal kind and is left out of the output. `blackhole` drops matching packets silently, `unreachable` drops them and answers with an Internet Control Message Protocol (ICMP) "host unreachable", and `prohibit` answers "administratively prohibited" (ip-route(8)). `local` and `broadcast` routes live in a table of their own, covered below.

```quiz
question: "A route reads 10.20.0.0/16 via 192.168.1.254 dev eth1 proto static metric 50. What does a packet for 10.20.3.4 do if this route is chosen?"
choices:
  - text: "It leaves eth1 addressed at the link level to the router 192.168.1.254, which forwards it on"
    correct: true
    why: "via names the next hop and dev the interface; the packet keeps its destination 10.20.3.4 and is handed to 192.168.1.254 on eth1."
  - text: "It is sent to 192.168.1.254 with its destination changed to that address"
    why: "Routing never rewrites the destination; only the next hop the frame is handed to changes."
  - text: "It is dropped, because proto static routes are only used when no kernel route exists"
    why: "proto only records who installed the route; it plays no part in choosing it."
```

## Longest prefix first, then metric

**The plain idea.** Several routes can cover the same destination: `default` covers everything, so it always matches. The kernel picks the **most specific** one, the route with the longest prefix. A postal sorter works the same way: a bin for one street beats the bin for the whole city.

The analogy stops at ties: a sorter with two bins for the same street would ask a person, and the kernel instead compares the metric.

Longest match is the rule every Internet Protocol (IP) router follows: "the most specific matching route (the longest matching network prefix)" (Request for Comments (RFC) 1812 §2.2.5.2), and the Linux kernel applies it to a host's own packets too. When two routes in one table have the same prefix, the lower metric wins (ip-route(8), "routes with lower values are preferred").

NetworkManager gives each interface's routes a metric of their own: in `hostnet-config-netplan-networkd`'s run they were `metric 100` on `eth1` and `metric 101` on `eth2`. Had both interfaces had a default route, the one with metric 100 would be used and the other would wait.

**Why the longest prefix?** It wasn't always needed. Early Internet addresses came in three fixed sizes, called Class A, B and C, so the address itself told you how long the network part was.

The sizes fitted badly. Class C, with at most 254 hosts, was too small for a mid-sized organization, and Class B, with up to 65,534, was too large for most organizations. In the early 1990s the Class B space was running out and routing tables were growing faster than routers and people could handle ([RFC 4632 §2](https://www.rfc-editor.org/rfc/rfc4632.html#section-2)).

The answer was Classless Inter-Domain Routing (CIDR): prefixes of any length, so that a provider can announce one short prefix for all its customers. But then a big range and a smaller piece of it can both sit in one table, and every router has to settle the overlap the same way. The RFC lists "longest match" as one of CIDR's three defining elements ([RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2)).

The rule buys a neat way to write exceptions: one line for everything, one more for the odd one out. It also has a trap. A forgotten, more specific route beats the correct general one every time, and no metric can change that. So when one destination misbehaves while its neighbors work, look for a long prefix first.

The card below uses the main table of a home router from the LARTC HOWTO, §4.1. It has an Ethernet local area network (LAN) on `eth0` and two cable-modem links, `ppp0` (fast) and `ppp2` (slow). Three destinations are looked up in turn.

```show
title: Three lookups in one main table
text: For each destination, every matching route is a candidate, and the longest prefix wins.
simplifies: "The table is LARTC's example from an older kernel. The lookups are worked by the longest-match rule, not captured; 192.0.2.1 stands for any Internet address."
scene:
  type: table
  from: "LARTC HOWTO §4.1, ip route list table main; RFC 1812 §2.2.5.2; RFC 5737 for 192.0.2.1"
tables:
  "table main":
    columns: [destination, via, dev, proto, scope, src]
    rows:
      - ["195.96.98.253", "-", ppp2, kernel, link, "212.64.78.148"]
      - ["212.64.94.1", "-", ppp0, kernel, link, "212.64.94.251"]
      - ["10.0.0.0/8", "-", eth0, kernel, link, "10.0.0.1"]
      - ["127.0.0.0/8", "-", lo, "-", link, "-"]
      - [default, "212.64.94.1", ppp0, "-", "-", "-"]
  "lookups":
    columns: [destination, candidates, chosen]
    rows: []
simulate:
  - caption: "A packet for 10.0.0.10, a PC on the LAN. Two routes contain it: 10.0.0.0/8 and default (/0). The /8 is longer, so the packet goes straight out of eth0, with no next hop."
    tables: {"lookups": {set: [["10.0.0.10", "/8 and /0", "10.0.0.0/8 dev eth0"]]}}
    mark: {"table main": {"10.0.0.0/8": ok, default: muted}}
  - caption: "A packet for 195.96.98.253, the slow modem's far end. It matches a /32 route for that one address, and default. /32 is the longest prefix there is, so it leaves on ppp2."
    tables: {"lookups": {set: [["195.96.98.253", "/32 and /0", "195.96.98.253 dev ppp2"]]}}
    mark: {"table main": {"10.0.0.0/8": null, "195.96.98.253": ok, default: muted}}
  - caption: "A packet for 192.0.2.1, somewhere on the Internet. Only default contains it, so it goes via 212.64.94.1 on ppp0, the fast modem."
    tables: {"lookups": {set: [["192.0.2.1", "/0 only", "default via 212.64.94.1"]]}}
    mark: {"table main": {"195.96.98.253": null, default: ok}}
  - caption: "Three lookups, three different answers from one table. Each answer is an interface, plus a next hop when the destination is not on the link. Nothing here looked at the source address: one table cannot do that."
    mark: {"table main": {default: null}}
```

<details class="deeper"><summary>Going deeper: the Type of Service key and multipath routes</summary>

A route may also carry a Type of Service (TOS) value. ip-route(8) says the kernel first compares the route's TOS with the packet's, and a packet whose TOS differs can still match a route with TOS zero. A route can also have several `nexthop` entries, each with a `weight` "reflecting its relative bandwidth or quality". LARTC §4.2 uses one to share outgoing traffic between two providers, and warns that the balancing is per route, so a busy site tends to stick to one link.

</details>

<details class="deeper"><summary>Going deeper: finding the longest prefix quickly</summary>

The kernel doesn't read its table from top to bottom. An older version kept one lookup table per prefix length. The current one stores IPv4 routes in a tree called an LC-trie, short for level-compressed trie. Each step down the tree looks at the next few bits of the address.

Stretches where there is no choice to make are skipped (path compression), and crowded branches are widened so that one step covers several bits (level compression). At the end, if the address found doesn't match, the search backs up toward shorter prefixes until something fits ([LC-trie implementation notes](https://docs.kernel.org/networking/fib_trie.html)).

For years, the kernel also kept a cache of recent answers in front of the table. It was removed in July 2012, during the work on Linux 3.6. David Miller explained why: its speed depended on the traffic a system happened to see rather than on its routes, and it was open to fairly easy denial-of-service attacks ([LWN, "3.6 merge window part 1"](https://lwn.net/Articles/507651/)). The lesson's gloss: predictable speed was worth more than the best case.

</details>

```quiz
question: "A table holds 10.0.0.0/8 dev eth0 metric 10 and 10.1.0.0/16 via 10.0.0.254 dev eth0 metric 500. Which route does a packet for 10.1.2.3 use?"
choices:
  - text: "10.1.0.0/16, because the longer prefix is compared before the metric"
    correct: true
    why: "The metric only breaks ties between routes with the same prefix; /16 is more specific than /8."
  - text: "10.0.0.0/8, because its metric is lower"
    why: "Metrics are compared only between routes for the same prefix. A longer prefix wins whatever its metric."
  - text: "Both, alternately, because both contain the address"
    why: "Only a multipath route with several nexthop entries shares traffic; two separate routes are not combined."
```

## The routes the kernel adds itself: the local table

**The plain idea.** Before the kernel looks for a way out, it asks a simpler question: **is this packet for me?** The answer sits in a table you rarely look at, the **local table**. The kernel fills it by itself: one `local` route for each of the host's own addresses, and `broadcast` routes for the broadcast addresses of its IPv4 networks.

ip-route(8) calls the local table "invisible but even more important" than `main`, and says "the kernel maintains this table automatically and the administrator usually need not modify it or even look at it." The first policy rule, priority 0, reads it for every packet (ip-rule(8)). So a packet for one of the host's own addresses is delivered locally whatever the main table says. You list the table like this:

```text
ip route show table local
```

- `show` lists routes; `table local` picks table 255 instead of the default `main` (ip-route(8)).

The LARTC HOWTO (§4.1) prints the local table of its home router. This is part of it:

```text
local 10.0.0.1 dev eth0  proto kernel  scope host  src 10.0.0.1
broadcast 10.0.0.0 dev eth0  proto kernel  scope link  src 10.0.0.1
broadcast 10.255.255.255 dev eth0  proto kernel  scope link  src 10.0.0.1
local 127.0.0.0/8 dev lo  proto kernel  scope host  src 127.0.0.1
```

- `local 10.0.0.1 … scope host`: the address on `eth0` belongs to this host. Packets for it are "looped back and delivered locally" (ip-route(8)). `scope host` means it is "valid only inside this host" (ip-address(8)).
- `broadcast 10.0.0.0` and `broadcast 10.255.255.255`: the first and last address of `10.0.0.0/8`. Packets for them "are sent as link broadcasts".
- `local 127.0.0.0/8 dev lo`: the whole loopback range is this host's.

The `proto kernel` routes in `main`, such as `10.0.0.0/8 dev eth0`, come from the same moment: adding an address creates a route for its prefix, unless you add it with `noprefixroute` (ip-address(8)).

**Who owns an address: the interface or the host?** You might expect a packet for the address on one interface to be refused if it comes in on another. The standard for Internet hosts leaves that open. It describes two views. In the strong model, each interface behaves like a separate host, and the packet may be dropped. In the weak model, an address belongs to the whole machine. The authors took no side, since each view "seems to have a place" ([RFC 1122 §3.3.4.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.4.2)).

Linux leans to the second view. Explaining why it answers ARP requests with addresses from other interfaces by default, the kernel documentation says that IP addresses are "owned by the complete host on Linux, not by particular interfaces" ([ip-sysctl, arp_filter](https://docs.kernel.org/networking/ip-sysctl.html)). One local table for the whole host fits that view. It is forgiving, and it is also why an address can answer on a cable you didn't expect. Don't count on "it's only configured on the inside interface" as protection; that is a firewall's job.

```show
title: "First question: is it for me?"
text: Rule 0 reads the local table before any other table, for every packet.
simplifies: "Part of LARTC's local table for the same router. The lookups are worked by hand from ip-route(8)'s route types; 192.0.2.1 stands for any Internet address."
scene:
  type: table
  from: "LARTC HOWTO §4.1, ip route list table local; ip-route(8) route types"
tables:
  "table local":
    columns: [type, destination, dev, scope]
    rows:
      - ["local 10.0.0.1", "10.0.0.1", eth0, host]
      - ["broadcast 10.0.0.0", "10.0.0.0", eth0, link]
      - ["broadcast 10.255.255.255", "10.255.255.255", eth0, link]
      - ["local 127.0.0.0/8", "127.0.0.0/8", lo, host]
simulate:
  - caption: "A packet arrives for 10.0.0.1. Rule 0 reads the local table, and the local route matches: the packet is delivered to this host's own programs. Table main is never read."
    mark: {"table local": {"local 10.0.0.1": ok}}
  - caption: "A packet for 10.255.255.255 matches a broadcast route: it is for every host on eth0's network, this one included."
    mark: {"table local": {"local 10.0.0.1": null, "broadcast 10.255.255.255": ok}}
  - caption: "A packet for 192.0.2.1 matches nothing here. The lookup in this table fails, so the kernel moves on to the next rule, and in the end to table main."
    mark: {"table local": {"broadcast 10.255.255.255": null}}
```

```quiz
question: "Someone adds a route to main that sends 10.0.0.1/32 via another router. A packet arrives for 10.0.0.1, which is the host's own eth0 address. Where does it go?"
choices:
  - text: "It is delivered locally, because rule 0 reads the local table before main"
    correct: true
    why: "The kernel's local route for its own address is found first; table main is never consulted for this packet."
  - text: "It is forwarded to the other router, because /32 is the longest prefix"
    why: "Longest match decides within a table. Rules decide which table is read first, and the local table comes first."
  - text: "It is dropped, because two routes conflict"
    why: "Routes in different tables don't conflict; the first table with a match answers."
```

## Asking the kernel: `ip route get` and the source address

**The plain idea.** Reading a table and working out the answer is error-prone, especially once there are several tables. `ip route get` asks the kernel directly: "if I sent a packet to this address now, which way would it go?" It sends nothing; it runs the same lookup a real packet would.

ip-route(8) says it "gets a single route to a destination and prints its contents exactly as the kernel sees it", and that this "is not equivalent to ip route show": it resolves the route rather than listing a table. Here is the answer from `h1` in `basics-linux-network-commands`:

```text
ip route get 192.168.2.10
```

- `get` asks for one route; `192.168.2.10` is the destination to look up.

```text
192.168.2.10 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0 
    cache 
```

- `192.168.2.10`: the destination asked about.
- `via 192.168.1.1 dev eth1`: the next hop and interface of the route that won, here `default`.
- `src 192.168.1.10`: the source address the kernel would put on the packet.
- `uid 0`: the user the lookup was made for, root. Rules can match users with `uidrange` (ip-rule(8)).
- `cache`: this is the resolved entry, not a table line. Add `fibmatch` to print the matching table route itself (ip-route(8)).

Three options turn it into a "what if": `from ADDRESS` sets the source address, `iif NAME` pretends the packet arrived on that interface, so you see a forwarding or receiving decision, and `oif NAME` forces the output interface (ip-route(8)). Because rules can match the source, `ip route get 192.0.2.1 from 10.0.0.10` can give a different answer than the same command without `from`.

```show
title: Reading one ip route get answer
text: Each field of the kernel's answer is one part of the decision.
simplifies: "One lookup on h1 in basics-linux-network-commands, read field by field; the meanings come from ip-route(8) and ip-rule(8)."
scene:
  type: table
  from: "basics-linux-network-commands on h1, ip route get 192.168.2.10 (README run); ip-route(8)"
tables:
  "ip route get 192.168.2.10":
    columns: [field, value, means]
    rows:
      - [destination, "192.168.2.10", "the address asked about"]
      - [via, "192.168.1.1", "next hop: router on the link"]
      - [dev, eth1, "interface it leaves on"]
      - [src, "192.168.1.10", "source address on the packet"]
      - [uid, "0", "user the lookup was for (root)"]
simulate:
  - caption: "h1 asks about 192.168.2.10. No route in main is more specific than default, so default answers."
    mark: {"ip route get 192.168.2.10": {destination: info}}
  - caption: "The packet goes to the router 192.168.1.1, out of eth1."
    mark: {"ip route get 192.168.2.10": {destination: null, via: ok, dev: ok}}
  - caption: "And it carries h1's eth1 address as its source, so the reply comes back to eth1. Every part of the route sentence is filled in."
    mark: {"ip route get 192.168.2.10": {via: null, dev: null, src: ok}}
```

**Which source address?** A host with several addresses must pick one for each new connection. If the chosen route has a `src`, that is "the source address to prefer" (ip-route(8)), and the kernel's own prefix routes carry the interface's address there, as in the output above. Otherwise the kernel picks one of its addresses itself, and `ip route get` shows you which.

Why does it matter so much? The source address is where the answer will be sent. Pick one the other side can't reach, or that its firewall doesn't expect, and the conversation is over before it starts. That is also why a reply is a special case: it should come from the very address the request was sent to ([RFC 1122 §3.3.4.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.4.2)). A caller who dials one number doesn't trust an answer from another.

With Internet Protocol version 6 (IPv6) the choice comes up all the time, because an interface often has several addresses: a link-local one, a global one, perhaps a temporary one for privacy. If each system chose in its own way, nobody could predict what a host would do.

So RFC 6724's authors wanted one default that all systems share, which administrators can "reason about and predict" ([RFC 6724 §1](https://www.rfc-editor.org/rfc/rfc6724.html#section-1)). RFC 6724 §5 sets the order of preference. Among the addresses on the candidate list (normally those on the outgoing interface, §4), a host:

1. prefers the destination itself, if it is one of its own addresses (rule 1);
2. prefers an address of the right scope, so a global destination gets a global source (rule 2);
3. avoids deprecated addresses, ones whose preferred lifetime has run out (rule 3);
4. prefers an address on the outgoing interface (rule 5), and one in a prefix the next hop advertised (rule 5.5);
5. prefers a matching label from a policy table, and temporary privacy addresses over public ones (rules 6 and 7);
6. and last, the address that shares the longest prefix with the destination (rule 8).

The rules work like a knockout: each one is only asked if the ones before it ended in a tie. In the lesson's own reading, scope comes early because getting it wrong can stop two hosts from talking at all. Preferring temporary addresses is a judgment call, and the RFC says so. It protects privacy, but some applications fail when an address is short-lived or has no proper name, so a system may turn that rule around ([RFC 6724 §5](https://www.rfc-editor.org/rfc/rfc6724.html#section-5)).

<details class="deeper"><summary>Going deeper: the policy table and home addresses</summary>

Rule 4, "prefer home addresses", is for Mobile IPv6, where a host has a fixed home address and a temporary care-of address. Rule 6 uses the policy table of RFC 6724 §2.1, which gives each prefix a label: by default `::1/128` gets label 0, `::/0` label 1 and `fc00::/7`, the unique local range, label 13. A source with the same label as the destination is preferred, so a unique local destination tends to get a unique local source. The same table's precedence values order *destination* addresses when a name has several (§6).

</details>

```quiz
question: "A server has 192.0.2.10 and 198.51.100.10 on the same interface, and clients see the wrong one as the source of its outgoing connections. Where would you look first?"
choices:
  - text: "At the src of the route ip route get chooses for a client's address"
    correct: true
    why: "When the chosen route has a src, the kernel prefers it; ip route get prints both the route and the source it would use."
  - text: "At the reverse path filter settings"
    why: "rp_filter checks arriving packets; it doesn't choose the source of packets the host sends."
  - text: "At the order of the addresses in the local table"
    why: "The local table says which addresses are the host's; it doesn't choose between them for outgoing packets."
```

## Several tables, and rules that pick one

**The plain idea.** One table can only look at the destination. Sometimes the right way out depends on something else, most often the **source address**: replies from the address you got from provider A should leave through provider A. Linux solves this with several tables and a list of rules. Each rule says "packets like this read that table."

It is like a mail room with a sorting list on the wall: "mail from the sales department goes in the courier bin; everything else goes in the post." The analogy stops at a missing bin: when a table has no route for the packet, the kernel doesn't give up, it reads the next rule.

**Why not one bigger table?** Classic Internet routing looks at the destination and nothing else. That keeps every decision simple and works well while there is one sensible way out. It fails as soon as two packets to the same place should take different paths.

The host standard of 1989 already saw this coming. In its strong model, the route depends on the source address too, and a host needs a default gateway for each of its addresses ([RFC 1122 §3.3.4.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.4.2)).

Linux keeps each table simple, with the longest prefix winning as always, and puts the extra conditions in a separate list in front. The benefit is that ordinary hosts never notice: their traffic falls straight through to the main table. The cost, in this lesson's view, is that the configuration now lives in two places that must agree. A rule without its table, or a table without its rule, gives no error message. It just does nothing.

ip-rule(8) calls this **policy routing**. The rules form the routing policy database, read "in order of increasing number": a lower number is read first. Each rule has a **selector**, such as `from` (source prefix), `to` (destination prefix), `iif` (incoming interface), `fwmark` (a mark the firewall set) or `uidrange`, and an action, usually "look up this table". A fresh system has three rules:

```text
ip rule show
```

- `rule show` lists the RPDB, one rule per line, with its priority first (ip-rule(8)).

The LARTC HOWTO (§4.1) prints the starting list:

```text
0:	from all lookup local
32766:	from all lookup main
32767:	from all lookup default
```

| Priority | Table | ip-rule(8) says |
|---|---|---|
| `0` | `local` (255) | "high priority control routes for local and broadcast addresses" |
| `32766` | `main` (254) | "the normal routing table containing all non-policy routes" |
| `32767` | `default` (253) | "empty", "reserved for some post-processing" |

**When a lookup finds nothing.** If the action succeeds, the lookup ends with a route. Otherwise "the RPDB program continues with the next rule" (ip-rule(8)). A table with no matching route is not an error, it is a pass. A `throw` route forces the same: lookup in that table "is terminated pretending that no route was found" (ip-route(8)).

**The classic example.** LARTC §4.1 shares a home router between housemates. John only browses the web and pays less, so his PC, `10.0.0.10`, goes out of the slow modem `ppp2`. Three commands set it up, run as root:

```text
echo 200 John >> /etc/iproute2/rt_tables
ip rule add from 10.0.0.10 table John
ip route add default via 195.96.98.253 dev ppp2 table John
```

- `echo 200 John >> /etc/iproute2/rt_tables` gives table number 200 the name `John`. ip-route(8) reads table names from `/usr/lib/iproute2/rt_tables` or from `/etc/iproute2/rt_tables`, which "has precedence if exists". The number is what the kernel stores; the name is only for people.
- `ip rule add` inserts a rule; `from 10.0.0.10` is the selector, the source address; `table John` is the action, read table 200.
- `ip route add default via 195.96.98.253 dev ppp2` adds a default route, and `table John` puts it in table 200 instead of `main`.

`ip rule ls` then shows the new rule at `32765`, just before `main`. The command named no priority, and the kernel chose one. ip-rule(8) recommends that "each rule should have an explicitly set unique priority value", so in your own setups write `priority 100` or similar.

```show
title: The rules walked for John's packet
text: The kernel tries the rules from the lowest number up, until a table gives a route.
simplifies: "LARTC's rule list and John's table. 192.0.2.1 stands for any Internet address; the walk follows ip-rule(8)."
scene:
  type: table
  from: "LARTC HOWTO §4.1, ip rule ls and table John; ip-rule(8); RFC 5737 for 192.0.2.1"
tables:
  "ip rule ls":
    columns: [priority, selector, action]
    rows:
      - ["0", from all, lookup local]
      - ["32765", from 10.0.0.10, lookup John]
      - ["32766", from all, lookup main]
      - ["32767", from all, lookup default]
  "table John (200)":
    columns: [destination, via, dev]
    rows:
      - [default, "195.96.98.253", ppp2]
  "packet":
    columns: [field, value]
    rows:
      - [source, "10.0.0.10"]
      - [destination, "192.0.2.1"]
simulate:
  - caption: "John's PC sends a packet from 10.0.0.10 to 192.0.2.1. Rule 0 matches every packet and reads the local table. 192.0.2.1 is not one of the router's own addresses, so there is no route: on to the next rule."
    mark: {"ip rule ls": {"0": warn}}
  - caption: "Rule 32765 matches: the source is 10.0.0.10. Table John has a default route, via 195.96.98.253 on ppp2. A route is found, so the walk stops here."
    mark: {"ip rule ls": {"0": muted, "32765": ok}, "table John (200)": {default: ok}}
  - caption: "Rules 32766 and 32767 are never read for this packet. The main table's default route, via the fast modem, plays no part."
    mark: {"ip rule ls": {"32766": muted, "32767": muted}}
  - caption: "A housemate's PC sends from another LAN address. Rule 32765 doesn't match its source, so rule 32766 reads main: default via 212.64.94.1 on ppp0. John's traffic takes the slow link and everyone else's the fast one."
    tables: {"packet": {set: [[source, "another 10.0.0.0/8 PC"]]}}
    mark: {"ip rule ls": {"0": muted, "32765": muted, "32766": ok, "32767": null}, "table John (200)": {default: muted}}
```

**Two uplinks on one server.** LARTC §4.2, "Routing for multiple uplinks/providers", applies the same idea to a host with an address from each provider. Its goal is that "answers to traffic coming in on a particular interface get answered from that interface". It builds one table per provider, each with the provider's network and a default route through that provider, plus one rule per address:

```text
ip route add $P1_NET dev $IF1 src $IP1 table T1
ip route add default via $P1 table T1
ip rule add from $IP1 table T1
```

- `$IF1`, `$IP1`, `$P1` and `$P1_NET` are the HOWTO's names for the first provider's interface, the host's address on it, the provider's gateway and the provider's network.
- The first line puts the provider's network in table `T1`, with `src $IP1` so the host uses the right address there.
- The second gives table `T1` its own default route through provider 1.
- The rule sends everything with source `$IP1` to table `T1`.

The same three lines with `2` instead of `1` set up the second provider, and `main` keeps one default route for new outgoing connections. A management network works the same way: a rule `from` the management address, and a table whose default route points at the management router.

This is more than politeness toward your providers. A provider may drop packets whose source address isn't one it gave you, as the next section explains. So RFC 3704 lists exactly this as a remedy for smaller networks with several providers: send traffic from a provider's addresses only to that provider ([RFC 3704 §4.3](https://www.rfc-editor.org/rfc/rfc3704.html#section-4.3)). It calls the procedure uncomplicated, but says that it needs careful planning.

The same idea, run for real in a throwaway PYITE lab container: a second address on a dummy interface, a table of its own, and one rule.

```show
title: One source rule, tried for real
text: Step through a source rule in a throwaway lab container. The second "uplink" is a dummy interface, so nothing is sent; ip route get only asks the kernel which way it would go.
simplifies: "A dummy interface stands in for a second provider, and table 100 is used by number, not by a name in rt_tables. The address ranges are documentation ranges (RFC 5737)."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm --cap-add NET_ADMIN pyite/linux:latest, VM kernel 6.8.0-155-generic"
simulate:
  - caption: "The container starts with the three rules every system has: local, main, default. Its main table has one default route, via 172.17.0.1 on eth0."
    run:
      cmd: ip rule; ip route show table main
      out: |
        0:	from all lookup local
        32766:	from all lookup main
        32767:	from all lookup default
        default via 172.17.0.1 dev eth0
        172.17.0.0/16 dev eth0 proto kernel scope link src 172.17.0.2
      hl: {"default via 172.17.0.1 dev eth0": info}
  - caption: "A second address, 198.51.100.2, sits on dummy1. It gets a table of its own, 100, holding one default route via 198.51.100.1."
    run:
      cmd: ip route add default via 198.51.100.1 dev dummy1 table 100
      out: ""
  - caption: "A rule at priority 1000 says: from that address, read table 100. It sits before main."
    run:
      cmd: ip rule add from 198.51.100.2 lookup 100 priority 1000; ip rule
      out: |
        0:	from all lookup local
        1000:	from 198.51.100.2 lookup 100
        32766:	from all lookup main
        32767:	from all lookup default
      hl: {"1000:	from 198.51.100.2 lookup 100": ok}
  - caption: "A packet with no source given matches no rule before main, so it leaves by eth0, from 172.17.0.2."
    run:
      cmd: ip route get 203.0.113.5
      out: "203.0.113.5 via 172.17.0.1 dev eth0 src 172.17.0.2 uid 0"
      hl: {"via 172.17.0.1 dev eth0": info}
  - caption: "The same destination from 198.51.100.2 matches rule 1000 and reads table 100: via 198.51.100.1 on dummy1. The answer even names the table. One rule, and replies from each address leave by their own uplink."
    run:
      cmd: ip route get 203.0.113.5 from 198.51.100.2
      out: "203.0.113.5 from 198.51.100.2 via 198.51.100.1 dev dummy1 table 100 uid 0"
      hl: {"dev dummy1 table 100": ok}
```

```quiz
question: "You add ip rule add from 203.0.113.5 table 100 priority 100, but forget to put any route in table 100. What happens to a reply from 203.0.113.5?"
choices:
  - text: "It falls through to the next rules and is routed by main, as if the rule weren't there"
    correct: true
    why: "A lookup that finds no route makes the kernel continue with the next rule; main then answers with its own default route."
  - text: "It is dropped with no route to host"
    why: "An empty table isn't a failure in the RPDB; only an unreachable or prohibit route or rule would refuse the packet."
  - text: "It is sent out of the interface that holds 203.0.113.5"
    why: "Nothing ties a source address to an interface unless a route in the table read says so."
```

## Reverse path filtering

**The plain idea.** A forged packet claims a source address it doesn't own. One cheap test catches many of them: if I replied to this source, would my reply leave by the interface this packet came in on? If not, the packet came from somewhere it shouldn't have.

It is like a building's front desk that turns away a delivery claiming to come from the office next door, because that office uses the side entrance. The analogy stops when the office really does send some things through the front: then the desk turns away genuine deliveries too. That is asymmetric routing.

**The problem it answers.** Attackers forge source addresses to flood servers with connection requests, the TCP SYN flooding problem. An innocent network whose address was borrowed can get the blame, because a victim might block everything from it. The remedy is for networks to check source addresses at the edge, where it is still clear which ones are legitimate. The filter does nothing against a flood from real addresses, but it does make the sender traceable ([RFC 2827](https://www.rfc-editor.org/rfc/rfc2827.html)).

<details class="deeper"><summary>Going deeper: who proposed ingress filtering</summary>

Around 2000, attackers forged source addresses to flood servers with connection requests. P. Ferguson and D. Senie proposed that networks check source addresses at the edge. They were open about the limit: the filter does nothing against a flood from real addresses ([RFC 2827](https://www.rfc-editor.org/rfc/rfc2827.html)).

</details>

RFC 3704 describes strict reverse path forwarding as an access list that is dynamic, which avoids maintaining the same information twice. That is the attraction of the reverse path check ([RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)).

RFC 3704 (Best Current Practice 84) describes this ingress filter for networks with several providers. In **strict** mode (§2.2) the source address is looked up in the Forwarding Information Base (FIB), the kernel's forwarding table, and the packet passes only if it "is received on the interface which would be used to forward the traffic to the source".

The RFC warns that this works only where routing is symmetrical. **Loose** mode (§2.4) "checks only for the existence of a route", not where it points.

Linux implements both in the sysctl `rp_filter`, one value per interface (ip-sysctl):

| Value | Mode | What the kernel checks |
|---|---|---|
| `0` | off | "No source validation." |
| `1` | strict | the packet arrived on "the best reverse path" to its source |
| `2` | loose | the source address is "reachable via any interface" |

The kernel documentation adds two things that matter in practice. The check uses "the max value from conf/{all,interface}/rp_filter", so setting `all` to 2 makes every interface at least loose. And while RFC 3704 recommends strict mode against spoofing, "if using asymmetric routing or other complicated routing, then loose mode is recommended."

The kernel's own default is 0, "but some distributions enable it": systemd ships `/usr/lib/sysctl.d/50-default.conf`, which sets `net.ipv4.conf.default.rp_filter = 2` and the same for every interface.

**What loose mode gives up.** Loose mode no longer asks where a packet came from, only whether its source exists somewhere. RFC 3704 says plainly that this loses the direction of the test, and that a default route can cancel the check completely where an implementation doesn't look at where that route points ([RFC 3704 §2.4](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.4)).

So on a typical host with a default route, expect little protection from it. The stronger choice for a server with two uplinks is to make the routing symmetrical with source rules, and then use strict mode. Loose mode is the fallback when you can't.

You read and set the values with `sysctl`, on any Linux machine:

```text
sysctl net.ipv4.conf.all.rp_filter net.ipv4.conf.eth0.rp_filter
sysctl -w net.ipv4.conf.eth0.log_martians=1
```

- `sysctl` "configure[s] kernel parameters at runtime"; each name is a file under `/proc/sys/`, with dots for slashes (sysctl(8)).
- `net.ipv4.conf.all.rp_filter` is the value for all interfaces, and `net.ipv4.conf.eth0.rp_filter` the one for `eth0`; the higher of the two applies.
- `-w` writes a value. `log_martians=1` makes the kernel "log packets with impossible addresses to kernel log" (ip-sysctl). LARTC §13.1 points to it as the way to see what the filter drops. A `-w` change is lost at reboot; put the setting in a file under `/etc/sysctl.d/` to keep it.

The card uses the two interfaces of netplan's source-routing example: `ens3` with `192.168.3.30`, and `ens5` with `192.168.5.24` and the host's default route via `192.168.5.1`. A client at `192.0.2.10` connects to the `ens3` address, and the host has no source rules yet.

```show
title: An asymmetric reply meets a strict filter
text: The request comes in on ens3, the reply follows the main table out of ens5, and a strict check on the far side drops it.
simplifies: "Interfaces and addresses from netplan's source-routing example; the client address is from the documentation range. The drop shows what a strict check does; whether router 192.168.5.1 runs one is up to its operator."
scene:
  type: ladder
  from: "netplan.io source-routing example; ip-sysctl rp_filter; RFC 3704 §2.2; RFC 5737"
  parties: [{client: "client 192.0.2.10"}, {r3: "router 192.168.3.1"}, {ens3: "host ens3"}, {ens5: "host ens5"}, {r5: "router 192.168.5.1"}]
simulate:
  - caption: "The client opens a connection to 192.168.3.30, the host's address on ens3. Its first packet reaches the router 192.168.3.1."
    send: [{from: client, to: r3, label: "to 192.168.3.30"}]
  - caption: "The router delivers it to ens3. The host runs loose mode, systemd's default: the source 192.0.2.10 is reachable through the default route, so the packet is accepted. In strict mode the host itself would drop it here, as its best way back is ens5."
    send: [{from: r3, to: ens3, label: "from 192.0.2.10"}]
    mark: {ens3: {text: "loose: accepted", tone: ok}}
  - caption: "The reply goes to 192.0.2.10. The only matching route in main is default via 192.168.5.1 dev ens5, so the reply leaves by ens5, still with source 192.168.3.30."
    mark: {ens3: null, ens5: {text: "default route", tone: warn}}
  - caption: "On the far side, the reply arrives with a source from the other provider's network. A strict check (RFC 3704 §2.2) sees that the way back to 192.168.3.30 is not this interface, and drops it. The client never gets an answer."
    send: [{from: ens5, to: r5, label: "from 192.168.3.30", drop: "strict: wrong interface"}]
    mark: {r5: {text: "strict check", tone: bad}}
  - caption: "The fix is on the host: a rule from 192.168.3.0/24 to a table whose default route is via 192.168.3.1. Now the reply leaves by ens3, the way the request came in, and reaches the client."
    send: [{from: ens3, to: r3, label: "from 192.168.3.30"}, {from: r3, to: client, label: "reply"}]
    mark: {ens5: null, r5: null, ens3: {text: "rule: table 101", tone: ok}}
```

```quiz
question: "A host's second interface receives traffic, but the kernel drops it on arrival. rp_filter is 1 on that interface and 0 under all. What change matches the kernel documentation's advice for this host?"
choices:
  - text: "Set rp_filter to 2 (loose) on that interface, or route the replies back the same way with a source rule"
    correct: true
    why: "Strict mode needs the best way back to be the arrival interface; loose mode only needs a route to the source, which the kernel docs recommend for asymmetric routing."
  - text: "Set all to 0, since the lower value wins"
    why: "The higher of all and the interface's value applies, so the interface's 1 still holds."
  - text: "Turn on log_martians, which stops the drops"
    why: "log_martians only writes the drops to the kernel log; it changes no decision."
```

## Tables and rules in the network managers

**The plain idea.** Everything above, typed with `ip`, is gone at the next reboot, as `hostnet-primer` explains. To keep tables and rules, you write them into the network manager's configuration, and it adds them each time the interface comes up. Each of the three managers has a place for a route's table and for a list of rules.

**netplan** (Ubuntu Server, `hostnet-config-netplan-networkd`). A route takes `table:`, "the table number to use for the route", and an interface takes a `routing-policy:` list with `from`, `to`, `table`, `priority` and `mark`. netplan says "specifying an explicit, unique, priority for each routing policy rule is strongly recommended", and it "is mandatory on the NetworkManager back-end." Its how-to "How to configure source routing" has this shape; here table 101 also gets its own default route:

```yaml
network:
  version: 2
  renderer: networkd
  ethernets:
    ens3:
      addresses: [192.168.3.30/24]
      routes:
        - to: default
          via: 192.168.3.1
          table: 101
      routing-policy:
        - from: 192.168.3.0/24
          table: 101
          priority: 100
```

- `routes` → `to: default`, `via: 192.168.3.1`, `table: 101`: a default route through `ens3`'s router, in table 101 instead of `main`.
- `routing-policy` → `from: 192.168.3.0/24`, `table: 101`, `priority: 100`: the rule that sends packets with an `ens3` source to table 101.

**systemd-networkd**. netplan writes the same into `.network` files. systemd.network(5) gives a `[Route]` section a `Table=` key, which "defaults to main" for normal routes, and adds a `[RoutingPolicyRule]` section with `From=`, `To=`, `Table=`, `Priority=`, `IncomingInterface=`, `FirewallMark=` and `Family=`. If `Priority=` is unset, "the kernel picks a value". Table names can be defined with `RouteTable=` in networkd.conf(5).

**NetworkManager** (`hostnet-config-networkmanager`). A connection profile has `ipv4.routing-rules`, a list "based on ip rule add syntax", such as `priority 5 from 192.167.4.0/24 table 45`. Unlike `ip rule`, each rule needs a fixed priority, and tables are numbers only. A route in `ipv4.routes` takes a `table=` attribute. `ipv4.route-table` sets the table for all of a profile's routes. NetworkManager also "will not delete any extraneous routes from tables except the main table", so routes you added by hand to table 101 stay until you remove them.

```show
title: One rule and one table, three ways
text: The same source rule and table route, as each manager spells them.
simplifies: "Key names only, from each project's reference; a full file needs the interface's addresses too."
scene:
  type: table
  from: "netplan YAML reference; systemd.network(5); nm-settings-nmcli(5) ipv4.routing-rules"
tables:
  "where it goes":
    columns: [setting, netplan, systemd-networkd, NetworkManager]
    rows:
      - [route's table, "routes: table:", "[Route] Table=", "ipv4.routes table="]
      - [rule list, "routing-policy:", "[RoutingPolicyRule]", ipv4.routing-rules]
      - [rule's source, "from:", "From=", "from"]
      - [rule's table, "table:", "Table=", "table (number)"]
      - [rule's priority, "priority:", "Priority=", "priority (required)"]
simulate:
  - caption: "The route first: each manager has a table key on a route, so the default route via 192.168.3.1 lands in table 101 and not in main."
    mark: {"where it goes": {"route's table": ok}}
  - caption: "Then the rule, in a list of its own: from 192.168.3.0/24, read table 101."
    mark: {"where it goes": {"route's table": null, "rule list": ok, "rule's source": ok, "rule's table": ok}}
  - caption: "Give every rule its own priority. NetworkManager refuses a rule without one, and the others leave the choice to the kernel. With both pieces in the files, the rule and the table come back at every boot."
    mark: {"where it goes": {"rule list": null, "rule's source": null, "rule's table": null, "rule's priority": warn}}
```

**VRF devices, in brief.** When whole sets of interfaces need separate routing, not just one source address, Linux has the VRF device. The kernel's VRF document says it, "combined with ip rules", creates "virtual routing and forwarding domains".

You create one tied to a table, `ip link add vrf-blue type vrf table 10`, and enslave interfaces to it, `ip link set dev eth1 master vrf-blue`. Their connected routes move into table 10, and the kernel adds an `l3mdev` rule at priority 1000 that sends their traffic there.

A program must bind its socket to the VRF device to use it. You build one in `hostnet-linux-namespaces`; `routing-vrf-lite` shows the router's view.

Why a device, when rules and tables could do the same? The kernel document's example is a host with several tenants, each with its own routes and at least its own default gateway. A device gives the whole group one handle: programs can bind to it, and firewall rules or a packet capture can be applied to it.

It also separates only the routing layer. Tools that work on the link below it, such as those for the Link Layer Discovery Protocol (LLDP), carry on as before and don't need a copy per tenant.

One gap to remember when you troubleshoot is that packets the host merely forwards don't pass through the device, so a capture there won't show them ([Virtual Routing and Forwarding](https://docs.kernel.org/networking/vrf.html)).

```quiz
question: "After a reboot, a server's source rule is back but replies from its second address still leave by the first interface. ip route show table 101 prints nothing. What is the likely cause?"
choices:
  - text: "The configuration has the rule but not the route in table 101, so the lookup falls through to main"
    correct: true
    why: "The rule matches, finds an empty table, and the kernel continues to main, whose default route uses the first interface."
  - text: "The rule's priority is too high, so main is read first"
    why: "Then ip rule show would list the rule after 32766; the empty table explains the symptom on its own."
  - text: "NetworkManager deleted table 101 because it only keeps main"
    why: "NetworkManager doesn't delete routes outside main; an empty table points at missing configuration."
```

## What goes wrong and how you'd see it

**The plain idea.** Routing faults on a host rarely announce themselves. A ping to the wrong place still works, and a connection that fails just times out. The way in is always the same: ask the kernel what it would do with `ip route get`, then compare that with what you meant.

| Symptom | Likely cause | How you'd see it |
|---|---|---|
| Clients reach the second address, but connections hang | replies leave by the main table's default route, out of the other interface | `ip route get CLIENT from SECOND_ADDRESS` names the wrong `dev`; a capture shows the reply on the other interface |
| Packets on one interface never reach the program | strict `rp_filter` drops them, because the way back is another interface | `sysctl` shows `1`; with `log_martians=1` the kernel log records the drops |
| A source rule seems to do nothing | its table has no default route, so the lookup falls through to `main` | `ip route show table N` lacks `default`; `ip route get … from …` shows `main`'s route |
| A rule works until a reboot | it was added with `ip`, not in the manager's files | `ip rule show` after a reboot lacks it |
| Two rules interfere | both added without a priority, in an unexpected order | `ip rule show` lists them in an order you didn't intend |

**A worked case.** A server answers on its first address, but not on the second one, which a new provider gave it. Work through these questions in order:

1. `ip rule show`: is there a rule `from` the second address?
2. `ip route show table N` for that rule's table: does it hold a default route through the second provider's router?
3. `ip route get CLIENT from SECOND_ADDRESS`: does the answer name the second interface?
4. If all three are right and packets still vanish on arrival, read `rp_filter` for that interface and for `all`, and turn on `log_martians` for a short while to see the drops.

`hostnet-troubleshooting` trains this same order, from the user's symptom to the cause.

**The rule of thumb.** For every rule `from` an address, make sure its table can answer every destination, usually with a default route. And for every interface that can receive traffic whose replies leave elsewhere, use loose mode, or route the replies back the way the requests came.

```quiz
question: "ip route get 192.0.2.10 from 192.168.3.30 answers via 192.168.5.1 dev ens5. What does that tell you?"
choices:
  - text: "No rule sends source 192.168.3.30 to a table with a route for 192.0.2.10, so main answered"
    correct: true
    why: "With from, the lookup runs the rules for that source; ending in main's default route means no earlier table had a match."
  - text: "rp_filter has dropped the request"
    why: "ip route get makes a routing decision for a packet you would send; it says nothing about filters on arrival."
  - text: "The route is cached and the new rule needs a reboot"
    why: "ip route get resolves the route now, with the current rules; a reboot would only lose rules added by hand."
```

## Summary

- A routing decision has three parts: the interface to send on, the next hop if the destination isn't on that link, and the source address to use.
- Within one table the longest matching prefix wins. The metric only decides between routes with the same prefix.
- The kernel fills the local table with the host's own addresses, and rule 0 reads it first, so packets for the host are delivered locally whatever the main table says.
- The command ip route get runs the kernel's own lookup and prints the answer. Adding a source address shows what a source rule changes.
- Rules are read from the lowest number up, and each one points at a table. If that table has no matching route, the kernel goes on to the next rule.
- A server with two uplinks needs one table and one source rule per address, so that each reply leaves by the interface its request came in on.
- Strict reverse path filtering drops packets that arrive on an interface the reply would not use, so it fails where routing is asymmetric. Loose mode only asks for some route to the source, and protects less.
- Tables and rules typed by hand are gone after a reboot. The network manager's configuration has a place for both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route | One line of a routing table: for this range of destinations, send this way | Concepts for this lesson |
| Prefix | A range of addresses, written as an address and a length | Concepts for this lesson |
| Next hop | The router a packet is handed to when the destination isn't on the link | Concepts for this lesson |
| Metric | The number that decides between routes with the same prefix; lower wins | Longest prefix first, then metric |
| Local table | The table the kernel fills with the host's own and broadcast addresses | The routes the kernel adds itself: the local table |
| Routing policy database (RPDB) | The ordered list of rules that decides which table a packet reads | Several tables, and rules that pick one |
| Selector | The part of a rule that says which packets it applies to, such as a source prefix | Several tables, and rules that pick one |
| Strict mode | Accept a packet only on the interface a reply to its source would use | Reverse path filtering |
| Loose mode | Accept a packet if any route to its source exists | Reverse path filtering |
| Asymmetric routing | Replies take a different way than the requests they answer | Reverse path filtering |
| VRF device | A device tied to a routing table, which gives a group of interfaces separate routing | Tables and rules in the network managers |

## Check your understanding

1. A host has `10.0.0.0/8 dev eth0`, `10.1.0.0/16 via 10.0.0.254 dev eth0` and `default via 10.0.0.1 dev eth0`. How do you decide which route a packet for `10.1.200.7` takes, and how would you confirm it?

   <details class="deeper"><summary>Answer</summary>

   List the routes that contain the address: the `/16`, the `/8` and `default`. The longest prefix wins, so the packet goes via `10.0.0.254`. Metrics would only matter between routes with the same prefix. Confirm with `ip route get 10.1.200.7`, which runs the kernel's own lookup and prints the result.

   </details>

2. Why does the kernel read the local table before the main table, and what would break if it didn't?

   <details class="deeper"><summary>Answer</summary>

   Rule 0 reads the local table so that packets for the host's own addresses are delivered to it whatever the other tables say. If main came first, a route covering one of the host's addresses could send its own traffic away to another router.

   </details>

3. You add a rule `from` a second address to table 200, and replies still leave by the first interface. Which three things do you check, in which order?

   <details class="deeper"><summary>Answer</summary>

   `ip rule show`, to see that the rule is there with the priority you meant; `ip route show table 200`, to see that the table has a default route through the second router; and `ip route get CLIENT from SECOND_ADDRESS`, to see the kernel's actual answer. An empty table makes the lookup fall through to main.

   </details>

4. Why does strict reverse path filtering drop traffic on a host with two uplinks, and what are the two ways out?

   <details class="deeper"><summary>Answer</summary>

   Strict mode accepts a packet only if the best route back to its source leaves by the arrival interface. With one default route, the best way back to most of the Internet is one interface, so packets arriving on the other one fail. Either use loose mode, which only needs some route to the source, or add source rules and tables so the routing really is symmetrical.

   </details>

5. A colleague fixed a two-uplink server with `ip rule add` and `ip route add … table`. What do you ask them to do before the next maintenance reboot?

   <details class="deeper"><summary>Answer</summary>

   Write the rule and the table's routes into the network manager's configuration, with an explicit priority: `routing-policy` and `table:` in netplan, `[RoutingPolicyRule]` and `Table=` for systemd-networkd, or `ipv4.routing-rules` and `table=` in NetworkManager. Commands typed with `ip` change only the running kernel.

   </details>

## Where you'll see this

- `basics-linux-network-commands`: `ip route` and `ip route get` on a real host, the output this lesson reads.
- `hostnet-config-networkmanager`: connection profiles with routes and metrics that survive a restart.
- `hostnet-config-netplan-networkd`: routes in netplan files, rendered as systemd-networkd `[Route]` sections.
- `hostnet-config-bonds-bridges`: the host's address moves to a bridge, and its routes follow the interface.
- `hostnet-firewall-forwarding-nat`: the host forwards packets for others, and routing decides their way out.
- `hostnet-linux-namespaces`: build policy rules, an extra table and a VRF device by hand.
- `hostnet-troubleshooting`: tickets worked with `ip route get` and the host's own tools.
- `routing-primer` and `routing-static`: longest match and next hops on routers.
- `routing-pbr` and `routing-reading-isolation-tunnels-and-policy`: policy-based routing as a router does it.
- `routing-vrf-lite`: several routing tables in one router.

## Reference

- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): route types, tables main and local, `via`, `dev`, `protocol`, `scope` defaults, `src`, preference ("lower values are preferred"), `rt_tables` paths, `ip route get` and its `from`, `iif`, `oif`, `fibmatch`, `throw`, `nexthop` weights (Reading a route, Longest prefix, The local table, ip route get, Several tables)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): policy routing, the RPDB, rule order, selectors, the default rules 0, 32766 and 32767, continuing with the next rule, unique priorities, `uidrange` (Several tables, ip route get)
- [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html): address scopes, `noprefixroute` (The local table)
- [RFC 1812 §2.2.5.2](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.5.2): the longest matching prefix (Longest prefix)
- [RFC 6724 §2.1, §4, §5](https://www.rfc-editor.org/rfc/rfc6724.html): the IPv6 policy table, candidate source addresses, source address selection rules 1–8 (ip route get and the source address)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): TEST-NET-1, 192.0.2.0/24, the documentation range used for 192.0.2.1 and 192.0.2.10, and TEST-NET-3 for 203.0.113.5 (the cards and quizzes)
- [RFC 3704 §2.2, §2.4](https://www.rfc-editor.org/rfc/rfc3704.html): strict and loose reverse path forwarding, symmetrical routing (Reverse path filtering)
- [Linux kernel documentation, ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` values, the max of `all` and the interface, the loose-mode advice, default 0, `log_martians` (Reverse path filtering)
- [systemd, sysctl.d/50-default.conf](https://github.com/systemd/systemd/blob/main/sysctl.d/50-default.conf): `rp_filter = 2` as systemd's shipped default (Reverse path filtering)
- [sysctl(8)](https://man7.org/linux/man-pages/man8/sysctl.8.html): parameters under `/proc/sys`, `-w`, the `sysctl.d` directories (Reverse path filtering)
- [Linux Advanced Routing & Traffic Control HOWTO, chapter 4](https://lartc.org/howto/lartc.rpdb.html): §4.1 simple source policy routing, the local, main and rule list outputs, John's table; [§4.2 multiple uplinks](https://lartc.org/howto/lartc.rpdb.multiple-links.html): split access and load balancing (Longest prefix, The local table, Several tables)
- [LARTC HOWTO, chapter 13.1](https://lartc.org/howto/lartc.kernel.html#LARTC.KERNEL.RPF): reverse path filtering, asymmetric routing, `log_martians` to see the drops (Reverse path filtering)
- [netplan YAML configuration](https://netplan.readthedocs.io/en/stable/netplan-yaml/): `routes` with `table`, `routing-policy` with `from`, `table`, `priority` and `mark`; [netplan how-to: source routing](https://netplan.readthedocs.io/en/stable/examples/#how-to-configure-source-routing): the two-interface example (Reverse path filtering, The network managers)
- [systemd.network(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html): `[Route]` `Table=`, `[RoutingPolicyRule]` and its keys, unset `Priority=` (The network managers)
- [nm-settings-nmcli(5)](https://networkmanager.dev/docs/api/latest/nm-settings-nmcli.html): `ipv4.routing-rules`, `ipv4.route-table`, the `table=` route attribute, routes outside main kept (The network managers)
- [Linux kernel documentation, Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, enslaving, the `l3mdev` rule at 1000, `SO_BINDTODEVICE` (The network managers)
- [LARTC HOWTO, chapter 3](https://lartc.org/howto/lartc.iproute2.html): why iproute2 replaced the older tools (Introduction)
- [iproute2 CREDITS file](https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/tree/CREDITS), iproute2 source repository: Alexey Kuznetsov, original author of iproute2 (Introduction)
- V. Fuller, T. Li, ["Classless Inter-domain Routing (CIDR)"](https://www.rfc-editor.org/rfc/rfc4632.html), RFC 4632, August 2006: address classes, their problems and the reason for prefixes of any length (Longest prefix)
- [LC-trie implementation notes](https://docs.kernel.org/networking/fib_trie.html), Linux kernel documentation: how IPv4 routes are stored and searched (Longest prefix)
- J. Corbet, ["3.6 merge window part 1"](https://lwn.net/Articles/507651/), LWN.net, July 2012: the end of the IPv4 routing cache and David Miller's reasons (Longest prefix)
- [RFC 1122 §3.3.4.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.4.2), October 1989: hosts with several addresses, the strong and weak models, the source of a reply (The local table, ip route get, Several tables)
- P. Ferguson, D. Senie, ["Network Ingress Filtering"](https://www.rfc-editor.org/rfc/rfc2827.html), RFC 2827, May 2000: attacks with forged sources and what filtering can and can't do (Reverse path filtering and its Going deeper)
