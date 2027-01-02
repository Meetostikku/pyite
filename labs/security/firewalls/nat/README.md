# NAT and the firewall

## Introduction

**Recap.** `security-firewalls-stateful` told where packet filters and netfilter came from, and
`security-firewalls-zones` gave fw a zone policy with a default deny. This lab lets the Internet
reach one server through it.

**What NAT is and the problem it solves.** Network Address Translation (NAT) rewrites the addresses
in packets as they cross a router. It lets a network on private addresses share one public address,
and it lets a server on a private address be published on the router's public one.

**Where it came from.** NAT was proposed to save addresses. In May 1994, Kjeld Borch Egevang (Cray
Communications) and Paul Francis (NTT) wrote in Request for Comments (RFC) 1631 that the two most
compelling problems of the Internet Protocol (IP) Internet were address depletion and routing scale, and offered address
reuse as a short-term fix until protocols with larger addresses were ready
([RFC 1631 §1](https://www.rfc-editor.org/rfc/rfc1631.html#section-1)).

The memo credits a 1993 paper by Francis and Tony Eng, and says Francis had the idea of address
reuse from Van Jacobson. Their bet was that only a small share of the hosts in a corporate network
talk outside it at any moment, so only those need a globally unique address while they do.

In February 1996, RFC 1918 set aside the private ranges this lab uses, 192.168.0.0/16 among them,
for exactly such networks ([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)).
RFC 3022 replaced RFC 1631 in January 2001 and added the form that translates ports as well,
Network Address Port Translation (NAPT), which is what masquerade does
([RFC 3022, Preface](https://www.rfc-editor.org/rfc/rfc3022.html)).

**Where this lab fits.** The third of four labs in the firewall series. You publish the web server
with destination NAT, find out which address the filter sees, and open one port for an admin.
`security-firewalls-logging`, next, records what the policy drops.

## Before you start

- "Stateless rules and connection tracking", the first lab in this series: conntrack entries, with
  their original and reply directions.
- "Zones and default deny", the second lab: one chain per zone pair, picked by the zones map, with a
  drop policy behind it. This lab adds a pair to that map.

## Scenario

The web server sits in the demilitarized zone (DMZ) on a private address, `192.168.2.10`, that the
Internet can't route to. Customers need to reach it on fw's public address, `203.0.113.1`. In this
lab you publish it with destination Network Address Translation (NAT), find out which address the
filter sees, and give one admin on the Internet Secure Shell (SSH) access on a second port.

| Node | Address | Seen from the Internet as |
|---|---|---|
| `pc1` (inside) | `192.168.1.10` | `203.0.113.1` (source NAT, masquerade, since the start) |
| `web` (DMZ) | `192.168.2.10`, Transmission Control Protocol (TCP) ports 22, 80, 443 | `203.0.113.1` port 80, and port 2222 after Task 2 |
| `fw` | `192.168.1.1`, `192.168.2.1`, `203.0.113.1` | `203.0.113.1` |
| `inet` (outside) | `203.0.113.10` | itself |

## Concepts for this lab

### Two kinds of NAT

**Source NAT** (SNAT) rewrites the *source* address of packets leaving a network. fw's masquerade
does it for pc1: pc1's `192.168.1.10` leaves as `203.0.113.1`, so the Internet has an address to
answer.

**Destination NAT** (DNAT) rewrites the *destination* address of packets arriving: a packet
for `203.0.113.1:80` is redirected to `192.168.2.10:80`. Port forwarding is DNAT with a port change.

### Why NAT exists: an address shortage, not security

NAT was proposed in 1994 to save addresses, as a short-term fix until protocols with larger
addresses were ready: a private network reuses addresses, and only the hosts that talk outside it
need a globally unique one while they do. The Introduction has the people and the dates.

The memo that proposed it, Request for Comments (RFC) 1631, names what NAT buys and what it costs.
It can be installed without changing hosts or routers, so it could be tried quickly. In exchange it
takes away the end-to-end meaning of an Internet Protocol (IP) address and puts more state in the
network ([RFC 1631 §1](https://www.rfc-editor.org/rfc/rfc1631.html#section-1)). That state is the
conntrack entry you read later in this lab: lose it, and the translation is gone.

This history is about addresses, not about filtering, which is the point of this lab's last Part.

### Where NAT happens, and what the filter sees

Linux runs NAT at two hooks around the routing decision (`services-reading-netfilter-conntrack`):
DNAT in **prerouting**, before fw decides where the packet goes, and SNAT in **postrouting**, after.
The forward filter sits between them. So the filter always sees the *real* inside address of the
server (after DNAT) and the *real* address of the client (before SNAT).

```mermaid
flowchart LR
  A["inet → 203.0.113.1:80"] --> B["prerouting: DNAT to 192.168.2.10"]
  B --> C{route}
  C --> D["forward filter sees dst 192.168.2.10"]
  D --> E["postrouting: SNAT only if out eth3"]
  E --> F[web]
```

That ordering is the whole trick of this lab: an accept rule for the published server has to name
`192.168.2.10`, not `203.0.113.1`. A rule for `203.0.113.1` would never match a forwarded packet.

The figure shows the Internet Protocol version 4 (IPv4) and TCP headers of `inet`'s first packet,
before and after fw.

```figure
type: stack
title: The first packet of inet's web request, before and after fw
layers:
  - {name: IPv4, bytes: 20}
  - {name: TCP, bytes: 20}
hops:
  - {at: "inet → fw", values: {IPv4: "203.0.113.10 → 203.0.113.1", TCP: "54000 → 80"}}
  - {at: "fw → web", values: {IPv4: "203.0.113.10 → 192.168.2.10", TCP: "54000 → 80"}}
```

### NAT rides on conntrack

NAT rules run only for the **first** packet of a flow. The translation is stored in the conntrack
entry, and every later packet, both ways, is rewritten from the entry. That's why the reply from web
leaves as `203.0.113.1:80` without any rule saying so: conntrack's reply direction expects
`192.168.2.10:80 → 203.0.113.10`, and undoes the DNAT for it.

```show
title: The reply is translated without a rule
text: "Only the first packet meets the NAT rules; conntrack does the rest. After Task 1, run inet fetches the published page to watch the real request reach web with its new destination address."
live: {link: "fw:eth2", filter: "HTTP"}
simulate:
  - caption: inet's first packet to 203.0.113.1 port 80 meets the DNAT rule in prerouting. The destination becomes 192.168.2.10, and conntrack records both addresses.
    send:
      - {path: [inet, fw, web], label: "→ 203.0.113.1 becomes → 192.168.2.10", color: "#e8590c"}
  - caption: web replies from 192.168.2.10. conntrack recognizes the reply direction of the entry and rewrites the source back to 203.0.113.1, so inet sees the address it asked for.
    send:
      - {path: [web, fw, inet], label: "from 192.168.2.10 becomes from 203.0.113.1", color: "#c2255c"}
```

```show
title: One conntrack entry, read as two tuples
text: "Step through the entry fw keeps for inet's request to the published page, after Task 1: what inet sent, and what fw expects back."
simplifies: "One entry from Task 1's conntrack -L, split into its two directions; the timer (119 s), TIME_WAIT, [ASSURED], mark and use are left out."
scene: {type: table, from: "security-firewalls-nat, conntrack -L on fw after Task 1 (README sample)"}
tables:
  "conntrack -L -p tcp --orig-dst 203.0.113.1":
    columns: [direction, from (src), to (dst), "from port (sport)", "to port (dport)"]
    rows:
      - ["sent (original)", 203.0.113.10, 203.0.113.1, "46528", "80"]
      - ["expected back (reply)", "", "", "", ""]
simulate:
  - caption: "The original direction is what inet sent: from 203.0.113.10 to fw's outside address, 203.0.113.1, port 80. Only this first packet met the DNAT rule in prerouting."
    mark: {"conntrack -L -p tcp --orig-dst 203.0.113.1": {"sent (original)": {to (dst): info}}}
  - caption: "The DNAT rule rewrote the destination to web, so conntrack stores the reply it expects: from 192.168.2.10 port 80, back to inet's port 46528."
    tables: {"conntrack -L -p tcp --orig-dst 203.0.113.1": {set: [["expected back (reply)", 192.168.2.10, 203.0.113.10, "80", "46528"]]}}
    mark: {"conntrack -L -p tcp --orig-dst 203.0.113.1": {"expected back (reply)": {from (src): warn}}}
  - caption: "web answers from 192.168.2.10. The packet matches the entry's reply direction, so fw rewrites its source back to 203.0.113.1 without any rule saying so, and inet sees the address it asked for."
    mark: {"conntrack -L -p tcp --orig-dst 203.0.113.1": {"expected back (reply)": ok, "sent (original)": {to (dst): ok}}}
  - caption: "The two tuples differ, and that difference is the translation. There is no separate NAT table to read; the entry is it."
```

<details class="deeper"><summary>Going deeper: how masquerade chooses ports, and how NAT behaves to the outside</summary>

Many inside hosts share one outside address, so source NAT must also manage ports, for User Datagram
Protocol (UDP) as for TCP. This is Network Address Port Translation (NAPT), described in RFC 3022
§2.2.

nftables offers three flags that change how the translated address and port are chosen.
`persistent` gives a client the same translated address for each connection. `random` and
`fully-random` pick the port pseudo-randomly; on kernel 5.0 and newer the two are the same.

RFC 4787 describes NAT behavior, as seen from outside, in two parts, with three options each:

| | Endpoint-independent | Address-dependent | Address and port-dependent |
|---|---|---|---|
| **Mapping**: when does an inside socket keep its outside address and port? | for every destination | for the same destination address | for the same destination address and port |
| **Filtering**: who may send packets in on that mapping? | anyone, once the inside host has sent | addresses the inside host has contacted | the exact address and port contacted |

RFC 4787 requires endpoint-independent mapping (REQ-1) and recommends endpoint-independent filtering
where applications need it (REQ-8). A Linux firewall's filtering follows its conntrack entry: a
packet is a reply only if it matches the entry's reply direction, the exact address and port pair
you saw in the `conntrack -L` lines of this series.

Mappings also expire. RFC 4787 REQ-5 says a UDP mapping MUST NOT expire in less than two minutes,
and recommends five or more. Linux's conntrack defaults are 30 s for UDP, and 120 s once a stream
is detected (kernel nf_conntrack sysctl documentation). So applications that send rarely over UDP
through Linux NAT should send keepalives, or the timeouts should be raised.
</details>

## Part 1 — Publishing a server

In this Part `fw` publishes `web` on its own public address. Step through one request and its answer, and watch the destination address change at `fw`:

```show
title: A request to fw's public address
text: "Before Task 1 makes it real, watch the destination change at fw. After Task 1, run inet fetches the published page to watch the real request arrive for 203.0.113.1."
live: {link: "fw:eth3", filter: "HTTP"}
simulate:
  - caption: inet sends a SYN to 203.0.113.1 port 80. To inet, fw is the web server.
    send:
      - {from: inet, to: fw, label: "SYN → .1:80", color: "#e8590c"}
  - caption: In prerouting, the DNAT rule rewrites the destination to 192.168.2.10. The route now points out of eth2, so the forward filter checks the outside-to-DMZ pair against the new address.
    send:
      - {from: fw, to: web, label: "SYN → .2.10:80", color: "#e8590c"}
  - caption: web answers inet. conntrack knows this reply and rewrites the source back to 203.0.113.1:80 on the way out.
    send:
      - {path: [web, fw, inet], label: "SYN-ACK from .1:80", color: "#c2255c"}
```

**Predict.** You add only the DNAT rule and no filter rule. Run **inet fetches the published page**.
Will it work? If not, which part of fw drops the packet, and which address does that part see?

fw's own NAT rules live in a table called `ip fw_nat`. `nft list ruleset` also shows a table
`ip nat` with a `DOCKER_OUTPUT` chain. That one belongs to the container runtime, which uses it to
redirect the node's Domain Name System (DNS) lookups, so leave it alone. Tables are independent;
giving yours its own name keeps the two apart.

**Task 1.** Add the DNAT rule to fw's `ip fw_nat` table, then a chain for the outside-to-DMZ pair that
accepts the translated flow, and join it to the zones map:

```bash on:fw
nft -f - <<'NFT'
table ip fw_nat
delete table ip fw_nat
table ip fw_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth3" ip daddr 203.0.113.1 tcp dport 80 dnat to 192.168.2.10
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" masquerade
  }
}
NFT
nft add chain inet fw outside_to_dmz
nft flush chain inet fw outside_to_dmz
nft add rule inet fw outside_to_dmz ip daddr 192.168.2.10 tcp dport 80 accept
nft add element inet fw zones '{ "eth3" . "eth2" : jump outside_to_dmz }'
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet3
     ip nat outside
    interface GigabitEthernet2
     ip nat inside
    ip nat inside source static tcp 192.168.2.10 80 203.0.113.1 80
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: |
    set security nat destination pool web address 192.168.2.10/32
    set security nat destination pool web address port 80
    set security nat destination rule-set rs1 from zone untrust
    set security nat destination rule-set rs1 rule r1 match destination-address 203.0.113.1/32
    set security nat destination rule-set rs1 rule r1 match destination-port 80
    set security nat destination rule-set rs1 rule r1 then destination-nat pool web
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/topics/topic-map/nat-destination.html
```

The DNAT rule matches three things: the packet came in on `eth3`, it's addressed to fw's public
address `203.0.113.1`, and it's for TCP port 80. Leave out `ip daddr 203.0.113.1`, and the rule
would also catch a TCP synchronize (SYN) packet for port 80 sent to *any* address behind fw, an
inside host, say. It would redirect that to web as well, which publishes far more than you meant
to.

Run **inet fetches the published page**, then look at the entry on fw:

```bash on:fw
conntrack -L -p tcp --orig-dst 203.0.113.1
```

```vendors
ios-xe:
  cmd: show ip nat translations
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: show security nat destination rule all
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/topics/topic-map/nat-destination.html
```

```text
tcp      6 119 TIME_WAIT src=203.0.113.10 dst=203.0.113.1 sport=46528 dport=80 src=192.168.2.10 dst=203.0.113.10 sport=80 dport=46528 [ASSURED] mark=0 use=1
```

### What happened

The answer to the Predict: with DNAT alone the page doesn't load. The packet is translated and
routed toward eth2. It reaches the forward chain as `203.0.113.10 → 192.168.2.10:80` on the pair
`"eth3" . "eth2"`. That pair wasn't in the map, so the drop policy took it. With the chain and the
map element, `curl` returns `hello from web`.

The conntrack line shows both halves of NAT. Original direction: what `inet` sent, to `203.0.113.1`.
Reply direction: what fw expects back, *from* `192.168.2.10`. The two differ, and that difference
is the translation; there is no separate NAT table to read.

```quiz
question: "inet sends a SYN to 203.0.113.1 port 80. Which destination address does fw's forward chain see?"
choices:
  - text: "192.168.2.10, because DNAT in prerouting runs before the forward hook"
    correct: true
    why: "The filter sits after the routing decision, which comes after destination NAT."
  - text: "203.0.113.1, the address inet sent to"
    why: "That's what the packet looked like at ingress, before prerouting rewrote it."
  - text: "Both, one after the other"
    why: "Each hook sees the packet once; by the forward hook the rewrite has already happened."
```

## Part 2 — A port for one admin

### The problem

An admin working from `inet` needs SSH on web. Publishing TCP 22 to the whole Internet invites
password-guessing from every scanner on the planet, so you forward an unusual port, 2222, and allow
it only from the admin's address. The unusual port isn't the protection (scanners try every port);
the source address rule is.

```show
title: Port forwarding with a source check
text: "2222 on fw becomes 22 on web, and the filter checks who is asking. After Task 2, open port 2222 on 203.0.113.1 from inet to watch the real connection reach web on port 22."
live: {link: "fw:eth2", filter: "tcp port 22"}
simulate:
  - caption: inet opens 203.0.113.1 port 2222. DNAT rewrites it to 192.168.2.10 port 22.
    send:
      - {path: [inet, fw, web], label: "SYN :2222 → :22", color: "#e8590c"}
  - caption: Any other source address reaches the same DNAT, but the filter rule names 203.0.113.10 only, so the policy drops it.
    send:
      - {from: inet, to: fw, label: "SYN :2222 (other src)", color: "#c92a2a", at: 0.5, drop: "not the admin"}
```

**Predict.** Your filter rule must match the packet as the forward hook sees it. Will its
destination port be 2222 or 22?

**Task 2.** Add a second DNAT rule with a port change, and allow it in the outside-to-DMZ chain for
`inet`'s address only. `ct status dnat` makes sure the rule matches only packets that came in through
the published port, never a packet addressed straight to `192.168.2.10:22`:

```bash on:fw
nft -f - <<'NFT'
table ip fw_nat
delete table ip fw_nat
table ip fw_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth3" ip daddr 203.0.113.1 tcp dport 80 dnat to 192.168.2.10
    iifname "eth3" ip daddr 203.0.113.1 tcp dport 2222 dnat to 192.168.2.10:22
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" masquerade
  }
}
NFT
nft flush chain inet fw outside_to_dmz
nft add rule inet fw outside_to_dmz ip daddr 192.168.2.10 tcp dport 80 accept
nft add rule inet fw outside_to_dmz ip saddr 203.0.113.10 ip daddr 192.168.2.10 tcp dport 22 ct status dnat accept
```

```vendors
ios-xe:
  cmd: |
    ip nat inside source static tcp 192.168.2.10 22 203.0.113.1 2222
    # an access list on the outside interface then admits only 203.0.113.10
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: |
    set security nat destination pool ssh address 192.168.2.10/32
    set security nat destination pool ssh address port 22
    set security nat destination rule-set rs1 rule r2 match destination-address 203.0.113.1/32
    set security nat destination rule-set rs1 rule r2 match destination-port 2222
    set security nat destination rule-set rs1 rule r2 then destination-nat pool ssh
    # the untrust-to-DMZ security policy then admits only 203.0.113.10
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/topics/topic-map/nat-destination.html
```

From `inet`: `timeout 3 bash -c 'cat </dev/tcp/203.0.113.1/2222'`.

```text
web tcp/22
```

### What happened

The filter rule says `tcp dport 22`: by the forward hook, prerouting has already changed 2222 to 22.
`conntrack -L` shows `dport=2222` in the original direction and `sport=22` in the reply. The source
check uses the real client address, because SNAT hasn't happened yet (and doesn't happen at all for
this flow, which leaves on eth2).

### What if NAT were the only protection?

People say "NAT is a firewall" because an Internet host can't *address* a private host. But
masquerade alone does nothing to stop a packet that arrives already addressed to `192.168.1.10`.
Your crafted SYN in `security-firewalls-stateful` did exactly that: routing delivered it, and only
the filter stopped it. NAT hides addresses; the filter decides. IPv6 networks usually have no NAT
at all, and the same policy still has to hold.

```quiz
question: "Why does Task 2's filter rule say tcp dport 22, not 2222?"
choices:
  - text: "Prerouting has already changed the destination port from 2222 to 22 when the forward hook sees the packet"
    correct: true
    why: "The filter always sees the translated packet."
  - text: "Because SSH always uses port 22, so nftables rewrites the rule"
    why: "nftables never rewrites rules; the port changed in the packet, not in the rule."
  - text: "Either port would match"
    why: "A rule for 2222 would never match, since no forwarded packet carries 2222 by then."
```

```quiz
question: "With masquerade on eth3 and no forward filter, could a crafted packet addressed to 192.168.1.10 reach pc1?"
choices:
  - text: "Yes: NAT rewrites addresses but doesn't drop anything, so fw would route it"
    correct: true
    why: "Only the filter stops packets; NAT just hides addresses."
  - text: "No: masquerade blocks connections that come from the outside"
    why: "Masquerade only translates flows leaving on eth3; it has no deny."
  - text: "No: private addresses can't cross a router"
    why: "Routers forward private addresses as readily as any other; only the Internet's routing doesn't carry them."
```

<details class="deeper"><summary>Going deeper: what NAT has to rewrite besides the addresses</summary>

Changing an address touches more than one header field:

- **Checksums.** The IPv4 header checksum covers the addresses, and the TCP and UDP checksums
  cover a pseudo-header that includes them, so NAT must fix both (RFC 3022 §4.2). RFC 1624 gives the
  incremental method that adjusts a checksum without re-summing the payload.
- **Internet Control Message Protocol (ICMP) errors.** An error such as "port unreachable" carries a copy of the original packet's
  headers. Those inner addresses must be translated too, or the client can't match the error to its
  connection (RFC 3022 §4.3).
- **Addresses inside the payload.** Some protocols write addresses into their data: active-mode File
  Transfer Protocol (FTP) is the classic case (RFC 3022 §4.4). A conntrack **helper** reads the
  payload so that the extra connection the protocol opens is recognized as `related`. In nftables you attach a helper explicitly: a `ct helper` object names the in-kernel
  helper (`type "ftp" protocol tcp`), and a rule such as `tcp dport 21 ct helper set "ftp-standard"`
  assigns it, so it only parses the traffic you choose.

Encryption limits all of this: a helper can't read or rewrite an FTP command inside Transport Layer
Security (TLS). Internet Protocol Security (IPsec) protects data with its Encapsulating Security Payload, which has
no ports for NAPT to use. So IPsec through NAT is wrapped in UDP, on the same port as the key
exchange, 4500 (RFC 3948 §2).
</details>

## Summary

- Source NAT rewrites the source of packets leaving a network. Destination NAT rewrites the
  destination of packets arriving, and port forwarding is destination NAT with a port change.
- NAT was designed to save addresses, not to protect hosts. It costs the end-to-end meaning of an
  address and keeps state in the network.
- Destination NAT happens before routing and source NAT after it. The forward filter sits between, so
  it sees the server's real address and port, and the client's real address.
- NAT rules run only for the first packet of a flow. The translation lives in the conntrack entry, and
  every later packet is rewritten from it, both ways.
- You published web on fw's public address, which took two things: a rule that translates and a
  filter rule that names the translated address.
- You forwarded port 2222 to SSH for one admin. The source address rule is the protection, not the
  unusual port.
- Masquerade drops nothing. A packet already addressed to a private host is stopped only by the
  filter.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Source NAT | rewrites the source address of packets leaving a network | Two kinds of NAT |
| Destination NAT | rewrites the destination address of packets arriving | Two kinds of NAT |
| Port forwarding | destination NAT with a port change | Two kinds of NAT |
| Masquerade | source NAT that hides many hosts behind the firewall's own outside address | Two kinds of NAT |
| Prerouting | the hook before the routing decision, where destination NAT runs | Where NAT happens, and what the filter sees |
| Postrouting | the hook after the routing decision, where source NAT runs | Where NAT happens, and what the filter sees |
| Conntrack entry | the record of a flow; the difference between its two directions is the translation | NAT rides on conntrack |
| Published server | an inside or DMZ server that the Internet reaches on the firewall's public address | Part 1 — Publishing a server |
| NAPT | NAT that translates ports as well, so many hosts share one address | How masquerade chooses ports (fold) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-firewalls-nat
```

## Security lens

- Every DNAT rule is a door in the perimeter. Keep a list of published services and their owners,
  and compare it with `nft list chain ip fw_nat prerouting`.
- A published server's logs show `inet`'s real address because fw doesn't SNAT inbound flows; if it
  did, every attack would appear to come from fw.
- Notice abuse of a published SSH port in conntrack (many short flows from one source) or in the
  session-start log of `security-firewalls-logging`.

## Further consideration

1. Staff on pc1 browse to `203.0.113.1` (the public name of the web site). With this lab's rules,
   what happens to that packet, and why? If web sat on the same subnet as its clients, DNAT alone
   would still fail, because web would answer the client directly. Why does that break the flow,
   and what does "hairpin NAT" add to fix it?
2. Two web servers behind one public address: what changes if you DNAT to a range of addresses, and
   what do you lose compared with a real load balancer?

## Reference

- [nftables wiki: Performing Network Address Translation (NAT)](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `dnat to`, `masquerade`, hook priorities `dstnat`/`srcnat` (Parts 1–2)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct status dnat` (Part 2)
- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html): traditional NAT; §2.2 NAPT, §4.2–4.4 checksum, ICMP error and FTP handling (folds), and §6 on what it does and doesn't protect (What if)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `persistent`, `random`, `fully-random` (fold)
- [Linux kernel: nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): UDP timeouts (fold)
- [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html): NAT mapping and filtering behavior (fold)
- [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624.html): incremental checksum update (fold)
- [nftables wiki: Conntrack helpers](https://wiki.nftables.org/wiki-nftables/index.php/Conntrack_helpers): `ct helper` objects (fold)
- [RFC 3948](https://www.rfc-editor.org/rfc/rfc3948.html): UDP encapsulation of IPsec through NAT (fold)
- [RFC 4864 §2.2](https://www.rfc-editor.org/rfc/rfc4864.html#section-2.2): "NAT is not a firewall": IPv6 network protection without NAT (What if)
- [RFC 1631: The IP Network Address Translator (NAT)](https://www.rfc-editor.org/rfc/rfc1631.html), Egevang and Francis, May 1994: §1 and the abstract, address reuse as a short-term answer to depletion, its advantage and its cost; the Acknowledgments, the 1993 paper and Van Jacobson (Concepts, Introduction)
- [RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3), February 1996: the private address ranges (Introduction)
- [RFC 3022, Preface](https://www.rfc-editor.org/rfc/rfc3022.html): extends RFC 1631 with address and port translation (Introduction)
