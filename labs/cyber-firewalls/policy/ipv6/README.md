# The same policy for IPv6

## Introduction

**What the problem is.** Most networks now carry IPv6 next to IPv4, and a firewall policy written
for one version says nothing about the other. A matrix that holds for IPv4 can leave every IPv6
flow open. IPv6 also can't simply borrow IPv4's habits: some Internet Control Message Protocol for
IPv6 (ICMPv6) messages must pass or connections break, and one kind of extension header has to be
dropped by type.

**Where it came from.** `firewall-primer` tells how firewalls began; here the story is IPv6's. The
list of ICMPv6 messages a firewall must not drop is Request for Comments (RFC) 4890, written by Elwyn Davies and Janos Mohacsi in May 2007
([RFC 4890](https://www.rfc-editor.org/rfc/rfc4890.html)). National Institute of Standards and
Technology (NIST) Special Publication (SP) 800-41 Rev. 1 asks for the same rules for IPv6 as for
IPv4 (§4.1.2). The type 0 routing header was deprecated the same year as RFC 4890, after an attack;
its story is in `firewall-reading-policy-design`, IPv6 policy.

**Where this lab fits.** This is the last lab of the `policy` series. It starts from the rule base
`firewall-policy-review` cleaned, tests the zone matrix over IPv6 from outside, and gives IPv6 the
same policy. Stage 2 of the module, `firewall-reading-inspection` and the `inspection` series, looks
at what the firewall checks beyond its rules.

## Before you start

- `firewall-policy-review`: the reviewed rule base in `/root/policy/fw1.nft`. This lab starts from
  it, and from the old firewall's IPv6 rules that the takeover loaded.
- `routing-ipv6-nd` and `routing-ipv6-mtu`: IPv6 addresses, Internet Control Message Protocol for
  IPv6 (ICMPv6), Neighbor Discovery (ND), extension headers and Path Maximum Transmission Unit (MTU)
  Discovery. Here they meet a firewall.

## Scenario

Every network behind `fw1` has had IPv6 addresses since the start of this series, next to IPv4.
Every flow grid you ran tested IPv4 only. The policy is in `table ip fw`, and the old firewall's
IPv6 rules, `table ip6 fw6`, came along in the takeover. The security team asks a simple question:
does the zone matrix hold for IPv6? You answer it the way an attacker would, from outside, then fix
what you find.

## Concepts for this lab

### Table families: ip, ip6, inet

Every nftables table has a **family** that says which packets its chains see. `ip` sees IPv4
only; `ip6` sees IPv6 only; `inet` sees both, so one rule set covers both versions. A policy in
`table ip fw` filters nothing for IPv6: IPv6 packets pass it as if it weren't there, and meet only
whatever `ip6` or `inet` tables exist. With `table ip6 fw6` set to `policy accept`, every IPv6 flow
is allowed except ICMPv6.

In an `inet` table a rule can still be version-specific: `ip daddr` matches IPv4 packets only and
`ip6 daddr` IPv6 only, while `tcp dport 443` matches both. Sets have one type, so each address
object gets an IPv6 twin (`app_servers6`, type `ipv6_addr`).

National Institute of Standards and Technology (NIST) Special Publication (SP) 800-41 Rev. 1 §4.1.2
asks for exactly this: the same rules, including deny by default, for both versions.

Think of a building with two entrances, one with a guard and one without. The guard's list doesn't
matter at the door he isn't standing at. Where the picture stops: here one guard (`inet`) can stand
at both doors at once.

### ICMPv6 that must pass

IPv4 networks often dropped all ICMP; with IPv6 that breaks things. **Packet Too Big (PTB)**,
ICMPv6 type 2, is how a router says "this packet is larger than my next link carries". IPv6
routers never fragment, so the sender must learn the path's smallest MTU from PTB messages: **Path MTU Discovery (PMTUD)**. Drop PTB and large packets vanish
silently.

Request for Comments (RFC) 4890 lists what a firewall must not drop:

- **In transit (§4.3.1):** Destination Unreachable, Packet Too Big, Time Exceeded code 0, Parameter
  Problem codes 1 and 2, and echo request and reply.
- **To the firewall itself (§4.4.1):** the same, plus Neighbor Discovery, without which `fw1` can't
  find its neighbors' link-layer addresses at all.

The list exists because both extremes hurt. RFC 4890 says overly aggressive filtering of ICMPv6 can harm setting up and keeping IPv6
connections, while letting every message through can be a major security risk ([RFC 4890
§1](https://www.rfc-editor.org/rfc/rfc4890.html#section-1)). So it sorts the messages by the job each one
does. That is the habit to copy: ask what stops working without a message, not whether "ICMP" sounds
safe.

### Type 0 routing headers

An IPv6 packet can carry **extension headers** between the IPv6 header and the
Transmission Control Protocol (TCP) header. A **routing header** lists addresses the packet should
visit. Its type 0, the type 0 routing header (RH0), let a packet bounce between two routers many times.
That is a way to multiply attack traffic, so RFC 5095 deprecated it.

RFC 5095 also tells
firewalls to drop type 0 *without* dropping other routing header types, and RFC 7045 asks forwarding
nodes not to drop extension headers they don't need to. nftables matches the type directly:
`rt type 0 drop`. The Firewall Security Requirements Guide (SRG) requirement V-223012 asks the
firewall to inspect IPv6 traffic for unknown or out-of-order extension headers.

Why not simply drop every routing header? Because firewalls would then freeze the protocol. RFC 5095
warns that if even a small percentage of deployed firewalls blocked the other types by default, it
would become impossible in practice to extend routing headers. Its example is Mobile IPv6, which needs
type 2 ([RFC 5095 §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-4.2)). A firewall rule is a local decision, but
thousands of identical ones become a rule of the Internet.

## Part 1 — The IPv6 gap, seen from outside

```show
title: Two tables, two IP versions
text: Simulated. table ip fw judges only IPv4; IPv6 meets table ip6 fw6, which accepts everything but ICMPv6.
start:
  ports:
    fw1:eth1: {text: outside, tone: warn}
    fw1:eth5: {text: servers, tone: info}
tables:
  "fw1: tables":
    columns: [family, table, sees]
    rows:
      - [ip, fw, "IPv4: the zone matrix"]
      - [ip6, fw6, "IPv6: accept, drop ICMPv6"]
simulate:
  - caption: inet-host opens app1 over IPv4 on TCP 443. table ip fw finds no outside . servers pair and drops it.
    send:
      - {path: [inet-host, inet, fw1], label: "IPv4 SYN :443", color: "#c92a2a", drop: "no zone pair"}
  - caption: The same over IPv6. table ip fw never sees it; table ip6 fw6 accepts it.
    send:
      - {path: [inet-host, inet, fw1, app1], label: "IPv6 SYN :443", color: "#c92a2a"}
  - caption: A large IPv6 packet from staff1 to inet-host meets the 1280-byte link. inet's Packet Too Big comes back, and fw6 drops it, as it drops all ICMPv6.
    send:
      - {from: inet, to: fw1, label: "Packet Too Big", color: "#c92a2a", drop: "ICMPv6 dropped"}
```

**Predict.** `inet-host` scans `app1`'s IPv6 address on five TCP ports. How many answer?

Run **Test your defense: IPv6 scan of app1 from outside** in **Tests**:

```text
app1 answers over IPv6 on TCP: 22, 80, 443, 8443
```

The test sends five TCP SYNs (synchronize: the packet that opens a connection), to
ports 22, 80, 443, 3389 and 8443, and lists the ports that answered with a SYN-ACK. Four services answer, on a
server zone that the matrix closes to the internet.
The flow grid says the same for every flow:

```bash on:inet-host
flowgrid -6
```

```text
flow  from               to                 service  expect got    result
R01   outside:inet-host  dmz:web            tcp/80   allow  open   ok (connected)
R02   outside:inet-host  dmz:web            tcp/443  allow  open   ok (connected)
R03   outside:inet-host  dmz:web            udp/53   allow  open   ok (answered)
D01   outside:inet-host  servers:app1       tcp/443  deny   open   MISMATCH (connected)
D02   outside:inet-host  staff:staff1       tcp/22   deny   open   MISMATCH (connected)
D03   outside:inet-host  dmz:web            tcp/22   deny   open   MISMATCH (connected)
grid inet-host IPv6: 6 flows, 3 as expected, 3 mismatches
```

`-6` makes `flowgrid` use each node's IPv6 address. And PMTUD, from `staff1`:

```bash on:staff1
ip -6 route flush cache
ping -6 -c 4 -s 1400 -W 1 inet-host
```

```text
4 packets transmitted, 0 received, 100% packet loss, time 3084ms
```

`ip -6 route flush cache` forgets any path MTU learned before. `-s 1400` sends 1400 bytes of data,
1448 with the IPv6 and ICMPv6 headers, more than the 1280 that `inet-host`'s link carries. Every
packet vanished: the echo requests and the PTB alike are ICMPv6, and `fw6` drops them all.

**Task 1.** Rewrite `/root/policy/fw1.nft` as one `inet` table. In the file:

1. Start with `table ip fw`, `delete table ip fw`, `table ip6 fw6`, `delete table ip6 fw6`, then
   `table inet fw`, `delete table inet fw`, and change `table ip fw {` to `table inet fw {`.
2. Add an IPv6 twin for each address set: `dmz_public6` (`2001:db8:2::10`), `app_servers6`
   (`2001:db8:5::10-2001:db8:5::19`, `flags interval`) and `admin_access6`
   (`ipv6_addr . inet_service`, `2001:db8:6::10 . 22, 2001:db8:6::20 . 22`).
3. Under each rule that uses an IPv4 set, add its twin, for instance:

```text
    ip daddr @app_servers tcp dport 443 counter accept comment "R05 staff use the business app, owner app team"
    ip6 daddr @app_servers6 tcp dport 443 counter accept comment "R05 staff use the business app, owner app team"
```

4. In `staff_to_outside`, add `icmpv6 type echo-request counter accept` with `R04`'s comment. Rules
   without addresses (`tcp dport 443`, `tcp dport @web_services`) need no twin.

Then load it and remove the old IPv6 file:

```bash on:fw1
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
rm -f /root/policy/fw6.nft
nft list tables
```

```text
table ip nat
table inet fw
```

Run every grid with `-6` and without: all end `0 mismatches`. Run the PMTUD ping again while you
watch the outside link:

```show
title: Packet Too Big on its way back
text: Live on inet–fw1. Choose ICMP; the first 1448-byte echo request comes back as a Packet Too Big from inet.
live:
  link: fw1:eth1
  filter: ICMP
```

```text
PING inet-host (2001:db8:100::10) 1400 data bytes
From inet (2001:db8:1::1) icmp_seq=1 Packet too big: mtu=1280
1408 bytes from inet-host (2001:db8:100::10): icmp_seq=2 ttl=62 time=0.312 ms
1408 bytes from inet-host (2001:db8:100::10): icmp_seq=3 ttl=62 time=0.105 ms
1408 bytes from inet-host (2001:db8:100::10): icmp_seq=4 ttl=62 time=0.331 ms

--- inet-host ping statistics ---
4 packets transmitted, 3 received, +1 errors, 25% packet loss, time 3064ms
```

### What happened

The first packet was too big for the last link: `inet` sent back Packet Too Big with `mtu=1280`,
and this time it reached `staff1` (`+1 errors` counts it). `staff1` stored the MTU for that
destination (`ip -6 route get 2001:db8:100::10` now ends `mtu 1280`) and sent the next ones in
pieces that fit. The PTB was accepted by `ct state established,related`: an ICMPv6 error that
quotes a packet of a tracked connection is **related** to it, so the transit errors of RFC 4890
§4.3.1 pass for every flow the policy allowed.

```quiz
question: "Why did fixing IPv6 need a new table rather than a few more rules in table ip fw?"
choices:
  - text: "A table of the ip family never sees IPv6 packets, whatever its rules say"
    correct: true
    why: "The family decides which packets reach the table's chains; inet covers both versions."
  - text: "table ip fw was full"
    why: "Tables have no such limit; the family is the problem."
  - text: "IPv6 addresses can't be put in a set"
    why: "They can, in a set of type ipv6_addr, in an ip6 or inet table."
```

## Part 2 — ICMPv6 to the firewall itself

**Predict.** If `fw1`'s input hook dropped everything but Secure Shell (SSH) from the management zone, could
`fw1` still forward IPv6 packets to `app1`?

So far nothing filters traffic *to* `fw1`. A firewall should protect itself with default deny too
(`security-firewalls-zones`), but an input chain that drops ICMPv6 breaks Neighbor Discovery: `fw1`
asks "who has `2001:db8:5::10`?" with a Neighbor Solicitation, `app1` answers with a Neighbor
Advertisement *to `fw1`*, and that answer goes through the input hook.

```show
title: Neighbor Discovery through fw1's input chain
text: Simulated. The Neighbor Advertisement is addressed to fw1, so the input chain decides it.
tables:
  "fw1: chain input (inet fw_local)":
    columns: [rule]
    rows:
      - ["ND types 133-136, hop limit 255: accept"]
      - ["ICMPv6 errors: accept"]
      - ["mgmt: SSH, ping"]
      - ["policy drop"]
simulate:
  - caption: fw1 needs app1's link-layer address and sends a Neighbor Solicitation on eth5.
    send:
      - {path: [fw1, app1], label: "NS: who has ::10?", color: "#1c7ed6"}
  - caption: app1 answers with a Neighbor Advertisement to fw1. The first input rule accepts it; without that rule the drop policy would leave fw1 unable to reach app1 at all.
    send:
      - {path: [app1, fw1], label: "NA", color: "#2b8a3e"}
```

**Task 2.** Give `fw1` its own input chain, in its own file, with what RFC 4890 §4.4.1 says must
reach it:

```bash on:fw1
cat > /root/policy/fw1-local.nft <<'NFT'
#!/usr/sbin/nft -f
# Traffic to fw1 itself (the input hook). Load with: nft -f /root/policy/fw1-local.nft
table inet fw_local
delete table inet fw_local
table inet fw_local {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state invalid drop
    ct state established,related accept
    icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-solicit, nd-router-advert } ip6 hoplimit 255 counter accept comment "RFC 4890 4.4.1 Neighbor Discovery"
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } counter accept comment "RFC 4890 4.4.1 errors"
    iifgroup "mgmt" tcp dport 22 accept comment "SSH from the management zone, owner ops"
    iifgroup "mgmt" icmp type echo-request accept comment "ping from the management zone, owner ops"
    icmpv6 type echo-request accept comment "RFC 4890 4.4.1 connectivity checks"
    counter comment "deny input"
  }
}
NFT
nft -c -f /root/policy/fw1-local.nft && nft -f /root/policy/fw1-local.nft
ip -6 neigh flush dev eth5
ping -6 -c 2 -W 1 2001:db8:5::10
nft list chain inet fw_local input
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1034ms
...
		icmpv6 type { nd-router-solicit, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } ip6 hoplimit 255 counter packets 1 bytes 72 accept comment "RFC 4890 4.4.1 Neighbor Discovery"
```

`ip6 hoplimit 255` accepts ND only if no router forwarded it: every ND message is sent with hop
limit 255 and a router lowers it, so 255 proves the sender is on the link (RFC 4861 §7.1.1).
`iif "lo"` lets `fw1` talk to itself. The last line only counts: the policy does the drop.
`ip -6 neigh flush dev eth5` makes `fw1` forget its IPv6 neighbors on eth5, so the ping has to
ask again; the counter shows the advertisement that came back (1 packet, 72 bytes).

### What happened

`fw1` now denies by default what is sent to it, as it does what passes through. It still learns
neighbors (the ND rule counted the advertisement), still hears about errors on its own
connections, and still answers ping over IPv6 from anywhere, which RFC 4890 §4.4.1 counts among
the messages not to drop. Over IPv4, only the management zone may ping or log in.

```quiz
question: "Why does the ND rule check ip6 hoplimit 255?"
choices:
  - text: "ND messages are sent with hop limit 255, so 255 on arrival proves they came from the same link"
    correct: true
    why: "Every router lowers the hop limit; an ND message from beyond the link can't arrive with 255."
  - text: "It limits ND to 255 packets a second"
    why: "That would be limit rate; hoplimit is a header field."
  - text: "Routers drop ND messages with other hop limits, so the rule saves work"
    why: "It is the receiving node that must check it; the rule makes fw1 do so."
```

## Part 3 — Type 0 routing headers

**Predict.** `inet-host` sends `web` a TCP SYN with a type 0 routing header whose Segments Left is
0. `web` is allowed on TCP 80 from outside. Does the SYN reach it?

```show
title: A routing header type 0 at fw1
text: Simulated. rt type 0 matches the routing header's type field; other routing header types pass.
start:
  ports:
    fw1:eth1: {text: outside, tone: warn}
    fw1:eth2: {text: dmz, tone: info}
tables:
  "fw1: chain forward (top)":
    columns: [rule]
    rows:
      - ["rt type 0 counter drop"]
      - ["ct state invalid drop"]
      - ["ct state established,related accept"]
      - ["iifgroup . oifgroup vmap @zones"]
simulate:
  - caption: A plain SYN to web on TCP 80 passes the first rule, reaches the zone map and outside_to_dmz accepts it.
    send:
      - {path: [inet-host, inet, fw1, web], label: "SYN :80", color: "#e8590c"}
  - caption: The same SYN with a type 0 routing header. After Task 3 the first rule matches the header's type and drops it before any accept is read.
    send:
      - {path: [inet-host, inet, fw1], label: "RH0 + SYN :80", color: "#c92a2a", drop: "rt type 0"}
```

Run **Test your defense: RH0 packet to web** in **Tests**:

```text
plain SYN to web:80: answered
RH0 SYN to web:80: REACHED web
```

The test sends two SYNs to `web` on TCP 80, one plain and one with a type 0 routing
header listing `web` with Segments Left 0, and listens for `web`'s answers. A node that gets RH0
with Segments Left 0 ignores the header (RFC 5095 §3), so `web` answered both. Today it is harmless;
the policy should still not let a deprecated, abusable header in.

**Task 3.** Drop RH0 first thing in `forward` and in `input`: add this line under the `type filter
hook ...` line of both chains, in both files, then check and load both:

```text
    rt type 0 counter drop comment "RH0, deprecated by RFC 5095"
```

```bash on:fw1
nft -c -f /root/policy/fw1.nft && nft -c -f /root/policy/fw1-local.nft && nft -f /root/policy/fw1.nft && nft -f /root/policy/fw1-local.nft
```

Run **Test your defense: RH0 packet to web** again:

```text
plain SYN to web:80: answered
RH0 SYN to web:80: blocked
```

And `nft list chain inet fw forward` shows the drop counted it: `rt type 0 counter packets 1 bytes
84 drop`. 84 bytes: 40 of IPv6 header, 24 of routing header with one address, 20 of TCP.

### What happened

`rt type 0` matches only routing headers of type 0, so other routing header types still pass, as
RFC 5095 §4.2 and RFC 7045 §2.1 require. The rule is first in the chain so that no earlier accept
can let RH0 through, the order lesson from `firewall-policy-order`.

```quiz
question: "Why not drop every packet with any routing header, to be safe?"
choices:
  - text: "RFC 5095 and RFC 7045 say firewalls must be able to drop type 0 alone, and should forward other routing header types by default"
    correct: true
    why: "Blocking all routing headers would make newer types, such as type 2 for Mobile IPv6, impossible to deploy."
  - text: "nftables can't match the routing header in general"
    why: "It can (exthdr rt exists); the reason is the standards."
  - text: "Routing headers are always type 0"
    why: "Types 2 and 3 are in use, and others may be defined."
```

## Summary

- A table filters only the packets of its family. The IPv4 policy did nothing for IPv6, and the old firewall's IPv6 table accepted nearly everything.
- You found the gap from outside: four services in the server zone answered the internet over IPv6.
- One table of the family that sees both versions now holds the policy. Rules that match an address need an IPv6 twin; rules that match only a port do not.
- ICMPv6 can't simply be dropped. Without Packet Too Big, large packets vanish; without Neighbor Discovery, the firewall can't find its neighbors.
- The transit errors pass as related to connections the policy already allowed.
- The firewall now protects itself with its own default-deny input chain, which still lets in the ICMPv6 messages RFC 4890 lists.
- The type 0 routing header is dropped first, and by type, so that other routing headers still pass.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Table family | Says which packets a table's chains see: IPv4, IPv6 or both | Table families: ip, ip6, inet |
| Packet Too Big | The ICMPv6 message a router sends when a packet is larger than its next link carries | ICMPv6 that must pass |
| Path MTU Discovery | How an IPv6 sender learns the path's smallest MTU, from Packet Too Big messages | ICMPv6 that must pass |
| Extension header | A header between the IPv6 header and the TCP header | Type 0 routing headers |
| Routing header | An extension header that lists addresses the packet should visit | Type 0 routing headers |
| RH0 | Type 0 of the routing header, deprecated because it could multiply attack traffic | Type 0 routing headers |
| Related | The state of an ICMPv6 error that quotes a packet of a tracked connection | Part 1 — The IPv6 gap, seen from outside |
| Neighbor Discovery | How IPv6 nodes find each other's link-layer addresses; its answers come in through the input hook | Part 2 — ICMPv6 to the firewall itself |
| Hop limit 255 | The value every Neighbor Discovery message is sent with; seeing it proves the sender is on the link | Part 2 — ICMPv6 to the firewall itself |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-policy-ipv6
```

## Security lens

- An attacker scans IPv6 first precisely because policies are often IPv4-only. Test both versions
  with the same inventory (`flowgrid` and `flowgrid -6`) after every change.
- "Drop all ICMP" is not a safe default for IPv6: it broke PMTUD here and would break Neighbor
  Discovery on the box. Allow what RFC 4890 lists, by type.
- Extension headers are where parsers disagree; drop the deprecated ones by type (V-223012), and
  keep the rule early in the chain.

## Further consideration

1. RFC 4890 says filtering IPv6 echo requests is not necessary, because scanning an IPv6 subnet is
   far harder than an IPv4 one. Would you let the internet ping `app1`? What would you lose either
   way?
2. `fw1` keeps two files now. What could go wrong if someone loads one without the other, and
   would one file with both tables be better?

## Reference

- [RFC 4890](https://www.rfc-editor.org/rfc/rfc4890.html) §4.3.1, §4.4.1: ICMPv6 that must not be dropped, in transit and to the firewall (Concepts, Parts 1–2); its authors and date, May 2007 (Introduction)
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095.html) §3, §4.2: deprecation of RH0 and firewall policy (Concepts, Part 3)
- [RFC 7045](https://www.rfc-editor.org/rfc/rfc7045.html) §2.1: forwarding nodes and extension headers (Concepts, Part 3)
- [RFC 9098](https://www.rfc-editor.org/rfc/rfc9098.html): why packets with extension headers are often dropped (Concepts)
- [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201.html): Path MTU Discovery for IPv6 (Concepts, Part 1)
- [RFC 4861](https://www.rfc-editor.org/rfc/rfc4861.html) §7.1.1: hop limit 255 on Neighbor Discovery (Part 2)
- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final) §4.1.2: the same rules for IPv6 as for IPv4 (Introduction, Concepts)
- [Firewall SRG V-223012](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223012): inspect IPv6 traffic for unknown or out-of-order extension headers (Concepts, Security lens)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): table families, `rt type`, `icmpv6 type`, `ip6 hoplimit` (Concepts, Parts 1–3)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `related` (Part 1)
- [RFC 4890 §1](https://www.rfc-editor.org/rfc/rfc4890.html#section-1): the balance between working IPv6 and site security (Concepts)
