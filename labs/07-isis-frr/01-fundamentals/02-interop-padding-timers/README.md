# Hello padding, MTU, and timers

## Scenario

`r1` and `r3` now have a clean Level 2 Intermediate System to Intermediate System (IS-IS) adjacency over `r1–r3`. Next you bring up `r2`, which connects to `r1` on `r1–r2`. All four routers run FRRouting (FRR), but the two ends of `r1–r2` were not set up the same way: `r1`'s `eth1` uses the standard 1500-byte Maximum Transmission Unit (MTU), while `r2`'s `eth1` kept the container default of 9500 bytes. In this lab you watch IS-IS hello padding catch that mismatch, fix it, and verify that different hello timers on the two ends still converge cleanly.

| Node | Platform | Loopback | NET | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | FRR | `10.255.0.1/32` (`lo`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2 (MTU 1500), `eth2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1 (MTU 9500), `eth2` `10.0.3.0/31` → r4 |

## Concepts for this lab

In the previous lab (`isis-fundamentals-below-ip-three-way-frr`, and reading lesson `isis-reading-framing-adjacencies-lsps`), you saw IS-IS run directly over Layer 2 Ethernet with Network Entity Titles (NETs) and the Request for Comments (RFC) 5303 three-way handshake (Type-Length-Value, TLV 240). This lab introduces three mechanisms that matter the moment two routers disagree about their links or their timers.

**Hello padding as a live MTU test (TLV 8).** Open Shortest Path First (OSPF) catches a Maximum Transmission Unit (MTU) mismatch by comparing a 2-byte `Interface MTU` integer in Database Description packets. IS-IS has no MTU field in its Hellos. Instead, International Organization for Standardization (ISO) standard ISO/IEC 10589 stuffs every Hello with zero-filled **Padding TLVs (TLV 8)** up to the full interface MTU (RFC 3787 §2). Because each TLV's 1-byte Length field holds at most `255` bytes, the router appends as many 255-byte TLV 8 blocks as needed to fill the frame: padding a Hello to a 1500-byte MTU takes five or six of them, padding it to `9500` bytes takes 37.

If the wire or the far end's port cannot accept full-sized frames, the padded Hello is dropped at the interface before the IS-IS daemon ever sees it. That stops an adjacency from forming over a link that would later blackhole large Link State Protocol Data Units (LSPs) and user traffic. When only one side pads to a larger MTU, the failure is asymmetric: the side with the small MTU still gets its Hellos through, so its peer hears it and sits in `Initializing`, while the small-MTU side drops every oversized Hello and shows no neighbor at all.

```figure
type: stack
title: A padded point-to-point Hello from r2 toward r1, padded to r2's 9500-byte interface MTU
layers:
  - {name: Ethernet, bytes: 14, note: "802.3 length, or EtherType 0x8870 once over 1500 B", about: "Destination, source and length (or EtherType) fields"}
  - {name: LLC, bytes: 3, note: "FE FE 03", about: "Logical Link Control header: DSAP, SSAP and Control"}
  - {name: P2P IIH header, bytes: 20, note: "common header + Hello fields", about: "Point-to-Point Intermediate System Hello fixed fields"}
  - {name: TLV 240, bytes: var, note: "three-way state", about: "Point-to-point three-way adjacency, RFC 5303"}
  - {name: Other TLVs, bytes: var, note: "area, protocols, address", about: "Area addresses, supported protocols and interface address"}
  - {name: TLV 8 padding, bytes: var, highlight: true, note: "255-byte blocks of zeros", about: "Padding TLVs repeated until the frame fills the MTU"}
```

**Asymmetric Holding Times.** Unlike OSPF — where mismatched Hello or Dead intervals prevent an adjacency from ever forming — **IS-IS hello timers do not need to match**. Every Point-to-Point Intermediate System Hello (P2P IIH) stamps the sender's own **Holding Time** (calculated locally as `hello-interval × multiplier`) in its 2-byte fixed header field. Each neighbor simply starts a countdown from whatever Holding Time it received from its peer. FRR's default is a Hello every `3 s` with multiplier `10` (`30 s` hold), which is what `r1` sends. In this lab the operator of `r2` chose slower Hellos on `eth1`: every `9 s` with multiplier `3` (`27 s` hold). So on `r2`, `show isis neighbor` shows `r1`'s `Holdtime` counting down from `30` and jumping back every three seconds, while on `r1` the `Holdtime` for `r2` counts down from `27` and jumps back only every nine.

**Dynamic Hostname (TLV 137) and Wide Metrics (RFC 5305).** Every router can advertise its human-readable hostname in **TLV 137** (RFC 5301 §3) inside its LSP so neighbors print `r1` instead of `0000.0000.0001` in `show` output. Because TLV 137 rides in the LSP rather than the Hello, the friendly name appears only after database synchronization begins: a neighbor stuck in `Initializing` is listed by its raw System ID. Both ends must also agree on **wide metrics** (RFC 5305, TLVs 22 and 135): a narrow-only router ignores wide TLVs during Shortest Path First (SPF), leaving the adjacency `Up` with an empty routing table. FRR 10.4 defaults to wide, and writing `metric-style wide` explicitly protects against older narrow-metric defaults (RFC 3787 §5).

## Before you start

- `isis-reading-framing-adjacencies-lsps`: IS-IS framing, hello padding, and asymmetric holdtimes.
- `isis-fundamentals-below-ip-three-way-frr`: NETs, point-to-point circuits, and the three-way handshake.

## Padding, MTU, and asymmetric timers

The `r1–r2` link has a trap in it. `r1`'s `eth1` uses a 1500-byte MTU, but `r2`'s `eth1` was left at the container default of 9500 bytes. FRR pads its P2P IIHs to the interface MTU by default (`isis hello padding`):

- `r1` pads to its 1500-byte MTU. A 1500-byte frame fits easily into `r2`'s 9500-byte interface, so `r2` hears `r1`.
- `r2` pads to its 9500-byte MTU. The Linux kernel drops that frame at `r1`'s 1500-byte interface **before `isisd` ever sees it**, so `r1` never hears `r2`.

`r2` sees `r1`'s Hello but never sees its own System ID echoed back in TLV 240, so it sits in `Initializing`, while `r1` shows no neighbor at all.

```mermaid
sequenceDiagram
  participant r1 as r1 (eth1 MTU 1500)
  participant r2 as r2 (eth1 MTU 9500)
  r1->>r2: P2P IIH padded to 1500 (arrives)
  Note over r2: Initializing
  r2--xr1: P2P IIH padded to 9500 (dropped by r1's kernel)
  Note over r1: no neighbor
```

There are two ways out. Disabling padding (`no isis hello padding`) shrinks `r2`'s Hello to a few dozen bytes, so the adjacency comes up, but the MTU mismatch is still there: a 9000-byte packet from `r2` would still be dropped at `r1`. The real fix is to make both ends of the link agree. In this lab you set `r2`'s `eth1` to 1500, and padding stays on to guard the link.

<details class="deeper"><summary>Going deeper: EtherType 0x8870 and padding only while the adjacency forms</summary>

The Institute of Electrical and Electronics Engineers (IEEE) 802.3 Length field can only describe payloads up to `1500` bytes; values of `1536` (`0x0600`) and above mean an Ethernet II EtherType. A Hello padded beyond 1500 bytes (plus its 3-byte Logical Link Control, LLC, header) therefore cannot use the normal 802.3 length encoding, and FRR writes EtherType **`0x8870`** (*Jumbo LLC*) instead. The `isis` capture filter only matches standard 802.3 frames, so jumbo padded Hellos are invisible under it unless you capture by destination Media Access Control (MAC) address (`ether dst 09:00:2b:00:00:05`). This lab keeps every link at 1500 bytes once it is fixed, so all Hellos stay visible in **Capture**.

FRR also offers `isis hello padding during-adjacency-formation`: pad only until the adjacency is up, then send small Hellos. The MTU is checked once at bring-up, and steady-state Hellos stay cheap.

| Behaviour | FRR 10.4 default |
|---|---|
| Hello padding | `isis hello padding` (pad to the interface MTU) |
| Hello / hold timers | `isis hello-interval 3`, `isis hello-multiplier 10` (`30 s` hold) |
| Metric style | `metric-style wide` (TLVs 22 and 135) |

</details>

```show
title: Asymmetric P2P Hellos on r1–r2
text: After Task 1, Live mode shows r1 sending P2P Hellos every 3 s while r2 sends every 9 s.
live: {link: "r1:eth1", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "P2P IIH (hold 30 s)", at: 0, every: 3, count: 4, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "P2P IIH (hold 27 s)", at: 1, every: 9, count: 2, color: "#2b8a3e"}
```

**Predict.** Before configuring `r2`, predict which router will show the other first, what state it will show, and, once the MTU is fixed, what holding time each router will show for the other.

**Task 1.** On `r2`, enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, point-to-point transit links, and slower Hellos on `eth1`:

```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 isis hello-interval 9
 isis hello-multiplier 3
exit
interface eth2
 ip router isis core
 isis network point-to-point
exit
router isis core
 net 49.0001.0000.0000.0002.00
 is-type level-2-only
 metric-style wide
 log-adjacency-changes
exit
end
```

```vendors
ios-xe:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2-only
     metric-style wide
    interface GigabitEthernet1
     ip router isis core
     isis network point-to-point
     isis hello-interval 9
     isis hello-multiplier 3
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2
    interface Ethernet1
     isis enable core
     isis network point-to-point
     isis hello-interval 9
     isis hello-multiplier 3
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Look at both ends of `r1–r2`:

```on:r2
show isis neighbor
```

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 0000.0000.0001      eth1        2  Initializing  28       2020.2020.2020
```

```on:r1
show isis neighbor
```

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r3                  eth2        2  Up            28       2020.2020.2020
```

`r2` hears `r1` and waits in `Initializing`. It even shows the raw System ID, because it has not received `r1`'s LSP with the hostname yet. `r1` lists only `r3`. Compare the two interfaces (`mtu 1500` on `r1`, `mtu 9500` on `r2`):

```bash on:r1
ip link show eth1
```

```bash on:r2
ip link show eth1
```

Now fix the mismatch on `r2`, so both ends of the link use 1500 bytes:

```bash on:r2
ip link set eth1 mtu 1500
```

Check both sides again. Within a few seconds the adjacency is `Up`, and within about 30 seconds (an FRR router that has just built its LSP (Link State PDU) waits before building the next one, so run `show ip route isis` again if it's empty) `r2` installs IS-IS routes (distance `115`) to `10.255.0.1/32` and `10.255.0.3/32`:

```on:r2
show isis neighbor
show ip route isis
```

```text
Area core:
 System Id           Interface   L  State         Holdtime SNPA
 r1                  eth1        2  Up            30       2020.2020.2020

IPv4 unicast VRF default:
I   10.0.1.0/31 [115/20] via 10.0.1.0, eth1 inactive, weight 1, 00:00:22
I>* 10.0.2.0/31 [115/20] via 10.0.1.0, eth1, weight 1, 00:00:22
I>* 10.0.4.0/31 [115/30] via 10.0.1.0, eth1, weight 1, 00:00:22
I>* 10.255.0.1/32 [115/20] via 10.0.1.0, eth1, weight 1, 00:00:22
I>* 10.255.0.3/32 [115/30] via 10.0.1.0, eth1, weight 1, 00:00:22
```

```on:r1
show isis neighbor detail
```

```text
Area core:
 r2
    Interface: eth1, Level: 2, State: Up, Expires in 20s
    Adjacency flaps: 1, Last: 7s ago
    Circuit type: L2, Speaks: IPv4
    SNPA: 2020.2020.2020
    Area Address(es):
      49.0001
    IPv4 Address(es):
      10.0.1.1
```

`show isis neighbor detail` on `r1` confirms the adjacency came up once (`Adjacency flaps: 1`) and that the Hello carried `r2`'s area and interface address. To see the timers and padding each side is sending, look at the interface itself on `r2`:

```on:r2
show isis interface eth1
```

```text
Area core:
  Interface: eth1, State: Up, Active, Circuit Id: 0x0
    Type: p2p, Level: L2
    Level-2 Information:
      Metric: 10, Active neighbors: 1
      Hello interval: 9, Holddown count: 3, Padding: yes
      CNSP interval: 10, PSNP interval: 2
    IP Prefix(es):
      10.0.1.1/31
```

`Type: p2p` is the circuit type, `Hello interval: 9` and `Holddown count: 3` give the `27 s` Holding Time that `r2` stamps in its Hellos, and `Padding: yes` means every Hello is still padded to the (now matching) 1500-byte MTU. `CNSP interval: 10` (FRR's spelling of CSNP, the Complete Sequence Numbers PDU) and `PSNP interval: 2` are the database-sync timers you meet in the next lab.

Open **Capture** on `r1–r2` with the **IS-IS** preset to watch `r1` send three `P2P HELLO` frames for every one from `r2`.

### What happened

With both ends at 1500 bytes, `r2`'s padded Hello fits through `r1`'s interface, `r1` echoes `r2`'s System ID in TLV 240, and both sides finish the RFC 5303 handshake. The different timers did not matter, because each router counts down the `Holding Time` its peer sent: `r1` counts down from `27` for `r2`, and `r2` from `30` for `r1`. Notice that `show isis neighbor` prints the friendly name `r1` instead of `0000.0000.0001`: that comes from the **Dynamic Hostname TLV 137** (RFC 5301 §3), carried in every router's Link State PDU (LSP).

> **Think about it:** If you had fixed this link with `no isis hello padding` instead, the adjacency would be `Up` too. What would break later, and which kind of traffic would find it first?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-interop-padding-timers-frr
```

Then continue with **Next lab ▶**.

## Security lens

- Disabling hello padding hides MTU mismatches, which a misconfigured transit switch can exploit to silently drop large data frames while tiny Hellos keep the adjacency `Up`.
- Because IS-IS trusts whatever `Holding Time` a peer stamps in its Hello, a spoofed Hello with a `1 s` holding time can make a neighbor flap continuously.
- Notice it: `show isis neighbor` shows a neighbor stuck in `Initializing` or flapping, and `ip -s link show eth1` shows the link's counters.
- Stop it: align interface MTUs end to end so padding can stay enabled on production links, and authenticate Hellos (covered in `isis-operations-convergence-frr`).

## Further consideration

1. `r1` ran `3 s` Hellos / `30 s` hold while `r2` ran `9 s` / `27 s`. Why do production networks leave IS-IS hello timers conservative and delegate sub-second failure detection to Bidirectional Forwarding Detection (BFD) instead?
2. On a carrier link crossing a third-party Layer 2 circuit, would you keep `isis hello padding` on, use `during-adjacency-formation`, or turn it off, and what trade-off are you accepting each way?

## Implementation notes

- FRR pads Hellos to the interface MTU it learns from the kernel, and it follows an MTU change at run time: after `ip link set eth1 mtu 1500` on `r2`, its next Hello is a 1500-byte frame (`show isis interface eth1` still says `Padding: yes`).
- The drop happens in the receiving Linux kernel (the virtual Ethernet pair discards a frame longer than the receiver's MTU), so `isisd` on `r1` never sees the frame: the evidence is the neighbor stuck in `Initializing` on the other side.

## Reference

- [RFC 3787 §2 and §5](https://www.rfc-editor.org/rfc/rfc3787#section-2): Hello padding for MTU verification and wide-metric interoperability
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301#section-3): Dynamic Hostname TLV 137 mapping System IDs to hostnames
- [RFC 5303 §3](https://www.rfc-editor.org/rfc/rfc5303#section-3): P2P three-way handshake state transitions
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis hello padding`, `isis hello-interval`, `isis hello-multiplier`, `metric-style wide`
