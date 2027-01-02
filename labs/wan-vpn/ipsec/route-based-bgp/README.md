# A route-based tunnel with BGP over it

## Introduction

**What this lab builds.** The Internet Protocol security (IPsec) tunnel of `wan-ipsec-site-to-site` is
policy-based: a list of address pairs decides what is encrypted, so every new subnet means new entries on both
gateways. A **route-based** tunnel is an interface instead. Anything the routing table sends into it is
encrypted, so a routing protocol such as the Border Gateway Protocol (BGP) can run across it and keep the
routes up to date by itself.

**Where it came from.** The module's first lesson, `wan-primer`, and the reading `wan-reading-ipsec-ike` tell
how Virtual Private Networks (VPNs) and IPsec came about. The route-based idea grew out of a conflict between
IPsec's tunnel mode and routing, which "How the two designs grew apart" below explains. J. Touch, L. Eggert and Y. Wang described the conflict between tunnel mode and routing in a draft first shown at a standards meeting in Adelaide in March 2000. Their text came out in September 2004 as an informational document, not a standard ([Request for Comments (RFC) 3884 §1.2](https://www.rfc-editor.org/rfc/rfc3884.html#section-1.2)).

**Where it's used today.** Cloud providers build their VPNs this way. Google Cloud's High Availability (HA) VPN, for example,
supports only dynamic routing with BGP
([Google Cloud](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview)).

**Where this lab fits.** This is the second of four labs in the IPsec series of the Wide Area Network (WAN) and VPNs module. It
replaces the policy-based tunnel of `site-to-site` on the same two sites, `hq` and `branch`, and runs BGP over
it. The next labs keep this tunnel: `nat-traversal` adds a home office beside it, and `rekey-dpd` keeps it
healthy.

## Before you start

- `wan-ipsec-site-to-site`: the policy-based tunnel this lab replaces, with its traffic selectors, Internet Key Exchange (IKE) and child security associations, and the strongSwan configuration file.
- `bgp-ebgp-fundamentals-fsm-session`: how an External Border Gateway Protocol (eBGP) session comes up, from the first connection to the Established state.

## Scenario

The policy-based Internet Protocol Security (IPsec) tunnel from `wan-ipsec-site-to-site` works. But every new subnet means new traffic selectors on both gateways. In this lab you replace it with a **route-based** tunnel: an interface, `ipsec0`. Anything routed into it gets encrypted. Then you run the Border Gateway Protocol (BGP) across it, so `hq` and `branch` learn each other's Local Area Networks (LANs) by themselves. The two gateways sit in different networks, so the session is eBGP.

| Node | LAN | Public address | Tunnel address (`ipsec0`) | BGP Autonomous System (AS) |
|---|---|---|---|---|
| `hq` | `10.1.0.0/24` | `198.51.100.2` | `169.254.12.1/30` | 65001 |
| `branch` | `10.2.0.0/24` | `203.0.113.2` | `169.254.12.2/30` | 65002 |

## Concepts for this lab

### Policy-based versus route-based

In a **policy-based** Virtual Private Network (VPN), the decision to encrypt lives in the IPsec policy table, next to routing. In a **route-based** VPN the routing table makes the decision. There is a tunnel interface, and a route that points into it is all it takes for traffic to be protected.

| | Policy-based | Route-based |
|---|---|---|
| What selects traffic | traffic selectors in IPsec policies | routes pointing into a tunnel interface |
| New subnet at a site | new selectors on both sides | a new route (or a routing protocol does it) |
| Routing protocols over it | no: there is no interface to peer on | yes: BGP, Open Shortest Path First (OSPF) or Bidirectional Forwarding Detection (BFD) run on the interface |
| Typical names | crypto map VPN (Cisco's term) | Virtual Tunnel Interface (VTI), XFRM (transform) interface, `st0` |

The trick that makes route-based work is simple. Negotiate the widest traffic selectors (`0.0.0.0/0` to `0.0.0.0/0`, "anything"). Then let the routing table decide what actually goes in.

### How the two designs grew apart

The original IPsec architecture never said whether a tunnel should appear in the routing table. Some products treated it as an interface, others as a firewall-like rule that routing couldn't see. The second kind causes a problem. A router picks a next hop and an outgoing interface. If the tunnel is neither, a dynamic routing protocol has nothing to work with ([Request for Comments (RFC) 3884 §2.3](https://www.rfc-editor.org/rfc/rfc3884.html#section-2.3)).

The same document notes a second problem, which you may meet on any policy-based gateway. A host normally chooses its source address from the outgoing interface. With no interface for the tunnel, the host has nothing to base the choice on. The RFC notes that the IPsec specification doesn't define how a tunnel mode Security Association (SA) fits into source address selection. A packet meant for the private network can end up with the wrong source address ([RFC 3884 §2.4](https://www.rfc-editor.org/rfc/rfc3884.html#section-2.4)).

In the last lab strongSwan avoided this with an extra route that names the LAN address as the source.

**What route-based costs.** By our reasoning: with "anything" as the selector, IPsec no longer checks which addresses the peer may use. That job moves to your routing policy and packet filters, and forgetting it leaves a gap that a policy-based tunnel didn't have. The Security lens below returns to this. The wide selectors must also be acceptable to the peer. A gateway that insists on its own prefixes will narrow or refuse them.

### XFRM interfaces and the interface ID

If a child SA (the pair of SAs that carries user traffic) protects "anything", how does the kernel avoid encrypting *all* of `hq`'s traffic, including its Internet traffic? Linux ties the SA and its policies to an **interface ID** (`if_id`). An **XFRM interface** carries the same ID. The IPsec policies with `if_id 42` only apply to packets the routing table sent into the interface with `if_id 42`:

```mermaid
flowchart TD
  P["packet from pc1 to 10.2.0.10"] --> R{"routing table"}
  R -->|"10.2.0.0/24 via ipsec0"| X["ipsec0 (if_id 42)"]
  R -->|"default via eth2"| E["eth2, in the clear"]
  X --> S["policy 0/0 → 0/0, if_id 42<br/>ESP to 203.0.113.2"]
  S --> E2["eth2, as ESP"]
```

`ipsec0` itself is just a name with a counter. It has no link-layer header (`link/none`, `NOARP`). It is bound to `eth2`, the physical interface the encrypted packets leave on. The older way to build the same thing is a VTI, which marks packets with a firewall mark instead of an interface ID. XFRM interfaces are the newer Linux design and don't need marks.

**Why Linux has two.** The VTI came first. It gave policies an interface, but each one needs its tunnel endpoints configured, carries only one of IPv4 and IPv6, and must have a mark that matches the one on the policies. XFRM interfaces were added later without those limits. Their promise is stated in the first lines of the change: packets routed through such an interface "are guaranteed to be IPsec transformed or dropped" ([kernel commit f203b76d](https://github.com/torvalds/linux/commit/f203b76d78092faf248db3f851840fbecf80b40e)).

<details class="deeper"><summary>Going deeper: who wrote the two Linux interfaces</summary>

Saurabh Mohan (a vyatta.com address in the file header) wrote the VTI driver in 2012 ([ip_vti.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/ip_vti.c)). In 2018 Steffen Klassert of secunet, with Lorenzo Colitti and Benedict Wong of Google, added XFRM interfaces ([kernel commit f203b76d](https://github.com/torvalds/linux/commit/f203b76d78092faf248db3f851840fbecf80b40e)).

</details>

That promise is worth having. If the tunnel is down, traffic routed into the interface disappears instead of leaking onto the Internet in the clear. The reverse is worth remembering too: the promise covers only what routing sends *into* the interface. In this lab, if the route is withdrawn, the same packets follow the default route instead, unencrypted.

The choice of interface is private to each gateway. Nothing extra goes on the wire, so one end can be route-based with XFRM and the other can use something else entirely ([strongSwan, route-based VPNs](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html)).

<details class="deeper"><summary>Going deeper: what the kernel does with if_id, in both directions</summary>

An XFRM interface is a thin layer on top of the same policy and SA databases the policy-based lab used. The interface ID is just one more field to match on.

**Outbound.** The routing table sends a packet into `ipsec0`. The interface's transmit function runs the normal policy lookup, but only policies whose `if_id` equals 42 can match. The match finds the `0/0 → 0/0` policy, its template finds the SA, and the packet is encrypted. The resulting Encapsulating Security Payload (ESP) packet is routed again with the outer destination `203.0.113.2`, which leaves `eth2`. A packet routed straight to `eth2` is looked up with `if_id` 0, meets no policy and goes out in the clear.

**Inbound.** An ESP packet arrives on `eth2`. The Security Parameter Index (SPI) finds the SA. The SA carries `if_id 42`, so after decryption the kernel hands the inner packet to `ipsec0`: it sets the packet's device to the XFRM interface, in `xfrm_interface_core.c`. From then on the packet counts as received on `ipsec0`. Inbound firewall rules for `ipsec0` match it, as the strongSwan documentation notes.

**Three ways to build a route-based tunnel on Linux:**

| Design | How SAs are tied to the interface | Notes |
|---|---|---|
| XFRM interface (`type xfrm`, kernel 4.19+) | `if_id` on SA and policies | no marks and no fixed tunnel endpoints; can be moved into another network namespace |
| VTI (`type vti`) | firewall mark: only packets marked to match the policies are tunneled | the older design; tunnel mode only, fixed endpoints; strongSwan recommends `disable_policy` on the interface |
| Generic Routing Encapsulation (GRE) over IPsec | a transport-mode SA (it protects what follows the IP header, not the header itself) for protocol 47 between the two public addresses | adds a GRE header of at least 4 bytes, but carries multicast and other protocols; Dynamic Multipoint VPN (DMVPN) uses it (`wan-dmvpn-ipsec-protection`) |

Juniper's Junos Operating System (OS) calls the same idea a secure tunnel interface, `st0` ([Juniper](https://networkingdocs.hpe.com/documentation/us/en/software/junos/vpn-ipsec/topics/topic-map/security-route-based-ipsec-vpns.html)).

</details>

### Why routing protocols need an interface

A routing protocol needs three things: a neighbor it can send packets to, an address to put as a next hop, and a way to say "this prefix is reachable that way". With a policy-based VPN there is no "that way", only a rule. With `ipsec0` the next hop is `169.254.12.2` on `ipsec0`, like any point-to-point link. The `169.254.0.0/16` link-local range is a common choice for tunnel inside addresses, because routers must not forward it (Request for Comments (RFC) 3927 §7).

An interface also gives you one place to set the largest packet size. strongSwan's documentation counts that as an advantage: the gateway can fragment packets before they are encrypted when the usual size discovery between hosts isn't working. You can also capture there and see the traffic before encryption, which is awkward with a policy-based tunnel.

### eBGP in one paragraph

BGP runs over a Transmission Control Protocol (TCP) session on port 179. Each side tells the other which prefixes it can reach (`network 10.1.0.0/24`). Each received route has a next hop, here the peer's tunnel address. The two gateways are in different Autonomous Systems (AS 65001 and 65002), so the session is eBGP.

FRRouting (FRR), with the traditional defaults this lab uses, refuses to send or accept eBGP routes without an explicit policy (RFC 8212). `no bgp ebgp-requires-policy` turns that safety off for this two-router lab. `bgp-ebgp-fundamentals-import-rfc8212-frr` shows the proper way.

Why would a router refuse by default? In the Internet's early days, sending and accepting every route helped networks reach each other. As the Internet became more interconnected, one careless neighbor could do real damage. RFC 8212 turns the default around, so that forgetting the policy means no routes instead of all of them ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)). RFC 8212, which made rejecting routes without a policy the default for eBGP, was published in July 2017 ([RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html)).

The cost, by our reasoning, is a session that comes up and carries nothing until a policy exists. Not every router follows it. Nokia's Service Router Operating System (SR OS), for example, accepts and advertises everything by default in its classic command line, for backward compatibility ([Nokia](https://documentation.nokia.com/acg/23-7-2/books/classic-cli-part-i/c224-ebgp-def-reject-policy.html)).

## Part 1: swap the policy for an interface

In this Part the tunnel stops being a policy and becomes an interface, `ipsec0`. Before you build it, step through how `hq`'s routing table now decides what gets encrypted:

```show
title: One routing decision, two outcomes
text: Simulated. On hq the routing table picks ipsec0 or eth2; only what enters ipsec0 meets the if_id 42 policy.
start:
  ports:
    hq:eth2: {text: "if_id 42 → ESP", tone: info}
simulate:
  - caption: pc1 sends to pc2. hq's route for 10.2.0.0/24 points into ipsec0, whose interface ID is 42, so the packet meets the if_id 42 policy and leaves eth2 as ESP.
    send:
      - {path: [pc1, hq], label: "to 10.2.0.10", color: "#e8590c"}
      - {path: [hq, isp, branch], label: "ESP (if_id 42)", color: "#2b8a3e", at: 0.8, pdu: {proto: "ESP (tunnel mode)", Src address: "198.51.100.2", Dst address: "203.0.113.2", SA if id: "42 (ipsec0)", Inner: "10.1.0.10 → 10.2.0.10"}}
      - {path: [branch, pc2], label: "to 10.2.0.10", color: "#e8590c", at: 2.2}
  - caption: hq pings 192.0.2.2 on the Internet. That matches the default route via eth2, never enters ipsec0, and goes out in the clear, even though the SA's selectors say 0.0.0.0/0.
    send:
      - {path: [hq, isp], label: "ICMP to 192.0.2.2", color: "#e8590c"}
```

```show
title: One routing decision, three lookups
text: The tables behind the card above, as hq prints them once Part 2's BGP route is in.
simplifies: Connected routes, the in and fwd policies and the socket policies are left out.
scene:
  type: table
  refs: {"hq: routes": {dev: "hq: interfaces"}, "hq: interfaces": {policy: "hq: IPsec policy (ip xfrm)"}}
  from: "wan-ipsec-route-based-bgp on hq: show ip route, Task 1's ip link add, ip xfrm policy"
tables:
  "hq: routes":
    columns: [prefix, via, dev]
    rows:
      - [10.2.0.0/24, 169.254.12.2, ipsec0]
      - [0.0.0.0/0, 198.51.100.1, eth2]
  "hq: interfaces":
    columns: [dev, tunnel id (if_id), policy]
    rows:
      - [ipsec0, 42, out]
      - [eth2, none, none]
  "hq: IPsec policy (ip xfrm)":
    columns: [direction, selector, tunnel id, SA]
    rows:
      - [out, 0.0.0.0/0 → 0.0.0.0/0, 0x2a, spi 0xc8eee95a]
simulate:
  - caption: pc1's packet to 10.2.0.10 matches the BGP route, via 169.254.12.2 on ipsec0.
    mark: {"hq: routes": {10.2.0.0/24: info}}
  - caption: ipsec0 is the tunnel interface (an XFRM interface) made with interface ID (if_id) 42, so the lookup sees only policies with if_id 0x2a, which is 42.
    mark: {"hq: interfaces": {ipsec0: info}}
  - caption: The 0/0 policy matches, and its template names the SA to encrypt with, SPI 0xc8eee95a. The packet leaves eth2 as ESP to 203.0.113.2.
    mark: {"hq: IPsec policy (ip xfrm)": {out: ok}}
  - caption: hq's own ping to 192.0.2.2 matches only the default route, out of eth2. eth2 has no if_id, so no policy applies and it goes in the clear.
    mark: {"hq: routes": {10.2.0.0/24: null, 0.0.0.0/0: warn}, "hq: interfaces": {ipsec0: null, eth2: warn}, "hq: IPsec policy (ip xfrm)": {out: null}}
```

**Predict.** The new child SA's traffic selectors are `0.0.0.0/0` on both sides. Once Task 1 is done, but before any routes point into `ipsec0`, can `pc1` reach `pc2`? Can `hq` reach `169.254.12.2`?

**Task 1.** On `hq`, remove the policy-based connection, create `ipsec0` with interface ID 42, and load a connection bound to that ID. `swanctl --load-all` unloads a connection whose file is gone; `--terminate` closes the SAs it built.

```bash on:hq
rm -f /etc/swanctl/conf.d/branch.conf
swanctl --terminate --ike branch
ip link add ipsec0 type xfrm dev eth2 if_id 42
ip addr add 169.254.12.1/30 dev ipsec0
ip link set ipsec0 up
cat > /etc/swanctl/conf.d/branch-vti.conf <<'CONF'
connections {
  branch-vti {
    version = 2
    local_addrs = 198.51.100.2
    remote_addrs = 203.0.113.2
    proposals = aes256gcm16-prfsha256-ecp256
    if_id_in = 42
    if_id_out = 42
    local {
      auth = psk
      id = hq.example.net
    }
    remote {
      auth = psk
      id = branch.example.net
    }
    children {
      any {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        esp_proposals = aes256gcm16-ecp256
        start_action = start
      }
    }
  }
}
CONF
swanctl --load-all
```

```vendors
ios-xe:
  cmd: |
    crypto ipsec profile ipsecprof
     set transform-set trans
     set ikev2-profile BRANCH
    interface Tunnel0
     ip address 169.254.12.1 255.255.255.252
     tunnel source 198.51.100.2
     tunnel mode ipsec ipv4
     tunnel destination 203.0.113.2
     tunnel protection ipsec profile ipsecprof
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_conn_ike2vpn/configuration/xe-16-9/sec-flex-vpn-xe-16-9-book/sec-apx-ikev2-legacy.html
junos:
  cmd: |
    set interfaces st0 unit 0 family inet address 169.254.12.1/30
    set security ike policy IKE-POL pre-shared-key ascii-text "lab-only-psk-hq-branch"
    set security ike gateway gw-branch address 203.0.113.2
    set security ike gateway gw-branch external-interface ge-0/0/1.0
    set security ike gateway gw-branch ike-policy IKE-POL
    set security ike gateway gw-branch version v2-only
    set security ipsec vpn to-branch bind-interface st0.0
    set security ipsec vpn to-branch ike gateway gw-branch
    set security ipsec vpn to-branch ike ipsec-policy IPSEC-POL
    # plus the IKE and IPsec proposals and IPSEC-POL, as on the page
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/vpn-ipsec/topics/topic-map/security-vpns-for-ikev2.html
```

The pre-shared key in `secrets.conf` stays as it was. Do the mirror image on `branch`: delete `hq.conf`, terminate `hq`, create `ipsec0` with `169.254.12.2/30`, and write `hq-vti.conf` with the addresses and identities swapped:

```bash on:branch
rm -f /etc/swanctl/conf.d/hq.conf
swanctl --terminate --ike hq
ip link add ipsec0 type xfrm dev eth2 if_id 42
ip addr add 169.254.12.2/30 dev ipsec0
ip link set ipsec0 up
cat > /etc/swanctl/conf.d/hq-vti.conf <<'CONF'
connections {
  hq-vti {
    version = 2
    local_addrs = 203.0.113.2
    remote_addrs = 198.51.100.2
    proposals = aes256gcm16-prfsha256-ecp256
    if_id_in = 42
    if_id_out = 42
    local {
      auth = psk
      id = branch.example.net
    }
    remote {
      auth = psk
      id = hq.example.net
    }
    children {
      any {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        esp_proposals = aes256gcm16-ecp256
        start_action = start
      }
    }
  }
}
CONF
swanctl --load-all
```

`start_action = start` brings the tunnel up as soon as the connection loads, instead of waiting for a packet: a routing protocol needs the tunnel before it can send anything.

Our reasoning on the trade-off: a trap builds the tunnel only when it is needed, which suits many rarely used sites. Starting at once keeps keys and state in memory all the time, and in return the first user packet doesn't have to wait.

```bash on:hq
swanctl --list-sas
ip xfrm policy | head -5
ping -c2 -W1 169.254.12.2
```

```vendors
ios-xe:
  cmd: show crypto ipsec sa
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ipsec security-associations
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ipsec-security-associations.html
```

```text
  any: #4, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-256
    in  c01285a0 (-|0x0000002a),      0 bytes,     0 packets
    out c8eee95a (-|0x0000002a),      0 bytes,     0 packets
    local  0.0.0.0/0
    remote 0.0.0.0/0
src 0.0.0.0/0 dst 0.0.0.0/0
	dir out priority 399999
	tmpl src 198.51.100.2 dst 203.0.113.2
		proto esp spi 0xc8eee95a reqid 1 mode tunnel
	if_id 0x2a
```

### What happened

The child SA now shows `(-|0x0000002a)` after each Security Parameter Index (SPI). That means no firewall mark, and interface ID `0x2a`, which is 42. The policy carries `if_id 0x2a` too, so it only applies inside `ipsec0`. `hq` reaches `169.254.12.2` because that address is on the connected `/30` of `ipsec0`. `pc1` still can't reach `pc2`. The selectors allow everything, but no route sends `10.2.0.0/24` into `ipsec0`. Encryption is now purely a routing question.

```quiz
question: "The child SA's selectors are 0.0.0.0/0 to 0.0.0.0/0. Why isn't all of hq's Internet traffic encrypted?"
choices:
  - text: "The policies carry if_id 42, so they only apply to packets routed into ipsec0"
    correct: true
    why: "The interface ID ties the SA and policies to the XFRM interface; traffic leaving eth2 directly never meets them."
  - text: "strongSwan narrows 0.0.0.0/0 to the LAN prefixes during IKE_AUTH"
    why: "swanctl --list-sas still shows 0.0.0.0/0 on both sides; nothing narrowed them."
  - text: "The kernel never encrypts traffic hq sends itself"
    why: "hq's own pings to 169.254.12.2 go through ipsec0 and are encrypted; the router's own traffic is no exception."
```

## Part 2: BGP over the tunnel

With an interface and an address at each end, the tunnel can carry a routing protocol. Step through the eBGP session you build in this Part. All of it travels inside Encapsulating Security Payload (ESP) packets:

```show
title: BGP comes up inside the tunnel
text: Simulated. The TCP session and every BGP message travel inside ESP; isp sees none of them.
simulate:
  - caption: hq opens a TCP session on port 179 to 169.254.12.2. The SYN is routed into ipsec0 and leaves as ESP.
    send:
      - {path: [hq, isp, branch], label: "ESP(TCP SYN :179)", color: "#2b8a3e"}
  - caption: The two routers exchange OPEN messages with their AS numbers, then KEEPALIVEs, and the session is Established.
    send:
      - {path: [hq, isp, branch], label: "ESP(OPEN AS65001)", color: "#1c7ed6", pdu: {proto: "BGP OPEN (in ESP)", My AS: "65001", Hold time: "180 s", BGP ID: "10.1.0.1"}}
      - {path: [branch, isp, hq], label: "ESP(OPEN AS65002)", color: "#1c7ed6", at: 1.4, pdu: {proto: "BGP OPEN (in ESP)", My AS: "65002", Hold time: "180 s", BGP ID: "10.2.0.1"}}
  - caption: Each side sends an UPDATE for its LAN with itself, the tunnel address, as next hop. hq installs 10.2.0.0/24 via 169.254.12.2 on ipsec0.
    send:
      - {path: [branch, isp, hq], label: "ESP(UPDATE 10.2.0.0/24)", color: "#2b8a3e", pdu: {proto: "BGP UPDATE (in ESP)", NLRI: "10.2.0.0/24", Next hop: "169.254.12.2", AS path: "65002"}}
      - {path: [hq, isp, branch], label: "ESP(UPDATE 10.1.0.0/24)", color: "#2b8a3e", at: 1.4, pdu: {proto: "BGP UPDATE (in ESP)", NLRI: "10.1.0.0/24", Next hop: "169.254.12.1", AS path: "65001"}}
```

**Predict.** Once BGP is up, how many hops will a traceroute from `pc1` to `pc2` show, and which address will the middle one be?

**Task 2.** Configure eBGP between the tunnel addresses and advertise each LAN. On `hq`:

```on:hq
configure terminal
router bgp 65001
 bgp router-id 10.1.0.1
 no bgp ebgp-requires-policy
 neighbor 169.254.12.2 remote-as 65002
 neighbor 169.254.12.2 description branch, through ipsec0
 address-family ipv4 unicast
  network 10.1.0.0/24
 exit-address-family
end
```

On `branch`:

```on:branch
configure terminal
router bgp 65002
 bgp router-id 10.2.0.1
 no bgp ebgp-requires-policy
 neighbor 169.254.12.1 remote-as 65001
 neighbor 169.254.12.1 description hq, through ipsec0
 address-family ipv4 unicast
  network 10.2.0.0/24
 exit-address-family
end
```

```on:hq
show bgp summary
show ip route
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.12.2    4      65002         5         5        2    0    0 00:00:15            1        2 branch, through

B>* 10.2.0.0/24 [20/0] via 169.254.12.2, ipsec0, weight 1, 00:00:14
C>* 169.254.12.0/30 is directly connected, ipsec0, weight 1, 00:00:17
S>* 0.0.0.0/0 [1/0] via 198.51.100.1, eth2, weight 1, 00:00:18
```

Trace the path from `pc1`, and capture on `hq:eth2` with the **BGP** preset. Nothing appears, because BGP is inside ESP. Switch the filter to `esp`, and the session's packets show up as opaque ESP.

```bash on:pc1
traceroute -n -q1 -w1 10.2.0.10
```

```text
 1  10.1.0.1  0.157 ms
 2  169.254.12.2  0.070 ms
 3  10.2.0.10  0.154 ms
```

```show
title: The tunnel on the wire
text: Live. ESP between hq and branch on hq–isp; BGP KEEPALIVEs and pings both look the same from here.
live: {link: "hq:eth2", filter: "esp", label: "ESP", color: "#2b8a3e"}
```

### What happened

BGP learned `10.2.0.0/24` with next hop `169.254.12.2`, which is on `ipsec0`. So the route points into the tunnel, and the if_id 42 policy encrypts everything that follows it. Traceroute now shows the tunnel as one hop, `169.254.12.2`. From the overlay's point of view, the whole Internet in between is a single link. Add a subnet at the branch tomorrow, and it reaches headquarters (HQ) with one `network` line and no change to IPsec at all.

Cloud VPN gateways follow the same model. Microsoft's documentation, for example, describes route-based VPN as any-to-any selectors with routing tables directing traffic to tunnels, and Azure offers route-based gateways ([Microsoft](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-connect-multiple-policybased-rm-ps)).

<details class="deeper"><summary>Going deeper: why eBGP works over the tunnel unchanged</summary>

Three eBGP rules each depend on the peer being "directly connected", and `ipsec0` satisfies all of them:

- **Time to live (TTL) 1.** FRR's default eBGP TTL is 1 (`BGP_DEFAULT_TTL` in `bgpd/bgpd.h`) unless `ebgp-multihop` is set. Inside the tunnel `branch` is one hop away, so the inner TTL is enough. The outer IP header in front of ESP has its own TTL, set fresh by `hq`; `isp` decrements it without touching the inner packet.
- **Connected check.** In FRR an eBGP session to a peer that isn't directly connected doesn't establish unless `ebgp-multihop` (or a connected-check override) is set. `169.254.12.2` is on `ipsec0`'s `/30`, so it is directly connected.
- **Next hop.** On eBGP a router normally puts the address it uses for the session in `NEXT_HOP` (RFC 4271 §5.1.3), here `169.254.12.2`. The receiver resolves it through the connected route on `ipsec0`, which is what steers the traffic into the tunnel.

**Timers.** Each side proposes a hold time in its Open message, and each uses the smaller of its own and the peer's (RFC 4271 §4.2). A reasonable keepalive interval is a third of it (§4.4). FRR's defaults are 180 s hold and 60 s keepalive (`bgpd/bgpd.h`).

Over a tunnel that is a long time to black-hole traffic. So production designs add BFD on the tunnel interface, or lower the BGP timers. BFD was created for this case: routing protocols' own hellos take a second at best, and some links give no hardware signal when the far end fails ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). They do this alongside the Internet Key Exchange (IKE) protocol's own liveness check.

**Cloud gateways** follow the same pattern. An Amazon Web Services (AWS) Site-to-Site VPN connection, for example, always has two tunnels, each to a different public address, for redundancy. `169.254.0.0/16` is the IPv4 link-local block. Routers must not forward packets with a link-local source or destination (RFC 3927 §2.1, §7). That suits addresses that only exist inside a tunnel. AWS takes the inside addresses of its IPv4 tunnels from this block as well ([AWS, tunnel configuration](https://docs.aws.amazon.com/vpn/latest/s2svpn/tunnel-configure.html)).

</details>

> **Think about it:** BGP's default hold time is 180 seconds. If the tunnel silently dies, how long can `hq` keep sending traffic into a dead `ipsec0`? What could detect it faster? (`wan-ipsec-rekey-dpd` looks at the IPsec side.)

```quiz
question: "Branch adds a new LAN, 10.20.0.0/24, and a network statement for it. What must change on hq?"
choices:
  - text: "A new child SA with selectors for 10.20.0.0/24"
    why: "That's the policy-based way. Here the selectors already cover everything and routing decides."
  - text: "Nothing: BGP brings the route, and the route points into ipsec0"
    correct: true
    why: "The new prefix arrives with next hop 169.254.12.2 on ipsec0, and the existing SA protects whatever enters ipsec0."
  - text: "A static route for 10.20.0.0/24 via 203.0.113.2"
    why: "That would send it in the clear over the Internet, where isp drops private destinations anyway."
```
```quiz
question: "You capture on hq–isp with the BGP preset (tcp port 179) and see nothing, though the session is Established. Why?"
choices:
  - text: "BGP runs over ipsec0, so its packets cross isp inside ESP"
    correct: true
    why: "On the Internet link everything is ESP; the TCP port is inside the encrypted part."
  - text: "BGP keepalives are only sent when routes change"
    why: "Keepalives are sent periodically (every 60 seconds by default) regardless of updates."
  - text: "The capture can't see traffic from the router itself"
    why: "Capture sees every packet on the link, including ones the router sends; they are just encrypted."
```

## Summary

- In a policy-based VPN the IPsec policy table decides what gets encrypted. In a route-based VPN the routing table decides, by pointing a route into a tunnel interface.
- The child SA uses the widest selectors, 0.0.0.0/0 to 0.0.0.0/0. The interface ID keeps it from encrypting everything: its policies apply only to packets routed into the interface with the same ID.
- You replaced the policy-based tunnel with the XFRM interface ipsec0 and interface ID 42. The gateways could then reach each other's tunnel address, but the LANs could not talk until a route pointed into the tunnel.
- A routing protocol needs a neighbor, a next hop and a way to say where a prefix is reachable. An interface with an address gives it all three.
- You ran eBGP between the tunnel addresses and saw 10.2.0.0/24 arrive with next hop 169.254.12.2 on ipsec0. A capture on the Internet link shows only ESP.
- A new subnet at a site now needs one network line in BGP and no change to IPsec.
- Packets routed into an XFRM interface are transformed or dropped. If the route itself is withdrawn, the same packets follow the default route unencrypted.
- With selectors this wide, IPsec no longer limits which addresses the peer may use. Routing policy and packet filters have to do that.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route-based VPN | A VPN in which a route into a tunnel interface decides what is encrypted | Policy-based versus route-based |
| XFRM interface | The newer Linux tunnel interface, tied to its SAs by an interface ID | XFRM interfaces and the interface ID |
| Interface ID (if_id) | The number that the interface, the SA and its policies share | XFRM interfaces and the interface ID |
| Virtual Tunnel Interface (VTI) | The older Linux design, which uses a firewall mark instead of an interface ID | XFRM interfaces and the interface ID |
| Source address selection | How a host picks its own address for a packet, normally from the outgoing interface | How the two designs grew apart |
| Link-local range | 169.254.0.0/16, addresses that routers must not forward, often used inside tunnels | Why routing protocols need an interface |
| Next hop | The address a route points to, here the peer's tunnel address | eBGP in one paragraph |
| Default eBGP policy | The RFC 8212 rule that no eBGP routes are sent or accepted without an explicit policy | eBGP in one paragraph |
| Hold time | How long BGP waits without hearing from the peer; each side uses the smaller of the two proposed values | Part 2: BGP over the tunnel |

## Verify

```console
labctl check wan-ipsec-route-based-bgp
```

## Security lens

- Selectors of `0.0.0.0/0` mean the peer can send *any* source address through the tunnel. In a policy-based VPN the selectors filtered that; here, routing and the `in` checks no longer do. Real gateways add an inbound filter on the tunnel interface, or unicast Reverse Path Forwarding (uRPF), so the branch can't send packets claiming HQ addresses.
- BGP over the tunnel trusts whatever the peer advertises. A compromised branch could announce `0.0.0.0/0` or HQ's own prefixes and pull traffic into the tunnel. Import policy (prefix lists, maximum prefix) is the guard, the same as on any eBGP session.
- Notice it: `show bgp ipv4 unicast neighbors 169.254.12.2 received-routes` (with soft reconfiguration) or `show bgp summary` prefix counts that jump.

## Further consideration

1. The tunnel's Maximum Transmission Unit (MTU) is still 1500 bytes, but ESP adds about 55 bytes (the byte count is in `wan-ipsec-site-to-site`). What happens to a full-size TCP segment from `pc1`, and what are the two usual fixes?
2. Why does the route-based design need `start_action = start`, while the policy-based tunnel was fine with `trap`?
3. A compromised branch could announce `0.0.0.0/0` or HQ's own prefixes over the tunnel. What import policy would you write on `hq`, and what would it still let through?

## Reference

- [strongSwan: route-based VPNs](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html): XFRM interfaces (kernel 4.19+, no endpoints, network namespaces), VTIs, their marks and `disable_policy`, and `if_id_in`/`if_id_out`
- [RFC 7296 §2.9](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.9): traffic selector negotiation
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): default eBGP route propagation behavior without policies
- [RFC 4271 §4.2, §4.4, §5.1.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): BGP OPEN hold time, keepalive at a third of the hold time, and eBGP NEXT_HOP
- [RFC 3927 §2.1, §7](https://www.rfc-editor.org/rfc/rfc3927.html#section-7): IPv4 link-local addresses (169.254.0.0/16) and the no-forwarding rule
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor remote-as`, `network`, `bgp ebgp-requires-policy`
- [FRR source bgpd/bgpd.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `BGP_DEFAULT_TTL` 1, `BGP_DEFAULT_HOLDTIME` 180, `BGP_DEFAULT_KEEPALIVE` 60
- [Linux net/xfrm/xfrm_interface_core.c](https://github.com/torvalds/linux/blob/v6.8/net/xfrm/xfrm_interface_core.c): decrypted packets handed to the XFRM interface
- [AWS Site-to-Site VPN: tunnel options](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html): two tunnels per connection
- [Linux net/ipv4/ip_vti.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/ip_vti.c): `vti_state_check()` accepts only tunnel-mode SAs
- J. Touch, L. Eggert and Y. Wang, [RFC 3884 §2.3 and §2.4](https://www.rfc-editor.org/rfc/rfc3884.html#section-2.3), "Use of IPsec Transport Mode for Dynamic Routing", September 2004 (informational): why tunnel mode conflicts with routing and with source address selection; the draft's history (§1.2) (Introduction)
- Saurabh Mohan, author note in ip_vti.c (above), 2012; Steffen Klassert and others, [Linux commit f203b76d](https://github.com/torvalds/linux/commit/f203b76d78092faf248db3f851840fbecf80b40e), June 2018: XFRM interfaces and the "transformed or dropped" guarantee
- [RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1), July 2017: why eBGP should reject by default; [Nokia SR OS: EBGP default reject policy](https://documentation.nokia.com/acg/23-7-2/books/classic-cli-part-i/c224-ebgp-def-reject-policy.html): a router whose classic command line doesn't
- [AWS Site-to-Site VPN: tunnel configuration](https://docs.aws.amazon.com/vpn/latest/s2svpn/tunnel-configure.html): inside tunnel addresses from 169.254.0.0/16
- [RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1): what a transport-mode SA protects
- [RFC 2784 §2.1](https://www.rfc-editor.org/rfc/rfc2784.html#section-2.1): the GRE header
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): why BFD was created
- [Juniper: route-based IPsec VPNs](https://networkingdocs.hpe.com/documentation/us/en/software/junos/vpn-ipsec/topics/topic-map/security-route-based-ipsec-vpns.html): secure tunnel interface st0
- [Microsoft: policy-based and route-based VPN gateways in Azure](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-connect-multiple-policybased-rm-ps): prefix pairs versus any-to-any selectors
- Google Cloud, [Cloud VPN overview](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview): HA VPN supports only dynamic routing (BGP) (Introduction)
