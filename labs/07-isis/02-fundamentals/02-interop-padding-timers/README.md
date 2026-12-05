# SR Linux ↔ FRR interoperability: padding, MTU, and timers

## Scenario

`r1` and `r3` (both Nokia Service Router Linux, SR Linux) now have a clean Level 2 Intermediate System to Intermediate System (IS-IS) adjacency over `r1–r3`. Next you bring up `r2`, which runs FRRouting (FRR) and connects to `r1` on `r1–r2`. In this lab you solve the real interoperability trap between SR Linux and FRR — hello padding against port Maximum Transmission Unit (MTU) — and verify that mismatched hello timers still converge cleanly.

| Node | Platform | Loopback | NET | Transit interfaces |
|------|----------|----------|-----|--------------------|
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2, `e1-2` `10.0.2.0/31` → r3 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1, `eth2` `10.0.3.0/31` → r4 |

## Concepts for this lab

In the previous lab (`isis-fundamentals-below-ip-three-way`, and reading lesson `isis-reading-framing-adjacencies-lsps`), you saw IS-IS run directly over Layer 2 Ethernet with Network Entity Titles (NETs) and the Request for Comments (RFC) 5303 three-way handshake (Type-Length-Value, TLV 240). This lab introduces three interoperability mechanisms that matter the moment you connect two different router vendors.

**Hello padding as a live MTU test (TLV 8).** Open Shortest Path First (OSPF) catches a Maximum Transmission Unit (MTU) mismatch by comparing a 2-byte `Interface MTU` integer in Database Description packets. IS-IS has no MTU field in its Hellos. Instead, International Organization for Standardization (ISO) standard ISO/IEC 10589 stuffs every Hello with zero-filled **Padding TLVs (TLV 8)** up to the full interface MTU (RFC 3787 §2). Because each TLV's 1-byte Length field holds at most `255` bytes, the router appends as many 255-byte TLV 8 blocks as needed to fill the frame — for example, padding a 52-byte Hello to `9500` bytes requires 37 Padding TLVs.

If the wire or the far end's port cannot accept full-sized frames, the padded Hello is dropped at the physical interface before the IS-IS daemon ever sees it — preventing an adjacency from forming over a link that would later blackhole large Link State Protocol Data Units (LSPs) and user traffic. When only one side pads to a larger MTU, the failure is asymmetric: the oversized sender receives its peer's small Hellos and sits stuck in `Initializing`, while the receiver sees zero neighbors and a steadily climbing physical `in-error-packets` counter.

```figure
type: stack
title: A padded point-to-point Hello from r2 (FRRouting) toward r1, padded to the 9500-byte link MTU
layers:
  - {name: Ethernet, bytes: 14, note: "802.3 length, or EtherType 0x8870 once over 1500 B", about: "Destination, source and length (or EtherType) fields"}
  - {name: LLC, bytes: 3, note: "FE FE 03", about: "Logical Link Control header: DSAP, SSAP and Control"}
  - {name: P2P IIH header, bytes: 20, note: "common header + Hello fields", about: "Point-to-Point Intermediate System Hello fixed fields"}
  - {name: TLV 240, bytes: var, note: "three-way state", about: "Point-to-point three-way adjacency, RFC 5303"}
  - {name: Other TLVs, bytes: var, note: "area, protocols, address", about: "Area addresses, supported protocols and interface address"}
  - {name: TLV 8 padding, bytes: var, highlight: true, note: "255-byte blocks of zeros", about: "Padding TLVs repeated until the frame fills the MTU"}
```

**Asymmetric Holding Times.** Unlike OSPF — where mismatched Hello or Dead intervals prevent an adjacency from ever forming — **IS-IS hello timers do not need to match**. Every Point-to-Point Intermediate System Hello (P2P IIH) stamps the sender's own **Holding Time** (calculated locally as `hello-interval × multiplier`) in its 2-byte fixed header field. Each neighbor simply starts a countdown from whatever Holding Time it received from its peer. In this lab, SR Linux sends a Hello every `9 s` with a `27 s` Holding Time (`9 × 3`), while FRR sends one every `3 s` with a `30 s` Holding Time (`3 × 10`). In `show isis neighbor` on FRR you see `Holdtime` tick down from `27`, while SR Linux's `Remaining holdtime` ticks down from `30` and resets every three seconds.

**Dynamic Hostname (TLV 137) and Wide Metrics (RFC 5305).** Every router can advertise its human-readable hostname in **TLV 137** (RFC 5301 §3) inside its LSP so neighbors print `r1` instead of `0000.0000.0001` in `show` output. Because TLV 137 rides in the LSP rather than the Hello, the friendly name appears only after database synchronization begins. Both ends must also agree on **wide metrics** (RFC 5305, TLVs 22 and 135): a narrow-only router ignores wide TLVs during Shortest Path First (SPF), leaving the adjacency `Up` with an empty routing table. Both SR Linux 25.10 and FRR 10.4 default to wide, and writing `metric-style wide` explicitly protects against older narrow-metric defaults (RFC 3787 §5).

## Before you start

- `isis-reading-framing-adjacencies-lsps`: IS-IS framing, hello padding, and asymmetric holdtimes.
- `isis-fundamentals-below-ip-three-way`: NETs, point-to-point circuits, and the three-way handshake.

## Padding, MTU, and asymmetric timers

In this lab, containerlab creates every virtual Ethernet link with a Linux MTU of **9500 bytes**, so FRR pads its P2P IIHs to a **9514-byte Ethernet frame** (9497-byte Protocol Data Unit, PDU + 3-byte Logical Link Control, LLC + 14-byte Ethernet). SR Linux's `ethernet-1/1` physical port defaults to **9232 bytes**, and SR Linux turns hello padding **off** by default.

Because `9514 > 9232`, SR Linux drops FRR's padded Hellos at the physical port **before the IS-IS daemon even sees them**. On `r1`, `in-error-packets` climbs once every 3 seconds while `pdu IIH received` stays frozen. Meanwhile, `r1`'s tiny 53-byte unpadded Hellos reach `r2` fine, leaving `r2` stuck in `Initializing` (waiting for `r1` to echo `0000.0000.0002` in TLV 240) while `r1` shows zero neighbors.

```mermaid
sequenceDiagram
  participant r1 as r1 (SR Linux, port MTU 9232)
  participant r2 as r2 (FRR, veth MTU 9500)
  r1->>r2: 53-byte unpadded P2P IIH (arrives!)
  Note over r2: Enters Initializing
  r2--xr1: 9514-byte padded P2P IIH (dropped at port: in-error-packets++)
  Note over r1: Never hears r2 (0 adjacencies)
```

Lowering FRR's interface MTU below `9232` (such as `9000` or `1500`) fixes the drop, and disabling padding (`no isis hello padding`) fixes it too by shrinking FRR's Hello to 52 bytes. In this lab we disable padding on FRR to match SR Linux's default. Both ends still require matching `point-to-point` circuit types and wide metrics.

<details class="deeper"><summary>Going deeper: EtherType 0x8870, tcpdump filters, and vendor defaults</summary>

Institute of Electrical and Electronics Engineers (IEEE) 802.3's 2-byte Length field can only encode payload lengths up to `1500` (`0x05dc`); values `≥ 1536` (`0x0600`) mean Ethernet II EtherType. When FRR pads a Hello to 9500 bytes, it writes EtherType **`0x8870`** (*Jumbo LLC*) in bytes 12–13 of the Ethernet header.

Because `tcpdump`/`tshark`'s `isis` capture filter only matches standard 802.3 frames (`length ≤ 1500`), FRR's jumbo padded Hellos are invisible under the `isis` filter unless you capture by destination Media Access Control (MAC) address (`ether dst 09:00:2b:00:00:05`). Lowering `r2`'s `eth1` MTU to `9000` still sends `0x8870` frames and SR Linux accepts every single one — proving the drop at `9500` is strictly SR Linux's `9232`-byte port MTU, not `0x8870`.

| Behaviour | Nokia SR Linux 25.10 | FRRouting 10.4 |
|---|---|---|
| **Hello padding & port MTU** | `hello-padding disable`; default port MTU `9232` bytes | `isis hello padding` enabled; pads to kernel MTU (`9500` on veths) |
| **Hello / hold timers** | `9 s` interval, multiplier `3` (`27 s` hold) | `3 s` interval, holddown `10` (`30 s` hold) |
| **Metric style default** | `wide` only (TLVs 22 & 135) | `wide` (TLVs 22 & 135) |

</details>

```show
title: Asymmetric P2P Hellos on r1–r2 (SR Linux ↔ FRR)
text: After Task 1, Live mode shows FRR sending P2P Hellos every 3 s while SR Linux sends every 9 s.
live: {link: "r1:e1-1", filter: "isis", match: HELLO, label: "P2P HELLO", color: "#1c7ed6"}
simulate:
  - {from: r2, to: r1, label: "P2P IIH (hold 30 s)", at: 0, every: 3, count: 4, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "P2P IIH (hold 27 s)", at: 1, every: 9, count: 2, color: "#2b8a3e"}
```

**Predict.** Before configuring `r2`, predict whether `r1` and `r2` will come up despite their `9 s` vs `3 s` hello intervals, what `Remaining holdtime` each router will show for the other, and what name `r2` will print instead of `0000.0000.0001`.

**Task 1.** On `r2` (FRR), enable IS-IS Level 2 (`router isis core`) with NET `49.0001.0000.0000.0002.00`, `is-type level-2-only`, `metric-style wide`, passive `lo`, and point-to-point transit links with `no isis hello padding`:

```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis network point-to-point
 no isis hello padding
exit
interface eth2
 ip router isis core
 isis network point-to-point
 no isis hello padding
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
     no isis hello padding
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-2
    interface Ethernet1
     isis enable core
     isis network point-to-point
     no isis hello padding
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

Check both sides of `r1–r2`:

```on:r2
show isis neighbor
show ip route isis
```

```on:r1
show network-instance default protocols isis adjacency
```

On `r2`, `show isis neighbor` prints `System Id` (`r1`, resolved from TLV 137), `Interface` (`eth1`), `L` (`2` for Level 2), `State` (`Up`), `Holdtime` (counting down from `27`, resetting every `9 s`), and `SNPA` (`P2P`, since point-to-point links do not use Subnetwork Point of Attachment Media Access Control addresses for neighbor tracking). Within about 30 seconds (an FRR router that has just built its LSP waits before building the next one, so run `show ip route isis` again if it is empty), `r2` installs IS-IS routes (`I>*`, Administrative Distance `115`) to `10.255.0.1/32` (metric `10`) and `10.255.0.3/32` (metric `20`). On `r1`, `0000.0000.0002` shows `up` with `Remaining holdtime` counting down from `30` (resetting every `3 s`). Open **Capture** on `r1–r2` with the **IS-IS** preset to watch `r2` send three `P2P HELLO` frames for every one from `r1`.

### What happened

Disabling padding shrank `r2`'s Hello from 9514 bytes to a standard 52-byte 802.3 frame, so it passed `r1`'s 9232-byte port MTU into `sr_isis_mgr` cleanly. Both sides completed the RFC 5303 handshake despite asymmetric timers because each tracks the `Holding Time` sent by its peer. Notice `r2` displayed the friendly name `r1` instead of `0000.0000.0001`: that comes from **Dynamic Hostname TLV 137** (RFC 5301 §3), packed into every router's Link State PDU (LSP).

> **Think about it:** On a production Wide Area Network (WAN) link where both routers have matching 9000-byte MTUs, what real-world failure does keeping hello padding enabled catch before user traffic breaks?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-fundamentals-interop-padding-timers
```

Then continue with **Next lab ▶**.

## Security lens

- Disabling hello padding hides MTU mismatches, which an attacker or misconfigured transit switch can exploit to silently drop large data frames while tiny 52-byte Hellos keep the adjacency `Up`.
- Because IS-IS trusts whatever `Holding Time` a peer stamps in its Hello, a spoofed Hello with a `1 s` holdtime can make a neighbor flap continuously.
- Notice it: `show isis neighbor` on FRR or `info from state interface ethernet-1/1 statistics` on SR Linux shows flapping holdtimes or rising `in-error-packets` on oversized frames.
- Stop it: align interface MTUs end to end so padding can stay enabled on production links, and authenticate Hellos (covered in `isis-operations-convergence`).

## Further consideration

1. FRR ran `3 s` hellos / `30 s` holdtime while SR Linux ran `9 s` / `27 s`. Why do production networks leave IS-IS hello timers conservative and delegate sub-second failure detection to Bidirectional Forwarding Detection (BFD) instead?
2. On a carrier link crossing a third-party Layer 2 circuit, would you keep `isis hello padding` enabled or disable it, and what trade-off are you accepting either way?

## Reference

- [RFC 3787 §2 & §5](https://www.rfc-editor.org/rfc/rfc3787#section-2): Hello padding for MTU verification and wide-metric interoperability
- [RFC 5301 §3](https://www.rfc-editor.org/rfc/rfc5301#section-3): Dynamic Hostname TLV 137 mapping System IDs to hostnames
- [RFC 5303 §3](https://www.rfc-editor.org/rfc/rfc5303#section-3): P2P three-way handshake state transitions
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): `isis hello padding` and `metric-style wide`
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): Default port MTU (9232) and `hello-padding disable`
