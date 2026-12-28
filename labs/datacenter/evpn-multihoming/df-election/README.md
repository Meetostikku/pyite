# Designated Forwarder (DF) election

## Before you start

- `dc-evpn-multihoming-esi-type-4-type-1`: Ethernet Segment `es-h1` with Route Type 4 and Route Type 1 signaling. You should know that Type 4 routes let the two leaves find each other, and that the segment has one shared identifier.
- From the lessons on the Layer 2 overlay: a remote leaf sends one copy of a broadcast to every leaf that serves the network.

## Scenario

`leaf1` and `leaf2` now share Ethernet Segment `es-h1` and have discovered each other through Ethernet Virtual Private Network (EVPN) Route Type 4. By default they use modulo election to decide who forwards Broadcast, Unknown Unicast, and Multicast (BUM) frames down `lag1`, which can hand the role to another leaf whenever one joins or leaves. In this lab you switch `es-h1` to deterministic preference-based **Designated Forwarder (DF)** election.

| Node | Ethernet Segment | DF preference | Expected role (BUM) |
|------|------------------|---------------|---------------------|
| `leaf1` (`10.255.0.11`) | `es-h1` | `200` | Designated Forwarder (DF) |
| `leaf2` (`10.255.0.12`) | `es-h1` | `100` | Non-DF backup |

## Concepts for this lab

In lab 2 `leaf1` and `leaf2` discovered each other on `es-h1` through EVPN Route Type 4. Here you use **DF election** to control which leaf forwards BUM traffic down `lag1`. (`dc-reading-evpn-multihoming` covers all multihoming mechanisms.)

### Why BUM traffic needs one elected forwarder

**The problem.** Remote server `h2` sends an Address Resolution Protocol (ARP) broadcast. `leaf3` uses ingress replication (Route Type 3) to send one Virtual Extensible LAN (VXLAN) copy to `leaf1` and one to `leaf2`. If *both* leaves forwarded their copy down `lag1`, `h1` would receive every broadcast and multicast frame twice.

**Why that is worse than untidy.** An Ethernet frame carries no hop limit, so nothing ever removes a copy that ends up in a loop. Request for Comments (RFC) 8584 gives this as the reason that only one leaf may send BUM traffic to a multihomed server ([RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2)).

**The fix.** **DF election** (RFC 7432 §8.5) prevents the duplicates. For each Ethernet Segment and EVPN Instance (EVI), the leaves on the segment elect **exactly one DF**. The DF forwards BUM traffic down `lag1`. Every **non-DF** leaf drops BUM traffic headed toward `lag1`. In All-Active mode, the DF and the non-DF both still forward *unicast* traffic normally.

### Modulo, Highest Random Weight (HRW), and Preference-based DF election

You will meet three DF election algorithms in the EVPN standards. The leaves have no link of their own and no leader, so an election can't work by asking around. Instead every leaf runs the same calculation on the same Type 4 routes, and the results must match ([RFC 8584 §1.2](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.2)). All candidates on an Ethernet Segment must agree on the same one; RFC 8584 requires an automatic fallback to modulo if peers disagree.

**Modulo election** is the default (RFC 7432 §8.5, RFC 8365 §8.1.5), and it needs no configuration:

1. Sort the candidate VXLAN Tunnel Endpoint (VTEP) Internet Protocol (IP) addresses in ascending order, numbered `0..N-1`.
2. Divide the network's ID number by the number of leaves and use the remainder as the index. With the VXLAN Network Identifier (VNI) as the ID, that is `VNI mod N`.

For `VNI 10010` with two leaves (`10.255.0.11` at index `0`, `10.255.0.12` at index `1`), `10010 mod 2 = 0`, so `leaf1` wins. The catch: if a third leaf joins or reboots, `N` changes from `2` to `3`. That reshuffles roughly two-thirds of all Virtual LANs (VLANs) at once (the lesson's own arithmetic, not a figure from the RFCs).

**Which number goes in.** RFC 7432 divides the VLAN number. For VXLAN, RFC 8365 also lets the leaves use the VNI or the number of the EVPN Instance (EVI), as long as all leaves of the segment use the same one ([RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.1.5)). Nokia's Layer 2 guide doesn't say which number SR Linux divides. Here it makes no difference, because VNI 10010 and EVI 10 are both even.

**What modulo is good at, and where it fails.** Taking remainders was meant to share the work, so that each leaf is DF for its own part of the VLANs ([RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5)). RFC 8584 lists the weak spots. If all the numbers are even and there are two leaves, one leaf gets everything. And when one leaf goes away, VLANs that it never served can change hands too ([RFC 8584 §1.3.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.3.1)).

```show
title: Modulo election for VNI 10010
text: The default algorithm, before Task 1 changes it, as leaf1 and leaf2 printed it in a run of this lab.
simplifies: One VNI and one segment. The example assumes that the leaves divide the VNI; Nokia's guide doesn't say which number SR Linux divides. The third leaf is a what-if; this lab has two leaves on es-h1.
scene:
  type: table
  from: "dc-evpn-multihoming-df-election, show ethernet-segments detail before Task 1; python3 for mod"
tables:
  "es-h1 candidates, sorted":
    columns: [index, VTEP, role]
    rows:
      - ["0", 10.255.0.11 (leaf1), ""]
      - ["1", 10.255.0.12 (leaf2), ""]
  "VNI mod N":
    columns: [leaves on es-h1 (N), 10010 mod N, DF is index]
    rows: []
  "both leaves print":
    columns: [field, value]
    rows: []
simulate:
  - caption: "Each leaf learns the other from its Type 4 route, so both build the same list of candidate VTEPs and sort it by address, lowest first."
    mark: {"es-h1 candidates, sorted": {"0": info, "1": info}}
  - caption: "Two leaves, so N = 2. 10010 mod 2 is 0, so index 0, leaf1, is the Designated Forwarder (DF). leaf2 is not."
    tables:
      "VNI mod N": {set: [["2", "0", "0"]]}
      "es-h1 candidates, sorted": {set: [["0", 10.255.0.11 (leaf1), DF], ["1", 10.255.0.12 (leaf2), non-DF]]}
    mark: {"es-h1 candidates, sorted": {"0": ok, "1": muted}}
  - caption: "Neither leaf talks to the other about it, yet both agree: leaf1 and leaf2 each print the same candidate line, with the default (modulo) algorithm in use."
    tables: {"both leaves print": {set: [[Oper DF Election, default], [Candidates, "10.255.0.11 (DF), 10.255.0.12"]]}}
    mark: {"both leaves print": {Candidates: ok}}
  - caption: "The catch: if a third leaf joined es-h1, N would be 3, and 10010 mod 3 is 2. The DF for this VNI would move to the new leaf at index 2, and the same recount happens for every VNI at once. If the leaves divide EVI 10 instead, 10 mod 3 is 1 and the DF would be leaf2 (worked out with python3, not from a run)."
    tables: {"VNI mod N": {set: [["3 (what if)", "2", "2"]]}}
    mark: {"VNI mod N": {"3 (what if)": warn}}
```

**Highest Random Weight (HRW)** (RFC 8584 §3) fixes that churn. It computes a deterministic hash weight over the VNI, the Ethernet Segment Identifier (ESI) and the VTEP address, and elects the highest weight. That spreads BUM load evenly across leaves, and a reboot moves only the failed leaf's VLANs. The price is that you can't choose the winner.

**Preference-based election** (RFC 9785, updating RFC 8584) gives operators explicit control. Each leaf advertises a 16-bit `preference-value` inside the **DF Election Extended Community** on its Route Type 4. The highest preference wins (`200 > 100` here). Ties are broken by the lowest VTEP IP (the fold below has the full tie-break).

**Why add a manual method?** The automatic ones give you no say in who wins. RFC 9785 names the use case. Before maintenance on a leaf, an operator wants an easy way to move the DF role elsewhere ([RFC 9785 §1.1](https://www.rfc-editor.org/rfc/rfc9785.html#section-1.1)). With preference, that means changing one number on one leaf. The price is balance, because one leaf then carries the BUM traffic of the whole segment.

**A trap in the numbers.** The default preference is 32767, the middle of the range, which leaves room above and below ([RFC 9785 §3](https://www.rfc-editor.org/rfc/rfc9785.html#section-3)). Both values in this lab are below it. A third leaf that used preference with the default value would beat leaf1's 200. One left on the default algorithm would send every leaf back to modulo.

**Timing.** RFC 7432 §8.5 specifies a **DF election wait timer**, `3 seconds` by default, so that a new leaf can receive its peers' Ethernet Segment routes before it elects. (The lesson's own reasoning: a leaf that elected too early could briefly act as DF alongside another.) The new leaf advertises its Route Type 4 and waits 3 seconds for its peers' Type 4 routes before running the election.

Failure works the other way. When the DF fails and withdraws its Route Type 4, the surviving non-DF (`leaf2`) elects again at once, without that wait, and picks itself. SR Linux then runs an activation timer, 3 seconds by default, before the leaf takes up the role and resumes BUM forwarding to `h1` ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)).

**What the wait trades.** If it is too short, two leaves can both act as DF for a moment, which means duplicates and possibly loops. If it is too long, traffic is lost while nobody forwards it. RFC 9722 describes both problems and lets the leaves agree on a clock time for the handover instead ([RFC 9722 §1.3](https://www.rfc-editor.org/rfc/rfc9722.html#section-1.3)). The wait starts when the segment comes up, and a Type 4 route that arrives meanwhile doesn't restart it ([RFC 8584 §2.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.1)).

After a boot, SR Linux also waits for a boot timer, 10 seconds by default, before it elects ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)).

A leaf that loses power can't withdraw anything. Its routes go away when a peer finds its Border Gateway Protocol (BGP) session dead, which Bidirectional Forwarding Detection (BFD) can speed up ([RFC 7432 §17.2](https://www.rfc-editor.org/rfc/rfc7432.html#section-17.2)).

```show
title: Preference election, then the DF fails
text: Simulated. After Task 1, leaf1 has preference 200 and leaf2 has 100.
tables:
  "es-h1 candidates":
    columns: [VTEP, preference, role]
    rows:
      - [10.255.0.11, "200", DF]
      - [10.255.0.12, "100", non-DF]
simulate:
  - caption: Each leaf's Type 4 carries the DF Election extended community with its preference. Both run the same comparison, and 200 beats 100, so leaf1 is DF.
    send:
      - {path: [leaf1, spine1, leaf2], label: "type 4 · pref 200", color: "#1c7ed6"}
      - {path: [leaf2, spine1, leaf1], label: "type 4 · pref 100", color: "#1c7ed6", at: 0.3}
    ports: {leaf1:e1-3: {text: DF, tone: ok}, leaf2:e1-3: {text: non-DF, tone: muted}}
  - caption: leaf1's link to h1 fails, so leaf1 withdraws its Type 4 route for es-h1.
    links: {leaf1:e1-3: down}
    send: [{path: [leaf1, spine2, leaf2], label: "WITHDRAW type 4", color: "#c92a2a"}]
    tables: {"es-h1 candidates": {del: [10.255.0.11]}}
  - caption: leaf2 is the only candidate left and picks itself as DF. After its activation timer (3 seconds by default), broadcasts from h2 reach h1 through leaf2.
    ports: {leaf1:e1-3: null, leaf2:e1-3: {text: DF, tone: ok}}
    tables: {"es-h1 candidates": {set: [[10.255.0.12, "100", DF]]}}
    send: [{path: [h2, leaf3, spine2, leaf2, h1], label: "ARP · bcast", color: "#e8590c"}]
```

The same election in a run of this lab, after Task 1 and while `leaf1`'s link to `h1` went down and came back:

```show
title: Preference election in a real run, and the DF failing over
text: show ethernet-segments detail on leaf1 and leaf2 after Task 1, after leaf1 e1-3 went down, and after it came back up.
simplifies: The segment's other fields are cut; leaf2's preference comes from its Type 4 route as leaf1 received it, leaf1's 200 from Task 1.
scene:
  type: table
  from: "dc-evpn-multihoming-df-election, show ethernet-segments detail and bgp evpn route-type 4"
tables:
  "es-h1 candidates":
    columns: [VTEP, preference, role]
    rows:
      - [10.255.0.11 (leaf1), "200", DF]
      - [10.255.0.12 (leaf2), "100", non-DF]
  "show ethernet-segments":
    columns: [leaf, segment state, Candidates line]
    rows:
      - [leaf1, up, "10.255.0.11 (DF), 10.255.0.12"]
      - [leaf2, up, "10.255.0.11 (DF), 10.255.0.12"]
simulate:
  - caption: "After Task 1 both leaves show DF Election preference. leaf2's Type 4 route carries df-election::DF-Type:Preference/DP:0/DF-Preference:100; leaf1 advertises 200. Highest wins, so leaf1 stays DF."
    mark: {"es-h1 candidates": {10.255.0.11 (leaf1): ok}}
  - caption: "leaf1's link to h1 goes down. leaf1's segment goes down with it and leaf1 withdraws its Type 4 route: leaf2 holds no Type 4 route from leaf1 any more."
    tables:
      "show ethernet-segments": {set: [[leaf1, down, "10.255.0.12 (DF)"]]}
      "es-h1 candidates": {del: [10.255.0.11 (leaf1)]}
    mark: {"show ethernet-segments": {leaf1: {segment state: bad}}}
  - caption: "leaf2 is the only candidate left, and 6 s after the link went down it already lists itself as DF, with its 3 s activation timer still counting down."
    tables:
      "show ethernet-segments": {set: [[leaf2, up, "10.255.0.12 (DF)"]]}
      "es-h1 candidates": {set: [[10.255.0.12 (leaf2), "100", DF]]}
    mark: {"show ethernet-segments": {leaf2: ok}, "es-h1 candidates": {10.255.0.12 (leaf2): ok}}
  - caption: "The link comes back. DP:0 means leaf1 doesn't ask its peers to refrain from preempting it (no Don't Preempt), so the election is revertive and its 200 wins again: 25 s after the link went down, leaf2 prints 10.255.0.11 (DF) once more."
    tables:
      "es-h1 candidates": {set: [[10.255.0.11 (leaf1), "200", DF], [10.255.0.12 (leaf2), "100", non-DF]]}
      "show ethernet-segments": {set: [[leaf1, up, "10.255.0.11 (DF), 10.255.0.12"], [leaf2, up, "10.255.0.11 (DF), 10.255.0.12"]]}
    mark: {"es-h1 candidates": {10.255.0.11 (leaf1): ok}}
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

On SR Linux this is the non-revertive option. It is off by default, though Nokia calls it desirable in most cases because it spares traffic a second hit ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).

**Attachment-circuit-influenced election** (RFC 8584 §4). The attachment circuit is the leaf's link to the server. Without this option, a leaf whose link to the server is down for one VLAN can still win that VLAN and black-hole its broadcasts. With it, a leaf is a candidate for a VNI only while it advertises the per-EVI Type 1 route for that segment and VNI; withdrawing that route removes it from the list. SR Linux has this on by default ([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)).

**A gap the DF doesn't close.** Suppose leaf3 hasn't learned h1's address yet, but leaf1 and leaf2 have. leaf3 floods the frame to both. Each of them knows the address, treats the frame as ordinary unicast and delivers it, so h1 gets two copies until leaf3 learns the address. The VXLAN header has no mark that says "this was flooded" ([RFC 8365 §8.3.3](https://www.rfc-editor.org/rfc/rfc8365.html#section-8.3.3)).

**The state machine** (RFC 8584 §2.1) has four states: `INIT`, `DF_WAIT`, `DF_CALC` and `DF_DONE`. Segment up moves `INIT` to `DF_WAIT` and starts the DF Wait timer (3 s, RFC 7432 §8.5); the leaf is non-DF meanwhile. Timer expiry moves it to `DF_CALC`, the result moves it to `DF_DONE`. From `DF_DONE`, a received or lost Type 4 route, or a VLAN change, goes straight back to `DF_CALC` without waiting, which is why the surviving leaf takes over at once when the DF withdraws.

</details>

### Reading the `show` output in this lab

In `show system network-instance ethernet-segments detail` on `leaf1` and `leaf2`:

| Field | Meaning |
|---|---|
| `ESI` | `00:11:11:11:11:11:11:11:11:01`, the segment's identifier; must match on both leaves |
| `Multi-homing` / `Oper Multi-homing` | Configured vs operational redundancy mode (`all-active`) |
| `DF Election` / `Oper DF Election` | Configured vs active algorithm (`preference`; falls back to `default` modulo if peers disagree) |
| `Candidates` | `10.255.0.11 (DF), 10.255.0.12` — lists every VTEP discovered via Route Type 4 and marks the elected `(DF)` |

## Choosing the DF by preference

With `preference-value 200` on `leaf1` and `100` on `leaf2`, `leaf1` wins DF election and forwards BUM copies to `h1`, while `leaf2` drops them:

```mermaid
flowchart TD
  L3["leaf3 (remote)"] -->|"VXLAN ARP copy"| L1["leaf1 (DF · pref 200)"]
  L3 -->|"VXLAN ARP copy"| L2["leaf2 (non-DF · pref 100)"]
  L1 -->|"forwards BUM"| H1["h1 (bond0)"]
  L2 -.->|"drops BUM"| H1
```

**Predict.** The diagram shows who handles broadcasts. What will `leaf2`, the non-DF, do with unicast Internet Control Message Protocol (ICMP) traffic between `h2` and `h1`? And will Task 1 change the DF at all, given what the modulo rule picks for VNI `10010`?

**Task 1.** Configure preference-based DF election on `es-h1` with `preference-value 200` on `leaf1` and `preference-value 100` on `leaf2`.

```on:leaf1
enter candidate
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm type preference
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm preference-alg preference-value 200
commit now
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
enter candidate
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm type preference
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm preference-alg preference-value 100
commit now
```

Inspect the DF election state on `leaf1` and `leaf2`:

```on:leaf1
show system network-instance ethernet-segments detail
```

```text
Name                 : es-h1
ESI                  : 00:11:11:11:11:11:11:11:11:01
Multi-homing         : all-active          Oper Multi-homing : all-active
DF Election          : preference          Oper DF Election  : preference
Network-instances:
    tenant-a
     Candidates : 10.255.0.11 (DF), 10.255.0.12
     Interface : lag1.0
```

```on:leaf2
show system network-instance ethernet-segments detail
```

Both leaves print the same candidate line, `10.255.0.11 (DF), 10.255.0.12`: each runs the election on its own, from the same Type 4 routes, and they agree. Before the task the line was the same, with `DF Election: default`: the modulo rule had already picked `leaf1`.

Task 1 doesn't change the winner here; it makes the choice an explicit, configured one. It isn't a lock, though. If leaf1 reboots, leaf2 takes over until leaf1 is back, and a third leaf would have to be given a lower preference to stay out of the way.

See what `leaf1` learned from `leaf2`, the Type 4 (Ethernet Segment) route that carries the vote:

```on:leaf1
show network-instance default protocols bgp routes evpn route-type 4 detail
```

```text
Route Distinguisher: 10.255.0.12:0
ESI                : 00:11:11:11:11:11:11:11:11:01
Originating Router : 10.255.0.12
neighbor           : 10.255.0.1
  Path 1: <Best,Valid,Used,>
    BGP next-hop      : 10.255.0.12
    Communities       : [df-election::DF-Type:Preference/DP:0/DF-Preference:100/AC:1, target:11:11:11:11:11:11]
```

(Output shortened; a second copy arrives through `spine2`.)

- **`df-election::DF-Type:Preference/.../DF-Preference:100`** is the DF Election Extended Community of RFC 8584, with the algorithm and the 2-octet preference that RFC 9785 adds. `leaf2` says "preference algorithm, my value is 100"; `leaf1` says 200, so `leaf1` wins. Equal values would be broken first by the Don't Preempt bit, then by the lowest IP address (RFC 9785 §4.1).
- **`DP:0`** is the "Don't Preempt" capability (RFC 9785) switched off: if `leaf1` fails and comes back, it takes the DF role back.
- **`AC:1`** is the attachment-circuit capability bit of RFC 8584, which turns on the attachment-circuit-influenced election: a leaf whose `lag1` is down is left out of the election.
- **`target:11:11:11:11:11:11`** is the Ethernet Segment (ES) Import Route Target, built from the high-order 6 octets of the ESI value `11:11:11:11:11:11:11:11:01` (RFC 7432 §7.6). Only leaves attached to that segment import it: `leaf3` holds no Type 4 routes at all.

Now watch it work. Start a capture on both of `h1`'s bond members, then ping `h1` from `h2` with an empty ARP cache:

```bash on:h1
(timeout 5 tcpdump -lnni eth1 -e arp or icmp > /tmp/e1.txt 2>&1 &)
(timeout 5 tcpdump -lnni eth2 -e arp or icmp > /tmp/e2.txt 2>&1 &)
```

```bash on:h2
ip neigh flush all; ping -c3 -W1 192.168.10.10
```

```bash on:h1
sleep 5; echo "== eth1 (leaf1)"; cat /tmp/e1.txt; echo "== eth2 (leaf2)"; cat /tmp/e2.txt
```

```text
== eth1 (leaf1)
aa:c1:ab:97:bb:90 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 60: Request who-has 192.168.10.10 tell 192.168.10.20, length 46
aa:c1:ab:97:bb:90 > aa:c1:ab:1b:32:93, ethertype IPv4 (0x0800), length 98: 192.168.10.20 > 192.168.10.10: ICMP echo request, id 2499, seq 1, length 64
aa:c1:ab:1b:32:93 > aa:c1:ab:97:bb:90, ethertype IPv4 (0x0800), length 98: 192.168.10.10 > 192.168.10.20: ICMP echo reply, id 2499, seq 1, length 64
... (seq 2 and 3 the same)
== eth2 (leaf2)
aa:c1:ab:1b:32:93 > aa:c1:ab:97:bb:90, ethertype ARP (0x0806), length 42: Reply 192.168.10.10 is-at aa:c1:ab:1b:32:93, length 28
```

(Timestamps and the capture summary lines cut; Media Access Control (MAC) addresses and ping ids differ per run.)

- **The broadcast came down once, through `leaf1`.** `leaf3` sent a copy to each leaf; only the DF passed its copy down the segment. `eth2` saw no request at all.
- **Unicast doesn't care about the DF.** `h1`'s ARP reply left through `eth2` toward `leaf2`, a non-DF, and was delivered: the bond's hash put that frame on `eth2` and the echo replies on `eth1`. The split is per deploy: in another run the ARP reply left by `eth1` and the three echo replies by `eth2`, and were delivered just the same. In all-active mode both leaves carry unicast in both directions.

```show
title: "One broadcast in, one copy down the segment"
text: Simulated, after Task 1, from the capture above.
simplifies: Spines drawn as plain transit; the bond's choice of member link for each of h1's frames comes from its hash and can differ per run.
start:
  ports:
    leaf1:e1-3: {text: DF · pref 200, tone: ok}
    leaf2:e1-3: {text: non-DF · pref 100, tone: muted}
simulate:
  - caption: h2 broadcasts an ARP request for 192.168.10.10. leaf3 replicates it, one VXLAN copy to each VTEP in its flood list.
    send:
      - {path: [h2, leaf3, spine1, leaf1], label: "ARP · bcast", color: "#e8590c", pdu: {proto: ARP request, Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.20, Target IP: 192.168.10.10}, tag: [Target IP]}
      - {path: [h2, leaf3, spine2, leaf2], label: "ARP · bcast", color: "#e8590c"}
  - caption: leaf1, the DF, sends its copy down lag1 to h1. leaf2, the non-DF, drops its copy before lag1. h1 sees the request once, on eth1.
    send:
      - {from: leaf1, to: h1, label: "ARP · bcast", color: "#e8590c"}
      - {from: leaf2, to: h1, label: "ARP · bcast", color: "#e8590c", drop: "non-DF: no BUM to ES"}
  - caption: h1's unicast ARP reply hashes onto eth2, toward the non-DF leaf2, which forwards it normally to leaf3 and h2.
    send:
      - {path: [h1, leaf2, spine2, leaf3, h2], label: "ARP reply", color: "#c2255c", pdu: {proto: ARP reply, Sender IP: 192.168.10.10, Destination MAC: "h2's MAC"}, tag: [Sender IP]}
  - caption: The echo requests and replies are unicast too and use whichever member and leaf the hashes pick; in this run, eth1 and leaf1.
    send:
      - {path: [h2, leaf3, spine1, leaf1, h1], label: "echo request", color: "#e8590c"}
      - {path: [h1, leaf1, spine1, leaf3, h2], label: "echo reply", color: "#c2255c", at: 0.9}
```

```show
title: Broadcasts on the DF's link to h1
text: Live. Run h2's ping (after ip neigh flush all) while the card is active; compare with leaf2's link, which carries no broadcast copies.
live:
  link: leaf1:e1-3
  filter: arp
```

### What happened

Both leaves advertised the DF Election Extended Community in their Route Type 4 updates, with `alg = preference` and values `200` (`leaf1`) and `100` (`leaf2`) (RFC 9785). Each leaf independently elected `leaf1` (`10.255.0.11`) as DF for EVI `10` and put `leaf2` in non-DF state for BUM. That stops duplicate broadcasts to `h1` while both links stay active for unicast.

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
  - {name: Bitmap, bits: 16, value: "0x4000", about: "capabilities: bit 0 Don't Preempt, bit 1 AC-influenced election; AC:1 in the output sets bit 1 (bits count from the left)"}
  - {name: Reserved, bits: 8, value: 0}
  - {name: DF Preference, bits: 16, value: 200, highlight: true, about: "0-65535, default 32767; with Alg 2 the highest wins"}
```

In bytes that is `06 06 02 40 00 00 00 c8`; `leaf2`'s differs only in the last two, `00 64` (100). The `40` is the `AC:1` from the output: RFC 8584 numbers the bitmap's bits from the left, so bit 1 is the second-highest bit of the first bitmap byte. RFC 9785 put the preference in the last two bytes, which RFC 8584 had left reserved, so the community keeps its size and layout.

What protects a mixed segment is the agreement rule: if even one leaf's Type 4 route arrives without the same DF Alg and Bitmap, or without the community at all, every leaf must fall back to modulo (RFC 8584 §2.2). That is why both leaves must be configured for the preference algorithm, not just the one you want to win.

<details class="deeper"><summary>Going deeper: DF election algorithms in SR Linux</summary>

SR Linux defaults to RFC 7432 / RFC 8365 modulo election. RFC 8584's `hrw` isn't available in release 25.10, but RFC 9785's `preference` is. The data model has one more type, manual, where you list the EVI ranges for which a leaf is DF ([Nokia data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang)). If two peers accidentally configure *different* DF election algorithms, RFC 8584 requires both sides to fall back to modulo, so they agree rather than electing two DFs.

</details>

```quiz
question: "After Task 1, h2 sends an ARP broadcast and h1 replies with a unicast echo reply. What does leaf2 (non-DF) do?"
choices:
  - text: "Drops its copy of the broadcast toward lag1, but forwards unicast normally"
    correct: true
    why: "DF election only governs BUM traffic going down the segment; in all-active mode both leaves carry unicast."
  - text: "Drops both the broadcast and the unicast"
    why: "Blocking unicast too would be single-active mode; here both links stay active for unicast."
  - text: "Forwards both, because leaf1 is also forwarding"
    why: "Then h1 would get every broadcast twice, exactly what the DF prevents."
```

```quiz
question: "With modulo election on the VNI, a third leaf joins es-h1. What happens to the DF for most VNIs?"
choices:
  - text: "Many change, because each VNI is now taken mod 3 instead of mod 2"
    correct: true
    why: "Changing N reshuffles roughly two-thirds of the VNIs, which is why HRW and preference election exist."
  - text: "Nothing changes for existing VNIs"
    why: "Modulo has no memory; every VNI is recomputed with the new candidate count."
  - text: "The new leaf becomes DF for every VNI"
    why: "Its index in the sorted list decides, and it gets roughly a third of the VNIs, not all."
```

## Summary

- Both leaves get a copy of every remote broadcast. If both passed it on, the server would receive it twice, so the leaves elect exactly one Designated Forwarder.
- The election has no leader and no vote. Every leaf runs the same calculation on the same Type 4 routes, and the results must match.
- Modulo needs no configuration, but it can give one leaf everything, and a change in the number of leaves moves networks that were fine.
- Highest Random Weight moves only the networks of a failed leaf, but you can't choose the winner. Preference lets you choose, and puts all broadcasts of the segment on one leaf.
- You set preference 200 on leaf1 and 100 on leaf2. The winner was the same as before, but now it is an explicit choice.
- The capture proved it: the broadcast reached the server once, through leaf1, while unicast used both leaves.
- When the forwarder fails, the other leaf elects again at once, and SR Linux then runs its activation timer, 3 seconds by default, before that leaf forwards broadcasts.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Designated Forwarder (DF) | The one leaf on a segment that forwards broadcast, unknown unicast and multicast traffic down to the server | Why BUM traffic needs one elected forwarder |
| Non-DF | A leaf on the segment that drops such traffic toward the server but still forwards unicast | Why BUM traffic needs one elected forwarder |
| Modulo election | Sort the leaves by address and use the remainder of the network's ID number divided by the number of leaves as the index of the winner | Modulo, Highest Random Weight (HRW), and Preference-based DF election |
| Highest Random Weight (HRW) | A hash gives each leaf a weight per network, and the highest weight wins | Modulo, Highest Random Weight (HRW), and Preference-based DF election |
| Preference-based election | Each leaf advertises a 16-bit number, and the highest wins | Modulo, Highest Random Weight (HRW), and Preference-based DF election |
| DF Election extended community | The tag on a Type 4 route that carries the algorithm, the capabilities and the preference | Modulo, Highest Random Weight (HRW), and Preference-based DF election |
| DF election wait timer | The time, 3 seconds by default, in which a new leaf collects its peers' routes before it elects | Modulo, Highest Random Weight (HRW), and Preference-based DF election |
| Activation timer | The time, 3 seconds by default on SR Linux, that a newly elected leaf waits before it takes up the role | Modulo, Highest Random Weight (HRW), and Preference-based DF election |
| Don't Preempt | The capability by which a leaf asks not to be displaced; when it is off, a returning leaf takes the role back | Choosing the DF by preference |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-df-election
```

## Security lens

- If two multihomed leaves lose EVPN Route Type 4 visibility of each other (a control-plane partition) while both remain connected to `h1`, both elect themselves DF and duplicate every broadcast and multicast frame to `h1`.
- Notice it: `show system network-instance ethernet-segments detail` on `leaf1` lists only `10.255.0.11 (DF)` without `10.255.0.12` as a candidate.
- Stop it: run dual redundant spine Route Reflectors over Equal-Cost Multi-Path (ECMP) loopbacks so a single spine failure cannot partition Route Type 4 visibility.
- One changed leaf is enough to upset the whole segment. RFC 8584 warns that an attacker who can edit one leaf's configuration can set a different algorithm there and so force the others back to modulo ([RFC 8584 §6](https://www.rfc-editor.org/rfc/rfc8584.html#section-6)). Compare the algorithm on all leaves of a segment, not just the DF.

## Further consideration

1. With 500 VLANs on one Ethernet Segment, setting `preference-value 200` on `leaf1` makes `leaf1` the DF for all 500 VLANs. How does HRW election spread BUM load roughly evenly across `leaf1` and `leaf2` while minimizing disruption on a leaf reboot?
2. How does DF election behave differently in Single-Active multihoming compared to All-Active multihoming?
3. When the old DF comes back after a failure, should it take the role back? What does each choice cost if its link to `h1` keeps flapping?

## Background

This section is history. The lab doesn't depend on it.

- **Modulo** came with EVPN itself, in RFC 7432 (February 2015). RFC 8584 listed its weak spots in April 2019.
- **HRW** is borrowed. RFC 8584 says HRW was first proposed for Internet caching and proxy-server load balancing, where it maps each object name to a server, and its reference list gives D. Thaler and C. Ravishankar, February 1998 ([RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584.html#section-3)).
- **Preference** was published in June 2025 as RFC 9785, a month after RFC 9722 and its synchronized handover.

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
- [Nokia SR Linux 25.10, VPN Services Guide, "EVPN for Layer 2 ELAN services"](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), section EVPN Layer 2 multihoming: `df-election` configuration, the non-revertive option, and attachment-circuit-influenced election
- [Nokia SR Linux data models, v25.10.1, Ethernet Segments](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/system/srl_nokia-system-network-instance-bgp-evpn-ethernet-segments.yang): the algorithm types, and the activation and boot timers with their defaults
- [RFC 8584 §2.2 as text](https://www.rfc-editor.org/rfc/rfc8584.txt): the bitmap's Bit 0 "corresponds to Bit 24" of the community, so bits count from the left (the `40` byte in What happened)
