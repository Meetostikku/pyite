# Candidate-path selection by preference and BSID stability

## Scenario

Headend `r1` now has an active Segment Routing Traffic Engineering (SR-TE) policy `<color 100, endpoint 10.255.0.5>` with Binding Segment Identifier (BSID) `24001`, currently using candidate path `BACKUP` (`preference 100`, `VIA-NORTH`). Gold traffic (`192.168.3.0/24`) needs to take the south plane (`r1–r4–r6–r5`) instead, while keeping `VIA-NORTH` as a fallback. In this lab you add a higher-preference `PRIMARY` candidate path and watch BSID `24001` switch paths atomically without changing its label.

| Candidate path | Preference | Segment list | Path | Role |
|----------------|------------|--------------|------|------|
| `BACKUP` | `100` | `VIA-NORTH` (`16002, 16005`) | `r1 → r2 → r3 → r5` | Standby fallback |
| `PRIMARY` | `200` | `VIA-SOUTH` (`16004, 16006, 16005`) | `r1 → r4 → r6 → r5` | Active (`200 > 100`) |

## Before you start

- `srmpls-reading-policies-and-flex-algo`: candidate-path preference tie-breaking, Protocol-Origin values, and BSID stability.
- `srmpls-traffic-engineering-sr-policies`: SR-TE policy `<color 100, endpoint 10.255.0.5>`, `VIA-NORTH`, and BSID `24001`.

## Concepts for this lab

In the previous lab you instantiated policy `<color 100, endpoint 10.255.0.5>` with BSID `24001` and a single candidate path (`BACKUP`, `preference 100`, `VIA-NORTH`). Here you add a second, higher-preference candidate path so traffic moves to the south plane while keeping `VIA-NORTH` as an automatic fallback (`srmpls-reading-policies-and-flex-algo` covers the full policy architecture).

**Why a policy holds multiple candidate paths.** Keeping primary and backup paths inside one SR Policy decouples **path failover** from **traffic steering**. Steering rules (such as Border Gateway Protocol, BGP, color matching) bind only to `<color 100, endpoint 10.255.0.5>`, never to a specific segment list. If the active candidate path becomes invalid, the headend immediately promotes the next-best valid candidate path without touching BGP or customer routes.

**Candidate-path selection and tie-breaking (Request for Comments, RFC 9256 §2.2, §2.7, §2.9).** Every candidate path carries a 32-bit **preference** (default `100`) and one or more segment lists. The headend first filters to **valid** candidate paths — those whose first segment resolves in the local Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB, RFC 9256 §5.1) — and installs **only the valid path with the highest preference** (`200 > 100`). If two valid candidate paths tie on preference, RFC 9256 §2.9 breaks the tie deterministically:

1. **Highest Protocol-Origin** (RFC 9256 §2.3 defaults: `30` Local Configuration, `20` BGP SR Policy, `10` Path Computation Element Communication Protocol, PCEP) — so a local operator override beats a controller at equal preference.
2. **Lowest Originator** (Autonomous System number and router address of the source).
3. **Highest Discriminator** (a 32-bit number distinguishing multiple candidate paths from the same originator).

**Atomic BSID switchover (RFC 9256 §3.1).** Because **BSID `24001` belongs to the policy**, not to an individual candidate path, promoting `PRIMARY` (`preference 200`) rewrites only the single MPLS Next Hop Label Forwarding Entry (NHLFE) behind `24001` — atomically switching from `10.0.1.1 / 16005` (`eth1`) to `10.0.2.1 / 16006/16005` (`eth2`). Any steering rule or hierarchical policy pointing at `24001` continues forwarding without re-signaling.

**Multi-label stacking and the Bottom-of-Stack bit (RFC 3032 §2.1).** For `VIA-SOUTH` (`[16004, 16006, 16005]`), `r1` strips adjacent first hop `16004` via first-segment Penultimate Hop Popping (PHP) reduction and pushes two 4-byte MPLS headers: outer label **`16006`** with **`S=0`** (another label sits underneath) and inner label **`16005`** with **`S=1`** (Internet Protocol version 4, IPv4, follows immediately). Including `16006` pins the packet onto `r4–r6` even if Interior Gateway Protocol (IGP) metrics later make `r4 → r1 → r2 → r3 → r5` shorter.

**What it looks like in `show` output.** In `show sr-te policy detail`, the `*` marker moves to `Preference: 200  Name: PRIMARY  Segment-List: VIA-SOUTH` while `BACKUP` (`100`) stays listed without `*`. In `show mpls table`, `24001` keeps `Type: SR-TE` while `Nexthop` changes to `10.0.2.1` and `Outbound Label` displays **`16006/16005`** (outer label first, inner label second).

## Highest valid preference wins

Trace how **`VIA-SOUTH` (`[16004, 16006, 16005]`)** crosses the higher-metric south plane:

1. **`r1` (headend):** resolves `16004` (`r4`, directly connected on `eth2`, Penultimate Hop Popping, PHP), strips `16004`, and pushes the 2-label stack `[16006 (S=0), 16005 (S=1)]` out `eth2` toward `r4` (`10.0.2.1`).
2. **`r4` (south transit):** pops top label `16006` (PHP toward adjacent `r6`), exposing `16005`, and transmits on `r4–r6`.
3. **`r6` (south transit):** pops `16005` (PHP toward adjacent `r5`) and delivers bare IPv4 to `r5`.

```show
title: Candidate path PRIMARY (pref 200) takes over BSID 24001 on the south plane
text: Adding preference 200 VIA-SOUTH moves BSID 24001 from north (r2) to south (r4–r6) with stacked labels [16006, 16005].
simulate:
  - {from: r1, to: r4, label: "PUSH [16006, 16005] (S=0, S=1)", at: 0, color: "#2b8a3e"}
  - {from: r4, to: r6, label: "POP 16006 → [16005] (S=1)", at: 0.9, color: "#2b8a3e"}
  - {from: r6, to: r5, label: "POP 16005 → IPv4", at: 1.8, color: "#2b8a3e"}
```

**Predict.** After you add `VIA-SOUTH` (`16004`, `16006`, `16005`) at `preference 200`, why will `r1` push `16006/16005` (two labels) instead of all three — and why is `16006` worth including even though `r4`'s current Interior Gateway Protocol (IGP) shortest path to `r5` already goes via `r6`?

**Task 1.** On `r1`, create `segment-list VIA-SOUTH` (`16004`, `16006`, `16005`) and attach it to policy `color 100 endpoint 10.255.0.5` as candidate path `preference 200 name PRIMARY`:

```on:r1
configure terminal
segment-routing
 traffic-eng
  segment-list VIA-SOUTH
   index 10 mpls label 16004
   index 20 mpls label 16006
   index 30 mpls label 16005
  exit
  policy color 100 endpoint 10.255.0.5
   candidate-path preference 200 name PRIMARY explicit segment-list VIA-SOUTH
  exit
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing
     traffic-eng
      segment-list VIA-SOUTH
       index 10 mpls label 16004
       index 20 mpls label 16006
       index 30 mpls label 16005
      policy GOLD-TO-R5
       color 100 end-point ipv4 10.255.0.5
       candidate-paths
        preference 200
         explicit segment-list VIA-SOUTH
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

Verify that `PRIMARY` (`200`) wears the `*` active marker and BSID `24001` switched to `10.0.2.1` (`eth2`) with label stack `16006/16005`:

```on:r1
show sr-te policy detail
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show segment-routing traffic-eng policy detail
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

```text
Endpoint: 10.255.0.5  Color: 100  Name:   BSID: 24001  Status: Active
    Preference: 100  Name: BACKUP  Type: explicit  Segment-List: VIA-NORTH  Protocol-Origin: Local
  * Preference: 200  Name: PRIMARY  Type: explicit  Segment-List: VIA-SOUTH  Protocol-Origin: Local

 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 24001          SR-TE       10.0.2.1  16006/16005
```

### What happened

In `show sr-te policy detail`, the `*` moved to `Preference: 200  Name: PRIMARY  Segment-List: VIA-SOUTH` (`200 > 100`, RFC 9256 §2.9) while `BACKUP` (`Preference: 100`) remains installed as a warm standby. In `show mpls table`, BSID `24001` (`Type: SR-TE`) switched in place from `10.0.1.1 / 16005` to **`10.0.2.1 / 16006/16005`** (Free Range Routing, FRR, `pathd` stripped adjacent first hop `16004` via first-segment PHP reduction). Including `16006` (`r6`) guarantees the packet stays on `r4–r6` even if IGP link metrics change later so that `r4 → r1 → r2 → r3 → r5` became shorter than `r4 → r6 → r5`. Notice that `192.168.3.0/24` still goes north (`eth1`) because no Border Gateway Protocol (BGP) routes are steered into the policy yet.

> **Think about it:** Suppose `r4` were not directly connected to `r6` and had an alternate equal-cost link to `r2`. How could you pin traffic onto one exact fiber between `r4` and `r6` inside `VIA-SOUTH`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-traffic-engineering-candidate-paths
```

## Security lens

- Any source allowed to inject a candidate path with a higher preference (for example, BGP SR Policy or a Path Computation Element, PCE) can silently preempt locally configured `preference 200` and hijack BSID `24001`.
- An invalid explicit segment list that still resolves its first hop (`16004`) passes headend validation even if a downstream label (`16006`) is blackholed — creating a silent traffic drop until Segment Routing Operations, Administration, and Maintenance (OAM) detects it.
- Notice it: `show sr-te policy detail` shows an unexpected active candidate path (`*`) or `Protocol-Origin`, and `show mpls table` shows `24001` pointing out the wrong interface.
- Stop it: restrict BGP SR Policy and PCE peers with authentication and prefix/policy filters, and monitor candidate-path liveness with Seamless Bidirectional Forwarding Detection (S-BFD).

## Further consideration

1. **Headend-only validation vs end-to-end liveness:** FRR `pathd` marks `VIA-SOUTH` valid as soon as `r1` can resolve the first label (`16004`). What happens if link `r4–r6` fails while `r1–r4` stays up, and how does Seamless BFD (RFC 7880) over the SR Policy detect end-to-end failure so `r1` falls back to `BACKUP` (`preference 100`)?
2. **Weighted Equal-Cost Multi-Path (W-ECMP) inside one candidate path:** RFC 9256 §2.11 allows one candidate path to hold multiple segment lists with weights (for example, 70% south, 30% north). When is W-ECMP inside a single candidate path better than separate candidate paths with different preferences?

## Reference

- [RFC 9256 §2.2, §2.7, §2.9, §3.1](https://www.rfc-editor.org/rfc/rfc9256#section-2.2): SR Policy candidate paths, preference selection, and Binding SID stability
- [RFC 7880](https://www.rfc-editor.org/rfc/rfc7880): Seamless Bidirectional Forwarding Detection (S-BFD)
- [FRR `pathd` SR-TE documentation](https://docs.frrouting.org/en/latest/pathd.html): `candidate-path preference ... explicit segment-list` and `show sr-te policy detail`
