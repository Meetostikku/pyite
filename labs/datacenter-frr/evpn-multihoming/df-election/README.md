# Designated Forwarder (DF) election

## Introduction

**Multihoming in brief.** A dual-homed server bundles one cable to each of two leaves, and the two
leaves share an Ethernet Segment that Ethernet Virtual Private Network (EVPN) routes announce. The first lab of this series,
`dc-evpn-multihoming-mc-lag-no-peer-link`, tells where the idea came from.

**The problem: every broadcast twice.** A remote leaf sends a copy of each broadcast to both leaves
of the segment. If both passed their copy down to the server, it would receive every broadcast and
multicast frame twice. So the leaves elect one **Designated Forwarder (DF)** per segment to do it.

**Where it came from.** The election rules for EVPN came in steps:

- **Modulo** came with EVPN itself, in Request for Comments (RFC) 7432 (February 2015). RFC 8584 listed its weak spots in April 2019.
- **Highest Random Weight (HRW)** is borrowed. RFC 8584 says HRW was first proposed for Internet caching and proxy-server load balancing, where it maps each object name to a server, and its reference list gives D. Thaler and C. Ravishankar, February 1998 ([RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584.html#section-3)).
- **Preference** was published in June 2025 as RFC 9785, a month after RFC 9722 and its synchronized handover.

**Where this lab fits.** This is the third of four labs in the EVPN multihoming series of the data
center module. You make the election deliberate with preference-based DF election,
so `leaf1` wins because you chose it. The last lab, `dc-evpn-multihoming-aliasing-mass-withdraw`, turns to the remote leaf.

## Before you start

- `dc-evpn-multihoming-esi-type-4-type-1-frr`: the Ethernet Segment with Route Type 4 and Route Type 1 signaling. You should know that Type 4 routes let the two leaves find each other, and that the segment has one shared identifier.
- From the lessons on the Layer 2 overlay: a remote leaf sends one copy of a broadcast to every leaf that serves the network.

## Scenario

`leaf1` and `leaf2` now share Ethernet Segment `00:11:11:11:11:11:11:11:11:01` and have discovered each other through Ethernet Virtual Private Network (EVPN) Route Type 4. They have already elected a **Designated Forwarder (DF)** to send Broadcast, Unknown Unicast, and Multicast (BUM) frames down `bond1` to `h1`, but only by a tie-break: both advertise the default preference of FRRouting (FRR). In this lab you make the election deliberate, so `leaf1` wins because you said so.

| Node | Ethernet Segment | DF preference | Expected role (BUM) |
|------|------------------|---------------|---------------------|
| `leaf1` (`10.255.0.11`) | `bond1`, Ethernet Segment Identifier (ESI) `...:01` | `200` | Designated Forwarder (DF) |
| `leaf2` (`10.255.0.12`) | `bond1`, ESI `...:01` | `100` | Non-DF backup |

## Concepts for this lab

In lab 2 `leaf1` and `leaf2` discovered each other on the segment through EVPN Route Type 4. Here you use **DF election** to control which leaf forwards BUM traffic down `bond1`. (`dc-reading-evpn-multihoming` covers all multihoming mechanisms.)

### Why BUM traffic needs one elected forwarder

**The problem.** Remote server `h2` sends an Address Resolution Protocol (ARP) broadcast. `leaf3` uses ingress replication (Route Type 3) to send one Virtual Extensible LAN (VXLAN) copy to `leaf1` and one to `leaf2`. If *both* leaves forwarded their copy down to `h1`, `h1` would receive every broadcast and multicast frame twice.

**Why that is worse than untidy.** An Ethernet frame carries no hop limit, so nothing ever removes a copy that ends up in a loop. Request for Comments (RFC) 8584 gives this as the reason that only one leaf may send BUM traffic to a multihomed server ([RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2)).

**The fix.** **DF election** (RFC 7432 §8.5) prevents the duplicates. The leaves on an Ethernet Segment elect **exactly one DF**. The DF forwards BUM traffic down the segment. Every **non-DF** drops BUM traffic headed toward it. In all-active mode, the DF and the non-DF both still forward *unicast* traffic normally.

### Modulo, Highest Random Weight (HRW), and preference-based DF election

You will meet three DF election algorithms in the EVPN standards. The leaves have no link of their own and no leader, so an election can't work by asking around. Instead every leaf runs the same calculation on the same Type 4 routes, and the results must match ([RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2)). All candidates on an Ethernet Segment must agree on the same one; RFC 8584 requires a fallback to modulo if peers disagree. Each leaf names its algorithm in the **DF Election extended community** on its Route Type 4.

**Modulo election** is the default in the RFCs (RFC 7432 §8.5, RFC 8365 §8.1.5):

1. Sort the candidate VXLAN Tunnel Endpoint (VTEP) Internet Protocol (IP) addresses in ascending order, numbered `0..N-1`.
2. Divide the network's ID number by the number of leaves and use the remainder as the index. With the VXLAN Network Identifier (VNI) as the ID, that is `VNI mod N`.

For `VNI 10010` with two leaves, `10010 mod 2 = 0`, so `leaf1` (`10.255.0.11`, index `0`) wins. The catch: if a third leaf joins or reboots, `N` changes from `2` to `3`. That reshuffles roughly two-thirds of all Virtual LANs (VLANs) at once (the lesson's own arithmetic, not a figure from the RFCs).

**Which number goes in.** RFC 7432 divides the VLAN number. For VXLAN, RFC 8365 also lets the leaves use the VNI or the number of the EVPN Instance (EVI), as long as all leaves of the segment use the same one ([RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5)). FRR never has to choose, because it has no modulo election, as you'll see below.

**What modulo is good at, and where it fails.** Taking remainders was meant to share the work, so that each leaf is DF for its own part of the VLANs ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)). RFC 8584 lists the weak spots. If all the numbers are even and there are two leaves, one leaf gets everything. And when one leaf goes away, VLANs that it never served can change hands too ([RFC 8584 §1.3.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.3.1)).

**Highest Random Weight (HRW)** (RFC 8584 §3) computes a hash weight over the VNI, the ESI and the VTEP address, and elects the highest. That spreads BUM load evenly, and a reboot moves only the failed leaf's VLANs. The price is that you can't choose the winner.

**Preference-based election** (RFC 9785, updating RFC 8584) gives operators explicit control. Each leaf advertises a 16-bit preference in the DF Election extended community. The highest preference wins; ties are broken by the lowest VTEP IP.

**Why add a manual method?** The automatic ones give you no say in who wins. RFC 9785, published in June 2025, names the use case. Before maintenance on a leaf, an operator wants an easy way to move the DF role elsewhere ([RFC 9785 §1.1](https://www.rfc-editor.org/rfc/rfc9785.html#section-1.1)). With preference, that means changing one number on one leaf. The price is balance, because one leaf then carries the BUM traffic of the whole segment.

**A trap in the numbers.** The default preference is 32767, the middle of the range, which leaves room above and below ([RFC 9785 §3](https://www.rfc-editor.org/rfc/rfc9785.html#section-3)). Both values in this lab are below it. A third leaf that joined with the default would beat leaf1's 200.

**FRR implements preference-based election only.** It is always on, as algorithm `2` (`DF: (alg: 2, pref: 32767)` in the Route Type 4 you saw in lab 2). Every leaf starts at preference `32767`, the default.

With equal preferences the tie-break decides, which is why `leaf1` (`10.255.0.11`, the lower address) is already the DF. FRR also elects one DF per Ethernet Segment, for all the segment's VNIs together, rather than one per VNI.

```show
title: FRR's preference election, before and after Task 1
text: Simulated. Each leaf's Type 4 route carries the DF Election extended community.
tables:
  "Candidates for ESI ...:01":
    columns: [VTEP, preference, role]
    rows:
      - [10.255.0.11, "32767", DF]
      - [10.255.0.12, "32767", non-DF]
start:
  ports: {leaf1:eth3: {text: DF, tone: ok}, leaf2:eth3: {text: non-DF, tone: muted}}
simulate:
  - caption: Out of the box both leaves advertise algorithm 2, preference 32767. The preferences tie, so the lower VTEP address, 10.255.0.11, wins and leaf1 is DF for the whole segment.
    send:
      - path: [leaf1, spine1, leaf2]
        label: "type 4 · pref 32767"
        color: "#1c7ed6"
        pdu: {proto: EVPN Type 4 (ES), ESI: "00:11:11:11:11:11:11:11:11:01", Originator: 10.255.0.11, ES-Import RT: "11:11:11:11:11:11", DF alg: 2 (preference), DF pref: 32767}
        tag: [DF alg, DF pref]
  - caption: Task 1 sets 200 on leaf1 and 100 on leaf2. Each leaf re-advertises its Type 4 and both rerun the same comparison. 200 beats 100, so leaf1 stays DF, now by design rather than by address.
    send:
      - path: [leaf1, spine1, leaf2]
        label: "type 4 · pref 200"
        color: "#1c7ed6"
        pdu: {proto: EVPN Type 4 (ES), ESI: "00:11:11:11:11:11:11:11:11:01", Originator: 10.255.0.11, DF alg: 2 (preference), DF pref: 200}
        new: [DF pref]
        tag: [DF pref]
      - path: [leaf2, spine2, leaf1]
        label: "type 4 · pref 100"
        color: "#1c7ed6"
        at: 0.3
        pdu: {proto: EVPN Type 4 (ES), ESI: "00:11:11:11:11:11:11:11:11:01", Originator: 10.255.0.12, DF alg: 2 (preference), DF pref: 100}
        new: [DF pref]
        tag: [DF pref]
    tables: {"Candidates for ESI ...:01": {set: [[10.255.0.11, "200", DF], [10.255.0.12, "100", non-DF]]}}
```

**Timing.** RFC 7432 §8.5 specifies a **DF election wait timer**, `3 seconds` by default: a leaf advertises its Route Type 4 and waits for its peers' routes before electing. (The lesson's own reasoning: leaves that elected too early could briefly duplicate broadcasts.) Failure works the other way. When the DF fails and withdraws its Route Type 4, the surviving leaf promotes itself to DF and resumes BUM forwarding to `h1`.

**What the wait trades.** If it is too short, two leaves can both act as DF for a moment, which means duplicates and possibly loops. If it is too long, traffic is lost while nobody forwards it. RFC 9722 describes both problems and lets the leaves agree on a clock time for the handover instead ([RFC 9722 §1.3](https://www.rfc-editor.org/rfc/rfc9722.html#section-1.3)). The wait starts when the segment comes up, and a Type 4 route that arrives meanwhile doesn't restart it ([RFC 8584 §2.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.1)).

In FRR the wait is fixed at 3 seconds and starts when you configure the segment. If the port only goes down and comes back, FRR elects again at once ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run).

A leaf that loses power can't withdraw anything. Its routes go away when a peer finds its Border Gateway Protocol (BGP) session dead, which Bidirectional Forwarding Detection (BFD) can speed up ([RFC 7432 §17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2)).

### How the election reaches the data plane

FRR hands its DF decision to the data plane as a bridge-port update, but its Linux netlink provider does nothing with that update ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/kernel_netlink.c), read, not run). So PYITE's FRR image applies FRR's decision with Linux traffic control (`tc`), as described in lab 2. VXLAN packets arriving on the uplinks get a mark: `2` if they came from a peer on the same segment, `1` from any other VTEP.

The helper checks FRR's decision every 2 seconds, so the filters can follow an election slightly late. Egress filters on `bond1` then drop multicast-destination frames (BUM) that carry:

| Mark | Dropped on | Rule it implements |
|---|---|---|
| `2` (from the ES peer) | both leaves | Split horizon (local bias): the peer already delivered it to `h1` |
| `1` (from another VTEP, e.g. `leaf3`) | the non-DF only | DF filtering: only the DF delivers remote BUM to `h1` |

`tc filter show dev bond1 egress` shows these rules; the non-DF has one more (`pref 3 ... handle 0x1`) than the DF.

```show
title: Marks and egress filters do the DF's work
text: Simulated. How tc on bond1 applies the election and split horizon.
start:
  ports: {leaf1:eth3: {text: DF, tone: ok}, leaf2:eth3: {text: non-DF, tone: muted}}
simulate:
  - caption: h2 broadcasts. leaf3 sends one VXLAN copy to each of h1's leaves. Arriving from a VTEP that is not on the segment, each copy gets mark 1.
    send:
      - path: [h2, leaf3, spine1, leaf1]
        label: "BUM · mark 1"
        color: "#e8590c"
        pdu: {proto: VXLAN, Outer src: 10.255.0.13, Outer dst: 10.255.0.11, UDP dst: 4789, VNI: 10010, Inner dst: ff:ff:ff:ff:ff:ff}
        tag: [Outer src, VNI]
      - path: [h2, leaf3, spine2, leaf2]
        label: "BUM · mark 1"
        color: "#e8590c"
        pdu: {proto: VXLAN, Outer src: 10.255.0.13, Outer dst: 10.255.0.12, UDP dst: 4789, VNI: 10010, Inner dst: ff:ff:ff:ff:ff:ff}
        tag: [Outer src, VNI]
  - caption: leaf1, the DF, sends its copy down bond1. leaf2's extra non-DF filter drops mark-1 BUM frames at bond1's egress.
    send:
      - {from: leaf1, to: h1, label: "ARP · bcast", color: "#e8590c"}
      - {from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "non-DF · mark 1"}
  - caption: Now h1 broadcasts up its link to leaf1. leaf1 replicates it to leaf2, outer source 10.255.0.11, a peer on the same segment, so it arrives with mark 2.
    send:
      - {from: h1, to: leaf1, label: "ARP · bcast", color: "#e8590c"}
      - path: [leaf1, spine1, leaf2]
        label: "BUM · mark 2"
        color: "#e8590c"
        at: 0.6
        pdu: {proto: VXLAN, Outer src: 10.255.0.11, Outer dst: 10.255.0.12, VNI: 10010, Inner dst: ff:ff:ff:ff:ff:ff}
        tag: [Outer src]
  - caption: Mark 2 is dropped on bond1 on both leaves, DF or not. That's split horizon, local bias; h1 already has the frame.
    send: [{from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "split horizon · mark 2"}]
```

<details class="deeper"><summary>Going deeper: the DF Election community, the HRW formula, tie-breaks and the state machine</summary>

All three algorithms share one rule: every leaf on the segment runs the same calculation on the same inputs, so they reach the same answer without talking to each other. The inputs come from the Type 4 routes.

**The DF Election extended community** (RFC 8584 §2.2) is type `0x06`, sub-type `0x06`, carried on the Type 4 route. It holds a 5-bit DF Alg (`0` modulo, `1` HRW; RFC 9785 adds `2` highest preference and `3` lowest preference), a 2-byte capability bitmap and, for the preference algorithms, the 2-byte preference (0–65535, default 32767). Bitmap bit 1 announces attachment-circuit-influenced election (below); RFC 9785 assigns bit 0 to the Don't Preempt bit.

If the leaves do not all advertise the same algorithm and bitmap, or a route carries no such community, every leaf must use modulo (RFC 8584 §2.2).

**HRW step by step** (RFC 8584 §3.2). For each VNI `V` and each candidate address `Si`, compute a weight:

`Wrand(V, Es, Si) = (1103515245 × ((1103515245 × Si + 12345) XOR D(V, Es)) + 12345) mod 2^31`

`D(V, Es)` is a cyclic redundancy check (CRC-32, top bit dropped) over the 4-byte Ethernet Tag followed by the 10-byte ESI; `Si` uses the low 31 bits of the leaf's address. The leaf with the highest weight is DF, the next highest is backup DF, and a tie goes to the lowest address.

Because each leaf's weight for a VNI does not depend on who else is in the list, removing one leaf changes the DF only for the VNIs that leaf owned; modulo, by contrast, renumbers everyone when `N` changes.

**Preference tie-breaks** (RFC 9785 §4.1). Equal preferences are broken first by the Don't Preempt bit (a leaf advertising it set wins), then by the lowest originating IP address.

The Don't Preempt bit exists for non-revertive operation: when the old DF comes back after a failure, it advertises the current DF's preference in place of its own, so the role does not flip back and cause a second interruption (RFC 9785 §4.3).

FRR 10.4 doesn't take part in this. It sends every capability bit as zero, and its election compares only the preference and then the address ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run). A returning leaf with the higher preference therefore takes the role back.

**Attachment-circuit-influenced election** (RFC 8584 §4). The attachment circuit is the leaf's link to the server. Without this option, a leaf whose link to the server is down for one VLAN can still win that VLAN and black-hole its broadcasts. With it, a leaf is a candidate for a VNI only while it advertises the per-EVI Type 1 route for that segment and VNI; withdrawing that route removes it from the list.

**A gap the DF doesn't close.** Suppose leaf3 hasn't learned h1's address yet, but leaf1 and leaf2 have. leaf3 floods the frame to both. Each of them knows the address, treats the frame as ordinary unicast and delivers it, so h1 gets two copies until leaf3 learns the address. The VXLAN header has no mark that says "this was flooded" ([RFC 8365 §8.3.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.3)).

**The state machine** (RFC 8584 §2.1) has four states: `INIT`, `DF_WAIT`, `DF_CALC` and `DF_DONE`. Segment up moves `INIT` to `DF_WAIT` and starts the DF Wait timer (3 s, RFC 7432 §8.5); the leaf is non-DF meanwhile. Timer expiry moves it to `DF_CALC`, the result moves it to `DF_DONE`. From `DF_DONE`, a received or lost Type 4 route, or a VLAN change, goes straight back to `DF_CALC` without waiting, which is why the surviving leaf takes over at once when the DF withdraws.

</details>

### Reading the output in this lab

`show evpn es detail` on `leaf1` and `leaf2`:

| Field | Meaning |
|---|---|
| `ESI` | `00:11:11:11:11:11:11:11:11:01`; must match on both leaves |
| `DF status` | `df` or `non-df`: this leaf's own result |
| `DF preference` | This leaf's own preference |
| `VTEPs` | Each peer on the segment with its `df_alg` and `df_pref`, as learned from its Route Type 4 |

In `show evpn es`, the `N` in the `Type` column marks a non-DF.

## Choosing the DF by preference

Look at the election as it stands on `leaf2`:

```on:leaf2
show evpn es detail
```

```text
ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Local,Remote
 Interface: bond1
 State: up
 ...
 DF status: non-df
 DF preference: 32767
 VTEPs:
     10.255.0.11 df_alg: preference df_pref: 32767 nh: 268435458
```

`leaf2` is `non-df` at the default preference `32767`, the same as its peer `10.255.0.11`.

With preference `200` on `leaf1` and `100` on `leaf2`, `leaf1` wins DF election and forwards BUM copies to `h1`, while `leaf2` drops them:

```mermaid
flowchart TD
  L3["leaf3 (remote)"] -->|"VXLAN ARP copy"| L1["leaf1 (DF · pref 200)"]
  L3 -->|"VXLAN ARP copy"| L2["leaf2 (non-DF · pref 100)"]
  L1 -->|"forwards BUM"| H1["h1 (bond0)"]
  L2 -.->|"drops BUM"| H1
```

**Predict.** The diagram shows who handles broadcasts. What will `leaf2`, the non-DF, do with unicast Internet Control Message Protocol (ICMP) traffic between `h2` and `h1`? What would change if you gave `leaf2` preference `300` instead?

**Task 1.** Set DF preference `200` on `leaf1`'s `bond1` and `100` on `leaf2`'s `bond1`.

```on:leaf1
configure terminal
interface bond1
 evpn mh es-df-pref 200
exit
end
```

```vendors
eos:
  cmd: |
    interface Port-Channel1
     evpn ethernet-segment
      designated-forwarder election algorithm preference 200
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```on:leaf2
configure terminal
interface bond1
 evpn mh es-df-pref 100
exit
end
```

Inspect the DF election on both leaves:

```on:leaf1
show evpn es detail
```

```text
ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Local,Remote
 Interface: bond1
 State: up
 Bridge port: yes
 Ready for BGP: yes
 VNI Count: 1
 MAC Count: 2
 DF status: df
 DF preference: 200
 Nexthop group: 536870913
 VTEPs:
     10.255.0.12 df_alg: preference df_pref: 100 nh: 268435458
```

```on:leaf2
show evpn es
```

```text
Type: B bypass, L local, R remote, N non-DF
ESI                            Type ES-IF                 VTEPs
00:11:11:11:11:11:11:11:11:01  LRN  bond1                 10.255.0.11
```

The new preferences travel in Route Type 4, so any spine shows them:

```on:spine1
show bgp l2vpn evpn route type es
```

```text
Route Distinguisher: 10.255.0.11:3
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.11]
                    10.255.0.11                   100      0 i
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 200)
Route Distinguisher: 10.255.0.12:3
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.12]
                    10.255.0.12                   100      0 i
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 100)
```

Finally, the data-plane side on the non-DF:

```bash on:leaf2
tc filter show dev bond1 egress
```

```text
filter protocol all pref 1 flower chain 10 handle 0x1
  dst_mac 01:00:00:00:00:00/01:00:00:00:00:00
	action order 1: gact action drop
filter protocol all pref 2 fw chain 0 handle 0x2
	action order 1: gact action goto chain 10
filter protocol all pref 3 fw chain 0 handle 0x1
	action order 1: gact action goto chain 10
```

Run the same on `leaf1`: it has no `pref 3` rule, so BUM from `leaf3` passes to `h1`.

Read the three rules from the bottom up, the way a frame meets them:

- `pref 3` and `pref 2` sit in chain 0 and match on the firewall mark (`fw`, `handle 0x1` or `0x2`). They don't drop anything; they send the frame on to chain 10.
- Chain 10 holds one rule, `pref 1`. It drops a frame whose destination Media Access Control (MAC) address has its lowest first-octet bit set (`01:00:00:00:00:00/01:00:00:00:00:00`). That is the group bit, which every broadcast and multicast address has. Unicast frames fall through chain 10 untouched.

So `leaf2`, with both mark rules, drops BUM from `leaf1` (mark 2) and from `leaf3` (mark 1). `leaf1`, with only the mark-2 rule, drops only BUM from its segment peer.

### Watch the filter work

The counters prove it. Capture on both of `h1`'s bond members, then ping `h1` from `h2` with an empty ARP cache so that the first frame is a broadcast:

```bash on:h1
(timeout 6 tcpdump -lnni eth1 -e arp or icmp > /tmp/e1.txt 2>&1 &)
(timeout 6 tcpdump -lnni eth2 -e arp or icmp > /tmp/e2.txt 2>&1 &)
```

```bash on:h2
ip neigh flush all; ping -c3 -W1 192.168.10.10
```

```bash on:h1
sleep 6; echo "== eth1 (leaf1)"; cat /tmp/e1.txt; echo "== eth2 (leaf2)"; cat /tmp/e2.txt
```

```text
== eth1 (leaf1)
aa:c1:ab:04:d2:50 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 192.168.10.10 tell 192.168.10.20, length 28
aa:c1:ab:c3:93:93 > aa:c1:ab:04:d2:50, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 192.168.10.20: ICMP echo reply, id 2592, seq 1, length 64
...
== eth2 (leaf2)
aa:c1:ab:c3:93:93 > aa:c1:ab:04:d2:50, ethertype ARP (0x0806), length 42: Reply 192.168.10.10 is-at aa:c1:ab:c3:93:93, length 28
aa:c1:ab:04:d2:50 > aa:c1:ab:c3:93:93, ethertype IPv4 (0x0800), length 98: 192.168.10.20 > 192.168.10.10: ICMP echo request, id 2592, seq 1, length 64
...
```

(Timestamps and capture summary lines cut; MAC addresses and ping ids differ per run.)

- **The broadcast arrived once, on `eth1` from `leaf1`.** `leaf3` sent a VXLAN copy to both leaves; `leaf2`'s copy never reached `eth2`.
- **Unicast used the non-DF freely.** In this run the echo requests came down through `leaf2` on `eth2`, and `h1` sent its ARP reply up `eth2` and its echo replies up `eth1`. `h1`'s bond hashes on addresses and ports (`Transmit Hash Policy: layer3+4` in `/proc/net/bonding/bond0`), and `leaf3` spreads unicast toward the segment across both leaves, so the split can differ in your run.

Now look at the counters on `leaf2`:

```bash on:leaf2
tc -s filter show dev bond1 egress | grep -E 'pref|Sent'
```

```text
filter protocol all pref 1 flower chain 10 handle 0x1
	Sent 252 bytes 4 pkt (dropped 4, overlimits 0 requeues 0)
filter protocol all pref 2 fw chain 0 handle 0x2
	Sent 70 bytes 1 pkt (dropped 0, overlimits 0 requeues 0)
filter protocol all pref 3 fw chain 0 handle 0x1
	Sent 966 bytes 11 pkt (dropped 0, overlimits 0 requeues 0)
```

(The duplicate header lines without `handle` are cut.) Before the ping, `pref 1` read `dropped 2`; the ARP broadcast from `h2` added to it. `pref 3` counts every mark-1 frame it passed to chain 10, unicast included; only the BUM among them were dropped. On `leaf1` the same command shows `pref 1` at `dropped 0`: the DF delivers everything from `leaf3`.

In a later run, `leaf1` read `dropped 1` and `leaf2` went from `dropped 1` to `dropped 2`. `leaf1`'s drop dated from before Task 1, when the segment was still settling, and the ping did not change it. (`tc -s filter show dev bond1 egress` without the `grep` prints when the rule was last `used`.)

```show
title: "The vote, then the filter"
text: Simulated, after Task 1, from the outputs above.
simplifies: Spines drawn as plain transit; which bond member and leaf carry each unicast frame depends on hashes and can differ per run.
start:
  ports:
    leaf1:eth3: {text: DF · pref 200, tone: ok}
    leaf2:eth3: {text: non-DF · pref 100, tone: muted}
simulate:
  - caption: Each leaf advertises a Type 4 route for the segment with its preference. The spines reflect it to every leaf. leaf3 holds the routes too (show bgp l2vpn evpn route type es) but has no local link on the segment, so it takes no part in the election.
    send:
      - {path: [leaf1, spine1, leaf2], label: "Type 4 · pref 200", color: "#1971c2", pdu: {proto: BGP EVPN Type 4, ESI: "00:11:..:11:01", Originator: 10.255.0.11, DF alg: 2 (preference), DF pref: 200, ES-Import RT: "11:11:11:11:11:11"}, tag: [DF pref]}
      - {path: [leaf2, spine2, leaf1], label: "Type 4 · pref 100", color: "#1971c2", pdu: {proto: BGP EVPN Type 4, ESI: "00:11:..:11:01", Originator: 10.255.0.12, DF alg: 2 (preference), DF pref: 100, ES-Import RT: "11:11:11:11:11:11"}, tag: [DF pref]}
  - caption: Both leaves run the same election on the same two routes. 200 beats 100, so leaf1 is DF and leaf2 adds the pref 3 rule that drops mark-1 BUM on bond1.
    ports:
      leaf1:eth3: {text: DF · forwards BUM, tone: ok}
      leaf2:eth3: {text: "non-DF · pref 3 added", tone: bad}
  - caption: h2 broadcasts an ARP request. leaf3 sends a VXLAN copy to each leaf; both arrive with mark 1. leaf1 delivers its copy; leaf2's pref 1 rule drops its copy.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "ARP · bcast", color: "#e8590c", pdu: {proto: ARP request, Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.20, Target IP: 192.168.10.10}, tag: [Destination MAC]}
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "ARP · bcast", color: "#e8590c", drop: "non-DF · tc pref 1"}
  - caption: Unicast is never filtered. Here the echo request comes down through leaf2, the non-DF, and h1's reply goes up through leaf1.
    send:
      - {path: [h2, leaf3, spine2, leaf2, h1], label: "echo request", color: "#e8590c"}
      - {path: [h1, leaf1, spine1, leaf3, h2], label: "echo reply", color: "#c2255c", at: 0.9}
```

```show
title: Broadcasts on the DF's link to h1
text: Live. Run h2's ping (after ip neigh flush all) while the card is active; the ARP request appears here and never on leaf2:eth3.
live:
  link: leaf1:eth3
  filter: arp
```

### What happened

Both leaves advertised the DF Election extended community in their Route Type 4, with algorithm `2` (preference) and values `200` (`leaf1`) and `100` (`leaf2`) (RFC 9785). Each leaf independently elected `leaf1` as DF for the segment and put `leaf2` in non-DF state. So `leaf2`'s `bond1` now drops BUM frames from other VTEPs while still carrying unicast. The outcome is the same DF as before, but it no longer depends on which leaf happens to have the lower address.

The whole vote is 8 bytes. Here is the DF Election extended community on `leaf1`'s Route Type 4 after Task 1:

```figure
type: header
title: DF Election extended community on leaf1's Type 4 route after Task 1
note: "Layout from RFC 9785 §3 (extending RFC 8584 §2.2)."
fields:
  - {name: Type, bits: 8, value: "0x06", about: "EVPN extended community"}
  - {name: Sub-Type, bits: 8, value: "0x06", about: "DF Election"}
  - {name: Reserved, short: RSV, bits: 3, value: 0}
  - {name: DF Alg, short: Alg, bits: 5, value: 2, highlight: true, about: "0 modulo, 1 HRW, 2 highest preference, 3 lowest preference"}
  - {name: Bitmap, bits: 16, value: 0, about: "capabilities: bit 0 Don't Preempt, bit 1 AC-influenced election"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: DF Preference, bits: 16, value: 200, highlight: true, about: "0-65535, default 32767; with Alg 2 the highest wins"}
```

In bytes that is `06 06 02 00 00 00 00 c8`; `leaf2`'s differs only in the last two, `00 64` (100). RFC 9785 put the preference in the last two bytes, which RFC 8584 had left reserved, so the community keeps its size and layout.

What protects a mixed segment is the agreement rule: if even one leaf's Type 4 route arrives without the same DF Alg and Bitmap, or without the community at all, every leaf must fall back to modulo (RFC 8584 §2.2).

FRR always advertises algorithm `2`, so two FRR leaves always agree. On a segment shared with another implementation, FRR can't follow that rule, because it has no modulo election to fall back to. If a peer advertises another algorithm, or none, the FRR leaf makes itself non-DF and stops sending BUM traffic to the server ([FRR source](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c), read, not run). If the peer then falls back to modulo and picks the FRR leaf, nobody delivers the broadcasts.

<details class="deeper"><summary>Going deeper: DF election in FRR and on other platforms</summary>

FRR documents only the preference algorithm (`evpn mh es-df-pref`); it offers no modulo or HRW option. SR Linux 25.10 defaults to modulo. It has no `hrw` option, but it does offer `preference` ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)). In a mixed fabric, set every leaf on a segment that includes FRR to preference. RFC 8584 wants the capability bits to match as well, and FRR sends them all as zero, so switch the peer's capabilities off too.

</details>

```quiz
question: "What would happen if you gave leaf2 preference 300 instead of 100?"
choices:
  - text: "leaf2 would become DF for the whole segment, and leaf1 would drop remote BUM toward h1"
    correct: true
    why: "In preference election the highest value wins; FRR elects one DF per segment for all its VNIs."
  - text: "Nothing, because leaf1 has the lower address"
    why: "The address only breaks ties; 300 and 200 aren't tied."
  - text: "leaf2 would be DF only for odd VNIs"
    why: "That's how modulo splits VNIs; FRR runs only preference election, one DF per segment."
```

```quiz
question: "leaf2 is non-DF. h2's unicast echo reply for h1 arrives at leaf2. What does leaf2 do?"
choices:
  - text: "Sends it down bond1 to h1; DF filtering only affects BUM frames"
    correct: true
    why: "The tc filters match multicast-destination frames; unicast passes on both leaves in all-active mode."
  - text: "Drops it, because it isn't the DF"
    why: "Non-DF status only blocks remote BUM toward the segment."
  - text: "Forwards it to leaf1 to deliver"
    why: "leaf2 has its own link to h1 and uses it; there's no peer link."
```

## Summary

- Both leaves get a copy of every remote broadcast. If both passed it on, the server would receive it twice, so the leaves elect exactly one Designated Forwarder.
- The election has no leader and no vote. Every leaf runs the same calculation on the same Type 4 routes, and the results must match.
- Modulo needs no configuration, but it can give one leaf everything, and a change in the number of leaves moves networks that were fine.
- Highest Random Weight moves only the networks of a failed leaf, but you can't choose the winner. Preference lets you choose. FRR then puts all broadcasts of the segment on one leaf.
- FRR runs preference election only. You set 200 on leaf1 and 100 on leaf2, so leaf1 is the forwarder by your choice and not by the lowest-address tie-break.
- The capture proved it: the broadcast reached the server once, through leaf1, while unicast used both leaves.
- On Linux, the election reaches the traffic through filters: the non-forwarder has one rule more, which drops broadcasts from other leaves.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Designated Forwarder (DF) | The one leaf on a segment that forwards broadcast, unknown unicast and multicast traffic down to the server | Why BUM traffic needs one elected forwarder |
| Non-DF | A leaf on the segment that drops such traffic toward the server but still forwards unicast | Why BUM traffic needs one elected forwarder |
| Modulo election | Sort the leaves by address and use the remainder of the network's ID number divided by the number of leaves as the index of the winner | Modulo, Highest Random Weight (HRW), and preference-based DF election |
| Highest Random Weight (HRW) | A hash gives each leaf a weight per network, and the highest weight wins | Modulo, Highest Random Weight (HRW), and preference-based DF election |
| Preference-based election | Each leaf advertises a 16-bit number, and the highest wins | Modulo, Highest Random Weight (HRW), and preference-based DF election |
| DF Election extended community | The tag on a Type 4 route that carries the algorithm, the capabilities and the preference | Modulo, Highest Random Weight (HRW), and preference-based DF election |
| DF election wait timer | The time, 3 seconds by default, in which a new leaf collects its peers' routes before it elects | Modulo, Highest Random Weight (HRW), and preference-based DF election |
| DF filtering | Dropping remote broadcasts on the non-DF only, by the mark that the packet got on arrival | How the election reaches the data plane |
| Split horizon mark | The mark on packets from a peer on the same segment; both leaves drop broadcasts that carry it | How the election reaches the data plane |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-df-election-frr
```

## Security lens

- If two multihomed leaves lose EVPN Route Type 4 visibility of each other (a control-plane partition) while both remain connected to `h1`, both elect themselves DF and duplicate every broadcast and multicast frame to `h1`.
- Notice it: `show evpn es detail` on `leaf1` shows `DF status: df` and no peer under `VTEPs`, while `leaf2` also shows `df`.
- Stop it: run two redundant spine route reflectors over Equal-Cost Multi-Path (ECMP) underlay paths, so a single spine failure cannot partition Route Type 4 visibility.
- One changed leaf is enough to upset the whole segment. RFC 8584 warns that an attacker who can edit one leaf's configuration can set a different algorithm there and so force the others back to modulo ([RFC 8584 §6](https://www.rfc-editor.org/rfc/rfc8584.html#section-6)). With FRR the result is worse: the other leaves stop delivering broadcasts to the server, as described above. Compare the algorithm on all leaves of a segment, not just the DF.

## Further consideration

1. With 500 VLANs on one Ethernet Segment, preference `200` on `leaf1` makes `leaf1` the DF for all 500 VLANs. How does HRW election spread BUM load roughly evenly across `leaf1` and `leaf2` while minimizing disruption on a leaf reboot?
2. How does DF election behave differently in single-active multihoming compared to all-active multihoming?
3. When the old DF comes back after a failure, should it take the role back? What does each choice cost if its link to `h1` keeps flapping?

## Reference

- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5): Designated Forwarder election in EVPN, modulo as the default and the 3-second DF Wait timer
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5): DF election with VXLAN: by host VLAN, or by another ID that all leaves share, as in `VNI mod N`
- [RFC 8584 §2–§4](https://www.rfc-editor.org/rfc/rfc8584.html#section-2): DF election state machine (§2.1); the DF Election extended community (§2.2: type 0x06, sub-type 0x06, Bitmap bit 1 for attachment-circuit-influenced election, and the rule that every leaf falls back to modulo unless all Type 4 routes carry the same DF Alg and Bitmap); Highest Random Weight (HRW, §3, with the weight formula in §3.2); attachment-circuit-influenced election (§4)
- [RFC 9785 §3](https://www.rfc-editor.org/rfc/rfc9785.html#section-3): Preference-Based EVPN Designated Forwarder Election; the DF Election extended community with the 2-octet DF Preference in the last two octets, algorithms 2 and 3, Don't Preempt bit, default preference 32767 (What happened)
- [RFC 9785 §4.1, §4.3](https://www.rfc-editor.org/rfc/rfc9785.html#section-4.1): preference tie-breaks (Don't Preempt, then lowest address) and non-revertive operation
- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5), [§17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2): sharing VLANs among the leaves, and how the failure of a whole leaf is noticed
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5), [§8.3.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.3): which number the election may use, and the brief duplicates of flooded unicast
- [RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2), [§1.3.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.3.1), [§2.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.1), [§3](https://www.rfc-editor.org/rfc/rfc8584.html#section-3), [§6](https://www.rfc-editor.org/rfc/rfc8584.html#section-6): Framework for Ethernet VPN Designated Forwarder Election Extensibility (April 2019): why one forwarder, the weak spots of modulo, the wait timer, where HRW comes from, and the forced fallback
- [RFC 9785 §1.1](https://www.rfc-editor.org/rfc/rfc9785.html#section-1.1), [§3](https://www.rfc-editor.org/rfc/rfc9785.html#section-3): why operators wanted a preference, and why the default is 32767 (June 2025)
- [RFC 9722 §1.3](https://www.rfc-editor.org/rfc/rfc9722.html#section-1.3): Fast Recovery for EVPN Designated Forwarder Election (May 2025): what goes wrong when the wait is too short or too long
- [FRR 10.4 source, zebra_evpn_mh.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_evpn_mh.c): the election behind `evpn mh es-df-pref`, the fixed 3-second wait, and what happens when a peer uses another algorithm; [bgp_evpn_private.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_evpn_private.h): the capability bits sent as zero; [kernel_netlink.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/kernel_netlink.c): the netlink provider ignores the bridge-port update that carries the DF decision
- [Nokia SR Linux data models, v25.10.1, Ethernet Segments](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang): the algorithm types SR Linux offers
- [FRR 10.4 user guide: BGP, EVPN multihoming](https://docs.frrouting.org/en/stable-10.4/bgp.html#evpn-multihoming): preference-based DF election and `evpn mh es-df-pref`
