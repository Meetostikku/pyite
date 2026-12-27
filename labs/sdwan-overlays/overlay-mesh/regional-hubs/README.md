# Regional hubs: two regions, joined at their hubs

## Scenario

The company opens a second region. Its hub, `hub2`, is racked and cabled to both providers of the Wide Area
Network (WAN), with no tunnels yet. The small branch `br3`, behind its home router's Network Address
Translation (NAT), is closer to the new region, so it moves there. In this lab you join `hub2` to `hq` over
both transports, with the Border Gateway Protocol (BGP) over each tunnel, then move `br3` and its Local Area
Network (LAN) from region A to region B, removing its old tunnels.

| Site | Region | Role | Autonomous System (AS) | Private WAN | Internet |
|---|---|---|---|---|---|
| `hq` | A | hub | 65100 | `172.16.0.2` | `198.51.100.2` |
| `br1`, `br2` | A | branch | 65101, 65102 | as before | as before |
| `hub2` | B | hub | 65200 | `172.16.20.2` | `198.51.100.6` |
| `br3` | B (moving) | branch | 65103 | none | behind `nat3` |

`hub2`'s index is 20, so its tunnel with `hq` is `10.20<t>.0.40/31` (`hq` `.40`, `hub2` `.41`) on ports
`5<t>020` at `hq` and `5<t>000` at `hub2`; its tunnel with `br3` is `10.202.3.40/31` (`br3` `.40`, `hub2`
`.41`). `hub2`'s public key is `qw8Gwx2lnCOFZ9k3DZh3gngFcdUk/V8+6mm9dpKdVEo=`.

## Concepts for this lab

### Why regions

A full mesh across a whole company is a lot of tunnels, and most of them carry little: branches in Europe
seldom call branches in Asia. Regional hubs split the difference. Inside a region, sites mesh (or hang off
their regional hub); between regions, only the hubs have tunnels, and they carry the inter-region traffic.
A packet from region A to region B crosses its own hub, the other region's hub, and then the branch: two
transit points, both inside the company.

The cost in tunnels, for two regions of r sites each on k transports with a full mesh inside each region:
k · r(r − 1) for the two regional meshes plus k for the hub-to-hub link, against k · 2r(2r − 1)/2 for one mesh
over everything. With r = 25 and k = 2, that is 1,202 tunnels against 2,450.

| Design | Tunnels per branch | Hops between regions | Where policy lives |
|---|---|---|---|
| hub and spoke | k | 2 hubs | the hub |
| regional hubs | k per other site in its region | 2 hubs | the regional hubs |
| full mesh | k per other site | none | every edge |

### What eBGP does across regions

Nothing new: `hub2` passes `br3`'s LAN to `hq` with AS path `65200 65103`, and `hq` passes it to `br1` with
`65100 65200 65103`. The AS path now reads as the route a packet takes: `hq`, then `hub2`, then `br3`. Region
boundaries are not a BGP feature here, only a choice of which tunnels exist. Large designs often go further,
summarizing a region behind one prefix at its hub; this lab keeps every LAN visible.

### Moving a site

Moving `br3` is three steps, in an order that keeps it reachable: build the new tunnel and session first, let
BGP converge on it, then remove the old ones. A tunnel that is deleted takes its interface with it, so the BGP
session over it drops at once (FRR resets an eBGP session whose interface goes down, `fast-external-failover`,
on by default), and the routes it carried go with it.

## Part 1: join the two hubs

```show
title: hq and hub2 join the two regions
text: Step through the hubs building their tunnels and swapping routes.
simulate:
  - caption: hub2 is cabled to both providers but has no tunnels. Region B is an island.
    ports: {hub2:eth2: {text: "no tunnel", tone: muted}, hub2:eth3: {text: "no tunnel", tone: muted}}
  - caption: hq and hub2 build a tunnel over each transport and open eBGP over each.
    send:
      - {path: [hub2, mpls, hq], label: "Initiation", color: "#1c7ed6"}
      - {path: [hub2, inet, hq], label: "Initiation", color: "#1c7ed6", at: 0.6}
    ports: {hub2:eth2: {text: "wgm-hq · up", tone: ok}, hub2:eth3: {text: "wgi-hq · up", tone: ok}}
  - caption: hq tells hub2 about region A's LANs; hub2 has none of its own yet.
    send:
      - {path: [hq, mpls, hub2], label: "UPDATE 10.0/10.1/10.2", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefixes: "10.0.0.0/24, 10.1.0.0/24, 10.2.0.0/24", AS path: "65100 …"}}
```

**Task 1.** Build the two tunnels between the hubs and a BGP session over each. On `hq`:

```bash on:hq
wg-tunnel wgm-hub2 10.201.0.40/31 51020 qw8Gwx2lnCOFZ9k3DZh3gngFcdUk/V8+6mm9dpKdVEo= 172.16.20.2:51000
wg-tunnel wgi-hub2 10.202.0.40/31 52020 qw8Gwx2lnCOFZ9k3DZh3gngFcdUk/V8+6mm9dpKdVEo= 198.51.100.6:52000
```

```on:hq
configure terminal
router bgp 65100
 neighbor 10.201.0.41 remote-as 65200
 neighbor 10.201.0.41 description hub2 via mpls
 neighbor 10.201.0.41 timers connect 5
 neighbor 10.202.0.41 remote-as 65200
 neighbor 10.202.0.41 description hub2 via inet
 neighbor 10.202.0.41 timers connect 5
end
```

On `hub2`, which has no BGP yet:

```bash on:hub2
wg-tunnel wgm-hq 10.201.0.41/31 51000 cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= 172.16.0.2:51020
wg-tunnel wgi-hq 10.202.0.41/31 52000 cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= 198.51.100.2:52020
```

```on:hub2
configure terminal
router bgp 65200
 bgp router-id 10.20.0.1
 no bgp ebgp-requires-policy
 neighbor 10.201.0.40 remote-as 65100
 neighbor 10.201.0.40 description hq via mpls
 neighbor 10.201.0.40 timers connect 5
 neighbor 10.202.0.40 remote-as 65100
 neighbor 10.202.0.40 description hq via inet
 neighbor 10.202.0.40 timers connect 5
 address-family ipv4 unicast
  maximum-paths 4
 exit-address-family
end
show ip bgp
```

`timers connect 5` makes BGP retry a session that didn't come up every 5 seconds instead of FRR's default
30, so the sessions come up as soon as the tunnels do. The controller later writes the same line for every
neighbor.

### What happened

`hub2` learns region A's four LANs (`10.0`, `10.1`, `10.2` and `10.3`, since `br3` is still in region A),
each through `hq` over both tunnels. It announces nothing itself: a hub without a LAN of its own is only a
transit site. `hub2` has no `network` line, so it adds nothing to the table; it passes routes on.

```quiz
question: "hub2 learns 10.1.0.0/24 from hq. What AS path does it see?"
choices:
  - text: "65100 65101"
    correct: true
    why: "br1 announced it with 65101, and hq added its own AS when passing it on over eBGP."
  - text: "65101"
    why: "Every eBGP speaker adds its own AS when it passes a route on, so hq's 65100 is in front."
  - text: "65200 65100 65101"
    why: "hub2 adds 65200 only when it passes the route on to its own peers; its own table shows the path as received."
```

## Part 2: move br3 to region B

```show
title: br3 moves from hq to hub2
text: Step through the move in the order that keeps br3 reachable.
start:
  ports: {br3:eth3: {text: "wgi-hq, wgi-br1", tone: info}}
simulate:
  - caption: br3 builds its new tunnel to hub2 first, calling hub2's public address through nat3.
    send:
      - {path: [br3, nat3, inet, hub2], label: "Initiation", color: "#1c7ed6"}
    ports: {br3:eth3: {text: "+ wgi-hub2", tone: ok}}
  - caption: br3 announces its LAN to hub2; hub2 passes it to hq with 65200 in front.
    send:
      - {path: [hub2, inet, hq], label: "UPDATE 10.3.0.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefix: "10.3.0.0/24", AS path: "65200 65103"}}
  - caption: br3, hq and br1 remove the old tunnels. Their sessions drop with them, and so do the routes over them.
    ports: {br3:eth3: {text: "wgi-hub2 only", tone: ok}}
  - caption: pc1 to pc3 now crosses hq, then hub2, then reaches br3.
    send:
      - {path: [pc1, br1, mpls, hq, mpls, hub2, inet, nat3, br3, pc3], label: "→ 10.3.0.10", color: "#e8590c"}
```

**Predict.** After the move, what AS path will `br1` have for `10.3.0.0/24`, and how many hops will a
traceroute from `pc1` to `pc3` show?

**Task 2.** Move `br3`. First the new tunnel and session, on `hub2` (no endpoint: `br3` is behind NAT) and
on `br3`:

```bash on:hub2
wg-tunnel wgi-br3 10.202.3.41/31 52003 4rjA8gl3fyjDfppJ/pzET7HWUiEdEhyoUt3mzddFIWk=
```

```on:hub2
configure terminal
router bgp 65200
 neighbor 10.202.3.40 remote-as 65103
 neighbor 10.202.3.40 description br3 via inet
end
```

```bash on:br3
wg-tunnel wgi-hub2 10.202.3.40/31 52020 qw8Gwx2lnCOFZ9k3DZh3gngFcdUk/V8+6mm9dpKdVEo= 198.51.100.6:52003 25
```

```on:br3
configure terminal
router bgp 65103
 neighbor 10.202.3.41 remote-as 65200
 neighbor 10.202.3.41 description hub2 via inet
end
show bgp summary
```

Once the session to `10.202.3.41` is `Established`, remove the old tunnels and sessions, on `br3`:

```bash on:br3
ip link del wgi-hq; ip link del wgi-br1
```

```on:br3
configure terminal
router bgp 65103
 no neighbor 10.202.0.6
 no neighbor 10.202.1.6
end
```

and their other ends, on `hq` and on `br1`:

```bash on:hq
ip link del wgi-br3
```

```on:hq
configure terminal
router bgp 65100
 no neighbor 10.202.0.7
end
```

```bash on:br1
ip link del wgi-br3
```

```on:br1
configure terminal
router bgp 65101
 no neighbor 10.202.1.7
end
```

Run the **Traceroute pc1 → pc3** test:

```text
 1  10.1.0.1  0.199 ms
 2  10.202.0.2  6.559 ms
 3  10.201.0.41  6.636 ms
 4  10.202.3.40  7.350 ms
 5  10.3.0.10  7.361 ms
```

### What happened

`br1` now holds `10.3.0.0/24` with AS path `65100 65200 65103`, through `hq` over both tunnels, and one
longer path through `br2`. The traceroute has two transit hops: `hq`'s end of `br1`'s tunnel (`10.202.0.2`),
then `hub2`'s end of `hq`'s tunnel (`10.201.0.41`), then `br3`'s end of `hub2`'s tunnel. Each hub picked
its own outgoing tunnel per flow, so the transports can change along the way, as here: Internet, private
WAN, Internet. `br3` keeps one tunnel. The network has nine tunnels again, and a branch in region B would only
ever need tunnels to sites in region B.

```quiz
question: "hq loses both tunnels to hub2. What happens to traffic from pc1 to pc3?"
choices:
  - text: "It stops: the hubs were the only link between the regions"
    correct: true
    why: "Only the hubs have tunnels between regions. Without them no route to 10.3.0.0/24 is left in region A."
  - text: "br1 sends it straight to br3"
    why: "br1's direct tunnel to br3 was removed in this task. Regional designs often add a second path between regions for this reason."
  - text: "BGP finds a path through br2"
    why: "br2 only knows region B through hq as well, so its path dies with the same tunnels."
```

## Verify

```console
labctl check wan-overlay-mesh-regional-hubs
```

## Security lens

- The hub-to-hub tunnels carry every packet between regions. They are the place to put a firewall between
  regions, and the place an attacker who owns one hub can watch the other region's traffic.
- Removing a site must remove its key everywhere. A leftover peer on `hq` with `br3`'s key would accept
  `br3`'s handshakes again; `wg show all peers` on every edge after a move shows any that stayed.
- `hub2` passes on every route it hears. A prefix list on each hub, allowing only its region's LANs from its
  branches, stops one branch from announcing another region's addresses.

## Further consideration

1. The two regions are joined at one point each. How would you add a second path between regions, and how
   would BGP choose between them?
2. This lab moved `br3` by hand on three routers, in a careful order. What could go wrong if the steps ran
   in another order, or on one router only?

## Reference

- [RFC 4271 §5.1.2, §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): AS_PATH, prepending on eBGP, length in the decision (Parts 1 and 2)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `bgp fast-external-failover`, on by default (Concepts)
- FRR source, [`bgpd/bgpd.h` (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `BGP_DEFAULT_CONNECT_RETRY` 30 seconds (Part 1)
- draft-ietf-bess-bgp-sdwan-usage, [BGP Usage for SD-WAN Overlay Networks](https://datatracker.ietf.org/doc/draft-ietf-bess-bgp-sdwan-usage/) (an Internet-Draft): regional and hub designs (Concepts)
- Lab runs on Dec 23: the traceroute above
