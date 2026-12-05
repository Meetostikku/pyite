# Unnumbered fabric and fast failover

## Before you start

- `ai-cluster-fabrics`: leaf-spine topology, External Border Gateway Protocol (eBGP) underlays, and Equal-Cost Multi-Path (ECMP).
- `routing-bfd`: how Bidirectional Forwarding Detection (BFD) detects dead links faster than routing protocol timers.

## Scenario

Large Artificial Intelligence (AI) clusters contain thousands of leaf-to-spine cables. Assigning a unique `/31` Internet Protocol version 4 (IPv4) subnet to every cable creates a huge addressing plan where one typo breaks peering, and waiting for Border Gateway Protocol (BGP)'s default hold timer after a cable or optic fails stalls every Graphics Processing Unit (GPU) in a collective for minutes.

In this fabric, none of the four leaf-to-spine links have IPv4 addresses at all — they run **BGP unnumbered** over Internet Protocol version 6 (IPv6) link-local addresses. Right now `spine1`, `spine2` and `leaf2` are peering unnumbered, and both spines already have BFD enabled, while `leaf1` has no BGP neighbors yet and neither leaf runs BFD. Your job is to bring up `leaf1`'s unnumbered sessions, attach sub-second BFD to both leaves, and run a live link-failure drill.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `spine1` | Spine 1 (Autonomous System (AS) 65100) | `10.255.0.101/32` | eth1 unnumbered → `leaf1`; eth2 unnumbered → `leaf2` |
| `spine2` | Spine 2 (AS 65100) | `10.255.0.102/32` | eth1 unnumbered → `leaf1`; eth2 unnumbered → `leaf2` |
| `leaf1` | Rail 0 leaf (AS 65001) | `10.255.0.1/32` | eth1 unnumbered → `spine1`; eth2 unnumbered → `spine2`; eth3 `192.168.1.1/24` → `gpu1` |
| `leaf2` | Rail 1 leaf (AS 65002) | `10.255.0.2/32` | eth1 unnumbered → `spine1`; eth2 unnumbered → `spine2`; eth3 `192.168.2.1/24` → `gpu2` |
| `gpu1` | GPU server 1 (host) | — | eth1 `192.168.1.10/24` → `leaf1` |
| `gpu2` | GPU server 2 (host) | — | eth1 `192.168.2.10/24` → `leaf2` |

## Concepts for this lab

**BGP unnumbered: IPv6 link-local discovery + RFC 8950.** Configuring unique `/31` subnets on 4,000 leaf-to-spine cables is error-prone and slows down switch replacement. BGP unnumbered eliminates link IPv4 addresses entirely by combining two standards:

1. **IPv6 Neighbor Discovery (ND) Router Advertisements (RAs) (Request for Comments (RFC) 4861 §4.2):** Every IPv6-capable Ethernet interface automatically generates a unique link-local address from the `fe80::/10` block (RFC 4291 §2.5.6, configured as `/64` on the link) using its Media Access Control (MAC) address. Each router multicasts RAs to the all-nodes address (`ff02::1`) on its point-to-point fabric links. When `leaf1` receives `spine1`'s RA on `eth1`, FRRouting's `bgpd` learns `spine1`'s `fe80::` address automatically and opens a Transmission Control Protocol (TCP) port `179` BGP session scoped to `eth1` — no neighbor IP address appears anywhere in the configuration.
2. **Extended Next Hop Encoding (RFC 8950 §3, obsoleting RFC 5549):** Classic BGP requires an IPv4 prefix to carry a 4-byte IPv4 next hop. During the BGP Open handshake, both peers advertise **Capability Code 5** (Extended Next Hop Encoding) for IPv4 Unicast (Address Family Identifier (AFI) `1`, Subsequent Address Family Identifier (SAFI) `1`) with an IPv6 next hop (`Next Hop AFI=2`). `spine1` then sends an `UPDATE` carrying IPv4 Network Layer Reachability Information (NLRI) (`192.168.2.0/24`) inside `MP_REACH_NLRI` with its own `fe80::` link-local address as the next hop.

Tracing a live packet shows why IPv4 data traffic needs no link IPv4 addresses at all: `leaf1` installs `192.168.2.0/24` in the Linux Forwarding Information Base (FIB) with `spine1`'s `fe80::` address as its next hop. When an IPv4 packet from `gpu1` arrives, `leaf1` resolves that `fe80::` address to `spine1`'s MAC address via IPv6 Neighbor Discovery (Neighbor Solicitation and Neighbor Advertisement), writes `spine1`'s MAC into the Ethernet frame header, and transmits the IPv4 packet unchanged.

In `show` output, BGP unnumbered looks distinct from classic peering: `show bgp ipv4 unicast summary` lists peers by **interface name** (`eth1`, `eth2`) instead of IP address, and `show ip route 192.168.2.0/24` displays `fe80::` IPv6 link-local nexthops beneath an IPv4 prefix. Because `neighbor eth1 interface remote-as external` peers with whatever external AS is plugged into `eth1`, every leaf in a 1,000-switch cluster can share an identical fabric template.

```figure
type: header
title: Extended Next Hop Encoding capability, code 5 (RFC 8950 §3), one tuple for IPv4 unicast over an IPv6 next hop
fields:
  - {name: Capability Code, short: Code, bits: 8, value: 5, about: "5 means Extended Next Hop Encoding"}
  - {name: Capability Length, short: Length, bits: 8, value: 6, about: "6 bytes per tuple"}
  - {name: NLRI AFI, bits: 16, value: 1, about: "Routes being carried: 1 is IPv4"}
  - {name: NLRI SAFI, bits: 16, value: 1, about: "1 is unicast (16 bits here, unlike in MP-BGP attributes)"}
  - {name: Next Hop AFI, bits: 16, value: 2, highlight: true, about: "Next hops for those routes may be IPv6"}
```

**Fast failure detection with BFD (RFC 5880).** RFC 4271 §10 suggests a 90-second BGP hold timer, and FRRouting's traditional defaults use 180 seconds (with 60-second keepalives). Even though a local cable pull drops physical carrier immediately, indirect failures — a frozen control plane, a one-way optical fiber break, or a failed intermediate Layer 1/Layer 2 device — leave physical carrier up while silently blackholing every packet until the hold timer expires.

BFD (RFC 5880) runs a lightweight, protocol-independent liveness check in **asynchronous mode** over User Datagram Protocol (UDP) port `3784` (single-hop IPv6 sessions set Hop Limit to `255` per RFC 5881 §5 so off-link packets cannot spoof a peer):

- **Control packet fields and 4-state machine (RFC 5880 §4.1, §6.2):** Each BFD packet carries 32-bit `My Discriminator` and `Your Discriminator` values to identify the session, plus the sender's state: `AdminDown`, `Down`, `Init`, or `Up`. Both peers start in `Down`. When `leaf1` receives a `Down` packet from `spine1`, `leaf1` moves to `Init`; once a peer in `Down` or `Init` receives `Init` or `Up`, it transitions to `Up`.
- **Timer negotiation (RFC 5880 §6.8.3):** Each side advertises its Desired Min Transmit (TX) Interval and Required Min Receive (RX) Interval. The actual transmit interval is `max(local_tx, remote_rx)`. For example, if `leaf1` requests `100 ms` TX while a slower peer requires `250 ms` RX, `leaf1` transmits every `250 ms` so it never floods the slower box.
- **Detection time:** `detect-multiplier × negotiated_rx`. With `detect-multiplier 3` and `100 ms` intervals on both ends, missing three consecutive packets (`3 × 100 ms = 300 ms`) moves BFD from `Up` to `Down` (recording diagnostic `Control Detection Time Expired` in `show bfd peers`). `bfdd` immediately notifies `bgpd`, which tears down the BGP session and removes the dead spine from the FIB.

**Impact of failover on AI collectives.** Even with 300 ms BFD failover, losing a spine in a 2-spine fabric immediately cuts cross-rail capacity by `1 / 2` (50%) and shifts all active flows onto the surviving spine. Removing a nexthop also triggers ECMP rehashing, which can briefly reorder in-flight packets on affected flows. Because an all-reduce step waits at a barrier for its slowest flow, real AI clusters deploy wide spine planes (8, 16, or 32 spines) so a single spine failure removes only `1 / N` of bisection bandwidth (6.25% on a 16-spine fabric) instead of halving the cluster's speed.

<details class="deeper"><summary>Going deeper: BGP fast-external-fallover vs BFD</summary>

Most routers enable `bgp fast-external-fallover` by default, which tears down a directly connected eBGP session immediately if the interface loses physical link (carrier). That handles a local cable pull, but it cannot detect a silent forwarding failure where the optical laser stays up, or a failure behind an intermediate Layer 1/Layer 2 device. BFD validates live end-to-end forwarding every 100 ms regardless of link-layer state.

</details>

## Part 1 — Bringing up a BGP unnumbered fabric

### Zero link IP addresses, full IPv4 reachability

Inspect `leaf1`'s interfaces (`eth1` and `eth2`) and `leaf2`'s active unnumbered sessions:

```bash on:leaf1
ip -br addr show
```

```on:leaf2
show bgp ipv4 unicast summary
show ip route 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp summary
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
eos:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

On `leaf1`, `ip -br addr show` confirms that `eth1` and `eth2` carry **only** `fe80::` IPv6 link-local addresses — zero IPv4 addresses:

```text
lo               UNKNOWN        127.0.0.1/8 10.255.0.1/32 ::1/128
eth1@if9126      UP             fe80::a8c1:abff:fe90:c29f/64
eth2@if9132      UP             fe80::a8c1:abff:feb3:bd9d/64
eth3@if9130      UP             192.168.1.1/24 fe80::a8c1:abff:fe26:5abd/64
```

And on `leaf2`, `show bgp ipv4 unicast summary` lists peers by **interface name** (`eth1`, `eth2`) instead of IP address:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
eth1            4      65100         5         6        1    0    0 00:01:32            0        1 N/A
eth2            4      65100         5         6        1    0    0 00:01:32            0        1 N/A
```

```mermaid
sequenceDiagram
  participant L as leaf1 (AS 65001)
  participant S as spine1 (AS 65100)
  S->>L: IPv6 RA (src fe80::S1)
  L->>S: IPv6 RA (src fe80::L1)
  L->>S: BGP OPEN (RFC 8950 Extended Next Hop)
  S->>L: BGP OPEN (RFC 8950 Extended Next Hop)
  S->>L: UPDATE 192.168.2.0/24, NH fe80::S1
  L->>S: UPDATE 192.168.1.0/24, NH fe80::L1
```

```show
title: BGP unnumbered discovery and RFC 8950 route exchange
text: Simulated. IPv6 RAs discover each peer's link-local address; BGP then carries IPv4 over IPv6 next hops.
start:
  ports:
    leaf1:eth1: {text: "fe80:: only", tone: info}
    leaf1:eth2: {text: "fe80:: only", tone: info}
simulate:
  - caption: spine1 and spine2 send IPv6 Router Advertisements on eth1 and eth2, announcing their link-local addresses.
    send:
      - {from: spine1, to: leaf1, label: "IPv6 RA (fe80::)", color: "#1c7ed6"}
      - {from: spine2, to: leaf1, label: "IPv6 RA (fe80::)", color: "#1c7ed6"}
  - caption: leaf1 opens eBGP sessions over those link-local addresses and negotiates RFC 8950 Extended Next Hop.
    send:
      - {from: leaf1, to: spine1, label: "BGP OPEN · RFC 8950", color: "#2b8a3e"}
      - {from: leaf1, to: spine2, label: "BGP OPEN · RFC 8950", color: "#2b8a3e"}
    ports:
      leaf1:eth1: {text: "Established", tone: ok}
      leaf1:eth2: {text: "Established", tone: ok}
  - caption: Both spines advertise IPv4 prefix 192.168.2.0/24 with IPv6 link-local next hops; gpu1 can now reach gpu2.
    send:
      - {path: [gpu1, leaf1, spine1, leaf2, gpu2], label: "IPv4 over fe80:: NH", color: "#e8590c"}
```

**Predict:** Once `leaf1` brings up `neighbor eth1 interface remote-as external` and `neighbor eth2 interface remote-as external`, what address family will the **next hops** in `show ip route 192.168.2.0/24` belong to?

**Task 1.** On `leaf1`, configure BGP unnumbered peering on `eth1` and `eth2`, advertise `192.168.1.0/24`, and enable `maximum-paths 2`.

```on:leaf1
configure terminal
router bgp 65001
 neighbor eth1 interface remote-as external
 neighbor eth2 interface remote-as external
 address-family ipv4 unicast
  network 192.168.1.0/24
  maximum-paths 2
 exit-address-family
end
show bgp ipv4 unicast summary
show ip route 192.168.2.0/24
```

```vendors
eos:
  cmd: |
    router bgp 65001
     neighbor SPINES peer group
     neighbor SPINES remote-as 65100
     neighbor interface Ethernet1 peer-group SPINES
     address-family ipv4
      neighbor SPINES activate
      neighbor SPINES next-hop address-family ipv6 originate
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

`show ip route 192.168.2.0/24` on `leaf1` now prints:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:09 ago
  * fe80::a8c1:abff:fe2d:9d9f, via eth2, weight 1
  * fe80::a8c1:abff:feea:3cc2, via eth1, weight 1
```

Notice that an IPv4 prefix (`192.168.2.0/24`) has two active `*` **IPv6 link-local** (`fe80::`) next hops — one per spine interface (`via eth1`, `via eth2`) — with zero IPv4 addresses on either fabric link.

Verify end-to-end IPv4 reachability from `gpu1`:

```bash on:gpu1
ping -c3 -W1 192.168.2.10
```

### What happened

`leaf1` discovered `spine1` and `spine2` purely from their IPv6 Router Advertisements and established both eBGP sessions with zero IPv4 link addresses. `show ip route 192.168.2.0/24` on `leaf1` shows an IPv4 prefix installed in the FIB with two `fe80::` IPv6 link-local next hops (`via eth1` and `via eth2`) — RFC 8950 in action. When `gpu1` pings `192.168.2.10`, the Linux kernel resolves the IPv6 link-local neighbor's MAC address via IPv6 Neighbor Discovery and forwards the IPv4 packet unchanged.

> **Think about it:** Why did we still configure a `/32` IPv4 loopback (`10.255.0.1/32`) on every router even though every fabric link is unnumbered?

## Part 2 — Sub-second failure detection with BFD

### Cutting detection time from minutes to 300 milliseconds

Right now `spine1` and `spine2` already have BFD profile `fabric` (`100 ms` transmit, `100 ms` receive, `detect-multiplier 3`) attached to their leaf interfaces, while `leaf1` and `leaf2` have no BFD configured. Check `show bfd peers` on `leaf1` — it is empty.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Init: Receive Down
  Init --> Up: Receive Init or Up
  Down --> Up: Receive Init
  Up --> Down: 3 missed packets (300 ms)
```

```show
title: BFD 100 ms probes protecting BGP unnumbered
text: Simulated. Three missed 100 ms BFD packets (300 ms) trigger immediate BGP teardown.
start:
  ports:
    leaf1:eth1: {text: "BFD Up · 300 ms", tone: ok}
    leaf1:eth2: {text: "BFD Up · 300 ms", tone: ok}
simulate:
  - caption: leaf1 and spine1 exchange BFD control packets every 100 ms over UDP port 3784.
    send:
      - {from: leaf1, to: spine1, label: "BFD Up", color: "#1c7ed6"}
      - {from: spine1, to: leaf1, label: "BFD Up", color: "#1c7ed6", at: 0.2}
  - caption: If spine1 stops forwarding, three BFD intervals (300 ms) expire with no reply.
    ports:
      leaf1:eth1: {text: "BFD Down (300 ms)", tone: bad}
    links:
      leaf1:eth1: down
  - caption: bfdd notifies bgpd immediately; leaf1 withdraws spine1 and shifts all flows to spine2.
    send:
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "rerouted → spine2", color: "#2b8a3e"}
```

**Predict:** With `transmit-interval 100`, `receive-interval 100`, and `detect-multiplier 3` on both ends, what is the exact BFD detection time if packets stop arriving?

**Task 2.** Create BFD profile `fabric` (`detect-multiplier 3`, `receive-interval 100`, `transmit-interval 100`) and enable it on `neighbor eth1` and `neighbor eth2` on both `leaf1` and `leaf2`.

```on:leaf1
configure terminal
bfd
 profile fabric
  detect-multiplier 3
  receive-interval 100
  transmit-interval 100
 exit
exit
router bgp 65001
 neighbor eth1 bfd profile fabric
 neighbor eth2 bfd profile fabric
exit
end
show bfd peers brief
```

```on:leaf2
configure terminal
bfd
 profile fabric
  detect-multiplier 3
  receive-interval 100
  transmit-interval 100
 exit
exit
router bgp 65002
 neighbor eth1 bfd profile fabric
 neighbor eth2 bfd profile fabric
exit
end
show bfd peers brief
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.1.1 fall-over bfd
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

`show bfd peers brief` on `leaf1` now prints:

```text
Session count: 2
SessionId  LocalAddress                             PeerAddress                             Status         
=========  ============                             ===========                             ======         
2460586139 fe80::a8c1:abff:fe90:c29f                fe80::a8c1:abff:feea:3cc2               up             
3206976679 fe80::a8c1:abff:feb3:bd9d                fe80::a8c1:abff:fe2d:9d9f               up             
```

You can also run `show bfd peers` to inspect the negotiated timers:

```text
	peer fe80::a8c1:abff:feea:3cc2 local-address fe80::a8c1:abff:fe90:c29f vrf default interface eth1
		ID: 2460586139
		Remote ID: 2129899043
		Active mode
		Status: up
		Diagnostics: ok
		Local timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 100ms
			Transmission interval: 100ms
```

Reading the fields:
- `ID` / `Remote ID`: the 32-bit BFD discriminators (RFC 5880 §4.1) that demultiplex sessions on UDP port 3784.
- `Active mode`: `leaf1` initiates BFD control packets immediately rather than waiting passively.
- `Diagnostics: ok`: `0` (No Diagnostic) — if a session drops, this field records why (for example, `Control Detection Time Expired`).
- `Local timers` / `Remote timers`: both ends agree on `100ms` TX/RX and `Detect-multiplier: 3`, yielding a `300 ms` detection time.

### What happened

`show bfd peers brief` on both `leaf1` and `leaf2` now displays two sessions in state `up` — one on `eth1` (`spine1`) and one on `eth2` (`spine2`) — running over the same IPv6 link-local addresses as BGP unnumbered. Both leaves now detect a forwarding failure in 300 ms instead of waiting for BGP's hold timer.

## Part 3 — Link-failure drill and collective impact

### Pulling a spine cable under live traffic

Now test failover live using PYITE's link-failure drill:

1. Start **Steady ping during failover (20 s)** in **Tests** (it records control-plane and data-plane packets for **Flows → History**).
2. While it runs, right-click the `leaf1`–`spine1` link on the topology and choose **Take link down (pull the cable)** (or run `labctl link ai-fabric-failover leaf1:eth1 down` from your terminal).
3. Watch `show ip route 192.168.2.0/24` and `show bfd peers brief` on `leaf1` — `eth1` drops out of the FIB and only `spine2` (`eth2`) remains.
4. Bring the link back up (**Bring link up** or `labctl link ai-fabric-failover leaf1:eth1 up`) so both spines are healthy again!

```show
title: Spine link failure and recovery on an AI fabric
text: Simulated. Pull leaf1:eth1 while pinging; replay the real BFD and BGP events in Flows → History.
start:
  ports:
    leaf1:eth1: {text: "ECMP · BFD Up", tone: ok}
    leaf1:eth2: {text: "ECMP · BFD Up", tone: ok}
simulate:
  - caption: The leaf1–spine1 cable is pulled. BFD and carrier loss immediately tear down the spine1 session.
    links:
      leaf1:eth1: down
    ports:
      leaf1:eth1: {text: "down", tone: bad}
  - caption: leaf1 removes spine1 from the ECMP group; all gpu1 → gpu2 flows move onto spine2.
    send:
      - {path: [gpu1, leaf1, spine2, leaf2, gpu2], label: "100% on spine2", color: "#e8590c"}
    ports:
      leaf1:eth2: {text: "sole uplink", tone: warn}
  - caption: Bringing the link back up restores IPv6 RA discovery, BGP unnumbered, BFD, and 2-way ECMP.
    links:
      leaf1:eth1: up
    ports:
      leaf1:eth1: {text: "ECMP · BFD Up", tone: ok}
      leaf1:eth2: {text: "ECMP · BFD Up", tone: ok}
```

**Predict:** During the 20-second ping drill, roughly how many 0.5-second pings do you expect to lose when `leaf1` `eth1` goes down, and what happens to total cross-rail bandwidth if a two-flow collective (**Collective flow during failover (10 s)**) is running when `spine1` drops?

### What happened

In **Steady ping during failover (20 s)**, you lost at most zero or one ping — sub-second failover! Open **Flows → History** to replay the exact sequence: BFD packets stopping on `leaf1`–`spine1`, BGP teardown, and Internet Control Message Protocol (ICMP) continuing smoothly over `leaf1`–`spine2`. Once `leaf1:eth1` came back up, IPv6 RAs re-discovered `spine1` automatically and restored 2-way ECMP without touching a single IP address. Leave all links up before running `labctl check`.

## Implementation notes

- **IPv6 RA interval in FRR.** FRRouting suppresses IPv6 Router Advertisements by default (`ipv6 nd suppress-ra`) and follows RFC 4861 §6.2.1's 600-second default `MaxRtrAdvInterval`, which can make unnumbered discovery wait minutes after a flap. Setting `no ipv6 nd suppress-ra` and `ipv6 nd ra-interval 5` on fabric ports makes unnumbered BGP converge within seconds.
- **BFD timer floor in containers.** Hardware switch Application-Specific Integrated Circuits (ASICs) often run BFD at 50 ms × 3 (150 ms) or even 10 ms × 3 (30 ms). Software `bfdd` on a shared Linux virtual machine uses 100 ms × 3 (300 ms) to avoid false-positive flaps under processor scheduling jitter.
- **RFC 8950 vs RFC 5549.** Many vendor command-line docs and engineer conversations still say "RFC 5549" for BGP unnumbered; RFC 8950 (2020) obsoleted RFC 5549 with clarifications and is the current standard.

## Verify

From the **Checks** panel, or in a terminal (make sure every link is back up first):

```console
labctl check ai-fabric-failover
```

## Further consideration

1. In this 2-spine fabric, losing `spine1` cut cross-rail capacity by 50%. What happens to the capacity loss if a cluster uses 8 spines instead of 2, and why does that matter for a synchronized all-reduce?
2. BGP unnumbered uses `remote-as external`, which accepts *any* remote AS different from the local AS. What operational risk does that create if a technician plugs a leaf cable into the wrong switch, and how do large fabrics guard against it?
3. When `leaf1:eth1` fails, `leaf1` immediately stops sending to `spine1`, but `spine1` still thinks `leaf1` is reachable until `spine1` also detects the failure (or receives a BGP withdrawal from `leaf2`). Why must BFD run symmetrically on *both* ends of every link?
4. When a failed spine comes back online, BGP re-establishes before all routes finish converging. What can happen to in-flight RoCEv2 flows if a leaf starts hashing traffic onto the returning spine too early?

## Reference

- [RFC 8950 §3](https://www.rfc-editor.org/rfc/rfc8950#section-3): Advertising IPv4 NLRI with an IPv6 Next Hop, obsoleting RFC 5549 (Part 1)
- [RFC 4291 §2.5.6](https://www.rfc-editor.org/rfc/rfc4291#section-2.5.6): IPv6 link-local unicast address prefix `fe80::/10` (Concepts)
- [RFC 4861 §4.2, §6.2.1](https://www.rfc-editor.org/rfc/rfc4861#section-4.2): IPv6 Neighbor Discovery Router Advertisements and default intervals (Part 1)
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271#section-10): BGP Hold Time default (Concepts)
- [RFC 5880 §4.1, §6.2, §6.8](https://www.rfc-editor.org/rfc/rfc5880#section-6.8): Bidirectional Forwarding Detection packet format, state machine, and detection time formula (Part 2)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881#section-5): Single-hop BFD Hop Limit / TTL `255` security check (Concepts)
- [FRRouting BGP Unnumbered documentation](https://docs.frrouting.org/en/latest/bgp.html): `neighbor <iface> interface remote-as external` (Part 1)
- [FRRouting BFD documentation](https://docs.frrouting.org/en/latest/bfd.html): `bfd profile`, `detect-multiplier`, `receive-interval`, `transmit-interval` (Part 2)
- [Cisco IOS-XE BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html): `show bgp ipv4 unicast summary` (Part 1)
- [Juniper Junos BGP Documentation](https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html): `show bgp summary` (Part 1)
- [Arista EOS BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `show bgp ipv4 unicast summary`, RFC 8950 unnumbered (Part 1)
