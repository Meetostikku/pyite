# Zones and the zone-pair matrix

## Introduction

**What zones are, and the problem they solve.** A firewall that only routes lets every host open
every other one, so one broken machine can reach all the rest. A **zone** groups the networks that
get the same trust, and a **zone-pair matrix** says, for each direction between two zones, what may
start there; every cell nobody asked for says deny. It turns a business's list of needed flows into
something a firewall can enforce and a reviewer can read.

**Where it came from.** `firewall-primer` tells how firewalls began, with a gateway that rejects
everything unless someone permits it, and `firewall-reading-policy-design` how a policy is designed.
Zones grew out of the classic layouts in National Institute of Standards and Technology (NIST)
Special Publication (SP) 800-41 Rev. 1: a firewall between the Internet and the inside, and the same
firewall with a third interface for a demilitarized zone (DMZ) under its own policy (§3.1). The tool
is younger. Patrick McHardy, the netfilter maintainer, released nftables in March 2009 as the engine
meant to replace iptables one day (Corbet, LWN.net, 2009).

**Where it's used today.** Commercial firewalls are built around the same idea: Juniper's SRX, for
example, writes its security policies per from-zone and to-zone, with a default policy for the rest
(Juniper's security policy documentation). And nftables has been the default firewalling framework in
Debian since Debian 10 (Debian wiki).

**Where this lab fits.** This is the first hands-on lab of the module and the first of the `policy`
series: one firewall, six zones. You turn a flow inventory into a matrix and build it with interface
groups and a verdict map. The next labs keep this firewall: `firewall-policy-objects` replaces
literal addresses with named sets, `firewall-policy-order` puts the rules in order and logs the
denies, `firewall-policy-review` cleans up an inherited rule base, and `firewall-policy-ipv6` gives
IPv6 the same policy.

## Before you start

- `security-firewalls-zones`: three zones from a verdict map, default deny, the input hook. This lab
  starts where that one stops.
- `firewall-reading-policy-design`: flow inventories, zones and the zone-pair matrix, in depth.

## Scenario

The company has one firewall, `fw1`, with six ports: the internet, a demilitarized zone (DMZ) for
the public web server, staff, guests, the servers and a management network. Today `fw1` only routes:
every host can open every other one. The business has written down the flows it needs, 22 lines in
`/etc/flowgrid/flows.txt`. In this lab you turn that inventory into a zone-pair matrix and build it.

Every host answers on Transmission Control Protocol (TCP) ports 22 (Secure Shell, SSH), 80, 443
and 8443, and on User Datagram Protocol (UDP) port 53 (the Domain Name System, DNS), so every flow
has a target.

| Zone | `fw1` port | Network (IPv4, IPv6) | Host | Role |
|---|---|---|---|---|
| outside | eth1 | `203.0.113.0/24`, `2001:db8:1::/64` | `inet` `.1`, then `inet-host` `198.51.100.10` | the internet; `inet-host` is also the attacker |
| DMZ | eth2 | `192.168.2.0/24`, `2001:db8:2::/64` | `web` `.10` | public web (TCP 80, 443) and DNS (UDP 53) |
| staff | eth3 | `192.168.3.0/24`, `2001:db8:3::/64` | `staff1` `.10` | staff computers |
| guest | eth4 | `192.168.4.0/24`, `2001:db8:4::/64` | `guest1` `.10` | guest Wi-Fi |
| servers | eth5 | `192.168.5.0/24`, `2001:db8:5::/64` | `app1` `.10` | the business app (TCP 443), SSH (TCP 22) |
| mgmt | eth6 | `192.168.6.0/24`, `2001:db8:6::/64` | `log1` `.10` | the administrators' host and the log server |

`fw1` is `.1` (`::1`) on each of its inside networks and `203.0.113.2` on the outside. `inet` routes
the company's networks to `fw1`; there is no Network Address Translation (NAT) in this series, so
every test checks the policy, not the address translation.

## Concepts for this lab

### From flows to a matrix

A **flow inventory** lists what the business needs: who starts the connection, what they reach, on
which service, and why. Here is one line of `fw1`'s, with its columns:

```text
R05  staff:staff1       servers:app1  tcp/443  allow  staff use the business app
```

`R05` is the flow's id; `staff:staff1` is the source zone and a host in it; `servers:app1` the
destination; `tcp/443` the service; `allow` what should happen; the rest is the reason. The `D`
lines are flows that must **not** work, for instance `D07`: a broken-into DMZ server opening a staff
machine. Testing those matters as much as testing the allowed ones.

A **zone** is a group of interfaces whose networks get the same trust. A **zone pair** is a
direction between two zones: staff to servers is one pair, servers to staff another, because a
firewall cares who *starts* a connection. Six zones give 30 pairs. The **zone-pair matrix** has a
row per source zone and a column per destination zone; each cell says what that pair may start.
Every cell nobody asked for says **deny**. That is default deny in a picture.

Think of a building's key plan. Each door (a cell) lists who may open it from which side. A door
nobody needs is locked, and the plan says so in writing. The analogy stops at replies: a firewall
lets the answer to an allowed connection back through without a cell of its own, because
connection tracking (`ct state established`), the firewall's memory of allowed connections, knows it belongs to a flow already allowed
(`security-firewalls-stateful`).

### Zones on Linux: interface groups

Linux can put interfaces into numbered **groups**, and `/etc/iproute2/group` gives the numbers
names. nftables matches the group of the interface a packet came in on (`iifgroup`) and of the one it
leaves by (`oifgroup`). So a zone is simply a group: to add a second staff port later, you set its
group to `staff` and every rule for staff covers it.

```text
$ ip -d link show eth3 | head -1
4: eth3@if…: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group staff qlen 1000
```

`group staff` is the field to look for. Until you set it, every port is in group `default` (0).

### One chain per pair, one map to choose

With 30 pairs, the obvious design is 30 rules at the top of the chain, each testing for one pair. A
packet for the last pair would then be tested 30 times, and a reader would have to check that no two
tests overlap.

nftables offers more: a set lookup can return a verdict, which allows branches to
many places from one rule, something Corbet's 2009 overview says iptables can't do on its own
(ipset helps) ([Corbet, LWN.net, 2009](https://lwn.net/Articles/324989/)). One lookup finds the
pair, and the table is the single place to read which pair goes where.

A **verdict map** looks up a key and returns what to do. Here the key is the pair of groups,
`iifgroup . oifgroup` (the dot joins two values into one key), and the answer is `jump` to that
pair's chain:

```text
map zones {
  type devgroup . devgroup : verdict
  elements = { "staff" . "servers" : jump staff_to_servers, ... }
}
```

`type devgroup . devgroup : verdict` says the key is two interface groups and the value a verdict.
A pair missing from the map matches nothing and falls to the forward chain's `policy drop`. If the
pair's chain accepts nothing, the jump returns and the packet meets the same drop. So the matrix's
"deny" cells need no rules at all.

## Part 1 — The matrix

Step through how one connection is judged before you write the matrix:

```show
title: Three connections meet the zone map
text: Simulated. The ingress and egress ports' zones pick the chain; a pair with no chain is denied.
start:
  ports:
    fw1:eth3: {text: staff, tone: info}
    fw1:eth5: {text: servers, tone: info}
    fw1:eth2: {text: dmz, tone: warn}
    fw1:eth4: {text: guest, tone: muted}
tables:
  "fw1: zones map (part)":
    columns: [pair, chain]
    rows:
      - ["staff . servers", staff_to_servers]
      - ["dmz . servers", dmz_to_servers]
simulate:
  - caption: staff1 opens app1 on TCP 443. It enters on eth3 (staff) and leaves on eth5 (servers), so the key staff . servers jumps to staff_to_servers, which accepts TCP 443.
    send:
      - {path: [staff1, fw1, app1], label: "SYN :443", color: "#e8590c"}
  - caption: app1's answer belongs to a connection fw1 already allowed, so ct state established accepts it before the map is read.
    send:
      - {path: [app1, fw1, staff1], label: "SYN-ACK", color: "#c2255c"}
  - caption: guest1 tries app1. The key guest . servers is not in the map, so nothing accepts it and the drop policy ends it.
    send:
      - {from: guest1, to: fw1, label: "SYN :443", color: "#c92a2a", drop: "no zone pair"}
```

**Predict.** Read `/etc/flowgrid/flows.txt` on any host. How many of the 30 pairs need a chain? Which
row of the matrix has no allowed cell except toward the internet?

Then see where `fw1` stands now. Run **Flow grid from staff1** in **Tests**, or:

```bash on:staff1
flowgrid
```

```text
flow  from               to                 service  expect got    result
R04   staff:staff1       outside:inet-host  icmp     allow  open   ok (echo reply)
R05   staff:staff1       servers:app1       tcp/443  allow  open   ok (connected)
R06   staff:staff1       outside:inet-host  tcp/443  allow  open   ok (connected)
D06   staff:staff1       guest:guest1       tcp/22   deny   open   MISMATCH (connected)
D10   staff:staff1       servers:app1       tcp/22   deny   open   MISMATCH (connected)
grid staff1 IPv4: 5 flows, 3 as expected, 2 mismatches
```

`flowgrid` reads the inventory, keeps the flows that start on the node it runs on, and tries each
one at once: a TCP handshake for `tcp/N`, a datagram that must be answered for `udp/N`, a ping for
`icmp`. `got` is `open` when the probe was answered and `closed` otherwise; the detail in brackets
says why (`timeout` means something dropped it). `result` compares that with `expect`. Options:
`-6` for IPv6, `-f FILE` for another inventory, `probe DST SERVICE` for a single test.

**Task 1.** Write the matrix to `/root/policy/matrix.md` on `fw1`, a row per source zone:

```bash on:fw1
mkdir -p /root/policy
cat > /root/policy/matrix.md <<'MD'
| from \ to | outside | dmz | staff | guest | servers | mgmt |
|---|---|---|---|---|---|---|
| **outside** | - | web: tcp/80, tcp/443, udp/53 | deny | deny | deny | deny |
| **dmz** | deny | - | deny | deny | app1: tcp/443 | deny |
| **staff** | tcp/443, icmp echo | deny | - | deny | app1: tcp/443 | deny |
| **guest** | tcp/80, tcp/443 | deny | deny | - | deny | deny |
| **servers** | tcp/443 | deny | deny | deny | - | deny |
| **mgmt** | deny | from log1: tcp/22 | deny | deny | from log1: tcp/22 | - |
MD
```

### What happened

Eight cells allow something; 22 say deny, and the 6 on the diagonal are traffic that never crosses
`fw1`. Two rows carry design decisions worth reading twice. The DMZ row allows one thing, `app1` on
TCP 443: if `web` is broken into, that is all the attacker gains. The management row allows
administration *out* of the management zone and nothing *into* it, so no other zone can reach
the administrators' host or the log server.

```quiz
question: "The inventory has no flow from servers to staff. What does the matrix say for that cell, and why write it down at all?"
choices:
  - text: "deny: a cell nobody asked for is denied, and writing it shows the decision was made"
    correct: true
    why: "Default deny is the rule for every cell; an explicit deny in the matrix tells a reviewer the pair was considered, not forgotten."
  - text: "Nothing: replies from app1 to staff1 need that cell"
    why: "Replies to a connection staff1 opened are accepted as established; they need no cell of their own."
  - text: "allow, because the server zone is more trusted than staff"
    why: "Trust levels guide the design, but a pair is only allowed when a flow in the inventory needs it."
```

## Part 2 — Building it

**Predict.** After Task 2, `web` tries `log1` on TCP 22. Which chain runs, and which rule drops it?

**Task 2.** Put each port in its zone's group, then build one chain per allowed pair and the map:

```bash on:fw1
mkdir -p /etc/iproute2
cat > /etc/iproute2/group <<'GROUPS'
0	default
1	outside
2	dmz
3	staff
4	guest
5	servers
6	mgmt
GROUPS
ip link set eth1 group outside
ip link set eth2 group dmz
ip link set eth3 group staff
ip link set eth4 group guest
ip link set eth5 group servers
ip link set eth6 group mgmt
nft -f - <<'NFT'
table ip fw
delete table ip fw
table ip fw {
  chain outside_to_dmz {
    ip daddr 192.168.2.10 tcp dport { 80, 443 } accept
    ip daddr 192.168.2.10 udp dport 53 accept
  }
  chain dmz_to_servers {
    ip saddr 192.168.2.10 ip daddr 192.168.5.10 tcp dport 443 accept
  }
  chain staff_to_outside {
    tcp dport 443 accept
    icmp type echo-request accept
  }
  chain staff_to_servers {
    ip daddr 192.168.5.10 tcp dport 443 accept
  }
  chain guest_to_outside {
    tcp dport { 80, 443 } accept
  }
  chain servers_to_outside {
    ip saddr 192.168.5.10 tcp dport 443 accept
  }
  chain mgmt_to_dmz {
    ip saddr 192.168.6.10 tcp dport 22 accept
  }
  chain mgmt_to_servers {
    ip saddr 192.168.6.10 tcp dport 22 accept
  }
  map zones {
    type devgroup . devgroup : verdict
    elements = {
      "outside" . "dmz" : jump outside_to_dmz,
      "dmz" . "servers" : jump dmz_to_servers,
      "staff" . "outside" : jump staff_to_outside,
      "staff" . "servers" : jump staff_to_servers,
      "guest" . "outside" : jump guest_to_outside,
      "servers" . "outside" : jump servers_to_outside,
      "mgmt" . "dmz" : jump mgmt_to_dmz,
      "mgmt" . "servers" : jump mgmt_to_servers
    }
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid drop
    ct state established,related accept
    iifgroup . oifgroup vmap @zones
  }
}
NFT
nft list map ip fw zones
```

```vendors
junos:
  cmd: |
    set security zones security-zone staff interfaces ge-0/0/3
    set security policies from-zone staff to-zone servers policy staff-app match source-address any destination-address app1 application junos-https
    set security policies from-zone staff to-zone servers policy staff-app then permit
    set security policies default-policy deny-all
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-policy-configuration.html
```

The first lines name the zones; `ip link set ethN group NAME` puts each port in one. `table ip fw`
then `delete table ip fw` is the usual way to start clean: the first line creates the table if it
is missing, so the delete never fails. The table is in the `ip` family, so this policy is for IPv4
only; `firewall-policy-ipv6` comes back to that choice. `nft list ruleset` also shows a `table ip
nat` with `DOCKER_OUTPUT` chains: Docker's own, for the container's management network. Leave it.

Now run every grid from **Tests** while you watch the DMZ link:

```show
title: The outside grid reaching web
text: "Live on fw1–web. Run ‘Test your defense: flow grid from inet-host (outside)’ in Tests; its two web requests cross this link, its SSH attempt to web doesn't."
live:
  link: fw1:eth2
  filter: HTTP
```

Every grid should end with `0 mismatches`, for instance:

```text
grid inet-host IPv4: 6 flows, 6 as expected, 0 mismatches
```

And the pair the matrix doesn't list:

```bash on:web
flowgrid probe log1 tcp/22
```

```text
log1 tcp/22 IPv4: closed (timeout)
```

### What happened

`web`'s SYN (synchronize, the first packet of a TCP connection) to `log1` enters on eth2 (group `dmz`)
and would leave on eth6 (group `mgmt`). The key
`"dmz" . "mgmt"` isn't in the map, so the `vmap` rule does nothing and the packet reaches the end of
the forward chain: `policy drop`. No rule names `log1` at all. `timeout` rather than `refused`
says it was dropped silently, which is what a firewall should do for traffic it denies.

The `live` card showed the outside grid's two web requests (`R01`, `R02`) and their answers crossing
the DMZ link. Its SSH try (`D03`) never appeared there: the `outside_to_dmz` chain accepted only TCP
80 and 443, the jump returned, and the policy dropped it on `fw1`.

```show
title: "What happened: the map picks a chain, or nothing"
text: Step through web's try at log1 and the outside grid, with Task 2's zones.
start:
  ports:
    fw1:eth1: outside
    fw1:eth2: dmz
    fw1:eth6: mgmt
tables:
  "fw1: map zones, the key looked up":
    columns: [flow, key, result]
    rows: []
simulate:
  - caption: web's SYN to log1 on TCP 22 enters fw1 on eth2, group dmz, and would leave on eth6, group mgmt. The map has no dmz . mgmt key, so the packet reaches forward's drop policy, and web's probe times out.
    send: [{path: [web, fw1], label: "SYN log1:22", color: "#c92a2a", drop: policy drop}]
    tables: {"fw1: map zones, the key looked up": {set: [[web → log1:22, dmz . mgmt, "no element, policy drop"]]}}
  - caption: "The outside grid's web requests (R01, R02) enter on eth1, group outside, toward eth2. outside . dmz jumps to outside_to_dmz, which accepts TCP 80 and 443."
    send: [{path: [inet-host, inet, fw1, web], label: "SYN web:80/443", color: "#1c7ed6"}]
    tables: {"fw1: map zones, the key looked up": {set: [[inet-host → web:80/443, outside . dmz, outside_to_dmz accepts]]}}
  - caption: web's answers match ct state established,related, so they need no zone pair of their own.
    send: [{path: [web, fw1, inet, inet-host], label: SYN-ACK, color: "#2b8a3e"}]
  - caption: "The grid's SSH try at web (D03) gets the same jump, but outside_to_dmz accepts nothing on TCP 22. The jump returns and the policy drops it on fw1, so it never shows on the DMZ link."
    send: [{path: [inet-host, inet, fw1], label: "SYN web:22", color: "#c92a2a", drop: policy drop}]
    tables: {"fw1: map zones, the key looked up": {set: [[inet-host → web:22, outside . dmz, "no accept, policy drop"]]}}
```

```quiz
question: "After Task 2, which chain decides staff1's SSH attempt to app1 (D10)?"
choices:
  - text: "staff_to_servers: the pair is in the map, nothing in the chain accepts TCP 22, and the jump returns to the drop policy"
    correct: true
    why: "The key staff . servers exists, so the jump happens; with no accept for TCP 22 the packet comes back to forward and its policy drops it."
  - text: "None: staff . servers isn't in the map"
    why: "It is: staff may reach app1 on TCP 443, so the pair has a chain."
  - text: "ct state invalid drop"
    why: "A first SYN is a valid new connection, not an invalid packet."
```

<details class="deeper"><summary>Going deeper: zones with several ports, and other ways to key a zone</summary>

A zone with two ports is two `ip link set ... group` lines and no rule change: the map's key is
the group, not the port. The alternatives are a verdict map on `iifname . oifname` (one element per
port pair, as in `security-firewalls-zones`), or named sets of interface names with one rule per
pair. Interface groups keep the map at one element per zone pair however many ports a zone has.
Commercial firewalls make the zone a first-class object for the same reason (`firewall-primer` has
the vocabulary). firewalld's zones are different again: they pick a zone from the incoming
interface or source address and filter traffic *to* the host, not pairs (`hostnet-firewall-firewalld`).
</details>

## Summary

- A flow inventory of 22 lines became a zone-pair matrix. Six zones give 30 pairs; 8 of them allow something and 22 say deny.
- You made each zone an interface group, so a zone's rules cover every port in its group.
- Each allowed pair has its own chain, and one lookup in a verdict map picks the chain.
- The deny cells need no rules. A pair missing from the map, or a packet its chain doesn't accept, falls to the forward chain's drop policy.
- Replies need no cell of their own, because connection tracking knows they belong to a connection already allowed.
- You proved the policy with a flow grid from every zone. The grid tests the flows that must fail as well as those that must work, and it ended with no mismatches.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow inventory | What the business needs: who starts the connection, what they reach, on which service, and why | From flows to a matrix |
| Zone | A group of interfaces whose networks get the same trust | From flows to a matrix |
| Zone pair | A direction between two zones | From flows to a matrix |
| Zone-pair matrix | A row per source zone and a column per destination zone; each cell says what that pair may start | From flows to a matrix |
| Default deny | Every cell nobody asked for says deny | From flows to a matrix |
| Interface group | A numbered, named group of Linux interfaces that rules can match; here, one per zone | Zones on Linux: interface groups |
| Verdict map | A table that looks up a key and returns what to do | One chain per pair, one map to choose |
| Flow grid | A run that tries every inventory flow from one host and compares the result with the plan | Part 1 — The matrix |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-policy-zones
```

## Security lens

- An attacker who breaks into `web` can reach `app1` on TCP 443 and nothing else; test that from
  `web` with `flowgrid`, as an assessor would, rather than by reading rules.
- A port left in group `default` falls to the drop policy everywhere, which fails safe; a port put
  in the wrong group silently gets that zone's rights. `ip -d link show | grep -o 'group [a-z]*'`
  on `fw1` shows each port's zone.
- The literal addresses in these rules (`192.168.5.10` four times) are where mistakes creep in when
  `app1` gets a twin. `firewall-policy-objects` replaces them with objects.

## Further consideration

1. Guests and staff are separate zones here. What would you lose, and gain, by giving guests a
   separate firewall or a separate internet line instead?
2. The DMZ may reach `app1` on TCP 443. What would you have to know about the app to decide whether
   that pair should be narrowed to one Uniform Resource Locator (URL) path, and which kind of firewall could enforce it?

## Reference

- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final): §3.1 network layouts with a DMZ (Introduction), §4 deny by default for inbound and outbound traffic (Concepts, Part 1)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `group` on a link (Concepts)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `iifgroup`, `oifgroup`, the `devgroup` type, verdict maps, `jump` (Concepts, Part 2)
- [nftables wiki: Verdict Maps (vmaps)](https://wiki.nftables.org/wiki-nftables/index.php/Verdict_Maps_(vmaps)): concatenated keys (Part 2)
- [Juniper: security policies](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-policy-configuration.html): from-zone/to-zone policies and the default policy (Introduction, vendor tab)
- [Debian wiki, nftables](https://wiki.debian.org/nftables): nftables the default firewalling framework in Debian since Debian 10 (Introduction)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html) and [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849.html): the documentation addresses (Scenario)
- Jonathan Corbet, ["Nftables: a new packet filtering engine"](https://lwn.net/Articles/324989/), LWN.net, 24 March 2009: set lookups that return verdicts, and why iptables was to be replaced (Concepts); Patrick McHardy, the first public release in March 2009 (Introduction)
