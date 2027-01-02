# Two circuit locations: steering with communities, AS paths and longer prefixes

## Introduction

**Where the series stands.** `cloud-hybrid-primer` told why a data center reaches its cloud over private
circuits, with a virtual private network (VPN) as the backup, and the series `cloud-hybrid-dc` has built
exactly that. Two circuits at two locations leave one question: which of them carries the traffic.

**The problem it solves.** You can't configure the cloud's routers. What you control is what you announce:
which prefixes, on which circuit, with which Border Gateway Protocol (BGP) attributes. When everything you announce is equal, Amazon Web
Services (AWS) spreads traffic over both circuits with Equal-Cost Multi-Path (ECMP), whatever your contract
says (AWS, *Direct Connect routing policies and BGP communities*).

**Where it came from.** The main tool is the BGP community. Communities are from
Request for Comments (RFC) 1997 (August 1996), whose authors the Introduction of `cloud-hybrid-reading-circuits`
names; Concepts tells why they were defined.

**Where this lab fits.** This is the fifth lab of the series `cloud-hybrid-dc`, in the module "VPN and
private circuits", after `dx-vpn-backup`. `cloud-hybrid-reading-circuits` Part 3 described AWS's communities.
The next lab, `allowed-prefixes`, looks at which prefixes a circuit carries, and how many.

## Before you start

- `cloud-hybrid-dc-dx-vpn-backup`: the circuits first, the VPN as their backup; this lab starts from it.
- `cloud-hybrid-reading-circuits`, Part 3: telling AWS which circuit to prefer.
- `bgp-policy-communities-communities-localpref-frr`: BGP communities and local preference.

## Scenario

Kestrel Water's two Direct Connect circuits now carry everything, with the VPN as the backup. Both locations are used at once, and nobody chose that. Kestrel's contract makes location 1 the primary and location 2 the standby, except for the meter-reading half of the Local Area Network (LAN), which should arrive by location 2. Your job: say so to the cloud with the tools AWS documents, in its order, and make the data center agree.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `onprem2` | the circuit router | virtual LAN (VLAN) 101 `169.254.101.2` to `dx1`, VLAN 102 `169.254.102.2` to `dx2`, `192.168.255.1` to `onprem1` | 65010 |
| `onprem1` | the VPN router, with the LAN `192.168.10.0/24` on `eth3` (`lan1` is `192.168.10.10`) | `192.168.255.0` | 65010 |
| `dx1`, `dx2` | Direct Connect locations 1 and 2, built by the lab | `169.254.101.1`, `169.254.102.1`; `10.255.101.0`, `10.255.102.0` to `hub` | 64513 to you, 64512 inside |
| `hub` | the transit gateway, route table `tgw-rt` | | 64512 |

## Concepts for this lab

**You can't configure the cloud's routers.** The transit gateway decides how traffic reaches `192.168.10.0/24`, and you have no login on it. What you control is what you announce: which prefixes, on which virtual interface (VIF), with which attributes. Direct Connect documents how it reads them, for private and transit VIFs, in this order (AWS, *Direct Connect routing policies and BGP communities*):

| Order | Rule | What you send to use it |
|---|---|---|
| 1 | "AWS evaluates the longest prefix length first" | a more specific prefix on the VIF that should carry it |
| 2 | local preference, set from a community you attach | `7224:7100` low, `7224:7200` medium, `7224:7300` high |
| 3 | "AS_PATH length", when prefix length and local preference are the same | your own AS repeated: *prepending* |
| 4 | Multi-Exit Discriminator (MED), when all the above are the same; "AWS does not recommend using MED values" | a MED |

If everything is equal, AWS uses ECMP across the VIFs. That is what Kestrel has now.

**What the communities mean.** A community is a 32-bit tag on a route, written `AS:value`, that the receiver may act on (RFC 1997). AWS's three are a remote control for its local preference: "Local preference BGP community tags are evaluated before any AS_PATH attribute". With no tag, AWS sets local preference by Region: it prefers locations associated with the Region sending the traffic, at the medium value. AWS's own active/passive example is exactly Kestrel's: `7224:7300` on the primary VIF's prefixes, `7224:7100` on the backup's.

**Why a community, and not a local preference.** You can set local preference on onprem2, but it would never reach AWS: RFC 4271 says a router "MUST NOT include this attribute in UPDATE messages it sends to external peers", and one that arrives from an external peer "MUST be ignored" ([RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)). A community does cross the boundary.

RFC 1997 defined communities because control over routing information had been based only on address prefixes or on the AS path, and a group tag would "significantly simplify" the configuration that controls it ([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)). The same RFC puts an AS number in the first two octets and leaves the meaning of the last two to that AS. That is why AWS's three start with 7224, and why their meaning is whatever AWS publishes.

**What the lab builds.** moto has no Direct Connect, so the provider's side of this is built by the lab: `dx1` and `dx2`'s inbound route-map `FROM-CUSTOMER` maps the three communities to local preference 190, 200 and 210, and gives 200 to a route with none. These numbers are this lab's; AWS doesn't publish its own. All of them stay above the VPN's 100, so whatever you tag, the circuits still beat the VPN, as the transit gateway's attachment ranking would.

**Two directions again.** The communities steer only the cloud's traffic *to* you. Which location `onprem2` sends by is its own decision, made with local preference on what it receives, as in the last lab.

## Part 1 — Communities: the cloud sends by location 1

**Why.** Kestrel's contract says location 1 carries the traffic; location 2 is for when location 1 is gone.

```on:hub
show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24
```

```text
BGP routing table entry for 192.168.10.0/24, version 10
Paths: (4 available, best #1, vrf tgw-rt)
  Advertised to peers:
  169.254.10.2 169.254.10.6
  65010
    10.255.101.0 from 10.255.101.0 (10.255.101.0)
      Origin IGP, localpref 200, valid, internal, multipath, best (Router ID)
      Last update: Fri Dec 25 02:50:29 2026
  65010
    10.255.102.0 from 10.255.102.0 (10.255.102.0)
      Origin IGP, localpref 200, valid, internal, multipath
      Last update: Fri Dec 25 02:50:29 2026
  65010
    169.254.10.2 from 169.254.10.2 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:56 2026
  65010 65010 65010
    169.254.10.6 from 169.254.10.6 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:54 2026
```

```show
title: A community becomes a local preference
text: Step through onprem2 tagging its route differently for each location.
simplifies: One prefix; the VPN's paths (local preference 100) are left out. dx1 and dx2 are the lab's stand-in for AWS's routers.
stage:
  nodes:
    onprem2: {at: [60, 140], kind: router, label: "AS 65010"}
    dx1: {at: [380, 40], kind: router, label: "location 1"}
    dx2: {at: [380, 240], kind: router, label: "location 2"}
    hub: {at: [700, 140], kind: router, label: "tgw-rt"}
  links: [onprem2-dx1, onprem2-dx2, dx1-hub, dx2-hub]
tables:
  "hub: 192.168.10.0/24":
    columns: [via, community, local pref, chosen]
    rows: [["dx1", none, "200", ECMP], ["dx2", none, "200", ECMP]]
simulate:
  - caption: "onprem2 announces 192.168.10.0/24 to location 1 with 7224:7300, high."
    send: [{from: onprem2, to: dx1, label: "UPDATE, 7224:7300", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefix: 192.168.10.0/24, AS path: "65010", Community: "7224:7300"}}]
  - caption: "To location 2 it sends the same prefix with 7224:7100, low."
    send: [{from: onprem2, to: dx2, label: "UPDATE, 7224:7100", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefix: 192.168.10.0/24, AS path: "65010", Community: "7224:7100"}}]
  - caption: "Each location's FROM-CUSTOMER turns the community into a local preference, 210 and 190, and passes the route to hub over internal BGP."
    send: [{from: dx1, to: hub, label: "LP 210", color: "#2b8a3e"}, {from: dx2, to: hub, label: "LP 190", color: "#2b8a3e"}]
    tables: {"hub: 192.168.10.0/24": {set: [["dx1", "7224:7300", "210", best], ["dx2", "7224:7100", "190", "-"]]}}
  - caption: "hub sends to the data center by location 1 only. If location 1 fails, location 2's path, at 190, is still above the VPN's 100."
    ports: {hub:dx1: {text: best, tone: ok}, hub:dx2: {text: standby, tone: muted}}
```

```show
title: The new local preference reaches the transit gateway, live
text: "Live in Task 1: when onprem2's new communities arrive, dx1 sends hub an UPDATE for 192.168.10.0/24 on dx1–hub, now with local preference 210. Inside the cloud the circuit locations and the transit gateway speak internal BGP, so the local preference travels with the route."
live: {link: "hub:eth4", filter: BGP, match: UPDATE, label: "UPDATE, LP 210", color: "#2b8a3e", after: 1}
```

**Predict.** After Task 1, what local preference will `hub` show on each path, and what happens to `ip route show vrf tgw-rt 192.168.10.0/24`?

**Task 1.** On `onprem2`, send `192.168.10.0/24` to location 1 with community `7224:7300` and to location 2 with `7224:7100`, with one outbound route-map per location (each still matches only the data center's prefix list).

```on:onprem2
configure terminal
route-map TO-DX1 permit 10
 match ip address prefix-list DC-PREFIXES
 set community 7224:7300
exit
route-map TO-DX2 permit 10
 match ip address prefix-list DC-PREFIXES
 set community 7224:7100
exit
router bgp 65010
 address-family ipv4 unicast
  neighbor 169.254.101.1 route-map TO-DX1 out
  neighbor 169.254.102.1 route-map TO-DX2 out
 exit-address-family
end
```

```on:hub
show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24
```

```bash on:hub
ip route show vrf tgw-rt 192.168.10.0/24
```

```text
BGP routing table entry for 192.168.10.0/24, version 11
Paths: (4 available, best #1, vrf tgw-rt)
  Advertised to peers:
  169.254.10.2 169.254.10.6
  65010
    10.255.101.0 from 10.255.101.0 (10.255.101.0)
      Origin IGP, localpref 210, valid, internal, best (Local Pref)
      Community: 7224:7300
      Last update: Fri Dec 25 02:51:32 2026
  65010
    10.255.102.0 from 10.255.102.0 (10.255.102.0)
      Origin IGP, localpref 190, valid, internal
      Community: 7224:7100
      Last update: Fri Dec 25 02:51:32 2026
  65010
    169.254.10.2 from 169.254.10.2 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:56 2026
  65010 65010 65010
    169.254.10.6 from 169.254.10.6 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:54 2026
192.168.10.0/24 nhid 84 via 10.255.101.0 dev eth4 proto bgp metric 20
```

### What happened

`best (Local Pref)`, and `multipath` is gone: the kernel route now has one next hop, `10.255.101.0`. FRR sends standard communities to its external BGP (eBGP) neighbors without being asked, so `set community` was enough; on other routers you may have to turn sending on per neighbor. AWS asks for these as *standard* communities: it "doesn't evaluate extended BGP communities" for route preference. And the tags are "mutually exclusive": put one per route.

```quiz
question: "Kestrel wants both locations active again, sharing the load. What should onprem2 send?"
choices:
  - text: "The same community on both, for example 7224:7200 on each"
    correct: true
    why: "AWS's advice for active/active is the same tag on the prefixes of every connection; equal attributes give ECMP."
  - text: "7224:7300 on both, so the cloud prefers the circuits over the VPN"
    why: "It would share the load too, but the circuits already beat the VPN; the community only ranks the VIFs against each other."
  - text: "No community at all, always"
    why: "That works only while AWS's Region-based default treats both locations alike; with locations in different associated Regions, it doesn't."
```

## Part 2 — The data center sends by location 1 too

**Why.** The cloud now answers by location 1, but `onprem2` still spreads its own traffic over both: `10.20.0.0/16` arrives from both locations with local preference 200.

```show
title: Two local preferences on onprem2
text: Step through onprem2 ranking its two circuits and the VPN.
simplifies: One prefix, 10.20.0.0/16; the VPN is drawn as onprem1's path.
stage:
  nodes:
    onprem1: {at: [60, 140], kind: router, label: "VPN, LP 100"}
    onprem2: {at: [330, 140], kind: router}
    dx1: {at: [620, 40], kind: router, label: "location 1"}
    dx2: {at: [620, 240], kind: router, label: "location 2"}
  links: [onprem1-onprem2, onprem2-dx1, onprem2-dx2]
tables:
  "onprem2: 10.20.0.0/16":
    columns: [via, local pref, chosen]
    rows: [["dx1", "200", ECMP], ["dx2", "200", ECMP], ["onprem1 (VPN)", "100", "-"]]
simulate:
  - caption: "Location 2's routes get local preference 150 on the way in. Location 1 keeps 200."
    send: [{from: dx2, to: onprem2, label: "10.20.0.0/16 → LP 150", color: "#2b8a3e"}]
    tables: {"onprem2: 10.20.0.0/16": {set: [["dx1", "200", best], ["dx2", "150", "-"]]}}
  - caption: "If location 1 fails, location 2 at 150 still beats the VPN at 100: the order is location 1, location 2, VPN, as the cloud's."
    ports: {onprem2:dx1: {text: primary, tone: ok}, onprem2:dx2: {text: standby, tone: muted}}
```

**Predict.** Why 150, and not 50 as `cloud-hybrid-dc-vpn-failover` used for its standby tunnel?

**Task 2.** On `onprem2`, give the routes from location 2 local preference 150 with an inbound route-map of their own.

```on:onprem2
configure terminal
route-map FROM-CIRCUIT-2 permit 10
 set local-preference 150
exit
router bgp 65010
 address-family ipv4 unicast
  neighbor 169.254.102.1 route-map FROM-CIRCUIT-2 in
 exit-address-family
end
show bgp ipv4 unicast 10.20.0.0/16
```

```vendors
junos:
  cmd: |
    # a local preference per BGP group, as in Microsoft's example (150 on its circuit routers' iBGP group)
    protocols {
      bgp {
        group ibgp {
            type internal;
            local-preference 150;
  doc: https://learn.microsoft.com/en-us/azure/expressroute/use-s2s-vpn-as-backup-for-expressroute-privatepeering
```

```text
BGP routing table entry for 10.20.0.0/16, version 15
Paths: (2 available, best #1, table default)
  Advertised to peers:
  192.168.255.0
  64513
    169.254.101.1 from 169.254.101.1 (10.255.101.0)
      Origin incomplete, localpref 200, valid, external, best (Local Pref)
      Last update: Fri Dec 25 02:50:29 2026
  64513
    169.254.102.1 from 169.254.102.1 (10.255.102.0)
      Origin incomplete, localpref 150, valid, external
      Last update: Fri Dec 25 02:54:48 2026
```

### What happened

The new route-map replaced `FROM-CIRCUIT` on location 2's session only; a neighbor has one inbound route-map. The Predict: 150 sits between location 1 (200) and the VPN (100), so the backup order holds at every step of a failure. With 50, losing location 1 would send the data center's traffic over the VPN while location 2 still worked, and the cloud would answer over location 2: asymmetric again.

```quiz
question: "Location 1 fails. Which way does lan1's traffic to app1 go, and which way does the reply come?"
choices:
  - text: "Out by location 2 and back by location 2"
    correct: true
    why: "onprem2's next best is location 2 at 150, above the VPN; the cloud's next best is location 2 at 190, above the VPN's 100."
  - text: "Out by the VPN, back by location 2"
    why: "That would happen if location 2's local preference on onprem2 were below the VPN's 100."
  - text: "Out by location 2, back by the VPN"
    why: "The cloud side ranks every tagged circuit route above the VPN in this lab, as the transit gateway ranks attachment types."
```

## Part 3 — AS paths and longer prefixes, in AWS's order

**Why.** Communities are rule 2. Rule 3, the AS path, is the lever that remains without AWS's communities (AWS compares it only when the prefix length and local preference are the same, [AWS, *Direct Connect routing policies*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/routing-and-bgp.html)), and rule 1, the longest prefix, beats both.

Prepending isn't a trick around BGP. RFC 4271 allows it outright: when a router adds its own AS number to a path, it "MAY include/prepend more than one instance of its own AS number", under local configuration ([RFC 4271 §5.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.2)). It works because AS path length is a tie-breaker in the decision process, compared after local preference, and that order is also why it is the weaker lever here.

```show
title: Rules 1 to 3 on the transit gateway
text: Step through a prepend that changes nothing, then a longer prefix that changes everything for half the LAN.
simplifies: Only the circuits' paths are shown; the VPN's are below both at local preference 100.
stage:
  nodes:
    onprem2: {at: [60, 140], kind: router}
    dx1: {at: [380, 40], kind: router, label: "location 1"}
    dx2: {at: [380, 240], kind: router, label: "location 2"}
    hub: {at: [700, 140], kind: router, label: "tgw-rt"}
  links: [onprem2-dx1, onprem2-dx2, dx1-hub, dx2-hub]
tables:
  "hub: routes to the data center":
    columns: [path, local pref, AS path, chosen]
    rows: [["/24 via dx1", "210", "65010", best], ["/24 via dx2", "190", "65010", "-"]]
simulate:
  - caption: "onprem2 prepends 65010 twice toward location 2. hub sees a path three ASes long, but the local preference was already decided: nothing moves."
    send: [{from: onprem2, to: dx2, label: "AS path 65010 65010 65010", color: "#2b8a3e"}]
    tables: {"hub: routes to the data center": {set: [["/24 via dx2", "190", "65010 65010 65010", "-"]]}}
  - caption: "onprem2 announces 192.168.10.0/25, the meter-reading half, to location 2 only."
    send: [{from: onprem2, to: dx2, label: "UPDATE 192.168.10.0/25", color: "#2b8a3e"}]
    tables: {"hub: routes to the data center": {set: [["/25 via dx2", "200", "65010", "best, only path"]]}}
  - caption: "For lan1 (192.168.10.10) the /25 is the longest match, so hub sends to it by location 2, whatever the /24's communities say. The rest of the LAN still goes by location 1."
    send: [{path: [hub, dx2, onprem2], label: "to 192.168.10.10", color: "#e8590c"}]
```

**Predict.** Task 3 prepends on location 2, the standby. If you prepended on location 1 instead, would the transit gateway move its traffic to location 2?

**Task 3.** On `onprem2`, add AS 65010 twice more to what location 2 hears.

```on:onprem2
configure terminal
route-map TO-DX2 permit 10
 set as-path prepend 65010 65010
end
show bgp ipv4 unicast neighbors 169.254.102.1 advertised-routes
```

```text
BGP table version is 15, local router ID is 192.168.255.1, vrf id 0
Default local pref 100, local AS 65010
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>i 192.168.10.0/24  0.0.0.0                       100      0 65010 65010 i

Total number of prefixes 1
```

The advertised path shows only the prepends: `onprem2` adds 65010 once more as the route leaves, so `hub` sees `65010 65010 65010` for location 2, and still chooses location 1.

To answer the Predict yourself, put `set as-path prepend 65010 65010 65010 65010` on `TO-DX1` for a minute: in the lab's run, `hub` showed location 1's path five ASes long and still `best (Local Pref)` at 210. Take it off again with `no set as-path prepend` in the same route-map.

The prepend on location 2 still earns its place: a network that ignores AWS's communities, or a future change that drops them, still sees location 2 as the worse path.

**Task 4.** Steer the meter-reading half of the LAN, `192.168.10.0/25`, by location 2. `onprem2` can only announce a prefix it has a route for, so give it one through `onprem1`, announce it to location 2 alone, and keep it away from `onprem1`.

```on:onprem2
configure terminal
ip route 192.168.10.0/25 192.168.255.0
ip prefix-list DC-SPLIT seq 10 permit 192.168.10.0/25
route-map TO-DX2 permit 5
 match ip address prefix-list DC-SPLIT
exit
route-map TO-ONPREM1 deny 10
 match ip address prefix-list DC-SPLIT
exit
route-map TO-ONPREM1 permit 20
exit
router bgp 65010
 address-family ipv4 unicast
  network 192.168.10.0/25
  neighbor 192.168.255.0 route-map TO-ONPREM1 out
 exit-address-family
end
```

Then, on `hub`, and **app1 traces back to lan1** in **Tests**:

```bash on:hub
ip route show vrf tgw-rt | grep 192.168
```

```text
192.168.10.0/25 nhid 85 via 10.255.102.0 dev eth5 proto bgp metric 20
192.168.10.0/24 nhid 84 via 10.255.101.0 dev eth4 proto bgp metric 20
traceroute to 192.168.10.10 (192.168.10.10), 30 hops max, 60 byte packets
 1  10.20.1.1  1.189 ms
 2  10.255.1.1  0.464 ms
 3  10.255.102.0  0.129 ms
 4  169.254.101.2  0.198 ms
 5  192.168.255.0  0.530 ms
 6  192.168.10.10  1.063 ms
```

### What happened

Hop 3 is location 2: the `/25` is the longest match for `192.168.10.10`, rule 1, before any community is looked at. Hop 4 is `onprem2` answering from its location 1 address, because its own way back to `app1` is location 1 (Task 2): the traceroute's probes go in by one circuit and the answers out by the other. That is by design here, one prefix per direction.

Why `TO-ONPREM1`? `onprem1` has the whole `/24` on its LAN port. Learned over internal BGP, a `/25` from `onprem2` would be more specific than its own connected route, so `onprem1` would send its LAN's traffic to `onprem2`, which sends it straight back: a loop. The announcement only goes where it is meant to steer. If location 2 fails, the `/25` disappears and the `/24` covers it by location 1: AWS recommends exactly this, more specific routes over different VIFs, for active/passive.

```quiz
question: "onprem2 sends 192.168.10.0/25 to location 2 with 7224:7100 (low), and 192.168.10.0/24 to location 1 with 7224:7300 (high). Which way does traffic to 192.168.10.10 go?"
choices:
  - text: "Location 2: the longest prefix is evaluated before any local preference"
    correct: true
    why: "Only paths for the same prefix are compared by local preference; 192.168.10.10 matches the /25 first."
  - text: "Location 1: high beats low"
    why: "The communities rank paths for one prefix; the /25 and the /24 are different prefixes."
  - text: "Both, by ECMP"
    why: "ECMP needs equal paths for the same prefix; the /25 exists only at location 2."
```

## Compare runs: communities against the AS path

**Why.** Part 3 claimed that the communities are compared before the AS path. A run puts both levers in your hands and shows the transit gateway's choice for each combination.

**Try it.** Open **Experiments → Runs**. Run once as the lab is (location 1 `7224:7300`, location 2 `7224:7100`) and pin it. Then try:

| Location 1 | Location 2 | What to look for |
|---|---|---|
| `7224:7300` | `7224:7300` | the same local preference on both: which rule decides now? |
| `7224:7100` | `7224:7300` | location 2 higher, with its AS path still three ASes long |

Each run sets the communities with the levers (an outbound route-map change and `clear ip bgp … soft out`, which sends the routes again without closing the session), then reads `hub`'s paths and route once a second. **Reset** puts back Task 1's communities.

**What happened.** With the same community on both locations, local preference was a tie at 210, so rule 3 decided: location 2's AS path, `65010 65010 65010` from Task 3, is longer, and location 1 kept the traffic. That is the prepend earning its place. With location 2 tagged high and location 1 low, location 2 won at 210 against 190, prepend or not: rule 2 decides before rule 3 is looked at, exactly in AWS's documented order. Without Task 3's prepend, the tie would have ended in ECMP across both locations, which is AWS's active/active recipe.

<details class="deeper"><summary>Going deeper: the Region-based default, and ECMP across one Direct Connect gateway</summary>

With no community at all, AWS sets local preference by the circuit location's *associated Region*: locations associated with the Region that sends the traffic get the medium value, `7224:7200`, and others "a lower value" (AWS, *Direct Connect routing policies and BGP communities*). So two untagged circuits at locations in the transit gateway's own Region start as equals, which is ECMP, and a circuit at a location associated with another Region starts as the backup without anyone choosing it. A community you send overrides the default, which is why AWS's active/passive recipe tags both VIFs instead of trusting the Region.

ECMP needs one Direct Connect gateway: "A single Direct Connect gateway supports ECMP across multiple transit virtual interfaces", and AWS recommends one gateway for that reason (AWS, *How AWS Transit Gateway works*). Two gateways associated with the same transit gateway are two attachments, and a transit gateway never spreads a prefix over two attachments. In this lab both locations hang off one gateway (`hub`'s peer group `DXGW`), which is why the untagged start of the lab showed `multipath` on both paths.

</details>

## The real cloud against what we built

| | AWS Direct Connect (private and transit VIFs) | Azure ExpressRoute | Google Cloud Interconnect | This lab |
|---|---|---|---|---|
| order the provider documents | longest prefix, local-preference communities, AS path length, MED | (not covered here) | (not covered here) | the same, on `dx1`/`dx2` and `hub` |
| communities you send | `7224:7100`, `7200`, `7300`: low, medium, high | "Microsoft doesn't honor any BGP community values that you set on the routes you advertise" | (not covered here) | mapped to 190, 200, 210 |
| no tag | local preference by associated Region, medium for local locations | | | 200 |
| the cloud's own signal to you | a maintenance prepend and communities `7224:2200`, `65535:0` | regional communities on the routes it sends, e.g. `12076:50004` for East US | a MED per BGP session, the *base advertised priority*, default 100 | none |
| your own direction | your local preference | your local preference (Microsoft's VPN backup example: 150) | your choice; the lower MED is Cloud Router's hint | `FROM-CIRCUIT`, `FROM-CIRCUIT-2` |

## Summary

- You can't configure the cloud's routers, so you steer its traffic with what you announce: which prefixes, on which virtual interface, with which attributes.
- AWS reads your announcements in a fixed order: longest prefix, then the local preference set from a community, then AS path length, then MED.
- You tagged location 1 high and location 2 low, and the transit gateway went from sharing the load to sending by location 1 alone.
- Communities steer only the cloud's traffic toward you; the data center's own direction is your local preference, so you had to set both.
- Location 2's local preference of 150 sits between location 1's 200 and the VPN's 100, so the backup order holds at every step of a failure.
- A prepended AS path changed nothing while local preference differed, and decided the choice once both locations had the same community.
- A longer prefix beats every tag, so announcing half the LAN to location 2 alone moved that half there.
- A more specific prefix must go only where it is meant to steer: sent to your own VPN router, it would have made a loop.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Community | a 32-bit tag on a route, written as an AS number and a value, that the receiver may act on | Concepts for this lab |
| Local-preference community | one of AWS's three tags, low, medium or high, that set its local preference for your route | Concepts for this lab |
| Local preference | a rank for routes inside one AS; it is never sent to an external peer | Concepts for this lab |
| Equal-Cost Multi-Path (ECMP) | using several paths at once when everything AWS compares is equal | Concepts for this lab |
| Prepending | repeating your own AS in the path so that it looks longer | Concepts for this lab |
| Active/passive | one location carries the traffic and the other waits, tagged high and low | Concepts for this lab |
| Active/active | both locations share the load, with the same tag on every connection | Part 1 |
| Longest prefix | the first rule: the more specific prefix is used whatever its other attributes | Part 3 |
| Associated Region | the AWS Region a circuit location is associated with; it sets the default local preference | Compare runs: communities against the AS path |

## Verify

```console
labctl check cloud-hybrid-dc-dx-traffic-engineering
```

## Security lens

- **Communities are powerful.** Anyone who can add `7224:7300` to a route the cloud accepts from you chooses the cloud's path. Set communities only in your outbound route-maps to the circuits, and strip any that arrive from inside the data center, with a community filter on the internal BGP (iBGP) side.
- **More specifics leak.** A `/25` announced in the wrong place pulls traffic, as `onprem1` would have shown. Keep every outbound route-map ending in an explicit match on a prefix list; `TO-ONPREM1` is one more place to check after every change.
- **Notice a change.** `show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24` on `hub` names the rule that chose (`Local Pref`, `Router ID`); a path you didn't plan, or `multipath` back again, means a tag was lost. On a real cloud you can't log in to the transit gateway: watch its route table instead.

## Further consideration

1. Location 2 is the standby for most of the LAN and the primary for its meter-reading half. What happens to each half when location 1 fails, and when location 2 fails? Which of Kestrel's choices would you write down for the people on call?
2. AWS sets local preference by the location's associated Region when you send no community. If location 2 were associated with another Region than the transit gateway's, what would the untagged start of this lab have looked like, and would Task 1 still have been needed?

## Reference

- [AWS, *Direct Connect routing policies and BGP communities*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/routing-and-bgp.html), Private and transit virtual interface routing policies (Compare runs, Going deeper): longest prefix first, local preference, AS_PATH, MED not recommended, ECMP; local preference communities, standard only, mutually exclusive, evaluated before AS_PATH, active/active and active/passive examples, Region-based default; maintenance signaling (Concepts, Parts 1–3, comparison)
- [RFC 4271 §5.1.2 and §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5): prepending more than one instance of your AS; local preference never sent to or accepted from external peers (Concepts, Part 3)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): why communities, and the AS number in the first two octets (Concepts); authors and date (Introduction)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): ECMP across transit VIFs of one Direct Connect gateway; route evaluation order (Concepts, Going deeper)
- [Microsoft Learn, *ExpressRoute routing requirements*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-routing): communities sent to Microsoft not honored; regional communities on Microsoft's routes (comparison)
- [Microsoft Learn, *Site-to-site VPN as a backup for ExpressRoute private peering*](https://learn.microsoft.com/en-us/azure/expressroute/use-s2s-vpn-as-backup-for-expressroute-privatepeering): local preference 150 on the customer side (comparison)
- [Google Cloud, *Advertised routes*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/advertised-routes): base advertised priority as MED, default 100 (comparison)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): BGP communities (Concepts)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): the decision process, local preference before AS path length (Part 3)
- [FRR, *BGP*](https://docs.frrouting.org/en/latest/bgp.html): `clear ip bgp … soft out` (Compare runs), `set community`, `set as-path prepend`, route-maps per neighbor, `network` needing a route in the table (Parts 1–3)
