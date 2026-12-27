# Spoke-to-spoke shortcuts

## Before you start

- `wan-dmvpn-ipsec-protection`: the encrypted overlay.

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

A Traffic Indication is also called a redirect. It is NHRP packet type 8. It is not part of Request for Comments (RFC) 2332; the Internet-Draft `draft-detienne-dmvpn` describes it.

On Linux, the hub's NHRP daemon from FRRouting (FRR), `nhrpd`, can't see forwarded packets by itself. So an nftables rule copies hairpinned packets, at most one a second, to a netlink log group that `nhrpd` listens on:

```text
iifname "gre1" oifname "gre1" limit rate 1/second log group 1
```

`nhrp nflog-group 1` tells `nhrpd` which group to read, and `ip nhrp redirect` on `gre1` tells it to send traffic indications.

### Finding the other spoke: resolution

A spoke with `ip nhrp shortcut` reacts to a traffic indication by asking about the destination. It sends an NHRP **Resolution Request** for `10.3.0.10` to its Next Hop Server (the hub). The hub doesn't answer itself. It forwards the request along its routing to `spoke2`, which owns `10.3.0.10`.

`spoke2` answers with a **Resolution Reply**, addressed to `spoke1`; in this lab's run it traveled back through the hub, which forwarded it: "`10.3.0.0/24` is behind overlay address `10.255.0.3`, at Non-Broadcast Multi-Access (NBMA) `192.0.2.2`". The prefix comes from `spoke2`'s routing table, so the shortcut covers the whole branch LAN, not just one host.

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
  Note over s1: NHRP route 10.3.0.0/24 via 10.255.0.3
  Note over s1,s2: the first packet on the shortcut needs an IPsec SA: IKEv2 runs spoke to spoke
  s1->>s2: data, direct
```

### The shortcut route

`spoke1` installs the answer as an **NHRP route** (`N` in `show ip route`): `10.3.0.0/24 via 10.255.0.3`. An NHRP cache entry maps `10.255.0.3` to `192.0.2.2`. The route is more specific than the summary `10.0.0.0/8` from Border Gateway Protocol (BGP). So longest-prefix match picks it, and the next packets go straight to `spoke2`.

The shortcut has a hold time. When it expires, the entry goes and the summary takes over again. Routing never had to know every branch: the hub's summary is the default path, and shortcuts are built on demand where traffic actually flows.

### Encryption between spokes

Because `gre1` has `tunnel protection`, `nhrpd` won't send anything to a new NBMA peer until `charon` has an SA with it. In this lab's run the Resolution Reply came back through the hub, so the first packets to take the new shortcut route are what start the spoke-to-spoke Internet Key Exchange version 2 (IKEv2) exchange.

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

The rate limit matters. Indications are a hint, and one a second is plenty to start a resolution without flooding the spokes or `nhrpd`.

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
text: Simulated. A traffic indication from the hub starts a resolution; the reply comes back through the hub, and the first direct packet needs a new IPsec SA.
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
  - caption: spoke2 answers with a Resolution Reply, 10.3.0.0/24 behind 10.255.0.3 at 192.0.2.2. In this lab's run it goes back through the hub, which passes it to spoke1. spoke1 installs an NHRP route.
    send:
      - {path: [spoke2, isp, hub], label: "Resolution Reply /24", color: "#2b8a3e", pdu: {proto: "NHRP Resolution Reply", Prefix: "10.3.0.0/24", Protocol addr: "10.255.0.3", NBMA: "192.0.2.2"}}
      - {path: [hub, isp, spoke1], label: "Resolution Reply /24", color: "#2b8a3e", at: 1.4}
  - caption: The first packet on the new route goes to 192.0.2.2, a peer spoke1 has no IPsec SA with yet, so the two spokes run IKEv2 directly.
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
simplifies: spoke2 resolved 10.2.0.10 at the same moment (the hub hinted both spokes, one per direction of the ping); only spoke1's half is drawn. The log lines are trimmed to one per message.
scene:
  type: ladder
  parties: [{spoke1: spoke1 203.0.113.2}, {hub: hub 198.51.100.2}, {spoke2: spoke2 192.0.2.2}]
  from: "wan-dmvpn-spoke-shortcuts, nhrpd debug logs on all three and charon.log on spoke1 (Task 2)"
simulate:
  - caption: The hub sees pc2's ping turn around on gre1 and sends spoke1 a hint, a Traffic Indication (NHRP type 8). spoke1 logs "about packet to 10.3.0.10, trying shortcut".
    send:
      - {from: hub, to: spoke1, label: "hint: Traffic Indication", time: "09:46:19.680"}
  - caption: spoke1 asks its Next Hop Server, the hub, who owns 10.3.0.10. The hub doesn't know, so it passes the Resolution Request on to spoke2.
    send:
      - {from: spoke1, to: hub, label: "who has 10.3.0.10? (Resolution Req)", time: "09:46:19.681"}
      - {from: hub, to: spoke2, label: "Resolution Request (forwarded)", time: "09:46:19.681"}
  - caption: spoke2 answers. Its log says it sends the Resolution Reply to 198.51.100.2, the hub, not to spoke1.
    send:
      - {from: spoke2, to: hub, label: "10.3.0.0/24 at 192.0.2.2 (Reply)", time: "09:46:19.682"}
    mark: {spoke2: {text: "reply sent to hub", tone: info}}
  - caption: The hub forwards the reply. spoke1 logs the shortcut, 10.3.0.10/24 at 10.255.0.3, NBMA 192.0.2.2, holding time 7200 s, and installs the NHRP route.
    send:
      - {from: hub, to: spoke1, label: "Resolution Reply (forwarded)", time: "09:46:19.682"}
    mark: {spoke1: {text: "route 10.3.0.0/24", tone: ok}}
  - caption: The next packet for pc3 takes the shortcut, to a peer with no IPsec SA yet, and charon builds one straight between the spokes. charon logs whole seconds.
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

`spoke1` turned the hub's indication into a Resolution Request. The hub forwarded it to `spoke2`. `spoke2` replied with the prefix from its own routing table, `10.3.0.0/24`, and the hub passed the reply on. `spoke1` installed that as an NHRP route, more specific than the BGP summary. So traceroute now shows three hops: the hub's `10.255.0.1` is gone, and `10.255.0.3` comes straight after `spoke1`. The NHRP cache has a `dynamic` entry for `10.255.0.3` at `192.0.2.2`, learned from the reply rather than from registration.

`swanctl --list-sas` on `spoke1` shows the IKE SA to `192.0.2.2`. Both spokes may start an exchange at nearly the same moment. Then you may see two IKE SAs to `192.0.2.2`, one started by each side (`_i*` marks the one `spoke1` started). Both carry traffic, often one in each direction, and both can stay up for minutes. The profile's `unique = replace` didn't remove either in this lab's test run. Either way the path is direct.

This is the design's payoff:

- the hub stays the directory and the default path;
- branches build direct encrypted paths only where traffic flows;
- the other spokes need no change when a branch is added.

<details class="deeper"><summary>Going deeper: what the Resolution Reply carries, and why a whole prefix</summary>

`draft-detienne-dmvpn` (§4.7) spells out the reply the egress spoke sends. Its common header keeps the requester's addresses (source NBMA `203.0.113.2`, source protocol `10.255.0.2`) and the address being resolved (`10.3.0.10`). The answer itself sits in a Client Information Entry (CIE): a prefix length, the egress spoke's NBMA address (`192.0.2.2`) and its overlay address (`10.255.0.3`). The CIE also carries a holding time (RFC 2332 §5.2.0.1), which is how long the requester may keep the entry.

The draft says the reply contains "the entire prefix" the egress found for the destination, not just the host. That's why `spoke1` gets `10.3.0.0/24` and every host in that branch LAN uses the one shortcut. The reply may travel directly or via the hub; in this lab's run it went via the hub, and the spoke-to-spoke SA was built a moment later, when traffic took the shortcut.

The Traffic Indication that started it all (§5.1 of the draft) has no request/reply pair and no CIE. It names the hub as sender and the destination address of the packet that turned around, and it carries the contents of that packet. It is a hint. FRR's `nhrpd` acts on it only when the interface has `ip nhrp shortcut` (`nhrp_handle_traffic_ind` in `nhrpd/nhrp_peer.c`). That is why `spoke1` ignored it until then.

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
    why: "spoke2 owns the destination and answers; in this lab's run the hub forwarded that reply to spoke1. The spoke-to-spoke SA came after, with the first direct packet."
  - text: "spoke2, directly to spoke1's Internet address over a new IPsec SA"
    why: "The reply may go direct, but in this lab's run nhrpd sent it to the hub, and the IPsec SA between the spokes was built only when traffic took the shortcut."
  - text: "isp, which knows every public address"
    why: "isp only routes public addresses; it knows nothing about the overlay or NHRP."
```

> **Think about it:** a spoke behind a carrier-grade Network Address Translation (NAT) can register with the hub, but can another spoke reach it directly? What does the NHRP NAT extension in the debug log try to solve?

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

- [RFC 2332 §5.2.0.1, §5.2.1, §5.2.2](https://www.rfc-editor.org/rfc/rfc2332#section-5.2.1): CIE holding time, Resolution Request and Reply. Traffic Indication (NHRP packet type 8) is not in RFC 2332
- [FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html): `ip nhrp redirect`, `ip nhrp shortcut`, `nhrp nflog-group` and the netfilter rule
- [draft-detienne-dmvpn-01 §4.7, §5.1](https://datatracker.ietf.org/doc/draft-detienne-dmvpn/): Resolution Reply contents (whole prefix, CIE), Traffic Indication format (Going deeper, Concepts)
- [Cisco, Configure BGP over DMVPN Phase 3](https://www.cisco.com/c/en/us/support/docs/security/dynamic-multipoint-vpn-dmvpn/222585-configure-bgp-over-dmvpn-phase-3.html): the "Phase 3" name, `ip nhrp redirect` on the hub and `ip nhrp shortcut` on spokes (Scenario)
- [FRR source, zebra/zebra_rib.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_rib.c): default distances, iBGP 200 (quiz)
- [FRR zebra documentation, Administrative Distance](https://docs.frrouting.org/en/latest/zebra.html): default distances NHRP 10, eBGP 20, iBGP 200 (quiz)
- [FRR source, nhrpd/nhrp_peer.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c): `nhrp_handle_traffic_ind` starts a shortcut only with `ip nhrp shortcut` (Going deeper)
