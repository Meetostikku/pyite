# Internal zones and the management path

## Introduction

**What the problem is.** A site that is strict at its edge and flat inside has one weak point: the
first machine an attacker gets inside reaches everything else. **Segmentation** divides the inside
into zones with a firewall between them, so each flow between zones is allowed on purpose. The
firewalls themselves need the same care: whoever can reach a firewall's management port can change
the policy.

**Where it came from.** `firewall-primer` tells how firewalls began at the edge. National Institute
of Standards and Technology (NIST) Special Publication (SP) 800-41 Rev. 1 already drew several layers
of firewalls, one behind the other (§3.3), and the `policy` series built internal zones on one
firewall. Managing devices over a path of their own is an old operators' requirement too; Concepts
reads what Request for Comments (RFC) 3871 said about it in 2004.

**Where this lab fits.** This is the third lab of the `site` series. The edge is now the pair that
`firewall-site-pair` built; this lab gives `fw-core` the inside zones and narrows every firewall's
management to `admin1`. The last lab of the series, `firewall-site-evidence`, adds the logs and
the checklist.

## Before you start

- `firewall-site-pair`: the previous lab of this series. The edge is now a pair, `fw-a` and `fw-b`, with one rule set.
- `firewall-policy-ipv6`: IPv6 extension headers and why a firewall drops the type 0 routing header.

## Scenario

The edge keeps the Internet out. Inside, `fw-core` still routes every zone to every other: a guest's laptop reaches the database, and anyone reaches every firewall's management port. The plan's flow list covers the inside too. It also says "each firewall is managed only from admin1", the administrators' jump host in the management zone.

`fw-core` has one interface per zone:

| Interface | Zone | Host | Gateway |
|---|---|---|---|
| `eth1` | transit | the edge pair (`10.0.0.1`, the pair's Virtual IP (VIP) address) | — |
| `eth2` | staff | `staff1` | `10.1.10.1`, `2001:db8:1:110::1` |
| `eth3` | guest | `guest1` | `10.1.20.1`, `2001:db8:1:120::1` |
| `eth4` | app | `app1` | `10.2.10.1`, `2001:db8:1:210::1` |
| `eth5` | db | `db1` | `10.2.20.1`, `2001:db8:1:220::1` |
| `eth6`, `eth7`, `eth8` | mgmt | `admin1`, `log1`, `int-assessor` | `10.9.10.1`, `10.9.20.1`, `10.9.30.1` |

The three management hosts each have their own link here, so `fw-core` sees them apart. On a real site they would share one segment, and the rules would name their addresses, as these do too.

> **What's real here.** `fw-core` filters with nftables like the edge. `app1`'s `tcp/8080` and `db1`'s `tcp/5432` are stand-in listeners, not an application and a database: the grid only needs something to answer.

## Concepts for this lab

### Segmentation: the inside is zones too

Requirement V-206694, deny by default, holds at every firewall, not only the edge. The National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53 maps this kind of rule to AC-4, "Information Flow Enforcement": each flow between zones must be allowed on purpose. Dividing the inside into zones this way is called **segmentation**.

A three-tier application shows why. Staff reach the application, the application reaches the database, and nobody else reaches the database. If staff could open the database directly, one stolen staff password would be a stolen database.

What does this buy on an ordinary day? Nothing visible: every flow that worked still works. It pays on the day a laptop is infected, because the damage stops at the zone's edge instead of spreading to everything the laptop could reach.

The cost is upkeep. Each new service between zones needs a line in the plan and a rule in the firewall, and a flow nobody wrote down breaks on the day you enforce the plan. That is why the flow list comes before the rules.

### Management on its own path

Requirement V-264304 of the Network Device Management (NDM) Security Requirements Guide (SRG) asks devices to protect remote maintenance "by logically separated communications paths". Here that means one path: from `admin1` only, to `tcp/22` of every firewall and server. A staff laptop that could open a firewall's management port would be one step from changing the rules.

The strongest form of this is a separate network that carries nothing but management. Request for Comments (RFC) 3871, a list of operational security requirements for large Internet service provider networks from 2004, explains the choice.

Managing devices over the same network as user traffic is cheaper, since it needs no extra interfaces or lines. But a saturated link can make a device unmanageable unless out-of-band resources, meaning a separate path kept for management, are reserved, and over public interfaces attackers can reach the management service directly ([RFC 3871 §2.2](https://www.rfc-editor.org/rfc/rfc3871.html#section-2.2)).

This site takes the middle way: the management zone shares the firewalls with everyone else, and rules keep its path separate. It gains the second protection but not the first.

V-206707 adds that the site's firewall "must block all outbound management traffic": `admin1` reaches the inside, never the Internet.

## Part 1 — Users and servers

### The idea

`fw-core` gets the same structure as the edge: a forward chain with policy drop, and a verdict map from each pair of interfaces to its own chain. The plan's flows for the inside:

| From | To | Services |
|---|---|---|
| staff | demilitarized zone (DMZ): `proxy1`, `web1`, `dns1` | `tcp/3128`; `tcp/80`, `tcp/443`; port 53 for the Domain Name System (DNS) |
| guest | DMZ (`proxy1`) | `tcp/3128` |
| staff | `app1` | `tcp/8080` |
| `app1` | `db1` | `tcp/5432` |
| the edge firewalls | `log1` | `tcp/514` (used in the next lab) |

The same chain drops IPv6 packets with a **type 0 routing header** (RH0). That header lists addresses a packet must visit on its way, so a packet sent to an allowed host can be bounced on to one that isn't. RFC 5095 deprecated it in 2007; requirement V-223012 asks the firewall to inspect IPv6 extension headers.

```show
title: "The inside as a grid"
text: "Step through the plan's inside flows, one zone at a time, as fw-core's rules after Task 1."
tables:
  "fw-core: allowed":
    columns: [from, to]
    rows: []
simulate:
  - caption: "staff1 reaches app1's tcp/8080: the pair eth2 to eth4 jumps to staff_to_app, which accepts it."
    send: [{path: [staff1, fw-core, app1], label: "SYN tcp/8080", color: "#e8590c"}]
    tables: {"fw-core: allowed": {set: [["staff", "app1 8080"]]}}
  - caption: "app1 reaches db1's tcp/5432. staff1 trying the same is dropped: no entry eth2 to eth5."
    send: [{path: [app1, fw-core, db1], label: "SYN tcp/5432", color: "#e8590c"}, {from: staff1, to: fw-core, label: "SYN tcp/5432", drop: "no zone pair", at: 0.5}]
    tables: {"fw-core: allowed": {set: [["app", "db1 5432"]]}}
  - caption: "guest1 reaches proxy1 only, through fw-core and the edge pair."
    send: [{path: [guest1, fw-core, sw-tr, fw-a, sw-dmz, proxy1], label: "SYN tcp/3128", color: "#e8590c"}]
    tables: {"fw-core: allowed": {set: [["guest", "proxy1 3128"]]}}
  - caption: "A packet from staff1 to app1 with a type 0 routing header: rt type 0 drop, before any zone chain."
    send: [{from: staff1, to: fw-core, label: "IPv6 + RH0", color: "#c92a2a", drop: "rt type 0"}]
```

**Predict.** Today, can `guest1` open `db1`'s `tcp/5432`?

```bash on:guest1
assess grid
```

**Task 1.** Build `fw-core`'s rule set:

```bash on:fw-core
mkdir -p /etc/fw/core.d
cat > /etc/fw/core.nft <<'NFT'
#!/usr/sbin/nft -f
# fw-core's rule set, built from the parts in core.d (in name order)
table inet core
delete table inet core
include "/etc/fw/core.d/*.nft"
NFT
cat > /etc/fw/core.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 transit (the edge, the DMZ and the Internet behind it), eth2 staff, eth3 guest,
# eth4 app, eth5 db, eth6 admin1, eth7 log1, eth8 int-assessor (eth6-eth8 are the mgmt zone)
table inet core {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto ipv6-icmp accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    rt type 0 drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth2" . "eth1" : jump staff_to_edge,
      "eth3" . "eth1" : jump guest_to_edge,
      "eth2" . "eth4" : jump staff_to_app,
      "eth4" . "eth5" : jump app_to_db,
      "eth1" . "eth7" : jump edge_to_log
    }
  }

  # Staff use the proxy, the company web site and DNS in the DMZ
  chain staff_to_edge {
    ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
  }
  # Guests get the proxy, nothing else
  chain guest_to_edge {
    ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
  }
  chain staff_to_app {
    ip daddr 10.2.10.10 tcp dport 8080 accept
    ip6 daddr 2001:db8:1:210::10 tcp dport 8080 accept
  }
  chain app_to_db {
    ip saddr 10.2.10.10 ip daddr 10.2.20.10 tcp dport 5432 accept
    ip6 saddr 2001:db8:1:210::10 ip6 daddr 2001:db8:1:220::10 tcp dport 5432 accept
  }
  # The edge firewalls send their logs to log1
  chain edge_to_log {
    ip saddr { 10.0.0.1, 10.0.0.2, 10.0.0.3 } ip daddr 10.9.20.10 tcp dport 514 accept
    ip6 saddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3 } ip6 daddr 2001:db8:1:920::10 tcp dport 514 accept
  }
}
NFT
nft -f /etc/fw/core.nft
```

| Piece | Meaning |
|---|---|
| `table inet core` then `delete table inet core` | the same safe reload as the edge's `site.nft` |
| `rt type 0 drop` | matches the routing extension header's type field; an IPv4 packet never matches |
| `"eth4" . "eth5" : jump app_to_db` | the only way into the database zone |
| `ip saddr 10.2.10.10 ip daddr 10.2.20.10 tcp dport 5432` | names `app1` itself, not the whole app zone |
| `"eth1" . "eth7" : jump edge_to_log` | the edge firewalls' logs to `log1`, the next lab's flow |

Run `assess grid` on `staff1`, `guest1`, `app1` and `db1`, and **rh0: a type 0 routing header from staff1 to app1** in **Tests**.

### What happened

Each grid reads `0 differ`. `guest1` gets `proxy1` and nothing else; `db1` opens nothing at all, since it only answers. The RH0 test prints `no answer … dropped on the way`, and a plain synchronize (SYN) segment to the same port is answered, so it is the header that is dropped, not the flow.

The answer to the prediction: yes, before Task 1 `guest1` opened every port of every inside host.

**Try it.** Watch the database link while `app1` runs its grid: choose `db1`–`fw-core` in **Capture** with the filter `tcp port 5432`. Only `app1`'s connection crosses it.

```show
title: "The database link"
text: "Live: db1's link while app1 and staff1 run their grids. Only app1's SYNs for tcp/5432 reach db1."
live:
  link: db1:eth1
  filter: tcp port 5432
  label: "to db1:5432"
  color: "#e8590c"
simulate:
  - caption: "app1's grid opens db1's tcp/5432, over IPv4 and IPv6: the two connections the plan allows."
    send: [{path: [app1, fw-core, db1], label: "SYN tcp/5432", color: "#e8590c"}]
  - caption: "staff1's grid tries the same port: dropped at fw-core, nothing on db1's link."
    send: [{from: staff1, to: fw-core, label: "SYN tcp/5432", drop: "policy drop"}]
```

```quiz
question: "Why does app_to_db name app1's address, when only app1 is in the app zone?"
choices:
  - text: "So a second server added to the app zone later doesn't get the database without a decision"
    correct: true
    why: "The rule says exactly what the flow list says: app1 to db1."
  - text: "Because nftables can't match interfaces in jump chains"
    why: "It can; the map already matched them."
  - text: "Because IPv6 needs an address"
    why: "Both IP versions have their own rule with addresses."
```

## Part 2 — The management path

### The idea

Three places must agree that only `admin1` manages:

- `fw-core` forwards `tcp/22` from `admin1`'s addresses to the firewalls and servers, and to nothing else;
- `fw-core` itself answers `tcp/22` only from `admin1`;
- `fw-a` and `fw-b` answer `tcp/22` only from `admin1`. Until now they accepted it from anything on the transit segment.

```show
title: "One way in for management"
text: "Step through three management attempts after Task 2."
simulate:
  - caption: "admin1 opens fw-a's tcp/22 at 10.0.0.2. fw-core forwards it (admin_ssh), and fw-a's input chain accepts admin1's address."
    send: [{path: [admin1, fw-core, sw-tr, fw-a], label: "SYN tcp/22", color: "#2b8a3e"}]
  - caption: "int-assessor, in the same zone, tries the same: fw-core's rule names admin1, not the zone. Dropped."
    send: [{from: int-assessor, to: fw-core, label: "SYN tcp/22", drop: "policy drop"}]
  - caption: "admin1 tries tcp/22 on ext-assessor, on the Internet. No rule forwards management out: dropped (V-206707)."
    send: [{from: admin1, to: fw-core, label: "SYN tcp/22 to the Internet", drop: "no rule"}]
```

**Predict.** Can `admin1` reach `fw-b`'s `tcp/22` today?

**Task 2.** On `fw-core`, the management path:

```bash on:fw-core
cat > /etc/fw/core.d/20-mgmt.nft <<'NFT'
# admin1 (the jump host) manages everything over tcp/22; the rest of the mgmt zone gets nothing
table inet core {
  chain input {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
  chain forward {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 jump admin_ssh
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 jump admin_ssh
  }
  chain admin_ssh {
    ip daddr { 10.0.0.1, 10.0.0.2, 10.0.0.3, 172.16.20.10, 172.16.20.11, 172.16.20.12, 10.2.10.10, 10.2.20.10, 10.9.20.10 } accept
    ip6 daddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3, 2001:db8:1:20::10, 2001:db8:1:20::11, 2001:db8:1:20::12,
                2001:db8:1:210::10, 2001:db8:1:220::10, 2001:db8:1:920::10 } accept
  }
}
NFT
nft -f /etc/fw/core.nft
```

On `fw-a` and `fw-b`, the same new file, replacing the edge's broader rule:

```bash on:fw-a
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from admin1, the jump host, only
table inet site {
  chain input {
    iifname "eth3" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth3" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
}
NFT
nft -f /etc/fw/site.nft
```

```bash on:fw-b
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from admin1, the jump host, only
table inet site {
  chain input {
    iifname "eth3" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth3" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
}
NFT
nft -f /etc/fw/site.nft
```

`admin_ssh` holds the list of everything `admin1` manages. `log1` is in it; `admin1`, `int-assessor`, `staff1` and the other user machines are not, because the plan manages servers and firewalls, not laptops. Run `assess grid` on `admin1` and `int-assessor`.

### What happened

`admin1`'s grid: `tcp/22` open on all three firewalls and all six servers, and closed on the Internet. `int-assessor` reaches nothing. From the transit segment itself, `fw-a` and `fw-b` no longer answer `tcp/22` from any address but `admin1`'s.

The answer to the prediction: no. Before Task 2 `fw-core` forwarded nothing from the management zone (Task 1 had no entry for it), so `admin1` was cut off until its path was written.

```quiz
question: "int-assessor sits in the management zone next to admin1. Why can't it open a firewall's tcp/22?"
choices:
  - text: "The rules name admin1's two addresses, not the management zone"
    correct: true
    why: "Being in the right zone isn't enough; the jump host is the only management source."
  - text: "Because int-assessor runs no SSH client"
    why: "The grid opens TCP connections itself."
  - text: "Because fw-core drops all traffic from eth8"
    why: "It drops everything from eth8 that no rule allows; for admin1's eth6 the rule exists."
```

## Summary

- Deny by default holds inside the site too. The internal firewall now lets through only the flows the plan lists.
- In a three-tier application, staff reach the application and only the application reaches the database, so one stolen staff password isn't a stolen database.
- Segmentation pays on the day a machine is infected. Its cost is upkeep: every new flow needs a line in the plan and a rule.
- Before you started, a guest's laptop could open every port of every inside host. Now it reaches the proxy and nothing else.
- IPv6 packets with a type 0 routing header are dropped, because the header can bounce a packet on to a host the rules don't allow.
- Only the jump host reaches the management port of the firewalls and servers, and three places must agree on that.
- The management zone shares the firewalls with user traffic, and rules keep its path separate. That protects the management service but not against a saturated link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segmentation | Zones inside the site, with every flow between them allowed on purpose | Segmentation: the inside is zones too |
| Three-tier application | Users reach the application, the application reaches the database, and nobody else does | Segmentation: the inside is zones too |
| Information flow enforcement | The NIST control behind this kind of rule, AC-4 | Segmentation: the inside is zones too |
| Management path | The one way to every device's management port: from the jump host only | Management on its own path |
| Out of band | Management over resources that user traffic doesn't share | Management on its own path |
| Type 0 routing header | An IPv6 header that lists addresses a packet must visit; deprecated | Part 1 — Users and servers |
| Jump host | The administrators' host, and the only one that may manage devices | Scenario |

## Verify

```console
labctl check firewall-site-internal
```

## Security lens

- An attacker on `guest1` now sees `proxy1` and nothing else. On `staff1`, the application, the DMZ's web and DNS, and the proxy. `db1` is reachable only by stealing `app1`.
- `admin1` is now the most valuable host of the site: it reaches every management port. Protect it as the plan's single point: strong authentication, nothing else running, and its sessions logged.
- The rules trust source addresses inside the site. `fw-core` has one interface per zone, so a host in the staff zone can't usefully forge `admin1`'s address: the packet would arrive on `eth2`, where no management rule applies.

## Further consideration

1. The plan lets staff reach `app1` on `tcp/8080` from the whole staff zone. What would you need to allow it per person instead of per address?
2. `log1` accepts logs from the edge on `tcp/514`. What should `fw-core` do about a log line that claims to come from `fw-a` but arrives from the staff zone?

## Reference

- [NIST SP 800-53 Rev. 5 (OSCAL catalog, release 5.2.0)](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json): AC-4 "Information Flow Enforcement" (Concepts)
- [NDM SRG V-264304](https://stigviewer.com/stigs/network_device_management_security_requirements_guide/2026-05-23/finding/V-264304): separate paths for management (Concepts, Part 2)
- [Firewall SRG V-206707](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206707), [V-223012](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223012): outbound management, IPv6 extension headers (Parts 1 and 2)
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095.html): Deprecation of Type 0 Routing Headers in IPv6 (Part 1)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): routing header expressions (`rt type`), verdict maps, `delete table` (Part 1)
- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final) §3.3: several layers of firewalls (Introduction)
- [RFC 3871 §2.2](https://www.rfc-editor.org/rfc/rfc3871.html#section-2.2), G. Jones (editor), September 2004: advantages and disadvantages of in-band management (Concepts)
