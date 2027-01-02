# Full mesh: branches talk to each other directly

## Introduction

**Where the series stands.** The `wan-overlay-mesh` series builds a Software-Defined Wide Area
Network (SD-WAN) overlay on six sites. Its first lab, `wan-overlay-mesh-hub-spoke`, joined every
branch to head office only, and tells the series' story; the reading `wan-reading-sd-wan` tells
SD-WAN's.

**The problem a full mesh solves.** In hub and spoke every branch-to-branch packet is decrypted and
encrypted again at the hub and crosses the hub's links twice. A full mesh gives every pair of sites
its own tunnel, so a packet between two branches crosses one provider once. The cost is the number
of tunnels, which grows with the square of the sites.

**Where the NAT trick came from.** Two branches that are both behind Network Address Translation
(NAT) can't call each other without help, and one answer, hole punching, was worked out for
peer-to-peer applications, not for routers. Its history is in `wan-reading-overlay-scale`. The 2005
study cited there also tested the Transmission Control Protocol (TCP): about 64% of the NATs supported
hole punching for TCP connections, against about 82% for the User Datagram Protocol (UDP)
([Ford et al., 2005](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/ford/ford_html/)).

**Where this lab fits.** This is the second lab of the series, after `wan-overlay-mesh-hub-spoke`.
It adds direct tunnels between branches, one of them to the branch behind NAT. The next,
`wan-overlay-mesh-regional-hubs`, shows what large networks do instead of a full mesh.

## Before you start

- The first lab of this series, Hub and spoke: one WireGuard tunnel per peer and transport, the numbering rules, and a branch that opens its tunnel from behind a home router.
- External Border Gateway Protocol (BGP) between sites: each site has its own number, and the path of a route lists the sites it passed through.
- The reading on overlay topologies: what a full mesh costs in tunnels. This lab repeats the formula.

## Scenario

Every branch now reaches every other one, through `hq`. Calls between `br1` and `br2` use the hub's links twice, once in and once out,
and `hq`'s Wide Area Network (WAN) links carry every branch's traffic. Each site is still its own
Autonomous System (AS), running BGP over each tunnel and announcing its
Local Area Network (LAN). In this lab you give the branches direct tunnels: first
`br1`–`br2` over both transports, then `br1`–`br3`, where `br3` is behind Network Address Translation (NAT).

| Tunnel | Transport | Addresses (lower index even) | Ports |
|---|---|---|---|
| `br1`–`br2` | private WAN | `br1` `10.201.1.4`, `br2` `10.201.1.5` | `br1` 51002, `br2` 51001 |
| `br1`–`br2` | Internet | `br1` `10.202.1.4`, `br2` `10.202.1.5` | `br1` 52002, `br2` 52001 |
| `br1`–`br3` | Internet | `br1` `10.202.1.6`, `br3` `10.202.1.7` | `br1` 52003, `br3` 52001 |

The rules are the ones from `wan-overlay-mesh-hub-spoke`: index `br1` 1, `br2` 2, `br3` 3; subnet
`10.20<t>.<lower>.<2 × higher>/31`; listen port `5<t>000` plus the peer's index. The public keys are in that
lab's table.

## Concepts for this lab

### What a full mesh is

Hub and spoke keeps tunnel counts small, but every branch-to-branch packet pays twice: it is encrypted,
sent to the hub, decrypted, re-encrypted, and sent back out over the WAN. That adds latency, uses the hub's
bandwidth twice per packet (in, then out), and makes the hub the one place every branch-to-branch packet must pass.

In a full mesh every site has a
tunnel to every other site, on every transport they share. A packet between two branches is encrypted once,
crosses one provider once, and is decrypted once: no hub on the way, no extra delay, and no hub link that
has to be sized for everyone.

The trade-off is the count and the loss of a central inspection point. For n
sites on k transports that all sites share, a full mesh needs

$$k \cdot \frac{n(n-1)}{2}$$

tunnels: every pair of sites, once per transport. Hub and spoke needs only k · (n − 1). The difference grows
fast:

| Sites | Hub and spoke, 2 transports | Full mesh, 2 transports |
|---|---|---|
| 4 | 6 | 12 |
| 10 | 18 | 90 |
| 50 | 98 | 2,450 |

Each tunnel is also a BGP session, a set of keys and something to monitor. That's why large networks use a
partial mesh (direct tunnels only where traffic flows) or regions, the next lab.

### How BGP takes traffic off the hub

Nothing has to be told to stop using `hq`. Once `br1` has a direct session with `br2`, it hears `br2`'s LAN
twice: from `br2` with AS path `65102`, and from `hq` with `65100 65102`. With equal local preference, BGP
prefers the shorter AS path (Request for Comments (RFC) 4271 §9.1.2.2; the "AS path length check" of FRRouting (FRR), the edges' routing software). The RFC doesn't
say why the tie-break counts autonomous systems. The effect here is that the direct route wins on its own,
while the hub route stays in the table as a standby backup.

The trade-off is that BGP counts autonomous systems, not milliseconds: if a direct broadband path were slower than
going through a private-WAN hub, BGP would still prefer the shorter AS path.

If the direct tunnels stop
carrying packets, BGP falls back to the hub on its own, but not at once: a WireGuard interface has no link
state, so BGP notices only when its hold time runs out with no keepalive from `br2` (180 seconds, FRR's built-in
default hold time with a 60-second keepalive, per its [bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h) source). `wan-overlay-mesh-mtu` measures that, and makes it faster with Bidirectional
Forwarding Detection (BFD).

### NAT on one side, NAT on both

`br3` can open a tunnel to any site with a public address: it sends first, and the other end learns the
endpoint from that packet, as `hq` did. So `br1`–`br3` works with `br3` calling. But if two sites were both
behind NAT, neither could send the first packet to the other: each only knows the other's NAT, and that NAT
has no mapping for an unknown caller.

Products solve it with a relay (often the hub) or with "hole punching",
both sides sending at once with help from a third party that tells each the other's public address. This lab
keeps to the simple rule: a NATed site calls sites with public addresses.

## Part 1: a direct tunnel between br1 and br2

```show
title: br1 hears br2's LAN twice and picks the shorter path
text: Step through the routes br1 holds for 10.2.0.0/24 before and after the direct tunnel.
start:
  ports: {br1:eth2: {text: "via hq", tone: info}}
tables:
  "br1: paths to 10.2.0.0/24":
    columns: [via, AS path, best]
    rows:
      - [hq, "65100 65102", "yes"]
simulate:
  - caption: Before the task, br1 only has the route hq passes on, with hq's AS in front.
    send:
      - {path: [hq, mpls, br1], label: "UPDATE 65100 65102", color: "#2b8a3e"}
  - caption: br1 and br2 build tunnels to each other and open a BGP session over each. br2 announces its LAN directly.
    send:
      - {path: [br2, mpls, br1], label: "UPDATE 65102", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefix: "10.2.0.0/24", AS path: "65102"}}
    tables: {"br1: paths to 10.2.0.0/24": {set: [[br2, "65102", "yes"], [hq, "65100 65102", "no"]]}}
    ports: {br1:eth2: {text: "via br2", tone: ok}}
  - caption: pc1's traffic to pc2 now goes from br1 straight into the tunnel to br2. hq is out of the path.
    send:
      - {path: [pc1, br1, mpls, br2, pc2], label: "→ 10.2.0.10", color: "#e8590c"}
```

**Task 1.** Build the direct tunnels, one per transport, and a BGP session over each. On `br1`:

```bash on:br1
wg-tunnel wgm-br2 10.201.1.4/31 51002 I1Bpwsa+hrBuJXSuB+4iFBQQov6XKWudyEwthGl+T20= 172.16.2.2:51001
wg-tunnel wgi-br2 10.202.1.4/31 52002 I1Bpwsa+hrBuJXSuB+4iFBQQov6XKWudyEwthGl+T20= 203.0.113.6:52001
```

```on:br1
configure terminal
router bgp 65101
 neighbor 10.201.1.5 remote-as 65102
 neighbor 10.201.1.5 description br2 via mpls
 neighbor 10.202.1.5 remote-as 65102
 neighbor 10.202.1.5 description br2 via inet
end
```

On `br2`, the mirror image:

```bash on:br2
wg-tunnel wgm-br1 10.201.1.5/31 51001 csRn5PEScfZw48Kbc088DSWb5KLSHMvoSOl1Op1iSws= 172.16.1.2:51002
wg-tunnel wgi-br1 10.202.1.5/31 52001 csRn5PEScfZw48Kbc088DSWb5KLSHMvoSOl1Op1iSws= 203.0.113.2:52002
```

```on:br2
configure terminal
router bgp 65102
 neighbor 10.201.1.4 remote-as 65101
 neighbor 10.201.1.4 description br1 via mpls
 neighbor 10.202.1.4 remote-as 65101
 neighbor 10.202.1.4 description br1 via inet
end
```

**Predict.** `br1` will now hold four paths to `10.2.0.0/24`: two direct, two through `hq`. Which become best?

```on:br1
show ip bgp 10.2.0.0/24
```

Then run the **Traceroute pc1 → pc2** test:

```text
 1  10.1.0.1  0.037 ms
 2  10.201.1.5  0.802 ms
 3  10.2.0.10  0.993 ms
```

### What happened

`show ip bgp` lists four paths: two with AS path `65102`, marked best and multipath, and two with `65100
65102` that lost on AS path length. The traceroute lost a hop: hop 2 is `br2`'s end of the direct tunnel,
and `hq` doesn't appear. Nothing was changed on `hq`. It still announces `br2`'s LAN to `br1`, and if both
direct tunnels fail, those paths become best again. The hub turned from the only path into the backup.

```quiz
question: "br1 has paths to 10.2.0.0/24 with AS paths 65102 and 65100 65102. What makes the direct one win?"
choices:
  - text: "Its AS path is shorter"
    correct: true
    why: "Both are eBGP with the same local preference, so BGP compares AS path length next, and one AS beats two."
  - text: "It arrived first"
    why: "Arrival order only breaks a tie much later in the decision process; AS path length decides long before."
  - text: "br1 always prefers a peer's own announcement over a hub's"
    why: "BGP doesn't know which router is a hub. It only compares attributes, and here the AS path is what differs."
```

## Part 2: a direct tunnel to the branch behind NAT

```show
title: br3 calls br1, and the mesh grows by one tunnel
text: Step through br3 opening a direct tunnel to br1.
simulate:
  - caption: br1 has an interface for br3 with br3's key and no endpoint. It can't send to br3 first.
    ports: {br1:eth3: {text: "wgi-br3: waiting", tone: warn}}
  - caption: br3 sends a handshake to br1's public address, port 52003. nat3 rewrites the source to 203.0.113.10.
    send:
      - {path: [br3, nat3, inet, br1], label: "Initiation", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Src address: "203.0.113.10", Dst address: "203.0.113.2", Dst port: "UDP 52003"}}
  - caption: br1 learns br3's endpoint from that packet and answers. Keepalives from br3 hold the NAT mapping open.
    send:
      - {path: [br1, inet, nat3, br3], label: "Response", color: "#1c7ed6"}
    ports: {br1:eth3: {text: "wgi-br3: up", tone: ok}}
  - caption: pc1's traffic to pc3 now goes straight from br1 into the tunnel to br3.
    send:
      - {path: [pc1, br1, inet, nat3, br3, pc3], label: "→ 10.3.0.10", color: "#e8590c"}
```

**Task 2.** On `br1`, make the waiting end, with no endpoint:

```bash on:br1
wg-tunnel wgi-br3 10.202.1.6/31 52003 4rjA8gl3fyjDfppJ/pzET7HWUiEdEhyoUt3mzddFIWk=
```

```on:br1
configure terminal
router bgp 65101
 neighbor 10.202.1.7 remote-as 65103
 neighbor 10.202.1.7 description br3 via inet
end
```

On `br3`, the calling end, with `br1`'s endpoint and a keepalive:

```bash on:br3
wg-tunnel wgi-br1 10.202.1.7/31 52001 csRn5PEScfZw48Kbc088DSWb5KLSHMvoSOl1Op1iSws= 203.0.113.2:52003 25
```

```on:br3
configure terminal
router bgp 65103
 neighbor 10.202.1.6 remote-as 65101
 neighbor 10.202.1.6 description br1 via inet
end
```

Check the endpoint `br1` learned, and count the tunnels on each edge:

```bash on:br1
wg show wgi-br3 endpoints
wg show interfaces
```

### What happened

`br1` shows `203.0.113.10:52001`, the home router's address and the port `nat3` kept for `br3`'s listen
port 52001. `br1` has five tunnel interfaces now: two to `hq`, two to `br2`, one to `br3`; the hub has five
too. The network has eight tunnels. A full mesh of four sites on two transports would have 12, minus the
three private-WAN tunnels `br3` can't have, so nine; `br2`–`br3` is left out on purpose and stays on the hub,
which makes this a partial mesh. Each pair you add is two more configurations, keys and sessions, by hand, on two
routers. The controller lab removes that work.

```quiz
question: "Suppose br2 were also behind a home router with NAT. Could br2 and br3 have a direct tunnel?"
choices:
  - text: "Not with this setup: neither can send the first packet to the other, so they need a relay such as the hub"
    correct: true
    why: "Each NAT only lets in replies to packets sent out first. Without help from a third party, neither side's first packet gets through."
  - text: "Yes, if both send keepalives"
    why: "Keepalives keep an existing mapping open; they can't create a mapping towards a peer whose address is a NAT that has never seen it."
  - text: "Yes, WireGuard tunnels through any NAT"
    why: "WireGuard needs one side to reach the other's endpoint. It has no built-in relay or hole punching."
```

## Explore: what the hub detour costs

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each run
pings `pc2` and `srv` ten times from `pc1` and traces the path to `pc2`. Two levers: **br1 to br2** shuts
`br1`'s two sessions to `br2` (`neighbor … shutdown`), so both branches fall back to the routes through `hq`,
or opens them again; **Delay at hq** delays everything `hq` sends to both providers, as if head office were
far away.

1. Set **Delay at hq** to 40 ms, leave **Direct tunnels**, and run. **Pin** the run.
2. Switch to **Via hq** and run again. How much did the round trip to `pc2` grow, and why twice the delay?
   Why did the round trip to `srv` not change?
3. **Reset** the levers when you're done: direct tunnels, no delay. The next lab starts from there.

## Summary

- You gave two branches direct tunnels over both transports, and the hub dropped out of the traceroute.
- Nothing changed on the hub. BGP preferred the direct route because its AS path is shorter, and kept the hub's route as a backup.
- BGP counts autonomous systems, not milliseconds, so it would keep a direct path even if the way through the hub were faster.
- A full mesh needs k · n(n − 1) / 2 tunnels, and each one is also a BGP session, a set of keys and something to monitor.
- The branch behind NAT opened its tunnel to the other branch, which waited with a key and no endpoint.
- Two sites that are both behind NAT can't start a tunnel to each other without a relay or hole punching.
- With one pair left on the hub, the network became a partial mesh of eight tunnels.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Full mesh | Every site has a tunnel to every other site, on every transport they share | What a full mesh is |
| Partial mesh | Direct tunnels only where traffic flows | What a full mesh is |
| Shorter AS path | The rule by which BGP prefers the route that passed through fewer autonomous systems | How BGP takes traffic off the hub |
| Backup route | The hub's longer route, which stays in the table and wins again if the direct ones go | How BGP takes traffic off the hub |
| Hold time | How long BGP waits without a keepalive before it gives up on a session | How BGP takes traffic off the hub |
| Relay | A site both ends can reach, often the hub, that carries traffic between them | NAT on one side, NAT on both |
| Hole punching | Both sides sending at once, with help from a third party that tells each the other's public address | NAT on one side, NAT on both |

## Verify

```console
labctl check wan-overlay-mesh-full-mesh
```

## Security lens

- A full mesh means every branch accepts handshakes from every other. One stolen branch key opens a
  tunnel to every site, not only to the hub; `wg show all latest-handshakes` on each edge shows which peers
  talk, and a peer you didn't expect is the first sign.
- Branch-to-branch traffic no longer passes `hq`, so whatever `hq` inspected or logged, it no longer sees.
  Decide that on purpose: some networks keep a segment on hub and spoke for exactly this reason
  (`wan-overlay-mesh-segments`).
- The hub routes are still there as a backup. If a direct tunnel is cut on purpose (a denial of service on a
  branch's broadband), traffic falls back to the hub, which is good, and the hub's capacity must cover it.

## Further consideration

1. With 50 branches, would you build a full mesh, a partial mesh or regions? What data would you need first?
2. `br2`–`br3` stayed on the hub. What would make you add that tunnel: a count of calls, a measured delay, or
   something else?

## Reference

- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): breaking ties, AS_PATH length first among equal preference (Part 1)
- FRR source, [bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h): BGP_DEFAULT_HOLDTIME 180 and BGP_DEFAULT_KEEPALIVE 60 seconds (Part 1)
- [FRR BGP: Route Selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection): the order FRR applies, with "AS path length check" (Part 1)
- [WireGuard protocol](https://www.wireguard.com/protocol/): roaming, the endpoint learned from authenticated packets (Part 2)
- [RFC 5128](https://www.rfc-editor.org/rfc/rfc5128.html): peer-to-peer communication across NATs, relaying and hole punching; P. Srisuresh, B. Ford, D. Kegel, March 2008; hole punching first described in Kegel, "NAT and Peer-to-Peer Networking", July 1999 (Concepts)
- B. Ford (Massachusetts Institute of Technology), P. Srisuresh, D. Kegel, [*Peer-to-Peer Communication Across Network Address Translators*](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/ford/ford_html/), USENIX Annual Technical Conference, 2005: abstract, about 82% of tested NATs support UDP hole punching and about 64% TCP (Introduction)
- [RFC 10090](https://www.rfc-editor.org/rfc/rfc10090.html), *BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks*, November 2026: hub and spoke in small networks (§5.1), a full mesh scenario (§6.1.1) (Concepts)
- Lab runs on Dec 23: the traceroute above
