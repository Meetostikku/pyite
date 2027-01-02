# The Internet edge: published servers, egress and spoofing filters

## Introduction

**What the problem is.** A site's Internet edge is where the whole Internet meets it. The edge
firewall has three jobs there: let the Internet reach the few servers the site publishes and
nothing else, let out only what the site needs, and refuse packets from the Internet that claim an
address they can't have. Get any one wrong and the rest of the site's policy starts from a hole.

**Where it came from.** `firewall-primer` tells how firewalls began, with one gateway between a
company and the Internet, and how the classic layout added a demilitarized zone (DMZ) for the
servers the Internet may reach. The `policy` series built that on one firewall. This series builds
it the way a real site does, with separate edge and internal firewalls, to a written security plan.

**Where this lab fits.** This is the first lab of the `site` series, stage 3 of the module, and it
builds the edge on `fw-a`. The next labs build on it: `firewall-site-pair` makes the edge a pair of
firewalls, `firewall-site-internal` the inside zones, and `firewall-site-evidence` the logs and the
checklist an assessor asks for. `firewall-site-assess` then assesses a site like it.

## Before you start

- The `firewall-policy` series: zones, verdict maps and deny by default on one firewall. This series builds a whole site with the same tools.
- `compliance-reading-stigs`: how a Security Technical Implementation Guide (STIG) checklist records a verdict and its evidence. The site's checklist uses that format.

## Scenario

A small company runs this site. Somebody wired it and routed it, and wrote a security plan, but nobody built the firewalls. Today every node reaches every other node, from the Internet too.

Over four labs you build the site to its plan: the Internet edge (this lab), the edge as a pair of firewalls, the internal zones, and the evidence an assessor asks for. Every check runs from the assessor's two laptops, `ext-assessor` on the Internet and `int-assessor` inside, or from the zone it is about.

No check reads a firewall's files: a rule that looks right but doesn't work is still a finding.

| Node | Zone | Role | Addresses |
|---|---|---|---|
| `inet` | outside | the Internet's router (FRRouting) | `203.0.113.254`, `2001:db8:ff::fe` towards the site |
| `ext-assessor` | outside | the assessor's laptop on the Internet | `198.51.100.10`, `2001:db8:e1::10` |
| `inet-scan` | outside | an attacker on the Internet | `198.51.100.138`, `2001:db8:e2::10` |
| `fw-a`, `fw-b` | edge | the edge firewalls (this lab: `fw-a`) | outside `.2`/`.3`, demilitarized zone (DMZ) `172.16.20.2`/`.3`, transit `10.0.0.2`/`.3` |
| `fw-core` | inside | the internal firewall (lab 3) | transit `10.0.0.4`, a gateway `.1` in each inside zone |
| `web1`, `dns1`, `proxy1` | dmz | the web server, the Domain Name System (DNS) server, the users' web proxy | `172.16.20.10`, `.11`, `.12`; `2001:db8:1:20::10`, `::11`, `::12` |
| `staff1`, `guest1` | staff, guest | a staff laptop and a visitor's laptop | `10.1.10.10`, `10.1.20.10` |
| `app1`, `db1` | app, db | the application server and its database | `10.2.10.10`, `10.2.20.10` |
| `admin1`, `log1`, `int-assessor` | mgmt | the jump host, the central log server, the inside assessor | `10.9.10.10`, `10.9.20.10`, `10.9.30.10` |

Every inside host also has an IPv6 address in `2001:db8:1::/48`: zone `10.1.10.0/24` is `2001:db8:1:110::/64`, and so on. `sw-out`, `sw-dmz` and `sw-tr` are Linux bridges, the switches of the shared segments.

> **What's real here.** The firewalls are Linux containers filtering with the real nftables in the lab virtual machine's kernel. The "Internet" is one router and three hosts on documentation addresses (Request for Comments (RFC) 5737 for IPv4, RFC 3849 for IPv6). Servers answer on their Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) ports with small stand-ins: `tcp/22` is an echo service, not a Secure Shell (SSH) server, and `proxy1:3128` accepts connections without proxying. The grid only needs something to answer.

## Concepts for this lab

### The plan comes first

Read it now, on `admin1`:

```bash on:admin1
cat /root/plan/README.txt
cat /root/plan/flows.txt
```

`flows.txt` lists every flow between zones the site needs, one per line: from, to, services. Anything not listed is denied, in IPv4 and IPv6 alike.

That is the rule "deny by default, allow by exception", control SC-7(5) of the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53. The plan's checklist names the requirement that carries it: V-206694 in the Firewall Security Requirements Guide (SRG).

### The flow grid

`assess grid`, on every node, reads the plan and tries every service of every host in another zone, over IPv4 and IPv6. It prints one line per probe: the plan's answer (`open` or `closed`), what it found, and `ok` or `DIFFERS`. It is the same idea as `flowgrid` in the policy series (`firewall-policy-zones`), grown to a whole site and its published addresses.

| Found | Meaning |
|---|---|
| `open` | the connection was made: the first segment, a synchronize (SYN), was answered (for UDP: an answer came back) |
| `filtered` | no answer in 2 s: something dropped it |
| `refused` | a reset or an unreachable came back: nothing listens, or a firewall rejected it |

From the Internet it uses the addresses the Internet sees: `192.0.2.80` for `web1`, not `172.16.20.10`. Options: `--to ZONES` limits the targets, `-4` or `-6` one Internet Protocol (IP) version, `--save` keeps the result in `/root/evidence`.

### Destination NAT and the DMZ

The site owns `192.0.2.0/24` on the Internet; its servers have private addresses. **Destination network address translation (DNAT)** rewrites the destination of a packet arriving for `192.0.2.80` to `172.16.20.10`, before routing, and connection tracking rewrites the replies back. The servers that the Internet may reach sit in their own zone, the **DMZ** (demilitarized zone), so a broken web server isn't on the staff network. IPv6 needs no translation: `web1` has a public IPv6 address, and the filter does the work.

## Part 1 — Zones and published servers on fw-a

### The idea

`fw-a` has three interfaces, one per zone: `eth1` outside, `eth2` the DMZ, `eth3` transit, the link to `fw-core` and all the inside zones. A forward chain with policy drop sends each pair of zones to its own chain with a **verdict map** (`vmap`). A pair that isn't in the map is dropped.

### See it

```bash on:ext-assessor
assess grid
```

22 of its 29 probes differ from the plan: every host in the site answers the Internet.

The card shows the outside segment while the grid runs. Each line is a network link.

```show
title: "The outside assessor's grid against fw-a"
text: "Live: the outside segment between inet and sw-out while you run the grid. Each dot is one TCP SYN or a reply."
live:
  link: inet:eth1
  filter: tcp
  label: "grid probes"
  color: "#e8590c"
simulate:
  - caption: "Before Task 1: a probe for app1's tcp/22 crosses fw-a and fw-core and is answered. The Internet reaches the application server."
    send: [{path: [ext-assessor, inet, sw-out, fw-a, sw-tr, fw-core, app1], label: "SYN tcp/22", color: "#e8590c"}]
    ports: {fw-a:eth1: {text: "all open", tone: bad}}
  - caption: "After Task 1: a probe for 192.0.2.80 tcp/443 meets the DNAT rule, becomes 172.16.20.10, and outside_to_dmz accepts it."
    send: [{path: [ext-assessor, inet, sw-out, fw-a, sw-dmz, web1], label: "SYN 192.0.2.80:443", color: "#e8590c"}]
  - caption: "The same probe for app1 matches no pair in the map (eth1 to eth3): the forward policy drops it, and the grid says filtered."
    send: [{path: [ext-assessor, inet, sw-out, fw-a], label: "SYN tcp/22", color: "#e8590c", drop: "policy drop"}]
    ports: {fw-a:eth1: {text: "web and DNS only", tone: ok}}
```

**Predict.** After Task 1, which of the DMZ's three servers answers the Internet, and on which ports?

**Task 1.** Write `fw-a`'s rule set as parts in `/etc/fw/site.d`, and load them:

```bash on:fw-a
mkdir -p /etc/fw/site.d
cat > /etc/fw/site.nft <<'NFT'
#!/usr/sbin/nft -f
# The site's edge rule set: fw-a, and from firewall-site-pair the same files on fw-b.
# Each table is created, deleted and built again from the parts in site.d (in name order),
# so loading this file twice gives the same result.
table inet staging
delete table inet staging
table ip quicknat
delete table ip quicknat
table inet site
delete table inet site
table ip site_nat
delete table ip site_nat
include "/etc/fw/site.d/*.nft"
NFT
cat > /etc/fw/site.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 outside, eth2 dmz, eth3 transit (to fw-core and the inside zones)
table inet site {
  # What reaches fw-a itself
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto ipv6-icmp accept
    iifname { "eth2", "eth3" } icmp type echo-request accept
  }

  # What fw-a forwards: one chain per pair of zones, every other pair dropped
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth1" . "eth2" : jump outside_to_dmz,
      "eth3" . "eth2" : jump inside_to_dmz,
      "eth2" . "eth1" : jump dmz_to_outside
    }
  }

  # The Internet reaches the published services only
  chain outside_to_dmz {
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
  }

  # The inside reaches the DMZ for the planned services only
  chain inside_to_dmz {
    ip saddr { 10.1.10.0/24, 10.1.20.0/24 } ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 saddr { 2001:db8:1:110::/64, 2001:db8:1:120::/64 } ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 10.9.10.10 tcp dport 22 accept
    ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }

  # The DMZ's own way out: nothing yet
  chain dmz_to_outside {
  }
}

# Destination NAT: the site's public addresses lead to the DMZ servers
table ip site_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth1" ip daddr 192.0.2.80 tcp dport { 80, 443 } dnat to 172.16.20.10
    iifname "eth1" ip daddr 192.0.2.53 meta l4proto { tcp, udp } th dport 53 dnat to 172.16.20.11
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
  }
}
NFT
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from the transit side only (narrowed to admin1 in firewall-site-internal)
table inet site {
  chain input {
    iifname "eth3" tcp dport 22 accept
  }
}
NFT
nft -f /etc/fw/site.nft
```

The parts that are new since `firewall-policy`:

| Piece | Meaning |
|---|---|
| `table inet staging` then `delete table inet staging` | creates the table if it is missing, then deletes it: a load that works the first time and every time after. `staging` and `quicknat` are the open router's old tables |
| `include "/etc/fw/site.d/*.nft"` | reads every part in name order. Two parts may add to the same chain: `15-mgmt.nft` adds a rule to `input` |
| `iifname . oifname vmap { … }` | joins the in and out interface names into one key, and jumps to the chain the map gives for it |
| `meta l4proto { tcp, udp } th dport 53` | TCP or UDP (`l4proto`), destination port 53 in the transport header (`th`), one rule for both |
| `icmpv6 type { … } accept` | the IPv6 error messages that must cross a firewall (RFC 4890 §4.3.1). Routers never fragment IPv6 packets, so a sender learns the path's size limit only from `packet-too-big` (RFC 8200 §5) |
| `type nat hook prerouting priority dstnat` | a chain that sees packets before routing, where a new destination still changes the route |
| `dnat to 172.16.20.10` | rewrites the destination; the reply gets `192.0.2.80` back from connection tracking |
| `table ip site_nat` | NAT for IPv4 only. Not named `nat`: Docker owns an `ip nat` table in every container |

Run `assess grid` on `ext-assessor` again, then on `web1` with `--to staff,guest,app,db,mgmt`.

### What happened

From the Internet, `0 differ`: only `web1` on `tcp/80` and `tcp/443` and `dns1` on port 53 answer, at `192.0.2.80`, `192.0.2.53` and their IPv6 addresses. `proxy1`, `app1` and everything else show `filtered`.

The DMZ reaches no inside zone, because no map entry starts at `eth2` and ends at `eth3`. A pair that nobody wrote is closed, which is deny by default at the level of zones.

```quiz
question: "Someone starts a database on web1, tcp/5432. Can the Internet reach it?"
choices:
  - text: "No: outside_to_dmz names web1's ports 80 and 443 only, and nothing else in the chain accepts"
    correct: true
    why: "Inside the zone pair, deny by default still applies: a jump chain that ends without a verdict returns to forward, whose policy drops."
  - text: "Yes, because eth1 to eth2 is in the verdict map"
    why: "The map only picks the chain; that chain must accept the packet."
  - text: "Only over IPv6, since IPv6 is not translated"
    why: "The IPv6 rules name the same two ports."
```

## Part 2 — Egress: only the DMZ's relays go out

### The idea

Malware that gets onto a server tries to call home. The plan lets two hosts reach the Internet: `dns1` for DNS and `proxy1` for the web. Users reach the web through `proxy1` on `tcp/3128`, never directly. This is egress filtering, requirement V-206704: "The firewall must apply egress filters to traffic that is outbound from the network through any internal interface."

The DMZ's outbound IPv4 traffic leaves from `192.0.2.1` (source NAT), since the Internet has no route to `172.16.20.0/24`.

```bash on:proxy1
assess grid --to outside
```

Today nothing from the DMZ reaches the Internet (Task 1 left `dmz_to_outside` empty), so `proxy1`'s web probes differ.

```show
title: "Who may leave the site"
text: "Step through three attempts to reach the Internet, after Task 2."
simulate:
  - caption: "staff1 opens tcp/3128 on proxy1. fw-core forwards it, fw-a's inside_to_dmz accepts it."
    send: [{path: [staff1, fw-core, sw-tr, fw-a, sw-dmz, proxy1], label: "SYN tcp/3128", color: "#e8590c"}]
  - caption: "proxy1 fetches the page: dmz_to_outside accepts tcp/443 from 172.16.20.12, and source NAT changes the source to 192.0.2.1."
    send: [{path: [proxy1, sw-dmz, fw-a, sw-out, inet, ext-assessor], label: "SYN tcp/443 from 192.0.2.1", color: "#e8590c"}]
  - caption: "staff1 tries the Internet directly. The pair eth3 to eth1 isn't in the map: dropped."
    send: [{path: [staff1, fw-core, sw-tr, fw-a], label: "SYN tcp/443", color: "#e8590c", drop: "no zone pair"}]
    ports: {fw-a:eth1: {text: "proxy1 and dns1 only", tone: ok}}
```

**Task 2.** Fill the DMZ's way out, and add the source NAT:

```bash on:fw-a
cat > /etc/fw/site.d/20-egress.nft <<'NFT'
# The DMZ's way out: dns1 for DNS, proxy1 for the web. Nothing else leaves the site.
table inet site {
  chain dmz_to_outside {
    ip saddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 172.16.20.12 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:20::12 tcp dport { 80, 443 } accept
  }
}
table ip site_nat {
  chain postrouting {
    oifname "eth1" ip saddr 172.16.20.0/24 snat to 192.0.2.1
  }
}
NFT
nft -f /etc/fw/site.nft
```

A part may add rules to a chain another part created: `chain dmz_to_outside { … }` without a `type` line adds to the existing chain. `snat to 192.0.2.1` rewrites the source on the way out (`oifname "eth1"`). Run the grid with `--to outside` on `proxy1`, `dns1` and `web1`, and with `--to outside,dmz` on `staff1` and `guest1`.

### What happened

`proxy1` reaches `tcp/80` and `tcp/443` on the Internet, `dns1` port 53, and `web1` nothing at all: a web server answers, it doesn't browse. `staff1` reaches the Internet only through `proxy1`. Its direct probes are `filtered`, because no map entry joins `eth3` and `eth1`.

```quiz
question: "Why does web1 get no way out at all, not even DNS?"
choices:
  - text: "The plan sends DNS through dns1; web1 needs no direct Internet access to answer requests"
    correct: true
    why: "Replies to the Internet's requests pass on ct state established; only new outbound connections need a rule."
  - text: "Because DNAT blocks outbound traffic"
    why: "DNAT only rewrites inbound destinations."
  - text: "Because web1 is IPv6 only"
    why: "web1 has both addresses."
```

## Part 3 — Spoofed sources from the Internet

### The idea

A packet's source address is whatever its sender writes. An attacker on the Internet can send a packet "from" `10.1.10.10`, hoping a rule that trusts the staff zone lets it in.

Requirement V-206703 asks for ingress filters on every external interface: packets arriving on `eth1` must not claim an address that can't be outside. That includes the site's own `192.0.2.0/24` and `2001:db8:1::/48`, private addresses (RFC 1918, RFC 4193) and special ones such as loopback (RFC 6890).

This is the filtering of Best Current Practice (BCP) 38, RFC 2827, done at the receiving edge.

BCP 38 answers denial-of-service attacks with forged addresses. Its idea is to filter where the traffic starts: a provider knows which addresses its customer owns, so it can drop everything else the customer sends. Then a forged packet never sets out, and a real one can be traced ([RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1)).

<details class="deeper"><summary>Going deeper: who wrote BCP 38</summary>

BCP 38 was written by Paul Ferguson and Daniel Senie, in May 2000 ([RFC 2827](https://www.rfc-editor.org/rfc/rfc2827.html)).

</details>

At the receiving end you know much less. fw-a can only reject sources that are impossible on the outside: its own prefixes, and addresses that never belong on the Internet. A forged packet that borrows some stranger's real address looks perfectly normal here. So this filter protects the site's own trust in its inside addresses. It doesn't replace the filtering that every network owes the others at its exit.

The chain hooks `prerouting` at priority `raw`, before connection tracking, so a forged packet never gets a connection-tracking entry or a NAT decision.

```show
title: "A forged source on the outside interface"
text: "Step through two SYNs from inet-scan to web1, after Task 3."
simulate:
  - caption: "inet-scan sends a SYN to 192.0.2.80 with staff1's address 10.1.10.10 as its source. The antispoof chain finds it in bogons4 and drops it."
    send: [{path: [inet-scan, inet, sw-out, fw-a], label: "SYN from 10.1.10.10", color: "#c92a2a", drop: "antispoof"}]
  - caption: "The same SYN with inet-scan's real address passes antispoof, DNAT and outside_to_dmz, and web1's sensor logs it."
    send: [{path: [inet-scan, inet, sw-out, fw-a, sw-dmz, web1], label: "SYN from 198.51.100.138", color: "#e8590c"}]
    ports: {fw-a:eth1: {text: "ingress filter", tone: ok}}
```

**Predict.** Today, does `web1` see a SYN that claims to come from `staff1` but arrives from the Internet?

Run **Test your defense: spoofed inside sources from the Internet** in **Tests**, then **web1: what the sensor saw**. The sensor is `tcpdump` on `web1`, logging the test's marked packets: source port `31337` for the forged ones, `31338` for the real ones. Both kinds arrive.

**Task 3.** Drop them on `eth1`:

```bash on:fw-a
cat > /etc/fw/site.d/30-antispoof.nft <<'NFT'
# Ingress filtering on the outside interface, before connection tracking sees the packet
table inet site {
  set bogons4 {
    type ipv4_addr; flags interval
    elements = { 0.0.0.0/8, 10.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.2.0/24, 192.168.0.0/16 }
  }
  set bogons6 {
    type ipv6_addr; flags interval
    elements = { ::1/128, 2001:db8:1::/48, fc00::/7 }
  }
  chain antispoof {
    type filter hook prerouting priority raw; policy accept;
    iifname "eth1" ip saddr @bogons4 counter drop
    iifname "eth1" ip6 saddr @bogons6 counter drop
  }
}
NFT
nft -f /etc/fw/site.nft
```

| Piece | Meaning |
|---|---|
| `set bogons4 { type ipv4_addr; flags interval … }` | a named set of address ranges (`interval` allows prefixes) |
| `priority raw` | `-300`: before connection tracking, which hooks at `-200` |
| `ip saddr @bogons4 counter drop` | source in the set: count and drop |

Run the attack test again, and the sensor test.

### What happened

Only the `31338` packets reach `web1` now, over IPv4 and IPv6. `nft list set inet site bogons4` lists the ranges, and `nft list chain inet site antispoof` shows the counters that the forged packets raised. `198.51.100.0/24` isn't in the set: it is the Internet here, so this lab treats it as outside.

```quiz
question: "Why does the antispoof chain run at priority raw rather than in forward?"
choices:
  - text: "So a forged packet is dropped before connection tracking and NAT handle it"
    correct: true
    why: "In forward, the packet would already have a conntrack entry and a DNAT decision."
  - text: "Because forward can't match source addresses"
    why: "It can; the point is doing it earlier."
  - text: "Because raw is the only hook that sees IPv6"
    why: "Every inet hook sees both IP versions."
```

## Summary

- The plan came first. It lists every flow between zones that the site needs, and anything not listed is denied, in IPv4 and IPv6 alike.
- Before you started, every host in the site answered the Internet. Now only the web server's two ports and the DNS server's port 53 do.
- Destination NAT publishes a private server at a public address. IPv6 needs no translation, so the filter alone does the work there.
- A pair of zones that nobody wrote into the map is closed. That is why the DMZ reaches no inside zone.
- Egress filtering leaves two hosts a way out, one for DNS and one for the web. Users reach the web only through the proxy.
- Packets from the Internet that claim an inside address, or one that never belongs there, are dropped before connection tracking sees them.
- You proved each step with a grid run from the zone it is about, not by reading rules.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow grid | A run that tries every service of every host in another zone and compares the answer with the plan | The flow grid |
| Filtered, refused | No answer in 2 s, so something dropped it; or a reset or an unreachable came back | The flow grid |
| Destination NAT | Rewrites the destination of an arriving packet before routing; replies are rewritten back | Destination NAT and the DMZ |
| DMZ | The zone of the servers the Internet may reach, apart from the inside | Destination NAT and the DMZ |
| Verdict map | Sends each pair of zones to its own chain; a pair not in the map is dropped | Part 1 — Zones and published servers on fw-a |
| Egress filter | Limits what may leave the network, so that malware can't call home | Part 2 — Egress: only the DMZ's relays go out |
| Source NAT | Rewrites the source of outbound packets to an address the Internet has a route to | Part 2 — Egress: only the DMZ's relays go out |
| Ingress filter | Drops arriving packets that claim an address that can't be outside | Part 3 — Spoofed sources from the Internet |
| Bogon | Here, a source address in the set of ranges that can't come from the Internet | Part 3 — Spoofed sources from the Internet |

## Verify

```console
labctl check firewall-site-edge
```

## Security lens

- An attacker on the Internet now sees two servers and four ports. Every other address of the site is `filtered`: no reset, nothing to learn.
- If `web1` is broken into, it can't call out and can't open the inside. The attacker's next step would be the DMZ's neighbors, which `fw-a` doesn't see: traffic inside one zone never crosses a firewall.
- `fw-a` is still alone. Pull its power and the site is cut off: the next lab adds `fw-b`.

## Further consideration

1. `proxy1` may reach any address on the Internet on `tcp/80` and `tcp/443`. What would you need to narrow that further, and why is it hard with addresses alone?
2. The bogon sets are written by hand. What breaks if the site gets a second public prefix and nobody updates `bogons4`?

## Reference

- [NIST SP 800-53 Rev. 5 (OSCAL catalog, release 5.2.0)](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json): SC-7(5) "Deny by Default — Allow by Exception" (Concepts)
- [Firewall SRG V-206694](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206694), [V-206703](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206703), [V-206704](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206704): the requirements, quoted in Parts 2 and 3
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): verdict maps, concatenations (`.`), `th`, `meta l4proto`, `dnat`, `snat`, sets with `flags interval`, the `raw` and `dstnat` priorities, `include` (Parts 1–3)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): the hook priorities, conntrack at -200 (Part 3)
- [RFC 8200 §5](https://www.rfc-editor.org/rfc/rfc8200.html#section-5): IPv6 packets are not fragmented by routers (Part 1)
- [RFC 4890 §4.3.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.3.1): ICMPv6 errors a firewall must forward (Part 1)
- [RFC 2827 (BCP 38)](https://www.rfc-editor.org/rfc/rfc2827.html): ingress filtering of forged sources (Part 3)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html), [RFC 4193](https://www.rfc-editor.org/rfc/rfc4193.html), [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html): private and special-purpose ranges in the bogon sets (Part 3)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html), [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849.html): documentation addresses for the Internet and the site (Scenario)
- [RFC 2827 §1](https://www.rfc-editor.org/rfc/rfc2827.html#section-1), P. Ferguson and D. Senie, May 2000: why BCP 38 was written, and what filtering at the source gains (Part 3, Going deeper: who wrote BCP 38)
