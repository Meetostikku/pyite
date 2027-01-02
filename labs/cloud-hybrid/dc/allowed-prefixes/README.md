# What the cloud announces, and how much it takes: allowed prefixes and the 100-route limit

## Introduction

**Where the series stands.** `cloud-hybrid-primer` told why a data center reaches its Virtual Private
Cloud (VPC) over private circuits, with a virtual private network (VPN) as the backup, and the series
`cloud-hybrid-dc` has built that design and chosen a primary circuit. This last lab of the series asks what
crosses a circuit, in each direction.

**The problem it solves.** A circuit carries routes both ways, and Amazon Web Services (AWS) sets rules for
each. Toward you, a Direct Connect gateway announces only the prefixes listed on its association, "the
allowed prefixes" (AWS, *Allowed prefixes interactions*). Toward AWS, each Border Gateway Protocol (BGP)
session on a virtual interface takes 100 routes by default, and one more brings the whole session down
(AWS, *Direct Connect quotas*). Both rules can make a change that looks like one line go wrong.

**Where it came from.** The usual way to stay under a limit is a summary route, and summaries exist because of an old shortage. Classless Inter-Domain Routing (CIDR) answered it by dropping address classes for prefixes of any length, assigned along the Internet's topology ([Request for Comments (RFC) 4632 §3](https://www.rfc-editor.org/rfc/rfc4632.html#section-3)); that history is told in the Introduction of `cloud-design-zones-address-plan`, in the Cloud design module.

**Where this lab fits.** This is the sixth and last lab of the series `cloud-hybrid-dc`, in the module "VPN
and private circuits", after `dx-traffic-engineering`. `cloud-hybrid-reading-circuits` Part 5 described the
limits. `cloud-hybrid-troubleshooting` follows, on the same network.

## Before you start

- `cloud-hybrid-dc-dx-traffic-engineering`: the communities and local preference that make location 1 the primary; this lab starts from it.
- `cloud-hybrid-reading-circuits`, Part 5: route limits, and what the cloud sends you.

## Scenario

Kestrel Water's circuits now carry everything between the data center and `vpc-app`, location 1 first, location 2 standing by, the VPN as the last resort. Two changes are on this week's list. The cloud team gives the meter-data platform its own address range in the VPC, `10.21.0.0/16`. And the meter team wants its 120 site networks, `172.16.0.0/24` to `172.16.119.0/24`, reachable from the cloud over the circuits. Both look like one-line changes. Your job: make each one, find out why neither does what was asked at first, and fix both the way Amazon Web Services (AWS) documents.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `dx-gateway` (the Direct Connect gateway's association, as the console shows it) | `10.250.0.10` | |
| `hub` | the transit gateway, route table `tgw-rt` | `10.255.1.1` to the VPC; `10.255.101.1`, `10.255.102.1` to the Direct Connect gateway | 64512 |
| `dx1`, `dx2` | Direct Connect locations 1 and 2, built by the lab | `169.254.101.1`, `169.254.102.1` | 64513 to you |
| `onprem2` | the circuit router | `169.254.101.2`, `169.254.102.2`; `192.168.255.1` to `onprem1` | 65010 |
| `onprem1` | the VPN router, with the Local Area Network (LAN) `192.168.10.0/24` | `192.168.255.0`; tunnels `169.254.10.2`, `169.254.10.6` | 65010 |

## Concepts for this lab

**Two attachments, two ways of announcing.** The transit gateway reaches the data center through two attachments, and each one decides differently what the data center hears.

| Attachment | What it announces to the data center | Source |
|---|---|---|
| Site-to-Site VPN, with BGP | "the routes in the route table associated with the VPN attachment": every VPC range propagated there, at once | AWS, *How AWS Transit Gateway works* |
| Direct Connect gateway | "only the allowed prefixes entered will be advertised to on-premises", shown "as originating from the Direct Connect gateway ASN" (its autonomous system number, ASN) | AWS, *Allowed prefixes interactions* |

So a new range propagated into `tgw-rt` reaches the data center over the VPN without anyone asking, and over the circuits only once someone adds it to the Direct Connect gateway's association.

AWS's own example makes the point from the other side: with a VPC of `10.0.0.0/16` and an allowed prefix of `10.0.0.0/24`, "you receive 10.0.0.0/24 [...] You do not receive 10.0.0.0/16 because we directly provision the prefixes that are in the allowed prefix list."

The allowed list is what you announce *for* the cloud, not a filter over what the VPCs have. That is why many teams put one wide prefix there, such as `10.0.0.0/8` in AWS's example, that covers every VPC they will ever attach. (For a Direct Connect gateway associated with a *virtual private gateway*, the list works the other way: a filter, and only the VPC's own range is announced.)

**What the lab builds.** moto has no Direct Connect, so the association is the lab's: `dx-gateway` on `ctl` keeps the allowed list, and `hub` applies it to what it sends the two circuit locations. One difference from AWS: the lab passes on a propagated range only if the list covers it exactly, so an allowed prefix with no VPC behind it is not announced here, where AWS would announce it anyway.

**The other direction has a limit.** What you announce to AWS over a private or transit virtual interface (VIF) is counted per BGP session: "Default of 100 each for IPv4 and IPv6", raisable "up to 1,000" with prefix controls. Over that, "the BGP session will go into an idle state", and AWS reports its status as down (AWS, *Direct Connect quotas*). Not the extra routes: the whole session, and every route on it.

In the lab, `dx1` and `dx2` do it with FRR's `neighbor … maximum-prefix 100 restart 1`: when a session's count goes over 100, FRR closes it with a NOTIFICATION, error code Cease, subcode 1, *Maximum Number of Prefixes Reached* (RFC 4486), and opens it again after the restart interval, given in minutes in FRR's code (`bgp_vty.c`). AWS doesn't document how soon it tries again; the minute is the lab's.

**Why the whole session goes.** BGP's specification leaves the choice to the operator. RFC 4271 lets a router with a configured upper bound either "(a) discards new address prefixes from the neighbor (while maintaining the BGP connection with the neighbor), or (b) terminates the BGP connection", sending a Cease in case (b) ([RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7)).

AWS documents (b) and doesn't say why. The difference is what survives: (a) keeps the session up without the prefixes past the bound, while (b) ends the session, and every route on it goes. RFC 4486 added a Cease subcode, "Maximum Number of Prefixes Reached", so that the neighbor can see why the session was closed ([RFC 4486 §3 and §4](https://www.rfc-editor.org/rfc/rfc4486.html)).

Who wrote RFC 4486 is in a fold in Part 5 of `cloud-hybrid-reading-circuits`.

**The usual fix is a summary.** A summary route (an *aggregate*) announces one shorter prefix that covers many longer ones. In FRR, `aggregate-address 172.16.0.0/17 summary-only` creates `172.16.0.0/17` as long as at least one route inside it is in the BGP table, and `summary-only` stops the longer routes from being announced at all (FRR, *BGP*, Route Aggregation). The cloud loses nothing it needs: every meter network is inside the `/17`, and `onprem2` still has each one.

**What aggregation is for, and what it costs.** Prefixes of any length exist so that routes can be summarized: they replaced address classes "so that aggregation can be used to facilitate scaling of the global routing system" ([RFC 4632 §3](https://www.rfc-editor.org/rfc/rfc4632.html#section-3)). The same fix works under a VIF's 100-route limit. What a summary costs is detail: the cloud can no longer tell one meter network from another, so it can't send them different ways.

## Part 1 — A new range in the VPC, and only the VPN knows

**Why.** Adding a CIDR block (Classless Inter-Domain Routing, an address range written with its prefix length) to a VPC is a cloud change: no one thinks of the data center's routers. Watch which of the two attachments tells the data center about it.

```show
title: One new range, two attachments
text: Step through the new CIDR block reaching tgw-rt, and what each attachment announces to the data center.
simplifies: One router per side; tunnel 2 and location 2 are left out. The allowed list is drawn as a note on the Direct Connect gateway's link.
stage:
  nodes:
    vrouter: {at: [60, 140], kind: router, label: "vpc-app"}
    hub: {at: [320, 140], kind: router, label: "tgw-rt"}
    dx1: {at: [580, 40], kind: router, label: "DX gateway"}
    onprem1: {at: [580, 240], kind: router, label: "VPN router"}
    onprem2: {at: [860, 40], kind: router, label: "circuit router"}
  links: [vrouter-hub, hub-dx1, {hub-onprem1: VPN}, dx1-onprem2, onprem1-onprem2]
tables:
  "what the data center hears":
    columns: [prefix, over the VPN, over the circuits]
    rows: [["10.20.0.0/16", yes, yes]]
simulate:
  - caption: "Task 1 adds 10.21.0.0/16 to vpc-app. The VPC's attachment propagates every CIDR block of the VPC, so tgw-rt has it at once."
    send: [{from: vrouter, to: hub, label: "10.21.0.0/16 propagated", color: "#1c7ed6"}]
  - caption: "The VPN announces the routes of its associated route table: onprem1 hears 10.21.0.0/16 over the tunnel."
    send: [{from: hub, to: onprem1, label: "UPDATE 10.21.0.0/16", color: "#2b8a3e"}]
    tables: {"what the data center hears": {set: [["10.21.0.0/16", yes, "no"]]}}
  - caption: "The Direct Connect gateway announces its allowed prefixes, and the list still holds only 10.20.0.0/16. Nothing new goes to onprem2."
    ports: {hub:dx1: {text: "allowed: 10.20.0.0/16", tone: warn}}
  - caption: "So lan1's traffic to the new range leaves by the VPN, while everything else uses the circuits. Task 2 adds the range to the list."
    send: [{path: [onprem2, onprem1, hub], label: "to 10.21.x.x", color: "#e8590c"}]
```

**Task 1.** On `ctl`, give `vpc-app` a second CIDR block, `10.21.0.0/16`, in a file of its own, and apply.

```bash on:ctl
cd /root/cloud
cat > meters.tf <<'TF'
# A second address range for vpc-app: the meter-data platform's
resource "aws_vpc_ipv4_cidr_block_association" "meters" {
  vpc_id     = aws_vpc.app.id
  cidr_block = "10.21.0.0/16"
}
TF
tofu apply -auto-approve -input=false -no-color
```

- `aws_vpc_ipv4_cidr_block_association`: one more IPv4 range on an existing VPC (Terraform AWS provider, *aws_vpc_ipv4_cidr_block_association*). AWS's rules for which ranges a VPC may add are in *VPC CIDR blocks*; `10.21.0.0/16` next to `10.20.0.0/16` is allowed.
- `vpc_id = aws_vpc.app.id`: the VPC from `network.tf`, by reference, so OpenTofu knows to create this after the VPC.

**Predict.** Which of `onprem1` and `onprem2` will have a route to `10.21.0.0/16` a few seconds later, and from whom?

Look on `hub`, then on both data center routers:

```bash on:hub
ip route show vrf tgw-rt
```

```text
10.20.0.0/16 via 10.255.1.0 dev eth1 onlink 
10.21.0.0/16 via 10.255.1.0 dev eth1 onlink 
10.255.1.0/31 dev eth1 proto kernel scope link src 10.255.1.1 
10.255.101.0/31 dev eth4 proto kernel scope link src 10.255.101.1 
10.255.102.0/31 dev eth5 proto kernel scope link src 10.255.102.1 
169.254.10.0/30 dev vpn0t1 proto kernel scope link src 169.254.10.1 
169.254.10.4/30 dev vpn0t2 proto kernel scope link src 169.254.10.5 
192.168.10.0/25 nhid 80 via 10.255.102.0 dev eth5 proto bgp metric 20 
192.168.10.0/24 nhid 79 via 10.255.101.0 dev eth4 proto bgp metric 20 
```

```on:onprem1
show bgp ipv4 unicast 10.21.0.0/16
```

```text
BGP routing table entry for 10.21.0.0/16, version 11
Paths: (2 available, best #1, table default)
  Advertised to peers:
  169.254.10.1 169.254.10.5 192.168.255.1
  64512
    169.254.10.1 from 169.254.10.1 (169.254.10.1)
      Origin incomplete, metric 0, valid, external, best (Local Pref)
      Last update: Sat Dec 26 00:59:29 2026
  64512
    169.254.10.5 from 169.254.10.5 (169.254.10.1)
      Origin incomplete, metric 0, localpref 50, valid, external
      Last update: Sat Dec 26 00:59:29 2026
```

```on:onprem2
show bgp ipv4 unicast 10.21.0.0/16
```

```text
BGP routing table entry for 10.21.0.0/16, version 19
Paths: (1 available, best #1, table default)
  Not advertised to any peer
  64512
    192.168.255.0 from 192.168.255.0 (192.168.255.0)
      Origin incomplete, metric 0, localpref 100, valid, internal, best (First path received)
      Last update: Sat Dec 26 00:59:29 2026
```

```bash on:ctl
dx-gateway
```

```text
Direct Connect gateway dxgw-kestrel, AS 64513, associated with transit gateway tgw
allowed prefixes (announced to you over every transit VIF):
  10.20.0.0/16
```

### What happened

`hub` put `10.21.0.0/16` into `tgw-rt` beside `10.20.0.0/16`, both through the VPC's attachment (`10.255.1.0`): one attachment, every CIDR block of the VPC. The Predict: only `onprem1` heard of it from the cloud, from both tunnels (`169.254.10.1` and `169.254.10.5`, AS path `64512`), and `onprem2` knows it only from `onprem1`, over internal BGP (iBGP). The circuits said nothing, because the Direct Connect gateway's allowed list still holds only `10.20.0.0/16`. Traffic to the new range leaves the data center by the VPN, and `cloud-hybrid-dc-dx-vpn-backup` showed why the cloud answers by the VPN too: for `10.21.x.x` there is nothing else. Nobody gets an alarm, because nothing is down.

```quiz
question: "The cloud team had attached a whole new VPC, 10.30.0.0/16, to the transit gateway instead, propagating into tgw-rt. What would the data center have heard?"
choices:
  - text: "The same: 10.30.0.0/16 over the VPN, nothing new over the circuits"
    correct: true
    why: "A propagated VPC range goes to every attachment that announces the route table, and the VPN does; the Direct Connect gateway announces only its allowed prefixes."
  - text: "10.30.0.0/16 over both, because Direct Connect gateway routes come before VPN routes"
    why: "That ranking is how the transit gateway chooses among routes it receives. What it announces over the circuits is the allowed list."
  - text: "Nothing at all until someone changes both attachments"
    why: "The VPN needs no change: it announces its associated route table, whatever is in it."
```

## Part 2 — Add the range to the allowed prefixes

**Why.** In AWS this is one setting on the association, in the console, in the command-line interface (`aws directconnect update-direct-connect-gateway-association` with `--add-allowed-prefixes-to-direct-connect-gateway`) or as `allowed_prefixes` of `aws_dx_gateway_association` in OpenTofu. The lab's `dx-gateway` stands in for all three.

```show
title: The allowed list grows by one
text: Live after Task 2. hub, the transit gateway's side of the association, sends location 1 an UPDATE for the new range on hub–dx1.
live: {link: "hub:eth4", filter: BGP, match: UPDATE, label: "UPDATE", color: "#2b8a3e", after: 2}
simulate:
  - {from: hub, to: dx1, label: "UPDATE 10.21.0.0/16", color: "#2b8a3e"}
  - {from: dx1, to: onprem2, label: "UPDATE 10.21.0.0/16", color: "#2b8a3e", at: 0.8}
```

**Task 2.** On `ctl`, add `10.21.0.0/16` to the association's allowed prefixes.

```bash on:ctl
dx-gateway allow 10.21.0.0/16
```

- `allow <prefix>`: adds one allowed prefix; `remove <prefix>` takes one away, and `dx-gateway` alone shows the list. In AWS the association's state is `updating` while a change is made, and "traffic which doesn't use that prefix is not impacted" (AWS, *Allowed prefixes interactions*).

Then look on `onprem2` and `onprem1` again:

```on:onprem2
show bgp ipv4 unicast 10.21.0.0/16
```

```text
BGP routing table entry for 10.21.0.0/16, version 20
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.255.0
  64513
    169.254.101.1 from 169.254.101.1 (10.255.101.0)
      Origin incomplete, localpref 200, valid, external, best (Local Pref)
      Last update: Sat Dec 26 01:06:52 2026
  64513
    169.254.102.1 from 169.254.102.1 (10.255.102.0)
      Origin incomplete, localpref 150, valid, external
      Last update: Sat Dec 26 01:06:52 2026
```

```bash on:onprem1
ip route show 10.21.0.0/16
```

```text
10.21.0.0/16 nhid 46 via 192.168.255.1 dev eth4 proto bgp metric 20 
```

### What happened

Within seconds both locations announced `10.21.0.0/16` to `onprem2`, with AS path `64513`, the Direct Connect gateway's AS, the same way as `10.20.0.0/16`. `onprem2`'s `FROM-CIRCUIT` route-maps gave the paths local preference 200 and 150, as for every circuit route, so the one from location 1 won, and `onprem1` now sends to the new range through `onprem2` (`192.168.255.1`).

The VPN paths stay in `onprem1`'s table as the backup. No change was needed on your routers: the policy you built in the earlier labs applies to every prefix the circuits bring. The habit to take away is on the cloud side: a change that adds a range to a VPC, or a VPC to a transit gateway, also needs the allowed list, or a wide allowed prefix that covers it from the start.

```quiz
question: "Kestrel's allowed list had been 10.0.0.0/8 from day one. What would the data center have heard after Task 1, and what would it have used?"
choices:
  - text: "10.0.0.0/8 over the circuits and 10.21.0.0/16 over the VPN, so traffic to the new range would still go by the VPN"
    correct: true
    why: "The /16 from the VPN is more specific than the /8 from the circuits, and the longest prefix is chosen first. A wide allowed prefix also needs the VPN to be filtered, or summarized, the same way."
  - text: "Only 10.0.0.0/8, so everything would go over the circuits"
    why: "The VPN still announces every range in its route table, the new /16 included, and onprem1 would prefer the longer match."
  - text: "Nothing changes: 10.0.0.0/8 isn't allowed on a transit association"
    why: "It is; AWS's own example uses 10.0.0.0/8 to cover two VPCs. Only overlapping lists between several transit gateways on one Direct Connect gateway are refused."
```

## Part 3 — The 101st prefix

**Why.** The meter team wants its 120 site networks reachable from the cloud. Each is a `/24` behind `onprem2` (the lab stands them in with blackhole routes, which drop whatever matches them), and the first idea is the obvious one: put them into BGP and let them through the outbound prefix list. Try it, and watch what the cloud does with more than 120 prefixes on a session that takes 100.

```show
title: One session, 121 prefixes, a limit of 100
text: Step through what happens on each transit VIF when onprem2 announces the meter networks one by one.
simplifies: Both locations behave the same; location 1 is drawn. The 120 UPDATEs are one dot.
stage:
  nodes:
    onprem1: {at: [60, 140], kind: router, label: "VPN router"}
    onprem2: {at: [320, 140], kind: router}
    dx1: {at: [580, 140], kind: router, label: "location 1, max 100"}
    hub: {at: [860, 140], kind: router, label: "tgw-rt"}
  links: [onprem1-onprem2, onprem2-dx1, dx1-hub, {onprem1-hub: VPN}]
tables:
  "the session onprem2–dx1":
    columns: [prefixes received, state]
    rows: [["1", Established]]
simulate:
  - caption: "onprem2 announces 192.168.10.0/24 and the 120 meter networks: 121 prefixes to location 1 (122 to location 2, with the /25)."
    send: [{from: onprem2, to: dx1, label: "UPDATE × 120", color: "#e8590c"}]
    tables: {"the session onprem2–dx1": {set: [["121", "over the limit"]]}}
  - caption: "dx1 counts past 100 and closes the session: NOTIFICATION, Cease, Maximum Number of Prefixes Reached. Every route on it goes, the data center's /24 and the cloud's /16s too."
    send: [{from: dx1, to: onprem2, label: "NOTIFICATION Cease/1", color: "#c92a2a"}]
    links: {onprem2:dx1: down}
    tables: {"the session onprem2–dx1": {set: [["0", "Idle"]]}}
  - caption: "With both circuits' sessions closed, both directions fall back to the VPN, as in the outage test, though every port and BFD are up."
    send: [{path: [onprem2, onprem1, hub], label: "to the cloud", color: "#e8590c"}]
  - caption: "A minute later dx1 tries again. While onprem2 still sends 121 prefixes, the session closes again; once it sends one summary, it stays up."
```

**Task 3.** On `onprem2`, make the 120 meter networks, put them into BGP, and widen the data center's prefix list to let them through to the circuits.

```bash on:onprem2
for i in $(seq 0 119); do vtysh -c "configure terminal" -c "ip route 172.16.$i.0/24 blackhole"; done
```

```on:onprem2
configure terminal
ip prefix-list DC-PREFIXES seq 20 permit 172.16.0.0/17 le 24
router bgp 65010
 address-family ipv4 unicast
  redistribute static
 exit-address-family
end
```

- `ip route 172.16.$i.0/24 blackhole`: a static route that drops what it matches; here it stands in for a meter site's network behind `onprem2`, so that BGP has a route to announce.
- `permit 172.16.0.0/17 le 24`: every prefix inside `172.16.0.0/17` with a length from 17 to 24 (`le`, less than or equal). `DC-PREFIXES` is the list `TO-DX1` and `TO-DX2` match, so this lets the 120 networks through to both locations.
- `redistribute static`: every static route of `onprem2` into BGP, the meter networks among them.

**Predict.** What will `show bgp ipv4 unicast summary` on `onprem2` show for the two circuit locations a few seconds later, and where will `lan1`'s traffic to `app1` go?

```on:onprem2
show bgp ipv4 unicast summary
show bgp neighbors 169.254.101.1
```

```text
BGP router identifier 192.168.255.1, local AS number 65010 VRF default vrf-id 0
BGP table version 164
RIB entries 246, using 31 KiB of memory
Peers 3, using 50 KiB of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.101.1   4      64513        88        91        0    0    0 00:00:53       Active        0 transit VIF
169.254.102.1   4      64513        94       104        0    0    0 00:00:53       Active        0 transit VIF
192.168.255.0   4      65010        55        53      164    0    0 00:33:58            3      120 onprem1, the VPN

Total number of neighbors 3
BGP neighbor is 169.254.101.1, remote AS 64513, local AS 65010, external link
 Description: transit VIF vif-dc-1, Direct Connect location 1
Hostname: dx1
  BGP version 4, remote router ID 0.0.0.0, local router ID 192.168.255.1
  BGP state = Active
(trimmed: timers, graceful restart, message and prefix statistics, address family policy)
  Connections established 7; dropped 7
  Last reset 00:00:42,  Notification received (Cease/Maximum Number of Prefixes Reached/Hard Reset)
(trimmed: addresses, timers and BFD)
```

```bash on:onprem1
ip route show 10.20.0.0/16
```

```text
10.20.0.0/16 nhid 57 via 169.254.10.1 dev tunnel1 proto bgp metric 20 
```

### What happened

Both circuit sessions went down within seconds of each other, and with them every route they carried in both directions: `onprem1` now sends to `10.20.0.0/16` by VPN tunnel 1. Both sessions are `Active`, trying to reconnect, with nothing sent, so for `onprem1` the VPN is the only way left to `10.20.0.0/16`.

`show bgp neighbors` says why: the last reset was a NOTIFICATION *received* from `169.254.101.1`, Cease, *Maximum Number of Prefixes Reached*. The cloud side counted 121 prefixes on location 1's session and 122 on location 2's, and closed both. Ports, virtual LANs (VLANs), Bidirectional Forwarding Detection (BFD) and the prefix list all worked as designed; the one number that mattered was a count on the provider's side, which you can't see and can only read about.

The meter networks themselves now reach the cloud only through the VPN: `onprem2` sent all 120 to `onprem1` (`PfxSnt`), and nothing in `onprem1`'s tunnel policy holds them back: on a VPN attachment the transit gateway takes 1,000 dynamic routes (AWS, *Site-to-Site VPN quotas*). So the change didn't fail outright; it moved every flow between the data center and the cloud onto the backup.

```quiz
question: "Location 1's session is closed for having 121 prefixes. Which of these brings it back for good?"
choices:
  - text: "Announcing fewer than 101 prefixes on it, for example one summary for the meter networks"
    correct: true
    why: "The cloud side tries again and closes the session again as long as the count is over the limit; with a summary the count is two (three on location 2, with the last lab's /25)."
  - text: "clear ip bgp 169.254.101.1 on onprem2"
    why: "It reopens the session, and the same 121 prefixes close it again at once."
  - text: "Turning BFD off on the session"
    why: "BFD only tells BGP that the path is down; the path is fine, and the limit is BGP's."
```

## Part 4 — One summary instead of 120 networks

**Why.** The cloud needs one route to reach all of the meter networks, not 120. A summary keeps the count low on both circuits and on the VPN, and it doesn't grow when the meter team adds its 121st site inside the same range.

```show
title: The summary replaces the meter networks
text: Step through the aggregate, the prefix list and the session coming back.
simplifies: Location 1 is drawn; location 2 does the same with its own community.
stage:
  nodes:
    onprem2: {at: [100, 140], kind: router}
    dx1: {at: [480, 140], kind: router, label: "location 1, max 100"}
    hub: {at: [860, 140], kind: router, label: "tgw-rt"}
  links: [onprem2-dx1, dx1-hub]
tables:
  "what onprem2 sends location 1":
    columns: [prefix, sent]
    rows: [["192.168.10.0/24", "yes"], ["172.16.0.0/24 … 172.16.119.0/24", "120 routes"]]
simulate:
  - caption: "aggregate-address 172.16.0.0/17 summary-only: onprem2 makes the /17 from the meter networks in its table, and stops announcing the /24s."
    tables: {"what onprem2 sends location 1": {set: [["172.16.0.0/17", "yes"], ["172.16.0.0/24 … 172.16.119.0/24", "suppressed"]]}}
  - caption: "DC-PREFIXES now lets through exactly 172.16.0.0/17. A minute after it closed the session, dx1 tries again and receives two prefixes."
    send: [{from: dx1, to: onprem2, label: "OPEN", color: "#1c7ed6"}, {from: onprem2, to: dx1, label: "UPDATE 172.16.0.0/17", color: "#2b8a3e", at: 0.8}]
    links: {onprem2:dx1: up}
  - caption: "hub has 172.16.0.0/17 by location 1 at local preference 210, from TO-DX1's community, and everything is back on the circuits."
    send: [{from: dx1, to: hub, label: "172.16.0.0/17, LP 210", color: "#2b8a3e"}]
```

**Task 4.** On `onprem2`, announce the meter networks as one summary, `172.16.0.0/17`, and let only the summary through `DC-PREFIXES`.

```on:onprem2
configure terminal
no ip prefix-list DC-PREFIXES seq 20
ip prefix-list DC-PREFIXES seq 20 permit 172.16.0.0/17
router bgp 65010
 address-family ipv4 unicast
  aggregate-address 172.16.0.0/17 summary-only
 exit-address-family
end
```

- `no ip prefix-list DC-PREFIXES seq 20`, then the same sequence number with `permit 172.16.0.0/17`: an entry can't be edited in place, so it is replaced. Without `le`, the entry matches the `/17` itself and nothing longer.
- `aggregate-address 172.16.0.0/17 summary-only`: the summary, announced while at least one route inside it is in the BGP table; `summary-only` suppresses the routes it covers toward every neighbor, `onprem1` included.

The sessions come back when the cloud's side tries again, up to a minute after it closed them. Then:

```on:onprem2
show bgp ipv4 unicast neighbors 169.254.101.1 advertised-routes
```

```text
BGP table version is 315, local router ID is 192.168.255.1, vrf id 0
Default local pref 100, local AS 65010
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>  172.16.0.0/17    0.0.0.0                  0         32768 ?
 *>i 192.168.10.0/24  0.0.0.0                       100      0 i

Total number of prefixes 2
```

```bash on:hub
ip route show vrf tgw-rt 172.16.0.0/17
```

```text
172.16.0.0/17 nhid 79 via 10.255.101.0 dev eth4 proto bgp metric 20 
```

### What happened

Two prefixes to location 1 (three to location 2, with Task 4 of the last lab's `/25`): far under the limit, and the sessions stayed up. The summary went out through `TO-DX1` and `TO-DX2` like the data center's `/24`, with the same communities, so the transit gateway sends to the meter networks by location 1, and by location 2 if location 1 fails. The `/24`s are still in `onprem2`'s table, suppressed toward its neighbors, so it still knows where each site is.

If the meter team ever needs more networks than a summary can cover, AWS's prefix controls raise the limit "up to 1,000"; a summary is still the first answer, because the same 100 applies to every VIF you build.

```quiz
question: "Why did Task 4 change DC-PREFIXES as well, instead of only adding the aggregate?"
choices:
  - text: "Without it, the 172.16.0.0/17 le 24 entry would still match each /24 if summary-only were ever removed; the exact entry lets nothing but the summary through"
    correct: true
    why: "summary-only already suppresses the /24s, but an outbound prefix list that lets only the summary through is the second guard: one mistake no longer closes both sessions."
  - text: "An aggregate is never announced unless a prefix list names it"
    why: "FRR announces the aggregate to every neighbor whose outbound policy permits it; the prefix list here is what permits it toward the circuits."
  - text: "AWS refuses summary routes that a prefix list doesn't match"
    why: "AWS sees only the prefixes you send; prefix lists are your router's own policy."
```

## The real cloud against what we built

| | AWS Direct Connect, transit VIF | Azure ExpressRoute, private peering | Google Cloud Interconnect | This lab |
|---|---|---|---|---|
| what the cloud announces to you | only the Direct Connect gateway association's allowed prefixes, from the gateway's AS | "It's always the virtual network address space that gets advertised", including peered virtual networks that use the remote gateway | by default, Cloud Router "Advertises subnet ranges"; custom mode "Gives you complete control" over what it advertises | the allowed list (`dx-gateway`), only for ranges propagated into `tgw-rt` |
| a new range in the cloud | not announced until it is in the allowed list | announced with its virtual network | announced with the subnets in default mode | not announced until it is in the list |
| limit on what you announce | 100 IPv4 and 100 IPv6 routes per BGP session, up to 1,000 with prefix controls | 4,000 IPv4 (10,000 with Premium) on private peering | 5,000 prefixes from one BGP peer | 100, `maximum-prefix 100` on `dx1` and `dx2` |
| over the limit | the session goes idle, reported as down | "The BGP session drops" | "Cloud Router resets the BGP session" | NOTIFICATION Cease/1, tried again after 1 minute |
| limit on what the cloud sends you | 200 prefixes per transit gateway on a transit VIF, IPv4 and IPv6 combined | 1,000 IPv4 prefixes on one ExpressRoute connection; over it, the connection to the gateway disconnects | (not covered here) | none |

## Summary

- A VPN attachment announces every route in its route table, while a Direct Connect gateway announces only its allowed prefixes, so a new cloud range can arrive over one and not the other.
- You added a range to the VPC and saw it reach the data center over the VPN alone, with nothing down and no alarm.
- Adding the range to the allowed prefixes brought it to the circuits, and your existing route policy preferred them without any change on your routers.
- On a transit gateway's association the allowed list is what gets announced, not a filter over what the VPCs have.
- A wide allowed prefix covers future ranges, but a more specific route over the VPN still wins over it.
- AWS takes 100 IPv4 routes per session on a private or transit VIF by default, and one route too many costs the whole session.
- You announced 120 more networks and lost both circuits at once, then brought them back with one summary route and an exact outbound prefix list.
- A summary keeps the count low as sites are added, but the cloud can no longer send single sites different ways.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Allowed prefixes | the list on a Direct Connect gateway's association that decides what is announced to the data center | Concepts for this lab |
| Association | the link between a Direct Connect gateway and a transit gateway, where the allowed prefixes are kept | Concepts for this lab |
| Prefix limit | the number of routes a BGP session accepts, counted on what you announce | Concepts for this lab |
| Prefix controls | the AWS setting that raises the limit, up to 1,000 routes | Concepts for this lab |
| Cease | the NOTIFICATION error code that closes a session; subcode 1 means too many prefixes | Concepts for this lab |
| Summary route (aggregate) | one shorter prefix announced in place of the many longer ones it covers | Concepts for this lab |
| CIDR block | an address range written with its prefix length, such as one added to a VPC | Part 1 |
| Blackhole route | a static route that drops what it matches | Part 3 |
| Redistribution | putting routes from another source, here the static ones, into BGP | Part 3 |

## Verify

```console
labctl check cloud-hybrid-dc-allowed-prefixes
```

## Security lens

- **The allowed list is a routing control.** Whoever can change it decides which cloud ranges the data center can reach over the circuits. Keep it in code (`allowed_prefixes` in OpenTofu), review it like a security group, and alarm on a change.
- **A wide allowed prefix is a choice, not a default.** `10.0.0.0/8` saves a change per VPC, and also announces ranges no one has built yet; the data center sends traffic for them to the cloud, where the transit gateway drops what it has no route for. Decide which you want, and write it down.
- **Your mistake can take the circuits down.** A redistribution or a loose prefix list on one router closed both sessions at once. Keep an exact outbound prefix list on every circuit session, summarize where you can, and alarm on the prefix count you send (`show bgp ipv4 unicast neighbors … advertised-routes`) before the provider's limit does it for you.

## Further consideration

1. Kestrel's VPN backup announces the same summary now. What would happen to the meter traffic if the VPN's tunnel 1 sent all 120 `/24`s while the circuits sent only the `/17`?
2. FRR can also limit what *you* send: `neighbor … maximum-prefix-out`. Its code stops announcing once the count is reached instead of closing the session. Would you rather lose the 101st prefix or the whole session, and which one would you notice first?

## Reference

- [AWS, *Allowed prefixes interactions*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/allowed-to-prefixes.html): only the allowed prefixes announced on a transit gateway association, from the Direct Connect gateway's AS; the `10.0.0.0/24` and `10.0.0.0/8` examples; filter behavior on a virtual private gateway; `updating` and unaffected traffic (Concepts, Parts 1–2, comparison)
- [AWS, *Direct Connect gateways and transit gateway associations*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/direct-connect-transit-gateways.html): the allowed prefixes list provisioned on the Direct Connect gateway (Concepts)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): a VPC attachment propagates the VPC's CIDR blocks; a VPN attachment advertises the routes of its associated route table; allowed prefixes control what a Direct Connect gateway attachment advertises (Concepts, Part 1)
- [AWS, *Direct Connect quotas*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/limits.html): 100 routes per BGP session on a private or transit VIF, up to 1,000 with prefix controls, idle and down over it; 200 prefixes per transit gateway toward on-premises (Concepts, Part 3, comparison)
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): 1,000 dynamic routes on a transit gateway VPN (Part 3)
- [AWS CLI, *update-direct-connect-gateway-association*](https://docs.aws.amazon.com/cli/latest/reference/directconnect/update-direct-connect-gateway-association.html) and [Terraform AWS provider, *aws_dx_gateway_association*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/dx_gateway_association): the allowed prefixes in the CLI and in code (Part 2, Security lens)
- [Terraform AWS provider, *aws_vpc_ipv4_cidr_block_association*](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/vpc_ipv4_cidr_block_association) and [AWS, *VPC CIDR blocks*](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-cidr-blocks.html): a second CIDR block on a VPC (Task 1)
- [Microsoft Learn, *FAQ - Azure ExpressRoute*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-faqs): the virtual network address space is always advertised, peered networks with the remote gateway too, 1,000 IPv4 prefixes per connection and the disconnect over it (comparison)
- [Microsoft Learn, *ExpressRoute routing requirements*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-routing): 4,000 IPv4 prefixes on private peering, 10,000 with Premium; the BGP session drops over the limit (comparison)
- [Google Cloud, *Advertised routes*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/advertised-routes): default and custom advertisement modes (comparison)
- [Google Cloud, *Cloud Router quotas and limits*](https://docs.cloud.google.com/network-connectivity/docs/router/quotas): 5,000 prefixes from one BGP peer, the session reset over it (comparison)
- [FRR, *BGP*](https://docs.frrouting.org/en/latest/bgp.html): `maximum-prefix` ("the BGP session will be destroyed"), `maximum-prefix-out`, `aggregate-address … summary-only`, `redistribute static`, prefix lists with `le` (Concepts, Parts 3–4)
- [FRR source, `bgpd/bgp_vty.c` and `bgpd/bgp_route.c`](https://github.com/FRRouting/frr/tree/master/bgpd): the `restart` interval in minutes, the Cease NOTIFICATION when the limit is passed, `maximum-prefix-out` holding back further announcements (Concepts, Further consideration)
- [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html): Cease subcode 1, Maximum Number of Prefixes Reached (Concepts, Part 3)
- [RFC 4271 §6.7](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.7): an upper bound on prefixes, discard new ones or close the session (Concepts)
- [RFC 4632 §3](https://www.rfc-editor.org/rfc/rfc4632.html#section-3): classless prefixes for aggregation (Introduction, Concepts)
