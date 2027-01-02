# Spoke-to-spoke shortcuts

## Introduction

**What this lab builds.** In a hub-and-spoke overlay, traffic between two branches goes up to the hub and back
down, crossing the Internet twice. Here the hub notices that detour and tells the branch a better way exists;
the two branches then find each other with the Next Hop Resolution Protocol (NHRP) and build their own
encrypted tunnel, and the hub drops out of the path.

**Where it came from.** `wan-dmvpn-mgre-nhrp` tells where NHRP and Dynamic Multipoint Virtual Private Network
(DMVPN) came from. Direct tunnels between spokes came in DMVPN's second phase, which Cisco's documentation says
made them "more production ready"
([Cisco, DMVPN feature information](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_conn_dmvpn/configuration/15-2mt/sec-conn-dmvpn-dmvpn.html)). DMVPN is one of several answers. The Internet Engineering Task Force (IETF) published a problem statement on auto-discovery in large Virtual Private Networks in 2013, which noted that several vendors had proprietary solutions that didn't work with each other ([Request for Comments (RFC) 7018 §3.3](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.3)). The Cisco authors published theirs as a draft that same year. It credits the historical DMVPN team, in particular Jan Vilhuber and Pratima Sethi ([DMVPN draft §10](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-10)). What this lab builds is the later form that Cisco calls "Phase 3" (see the Scenario).

**Where this lab fits.** This is the last of three labs in the DMVPN series of the Wide Area Network (WAN) and
VPNs module. It starts from the encrypted overlay of `ipsec-protection`, which protects what `mgre-nhrp` built.
The module ends with `wan-troubleshooting`.

## Before you start

- `wan-dmvpn-ipsec-protection`: the encrypted overlay. The hub is the directory of the Next Hop Resolution Protocol (NHRP), a security association (SA) is built when two routers need to talk, and the spokes know only the hub's summary route.
- Longest-prefix match: of two routes that cover a destination, the more specific one wins.

## Scenario

The overlay is encrypted, but traffic between the two branches still goes up to the hub and back down. Every packet between `pc2` and `pc3` costs two Internet crossings and the hub's bandwidth. In this lab:

- the hub learns to say "you two should talk directly";
- the spokes resolve each other's Internet addresses with the Next Hop Resolution Protocol (NHRP);
- they build their own Internet Protocol Security (IPsec) security association (SA);
- and the hub drops out of the path.

Cisco's Dynamic Multipoint Virtual Private Network (DMVPN) documentation calls this design "Phase 3".

| Node | Internet address | Overlay `gre1` | Local Area Network (LAN) |
|---|---|---|---|
| `hub` | `198.51.100.2` | `10.255.0.1` | `10.1.0.0/24` |
| `spoke1` | `203.0.113.2` | `10.255.0.2` | `10.2.0.0/24` |
| `spoke2` | `192.0.2.2` | `10.255.0.3` | `10.3.0.0/24` |

## Concepts for this lab

### Noticing the detour: traffic indication

Only the hub can see that a packet came in from one spoke and went straight back out to another. Such a packet arrives on `gre1` and leaves on `gre1`; it "hairpins". When that happens, the hub sends the source spoke an NHRP **Traffic Indication**: "you sent me a packet for `10.3.0.10`; there's a better way".

A Traffic Indication is also called a redirect. It is NHRP packet type 8. It is not part of Request for Comments (RFC) 2332; the Internet-Draft `draft-detienne-dmvpn` describes it. This lesson calls that document the DMVPN draft.

On Linux, the hub's NHRP daemon from FRRouting (FRR), `nhrpd`, can't see forwarded packets by itself. So an nftables rule copies hairpinned packets, at most one a second, to a netlink log group that `nhrpd` listens on:

```text
iifname "gre1" oifname "gre1" limit rate 1/second log group 1
```

`nhrp nflog-group 1` tells `nhrpd` which group to read, and `ip nhrp redirect` on `gre1` tells it to send traffic indications.

Why does the hub hint at all, when the spokes could ask about every destination themselves? One way to see it: a spoke can't tell which destinations sit behind the hub and which behind another branch, because its summary covers both. The hub sees the turn, so only it can say when a question is worth asking. No traffic between branches means no hints, no questions and no extra SAs.

The hint is allowed to get lost. The draft says that indications must be limited in rate, and that the hub has to keep forwarding the traffic in the meantime ([DMVPN draft §4.3](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.3)). So the first packets aren't delayed. They take the long way while the short one is built.

The lab's rule is simpler than a production one. It allows one copy a second for the whole hub, so with many busy pairs, some would wait for their hint. FRR's documentation counts per pair of networks instead ([FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html)).

### Finding the other spoke: resolution

A spoke with `ip nhrp shortcut` reacts to a traffic indication by asking about the destination. It sends an NHRP **Resolution Request** for `10.3.0.10` to its Next Hop Server (the hub). The hub doesn't answer itself. It forwards the request along its routing to `spoke2`, which owns `10.3.0.10`.

`spoke2` answers with a **Resolution Reply**, addressed to `spoke1`; in this lab's run it traveled back through the hub, which forwarded it: "`10.3.0.0/24` is behind overlay address `10.255.0.3`, at Non-Broadcast Multi-Access (NBMA) `192.0.2.2`". The prefix comes from `spoke2`'s routing table, so the shortcut covers the whole branch LAN, not just one host.

It may surprise you that the hub passes the question on, although its cache already holds the other spoke's Internet address. RFC 2332 works the other way: a server that knows the client answers for it ([RFC 2332 §2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-2.2)).

The DMVPN draft departs from that on purpose. The request follows the routing table to the router where the destination leaves the overlay, and that router answers. Routers in between shouldn't keep the answer. So there are no copies to hold in step between several hubs, which the draft counts as a gain for scaling ([DMVPN draft §4.5](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.5)).

This lesson's reading: the answer comes from the one router that knows its own LANs best. The cost is one extra trip before the shortcut exists, and a dependency on routing: a wrong route on the hub sends the question to the wrong branch.

In FRR, the answering spoke needs shortcuts enabled as well. Otherwise it ignores the request ([FRR nhrp_peer.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c)). That is why Task 2 configures both ends, even though one asks and the other replies.

```mermaid
sequenceDiagram
  participant s1 as spoke1
  participant hub
  participant s2 as spoke2
  s1->>hub: data to 10.3.0.10 (via hub)
  hub->>s2: data (forwarded)
  hub->>s1: Traffic Indication about 10.3.0.10
  s1->>hub: Resolution Request 10.3.0.10
  hub->>s2: Resolution Request (forwarded)
  s2->>hub: Resolution Reply 10.3.0.0/24 at 192.0.2.2
  hub->>s1: Resolution Reply (forwarded)
  Note over s1,s2: nhrpd on spoke1 asks for an IPsec SA with spoke2: IKEv2 runs spoke to spoke
  Note over s1: SA is up: NHRP route 10.3.0.0/24 via 10.255.0.3
  s1->>s2: data, direct
```

### The shortcut route

`spoke1` installs the answer as an **NHRP route** (`N` in `show ip route`): `10.3.0.0/24 via 10.255.0.3`. An NHRP cache entry maps `10.255.0.3` to `192.0.2.2`. (On this encrypted overlay the route waits for an SA; the next section explains the order.)

The route is more specific than the summary `10.0.0.0/8` from Border Gateway Protocol (BGP). So longest-prefix match picks it, and the next packets go straight to `spoke2`.

The shortcut has a hold time. When it expires, the entry goes and the summary takes over again. Routing never had to know every branch: the hub's summary is the default path, and shortcuts are built on demand where traffic actually flows.

A shortcut in use doesn't break when the time is up. FRR checks at two-thirds of the hold time. If the shortcut has carried traffic, the spoke asks again and renews it; if not, it lets the last third run out ([FRR nhrp_shortcut.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_shortcut.c)).

No BGP session runs between the spokes, and that is deliberate. The draft advises against routing neighbors across shortcuts, for scalability ([DMVPN draft §4.8](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.8)). One way to see the saving (the lesson's own arithmetic, not the draft's): BGP sessions stay at one per branch, on the hub, however many shortcuts come and go.

In return, in this lesson's reading, a shortcut is only as fresh as its last answer. If branch 2 stops using a prefix, the hub learns it from BGP at once, but a spoke holding a shortcut may not.

### Encryption between spokes

Because `gre1` has `tunnel protection`, `nhrpd` won't send anything to a new NBMA peer until `charon`, the key exchange daemon, has an SA with it. In this lab's run the Resolution Reply came back through the hub.

When a reply arrives, the first spoke's NHRP daemon asks for an SA to the other spoke, and Internet Key Exchange version 2 (IKEv2) then runs from spoke to spoke. The answering spoke's daemon asks for one too, when the request reaches it. No packet has to take the shortcut first ([FRR nhrp_peer.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c), [FRR nhrp_shortcut.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_shortcut.c), [FRR nhrp_cache.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_cache.c)).

The order protects your traffic. The daemon installs the shortcut route only after the SA is up. Until then, the summary still points at the hub, and packets keep flowing that way. The draft asks for the same: prefixes don't enter the routing policy until the SAs are fully negotiated ([DMVPN draft §8.8](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-8.8)).

So if a firewall or an address translator between two branches makes a direct path impossible, the shortcut never appears and the branches still talk through the hub. A failed shortcut costs speed, not connectivity.

That also means nobody may notice. If traffic you expect to go direct still turns at the hub, look for an SA between the two spokes first. Without one, the missing route is only a symptom.

## Part 1: the hub notices hairpinned traffic

In this Part the hub learns to spot spoke-to-spoke traffic passing through it. Step through one ping with redirects on at the hub and shortcuts still off at the spokes:

```show
title: The hub notices a packet turning around
text: Step through pc2's ping to pc3 with redirects on at the hub and shortcuts still off at the spokes.
simulate:
  - caption: pc2 pings pc3. spoke1's only route to 10.3.0.0/24 is the hub's summary, so the packet goes into gre1 towards the hub.
    send:
      - {path: [pc2, spoke1, isp, hub], label: "→ 10.3.0.10", color: "#e8590c"}
  - caption: The hub forwards it back out of gre1 to spoke2. In and out of the same tunnel interface is exactly what the nftables rule matches; a copy goes to log group 1, where nhrpd reads it.
    send:
      - {path: [hub, isp, spoke2, pc3], label: "→ 10.3.0.10", color: "#e8590c"}
    ports: {hub:eth2: {text: "gre1 → gre1: log", tone: warn}}
  - caption: nhrpd on the hub sends spoke1 a Traffic Indication, "your traffic for 10.3.0.10 turned around here".
    send:
      - {path: [hub, isp, spoke1], label: "Traffic Indication", color: "#1c7ed6", pdu: {proto: "NHRP Traffic Indication", About: "10.2.0.10 → 10.3.0.10"}}
  - caption: spoke1 has no ip nhrp shortcut, so it ignores the hint. The next ping takes the same way through the hub; Task 2 changes that.
    ports: {spoke1:eth2: {text: "shortcut off", tone: muted}}
```

**Predict.** The card shows `spoke1` ignoring the hub's hint. After a few pings from `pc2` to `pc3`, what will `show ip nhrp shortcut` and `show ip route nhrp` on `spoke1` list?

**Task 1.** On the `hub`, copy hairpinned packets to log group 1 with nftables, and turn on redirects in `nhrpd`:

```bash on:hub
cat > /etc/nftables-dmvpn.nft <<'NFT'
table inet dmvpn {
  chain hairpin {
    type filter hook forward priority filter; policy accept;
    iifname "gre1" oifname "gre1" limit rate 1/second log group 1
  }
}
NFT
nft -f /etc/nftables-dmvpn.nft
```

```on:hub
configure terminal
nhrp nflog-group 1
interface gre1
 ip nhrp redirect
end
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip nhrp redirect
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr/command/ipaddr-cr-book/ipaddr-i4.html
```

Send traffic between the branches and look at what `spoke1` did with the indications:

```bash on:pc2
ping -c4 -i0.5 -W1 10.3.0.10
```

```on:spoke1
show ip nhrp shortcut
show ip route nhrp
```

```vendors
ios-xe:
  cmd: |
    show ip nhrp shortcut
    show ip route nhrp
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_nhrp-switch-enhancemts-dmvpn-0.html
```

```text
% No entries
N>* 10.255.0.1/32 [10/0] is directly connected, gre1, weight 1, 00:00:33
```

### What happened

The hub now sends Traffic Indications, one a second at most, each time it relays a packet between the spokes. `spoke1` receives them but has no `ip nhrp shortcut`, so it ignores them. That answers the Predict: no shortcut (`% No entries`), and the only NHRP route is the hub's own `10.255.0.1/32`. The path still turns at the hub.

The rate limit matters. The draft calls an indication a hint and requires rate limiting (§4.3, above). In this lesson's reasoning, one a second is plenty to start a resolution without flooding the spokes or `nhrpd`.

Notice that nothing got worse. The hub gave advice, nobody took it, and the traffic still arrived. You can therefore, by this lesson's reasoning, turn on redirects at the hub first, and shortcuts at the branches one by one, without an outage.

```quiz
question: "Why does the hub need an nftables rule for NHRP redirects to work?"
choices:
  - text: "nhrpd doesn't see forwarded packets; the rule copies packets that enter and leave gre1 to the log group nhrpd reads"
    correct: true
    why: "The kernel forwards the hairpinned packet on its own; netfilter logging (NFLOG) is how a copy reaches nhrpd."
  - text: "The rule blocks spoke-to-spoke traffic at the hub until a shortcut exists"
    why: "The chain's policy is accept and the rule only logs; traffic keeps flowing through the hub."
  - text: "nftables encrypts the redirect messages"
    why: "Redirects travel inside the IPsec-protected GRE like any NHRP packet; nftables has no part in encryption."
```

## Part 2: spokes take the shortcut

With shortcuts on at the spokes, the hub's hint now starts a resolution. Step through the shortcut being built:

```show
title: Building a spoke-to-spoke shortcut
text: Simulated. A traffic indication from the hub starts a resolution; the reply comes back through the hub, and the shortcut route waits for a new IPsec SA.
start:
  ports:
    spoke1:eth2: {text: "SA: hub only", tone: info}
    spoke2:eth2: {text: "SA: hub only", tone: info}
simulate:
  - caption: pc2 pings pc3. The packet goes spoke1 → hub → spoke2, and the hub's nftables rule hands a copy to nhrpd.
    send:
      - {path: [pc2, spoke1, isp, hub, isp, spoke2, pc3], label: "ICMP via hub", color: "#e8590c"}
  - caption: The hub sends spoke1 a Traffic Indication about 10.3.0.10.
    send:
      - {path: [hub, isp, spoke1], label: "Traffic Indication", color: "#1c7ed6", pdu: {proto: "NHRP Traffic Indication", About: "10.2.0.10 → 10.3.0.10"}}
  - caption: spoke1 asks its Next Hop Server, which forwards the Resolution Request to spoke2, the owner of 10.3.0.10.
    send:
      - {path: [spoke1, isp, hub], label: "Resolution Req", color: "#1c7ed6", pdu: {proto: "NHRP Resolution Req", Src protocol: "10.255.0.2", Src NBMA: "203.0.113.2", Target: "10.3.0.10"}}
      - {path: [hub, isp, spoke2], label: "Resolution Req", color: "#1c7ed6", at: 1.4, pdu: {proto: "NHRP Resolution Req", Src protocol: "10.255.0.2", Src NBMA: "203.0.113.2", Target: "10.3.0.10"}}
  - caption: spoke2 answers with a Resolution Reply, 10.3.0.0/24 behind 10.255.0.3 at 192.0.2.2. In this lab's run it goes back through the hub, which passes it to spoke1.
    send:
      - {path: [spoke2, isp, hub], label: "Resolution Reply /24", color: "#2b8a3e", pdu: {proto: "NHRP Resolution Reply", Prefix: "10.3.0.0/24", Protocol addr: "10.255.0.3", NBMA: "192.0.2.2"}}
      - {path: [hub, isp, spoke1], label: "Resolution Reply /24", color: "#2b8a3e", at: 1.4}
  - caption: spoke1 has no IPsec SA with 192.0.2.2 yet, so its nhrpd asks for one and the two spokes run IKEv2 directly. Once the SA is up, spoke1 installs the NHRP route to 10.3.0.0/24.
    send:
      - {path: [spoke1, isp, spoke2], label: "IKE_SA_INIT / AUTH", color: "#1c7ed6"}
    ports:
      spoke1:eth2: {text: "SA: hub, spoke2", tone: ok}
      spoke2:eth2: {text: "SA: hub, spoke1", tone: ok}
  - caption: The next packets go straight from spoke1 to spoke2. The hub is out of the path.
    send:
      - {path: [pc2, spoke1, isp, spoke2, pc3], label: "ICMP direct", color: "#e8590c"}
```

```show
title: The same shortcut, as the three nhrpd logs recorded it
text: One run of this Part with NHRP debugging on hub, spoke1 and spoke2, after Task 2. pc2 pinged pc3.
simplifies: spoke2 resolved 10.2.0.10 at the same moment (the hub hinted both spokes, one per direction of the ping); only spoke1's half is drawn. The log lines are trimmed to one per message. That the route waits for the SA is from FRR's source, not from these logs.
scene:
  type: ladder
  parties: [{spoke1: spoke1 203.0.113.2}, {hub: hub 198.51.100.2}, {spoke2: spoke2 192.0.2.2}]
  from: "wan-dmvpn-spoke-shortcuts, nhrpd debug logs on all three and charon.log on spoke1 (Task 2)"
simulate:
  - caption: The hub sees pc2's ping turn around on gre1 and sends spoke1 a hint, a Traffic Indication (NHRP type 8). spoke1 logs "about packet to 10.3.0.10, trying shortcut".
    send:
      - {from: hub, to: spoke1, label: "hint: Traffic Indication", time: "09:46:19.680"}
  - caption: spoke1 asks its Next Hop Server, the hub, who owns 10.3.0.10. The hub doesn't answer itself; it passes the Resolution Request on to spoke2.
    send:
      - {from: spoke1, to: hub, label: "who has 10.3.0.10? (Resolution Req)", time: "09:46:19.681"}
      - {from: hub, to: spoke2, label: "Resolution Request (forwarded)", time: "09:46:19.681"}
  - caption: spoke2 answers. Its log says it sends the Resolution Reply to 198.51.100.2, the hub, not to spoke1.
    send:
      - {from: spoke2, to: hub, label: "10.3.0.0/24 at 192.0.2.2 (Reply)", time: "09:46:19.682"}
    mark: {spoke2: {text: "reply sent to hub", tone: info}}
  - caption: The hub forwards the reply. spoke1 logs the shortcut, 10.3.0.10/24 at 10.255.0.3, NBMA 192.0.2.2, holding time 7200 s.
    send:
      - {from: hub, to: spoke1, label: "Resolution Reply (forwarded)", time: "09:46:19.682"}
    mark: {spoke1: {text: "learned 10.3.0.0/24", tone: info}}
  - caption: There is no IPsec SA with spoke2 yet, so nhrpd asks for one, and charon builds it straight between the spokes. The NHRP route goes in once the SA is up. charon logs whole seconds.
    send:
      - {from: spoke1, to: spoke2, label: "IKE_SA_INIT, IKE_AUTH", time: "09:46:20"}
    mark: {spoke1: {text: "IKE_SA with 192.0.2.2", tone: ok}, spoke2: null}
  - caption: From then on pc2's packets go straight to spoke2. traceroute shows three hops, with spoke2's 10.255.0.3 right after spoke1.
    send:
      - {from: spoke1, to: spoke2, label: "data, direct (ESP)"}
```

**Predict.** In `wan-dmvpn-mgre-nhrp`, traceroute from `pc2` to `pc3` showed four hops. Once the shortcut is in place, how many hops will it show, and which hop disappears?

**Task 2.** On `spoke1` and on `spoke2`, act on traffic indications:

```on:spoke1
configure terminal
interface gre1
 ip nhrp shortcut
end
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     ip nhrp shortcut
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_nhrp-switch-enhancemts-dmvpn-0.html
```

```on:spoke2
configure terminal
interface gre1
 ip nhrp shortcut
end
```

```bash on:pc2
ping -c4 -i0.5 -W1 10.3.0.10
traceroute -n -q1 -w1 10.3.0.10
```

```text
traceroute to 10.3.0.10 (10.3.0.10), 30 hops max, 60 byte packets
 1  10.2.0.1  0.058 ms
 2  10.255.0.3  0.373 ms
 3  10.3.0.10  0.314 ms
```

```on:spoke1
show ip nhrp shortcut
show ip route nhrp
show ip nhrp cache
```

```vendors
ios-xe:
  cmd: |
    show ip nhrp shortcut
    show ip route nhrp
    show ip nhrp
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_nhrp-switch-enhancemts-dmvpn-0.html
```

```text
Type     Prefix                   Via                      Identity
dynamic  10.3.0.0/24              10.255.0.3               192.0.2.2
N>* 10.3.0.0/24 [10/0] via 10.255.0.3, gre1 onlink, weight 1, 00:00:05
N>* 10.3.0.10/32 [10/0] is directly connected, gre1, weight 1, 00:00:05
N>* 10.255.0.1/32 [10/0] is directly connected, gre1, weight 1, 00:00:20
N>* 10.255.0.3/32 [10/0] is directly connected, gre1, weight 1, 00:00:05
Iface    Type     Protocol                 NBMA                     Claimed NBMA             Flags  Identity
gre1     local    10.255.0.2               203.0.113.2              203.0.113.2                     -
gre1     dynamic  10.255.0.3               192.0.2.2                192.0.2.2                 T     192.0.2.2
gre1     dynamic  10.3.0.10                192.0.2.2                192.0.2.2                 T     192.0.2.2
gre1     nhs      10.255.0.1               198.51.100.2             198.51.100.2              T     198.51.100.2
```

```bash on:spoke1
swanctl --list-sas | grep -E "ESTABLISHED|remote |bytes"
```

```show
title: Spoke to spoke on the Internet
text: Live. ESP between spoke1 and spoke2 on isp–spoke2 once the shortcut is up; ping pc3 from pc2.
live: {link: "spoke2:eth2", filter: "esp and host 203.0.113.2", label: "ESP spoke1↔spoke2", color: "#2b8a3e"}
```

### What happened

`spoke1` turned the hub's indication into a Resolution Request. The hub forwarded it to `spoke2`. `spoke2` replied with the prefix from its own routing table, `10.3.0.0/24`, and the hub passed the reply on. `spoke1` installed that as an NHRP route, more specific than the BGP summary.

So traceroute now shows three hops: the hub's `10.255.0.1` is gone, and `10.255.0.3` comes straight after `spoke1`. The NHRP cache has a `dynamic` entry for `10.255.0.3` at `192.0.2.2`, learned from the reply rather than from registration.

`swanctl --list-sas` on `spoke1` shows the IKE SA to `192.0.2.2`. Both spokes may start an exchange at nearly the same moment. Then you may see two IKE SAs to `192.0.2.2`, one started by each side (`_i*` marks the one `spoke1` started). Both carry traffic, often one in each direction, and both can stay up for minutes. The profile's `unique = replace` didn't remove either in this lab's test run. Either way the path is direct.

This is the design's payoff:

- the hub stays the directory and the default path;
- branches build direct encrypted paths only where traffic flows;
- the other spokes need no change when a branch is added.

It has a price too, by this lesson's reasoning. Each shortcut is another SA for a branch router to hold and rekey, so a small router with many busy neighbors needs a limit in mind. The hub also no longer sees traffic between branches. If headquarters inspected or logged it there, that point is gone, and each branch has to do its own filtering.

<details class="deeper"><summary>Going deeper: what the Resolution Reply carries, and why a whole prefix</summary>

`draft-detienne-dmvpn` (§4.7) spells out the reply the egress spoke sends. Its common header keeps the requester's addresses (source NBMA `203.0.113.2`, source protocol `10.255.0.2`) and the address being resolved (`10.3.0.10`). The answer itself sits in a Client Information Entry (CIE): a prefix length, the egress spoke's NBMA address (`192.0.2.2`) and its overlay address (`10.255.0.3`). The CIE also carries a holding time (RFC 2332 §5.2.0.1), which is how long the requester may keep the entry.

The draft says the reply contains "the entire prefix" the egress found for the destination, not just the host. That's why `spoke1` gets `10.3.0.0/24` and every host in that branch LAN uses the one shortcut.

The reply may travel directly or via the hub. In this lab's run it went via the hub, and the spoke-to-spoke SA was built a moment later, when the reply had reached the requester. The draft orders it differently: there the egress spoke negotiates the SA before it replies. FRR's answering spoke asks for an SA too, but sends its reply without waiting for it ([§4.6](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.6)).

The Traffic Indication that started it all (§5.1 of the draft) has no request/reply pair and no CIE. It names the hub as sender and the destination address of the packet that turned around, and it carries the start of that packet (the draft's §4.3 says the first 64 bytes). It is a hint. FRR's `nhrpd` acts on it only when the interface has `ip nhrp shortcut` (`nhrp_handle_traffic_ind` in `nhrpd/nhrp_peer.c`). That is why `spoke1` ignored it until then.

**Loops.** A request that follows routing tables could travel in a circle if the tables disagree. Each router it passes adds a record of itself, and a hop count limits how far it goes ([DMVPN draft §4.5](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.5)).

**Behind an address translator.** The hub sees the address a spoke's packets really come from. An extension in the reply carries that address to the other spoke, so it calls the right one ([FRR nhrp_shortcut.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_shortcut.c)). In this lesson's reasoning, this helps when the translator lets the call in, and doesn't when the translator only accepts answers to its own calls; the draft's aim is that shortcuts keep working when direct paths are blocked, by staying on the hub path (§8.8).

</details>

```quiz
question: "spoke1 has a BGP route 10.0.0.0/8 via the hub and an NHRP route 10.3.0.0/24 via 10.255.0.3. Which does a packet to 10.3.0.10 use?"
choices:
  - text: "The NHRP route, because /24 is a longer prefix match than /8"
    correct: true
    why: "Longest prefix match decides before route source or distance; the shortcut wins for that branch only."
  - text: "The BGP route, because BGP has a lower administrative distance than NHRP"
    why: "In FRR, internal BGP (iBGP) has distance 200 and NHRP 10, but distance only breaks ties between routes for the same prefix."
  - text: "Both, load-balanced"
    why: "They are different prefixes, so there is nothing to balance: the more specific one is used."
```

```quiz
question: "Who answers spoke1's Resolution Request for 10.3.0.10, and how does the answer travel?"
choices:
  - text: "The hub, from its NHRP cache, back through the hub path"
    why: "In this design the hub forwards the request to the owner; the reply comes from spoke2."
  - text: "spoke2, and the reply comes back through the hub"
    correct: true
    why: "spoke2 owns the destination and answers; in this lab's run the hub forwarded that reply to spoke1. The spoke-to-spoke SA came after that."
  - text: "spoke2, directly to spoke1's Internet address over a new IPsec SA"
    why: "The reply may go direct, but in this lab's run nhrpd sent it to the hub, and the IPsec SA between the spokes was built a moment later."
  - text: "isp, which knows every public address"
    why: "isp only routes public addresses; it knows nothing about the overlay or NHRP."
```

> **Think about it:** a spoke behind a carrier-grade Network Address Translation (NAT) can register with the hub, but can another spoke reach it directly? What does the NHRP NAT extension in the debug log try to solve?

## Summary

- Only the hub can see traffic turn around on the overlay interface. It sends the source spoke a Traffic Indication, a hint that may get lost and that delays no packet.
- A spoke with shortcuts enabled then sends a Resolution Request. The hub forwards it along its routing, and the spoke that owns the destination answers with its whole prefix.
- The answer becomes an NHRP route that is more specific than the hub's summary, so longest-prefix match prefers it.
- The spokes need an IPsec SA of their own first. FRR asks for it as part of the resolution and installs the route only when the SA is up.
- Until then, and whenever a direct path is impossible, traffic keeps going through the hub. A failed shortcut costs speed, not connectivity.
- With redirects on at the hub and shortcuts off at the spokes, you saw that nothing changed: the spoke ignored the hints.
- After you enabled shortcuts on both spokes, traceroute showed three hops instead of four, with the hub gone from the path.
- The price is more SAs on the branch routers, and a hub that no longer sees or filters traffic between branches.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hairpin | A packet that arrives on the overlay interface and leaves on it again | Noticing the detour: traffic indication |
| Traffic Indication | The hub's hint to a spoke that a better path exists; also called a redirect | Noticing the detour: traffic indication |
| Resolution Request | A spoke's question about who is behind a destination address | Finding the other spoke: resolution |
| Resolution Reply | The owner's answer: a prefix, its overlay address and its Internet address | Finding the other spoke: resolution |
| Shortcut | The direct path between two spokes that the answer makes possible | The shortcut route |
| NHRP route | The route a spoke installs for a shortcut, marked N in the routing table | The shortcut route |
| Hold time | How long a shortcut stays valid unless it is renewed | The shortcut route |
| Spoke-to-spoke SA | The IPsec security association that has to be up before the shortcut route goes in | Encryption between spokes |
| Phase 3 | Cisco's name for this design, with redirects at the hub and shortcuts at the spokes | Scenario |

## Verify

```console
labctl check wan-dmvpn-spoke-shortcuts
```

## Security lens

- Shortcuts mean every spoke may build an SA with every other spoke. With one shared key, a stolen spoke can talk directly to all branches, not just the hub. Per-router certificates, and filtering at the spokes, contain that.
- Redirects and resolutions travel inside IPsec and only between authenticated peers, so an outsider can't inject a fake shortcut.
- An authenticated but compromised spoke could answer resolutions for prefixes it doesn't own. The hub's routing decides where requests go, which limits that to prefixes routed to it.
- Notice it: `show ip nhrp shortcut` lists every shortcut a spoke has built; an unexpected `Via` for a prefix is a red flag.

## Further consideration

1. Shortcut hold times default to two hours here. What happens when `spoke2`'s Internet address changes while `spoke1` still has a shortcut to the old one?
2. Why is it the source spoke that resolves, and not the hub that tells both spokes each other's addresses?

## Reference

- [RFC 2332 §5.2.0.1, §5.2.1, §5.2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-5.2.1): CIE holding time, Resolution Request and Reply. Traffic Indication (NHRP packet type 8) is not in RFC 2332
- [FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html): `ip nhrp redirect`, `ip nhrp shortcut`, `nhrp nflog-group` and the netfilter rule
- [draft-detienne-dmvpn-01 §4.7, §5.1](https://datatracker.ietf.org/doc/draft-detienne-dmvpn/): Resolution Reply contents (whole prefix, CIE), Traffic Indication format (Going deeper, Concepts)
- [Cisco, Configure BGP over DMVPN Phase 3](https://www.cisco.com/c/en/us/support/docs/security/dynamic-multipoint-vpn-dmvpn/222585-configure-bgp-over-dmvpn-phase-3.html): the "Phase 3" name, `ip nhrp redirect` on the hub and `ip nhrp shortcut` on spokes (Scenario)
- [FRR source, zebra/zebra_rib.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_rib.c): default distances, iBGP 200 (quiz)
- [FRR zebra documentation, Administrative Distance](https://docs.frrouting.org/en/latest/zebra.html): default distances NHRP 10, eBGP 20, iBGP 200 (quiz)
- [FRR source, nhrpd/nhrp_peer.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c): `nhrp_handle_traffic_ind` starts a shortcut only with `ip nhrp shortcut` (Going deeper); the answering spoke asks for an SA when it handles a Resolution Request
- [FRR nhrp_shortcut.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_shortcut.c), [FRR nhrp_cache.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_cache.c) (stable/10.4): the SA is requested when the reply arrives, the route installed once the SA is up, renewal at two-thirds of the hold time
- [DMVPN draft §4.3](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.3), [§4.5](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.5), [§4.6](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.6), [§4.8](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.8), [§8.8](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-8.8), [§10](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-10) (F. Detienne, M. Kumar, M. Sullenberger, all Cisco; expired Internet-Draft, December 2013): hints and their rate, forwarding the request, no routing neighbors over shortcuts, prefixes only after the SAs, credits
- [RFC 2332 §2.2](https://www.rfc-editor.org/rfc/rfc2332.html#section-2.2): a server answers for its clients
- [RFC 7018 §3.3](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.3) (V. Manral, S. Hanna, September 2013): proprietary solutions that don't work together
- Cisco Systems, [Dynamic Multipoint VPN](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_conn_dmvpn/configuration/15-2mt/sec-conn-dmvpn-dmvpn.html), IOS 15.2M&T configuration guide, "Feature Information": the second phase made spoke-to-spoke tunnels "more production ready" (Introduction)
