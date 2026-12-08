# Deterministic DIS election and pre-emption

## Scenario

All three routers (`r1`, `r2`, and `r3`) now form a full mesh of Level 2 Intermediate System to Intermediate System (IS-IS) adjacencies on the shared Local Area Network (LAN) `10.0.10.0/24`. Because every router is still at the default priority `64`, whichever container happened to get the highest Media Access Control (MAC) address won the Designated Intermediate System (DIS) role. In this lab you make `r2` the deterministic DIS with priority `100` and watch immediate pre-emption and pseudonode handover.

| Node | Platform | Priority (start) | Shared LAN interface |
|------|----------|------------------|----------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `64` | `e1-1` `10.0.10.1/24` → sw1 |
| `r2` | FRRouting (FRR) | `64` → `100` | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | `64` | `eth1` `10.0.10.3/24` → sw1 |

## Concepts for this lab

In the previous lab (`isis-broadcast-dis-lan-dis-pseudonode`, and reading lesson `isis-reading-broadcast-dis`), all three routers formed a full mesh of `Up` adjacencies on `10.0.10.0/24` and elected a DIS to originate the LAN's pseudonode Link State Protocol Data Unit (LSP). This lab focuses on **pre-emptive DIS election** and **pseudonode handover**.

**Priority and SNPA tie-breaking.** Leaving every router at the default priority `64` hands the DIS role to whichever interface draws the highest 6-byte MAC address — its Subnetwork Point of Attachment (SNPA). In container or virtualized environments, MAC addresses can change across rebuilds or line-card replacements, causing the pseudonode owner to shift unpredictably. Configuring an explicit priority (`0–127`, carried as a 7-bit integer in every LAN Hello) makes DIS ownership deterministic: setting `r2` to `100` beats every default `64` router while leaving headroom up to `127` for an emergency override. Priority is also set **per level** (`level-1` or `level-2`), so a Level 1/2 router can be DIS for one level without taking over the other.

Step through the MAC lottery, and what an explicit priority does to it:

```show
title: From a MAC lottery to a chosen DIS
text: All three routers start at priority 64 on sw1. The MAC addresses are examples.
simplifies: MAC addresses are made up and shortened; one Hello per router stands for the whole election.
tables:
  "Election on sw1":
    columns: [router, priority, MAC (example)]
    rows:
      - [r1, "64", "…:3a"]
      - [r2, "64", "…:51"]
      - [r3, "64", "…:c7"]
simulate:
  - caption: With every priority at 64, the highest MAC address wins. Here that is r3, but only because of how its MAC address happened to be drawn.
    send:
      - {path: [r1, sw1, r3], label: "IIH prio 64", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0001", Priority: "64", "Holding Time": "27 s"}}
      - {path: [r2, sw1, r3], label: "IIH prio 64", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "64", "Holding Time": "30 s"}}
    ports: {r3:eth1: {text: DIS (by MAC), tone: warn}}
  - caption: Rebuild the lab and the containers draw new MAC addresses. Now r1 has the highest, so r1 is DIS and owns the pseudonode. Nothing in the configuration changed.
    ports: {r3:eth1: null, r1:e1-1: {text: DIS (by MAC), tone: warn}}
    tables: {"Election on sw1": {set: [[r1, "64", "…:f2 (new)"]]}}
  - caption: Give r2 priority 100 for Level 2. Priority is compared before MAC, so r2 wins whatever MAC addresses are drawn, and 127 is still free for an emergency override.
    send: [{path: [r2, sw1, r1], label: "L2 IIH prio 100", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "Holding Time": "30 s"}}]
    ports: {r1:e1-1: null, r2:eth1: {text: DIS (prio 100), tone: ok}}
    tables: {"Election on sw1": {set: [[r2, "100", "…:51"]]}}
```

**Immediate pre-emption and pseudonode handover.** Unlike Open Shortest Path First (OSPF) — where raising a router's priority does nothing until the current Designated Router (DR) fails — IS-IS DIS election is **strictly pre-emptive**: every router reruns the election each time it sends or receives a LAN Hello, so a higher priority wins at once (Request for Comments, RFC 1142 §8.4.4).

The moment `r2` raises its priority to `100`, four events happen in sequence:
1. `r2` multicasts a Level 2 LAN Intermediate System Hello (L2 LAN IIH) advertising `Priority: 100` and stamping `LAN ID` with its own `0000.0000.0002.<cid>`.
2. `r1` and `r3` immediately accept `r2` as DIS, update the `LAN ID` in their own Hellos, and regenerate their router LSPs (`r1.00-00` and `r3.00-00`) so Type-Length-Value (TLV) 22 points to `0000.0000.0002.<cid>`.
3. `r2` originates a new pseudonode LSP (`r2.<cid>-00`) listing all three routers (`r1`, `r2`, and `r3`) at `Metric: 0`.
4. The old DIS **purges** its retired pseudonode LSP by flooding a copy with `Remaining Lifetime = 0` and `Checksum = 0`.

Step through those four events with `r1`'s view of the LAN. The old DIS is drawn as `r3`; in your lab
it's whichever router won the MAC lottery:

```show
title: r2 pre-empts and the pseudonode changes hands
text: The table is r1's LSDB entries for the LAN.
simplifies: Circuit IDs written as cid; the old DIS is shown as r3, and LSP floods are drawn once per receiver.
start:
  ports: {r3:eth1: {text: DIS, tone: ok}}
tables:
  "r1's LSDB for the LAN":
    columns: [LSP, contents]
    rows:
      - [r3.cid-00, "r1 r2 r3 at 0"]
      - [r1.00-00 TLV 22, "→ r3.cid"]
simulate:
  - caption: r2 multicasts a Level 2 LAN Hello with Priority 100 and LAN ID 0000.0000.0002.cid, naming itself as DIS.
    send:
      - {path: [r2, sw1, r1], label: "IIH prio 100, LAN ID r2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "Holding Time": "30 s", "LAN ID": "0000.0000.0002.<cid>"}}
      - {path: [r2, sw1, r3], label: "IIH prio 100, LAN ID r2", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "Holding Time": "30 s", "LAN ID": "0000.0000.0002.<cid>"}}
  - caption: r1 and r3 accept r2 at once. They change the LAN ID in their own Hellos and regenerate their router LSPs so TLV 22 points at r2's pseudonode.
    ports: {r3:eth1: null, r2:eth1: {text: DIS, tone: ok}}
    send: [{path: [r1, sw1, r2], label: "LSP r1.00-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r1.00-00"}}]
    tables: {"r1's LSDB for the LAN": {set: [[r1.00-00 TLV 22, "→ r2.cid"]]}}
  - caption: r2 originates its new pseudonode LSP, listing r1, r2 and r3 at metric 0.
    send: [{path: [r2, sw1, r1], label: "LSP r2.cid-00", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.cid-00"}}]
    tables: {"r1's LSDB for the LAN": {set: [[r2.cid-00, "r1 r2 r3 at 0"]]}}
  - caption: The old DIS purges its pseudonode LSP with Remaining Lifetime 0 and Checksum 0. r1 keeps the empty header for now.
    send: [{path: [r3, sw1, r1], label: "r3.cid-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.cid-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
    tables: {"r1's LSDB for the LAN": {set: [[r3.cid-00, "purged, Checksum 0"]]}}
```

**Why purged LSPs linger for 60 seconds.** International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.16 does not delete a purged LSP from the Link-State Database (LSDB) immediately. Instead, every router retains the zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)** so any delayed copy of the old pseudonode still bouncing around the network cannot resurrect it.

Step through the 60 seconds, including a late copy that tries to bring the old pseudonode back:

```show
title: ZeroAgeLifetime stops a stale copy
text: r1 has just received the purge of the old pseudonode LSP.
simplifies: Seconds squeezed into steps; the late copy is drawn as coming from r3 across sw1, standing for any delayed frame.
tables:
  "r1's entry for the old pseudonode LSP":
    columns: [field, value]
    rows:
      - [Remaining Lifetime, "0"]
      - [Checksum, "0"]
      - [held for, "60 s"]
simulate:
  - caption: r1 keeps the purged header, sequence number and all, and counts 60 s down. FRR shows this countdown in brackets, such as (53).
    tables: {"r1's entry for the old pseudonode LSP": {set: [[held for, "53 s left"]]}}
  - caption: A delayed copy of the old pseudonode LSP arrives, with the same sequence number and a non-zero lifetime.
    send: [{path: [r3, sw1, r1], label: "old r3.cid-00 (late)", color: "#c92a2a"}]
  - caption: With equal sequence numbers, a copy with lifetime 0 counts as newer, so r1 keeps its purged header and throws the late copy away. Had r1 deleted the entry at once, the late copy would have been installed, and a dead pseudonode would be back in the map.
    ports: {r1:e1-1: {text: late copy ignored, tone: ok}}
  - caption: After 60 s r1 deletes the header for good. Any copy still in flight is long gone by then.
    tables: {"r1's entry for the old pseudonode LSP": {set: [[held for, "deleted"]]}}
```

In `show` output right after pre-emption, SR Linux prints the purged entry with `Checksum: 0`, while FRR prints `Chksum 0x0000` alongside a parenthesized countdown such as `(53)` until the 60 seconds expire. At the same time, `show isis interface eth1` on `r2` flips to `LAN Priority: 100, is DIS` and reveals the 1-byte hex `Circuit Id` (such as `0x97`) that becomes the pseudonode suffix in `r2.97-00`.

```mermaid
stateDiagram-v2
  direction TB
  [*] --> OldDIS
  OldDIS: Old DIS active
  OldDIS --> Prio
  Prio: r2 sends L2 IIH with priority 100
  Prio --> NewPN
  NewPN: r2 originates new pseudonode LSP
  NewPN --> Purged
  Purged: Old pseudonode purged
  Purged --> [*]: kept 60 s (ZeroAgeLifetime)
```

<details class="deeper"><summary>Going deeper: what one handover costs, and how a purge is built</summary>

**Counting the churn.** On a LAN with N routers, one DIS change produces N + 2 LSP changes: every
router's own LSP (its TLV 22 now points at a new pseudonode), the new pseudonode LSP, and the purge
of the old one. Every router in the level floods all of them and runs SPF. Here that is five LSPs;
on a 40-router exchange LAN it is 42, and a router that keeps rebooting with the top priority
triggers them twice per reboot (it takes the role, then loses it when it goes down). That is the
practical reason to choose the DIS deliberately and leave it alone.

**Priority 0 is not "never".** Unlike OSPF, IS-IS has no "ineligible" value: a router with priority
0 still wins if every other router also has 0. To keep a router from ever being DIS, give the routers
you *want* a higher priority; to keep a router from being DIS *and* stop the LAN needing one, make
the link point-to-point (`isis-broadcast-dis-p2p-over-lan`).

**The pseudonode number.** The byte after the System ID in a pseudonode LSP ID is chosen by the DIS from its own
local circuit ID, so it is only unique per router. It can be 1 to 255, which caps the number of LANs
one router can be DIS for at 255. A new DIS picks its own number, so the pseudonode's whole LSP ID
changes on handover; nothing about the old one is reused.

**How a purge is built.** The old DIS takes its pseudonode LSP, sets Remaining Lifetime to 0, removes
every TLV and floods the bare header (ISO/IEC 10589 §7.3.16.4). Each receiver keeps that header for
ZeroAgeLifetime (60 s) so a delayed live copy with the same sequence number loses (a purge wins a
sequence-number tie). Two later RFCs change the details: with authentication on, the purge keeps its
authentication TLV so receivers can verify it (RFC 5304 §2), and RFC 6232 adds a TLV naming the router
that purged, so a mystery purge can be traced (`isis-operations-convergence-lsp-lifetime-poi`).

</details>

## Before you start

- `isis-reading-broadcast-dis`: DIS election rules, pre-emption, and pseudonode purges.
- `isis-broadcast-dis-lan-dis-pseudonode`: broadcast LANs, the DIS, and pseudonode LSPs.

## Pre-emptive DIS election and pseudonode handover

**Predict.** Before raising `r2`'s priority to `100`, predict what happens to `r1.00-00`'s TLV 22 neighbor pointer for the LAN, and what you will see for the old DIS's pseudonode LSP in `r1`'s Link-State Database (LSDB) right after pre-emption.

**Task 1.** On `r2`, set the Level 2 DIS priority on `eth1` to `100` so `r2` pre-empts and owns the pseudonode for `10.0.10.0/24`:

```on:r2
configure terminal
interface eth1
 isis priority 100 level-2
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1
     isis priority 100 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    interface Ethernet1
     isis priority 100 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Verify DIS ownership on `r2` and inspect the database on both `r2` and `r1`:

```on:r2
show isis interface eth1
show isis database detail
```

```on:r1
show network-instance default protocols isis database
```

On `r2`, `show isis interface eth1` reports `LAN Priority: 100, is DIS` with a non-zero `Circuit Id` (such as `0x97`), and `show isis database detail` shows `r2`'s new pseudonode LSP:

```text
r2.97-00             *     62   0x00000001  0xde46    1147    0/0/0
  Extended Reachability: 0000.0000.0002.00 (Metric: 0)
  Extended Reachability: 0000.0000.0001.00 (Metric: 0)
  Extended Reachability: 0000.0000.0003.00 (Metric: 0)
```

In `show isis interface eth1`, `LAN Priority: 100, is DIS` confirms `r2` won election, and `Circuit Id` (`0x97` in this capture) is the 1-byte pseudonode ID appended to `r2`'s System ID (`r2.97-00`). Inside `r2.97-00`, all three routers — including `r2` itself — appear at `Metric: 0`.

### What happened

Unlike OSPF — where raising a router's priority does nothing until the current DR fails — IS-IS handed the DIS role to `r2` immediately. `r2` originated `r2.<cid>-00`, all three routers updated their `.00-00` LSPs to point TLV 22 at `0000.0000.0002.<cid>`, and the old DIS flooded a purge (`Checksum: 0`). Notice on `r1` that the purged pseudonode LSP stays visible briefly with `Checksum: 0`: ISO/IEC 10589 §7.3.16 keeps purged headers for **ZeroAgeLifetime (`60 s`)** so stale copies floating around the network cannot accidentally reinstall it.

Step through the handover you just caused. The old DIS is drawn as `r3`; in your lab it's whichever router won the MAC lottery:

```show
title: DIS pre-emption and pseudonode LSP handover to r2
text: Simulate steps through r2 pre-empting the DIS with priority 100, originating r2.<cid>-00, and the old DIS purging its pseudonode LSP.
simulate:
  - caption: "r2's next LAN Hello carries priority 100, now the highest on the LAN. IS-IS pre-empts: r2 becomes DIS at once, and its Hello names the new LAN ID, r2's System ID plus its circuit ID."
    send:
      - {path: [r2, sw1, r1], label: "L2 IIH (prio 100, DIS=r2)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "Holding Time": "30 s", "LAN ID": "0000.0000.0002.<cid>"}, tag: [Priority, "LAN ID"]}
      - {path: [r2, sw1, r3], label: "L2 IIH (prio 100, DIS=r2)", color: "#1c7ed6", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "Holding Time": "30 s", "LAN ID": "0000.0000.0002.<cid>"}, tag: [Priority, "LAN ID"]}
  - caption: "As the new DIS, r2 originates the pseudonode LSP r2.<cid>-00, listing r1, r2 and r3 at metric 0. Every router also re-floods its own .00-00 LSP with TLV 22 now pointing at 0000.0000.0002.<cid>."
    send:
      - {path: [r2, sw1, r1], label: "L2 LSP r2.<cid>-00 (new)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.<cid>-00", Neighbors: "r1, r2, r3 at 0"}, tag: ["LSP ID"]}
      - {path: [r2, sw1, r3], label: "L2 LSP r2.<cid>-00 (new)", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.<cid>-00", Neighbors: "r1, r2, r3 at 0"}, tag: ["LSP ID"]}
  - caption: "The old DIS purges its pseudonode LSP: it floods the header with Remaining Lifetime 0 and no TLVs. Every router keeps that empty header for 60 seconds (ZeroAgeLifetime), so a late stale copy can't bring the old pseudonode back."
    send:
      - {path: [r3, sw1, r2], label: "Purge old pseudonode (LT=0)", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.<cid>-00", Lifetime: "0 s", TLVs: "none (header only)"}, tag: [Lifetime]}
      - {path: [r3, sw1, r1], label: "Purge old pseudonode (LT=0)", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.<cid>-00", Lifetime: "0 s", TLVs: "none (header only)"}, tag: [Lifetime]}
```

<details class="deeper"><summary>Going deeper: DIS hello rate and purged LSP display across vendors</summary>

- **DIS hello rate:** ISO 10589 §8.4.4 recommends sending DIS Hellos 3× faster so a dead DIS is detected quickly without a backup. SR Linux 25.10 divides `hello-interval` by 3 when DIS (`3 s` vs `9 s`), whereas FRR 10.4 sends LAN IIHs at its configured `hello-interval` (`3 s`) even as DIS.
- **Purged LSP display:** During the 60-second ZeroAgeLifetime, SR Linux shows purged headers with `Checksum: 0`, while FRR shows `Chksum 0x0000` with a parenthesized countdown such as `(53)`.

</details>

> **Think about it:** Suppose a fourth router joins this LAN during maintenance with `isis priority 127 level-2`. What brief churn hits the LSDB when it pre-empts `r2`?

```quiz
question: "Right after Task 1, where does `r1.00-00`'s TLV 22 entry for the LAN point?"
choices:
  - text: "At r2's pseudonode, `0000.0000.0002.<cid>`"
    correct: true
    why: "Once r1 accepts r2 as DIS it regenerates its own LSP, so its LAN edge points at the new DIS's pseudonode."
  - text: "Still at the old DIS's pseudonode until that one expires in 1200 s"
    why: "r1 re-originates straight away; there is no waiting for old lifetimes. The old pseudonode is purged, not left to age out."
  - text: "Directly at r2's router LSP, `0000.0000.0002.00`"
    why: "On a broadcast LAN routers point at the pseudonode, never at each other; that's the point of the pseudonode."
```

```quiz
question: "A fourth router joins sw1 with priority 127. What does the LSDB go through?"
choices:
  - text: "A new pseudonode LSP from the newcomer, re-originated LSPs from every router on the LAN, and a purge of r2's pseudonode"
    correct: true
    why: "Pre-emption repeats the handover you just watched: new pseudonode, updated TLV 22 pointers, purge of the old one, and an SPF run everywhere."
  - text: "Nothing until r2 fails, because r2 is already DIS"
    why: "That's OSPF's non-preemptive DR. In IS-IS the highest priority wins the moment it is heard."
  - text: "The newcomer becomes backup DIS and r2 stays in charge"
    why: "IS-IS has no backup DIS role."
```

```quiz
question: "Why is a purged LSP header kept for 60 s instead of deleted at once?"
choices:
  - text: "So a delayed older copy can't be accepted and bring the dead LSP back"
    correct: true
    why: "While the purged header is held, any late copy with the same sequence number loses to it, because lifetime 0 counts as newer."
  - text: "So the old DIS can take the role back within a minute"
    why: "The header has nothing to do with the election; a new election would produce a new pseudonode LSP."
  - text: "Because SPF needs it for one more run"
    why: "SPF ignores a purged LSP. The header is kept only to defeat stale copies."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-broadcast-dis-dis-election-preemption
```

Then continue with **Next lab ▶**.

## Security lens

- Because IS-IS DIS election is strictly pre-emptive, an attacker on the LAN can send Hellos with `priority 127` (or a higher MAC address at equal priority) to seize the DIS role at any time.
- Rapidly alternating between `priority 127` and stopping causes repeated pseudonode originations, purges, and Shortest Path First (SPF) recalculations across the entire Level 2 domain.
- Notice it: `show isis interface eth1` shows `DIS` changing unexpectedly, and `show network-instance default protocols isis database` accumulates purged pseudonode LSPs (`Checksum: 0`).
- Stop it: enable RFC 5304 cryptographic authentication on LAN Hellos and LSPs so unauthorized nodes cannot participate in election.

## Further consideration

1. Why does ISO 10589 retain a purged LSP header in every router's LSDB for 60 seconds (`ZeroAgeLifetime`) instead of deleting it immediately upon receiving `Remaining Lifetime = 0`?
2. When a higher-priority router reloads and rejoins a broadcast LAN, it pre-empts the DIS immediately. How can that trigger a brief traffic blackhole if the returning router's LSDB is not yet fully synchronized?

## Reference

- [RFC 1142 §8.4.4](https://www.rfc-editor.org/rfc/rfc1142#section-8.4.4): LAN Designated Intermediate Systems: highest priority wins, highest MAC address breaks ties, election rerun on every Hello
- [RFC 1142 §7.3.16](https://www.rfc-editor.org/rfc/rfc1142#section-7.3.16): Purged LSPs and ZeroAgeLifetime (60 s)
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis priority` and `show isis interface`
- [RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304#section-2): authenticated purges keep their authentication TLV
- [RFC 6232](https://www.rfc-editor.org/rfc/rfc6232): Purge Originator Identification TLV
- [FRR isisd source, isis_lsp.c `lsp_purge()`](https://github.com/FRRouting/frr/blob/master/isisd/isis_lsp.c): FRR purges by clearing the LSP body and setting Remaining Lifetime and Checksum to 0
