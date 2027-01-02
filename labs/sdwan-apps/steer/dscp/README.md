# Steering by DSCP, and re-marking a laptop

## Introduction

**What this series does.** `apps-primer` described the ways a branch edge can tell applications apart,
from the ports a flow uses to the server name in its first handshake message. The `apps-steer` series
builds them on one branch, `br1`, and sends each class of traffic where it belongs.

**What this lab uses.** The simplest method: the Differentiated Services Code Point (DSCP), a six-bit mark
in the Internet Protocol (IP) header that the sender sets. An IP phone marks its voice Expedited Forwarding
(EF), and the edge can send what carries that mark down the voice path. The problem is that anyone can set
the mark, so the edge has to decide whose marks it believes.

**Where it came from.** The mark belongs to Differentiated Services (DiffServ), whose architecture (Request for Comments (RFC) 2475)
dates from December 1998; its DS field took over the old Type of Service (TOS) byte (RFC 2474 §3).
`apps-primer`, in its DSCP section, tells that story.

**Where it's used today.** Microsoft's guidance for Teams recommends DSCP 46, EF, for audio, and says its Mac
and mobile clients use hard-coded EF for audio
([Implement Quality of Service in Microsoft Teams](https://learn.microsoft.com/en-us/microsoftteams/qos-in-teams)).
A mark that a laptop's own software sets is exactly the kind this lab teaches the edge to check.

**Where this lab fits.** It is the first of six labs in the `apps-steer` series of `sdwan-apps`. The next,
`apps-steer-dns-sets`, classifies by the addresses the branch's resolver hands out; `apps-steer-sni`,
`apps-steer-breakout`, `apps-steer-saas-paths` and `apps-steer-flows` follow on the same network.

## Before you start

- `apps-primer`: the ways an edge tells applications apart, and why a mark from a user's device isn't
  trusted.
- `qos-diffserv`, in `qos`: what the Differentiated Services Code Point (DSCP) is and how a router reads it.
- `wan-sd-wan-by-hand`, in `sdwan-overlays`: two WireGuard tunnels, one per transport, and policy routing
  with `ip rule`.
- The basics of nftables: tables, chains and rules. The lab explains the hooks, priorities and marks it uses.

## Scenario

A branch, `br1`, has two links: a private line to the `mpls` provider and broadband to `inet`, "the
Internet". Over each it runs a WireGuard tunnel to head office, `hq`: `wgm` over the private Wide Area Network (WAN), `wgi` over
the Internet, with external Border Gateway Protocol (eBGP) inside both. `hq` sends `br1` a default route, so
today everything from the branch, even the Internet, goes to head office (backhaul) and leaves through
`hq`'s own broadband.

The branch has two Local Area Networks (LANs): staff laptops on `eth1` and the Internet Protocol (IP) phones on their own
segment, `eth5`. The phone `ph1` is in a call with head office right now, and the laptop `pc1` is busy.

| Node | Role | Addresses |
|---|---|---|
| `pc1` | staff laptop: browses, and runs a sync tool that sends uploads to `srv` on User Datagram Protocol (UDP) port 6000 | `10.1.0.10/24` |
| `ph1` | IP phone, in a call with `srv` (voice on UDP port 5004, marked Expedited Forwarding (EF) by the phone) | `10.1.1.20/24` |
| `br1` | the branch's Software-Defined WAN (SD-WAN) edge | staff LAN `10.1.0.1`, voice LAN `10.1.1.1`, guest segment `10.1.2.1`, private WAN `172.16.1.2`, broadband `203.0.113.2` |
| `hq` | head office's edge, and the company's way out to the Internet | LAN `10.0.0.1`, private WAN `172.16.0.2`, broadband `198.51.100.2` |
| `srv` | head office's server | `10.0.0.10/24` |
| `video`, `payroll`, `docs` | three Software as a Service (SaaS) apps on "the Internet" | `192.0.2.10`, `.18`, `.26` |
| `web` | the lab's Domain Name System (DNS) server, and a news site | `192.0.2.53` |
| `ids` | the branch's classifier (used from `apps-steer-sni` on), and its flow collector in `apps-steer-flows` | `10.1.9.2` |
| `gst1` | a visitor's laptop on `br1`'s guest segment, `eth6` (used from `apps-steer-breakout` on) | `10.1.2.10/24` |

The users in the voice team say calls crackle when the broadband is busy. The network team wants voice on
the private line, always. In this series you teach `br1` to recognize applications in five ways; this lab
uses the simplest one: the mark the phone puts on its own packets.

## Concepts for this lab

### The DSCP field, and EF

Every IPv4 packet carries a byte that RFC 2474 §3 redefines: its upper six bits are the DSCP, "used as a
codepoint (DSCP) to select the" per-hop behavior a packet gets, that is, how each router on the way
treats it. RFC 4594, the guideline for Differentiated Services (DiffServ) classes, names EF, binary `101110` (decimal 46), as the DSCP for "IP
Telephony bearer": the voice packets of a call. Written as the whole byte, as tools often print it, EF is
`0xb8` (46 × 4). `ph1` sets EF on every voice packet it sends, as phones do.

Why a mark in the header at all? The DiffServ architecture chose it for scalability: complex
classification and conditioning happen "only at network boundary nodes", and inside the network
packets are treated by their mark, so "per-application flow or per-customer forwarding state need not be
maintained within the core of the network" ([RFC 2475 §1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1)).

The byte it uses is an old one, the Type of Service (TOS) byte, so tools that still think in TOS bytes
print EF as a whole byte rather than as 46.

What EF promises is short queues, and it can keep that promise only while the EF arrival rate stays below the
rate the router serves EF at, "over long and short time intervals"
([RFC 3246 §1](https://www.rfc-editor.org/rfc/rfc3246.html#section-1)). Every packet wrongly marked EF eats into
that rate, which is why the rest of this lab is about who may set the mark.

### One decision per flow: ct mark, meta mark, a table per class

`br1` routes packets, but the decision "this is voice" is about a flow. Linux keeps a table of flows,
**conntrack**, and each entry has a 32-bit **ct mark** that a rule can set (the kernel declares it as a 32-bit
integer in its conntrack header). Each packet also has its own **meta mark**, which nft(8) lists as "Packet mark".
It is kernel bookkeeping, not a header field, so it stays on this router.

`ip rule` reads the packet's mark and
picks a routing table: `ip rule add fwmark 0x10 table 100` sends every packet marked `0x10` to table 100,
whose only route will be "default into `wgm`". The `ip-rule(8)` manual lists `fwmark` among the selectors
a rule can match.

So the chain of events for each packet arriving from a LAN is:

1. **classify**: if the packet is EF, write `0x10` into its flow's ct mark;
2. **restore**: copy the flow's ct mark onto the packet (`meta mark set ct mark`);
3. **route**: `ip rule` sees mark `0x10` and looks the destination up in table 100.

A **hook** is a point in a packet's way through the kernel where rules can run; prerouting is the one before the
routing decision. nftables runs chains attached to the same hook in order of their **priority**, lowest first. The nftables
wiki lists the named priorities; `mangle` is -150, before routing and before Network Address Translation's (NAT's) `dstnat` at -100. This
lab uses three chains on the prerouting hook so that their order is visible in their names:

| Chain | Priority | Does |
|---|---|---|
| `trust` | `mangle - 10` | Task 2: decides which marks to believe |
| `classify` | `mangle` | sets the flow's class (ct mark) |
| `restore` | `mangle + 10` | copies the class onto each packet (meta mark) |

`restore` matches only packets that arrive on a LAN port. Replies from head office come in on a tunnel,
carry no mark, and are routed by the main table to the LAN, which is what they need.

### Trusting a mark

A mark is decided by whoever sends the packet. RFC 2474 §7.1 calls a sender that marks its own traffic
better than it should "theft of service", and says boundary nodes "MUST ensure that all traffic entering
the domain is marked with codepoint values appropriate to the traffic and the domain, remarking the
traffic with new codepoint values if necessary".

RFC 4594 says the same of devices on the user's
side: their marking "SHOULD be verified at ingress". `br1` is that boundary. It can believe EF from the
phones' own segment and from nowhere else.

The EF specification adds a defense of its own. Its security section says the edge of a domain "SHOULD
strictly police all EF marked packets to a rate negotiated with the adjacent upstream domain", and drop the
excess ([RFC 3246 §3](https://www.rfc-editor.org/rfc/rfc3246.html#section-3)). This lab re-marks instead of
policing: a laptop's EF becomes the default, so its traffic still flows, only not as voice. The Part 2 output
shows the difference as the laptop's flow entry with mark 0.

| Mark (DSCP) | Name | Byte (Type of Service, TOS) | Where it means voice here |
|---|---|---|---|
| 46 | EF | `0xb8` | only from `eth5`, the phones' segment |
| 0 | default | `0x00` | everything else; what a re-marked packet gets |

## Part 1: voice on the private line

```show
title: The phone's EF mark becomes a path
text: Step through one voice packet from ph1 being classified on br1 and sent into wgm.
simulate:
  - caption: ph1 sends a voice packet to srv, UDP port 5004, with DSCP EF in its IP header. The phone set the mark itself.
    send:
      - {from: ph1, to: br1, label: "voice · EF", color: "#2b8a3e", pdu: {proto: "UDP", Dst address: "10.0.0.10", Dst port: "5004", DSCP: "EF (46)"}}
  - caption: br1's classify chain sees EF and writes 0x10 into the flow's conntrack entry. The restore chain copies 0x10 onto the packet.
    ports: {br1:eth5: {text: "ct mark 0x10", tone: ok}}
  - caption: ip rule sends mark 0x10 to table 100, whose default route is wgm, the tunnel over the private WAN.
    send:
      - {path: [br1, mpls, hq, srv], label: "voice · wgm", color: "#2b8a3e"}
  - caption: Every later packet of the call finds the same mark in the flow's entry and takes the same path.
    send:
      - {path: [ph1, br1, mpls, hq, srv], label: "voice", color: "#2b8a3e"}
```

**Predict.** Before you change anything, which tunnel does the call use now? (Hint: `ip route` on `br1`
shows the default route.)

Look first:

```bash on:br1
ip route show default
conntrack -L -p udp --dport 5004
```

```text
default nhid 36 proto bgp metric 20
	nexthop via 10.201.0.2 dev wgm weight 1
	nexthop via 10.202.0.2 dev wgi weight 1
```

Two next hops, one per tunnel: Equal-Cost Multipath (ECMP), as in `wan-sd-wan-by-hand`. The kernel hashes
each flow onto one of them, so the call may be on either tunnel, and nothing says it must be the private
line. Its conntrack entry ends in `mark=0`.

**Task 1.** On `br1`, make a table for the classes, a chain that classifies EF from the LANs, and a chain
that restores the mark onto every LAN packet; then the voice table and its rule:

```bash on:br1
nft add table inet steer
nft add chain inet steer classify '{ type filter hook prerouting priority mangle; }'
nft add rule inet steer classify iifname '{ "eth1", "eth5" }' ip dscp ef ct mark set 0x10 counter
nft add chain inet steer restore '{ type filter hook prerouting priority mangle + 10; }'
nft add rule inet steer restore iifname '{ "eth1", "eth5" }' meta mark set ct mark
ip route replace default dev wgm table 100
ip rule add fwmark 0x10 table 100 priority 100
```

| Part | Meaning |
|---|---|
| `table inet steer` | a table for both IPv4 and IPv6 (`inet`), named `steer` |
| `type filter hook prerouting priority mangle` | run on every packet as it arrives, before routing, at priority -150 |
| `iifname '{ "eth1", "eth5" }'` | only packets that came in on a LAN port |
| `ip dscp ef` | whose DSCP is EF |
| `ct mark set 0x10` | write 0x10 into the flow's conntrack entry |
| `counter` | count the packets that matched, so you can see the rule work |
| `meta mark set ct mark` | give this packet its flow's mark |
| `ip rule add fwmark 0x10 table 100 priority 100` | packets marked 0x10 are looked up in table 100; rules are tried by priority, lowest first, and `main` is 32766 |

Now look again:

```bash on:br1
conntrack -L -p udp --dport 5004
ip route get 10.0.0.10 from 10.1.1.20 iif eth5 mark 0x10
```

```text
udp      17 119 src=10.1.1.20 dst=10.0.0.10 sport=40000 dport=5004 src=10.0.0.10 dst=10.1.1.20 sport=5004 dport=40000 [ASSURED] mark=16 use=1
10.0.0.10 from 10.1.1.20 dev wgm table 100 mark 0x10
    cache iif eth5
```

### What happened

The call's entry now says `mark=16`: conntrack prints the mark in decimal, and 16 is `0x10`. `ip route get`
asks the kernel what it would do with a packet like the phone's, and the answer is `dev wgm table 100`. The
call is on the private line whatever the ECMP hash says. The call never stopped: the rule acts on each
packet, and the next packet of the running call was already classified.

Now look at the laptop's sync tool:

```bash on:br1
conntrack -L -p udp --dport 6000
nft list chain inet steer classify
```

```text
udp      17 29 src=10.1.0.10 dst=10.0.0.10 sport=46000 dport=6000 [UNREPLIED] src=10.0.0.10 dst=10.1.0.10 sport=6000 dport=46000 mark=16 use=1
table inet steer {
	chain classify {
		type filter hook prerouting priority mangle; policy accept;
		iifname { "eth1", "eth5" } ip dscp ef ct mark set 0x00000010 counter packets 122 bytes 41416
	}
}
```

The laptop's uploads are in the voice class too. Its sync tool marks its own packets EF, and `br1` believed
it. Ten 1,000-byte packets a second now share the private line with the calls.

```quiz
question: "Why does the call keep its path even though ECMP could hash it onto wgi?"
choices:
  - text: "The packet's mark sends it to table 100 before the main table is ever looked at"
    correct: true
    why: "ip rule priority 100 comes before main (32766). Table 100 has one route, into wgm, so the ECMP route in main is never consulted for marked packets."
  - text: "BGP moved the default route to wgm"
    why: "BGP's routes are unchanged: main still has both next hops. Only marked packets skip it."
  - text: "WireGuard reads the DSCP and picks the tunnel"
    why: "WireGuard carries whatever the routing table sends into it. The choice was made by ip rule."
```

## Part 2: re-mark what a laptop marks itself

```show
title: Two EF marks, one believed
text: Step through br1 deciding which EF marks to trust.
simulate:
  - caption: The laptop's sync tool sends an upload marked EF, the same mark the phone uses.
    send:
      - {from: pc1, to: br1, label: "upload · EF", color: "#e8590c", pdu: {proto: "UDP", Dst port: "6000", DSCP: "EF (46)"}}
  - caption: The trust chain runs first. pc1 is on the staff LAN, eth1, where EF isn't believed, so it sets the DSCP back to 0.
    ports: {br1:eth1: {text: "EF → 0", tone: warn}}
  - caption: The classifier sees DSCP 0, sets no class, and the upload takes the ordinary path.
    send:
      - {path: [br1, inet, hq, srv], label: "upload · default", color: "#868e96"}
  - caption: The phone's packets come in on eth5, the phones' segment. The trust chain leaves them alone, and they stay on wgm.
    send:
      - {path: [ph1, br1, mpls, hq, srv], label: "voice · EF", color: "#2b8a3e"}
```

**Predict.** You add a rule that re-marks EF on `eth1`. The sync tool's flow already has `mark=16` in its
conntrack entry. Will it leave the voice class at once?

**Task 2.** On `br1`, add a chain that runs before the classifier and sets EF from the staff LAN back to
the default; then remove the sync tool's existing entry, so its flow is classified again:

```bash on:br1
nft add chain inet steer trust '{ type filter hook prerouting priority mangle - 10; }'
nft add rule inet steer trust iifname "eth1" ip dscp ef ip dscp set cs0 counter
conntrack -D -s 10.1.0.10 -p udp
```

| Part | Meaning |
|---|---|
| `priority mangle - 10` | -160: before `classify`, so the classifier sees the corrected mark |
| `iifname "eth1" ip dscp ef` | EF packets from the staff LAN |
| `ip dscp set cs0` | set the DSCP to 0 (class selector 0, the default) |
| `conntrack -D -s 10.1.0.10 -p udp` | delete the conntrack entries of the laptop's UDP flows; the next packet makes a new one |

```bash on:br1
nft list chain inet steer trust
conntrack -L -p udp --dport 6000
conntrack -L -p udp --dport 5004
```

```text
table inet steer {
	chain trust {
		type filter hook prerouting priority mangle - 10; policy accept;
		iifname "eth1" ip dscp ef ip dscp set cs0 counter packets 22 bytes 22616
	}
}
udp      17 29 src=10.1.0.10 dst=10.0.0.10 sport=46000 dport=6000 [UNREPLIED] src=10.0.0.10 dst=10.1.0.10 sport=6000 dport=46000 mark=0 use=1
udp      17 119 src=10.1.1.20 dst=10.0.0.10 sport=40000 dport=5004 src=10.0.0.10 dst=10.1.1.20 sport=5004 dport=40000 [ASSURED] mark=16 use=1
```

### What happened

The upload's new entry says `mark=0`, and the call still says `mark=16`. The trust chain's counter keeps
rising: the sync tool hasn't changed, `br1` just doesn't believe it any more. And the answer to the
Predict: no. A ct mark stays on its entry until something changes it or the entry goes, and the trust
chain only changes the packets' DSCP.

Without the `conntrack -D`, the upload would have kept `mark=16`,
and so its path, for as long as it kept sending. Every change to a classifier has this question attached:
what happens to the flows that are already running?

The re-marked packets also leave `br1` without EF, so head office's queues treat them as ordinary traffic
too, which is what RFC 2474 §7.1 asks a boundary to ensure.

```quiz
question: "A new laptop app marks its packets AF41 (DSCP 34), a code point of RFC 4594's multimedia conferencing class. With this lab's rules, what does br1 do with them?"
choices:
  - text: "Nothing: the trust chain re-marks only EF, and the classifier classifies only EF"
    correct: true
    why: "Both rules match EF only. AF41 passes through unchanged and is routed by the main table. A real edge would re-mark every code point it doesn't trust from that port, not just EF."
  - text: "It puts them in the voice class, like EF"
    why: "The classifier's rule says ip dscp ef; AF41 doesn't match it."
  - text: "It drops them"
    why: "None of the chains drops anything; their policy is accept."
```

## Summary

- The DSCP is six bits in the IP header, and EF (46) is the code point for the voice packets of a call.
- A router routes packets, but a class belongs to a flow, so you wrote the decision once into the flow's conntrack entry (the ct mark) and copied it onto every packet (the meta mark).
- An ip rule read the packet's mark and sent the voice class to a table of its own, whose only route is the private line. The two equal routes in the main table no longer mattered to the call.
- Chain priorities set the order of work: trust, then classify, then restore, all before routing.
- Whoever sends a packet sets its mark, so the edge believes EF only from the phones' segment and re-marks the staff LAN's EF to the default.
- Re-marking changes packets, not flows already classified. The laptop's upload left the voice class only after you deleted its conntrack entry.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DSCP | The upper six bits of a byte in every IPv4 header, which select how routers treat the packet | The DSCP field, and EF |
| EF (Expedited Forwarding) | DSCP 46, the code point for a call's voice packets; the whole byte reads 0xb8 | The DSCP field, and EF |
| Conntrack | Linux's table of flows, with one entry per flow | One decision per flow: ct mark, meta mark, a table per class |
| Ct mark | A 32-bit number kept in a flow's conntrack entry; here it holds the flow's class | One decision per flow: ct mark, meta mark, a table per class |
| Meta mark | A number the kernel keeps with one packet; it is not a header field and stays on the router | One decision per flow: ct mark, meta mark, a table per class |
| Priority | The number that orders chains on the same hook, lowest first | One decision per flow: ct mark, meta mark, a table per class |
| Re-marking | Writing a new DSCP into a packet whose mark isn't trusted | Trusting a mark |
| Boundary node | The router where traffic enters a network, which must make sure its marks are appropriate | Trusting a mark |

## Verify

```console
labctl check apps-steer-dscp
```

## Security lens

- A trusted mark is a privilege. Any device that can put packets on the phones' segment can claim the voice
  path, so that segment needs its own access control: phones only, by port or by 802.1X, as in the
  switching labs.
- Re-marking is the defense RFC 2474 asks for. Without it, a single misconfigured (or greedy) laptop can take
  the voice path and the voice queue, and the calls suffer first.
- The DSCP of the inner packet doesn't reach the providers. The kernel's WireGuard (Linux 6.8, the version
  this lab runs) sets the outer header's DSCP to 0 and copies only the Explicit Congestion Notification (ECN)
  bits, so the `mpls` provider sees no EF at all. `sdwan-paths` marks the outer header where a provider sells
  classes of service.

## Further consideration

1. The phones are on their own segment here. In many branches, phones and laptops share a port (the laptop
   plugs into the phone). What would you trust then: the source address, the port number, or something else?
2. Steering voice to the private line protects it from broadband congestion, but what if the private line
   itself is slow today? `sdwan-paths` measures both and moves classes; how would that fit with a fixed
   table 100?

## Reference

- [RFC 2474 §3, §7.1](https://www.rfc-editor.org/rfc/rfc2474.html#section-7.1): the DSCP field, superseding the IPv4 TOS octet; theft of service and re-marking at boundary nodes (Introduction, Concepts, Part 2)
- [RFC 4594](https://www.rfc-editor.org/rfc/rfc4594.html): EF for telephony; verifying user-device marks at ingress; [§4.3](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.3), AF41 in the multimedia conferencing class (Concepts, Part 2 quiz)
- [RFC 2475 §1](https://www.rfc-editor.org/rfc/rfc2475.html#section-1): the DiffServ architecture, classification at boundary nodes, no per-flow state in the core (Introduction, Concepts)
- Microsoft, [Implement Quality of Service in Microsoft Teams](https://learn.microsoft.com/en-us/microsoftteams/qos-in-teams) (page updated 12 November 2026): DSCP 46 (EF) recommended for audio, hard-coded EF on Mac and mobile clients (Introduction)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): the EF per-hop behavior, §1 (service rate above arrival rate), §3 (police EF at the domain edge) (Concepts)
- [Linux kernel nf_conntrack.h](https://github.com/torvalds/linux/blob/master/include/net/netfilter/nf_conntrack.h): the conntrack entry's mark field is a 32-bit integer (Part 1)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `ct mark`, `meta mark`, `ip dscp` (Parts 1–2)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): the named priorities, `mangle` -150 (Concepts)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark`, rule priorities (Part 1)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): listing and deleting flow entries (Parts 1–2)
- [Linux v6.8 drivers/net/wireguard/send.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/drivers/net/wireguard/send.c?h=v6.8): the outer header's DSCP is 0, only ECN is copied (Security lens)
- Lab runs on Dec 24: the conntrack, `ip route get` and `nft list` outputs above
