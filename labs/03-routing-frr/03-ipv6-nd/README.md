# IPv6 addressing and neighbor discovery

## Before you start

- `routing-static-frr`: route tables, next hops and static routes.
- `basics-ipv4-addressing-frr`: prefixes and how Address Resolution Protocol (ARP) finds a Media Access Control (MAC) address. This lab is the Internet Protocol version 6 (IPv6) version of that story.

## Scenario

Your company is adding IPv6 to its two offices. The routers are cabled and the IPv6 protocol is
switched on, but nobody has typed a single IPv6 address on the link between them yet, and the
office hosts on each Local Area Network (LAN) have no address beyond the one every IPv6 interface makes for itself.

Both routers, `r1` in the west and `r2` in the east, run FRRouting (FRR). Your job: address the
`r1–r2` link, watch how two IPv6 neighbors find each other without ARP, and let each office's hosts build their own addresses from what their router announces.

| Node | Role | Addresses |
|---|---|---|
| `h1` | west office host | eth1: link-local only; gets `2001:db8:1::10/64` in Task 3 |
| `r1` | west router, FRR | eth3 `2001:db8:1::1/64` (west LAN), eth1 → r2: link-local only; `2001:db8:0:1::/127` in Task 1 |
| `r2` | east router, FRR | eth2 `2001:db8:2::1/64` (east LAN), eth1 → r1: link-local only; `2001:db8:0:1::1/127` in Task 1 |
| `h2` | east office host | eth1: link-local only; gets `2001:db8:2::10/64` in Task 2 |

The static routes between the offices are already in place: `r1` sends `2001:db8:2::/64` to
`2001:db8:0:1::1`, and `r2` sends `2001:db8:1::/64` to `2001:db8:0:1::`. They point at addresses
that don't exist yet, so they do nothing until Task 1.

## Concepts for this lab

If you want the full background on IPv6 addressing, Neighbor Discovery, and path Maximum Transmission Unit (MTU), read `routing-reading-ipv6-nd-and-mtu`. Everything you need for this lab is taught here.

### IPv6 address scopes and interface identifiers

An IPv6 address is 128 bits written as eight 16-bit hexadecimal groups separated by colons (Request for Comments (RFC) 4291). Leading zeros in each group are dropped, and one contiguous run of all-zero groups is compressed to `::` (RFC 5952). Unlike IPv4, every IPv6 interface simultaneously holds multiple addresses with different **scopes**:

- **Link-local (`fe80::/10`):** generated automatically on every IPv6-enabled interface before any configuration exists. Valid only on that single link; routers never forward link-local packets. Because every interface has an `fe80::` address, tools require a **zone identifier** (`%eth1`, RFC 4007) to specify which link to use.
- **Global unicast (`2000::/3`):** routable across networks; assigned statically, via Stateless Address Autoconfiguration (SLAAC), or via Dynamic Host Configuration Protocol version 6 (DHCPv6). Standard LANs always use a `/64` prefix so the lower 64 bits form the **Interface Identifier (IID)** — built via modified Extended Unique Identifier (EUI-64, RFC 4291 Appendix A) from the MAC address, or via opaque/random privacy algorithms (RFC 7217, RFC 8981).
- **Multicast (`ff00::/8`):** replaces broadcast entirely. Every IPv6 node joins `ff02::1` (all nodes on link), every router joins `ff02::2` (all routers on link), and every interface joins the **solicited-node multicast** group `ff02::1:ff00:0/104` plus the last 24 bits of each of its unicast addresses (mapped to Ethernet multicast `33:33:ff:xx:xx:xx`, RFC 2464 §7).

### Neighbor Discovery (ND) messages and options

IPv6 replaces IPv4 ARP, router discovery, and redirect with **Neighbor Discovery (ND)** (RFC 4861), carried inside Internet Control Message Protocol version 6 (ICMPv6, Next Header `58`). Every ND packet is sent with **Hop Limit = 255** and receivers silently discard any ND packet whose Hop Limit is not 255, preventing off-link attackers from forging neighbor messages.

| ICMPv6 Type | Message | Purpose and key fields |
|---|---|---|
| 133 | **Router Solicitation (RS)** | Host → `ff02::2`: asks routers to send an RA immediately instead of waiting for the periodic timer. |
| 134 | **Router Advertisement (RA)** | Router → `ff02::1` (or unicast to asker): carries Cur Hop Limit, `M` (Managed) and `O` (Other) flags, Router Lifetime (seconds; `0` means "not a default router"), Reachable/Retrans timers, and options such as Prefix Information (`L` On-link, `A` Autonomous, Valid/Preferred lifetimes) and Source Link-Layer Address (SLLA). |
| 135 | **Neighbor Solicitation (NS)** | Node → solicited-node multicast (or unicast for NUD): carries 128-bit Target Address and (when source ≠ `::`) SLLA option. Used for address resolution, Neighbor Unreachability Detection (NUD), and Duplicate Address Detection (DAD). |
| 136 | **Neighbor Advertisement (NA)** | Node → asker unicast (or `ff02::1` if unsolicited): carries Target Address, Target Link-Layer Address (TLLA) option, and three flags: **R** (sender is a router), **S** (solicited reply to an NS), and **O** (override existing cache entry). |

```figure
type: header
title: ICMPv6 Neighbor Advertisement (RFC 4861 §4.4); a Neighbor Solicitation (§4.3) has the same layout with Type 135 and all 32 bits after the checksum reserved
fields:
  - {name: Type, bits: 8, value: 136, about: "Message type 136: Neighbor Advertisement"}
  - {name: Code, bits: 8, value: 0, about: "Always 0"}
  - {name: Checksum, bits: 16, about: "Covers the ICMPv6 message and an IPv6 pseudo-header"}
  - {name: R, bits: 1, highlight: true, about: "Router flag: the sender is a router"}
  - {name: S, bits: 1, highlight: true, about: "Solicited flag: this answers a Neighbor Solicitation"}
  - {name: O, bits: 1, about: "Override flag: replace any cached link-layer address"}
  - {name: Reserved, short: Rsv, bits: 29, about: "Reserved, must be 0"}
  - {name: Target Address, short: Target, bits: 128, about: "For an advertisement, the address whose link-layer address is being given"}
  - {name: Options, bits: var, about: "Usually a Target Link-Layer Address option: type 2, length 1, then the 6-byte MAC"}
```
```figure
type: header
title: ICMPv6 Router Advertisement (RFC 4861 §4.2)
fields:
  - {name: Type, bits: 8, value: 134, about: "Message type 134: Router Advertisement"}
  - {name: Code, bits: 8, value: 0, about: "Always 0"}
  - {name: Checksum, bits: 16, about: "Covers the ICMPv6 message and an IPv6 pseudo-header"}
  - {name: Cur Hop Limit, short: Cur Hop, bits: 8, about: "Default Hop Limit hosts should put in outgoing packets (0 = unspecified)"}
  - {name: M, bits: 1, highlight: true, about: "Managed flag: get addresses from DHCPv6"}
  - {name: O, bits: 1, highlight: true, about: "Other flag: get other settings (such as DNS) from DHCPv6"}
  - {name: Reserved, short: Rsv, bits: 6, about: "Reserved, must be 0"}
  - {name: Router Lifetime, short: Lifetime, bits: 16, about: "Seconds this router may be used as a default gateway (0 = not a default router)"}
  - {name: Reachable Time, short: Reachable, bits: 32, about: "Milliseconds a neighbor is considered reachable after confirmation"}
  - {name: Retrans Timer, short: Retrans, bits: 32, about: "Milliseconds between Neighbor Solicitation retransmissions"}
  - {name: Options, bits: var, about: "Zero or more options: Source Link-Layer Address, MTU, Prefix Information"}
```

The Prefix Information option, which carries the prefix hosts use for Stateless Address Autoconfiguration (SLAAC), is one of those options:

```figure
type: header
title: Prefix Information option (RFC 4861 §4.6.2), carried inside a Router Advertisement
fields:
  - {name: Type, bits: 8, value: 3, about: "Option type 3: Prefix Information"}
  - {name: Length, bits: 8, value: 4, about: "Option size in 8-byte units (4 = 32 bytes)"}
  - {name: Prefix Length, short: Prefix Len, bits: 8, about: "How many leading bits of the prefix are meaningful (64 for SLAAC)"}
  - {name: L, bits: 1, about: "On-link flag: addresses in this prefix are reachable directly on this link"}
  - {name: A, bits: 1, about: "Autonomous flag: hosts may build their own address from this prefix (SLAAC)"}
  - {name: Reserved1, short: Rsv1, bits: 6, about: "Reserved, must be 0"}
  - {name: Valid Lifetime, short: Valid, bits: 32, about: "Seconds the prefix stays valid for on-link decisions"}
  - {name: Preferred Lifetime, short: Preferred, bits: 32, about: "Seconds addresses built from this prefix stay preferred"}
  - {name: Reserved2, short: Rsv2, bits: 32, about: "Reserved, must be 0"}
  - {name: Prefix, bits: 128, about: "The IPv6 prefix being advertised"}
```

### Neighbor Unreachability Detection (NUD)

Unlike ARP, which caches a MAC address passively until a timer expires, ND continuously tracks whether each neighbor is still reachable (RFC 4861 §7.3):

```mermaid
stateDiagram-v2
  [*] --> Incomplete: Neighbor Solicitation sent
  Incomplete --> Reachable: solicited NA received
  Reachable --> Stale: ReachableTime (~30 s) expires
  Stale --> Delay: packet sent to neighbor
  Delay --> Probe: 5 s passes with no upper-layer confirmation
  Probe --> Reachable: unicast NS answered by NA
  Probe --> [*]: 3 probes unanswered (entry deleted)
```


### SLAAC, DAD, and `/127` router links

In **SLAAC** (RFC 4862), a host learns a `/64` prefix from an RA with the `A` (Autonomous) flag set, appends its 64-bit IID, and sets the RA's source link-local address as its default gateway. Before activating any unicast address (link-local or global), the host runs **DAD** (RFC 4862 §5.4): the address enters `tentative` state and the host sends a Neighbor Solicitation (NS) with source `::` (the unspecified address) to the address's solicited-node multicast group. If no NA arrives within `RetransTimer` (default 1 s), the address becomes active; if an NA arrives, it is marked `dadfailed` and never used.

On point-to-point links between routers, RFC 6164 recommends `/127` prefixes (two addresses, one per end) instead of `/64`. Using a `/64` on a router link allows an off-link attacker to spray packets at millions of unused addresses in that `/64`, forcing the router to send Neighbor Solicitations and fill its neighbor cache (**Neighbor Cache Exhaustion**).

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `fe80::.../64 scope link` (`ip -6 addr`) | Auto-generated link-local address; valid only on this interface |
| `2001:db8:2::10/64 scope global dynamic` (`ip -6 addr`) | Global address built from an RA; `valid_lft` and `preferred_lft` count down and refresh on each RA |
| `dadfailed tentative` (`ip -6 addr`) | DAD received an NA claiming the address; kernel refuses to use it |
| `default via fe80::... proto ra` (`ip -6 route`) | Default route installed from an RA; next hop is the router's link-local address |
| `REACHABLE` / `STALE` (`ip -6 neigh`) | NUD state of the neighbor entry; FRR leaves neighbor resolution to the Linux kernel |
| `router` (`ip -6 neigh`) | Set because the neighbor's NA carried the `R` (Router) flag |
| `Autonomous address conf.: Yes` (`rdisc6`) | The RA Prefix Information Option has the `A` flag set (hosts may use SLAAC) |
| `Stateful address conf.` / `Stateful other conf.` (`rdisc6`) | The RA `M` (Managed DHCPv6) and `O` (Other DHCPv6 options) flags |

## Part 1 — Two addresses on every interface

### The idea

An IPv6 address is 128 bits, written as eight groups of four hex digits. Two shortcuts keep it
readable: leading zeros in a group are dropped, and one run of all-zero groups becomes `::`. So
`2001:0db8:0000:0001:0000:0000:0000:0001` is written `2001:db8:0:1::1`. The first 64 bits usually
name the network (the prefix); the last 64 name the interface.

The bigger change from IPv4 is that an IPv6 interface normally has **several** addresses at once,
each with a scope:

| Address | Example from this lab | Reaches | Where it comes from |
|---|---|---|---|
| link-local | `fe80::a8c1:abff:fe94:14f6` | only this link, never routed | the interface makes it itself, at boot |
| global | `2001:db8:2::10` | anywhere routes go | configured, or built from a router's announcement |
| multicast | `ff02::1` (everyone on this link) | a group of listeners | joined automatically |

Think of the link-local address as your name inside one room: everyone in the room can call it,
nobody outside ever hears it, and you have it the moment you walk in. That's why IPv6 protocols
that only talk to the next hop (routing protocols, router announcements, neighbor discovery) use
link-local addresses: they work before anyone has planned a single prefix.

### See it happen

**Predict:** nobody has configured an IPv6 address on `r1 eth1` or on `h2`. Will either have an
IPv6 address? Can `r1` ping anything on the `r1–r2` link?

```on:r1
show interface eth1
```

```bash on:r1
ping -6 -c2 ff02::1%eth1
```

```bash on:h2
ip -6 addr show dev eth1
```

### What happened

Both already have an address starting `fe80::`, built from the interface's MAC address. On `r1`,
`show interface eth1` lists `HWaddr: aa:c1:ab:8e:6c:3f` and `inet6 fe80::a8c1:abff:fe8e:6c3f/64`: the 48-bit MAC is split
in half, `ff:fe` is inserted in the middle to reach 64 bits, and the 7th bit (the Universal/Local bit) of the first byte is flipped (`0xaa` = `10101010` → `10101000` = `0xa8`). This recipe is called
modified EUI-64 (RFC 4291, Appendix A). Hosts that care about privacy use a random or opaque interface
identifier instead (RFC 8981, RFC 7217), so don't expect to read a MAC out of every address.

`ff02::1` means "every IPv6 node on this link". `r1` got answers from two addresses: its own and `r2`'s, each a
link-local address, with `%eth1` (the **zone identifier**, RFC 4007) telling the kernel which link to transmit on, since `fe80::/10` exists on every interface (`ping` counts the extra replies as `+1 duplicates`):

```text
64 bytes from fe80::a8c1:abff:fe8e:6c3f%eth1: icmp_seq=1 ttl=64 time=0.034 ms
64 bytes from fe80::a8c1:abff:fe2a:5b7b%eth1: icmp_seq=1 ttl=64 time=0.078 ms
```
 Two routers can already talk with zero
configuration. What they can't do is route: a link-local address is useless as a destination for
anyone further away.

## Part 2 — Neighbor discovery: ARP without the broadcast

### The idea

Before `r1` can send a packet to `2001:db8:0:1::1`, it needs `r2`'s MAC address. IPv4 asks with
ARP: a broadcast that every host on the LAN must receive and examine, even though only one of
them is meant. On a LAN of a thousand hosts, every ARP interrupts a thousand machines.

IPv6 replaced ARP with **Neighbor Discovery (ND)** (RFC 4861), carried in Internet Control Message
Protocol version 6 (ICMPv6) messages:

| Message | Sent to | Means |
|---|---|---|
| Neighbor Solicitation | the target's **solicited-node** multicast group | "who has `2001:db8:0:1::1`? my MAC is …" |
| Neighbor Advertisement | the asker, unicast | "that's me, my MAC is `aa:c1:…`; and I'm a router" |

The trick is the **solicited-node multicast address**: `ff02::1:ff` followed by the last 24 bits
of the address being looked for. `2001:db8:0:1::1` maps to `ff02::1:ff00:1`. Each interface joins
the group for each of its own addresses, and the network card filters multicast in hardware. So
the question reaches the one machine (or the few) whose address ends the same way, and every
other host's card drops it without waking the processor. It's like calling out only the people whose
phone number ends in 0001, instead of shouting at the whole building.

```mermaid
sequenceDiagram
  participant r1
  participant r2
  r1->>r2: Neighbor Solicitation to ff02::1:ff00:1<br/>"who has 2001:db8:0:1::1?"
  r2->>r1: Neighbor Advertisement (unicast)<br/>"me: aa:c1:..., router flag set"
  r1->>r2: the packet, to r2's MAC
```

```show
title: Neighbor discovery on r1–r2
text: After Task 1, ping r2 from r1 and watch the solicitation and advertisement cross the link.
live:
  link: r1:eth1
  filter: icmp6
  match: neighbor
simulate:
  - {from: r1, to: r2, label: "NS → ff02::1:ff00:1", color: "#1c7ed6", at: 0}
  - {from: r2, to: r1, label: "NA: my MAC, router", color: "#1c7ed6", at: 1.2}
  - {from: r1, to: r2, label: "echo request", color: "#e8590c", at: 2.4}
  - {from: r2, to: r1, label: "echo reply", color: "#c2255c", at: 3.4}
```

**Task 1.** Give the `r1–r2` link its global addresses: `2001:db8:0:1::/127` on `r1` and
`2001:db8:0:1::1/127` on `r2`. A `/127` holds exactly two addresses, one per end (RFC 6164), which
is the usual choice for router-to-router links.

```on:r1
configure terminal
interface eth1
 ipv6 address 2001:db8:0:1::/127
exit
end
```

```on:r2
configure terminal
interface eth1
 ipv6 address 2001:db8:0:1::1/127
exit
end
```

**Predict:** the first ping from `r1` to `r2`'s new address: which address will the very first
packet on the wire be sent to? Open **Capture** on `r1 eth1` with the **ICMP** preset, then, in
`r1`'s Linux shell (FRR leaves neighbor discovery to the kernel, so the table lives there):

```bash on:r1
ping -6 -c3 2001:db8:0:1::1
ip -6 neigh show dev eth1
```

```vendors
ios-xe:
  cmd: show ipv6 neighbors
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/ipv6/command/ipv6-s4.html
junos:
  cmd: show ipv6 neighbors
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-ipv6-neighbors.html
```

### What happened

The first packet was not the ping. It was an ICMPv6 Type 135 neighbor solicitation, sent with
Hop Limit 255 to `ff02::1:ff00:1` (Ethernet destination `33:33:ff:00:00:01`), and `r2` answered
with a unicast Type 136 neighbor advertisement carrying the `R` (Router), `S` (Solicited) and `O`
(Override) flags. Only then did the echo request go out:

```text
IP6 2001:db8:0:1:: > ff02::1:ff00:1: ICMP6, neighbor solicitation, who has 2001:db8:0:1::1, length 32
IP6 2001:db8:0:1::1 > 2001:db8:0:1::: ICMP6, neighbor advertisement, tgt is 2001:db8:0:1::1, length 32
IP6 2001:db8:0:1:: > 2001:db8:0:1::1: ICMP6, echo request, id 181, seq 1, length 64
```

Add `-v` to the capture (`tcpdump -lnvei eth1 icmp6` in `r1`'s shell) and tcpdump prints those
details: the solicitation goes to Ethernet `33:33:ff:00:00:01`, both messages carry `hlim 255`, and
the advertisement ends in the flags (the lab's MAC addresses change each time it starts):

```text
aa:c1:ab:62:13:28 > 33:33:ff:00:00:01, ethertype IPv6 (0x86dd), length 86: (hlim 255, next-header ICMPv6 (58) payload length: 32) 2001:db8:0:1:: > ff02::1:ff00:1: [icmp6 sum ok] ICMP6, neighbor solicitation, length 32, who has 2001:db8:0:1::1
aa:c1:ab:53:19:f9 > aa:c1:ab:62:13:28, ethertype IPv6 (0x86dd), length 86: (hlim 255, next-header ICMPv6 (58) payload length: 32) 2001:db8:0:1::1 > 2001:db8:0:1::: [icmp6 sum ok] ICMP6, neighbor advertisement, length 32, tgt is 2001:db8:0:1::1, Flags [router, solicited, override]
```

The kernel's neighbor table now has `r2`'s MAC, and marks it `router`, because the advertisement
carried the `R` flag. ARP has no such flag. (`r2`'s link-local address is there too: the two
routers had already talked over link-local.)

```text
2001:db8:0:1::1 lladdr aa:c1:ab:2a:5b:7b router REACHABLE
fe80::a8c1:abff:fe2a:5b7b lladdr aa:c1:ab:2a:5b:7b router REACHABLE
```

The state starts as `REACHABLE` and turns `STALE` about 30 seconds later; run
`ip -6 neigh show dev eth1` again to see it. That's **Neighbor Unreachability Detection (NUD)** (RFC 4861 §7.3):
ND doesn't just resolve an address once, it keeps checking. A `STALE` entry is still used for
forwarding, but the next packet sent to it moves the entry to `DELAY` (5 s) and then `PROBE`,
triggering up to three quiet unicast solicitations (1 s apart) to confirm the neighbor is still
there. If no answer comes, the entry is dropped and traffic stops going into a dead next hop. With
ARP, a router keeps sending to a vanished MAC until the entry times out.

The static route on `r1` now has a next hop it can reach, so it's active. Check with
`show ipv6 route`: `S>* 2001:db8:2::/64 [1/0] via 2001:db8:0:1::1, eth1`.

## Part 3 — Routers announce themselves: SLAAC

### The idea

An IPv4 host needs someone to give it an address, a mask and a gateway, usually the Dynamic Host
Configuration Protocol (DHCP) server. IPv6 lets the router simply announce what a host needs, and
each host builds its own address. That's **Stateless Address Autoconfiguration (SLAAC)**
(RFC 4862): "stateless" because nothing keeps a list of who has which address.

Two more ND messages do it:

| Message | Sent by | To | Says |
|---|---|---|---|
| Router Solicitation (RS) | a host, when its link comes up | `ff02::2` (all routers) | "any routers here?" |
| Router Advertisement (RA) | a router, on request and every few minutes | `ff02::1` (everyone) | "I'm a router; the prefix here is `2001:db8:2::/64`; you may build addresses in it" |

The host takes the advertised 64-bit prefix, appends its own 64-bit interface identifier, and has
a global address. It also takes the RA's source, the router's **link-local** address, as its
default gateway. A link-local gateway never changes when you renumber the network.

```show
title: A host configures itself
text: h2 asks, r2 answers, h2 builds its address and checks nobody else has it.
simulate:
  - {from: h2, to: r2, label: "RS → ff02::2", color: "#1c7ed6", at: 0}
  - {from: r2, to: h2, label: "RA: 2001:db8:2::/64", color: "#2b8a3e", at: 1.2}
  - {from: h2, to: r2, label: "NS for 2001:db8:2::10 (DAD)", color: "#1c7ed6", at: 2.6}
```

In this lab the hosts' interface identifier is fixed at `::10` (`ip token set ::10 dev eth1` in
their start-up script), so the addresses are predictable. A real host would use its EUI-64 or a
random identifier.

**Predict:** `h2`'s interface has been up since the lab started, and `r2` already has an address on
the east LAN. Why does `h2` still have no global address? Find out what `h2` hears when it asks:

```bash on:h2
rdisc6 eth1
```

FRR keeps quiet by default: `ipv6 nd suppress-ra` is on for every interface, so a router never
starts advertising on a link by accident.

**Task 2.** Make `r2` advertise the east office prefix on `eth2`:

```on:r2
configure terminal
interface eth2
 ipv6 nd prefix 2001:db8:2::/64
 no ipv6 nd suppress-ra
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/1
     ipv6 nd prefix 2001:db8:2::/64
  doc: https://www.cisco.com/en/US/docs/ios-xml/ios/ipv6/command/ipv6-i3.html
```

A few seconds later:

```bash on:h2
rdisc6 eth1
ip -6 addr show dev eth1
ip -6 route
```

### What happened

`rdisc6` prints the RA field by field: the prefix `2001:db8:2::/64` with `On-link: Yes` and
`Autonomous address conf.: Yes` (the A flag: "build an address from this"), a valid and a preferred
lifetime, and a `Router lifetime` of 1800 seconds. It came `from fe80::…`, `r2`'s link-local
address.

```text
 Prefix                   : 2001:db8:2::/64
  On-link                 :          Yes
  Autonomous address conf.:          Yes
  Valid time              :      2592000 (0x00278d00) seconds
  Pref. time              :       604800 (0x00093a80) seconds
 Source link-layer address: AA:C1:AB:1B:B0:09
 from fe80::a8c1:abff:fe1b:b009
```

`h2` now has `2001:db8:2::10/64 scope global dynamic`: "dynamic" because it lives only as long as
the RA's lifetimes, renewed by each new RA. Its default route is `default via fe80::… dev eth1
proto ra`. The kernel learned it from the advertisement, not from any configuration on `h2`.

**Task 3.** Do the same on the west side, on `r1`, and add one thing `r2` left out: the address
of the office's Domain Name System (DNS) server. An RA can carry it in a Recursive DNS Server
(RDNSS) option (RFC 8106), so a host gets its address, gateway and resolver from one message:

```on:r1
configure terminal
interface eth3
 ipv6 nd prefix 2001:db8:1::/64
 ipv6 nd rdnss 2001:db8:1::53
 no ipv6 nd suppress-ra
exit
end
```

There's no DNS server at `2001:db8:1::53` in this lab; the point is to see the option arrive.
Then test the whole path:

```bash on:h1
rdisc6 eth1
ip -6 addr show dev eth1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -q1 -w1 2001:db8:2::10
```

### What happened

`h1` builds `2001:db8:1::10` the same way. Its RA has one block more than `h2`'s did:

```text
 Recursive DNS server     : 2001:db8:1::53
  DNS server lifetime     :         1800 (0x00000708) seconds
```

The ping works, and the traceroute shows `2001:db8:1::1`, `2001:db8:0:1::1`, then `h2`. Every
address on the path except the two LAN gateways was either built by its owner or typed once on a
router link.

Nobody configured a gateway on either host. In IPv4 that's the classic mistake; in IPv6 the
router's announcement makes it unnecessary. The flip side is that any device that sends RAs
becomes a gateway too, which is the Security lens below.

## Part 4 — Duplicate address detection, and when DHCPv6 wins

### The idea

If every host picks its own address, two could pick the same one. So before using a new address,
a host runs **Duplicate Address Detection (DAD)** (RFC 4862 §5.4): the address starts in
`tentative` state (it cannot send or receive normal traffic), and the host sends a Neighbor
Solicitation for that address from the unspecified source `::` to the address's solicited-node
multicast group (with no Source Link-Layer Address option, RFC 4861 §4.3), then waits
`RetransTimer` (default 1 second). If anyone answers with a Neighbor Advertisement (sent to
`ff02::1` because the asker had no unicast source), the address is taken and the host marks it
`dadfailed` and refuses to use it. That's the third step of the
show card in Part 3.

```mermaid
sequenceDiagram
  participant N as new address owner
  participant L as everyone else on the link
  Note over N: address is "tentative"
  N->>L: Neighbor Solicitation from ::<br/>"who has this address?"
  alt nobody answers in about 1 s
    Note over N: address becomes usable
  else someone answers
    Note over N: "dadfailed": never used
  end
```

### What if someone takes the router's address?

A colleague "helpfully" types `r2`'s address on `h2`. **Predict:** does `h2` steal `r2`'s
traffic?

```bash on:h2
ip addr add 2001:db8:2::1/64 dev eth1
sleep 2
ip -6 addr show dev eth1
ip addr del 2001:db8:2::1/64 dev eth1
```

The address shows up as `dadfailed tentative`. `h2`'s solicitation for `2001:db8:2::1` got an
answer from `r2`, so the kernel never used the address: no traffic was stolen, and the clash is in
plain sight in `ip addr`. The last line removes it again.

### SLAAC or DHCPv6?

SLAAC hands out addresses, but no record of who has which, and on its own it can't give a host
options such as which time server to use. DHCPv6 (RFC 8415) does keep a record. Two flags in every RA tell
hosts which to use:

| RA flags | The host… | Typical use |
|---|---|---|
| neither (what you just built) | uses SLAAC only | labs, homes, many campus networks |
| O ("other configuration") | uses SLAAC for its address, asks DHCPv6 for options | when you need options but not address records |
| M ("managed") | asks DHCPv6 for its address too | enterprises that must log which device had which address |

`rdisc6` showed both as `No`: `Stateful address conf.` is M, `Stateful other conf.` is O. Even
with M set, the default gateway still comes only from RAs; DHCPv6 has no gateway option. Domain Name System (DNS)
servers can come either way: RAs can carry them too (RFC 8106), as `r1`'s did in Task 3.

## Security lens

- **Anyone can be a router.** A host on the LAN that sends RAs (by mistake, or an attacker) becomes
  a default gateway for every host that hears it, and can read or drop their traffic.
- **How you'd notice:** `rdisc6 eth1` on a host prints one block per router that answers; two
  answers on a LAN with one router is the alarm. `ip -6 route show default` shows the extra gateway.
- **ND can be spoofed like ARP:** a forged Neighbor Advertisement can claim another host's address.
  Compare `ip -6 neigh` with the MACs you expect.
- **How you'd stop it:** RA Guard on the access switch (RFC 6105) drops RAs from host ports, and
  ND inspection binds addresses to ports, the IPv6 cousins of DHCP snooping and ARP inspection
  (`switching-l2-security`).

## Implementation notes

- **Who advertises by default.** FRR suppresses RAs on every interface until told otherwise
  (`ipv6 nd suppress-ra`). Nokia SR Linux sends none until the subinterface gets a `router-role`,
  and a Linux host acting as a router with `radvd` sends none until configured: advertising is
  always opt-in.
- **RA timers.** `show interface eth2` on `r2` says `ND router advertisements are sent every 600
  seconds` and the lifetime `tracks ra-interval` (3 × 600 = the 1800 s `rdisc6` showed). RFC 4861
  §6.2.1 sets the same defaults: MaxRtrAdvInterval 600 s, AdvDefaultLifetime 3 × that. Hosts don't
  wait 600 s because they send a Router Solicitation when their link comes up.
- **Where the neighbor table is.** FRR has no ND table of its own, because the Linux kernel does
  ND, so use `ip -6 neigh` in the router's shell. Vendors with their own data plane show it in
  their own command line (Cisco and Junos `show ipv6 neighbors`).
- **Link-local recipe.** FRR's interfaces and the Alpine hosts here both use modified EUI-64 for
  link-local addresses (the kernel's default). Many desktops use stable random identifiers instead
  (RFC 7217).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-ipv6-nd-frr
```

## Further consideration

1. A /64 is the only prefix length SLAAC works with. Why did the designers fix the interface
   identifier at 64 bits, and what does that cost on point-to-point links (hence the /127 here)?
2. Your security team requires a record of which device used which IPv6 address last Tuesday.
   SLAAC with random identifiers gives you none. Compare DHCPv6 with M set against logging the
   routers' neighbor tables.
3. A data-center LAN has 2,000 hosts and the router's neighbor table can hold 1,000 entries. What
   happens when someone scans the /64, and why is IPv6 worse here than IPv4's /24?

## Reference

- [RFC 4291 §2.5.6 and Appendix A](https://www.rfc-editor.org/rfc/rfc4291#section-2.5.6): link-local addresses and modified EUI-64 (Part 1)
- [RFC 5952](https://www.rfc-editor.org/rfc/rfc5952): canonical IPv6 address text representation and `::` compression (Concepts, Part 1)
- [RFC 4007](https://www.rfc-editor.org/rfc/rfc4007): IPv6 scoped address architecture and `%zone` identifiers (Concepts, Part 1)
- [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464#section-7): mapping IPv6 multicast addresses to Ethernet `33:33:xx:xx:xx:xx` (Concepts, Part 2)
- [RFC 4291 §2.7.1](https://www.rfc-editor.org/rfc/rfc4291#section-2.7.1): ff02::1, ff02::2 and the solicited-node multicast address (Parts 1–2)
- [RFC 4861 §4 and §7](https://www.rfc-editor.org/rfc/rfc4861#section-4): Router and Neighbor Solicitation and Advertisement, address resolution, Neighbor Unreachability Detection (Parts 2–3)
- [RFC 4862 §5.4–5.5](https://www.rfc-editor.org/rfc/rfc4862#section-5.4): duplicate address detection and building an address from an RA prefix (Parts 3–4)
- [RFC 6164](https://www.rfc-editor.org/rfc/rfc6164): /127 prefixes on router-to-router links (Task 1)
- [RFC 8415](https://www.rfc-editor.org/rfc/rfc8415): DHCPv6, and [RFC 4861 §4.2](https://www.rfc-editor.org/rfc/rfc4861#section-4.2): the M and O flags (Part 4)
- [RFC 8106](https://www.rfc-editor.org/rfc/rfc8106): DNS servers in RAs (Part 4)
- [RFC 8981](https://www.rfc-editor.org/rfc/rfc8981) and [RFC 7217](https://www.rfc-editor.org/rfc/rfc7217): random and stable interface identifiers (Part 1, Implementation notes)
- [RFC 6105](https://www.rfc-editor.org/rfc/rfc6105): RA Guard (Security lens)
- [FRR: IPv6 support, Router Advertisement](https://docs.frrouting.org/en/latest/ipv6.html): `ipv6 nd prefix`, `ipv6 nd suppress-ra`, `ipv6 nd rdnss` (Tasks 2–3)
- [RFC 4861 §6.2.1](https://www.rfc-editor.org/rfc/rfc4861#section-6.2.1): RA interval and router lifetime defaults (Implementation notes)
