# Deterministic DIS election and pre-emption

## Before you start

- `isis-reading-broadcast-dis`: Designated Intermediate System (DIS) election rules, pre-emption, and pseudonode purges.
- `isis-broadcast-dis-lan-dis-pseudonode`: broadcast Local Area Networks (LANs), the DIS, pseudonode Link State Protocol Data Units (LSPs), and Type-Length-Value (TLV) 22, the neighbor entries of an LSP.

## Scenario

All three routers (`r1`, `r2`, and `r3`) now form a full mesh of Level 2 Intermediate System to Intermediate System (IS-IS) adjacencies on the shared LAN `10.0.10.0/24`. `r1` and `r2` are at the default priority `64`, and `r3` starts at `80`. So `r3` is the DIS on every deployment. In this lab you give `r2` priority `100` and watch it take the DIS role from `r3` at once. That is pre-emption, and the pseudonode changes hands with it.

| Node | Platform | Priority (start) | Shared LAN interface |
|------|----------|------------------|----------------------|
| `r1` | Nokia Service Router Linux (SR Linux) | `64` | `e1-1` `10.0.10.1/24` → sw1 |
| `r2` | FRRouting (FRR) | `64` → `100` | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | FRR | `80` | `eth1` `10.0.10.3/24` → sw1 |

## Concepts for this lab

In the previous lab (`isis-broadcast-dis-lan-dis-pseudonode`, and reading lesson `isis-reading-broadcast-dis`), all three routers formed a full mesh of `Up` adjacencies on `10.0.10.0/24` and elected a DIS to originate the LAN's pseudonode LSP. This lab focuses on **pre-emptive DIS election** and **pseudonode handover**.

**Priority first, then the MAC address.** If every router stays at the default priority `64`, the tie goes to the interface with the highest 6-byte Media Access Control (MAC) address. IS-IS calls that address the Subnetwork Point of Attachment (SNPA). In container or virtualized setups, MAC addresses can change across rebuilds or line-card replacements. Then the pseudonode owner shifts with no warning.

An explicit priority makes the choice deterministic. Priority is a 7-bit number carried in every LAN Hello ([Request for Comments (RFC) 1142 §9.5](https://www.rfc-editor.org/rfc/rfc1142.html#section-9.5)). FRR accepts `0–127`; the standard's managed-object definition allows 1–127. Setting `r2` to `100` beats every router at the default `64`, and leaves room up to `127` for an emergency override. Priority is set **per level** (`level-1` or `level-2`). So a Level 1/2 router, which runs both levels, can be DIS for one level without taking over the other.

**Why `r3` starts at 80.** At equal priority, this lab would be a lottery with two players:

- The containerlab tool that builds the lab gives every FRR interface a MAC address from the prefix `aa:c1:ab`, with random last three bytes (`ClabOUI` in its `constants/containerlab.go`).
- SR Linux nodes get MAC addresses that always start with `1a` (its `nodes/srl/macaddr.go`). `r1`'s `ethernet-1/1` had `1A:DB:02:FF:00:01` in one run.

`0x1a` is less than `0xaa`, so at equal priority `r1` never wins. Over eight deployments with all three at `64`, we saw `r2` win six times. That left Task 1 nothing to hand over. So the lab's starting configuration gives `r3` `isis priority 80 level-2` on `eth1`. That beats the two `64`s whatever MAC addresses are drawn, and `r2`'s `100` beats it. Check before Task 1: `show isis interface eth1` on `r3` says `LAN Priority: 80, is DIS`.

The priority travels in a 7-bit field of every LAN Hello's fixed header; the eighth bit is reserved (RFC 1142 §9.5 for Level 1 and §9.6 for Level 2, the published text of the International Organization for Standardization (ISO) IS-IS standard). Here is a real Level 2 LAN Hello from `r3`, the DIS, before Task 1. It was captured with `tcpdump -nnei eth2 -vv isis` on `sw1`. The Protocols supported and Area address Type-Length-Values (TLVs) are left out:

```text
aa:c1:ab:5f:d4:74 > 01:80:c2:00:00:15, 802.3, length 59: LLC, dsap OSI (0xfe) Individual, ssap OSI (0xfe) Command, ctrl 0x03: OSI NLPID IS-IS (0x83): length 56
	L2 Lan IIH, hlen: 27, v: 1, pdu-v: 1, sys-id-len: 6 (0), max-area: 3 (0)
	  source-id: 0000.0000.0003,  holding time: 30s, Flags: [Level 2 only]
	  lan-id:    0000.0000.0003.4f, Priority: 80, PDU length: 56
	  0x0000:  0200 0000 0000 0300 1e00 3850 0000 0000
	  0x0010:  0003 4f
	    IS Neighbor(s) TLV #6, length: 12
	      SNPA: aac1.ab25.ec47
	      SNPA: 1a66.02ff.0001
```

```figure
type: header
title: Level 2 LAN Hello, the part after the 8-byte common header, from r3
note: "Layout from RFC 1142 §9.6 (the Level 1 form is §9.5)."
fields:
  - {name: Circuit Type, bits: 8, value: 2, about: "1 Level 1, 2 Level 2 only, 3 both"}
  - {name: Source ID, bytes: 6, value: 0000.0000.0003}
  - {name: Holding Time, bits: 16, value: 30, about: seconds}
  - {name: PDU Length, bits: 16, value: 56}
  - {name: R, bits: 1, value: 0, about: reserved}
  - {name: Priority, bits: 7, value: 80, highlight: true}
  - {name: LAN ID, bytes: 7, value: 0000.0000.0003.4f, highlight: true, about: "the DIS's System ID plus its circuit ID"}
```

Read the hex against the figure:

- `02` Circuit Type, `0000 0000 0003` Source ID, `001e` Holding Time 30, `0038` PDU Length 56.
- `50` Priority 80.
- The 7-byte LAN ID `0000 0000 0003 4f`: `r3` names its own circuit `0x4f` as the LAN's DIS.

These 19 bytes plus the 8-byte common header make the `hlen: 27`. The IS Neighbors TLV, type 6, lists the MAC addresses `r3` has heard on the LAN. That is how each router knows the others hear it. There is no Router ID here: adjacencies on a LAN are keyed by SNPA.

Step through the MAC lottery, and what an explicit priority does to it:

```show
title: From a MAC lottery to a chosen DIS
text: What the election would look like with all three routers at priority 64 on sw1, and what the lab does instead. The MAC addresses are examples.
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
  - caption: Rebuild the lab and the containers draw new MAC addresses. Now r2 has the highest, so r2 is DIS and owns the pseudonode. Nothing in the configuration changed. (r1, on SR Linux, always draws a MAC starting 1a, lower than FRR's aa:c1:ab, so in this lab it never wins at equal priority.)
    ports: {r3:eth1: null, r2:eth1: {text: DIS (by MAC), tone: warn}}
    tables: {"Election on sw1": {set: [[r2, "64", "…:f2 (new)"]]}}
  - caption: This lab starts r3 at priority 80. Priority is compared before MAC, so r3 is DIS on every deployment, whatever MAC addresses are drawn.
    ports: {r2:eth1: null, r3:eth1: {text: DIS (prio 80), tone: ok}}
    tables: {"Election on sw1": {set: [[r2, "64", "…:f2"], [r3, "80", "…:c7"]]}}
  - caption: Task 1 gives r2 priority 100 for Level 2. It beats r3's 80, so r2 takes the role, and 127 is still free for an emergency override.
    send: [{path: [r2, sw1, r1], label: "L2 IIH prio 100", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LAN IIH", "Source ID": "0000.0000.0002", Priority: "100", "Holding Time": "30 s"}}]
    ports: {r3:eth1: null, r2:eth1: {text: DIS (prio 100), tone: ok}}
    tables: {"Election on sw1": {set: [[r2, "100", "…:f2"]]}}
```

**Pre-emption: the higher priority wins at once.** In Open Shortest Path First (OSPF), raising a router's priority does nothing until the current Designated Router (DR) fails ([RFC 2328 §9.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): only routers that already declare themselves DR are compared for the role, so an existing DR keeps it). IS-IS DIS election is **strictly pre-emptive** instead. Every router reruns the election each time it sends or receives a LAN Hello, so a higher priority wins at once (RFC 1142 §8.4.4).

When `r2` raises its priority to `100`, four events follow in order:
1. `r2` multicasts a Level 2 LAN Intermediate System Hello (L2 LAN IIH) advertising `Priority: 100` and stamping `LAN ID` with its own `0000.0000.0002.<cid>`.
2. `r1` and `r3` immediately accept `r2` as DIS, update the `LAN ID` in their own Hellos, and regenerate their router LSPs (`r1.00-00` and `r3.00-00`) so TLV 22 points to `0000.0000.0002.<cid>`.
3. `r2` originates a new pseudonode LSP (`r2.<cid>-00`) listing all three routers (`r1`, `r2`, and `r3`) at `Metric: 0`.
4. The old DIS **purges** its retired pseudonode LSP. It floods the LSP's header with `Remaining Lifetime = 0` and no TLVs. (FRR's new DIS also purges the old pseudonode as it takes over; see What happened.)

Step through those four events with `r1`'s view of the LAN. The old DIS is `r3`, which starts at
priority 80:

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
  - caption: The old DIS purges its pseudonode LSP with Remaining Lifetime 0 and no TLVs. r1 keeps the empty header and shows its checksum as 0.
    send: [{path: [r3, sw1, r1], label: "r3.cid-00 lifetime 0", color: "#c92a2a", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.cid-00", Lifetime: "0 s", TLVs: "none (header only)"}}]
    tables: {"r1's LSDB for the LAN": {set: [[r3.cid-00, "purged, Checksum 0"]]}}
```

The same handover, as `r1` and the routers next to it really saw it in one run, read as database
entries (the old DIS there was `r3`, pseudonode `r3.13-00`; the new one `r2.0f-00`):

```show
title: The LAN's entries during the handover
text: LAN entries from one run of Task 1, read from a capture on sw1 and the databases 3 s later.
simplifies: Only the LSPs the handover touches; times are counted from r2's first Hello with priority 100.
scene:
  type: table
  from: "isis-broadcast-dis-dis-election-preemption, capture on sw1 eth1 + show isis database"
tables:
  "LAN entries":
    columns: [LSP ID, seq, lifetime, "links to (TLV 22), or note"]
    rows:
      - [r3.13-00, "2", "-", "old LAN node (pseudonode)"]
      - [r1.00-00, "-", "-", "→ r3.13"]
      - [r3.00-00, "-", "-", "→ r3.13"]
simulate:
  - caption: "At 0 s r2 sends its first Hello with Priority 100 and LAN ID 0000.0000.0002.0f. In the same instant it purges the old pseudonode (seq 2, lifetime 0, 27 bytes) and originates its own, r2.0f-00, seq 1."
    tables: {"LAN entries": {set: [[r3.13-00, "2", "0 (purged by r2)", "header only"], [r2.0f-00, "1", "-", "new LAN node (pseudonode)"]]}}
    mark: {"LAN entries": {r3.13-00: bad, r2.0f-00: ok}}
  - caption: "1 ms later r3, which hasn't read the Hello yet, sees its own LSP purged and re-issues it with seq 3. At 13 ms r3 resigns (LAN ID 0000.0000.0000.00) and purges it again, with lifetime 0."
    tables: {"LAN entries": {set: [[r3.13-00, "3", "1126, then 0", "re-issued, then purged"]]}}
    mark: {"LAN entries": {r3.13-00: warn}}
  - caption: "At 70 ms r1 re-floods its own LSP, seq 5, with TLV 22 pointing at r2's pseudonode. r3 does the same at 1.4 s with seq 2."
    tables: {"LAN entries": {set: [[r1.00-00, "5", "-", "→ r2.0f"], [r3.00-00, "2", "-", "→ r2.0f"]]}}
    mark: {"LAN entries": {r1.00-00: ok, r3.00-00: ok}}
  - caption: "Three seconds later r2 keeps the purged header with (58) s left, its ZeroAgeLifetime. r1 (SR Linux) lists it with checksum 0 and 1197 s left, and keeps it about 20 minutes."
    tables: {"LAN entries": {set: [[r3.13-00, "3", "r2: (58), r1: 1197", "checksum 0 on r1"]]}}
    mark: {"LAN entries": {r3.13-00: muted}}
```

**A handover also costs memory.** Until the old pseudonode LSP is purged, the other routers hold twice as much information about that LAN (see Background).

**Why purged LSPs linger for 60 seconds.** The ISO standard, ISO/IEC 10589 §7.3.16, does not delete a purged LSP from the Link-State Database (LSDB) at once. Every router keeps the zero-lifetime header for **`ZeroAgeLifetime` (`60 s`)**. The standard asks only that the header stay until the purge has reached all neighbors ([RFC 1142 §7.3.21](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.21)). While it is held, a delayed copy of the old pseudonode with the same sequence number loses to it ([§7.3.16.3](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.16.3)), so the copy can't bring the pseudonode back.

The FRR routers here do exactly that. SR Linux `r1` holds it far longer, about 20 minutes (see What happened); the card follows the standard.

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
  - caption: After 60 s the standard deletes the header for good, and FRR does. Any copy still in flight is long gone by then. (SR Linux r1 kept it for about 1200 s in our run.)
    tables: {"r1's entry for the old pseudonode LSP": {set: [[held for, "deleted"]]}}
```

The two platforms show a purged entry differently. Right after pre-emption, SR Linux prints it with `Checksum` `0`. FRR prints the header's checksum as it arrived (in our run `0x5f84`, not zero). In place of a lifetime, FRR shows a countdown in brackets, such as `(58)`, until the 60 seconds are up. At the same time, `show isis interface eth1` on `r2` flips to `LAN Priority: 100, is DIS`. It also shows the 1-byte hex `Circuit Id` (such as `0x97`) that becomes the pseudonode suffix in `r2.97-00`.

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
of the old one. Every router in the level floods all of them and runs Shortest Path First (SPF).

Here that is five LSPs;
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
sequence-number tie).

Two later RFCs change the details: with authentication on, the purge keeps its
authentication TLV so receivers can verify it (RFC 5304 §2), and RFC 6232 adds a TLV naming the router
that purged, so a mystery purge can be traced (`isis-operations-convergence-lsp-lifetime-poi`).

</details>

## Pre-emptive DIS election and pseudonode handover

**Predict.** Concepts told the handover as four tidy steps. Before raising `r2`'s priority to `100`, predict two things those steps leave open. Does `r2`'s first Hello with priority 100 leave the moment you commit, or later? And which router floods the first purge of the old pseudonode: the old DIS or the new one?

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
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

In `show isis interface eth1`, `LAN Priority: 100, is DIS` confirms `r2` won the election. `Circuit Id` (`0x97` in this capture) is the 1-byte pseudonode ID added to `r2`'s System ID (`r2.97-00`). Inside `r2.97-00`, all three routers, `r2` itself included, appear at `Metric: 0`.

### What happened

We ran Task 1 in a deployment where `r3` was DIS, with `r3.13-00` as the pseudonode. (That run was before the lab gave `r3` priority 80; it had won by MAC address.) We captured on `sw1`'s `eth1` and ran `show` commands three seconds later. The MAC addresses were `r2` = `aa:c1:ab:4e:44:2d`, `r3` = `aa:c1:ab:b9:68:2c` and `r1` = `1a:db:02:ff:00:01`.

Right at the commit, `r2` re-issued its own LSP (`0000.0000.0002.00-00`, seq 2). But no Hello went out: the new priority waited for `r2`'s next periodic Hello, 1.1 seconds later. Times below are counted from that Hello:

| Time | Sender | PDU | What it says |
|---|---|---|---|
| 0 | `r2` | L2 LAN Hello | `Priority: 100`, `lan-id 0000.0000.0002.0f`: `r2` names itself DIS |
| 0 | `r2` | LSP purge | `0000.0000.0003.13-00`, seq 2, lifetime 0, 27 bytes: the **new** DIS purges the old pseudonode |
| 0 | `r2` | LSP | `0000.0000.0002.0f-00`, seq 1, 62 bytes: the new pseudonode |
| +0.001 s | `r3` | LSP | `0000.0000.0003.13-00`, **seq 3**, lifetime 1126: `r3` hasn't processed the Hello yet, sees its own LSP purged and re-issues it with a higher sequence number |
| +0.013 s | `r3` | L2 LAN Hello | `lan-id 0000.0000.0000.00`: `r3` has resigned, and has not yet taken `r2` as DIS |
| +0.013 s | `r3` | LSP purge | `0000.0000.0003.13-00`, seq 3, lifetime 0: the old DIS purges its own pseudonode |
| +0.07 s | `r1` | LSP | `0000.0000.0001.00-00`, seq 5: `r1`'s TLV 22 now points at `r2`'s pseudonode |
| +1.4 s | `r3` | LSP | `0000.0000.0003.00-00`, seq 2: the same for `r3` |
| +2.9 s, +3.9 s | `r3`, `r1` | L2 LAN Hellos | `lan-id 0000.0000.0002.0f` |

Once the Hello went out, the handover took under 1.5 seconds of LSP traffic. It was messier than the four-step story: two purges of the old pseudonode and one brief resurrection. FRR's code does exactly this. `isis_dr_commence()` in `isisd/isis_dr.c` purges the previous DIS's pseudonode when it becomes DIS ("there was a dr elected, purge its LSPs from the db"). `isis_dr_resign()` purges its own when it stops.

The re-issue with sequence 3 follows the standard. A router that receives a newer copy of an LSP it is still generating issues its own with the next sequence number (RFC 1142 §7.3.15.1 d and §7.3.16.1).

Three seconds later, `show isis database` on `r2` and on `r3` disagree about one line:

```text
r2:  r3.13-00                   27   0x00000003  0x5f84     (58)   0/0/0
r3:  r3.13-00             *     27   0x00000003  0x5f84   (1198)   0/0/0
```

Both hold the purged header (27 bytes, no TLVs) with a countdown in brackets. `r2` received the purge, so it keeps it for ZeroAgeLifetime, 60 seconds. `r3` started the purge of an LSP that still had lifetime left. RFC 1142 §7.3.16.4 says the purging router keeps that header for MaxAge, 1,200 seconds in FRR.

On `r1` the same entry reads `| 2 | 0000.0000.0003.13-00 | 3 | 0 | 1197 |`. SR Linux shows the purged header's checksum as `0`. When it re-flooded `r2`'s purge, it sent it with checksum `0x0000`. RFC 1142 §7.3.14 allows that ("treated as if the Remaining Lifetime were 0"). FRR's purges carried computed checksums, `0x6183` and `0x5f84`.

```show
title: The handover on the LAN
text: Live. Keep this card active while you commit Task 1. r2's new pseudonode LSP, the purges of the old one and the re-flooded router LSPs cross r1's link to the switch within about a second.
live:
  link: r1:e1-1
  filter: isis
  match: "LSP"
  label: LSP
  color: "#2b8a3e"
```

Unlike OSPF, IS-IS handed the DIS role to `r2` immediately. `r2` originated `r2.<cid>-00`. All three routers updated their `.00-00` LSPs to point TLV 22 at `0000.0000.0002.<cid>`. And the old DIS flooded a purge. Under ISO/IEC 10589 §7.3.16, routers that receive a purge keep the header for **ZeroAgeLifetime (`60 s`)**, so stale copies still in flight can't reinstall it. The FRR routers drop it after 60 s.

SR Linux `r1` keeps it much longer. In one run, `r3` took the DIS role back from `r2`. Right after the purge, `r1` listed `0000.0000.0002.7F-00` with checksum `0` and lifetime `1197`. It counted that down one second per second and dropped the entry about 20 minutes later. `r3` (FRR) had dropped it after 60 s.

Step through the handover you just caused, from `r3` to `r2`:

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

- **DIS hello rate:** ISO 10589 (RFC 1142 §8.4.3) has the DIS send its LAN Hellos on a separate, faster timer, `dRISISHelloTimer` (default 1 s, against 3 s for `iSISHelloTimer`), with the Holding Time computed from that faster timer, so a dead DIS is noticed quickly without a backup.

  In this lab FRR 10.4 does not do that: in a capture on `sw1`, `r2` as DIS and `r3` as non-DIS both sent a Hello roughly every 3 seconds, both with `holding time: 30s` (FRR's 3 s × 10). SR Linux `r1`, never DIS on this LAN, sent one every 9 seconds with `holding time: 27s`.
- **Purged LSP display:** SR Linux shows purged headers with `Checksum` `0` and a lifetime counting down from about 1200 (it kept a received purge for about 20 minutes, not 60 s), while FRR shows the header's checksum (`0x5f84` in our run) with a parenthesized countdown such as `(58)`; the router that started the purge counts down from MaxAge instead.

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

## Summary

- The highest priority wins the DIS election, and the highest MAC address breaks a tie. MAC addresses can change,
  so an explicit priority makes the choice predictable.
- IS-IS elections are pre-emptive. A router with a higher priority takes the role from a working DIS, while an OSPF
  DR keeps its role until it fails.
- The new DIS originates its own pseudonode LSP, every router points its TLV 22 entry at the new pseudonode, and
  the old pseudonode LSP is purged.
- A purge is an LSP header flooded with a Remaining Lifetime of 0 and no TLVs. Routers keep that header for a
  while, so a late copy can't bring the old pseudonode back.
- One DIS change on a LAN with N routers produces N + 2 LSP changes, and every router in the level floods them all.
- You raised r2's priority to 100, and it took the role from r3. In the measured run the LSP traffic lasted under
  1.5 seconds once r2's next Hello had gone out.
- Both the new and the old DIS purged the old pseudonode LSP. The FRR routers that received a purge kept the header
  for 60 seconds, and SR Linux r1 kept it for about 20 minutes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DIS priority | A 7-bit number, set per level, that decides the DIS election first | Concepts for this lab |
| Subnetwork Point of Attachment (SNPA) | The IS-IS name for the MAC address that breaks a priority tie | Concepts for this lab |
| Pre-emption | A router with a higher priority takes the DIS role from a DIS that still works | Concepts for this lab |
| LAN ID | The Hello field that names the DIS: its System ID plus its circuit ID | Concepts for this lab |
| Pseudonode handover | The change of DIS, which gives the LAN a new pseudonode LSP under a new name | Concepts for this lab |
| Purge | An LSP header flooded with a Remaining Lifetime of 0 and no TLVs, to withdraw the LSP | Concepts for this lab |
| ZeroAgeLifetime | The 60 seconds a router keeps a purged header it has received | Concepts for this lab |
| dRISISHelloTimer | The standard's faster Hello timer for the DIS, 1 second by default; FRR does not use it | What happened |
| MaxAge | The full LSP lifetime, for which the purging router keeps its own purged header | What happened |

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

## Background

**What a handover costs in memory.** IS-IS's designers had this moment in mind. When the DIS of a large LAN fails, the new one gives the LAN a new ID and tries to purge the old pseudonode LSP. Until the purge is complete, the other routers hold twice as much information about that LAN. The designers gave this as an example of a temporary overload, one of two reasons they gave for a router running out of room for its database (Perlman, Callon and Shand, 1993, §8; see Reference).

## Reference

- [RFC 1142 §8.4.4](https://www.rfc-editor.org/rfc/rfc1142.html#section-8.4.4): LAN Designated Intermediate Systems: highest priority wins, highest MAC address breaks ties, election rerun on every Hello
- [RFC 1142 §7.3.16](https://www.rfc-editor.org/rfc/rfc1142.html#section-7.3.16): Purged LSPs and ZeroAgeLifetime (60 s); §7.3.16.3 a same-sequence copy with lifetime 0 is the newer; §7.3.21 the parameter text
- [RFC 2328 §9.4](https://www.rfc-editor.org/rfc/rfc2328.html#section-9): OSPF Designated Router election; an existing DR keeps the role
- [RFC 1142 §7.3.14, §7.3.15.1, §7.3.16.1, §7.3.16.4, §8.4.3, §9.5, §9.6](https://www.rfc-editor.org/rfc/rfc1142.html): zero-checksum LSPs treated as purges; re-issuing your own LSP when a newer copy arrives; purger keeps the header MaxAge, receivers ZeroAgeLifetime; `dRISISHelloTimer`; the LAN Hello format
- [FRR stable/10.4 `isisd/isis_dr.c`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_dr.c): `isis_dr_commence()` purges the previous DIS's pseudonode, `isis_dr_resign()` purges its own
- [containerlab source](https://github.com/srl-labs/containerlab): `constants/containerlab.go` (`ClabOUI = "aa:c1:ab"`), `nodes/srl/macaddr.go` (SR Linux MACs start with `1a`)
- Live output from this lab (SR Linux 25.10.1, FRR 10.4.1): interface MAC addresses over eight deployments, LAN Hellos and the handover captured on `sw1`, `show isis database` on `r2` and `r3`, the LSDB on `r1`, and (Dec 2026) `r1`'s and `r3`'s databases polled every 30 s for 20 minutes after a purge
- Live output from this lab (Dec 8, 2026), with `r3` starting at priority 80: `show isis interface eth1` on `r2` and `r3` before and after Task 1 over four deployments (`r3` DIS before, `r2` after, every time); `r3`'s LAN Hello captured on `sw1`
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis priority` and `show isis interface`
- [RFC 5304 §2](https://www.rfc-editor.org/rfc/rfc5304.html#section-2): authenticated purges keep their authentication TLV
- [RFC 6232](https://www.rfc-editor.org/rfc/rfc6232.html): Purge Originator Identification TLV
- [FRR isisd source, isis_lsp.c `lsp_purge()`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lsp.c): FRR purges by clearing the LSP body and setting Remaining Lifetime to 0 (adding POI and hostname TLVs when `purge-originator` is on); `lsp_pack_pdu()` then computes a fresh checksum, so FRR purges carry a non-zero checksum
- Radia Perlman, Ross Callon and Michael Shand, ["Routing Architecture"](https://www.zx.net.nz/mirror/digital/DTJ/www.hpl.hp.com/hpjournal/dtj/vol5num1/vol5num1art5.pdf), Digital Technical Journal vol. 5 no. 1, 1993: a failed designated router as an example of temporary database overload (§8)
