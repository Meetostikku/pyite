# ECMP and multipath relax

## Before you start

- `dc-leaf-spine-underlay-ebgp-underlay`: the two-tier Clos fabric and External Border Gateway Protocol (eBGP) underlay sessions.

## Scenario

Your eBGP underlay is up and `h1` can ping `h2`. But every packet flows through `spine1`, while `spine2` sits completely idle. Half of your fabric bandwidth is unused, because Border Gateway Protocol (BGP) installs a single best path by default. In this lab you unlock Equal-Cost Multi-Path (ECMP) across both spines.

| Node | Role | Autonomous System Number (ASN) | Uplinks to spines | Server subnet |
|------|------|-----|-------------------|---------------|
| `spine1`, `spine2` | Spines | `65001`, `65002` | — | — |
| `leaf1` | Leaf | `65101` | `e1-1` (`10.0.1.0/31` → `spine1`), `e1-2` (`10.0.2.0/31` → `spine2`) | `192.168.1.0/24` (`h1` `.10`) |
| `leaf2` | Leaf | `65102` | `e1-1` (`10.0.3.0/31` → `spine1`), `e1-2` (`10.0.4.0/31` → `spine2`) | `192.168.2.0/24` (`h2` `.10`) |

## Concepts for this lab

In the previous lab you built a routed Clos underlay where each spine runs its own ASN (`65001` and `65002`). See `dc-reading-clos-underlay` for the full underlay design. Here we focus on two mechanisms: **BGP multipath relax** and **5-tuple ECMP hashing**.

### Strict BGP multipath vs multipath relax

BGP picks one best path per prefix, and by default it installs only that one in the Forwarding Information Base (FIB). On SR Linux 25.10 the setting is `ebgp maximum-paths 1`. On a fresh `leaf1`, `info from state network-instance default protocols bgp afi-safi ipv4-unicast multipath` prints `maximum-paths 1` for both `ebgp` and `ibgp`. Raising `maximum-paths` lets BGP install several equal paths at once: that is ECMP.

What counts as "equal"? Request for Comments (RFC) 7938 §6.1 gives the usual answer. Two paths are equal for ECMP if they tie on every step of the BGP decision process (RFC 4271 §9.1.2.2), up to and including step (e), the cost to reach the next hop.

Classic multipath adds one more condition: the paths must come through the same neighboring AS. FRRouting (FRR) documents it exactly so: without multipath relax, only "routes received from eBGP neighbors in the same AS are considered equal". On the public Internet that caution makes sense. Two routes through different transit ASNs usually have different latency, capacity, and policies. Inside a Clos fabric, however, every spine is the same distance away, with identical link speeds and hop count. Here `spine1` is `65001` and `spine2` is `65002`. So `leaf1`'s two paths, `[65001, 65102]` and `[65002, 65102]`, have equal length (`2`) but different first ASNs, and strict multipath rejects `spine2`.

**Multipath relax** (`allow-multiple-as true` on SR Linux) relaxes that single check. Paths with the **same `AS_PATH` length** qualify for ECMP even when their ASN sequences differ. RFC 7938 §6.2 asks for exactly this, under the names "multipath relax" or "multipath multiple-AS". Every other criterion up to step (e) must still tie: Local Preference, `AS_PATH` length, Origin code, Multi-Exit Discriminator (MED), and the Interior Gateway Protocol (IGP) cost to the next hop. Here there is no IGP, so that cost is the same for every path, as RFC 7938 §6.1 notes.

<details class="deeper"><summary>Going deeper: what "as good as the best" means, and how the FIB stores an ECMP group</summary>

A path joins the multipath set if it ties with the best path on every step of the decision process, down to and including the IGP cost to the next hop. With multipath relax, "AS_PATH" in that list means only its length. Two details of that length matter in bigger designs. An AS_SET (left by route aggregation) "counts as 1, no matter how many ASes are in the set" (RFC 4271 §9.1.2.2). Confederation segments "SHOULD NOT be counted" (RFC 5065 §5.3). `ebgp maximum-paths` and `ibgp maximum-paths` are separate settings on SR Linux, because eBGP and iBGP paths are never mixed in one ECMP group.

The forwarding table doesn't store "two next hops" separately in every route. It stores a **next-hop group**, a small object listing the members, and every prefix with the same set of paths points at the same group. On SR Linux you can see it. On `leaf1`, `info from state network-instance default route-table ipv4-unicast route 192.168.2.0/24 id 0 route-type bgp route-owner bgp_mgr origin-network-instance default` shows `next-hop-group 4069987459` (the number differs per deploy). `show network-instance default route-table` lists one row per member. When `spine2`'s link fails, the router edits that one group. Every prefix using it changes at once, whether the fabric carries ten prefixes or ten thousand. That's the idea behind **prefix-independent convergence**: failover time doesn't grow with the size of the table.

</details>

### How 5-tuple hashing preserves packet order

Once both `spine1` and `spine2` are in the FIB, the leaf does not round-robin individual packets across them. That would deliver packets out of order whenever one spine's queue was slightly deeper than the other. Transmission Control Protocol (TCP) would see the gaps, fire fast retransmits, and its throughput would collapse.

Instead, the leaf computes a hash of each packet's **5-tuple**: source Internet Protocol (IP) address, destination IP address, IP protocol, source port and destination port. It uses the hash to pick one member of the group, so every packet of a flow picks the same one. SR Linux lists the fields it hashes on. On `leaf1`, `info from state system load-balancing` shows `source-address`, `destination-address`, `protocol`, `source-port` and `destination-port` all `true` (plus `vlan` and `mpls-label-stack`; `ipv6-flow-label` is `false`).

Consider two parallel `iperf3` flows from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) port `5201`. They are identical except for the source port: Flow A uses `50001`, Flow B `50002`. The two hashes differ, so the leaf may send A to one spine and B to the other (call them bucket `0` and bucket `1`). Every packet of Flow A then arrives in order via its spine. Flow B runs at the same time via the other. "May" is the honest word. Two different inputs can still hash to the same bucket, as the TCP test later in this lab shows.

In multi-stage fabrics, operators also give each switch its own **hash seed**, a number mixed into the calculation. Without it, switches in a row make identical choices. That is **hash polarization**: every switch maps the same flows onto the same subset of links. SR Linux has the knob, and it is `hash-seed 0` on every leaf until you set it (same `info from state system load-balancing`).

<details class="deeper"><summary>Going deeper: the corner cases of flow hashing</summary>

- **Fragments.** Only the first fragment of a fragmented packet carries the TCP or User Datagram Protocol (UDP) header. Later fragments have no ports, so a 5-tuple hash would put them somewhere else. Many implementations therefore hash fragments on the addresses only. A flow that sends both fragmented and whole packets can then be split across two paths.
- **Internet Control Message Protocol (ICMP).** A ping has no ports, so the port fields can't spread it: in this lab's run all 100 echoes of one ping left by the same uplink. That's why `ping` can't prove both uplinks work; to test a specific spine you ping its link address instead.
- **IPv6.** The IPv6 header has a 20-bit *flow label* set by the sender, meant exactly for this: a switch can hash on addresses plus flow label without parsing further headers.
- **Return traffic.** Each switch hashes on its own. `leaf2` hashing h2's replies has its own seed and its own next-hop order, so the reply often takes the other spine. Traffic between two hosts is routinely asymmetric in a Clos fabric. That matters for any stateful device, such as a firewall, placed on one path only.
- **Tunnels.** Once Virtual Extensible LAN (VXLAN) tunnels arrive in this module, every packet between two leaves shares the same outer addresses. The sending leaf puts a hash of the *inner* headers into the outer UDP source port (RFC 7348 §5), so the spines still see many different flows.

</details>

```show
title: Two flows, two buckets, one ping that never moves
text: Simulated. leaf1 hashes each packet's 5-tuple modulo 2 to pick an uplink.
simulate:
  - caption: Flow A, source address 192.168.1.10 port 50001, destination 192.168.2.10 port 5201, hashes to bucket 0, so leaf1 sends it out ethernet-1/1 to spine1.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · sport 50001 · b0", color: "#e8590c"}]
  - caption: Flow B differs only in source port, 50002. That changes the hash to bucket 1, ethernet-1/2 and spine2.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "B · sport 50002 · b1", color: "#c2255c"}]
  - caption: Every later packet of Flow A carries the same 5-tuple, so it hashes the same way and arrives in order behind the others.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "A · next · b0", color: "#e8590c"}]
  - caption: A ping has no ports, so all its packets share one hash and one spine. To see both uplinks busy, the test runs several UDP flows on fixed source ports.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "ICMP echo · b0", color: "#2b8a3e"}]
```

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Hash mod 2"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```

### Reading the `show` output in this lab

In `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24`:

| Column | Meaning |
|---|---|
| `Route Type` | Protocol that owns the active route (`bgp`) |
| `Active` | `True` means programmed into the FIB for hardware/kernel forwarding |
| `Pref` | Administrative preference (`170` for BGP on SR Linux; lower is preferred) |
| `Next-hop (Type)` | The route that resolves each BGP next hop and how. `10.0.1.0/31 (indirect/local)`: the BGP next hop `10.0.1.1` is not on a directly attached host route, so it is resolved (`indirect`) through the local connected `/31` |
| `Next-hop Interface` | Outgoing physical subinterfaces (`ethernet-1/1.0` = `spine1`, `ethernet-1/2.0` = `spine2`); two rows confirm active ECMP |

## Part 1 — Why strict multipath refuses spine2

Look at the two paths `leaf1` currently holds for `192.168.2.0/24`:

```text
Path via spine1:  AS_PATH [65001, 65102]   length = 2   next-hop 10.0.1.1
Path via spine2:  AS_PATH [65002, 65102]   length = 2   next-hop 10.0.2.1
```

Both paths are two hops long, yet `65001 ≠ 65002`. Under strict BGP multipath (`allow-multiple-as false`), BGP refuses to install `spine2` as a second next hop. It waits for multipath relax.

```mermaid
flowchart TD
  P["Two valid eBGP paths to 192.168.2.0/24"]
  L{"Same Local-Pref &<br/>AS_PATH length (2)?"}
  A{"Exact same ASNs?<br/>65001 == 65002"}
  R{"allow-multiple-as<br/>enabled?"}
  ONE["Install 1 path (spine1 only)"]
  TWO["Install 2 ECMP paths (spine1 + spine2)"]
  P --> L
  L -->|No| ONE
  L -->|Yes| A
  A -->|Yes| TWO
  A -->|No| R
  R -->|No| ONE
  R -->|Yes| TWO
```

```show
title: maximum-paths and multipath relax, one knob at a time
text: Simulated. leaf1's FIB entries for 192.168.2.0/24 as Task 1 turns each knob.
tables:
  "leaf1: FIB, 192.168.2.0/24":
    columns: [interface, next hop, via]
    rows:
      - [ethernet-1/1.0, 10.0.1.1, spine1]
start:
  ports: {leaf1:e1-1: {text: in FIB, tone: ok}, leaf1:e1-2: {text: idle, tone: muted}}
simulate:
  - caption: "With maximum-paths 1, BGP installs exactly one best path. The two paths tie down to the final tie-breakers, and spine1 wins those: lower router ID (10.255.0.1) and lower peer address (10.0.1.1), RFC 4271 9.1.2.2 (f) and (g)."
  - caption: maximum-paths 2 with allow-multiple-as false. spine2's path, [65002, 65102], is the same length but not the same ASNs as [65001, 65102], so strict multipath still refuses it.
    ports: {leaf1:e1-2: {text: "refused · AS diff", tone: warn}}
  - caption: allow-multiple-as true. Equal length is enough, every other attribute ties, and spine2 joins the ECMP group.
    ports: {leaf1:e1-2: {text: in FIB, tone: ok}}
    tables: {"leaf1: FIB, 192.168.2.0/24": {set: [[ethernet-1/2.0, 10.0.2.1, spine2]]}}
```

**Predict.** With `ebgp maximum-paths 2` and `allow-multiple-as false`, `leaf1` still uses only `spine1`. But how will BGP's own summary mark `spine2`'s path: valid only, best, or used? Which flag would you trust to tell you what forwards?

**Task 1.** First test strict BGP behavior on `leaf1` (`allow-multiple-as false` with `ebgp maximum-paths 2`) and watch `spine2` get excluded. Then enable `allow-multiple-as true` and `ebgp maximum-paths 2` on both `leaf1` and `leaf2`.

```on:leaf1
info from state network-instance default protocols bgp afi-safi ipv4-unicast multipath
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as false
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```text
| Prefix         | ID | Route Type | Route Owner | Active | Origin Network Instance | Metric | Pref | Next-hop (Type)            | Next-hop Interface |
| 192.168.2.0/24 | 0  | bgp        | bgp_mgr     | True   | default                 | 0      | 170  | 10.0.1.0/31 (indirect/local) | ethernet-1/1.0   |
```

(Columns narrowed, backup columns cut.) Only `ethernet-1/1.0` (`spine1`) appears. The first command showed the defaults you started from: `allow-multiple-as true` and `maximum-paths 1`. You just turned the first off and the second up. BGP's own view is worth a look too:

```on:leaf1
show network-instance default protocols bgp routes ipv4 summary
```

```text
Status codes: u=used, *=valid, >=best, x=stale, b=backup, w=unused-weight-only
| u*>  | 192.168.2.0/24  | 10.0.1.1  |  |  |  i[65001, 65102] |
| *>   | 192.168.2.0/24  | 10.0.2.1  |  |  |  i[65002, 65102] |
```

(Other prefixes cut.) Both paths carry `>`, but only `spine1`'s has `u` for used. In our run SR Linux 25.10 flagged both paths `Best` while multipath was strict. Only the used flag told them apart, so read the `u` column, not the `>`.

Step through the three states in one run of this lab, as leaf1 itself printed them:

```show
title: leaf1's two paths as each knob turns
text: Task 1 on leaf1, one commit at a time, read with show bgp routes ipv4 summary and show route-table after each.
simplifies: The BGP summary is cut to the two paths for 192.168.2.0/24; the route table to its next-hop interfaces.
scene:
  type: table
  from: "dc-leaf-spine-underlay-ecmp-multipath-relax, show bgp routes and route-table on leaf1"
tables:
  "leaf1: multipath settings":
    columns: [setting, value]
    rows:
      - [allow-multiple-as, "true"]
      - [ebgp maximum-paths, "1"]
  "leaf1: BGP paths to 192.168.2.0/24":
    columns: [next hop, AS path, status]
    rows:
      - [10.0.1.1 (spine1), "i[65001, 65102]", "u*> used, valid, best"]
      - [10.0.2.1 (spine2), "i[65002, 65102]", "* valid only"]
  "leaf1: route table, 192.168.2.0/24":
    columns: [next-hop interface, type]
    rows:
      - [ethernet-1/1.0, "bgp, pref 170"]
simulate:
  - caption: "The starting point. Multipath is relaxed already (allow-multiple-as true), but maximum-paths 1 lets only one path in. spine2's path is just valid (*), and one interface forwards."
    mark: {"leaf1: multipath settings": {ebgp maximum-paths: warn}, "leaf1: BGP paths to 192.168.2.0/24": {10.0.2.1 (spine2): muted}}
  - caption: "First commit: strict multipath (allow-multiple-as false) with room for 2 paths. spine2's path is now marked best (>) too, yet still not used (no u): its AS list, 65002, differs from 65001, and strict multipath wants the same ASes. The route table doesn't change."
    tables:
      "leaf1: multipath settings": {set: [[allow-multiple-as, "false"], [ebgp maximum-paths, "2"]]}
      "leaf1: BGP paths to 192.168.2.0/24": {set: [[10.0.2.1 (spine2), "i[65002, 65102]", "*> valid, best, not used"]]}
    mark: {"leaf1: BGP paths to 192.168.2.0/24": {10.0.2.1 (spine2): {status: warn}}}
  - caption: "Second commit: allow-multiple-as true. Equal length is enough now, so spine2's path gets its u. Both paths are used, and leaf1's route table holds two next hops for 192.168.2.0/24."
    tables:
      "leaf1: multipath settings": {set: [[allow-multiple-as, "true"]]}
      "leaf1: BGP paths to 192.168.2.0/24": {set: [[10.0.2.1 (spine2), "i[65002, 65102]", "u*> used, valid, best"]]}
      "leaf1: route table, 192.168.2.0/24": {set: [[ethernet-1/2.0, "bgp, pref 170"]]}
    mark: {"leaf1: BGP paths to 192.168.2.0/24": {10.0.2.1 (spine2): ok}, "leaf1: route table, 192.168.2.0/24": {ethernet-1/2.0: ok}}
```

```quiz
question: "On leaf1 you set `ebgp maximum-paths 2` but leave `allow-multiple-as false`. How many next hops does 192.168.2.0/24 get?"
choices:
  - text: "One, ethernet-1/1.0 via spine1"
    correct: true
    why: "Strict multipath needs identical ASN lists; `[65002, 65102]` differs from `[65001, 65102]`, so spine2 can't join."
  - text: "Two, because maximum-paths is 2"
    why: "maximum-paths only sets the ceiling; spine2's path still fails the same-ASNs check."
  - text: "Zero, the route is withdrawn until the conflict is resolved"
    why: "Nothing conflicts: BGP keeps its single best path and just doesn't add a second one."
```

## Part 2 — Multipath relax and flow hashing

Once both next hops enter the FIB, a single Internet Control Message Protocol (ICMP) ping sticks to one spine, while flows with different source ports can spread across both spines.

```show
title: Active-active ECMP across both spines
text: Step through two TCP flows from h1 to h2 hashing onto different spines, and their replies.
simplifies: The bucket each flow lands in is an example; the real result depends on the hash function. TCP handshakes are not shown.
simulate:
  - caption: Flow A leaves h1 with source port 50001. leaf1 hashes the 5-tuple, modulo its two equal next hops, and the result picks spine1. Every packet of Flow A gets the same answer, so it stays in order.
    send:
      - {path: [h1, leaf1, spine1, leaf2, h2], label: "Flow A (port 50001)", color: "#e8590c", pdu: {proto: TCP, source address: 192.168.1.10, destination: 192.168.2.10, source port: "50001", ECMP bucket: "0 (spine1)"}, tag: [source port, ECMP bucket]}
  - caption: Flow B differs only in its source port, 50002. That changes the hash, and leaf1 sends it via spine2, so both uplinks carry traffic at once.
    send:
      - {path: [h1, leaf1, spine2, leaf2, h2], label: "Flow B (port 50002)", color: "#2b8a3e", pdu: {proto: TCP, source address: 192.168.1.10, destination: 192.168.2.10, source port: "50002", ECMP bucket: "1 (spine2)"}, tag: [source port, ECMP bucket]}
  - caption: The replies are hashed again by leaf2, with the addresses and ports swapped, so a reply may take the other spine. That is normal; each direction is hashed on its own.
    send:
      - {path: [h2, leaf2, spine2, leaf1, h1], label: "Reply A", color: "#c2255c", pdu: {proto: TCP, source address: 192.168.2.10, destination: 192.168.1.10, dest port: "50001"}, tag: [dest port]}
      - {path: [h2, leaf2, spine1, leaf1, h1], label: "Reply B", color: "#1c7ed6", at: 0.3, pdu: {proto: TCP, source address: 192.168.2.10, destination: 192.168.1.10, dest port: "50002"}, tag: [dest port]}
```

Now finish Task 1. Turn `allow-multiple-as true` back on for `leaf1`, and configure both knobs on `leaf2`:

```on:leaf1
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
commit now
```

```vendors
eos:
  cmd: |
    router bgp 65101
     bgp bestpath as-path multipath-relax
     maximum-paths 2
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

```on:leaf2
enter candidate
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath allow-multiple-as true
set / network-instance default protocols bgp afi-safi ipv4-unicast multipath ebgp maximum-paths 2
commit now
```

Verify both next hops (`ethernet-1/1.0` and `ethernet-1/2.0`) in `leaf1`'s route table. Then run **Multi-flow ECMP test h1 → h2 (4 flows, 5 s)** from **Tests** (or below):

```on:leaf1
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

```text
| Prefix         | ID | Route Type | Route Owner | Active | Origin Network Instance | Metric | Pref | Next-hop (Type)              | Next-hop Interface |
| 192.168.2.0/24 | 0  | bgp        | bgp_mgr     | True   | default                 | 0      | 170  | 10.0.1.0/31 (indirect/local) | ethernet-1/1.0     |
|                |    |            |             |        |                         |        |      | 10.0.2.0/31 (indirect/local) | ethernet-1/2.0     |
```

(Columns narrowed.) Two members now. Run the test, four User Datagram Protocol (UDP) streams on source ports `50001` to `50004`:

```bash on:h1
iperf3 -u -c 192.168.2.10 -b 5M -P 4 -t 5 --cport 50001
```

```show
title: The test's packets on leaf1's uplink to spine2
text: Live. Start the test while this card is active. Only the streams whose hash picked spine2 appear here; the others leave by ethernet-1/1.
live:
  link: leaf1:e1-2
  filter: udp port 5201
  label: iperf3 UDP
  color: "#2b8a3e"
```

Read `leaf1`'s two uplink counters before and after it. `out-unicast-packets` counts what left each uplink:

```on:leaf1
info from state interface ethernet-1/1 statistics out-unicast-packets
info from state interface ethernet-1/2 statistics out-unicast-packets
```

In our run the test sent `8632` datagrams. `ethernet-1/1` went up by `4224` and `ethernet-1/2` by `4333`; a second run gave `4428` and `4318`. That is two streams per spine, each stream on one spine only. (`show interface ethernet-1/1 detail` shows the same counter as `Unicast packets` `Tx` in its **Traffic statistics** table.)

**What if you use TCP and let Linux pick the ports?** That is what most people try first: `iperf3 -c 192.168.2.10 -b 5M -P 4 -t 5`. In our run all of it left by one uplink: `ethernet-1/1` went from `19` to `8851`, `ethernet-1/2` stayed at `18`. Eight streams did the same. (A later deploy sent all of it by `ethernet-1/2` instead. Which member wins is a hash result, but every stream picked the same one.) `ss -tn` on `h1` during the test shows why:

```text
ESTAB 0  0  192.168.1.10:44292 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44330 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44316 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44300 192.168.2.10:5201
ESTAB 0  0  192.168.1.10:44312 192.168.2.10:5201
```

Every source port is even. When a program calls `connect()` without choosing a port, Linux first tries ports of one parity, stepping by two. It leaves the other parity for programs that `bind()` a port (`__inet_hash_connect` in the kernel's `net/ipv4/inet_hashtables.c`: "In first pass we try ports of @low parity"). Only the source port differs between the streams, and on this leaf the hash put all the even ones on the same member. With fixed ports `40001` to `40004`, the odd ports left by `ethernet-1/2` and the even ones by `ethernet-1/1`. Your 5-tuples are not as random as they look.

The test above therefore uses UDP with fixed ports of both parities (`--cport`). With TCP, `--cport` works once, but a re-run straight after failed with `Address in use`: the previous connections on those ports were still in TIME_WAIT on `h1`.

**And a ping?** `ping -i0.2 -c100 192.168.2.10` from `h1` moved `ethernet-1/1` by `116` (the 100 echoes plus BGP traffic) and `ethernet-1/2` by `1`. A ping has no ports, so all its echoes hash alike and use one spine.

### What happened

With `allow-multiple-as false`, `leaf1` stayed at one next hop (`ethernet-1/1.0`) even with `ebgp maximum-paths 2`. The reason: `[65001, 65102]` and `[65002, 65102]` start with different ASNs. Enabling `allow-multiple-as true` installed both `ethernet-1/1.0` and `ethernet-1/2.0` into the FIB. Four flows with different 5-tuples then split two and two across the spines, each flow staying on one spine. Flows whose 5-tuples differed only in an even source port all landed on the same spine.

<details class="deeper"><summary>Going deeper: SR Linux vs classic BGP multipath-relax defaults</summary>

The SR Linux 25.10 data model defaults `allow-multiple-as` to `true`, so only `ebgp maximum-paths 1` blocks ECMP out of the box. FRR defaults multipath relax to off in both its profiles, so there both `maximum-paths` and multipath relax must be enabled explicitly. Check your own platform's default rather than assuming.

</details>

```quiz
question: "Multipath relax is on and both spines are in the FIB. You ping h2 from h1 a hundred times. Which uplinks carry the echoes?"
choices:
  - text: "Only one, because every echo has the same addresses and protocol and so the same hash"
    correct: true
    why: "ECMP hashes per flow; one ping session is one flow, so it sticks to one bucket."
  - text: "Both, alternating packet by packet"
    why: "Per-packet spraying would reorder TCP streams, so leaves hash flows rather than round-robin."
  - text: "Both, because ICMP is always sprayed across ECMP members"
    why: "ICMP is hashed like anything else; without ports, all its packets give the same result."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-leaf-spine-underlay-ecmp-multipath-relax
```

## Security lens

- Because ECMP hashes flows by 5-tuple, a host can craft source ports that deliberately collide onto a single spine uplink. One link saturates while the other stays empty. This is a hash-collision attack, not the same thing as hash polarization, which is an accident of design.
- With `allow-multiple-as` enabled, a rogue peer advertising a shorter or equal-length `AS_PATH` from another ASN can join the ECMP group and siphon half the traffic silently without replacing the legitimate path.
- Notice it: `show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24` shows an unexpected next-hop interface, or `info from state interface ethernet-1/1 statistics out-unicast-packets` grows far faster than the same counter on `ethernet-1/2`.
- Stop it: set a per-switch `hash-seed` (it is `0` everywhere by default), and restrict which peers and ASNs can advertise prefixes with strict import policies.

## Further consideration

1. Suppose you ran a single 10 Mbit/s `iperf3` stream (`-P 1`) instead of four streams. Would its packets split 50/50 across `spine1` and `spine2`, or stick to one spine? Why?
2. Why does ECMP require Local Preference, Origin, and MED to tie even after `allow-multiple-as` relaxes the `AS_PATH` comparison?
3. `leaf2` hashes `h2`'s replies on its own, so a flow and its reply can cross different spines. Where in a real fabric would that asymmetry break something, and how would you design around it?

## Reference

- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938): [§6.1](https://www.rfc-editor.org/rfc/rfc7938#section-6.1) paths are equal for ECMP if they tie up to step (e) of RFC 4271 §9.1.2.2, and with no IGP the next-hop cost is equal; [§6.2](https://www.rfc-editor.org/rfc/rfc7938#section-6.2) BGP ECMP over multiple ASNs and multipath relax
- [RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): decision steps (a)-(g), AS_SET counts as 1, router ID and peer address tie-breakers
- [RFC 5065](https://www.rfc-editor.org/rfc/rfc5065), Autonomous System Confederations for BGP: [§5.3](https://www.rfc-editor.org/rfc/rfc5065#section-5.3) confederation segments not counted in AS_PATH length
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN puts a hash of the inner headers into the outer UDP source port
- [Nokia SR Linux 25.10 BGP Configuration Guide](https://documentation.nokia.com/srlinux/): `allow-multiple-as` and `ebgp maximum-paths` syntax
- [SR Linux 25.10.3 YANG, srl_nokia-bgp.yang](https://raw.githubusercontent.com/nokia/srlinux-yang-models/v25.10.3/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang): `multipath allow-multiple-as` default
- [FRR documentation, BGP route selection](https://docs.frrouting.org/en/latest/bgp.html): the multi-path check, same-neighbor-AS rule without `bgp bestpath as-path multipath-relax`
- [FRR 10.4 source, bgpd/bgp_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.c): `datacenter` profile defaults (no multipath-relax entry)
- [Linux 6.8 net/ipv4/inet_hashtables.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/inet_hashtables.c): `__inet_hash_connect` tries ephemeral ports of one parity first
- Live output from this lab (SR Linux 25.10, h1 Linux 6.8, iperf 3.17.1): multipath and load-balancing defaults, the strict-mode route table and `u*>`/`*>` summary, the next-hop-group, uplink counters for the UDP test, TCP's even ports, and the ping
