# Zones and default deny

## Introduction

**Recap.** `security-firewalls-stateful`, the first lab of this series, told where packet filters
and netfilter came from, and made fw stateful: it accepts replies to conversations staff started and
drops the rest. This lab decides which conversations may start at all.

**What zones are and the problem they solve.** A flat list of rules per address grows with every
subnet and soon nobody can read it. A **zone** is a group of interfaces whose networks get the same
trust, and a policy is written per pair of zones instead. Concepts shows what that buys and what it
costs.

**Default deny.** Behind the zone pairs sits the rule that anything not allowed is dropped. The
United States National Institute of Standards and Technology (NIST) firewall guide, Special
Publication (SP) 800-41, explains why that is safer than allowing everything not forbidden, and
Concepts gives its reason
([NIST SP 800-41 Rev. 1 §4](https://csrc.nist.gov/pubs/sp/800/41/r1/final)).

**Where this lab fits.** The second of four labs in the firewall series. You give fw a policy per
zone pair, then close fw itself to everyone but the staff network. `security-firewalls-nat` adds the
published web server as one more pair, and `security-firewalls-logging` records what the default
deny drops.

## Before you start

- The lab before this one, "Stateless rules and connection tracking": a stateful rule set that drops
  invalid packets, accepts established and related ones, and has a drop policy. This lab starts from
  that rule set.
- The difference between a packet routed through fw (the forward hook) and one addressed to fw itself
  (the input hook). Part 2 depends on it and explains it again.

## Scenario

fw is stateful now, but its policy is a flat list that only knows the inside and the Internet. The
web server in the demilitarized zone (DMZ) can't be reached by staff, can't fetch its updates, and
nothing written down says what the DMZ may never do. In this lab you give fw a **zone** policy, then
close fw itself to everyone but the staff network.

| Zone | fw interface | Network | Hosts |
|---|---|---|---|
| inside | eth1 | `192.168.1.0/24` | `pc1` `192.168.1.10` |
| DMZ | eth2 | `192.168.2.0/24` | `web` `192.168.2.10`, on Transmission Control Protocol (TCP) ports 22, 80 and 443 |
| outside | eth3 | `203.0.113.0/24` | `inet` `203.0.113.10` |

## Concepts for this lab

### Zones: trust follows the interface

A **zone** is a group of interfaces whose networks get the same trust. Instead of writing rules per
address, you write a policy per **zone pair**: what may start from zone A toward zone B. Three zones
give six one-way pairs, and each gets a short, readable chain. It's how most commercial firewalls
are built (Juniper's firewall zones and policies, Cisco zone-based firewall, Palo Alto zones).

Think of an office building. The lobby (outside) is open to anyone, the meeting rooms by the lobby
(DMZ) take visitors, and the offices (inside) need a badge. Visitors can reach a meeting room;
someone in a meeting room can't wander into the offices; staff can go anywhere they need.

What zones buy is rules that outlive the network's addresses. Because a policy names zones, not
subnets, an administrator can add a subnet or an interface to a zone and it is covered by the
policies the zone already has; only rules that list specific addresses still need editing
([Wikipedia: Firewall (computing), Zones](https://en.wikipedia.org/wiki/Firewall_(computing)#Zones)).
The cost is that the interface becomes a statement of trust. Plug a lab bench into an interface of
the inside zone and it is trusted like staff, with no rule changed.

| From \ to | inside | DMZ | outside |
|---|---|---|---|
| **inside** | — | Secure Shell (SSH) and web, ping | web, ping |
| **DMZ** | **never** | — | web (updates) |
| **outside** | never | only the published service (next lab) | — |

Why may the DMZ never start a connection inward? Because the DMZ holds the servers the Internet
talks to, and those are the ones that get broken into. If the web server is compromised, the
attacker lands in the DMZ; a "DMZ to inside: deny" policy is what keeps them there. Replies to
connections staff opened still flow back, since they are `established`.

```show
title: fw finds the zone pair
text: "The ingress and egress interfaces decide which chain judges a packet. Run pc1 browses inet to watch the real request leave fw on eth3, outside."
live: {link: "fw:eth3", filter: "HTTP"}
start:
  ports:
    fw:eth1: {text: "inside", tone: info}
    fw:eth2: {text: "dmz", tone: info}
    fw:eth3: {text: "outside", tone: warn}
simulate:
  - caption: pc1's request enters on eth1 (inside) and leaves on eth3 (outside). The pair inside, outside picks the inside_to_outside chain.
    send:
      - {path: [pc1, fw, inet], label: "inside → outside", color: "#2b8a3e"}
  - caption: web's packet to pc1 enters on eth2 (dmz) and would leave on eth1 (inside). No chain exists for that pair, so the default applies.
    send:
      - {from: web, to: fw, label: "dmz → inside", color: "#c92a2a", drop: "no zone pair: default deny"}
```

<details class="deeper"><summary>Going deeper: zones on other platforms</summary>

Commercial firewalls make the zone a first-class object, and their defaults differ, which matters
when you move a policy between them. Two documented examples:

- **Cisco Internetwork Operating System (IOS) zone-based policy firewall**, from Cisco's design
  guide. Traffic between interfaces in the same zone flows by default. Traffic between zones is
  blocked unless a zone-pair policy allows it. An interface in a zone can't talk to one that is in
  no zone. The router's own `self` zone is the exception to default deny: traffic to and from the
  router is allowed until you write a policy for it.
- **Junos security zones**, from Juniper's SRX documentation. Policies are written per context, a
  `from-zone` and `to-zone` pair, and each is an ordered list. Traffic *to the device itself* is
  dropped by default. You enable it per zone or per interface with `host-inbound-traffic`
  `system-services` and `protocols`.

So "traffic to the firewall" is open by default on one platform and closed on the other: always
check. In nftables a zone is whatever your rules say it is, here the interface name, and Part 2
writes the firewall's own input policy explicitly.
</details>

### Default deny

**Default deny** means everything not explicitly allowed is dropped: the chain's `policy drop`. It
turns a forgotten rule into a support ticket ("I can't reach X") instead of a hole nobody notices.
The opposite, default allow with a list of blocks, fails open every time someone forgets.

The National Institute of Standards and Technology (NIST) firewall guide, Special Publication (SP)
800-41, gives the reason in one line: hosts, networks, protocols and applications keep changing, so
a policy that blocks everything not expressly permitted is safer than one that permits everything
not expressly forbidden.

SP 800-41 adds a side benefit, less unneeded traffic on the network
([NIST SP 800-41 Rev. 1 §4](https://csrc.nist.gov/pubs/sp/800/41/r1/final)).

A block list has to predict every new service someone might start; an allow list only has to know
the services the organization actually uses. The price is the support ticket above: every new
application needs a rule before it works, and the firewall team becomes part of every rollout.

### Verdict maps and named sets

nftables can pick a chain with one lookup. A **verdict map** maps a key to an action. Here the key
is the pair (input interface, output interface), written `iifname . oifname`. The dot joins two
values into one key:

```text
map zones {
	type ifname . ifname : verdict
	elements = { "eth1" . "eth2" : jump inside_to_dmz, ... }
}
...
iifname . oifname vmap @zones
```

`jump` runs that chain. If nothing in it accepts, control returns to the forward chain, which ends
at the drop policy. A pair missing from the map never jumps anywhere, so it is denied.

A **named set** (`set web_ports`) is a list several rules can share. Change it once and every rule
follows.

<details class="deeper"><summary>Going deeper: how nftables evaluates sets, maps and jumps</summary>

A rule list is checked line by line, so a packet that matches the last of many rules is compared
with all of them. Sets and maps replace that with one lookup. Set flags describe what the set holds:
`interval` for ranges and prefixes, `dynamic` for sets the packet path adds to, `timeout` for
elements that expire, `constant` for sets that never change. nftables picks the implementation; a
set's `policy memory` asks for a smaller one instead of the faster default. A concatenated key like
`iifname . oifname` is the two values joined and looked up together.

Control flow has three verbs. `jump chain` runs the chain and, if it ends without a verdict, comes
back to the next rule. `goto chain` runs it without storing a return point, so when that chain ends,
evaluation resumes after the most recent `jump`, or, if there was none, the base chain's policy
applies. `return` ends the current chain early. A
regular chain like `inside_to_dmz` has no policy of its own; only base chains (those with a `hook`)
do.

`iifname` compares the interface name, so the rule can be added before the interface exists, but stops
matching if the interface is renamed. `iif` compares the kernel's interface index: the interface
must exist when the rule is loaded, and the rule keeps matching after a rename.
</details>

```mermaid
flowchart TD
  P[packet to forward] --> I{ct state invalid?}
  I -- yes --> D[drop, count]
  I -- no --> E{established or related?}
  E -- yes --> A[accept]
  E -- no --> M{"iifname . oifname in @zones?"}
  M -- yes --> C[jump to that zone pair's chain]
  M -- no --> X[policy drop]
  C -- no rule accepts --> X
```

## Part 1 — A policy per zone pair

In this Part you give each pair of zones its own chain. Step through four connections meeting that policy before you build it:

```show
title: The zone policy at work
text: "See it before you build it; you make it real in Task 1. Run pc1 reaches web and web tries to open pc1 to watch the real connections on web's link."
live: {link: "fw:eth2", filter: "TCP"}
start:
  ports:
    fw:eth1: {text: "inside", tone: ok}
    fw:eth2: {text: "DMZ", tone: warn}
    fw:eth3: {text: "outside", tone: bad}
tables:
  "fw: zones map":
    columns: [pair, chain]
    rows:
      - ["eth1 . eth3", inside_to_outside]
      - ["eth1 . eth2", inside_to_dmz]
      - ["eth2 . eth3", dmz_to_outside]
simulate:
  - caption: pc1 opens web's page. The pair eth1 . eth2 jumps to inside_to_dmz, which accepts TCP 80.
    send:
      - {path: [pc1, fw, web], label: "SYN :80", color: "#e8590c"}
  - caption: web's answer is established, so the second rule accepts it before the map is even read.
    send:
      - {path: [web, fw, pc1], label: "SYN-ACK", color: "#c2255c"}
  - caption: web fetches an update from the Internet. The pair eth2 . eth3 jumps to dmz_to_outside, which accepts TCP 80.
    send:
      - {path: [web, fw, inet], label: "SYN :80", color: "#e8590c"}
  - caption: A compromised web tries to open pc1. eth2 . eth1 isn't in the map, so the packet falls to the drop policy.
    send:
      - {from: web, to: fw, label: "SYN → pc1:22", color: "#c92a2a", drop: "no zone pair"}
```

**Predict.** Right now, which of these work: pc1 to web on TCP 80, web to `inet` on TCP 80, web to
pc1 on TCP 22? Run **pc1 reaches web** and **web tries to open pc1** in **Tests** to check.

All three fail: the forward chain only knows inside to outside. Two of them should work.

**Task 1.** Rebuild fw's `inet fw` table with a named set of web ports, one chain per allowed zone
pair, and a verdict map that picks the chain:

```bash on:fw
nft -f - <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  set web_ports {
    type inet_service
    elements = { 80, 443 }
  }
  chain inside_to_outside {
    tcp dport @web_ports accept
    icmp type echo-request accept
  }
  chain inside_to_dmz {
    tcp dport { 22, 80 } accept
    icmp type echo-request accept
  }
  chain dmz_to_outside {
    tcp dport @web_ports accept
  }
  map zones {
    type ifname . ifname : verdict
    elements = {
      "eth1" . "eth3" : jump inside_to_outside,
      "eth1" . "eth2" : jump inside_to_dmz,
      "eth2" . "eth3" : jump dmz_to_outside
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid counter drop
    ct state established,related accept
    iifname . oifname vmap @zones
  }
}
NFT
nft list map inet fw zones
```

```vendors
junos:
  cmd: |
    set security zones security-zone inside interfaces ge-0/0/1
    set security zones security-zone DMZ interfaces ge-0/0/2
    set security zones security-zone inside address-book address inside-net 192.168.1.0/24
    set security zones security-zone DMZ address-book address web 192.168.2.10/32
    set security policies from-zone inside to-zone DMZ policy inside-to-dmz match source-address inside-net
    set security policies from-zone inside to-zone DMZ policy inside-to-dmz match destination-address web
    set security policies from-zone inside to-zone DMZ policy inside-to-dmz match application junos-http
    set security policies from-zone inside to-zone DMZ policy inside-to-dmz then permit
    show security policies
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.1x46/topics/example/security-srx-device-zone-and-policy-configuring.html
```

Run **pc1 reaches web** and **web tries to open pc1**. Then, on `web`, run
`curl -s -m 3 http://203.0.113.10/` to fetch a page from the Internet.

**pc1 reaches web** now gets the page and the SSH port:

```text
hello from web
web tcp/22
```

**web tries to open pc1** still fails:

```text
no answer: blocked
```

### What happened

pc1's synchronize (SYN) packet to web arrives on eth1 and leaves on eth2. So the lookup key is
`"eth1" . "eth2"`, which jumps to `inside_to_dmz`, where TCP 80 and 22 are accepted.

web's attempt to open pc1 has the key `"eth2" . "eth1"`, which isn't in the map. The vmap does
nothing, and the packet reaches the end of the forward chain and its drop policy. You wrote no
"deny" rule at all: the policy denies what the map doesn't name. Adding a zone pair later is one
map element and one chain.

```quiz
question: "web tries to open pc1 on TCP 22. What drops the packet?"
choices:
  - text: "The forward chain's drop policy: the pair eth2 . eth1 isn't in the zones map, so nothing accepts it"
    correct: true
    why: "A missing pair never jumps anywhere and the packet falls through to the policy."
  - text: "The dmz_to_outside chain"
    why: "That chain only runs for the pair eth2 . eth3; this packet's egress interface is eth1."
  - text: "The ct state invalid rule"
    why: "A SYN that opens a new flow is a valid new packet, not an invalid one."
```

## Part 2 — The firewall protects itself

### The problem

The forward chain only sees packets fw routes *through* itself. Internet Protocol (IP) packets
addressed *to* fw, such as a ping to `203.0.113.1` or an SSH login, go to the **input hook**
instead. No chain sits there yet, so fw answers anyone. A firewall that anybody on the Internet can
probe or log in to is the first target.

```show
title: Input versus forward
text: "The same ping, two destinations, two hooks. Run inet pings pc1, then fw to watch the real pings arrive at fw."
live: {link: "fw:eth3", filter: "ICMP"}
simulate:
  - caption: inet pings pc1 through fw. The packet is routed, so the forward chain judges it, and drops it (outside to inside isn't in the map).
    send:
      - {from: inet, to: fw, label: "ping → pc1", color: "#c92a2a", drop: "forward: no pair"}
  - caption: inet pings fw itself. The packet goes to the input hook. With no input chain, fw answers.
    send:
      - {from: inet, to: fw, label: "ping → fw", color: "#e8590c"}
      - {from: fw, to: inet, label: "reply", color: "#c2255c", at: 0.8}
  - caption: After Task 2, the input chain's policy drops it; only eth1 may ping or reach SSH on fw.
    send:
      - {from: inet, to: fw, label: "ping → fw", color: "#c92a2a", drop: "input: policy drop"}
      - {from: pc1, to: fw, label: "ping → fw", color: "#e8590c", at: 0.8}
```

**Predict.** If you add an input chain with `policy drop` and only the inside rules below, will
pc1's ping of fw still work? Will fw still be able to resolve its neighbors' Media Access Control (MAC) addresses with
the Address Resolution Protocol (ARP)?

**Task 2.** Add a separate table, `inet fw_local`, with an input chain: default deny, loopback and
established traffic allowed, ping and SSH only from the inside zone:

```bash on:fw
nft -f - <<'NFT'
table inet fw_local
delete table inet fw_local
table inet fw_local {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state invalid drop
    ct state established,related accept
    iifname "eth1" icmp type echo-request accept
    iifname "eth1" tcp dport 22 accept
  }
}
NFT
```

```vendors
junos:
  cmd: |
    set security zones security-zone inside interfaces ge-0/0/1 host-inbound-traffic system-services ping
    set security zones security-zone inside interfaces ge-0/0/1 host-inbound-traffic system-services ssh
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/security-edit-system-service-interface-host-inbound-traffic.html
```

From `inet`, `ping -c 2 -W 1 203.0.113.1`; from `pc1`, `ping -c 2 -W 1 192.168.1.1`.

### What happened

`inet`'s pings now get no answer. They arrive on eth3, no rule accepts them, and the input policy
drops them. pc1's pings arrive on eth1 and match the echo-request rule.

ARP still works, because ARP isn't IP. The `inet` family's hooks only see IPv4 and IPv6 packets,
so a policy here can't cut fw off from its neighbors. `iif "lo" accept` matters the other way round:
fw's own programs talk to each other over loopback, and a default-deny input chain would
break them.

```quiz
question: "After Task 2 fw drops inet's pings, yet still resolves its neighbors with ARP. Why?"
choices:
  - text: "The inet family's hooks only see IPv4 and IPv6 packets, and ARP isn't IP"
    correct: true
    why: "ARP is its own protocol below IP, so an input chain in table inet never sees it."
  - text: "ARP goes through the forward hook, not the input hook"
    why: "ARP isn't routed at all; it never reaches the forward hook either."
  - text: "iif lo accept lets ARP in"
    why: "ARP for neighbors arrives on eth1, eth2 and eth3, not on loopback."
```

<details class="deeper"><summary>Going deeper: two tables on one hook, and IPv6's neighbors</summary>

fw now has two tables, and both can register chains on the same hook. The kernel runs every base
chain on a hook in priority order, and the rules combine strictly: **an `accept` ends only the
chain it is in**, and the packet goes on to the next base chain; **a `drop` anywhere is final**. A
packet survives the hook only if every base chain on it lets it through. That's why two
independently written tables can't loosen each other, only tighten.

The ARP argument above is true for IPv4 only. IPv6 finds its neighbors with Neighbor Discovery,
which is Internet Control Message Protocol for IPv6 (ICMPv6) and therefore *is* seen by an `inet`
table. A default-deny input chain on a dual-stack firewall must allow neighbor solicitations and
advertisements (and router advertisements, if the box learns its address from them), or IPv6 dies
quietly later, once the existing neighbor cache entries go stale and can't be refreshed:

```text
icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, nd-router-advert } accept
```

Request for Comments (RFC) 4890 §4.4.1 lists the ICMPv6 messages to a device that must not be
dropped. They include Packet Too Big, which IPv6 Path Maximum Transmission Unit (MTU) Discovery
depends on.
</details>

## Summary

- A zone is a group of interfaces whose networks get the same trust. You write one policy per zone
  pair, in each direction, instead of rules per address.
- Because a policy names zones, it outlives the network's addresses. The cost is that whatever is
  plugged into an interface gets that zone's trust.
- The DMZ may never start a connection toward the inside, because the servers the Internet talks to
  are the ones that get broken into. Replies to staff still flow back.
- Default deny drops everything not explicitly allowed, so a forgotten rule becomes a support ticket
  instead of an unnoticed hole.
- You built one chain per allowed zone pair and picked it with a verdict map. A pair missing from the
  map is denied without any deny rule.
- Traffic addressed to the firewall itself meets the input hook, not the forward hook, so it needs its
  own default-deny chain. You closed fw to everyone but the inside zone.
- ARP still works behind that chain because it isn't IP. IPv6 neighbor discovery is, so a dual-stack
  firewall must allow it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Zone | a group of interfaces whose networks get the same trust | Zones: trust follows the interface |
| Zone pair | a from-zone and a to-zone, in one direction, with its own policy | Zones: trust follows the interface |
| DMZ | the zone for servers the Internet may reach, which may never open connections inward | Zones: trust follows the interface |
| Default deny | everything not explicitly allowed is dropped | Default deny |
| Verdict map | a lookup from a key, here the input and output interface, to an action | Verdict maps and named sets |
| Named set | a list that several rules share, changed in one place | Verdict maps and named sets |
| Jump | runs another chain, then comes back if that chain gave no verdict | Verdict maps and named sets |
| Base chain | a chain attached to a hook; only base chains have a policy | Verdict maps and named sets (fold) |
| Input hook | where packets addressed to the firewall itself are judged | Part 2 — The firewall protects itself |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-firewalls-zones
```

## Security lens

- A compromised DMZ server is contained by the DMZ-to-inside deny, but it can still attack other
  DMZ servers on the same network: the zone policy only sees traffic that crosses fw.
  `security-segmentation-microsegmentation` closes that gap with host firewalls.
- Notice policy drift: `nft list ruleset` diffed against the file in version control.
- Management access to a firewall belongs on its own network (an out-of-band management zone),
  not on the staff local area network (LAN); here the inside zone stands in for it.

## Further consideration

1. Six zone pairs for three zones, twenty for five. How do you keep a zone policy reviewable as it
   grows, and who should sign off on a new pair?
2. Should a DMZ server be allowed to fetch updates from anywhere on TCP 443, or only from named
   mirrors? What would you need to enforce the second (hint: names aren't in packet headers)?

## Reference

- [nftables wiki: Verdict Maps (vmaps)](https://wiki.nftables.org/wiki-nftables/index.php/Verdict_Maps_(vmaps)): `vmap` and concatenated keys (Part 1)
- [nftables wiki: Sets](https://wiki.nftables.org/wiki-nftables/index.php/Sets): named sets (Part 1)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): input versus forward, and why ARP isn't seen by the `inet` family (Part 2)
- [nftables wiki: Jumping to chain](https://wiki.nftables.org/wiki-nftables/index.php/Jumping_to_chain): `jump`, `goto` and `return` (fold)
- [RFC 4890 §4.4.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.4.1): ICMPv6 that must not be dropped (fold)
- [Cisco: Zone-Based Policy Firewall design and application guide](https://www.cisco.com/c/en/us/support/docs/security/ios-firewall/98628-zone-design-guide.html): same-zone, inter-zone and self-zone defaults (fold)
- [Juniper: security zones](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-zone-configuration.html): host-inbound traffic (fold)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): set flags, jump, goto, return, iif and iifname, base chains on one hook (folds)
- [nftables wiki: Simple ruleset for a server](https://wiki.nftables.org/wiki-nftables/index.php/Simple_ruleset_for_a_server): the Neighbor Discovery accept rule (fold)
- [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy](https://csrc.nist.gov/pubs/sp/800/41/r1/final): default deny, DMZs and management access (Concepts); §4, why deny by default beats permit by default (Introduction, Concepts)
- [Wikipedia: Firewall (computing), Zones](https://en.wikipedia.org/wiki/Firewall_(computing)#Zones): adding a subnet to a zone without changing its rules (Concepts)
