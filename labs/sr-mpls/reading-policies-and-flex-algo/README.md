# SR policies, BGP color steering and Flexible Algorithm

Plain Segment Routing over Multiprotocol Label Switching (SR-MPLS) follows one Shortest Path First
(SPF) tree. Every router adds up the same Interior Gateway Protocol (IGP) link metrics and picks the
same "best" path. But real backbones carry Border Gateway Protocol (BGP) traffic with conflicting
goals:

- low-latency trading flows;
- bulk backups that should avoid expensive links;
- encrypted services that must stay off third-party circuits.

SR-MPLS offers two ways to steer traffic off the default shortest path, without keeping per-tunnel
state in the core. They work well together:

- **Segment Routing Traffic Engineering (SR-TE) Policies**, defined in Request for Comments (RFC) 9256;
- **IGP Flexible Algorithm (Flex-Algo)**, defined in RFC 9350.

## Why stateless core traffic engineering matters

Before segment routing, Resource Reservation Protocol - Traffic Engineering (RSVP-TE, RFC 3209)
steered traffic. It signaled each tunnel hop by hop with `Path` and `Resv` messages. Every router
along a tunnel had to store state for it and refresh that state regularly ("soft state"). Take a
full mesh of `N` Provider Edge (PE) routers. The state in the middle of the network grew as `O(N²)`:
tens of thousands of tunnels to maintain on core routers.

SR-TE moves **all tunnel state to the ingress router, the headend**. Core routers run only plain
SR-MPLS over Intermediate System to Intermediate System (IS-IS). The headend writes the desired
path as a stack of Segment Identifiers (SIDs): Node-SIDs, Adjacency-SIDs, or both. It pushes that
stack onto matching packets.

Step through the same south-side path built twice: once with RSVP-TE, once as an SR-TE policy. Watch where the state ends up.

```show
title: Tunnel state in the core, or only at the headend
text: Step through RSVP-TE signaling a tunnel, then SR-TE pushing a segment list.
simplifies: One tunnel; real RSVP-TE refreshes its Path and Resv state every 30 seconds or so on every router. Labels follow the Segment Routing Global Block (SRGB), 16000 + router number.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
simulate:
  - caption: RSVP-TE. r1 sends a Path message hop by hop along the south side, and every router on the way stores state for this one tunnel.
    send: [{path: [r1, r4, r6, r5], label: "RSVP Path", color: "#1c7ed6"}]
    ports: {r4:r1: {text: tunnel state, tone: warn}, r6:r4: {text: tunnel state, tone: warn}, r5:r6: {text: tunnel state, tone: warn}}
  - caption: r5 answers with a Resv message back along the same routers, each handing out a label for the tunnel. Multiply this by every PE pair and the core holds tens of thousands of tunnels.
    send: [{path: [r5, r6, r4, r1], label: "RSVP Resv", color: "#1c7ed6"}]
  - caption: SR-TE. Tear all that down. The core runs only IS-IS SR-MPLS and stores nothing about tunnels.
    ports: {r4:r1: null, r6:r4: null, r5:r6: null}
  - caption: r1 alone holds the policy and pushes its segment list. r4 and r6 just act on the top label, as for any packet.
    ports: {r1:r4: {text: policy here only, tone: ok}}
    send: [{path: [r1, r4, r6, r5], label: "16006 · 16005", color: "#2b8a3e"}]
```

```quiz
question: "A provider has 200 PEs and wants an engineered path between every pair. With SR-TE, where is the state for those paths?"
choices:
  - text: "Only on each headend: every policy lives on the router that pushes its segment list"
    correct: true
    why: "The path is encoded in the packet. Core routers only need ordinary Node-SIDs and Adj-SIDs."
  - text: "On every router along each path, as with RSVP-TE"
    why: "That's RSVP-TE's model, with O(N²) midpoint state. SR-TE removes midpoint state entirely."
  - text: "In a central controller only; routers keep nothing"
    why: "A controller may compute paths, but the headend still installs the policy and pushes the labels."
```

## SR Policy architecture (RFC 9256)

An **SR Policy** is uniquely identified at its headend by the 3-tuple **`<Headend, Color, Endpoint>`** (RFC 9256 §2.1):

- **Headend:** the router that instantiates the policy and pushes the label stack (e.g., `r1`).
- **Color:** a 32-bit unsigned integer encoding transport intent (e.g., `100` for "low latency" or "south plane").
- **Endpoint:** the tailend Internet Protocol (IP) address where the policy terminates (e.g., `r5`, `10.255.0.5`), or `0.0.0.0` / `::` for a null-endpoint color-only policy.

SR Policies are strictly **unidirectional**: a policy from `r1` to `r5` steers `r1 → r5` traffic only. Return traffic from `r5` to `r1` follows `r5`'s own routing table unless `r5` has its own SR Policy back to `r1`.

### Candidate paths and preference selection

One SR Policy holds one or more **candidate paths** (RFC 9256 §2.2, §2.7). Each is either:

- an explicit segment list the operator configured, or
- a path computed by a Path Computation Element (PCE) or a BGP SR Policy controller.

Every candidate path has a 32-bit **preference**.

The headend first checks that each candidate path is valid. In MPLS that means its first segment
resolves in the label table, the Label Forwarding Information Base (LFIB). Then it picks the single
**valid** candidate path with the **highest preference** (RFC 9256 §2.9). If two valid candidate
paths tie on preference, RFC 9256 §2.9 breaks the tie in a fixed order:

1. **Highest Protocol-Origin** (RFC 9256 §2.3 recommended defaults: `30` = Local Configuration, `20` = BGP SR Policy, `10` = Path Computation Element Communication Protocol, PCEP).
2. **The path already installed**, if the operator configured the headend to prefer it (this avoids needless switching).
3. **Lowest Originator** (Autonomous System Number (ASN) + IP address of the controller or router).
4. **Highest Discriminator** (32-bit tie-breaker distinguishing multiple paths from the same originator).

```mermaid
flowchart TD
  P["SR Policy<br/>(headend r1, color 100, endpoint r5)"] --> C1["Candidate path BACKUP<br/>pref 100 · VIA-NORTH"]
  P --> C2["Candidate path PRIMARY<br/>pref 200 · VIA-SOUTH"]
  C2 -->|"valid & 200 > 100"| A["Active path installed<br/>under BSID 24001"]
```

<details class="deeper"><summary>Going deeper: what makes a candidate path "valid", and where candidate paths come from</summary>

The plain idea: the headend never recomputes an explicit path, it only checks that it can still
send packets down it. RFC 9256 §5.1 lists when a segment list is invalid:

- it is empty, or its weight is 0;
- it mixes SR-MPLS and SRv6 (segment routing over IPv6) segments;
- the headend can't resolve the **first** SID into an outgoing interface and next hop;
- the headend can't turn a later SID given in symbolic form (for example "Node-SID of 10.255.0.6")
  into a label;
- a SID the controller asked the headend to verify fails verification.

A candidate path is invalid once none of its segment lists is valid, and a policy is valid while
any candidate path is (§2.10). Notice what is *not* checked: whether the third hop is reachable.
That is the blind spot the "What goes wrong" section returns to.

**Sources of candidate paths.** The same policy can collect paths from three places, which is why
Protocol-Origin exists:

| Source | How it arrives | Protocol-Origin default |
|---|---|---|
| Local configuration | typed on the headend, as in the labs | 30 |
| BGP SR Policy | a controller advertises it in the BGP SR Policy address family (Subsequent Address Family Identifier, SAFI, 73, RFC 9830), with color and endpoint in the route | 20 |
| PCEP | a PCE computes it and sends an SR Explicit Route Object (RFC 8664) | 10 |

An **explicit** path carries its segment list. A **dynamic** path carries an objective and
constraints ("minimize delay, avoid affinity X") that the headend or a PCE turns into a segment
list, and recomputes after topology changes (RFC 9256 §5.2).

</details>

Step through candidate path selection when the preferred path breaks.

```show
title: The highest valid candidate path wins
text: Step through policy (r1, color 100, r5) with PRIMARY via the south side and BACKUP via the north side.
simplifies: Explicit segment lists configured on r1; validation is shown as a check of the first segment only, as in this lesson.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: policy (color 100, endpoint 10.255.0.5)":
    columns: [candidate path, preference, segment list, state]
    rows:
      - [PRIMARY, "200", "16004, 16006, 16005", "valid · active"]
      - [BACKUP, "100", "16002, 16003, 16005", "valid"]
simulate:
  - caption: Both candidate paths are valid. PRIMARY has the higher preference, 200, so its segment list carries the traffic.
    send: [{path: [r1, r4, r6, r5], label: "PRIMARY", color: "#2b8a3e"}]
  - caption: The r1–r4 link fails. PRIMARY's first segment, 16004, no longer resolves on r1, so PRIMARY becomes invalid.
    links: {r1:r4: down}
    ports: {r1:r4: {text: down, tone: muted}}
    tables: {"r1: policy (color 100, endpoint 10.255.0.5)": {set: [[PRIMARY, "200", "16004, 16006, 16005", invalid], [BACKUP, "100", "16002, 16003, 16005", "valid · active"]]}}
  - caption: BACKUP is now the highest valid candidate, so it takes over. The policy stays up; only its path changed.
    send: [{path: [r1, r2, r3, r5], label: "BACKUP", color: "#2b8a3e"}]
  - caption: When r1–r4 comes back, PRIMARY is valid again and, with the higher preference, preempts BACKUP.
    links: {r1:r4: up}
    ports: {r1:r4: null}
    tables: {"r1: policy (color 100, endpoint 10.255.0.5)": {set: [[PRIMARY, "200", "16004, 16006, 16005", "valid · active"], [BACKUP, "100", "16002, 16003, 16005", "valid"]]}}
```

That is the rule as RFC 9256 §2.9 writes it. FRR 10.4 can fall short of it: in a throwaway run of `srmpls-traffic-engineering-sr-policies`, a preference-200 path whose first label no router advertised was still marked selected, and the whole policy went `Inactive` although the preference-100 path was valid. The card "A higher-preference path that doesn't resolve, tried on FRR" in that lab shows the run. Check the selected path on your own routers, not only its preference.

The same rule in a real run of the `srmpls-traffic-engineering-candidate-paths` lab, where `r1` holds both paths:

```show
title: "r1's two candidate paths, as pathd ranks them"
text: Step through the check pathd runs on each candidate path, then the pick.
simplifies: "Fields from show sr-te policy detail and show mpls table on r1; the failure step is the lab's own test of cutting r4 off with labctl link."
scene:
  type: table
  from: "srmpls-traffic-engineering-candidate-paths, FRR 10.4.1 show sr-te policy detail on r1"
tables:
  "r1: policy color 100, endpoint 10.255.0.5, BSID 24001":
    columns: [candidate path, preference, first segment, valid, active]
    rows:
      - [BACKUP, "100", "16002 (r2)", "?", ""]
      - [PRIMARY, "200", "16004 (r4)", "?", ""]
simulate:
  - caption: "Step one: keep only the valid paths. Both first segments are in r1's label table (LFIB): 16002 via eth1 and 16004 via eth2."
    tables: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {set: [[BACKUP, "100", "16002 (r2)", "yes", ""], [PRIMARY, "200", "16004 (r4)", "yes", ""]]}}
  - caption: "Step two: the highest preference wins. show sr-te policy detail puts the * on PRIMARY, and 24001 goes out 10.0.2.1 with 16006/16005."
    tables: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {set: [[PRIMARY, "200", "16004 (r4)", "yes", "* (installed)"]]}}
    mark: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {PRIMARY: ok}}
  - caption: "In the lab, cutting r4 off completely makes PRIMARY invalid. RFC 9256 says BACKUP takes over; FRR 10.4.1's pathd instead shows the policy Inactive and 24001 leaves the MPLS table until r4 returns."
    tables: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {set: [[PRIMARY, "200", "16004 (r4)", "no", "* (Inactive)"]]}}
    mark: {"r1: policy color 100, endpoint 10.255.0.5, BSID 24001": {PRIMARY: bad, BACKUP: warn}}
```

```quiz
question: "Two valid candidate paths both have preference 200. One is configured locally (Protocol-Origin 30), one came from a PCE over PCEP (10). Which is active?"
choices:
  - text: "The locally configured one: on a preference tie, the higher Protocol-Origin wins"
    correct: true
    why: "RFC 9256 breaks ties by Protocol-Origin first (local 30, BGP 20, PCEP 10), then lowest Originator, then highest Discriminator."
  - text: "The PCE's, because controllers override routers"
    why: "Origin only matters on a tie, and then local configuration ranks highest."
  - text: "Both, load-sharing traffic"
    why: "A policy has exactly one active candidate path; weighted Equal-Cost Multi-Path (ECMP) load sharing is between segment lists inside it."
```

### The Binding SID and first-segment PHP reduction

Every active SR Policy is bound to a local label, its **Binding Segment Identifier (BSID)** (RFC
9256 §6). Where does the number come from?

- An operator may specify one. RFC 9256 §6.2 lets the headend check that it lies in its Segment
  Routing Local Block (SRLB).
- Otherwise the headend picks one dynamically. §6.2 says that one should come from outside the SRLB.

Either way it must not be a label inside the Segment Routing Global Block (SRGB), where it would
clash with a router's global Prefix-SID. In the labs you assign `24001` yourself. The BSID is a
stable handle in the headend's LFIB:

- Any steering rule (or another router's hierarchical segment list) can point at `24001` without knowing the policy's internal segment list.
- `PRIMARY` (`preference 200`) may take over from `BACKUP` (`preference 100`), or fail back to it. Either way the headend swaps the Next Hop Label Forwarding Entry (NHLFE) behind `24001`, and the BSID value stays the same. RFC 9256 §6.2.1 describes this case: a dynamically bound BSID "is kept through the life of the SR Policy and across changes of the active candidate path".
- One caveat: if candidate paths specify *different* BSIDs, the BSID may change with the active path. That is why §6.2 says a BSID should not be used to identify a policy.

The headend also saves a label: **first-segment Penultimate Hop Popping (PHP) reduction**. Take
the segment list `[16004, 16006, 16005]`. `r4` (`16004`) is directly connected to headend `r1`, with
default PHP (`implicit-null`). So `r1` would be the hop that pops `16004`. Pushing it only for it
to vanish at once makes no sense. Instead `r1` resolves `16004` locally to `eth2 → r4`. It pushes
only the other two labels, `[16006 (S=0), 16005 (S=1)]`, saving 4 bytes per packet.

Step through the BSID and the first-segment shortcut on the headend.

```show
title: BSID 24001 and first-segment PHP reduction
text: Step through what r1 actually pushes for PRIMARY, and what happens behind its BSID when the path changes.
simplifies: The BSID value is the lesson's example; FRRouting (FRR) allocates its own. r4 advertises its Node-SID with default PHP.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1 LFIB: BSID 24001":
    columns: [field, value]
    rows:
      - [behind it, "PRIMARY: eth to r4, push 16006 · 16005"]
simulate:
  - caption: PRIMARY's list starts with 16004. r4 is r1's direct neighbor and would pop 16004 on arrival anyway, so r1 doesn't push it. It sends out its link facing r4 with just 16006 (S=0) and 16005 (S=1), saving 4 bytes.
    send: [{path: [r1, r4], label: "16006 · 16005", color: "#2b8a3e"}]
  - caption: r4 is the hop before r6, so it pops 16006; r6 then pops 16005 as the hop before r5, which receives plain IP.
    send: [{path: [r4, r6, r5], label: "16005 → IP", color: "#2b8a3e"}]
  - caption: If PRIMARY fails over to BACKUP, r1 swaps the forwarding entry behind 24001 in one step. Anything that points at 24001 keeps working without knowing the path changed.
    tables: {"r1 LFIB: BSID 24001": {set: [[behind it, "BACKUP: eth to r2, push 16003 · 16005"]]}}
```

```quiz
question: "Why does r1 push only 16006 · 16005 for the list 16004, 16006, 16005?"
choices:
  - text: "r4 is directly connected with default PHP, so a 16004 label would be popped before r4 even saw it; r1 just sends the packet out its link facing r4"
    correct: true
    why: "Pushing a label that is immediately popped by PHP is pointless; r1 resolves the first segment to its outgoing interface."
  - text: "Because the headend may only push two labels"
    why: "Stack depth limits vary by hardware; the saving here comes from PHP, not a fixed limit."
  - text: "Because 16004 is invalid"
    why: "If 16004 were invalid, the whole candidate path would be invalid. It's valid and resolved locally."
```

## BGP Color-based Automated Steering (RFC 9256 §8.4)

An SR Policy by itself carries no traffic; something must steer customer routes into it.
**Color-based Automated Steering** connects BGP service prefixes to SR Policies through the
**Color Extended Community** (RFC 9012 §4.3):

```figure
type: header
title: Color Extended Community, color 100
note: "Layout from RFC 9012 §4.3. CO bits from RFC 9256 §8.8.1."
fields:
  - {name: Type, bits: 8, value: "0x03", about: "Transitive opaque extended community"}
  - {name: Sub-Type, bits: 8, value: "0x0b", about: "0x0b means Color"}
  - {name: Color-Only bits, short: CO, bits: 2, highlight: true, about: "What to do when no SR Policy matches: 00 falls back to the IGP path"}
  - {name: Reserved flags, short: Reserved, bits: 14, about: "Sent as zero"}
  - {name: Color Value, short: Color, bits: 32, value: 100, highlight: true, about: "The intent the route asks for; matches the SR Policy's color"}
```

- **Type / Sub-Type (2 bytes):** `0x030b` (Transitive Opaque Extended Community, Color).
- **Flags (2 bytes):** The top 2 bits are the **Color-Only (CO) bits** (RFC 9256 §8.8.1); the remaining 14 bits are reserved (`0`).
- **Color Value (4 bytes):** The 32-bit color integer (e.g., `100`).

Here is how it plays out. Egress PE `r5` advertises the Gold prefix `192.168.3.0/24` with next hop
`10.255.0.5` and `Color:00:100`. Headend `r1` looks up the policy `<endpoint 10.255.0.5, color
100>`. If that policy is active, `r1` steers Gold into its segment list (`[16006, 16005]`). The
uncolored Bulk prefix `192.168.2.0/24` has the same next hop. It resolves over the plain IS-IS
Node-SID (`[16005]`).

Step through automated steering of the Gold and Bulk prefixes from r5.

```show
title: Color 100 puts Gold into the policy; Bulk stays on the IGP
text: Step through r5's two BGP routes and r1's steering decision for each.
simplifies: The internal BGP (iBGP) UPDATE is drawn along one path. The policy (r1, 100, r5) is up with segment list 16006 · 16005 after PHP reduction, and the IGP shortest path runs north.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: BGP routes via 10.255.0.5":
    columns: [prefix, color, resolved over]
    rows: []
simulate:
  - caption: r5 advertises Gold 192.168.3.0/24 with Color:00:100 and Bulk 192.168.2.0/24 with no color, both with next hop 10.255.0.5.
    send: [{path: [r5, r3, r2, r1], label: "BGP UPDATE", color: "#1c7ed6"}]
    tables: {"r1: BGP routes via 10.255.0.5": {set: [["192.168.3.0/24", "100", "?"], ["192.168.2.0/24", none, "?"]]}}
  - caption: For Gold, r1 looks up the policy (endpoint 10.255.0.5, color 100). It is up, so Gold traffic rides the policy's segment list.
    tables: {"r1: BGP routes via 10.255.0.5": {set: [["192.168.3.0/24", "100", "policy, 16006 · 16005"]]}}
    send: [{path: [r1, r4, r6, r5], label: "Gold", color: "#2b8a3e"}]
  - caption: Bulk has no color, so it resolves over r5's plain Node-SID and follows the IGP shortest path.
    tables: {"r1: BGP routes via 10.255.0.5": {set: [["192.168.2.0/24", none, "IS-IS, 16005"]]}}
    send: [{path: [r1, r2, r3, r5], label: "Bulk", color: "#e8590c"}]
```

If the matching `<next-hop, color>` policy goes down, the 2-bit **CO field** governs fallback (behavior in RFC 9256 §8.8.1; bit encoding in RFC 9830 §3):

| CO bits | Fallback order when `<N, C>` is unavailable | Typical use |
|---|---|---|
| `00` | Fall back directly to plain IGP shortest path to `N` | Soft intent (best-effort optimization) |
| `01` | Null-endpoint policy of the same address family (`<0.0.0.0, C>` for IPv4), then a null-endpoint policy of any family, else IGP | Catch-all or drop policy for strict Service Level Agreements (SLAs) |
| `10` | As `01`, then *any* policy with color `C` (any endpoint) of the same family, then of any family, else IGP | "Any path with this intent beats the plain IGP" |
| `11` | Reserved; a receiver treats it as `00` (RFC 9830 §3) | Not used |

Step through what the CO bits decide when Gold's policy goes down.

```show
title: When the colored policy is gone
text: Step through Gold's fallback with CO bits 00, then 01.
simplifies: A null-endpoint policy (0.0.0.0, color 100) is assumed configured on r1 for the CO=01 case.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: Gold 192.168.3.0/24":
    columns: [CO bits, "policy (r5, 100)", resolves over]
    rows:
      - ["00", up, "policy"]
simulate:
  - caption: The policy (r5, 100) goes down. With CO=00, r1 falls straight back to the plain IGP path to r5.
    tables: {"r1: Gold 192.168.3.0/24": {set: [["00", down, "IS-IS 16005"]]}}
    send: [{path: [r1, r2, r3, r5], label: "Gold (best effort)", color: "#e8590c"}]
  - caption: Had r5 sent CO=01, r1 would first try a null-endpoint policy (0.0.0.0, 100), which can carry or drop the traffic as the strict service level demands, and only then the IGP.
    tables: {"r1: Gold 192.168.3.0/24": {set: [["01", down, "policy (0.0.0.0, 100)"]]}}
    send: [{path: [r1, r4, r6, r5], label: "Gold (null endpoint)", color: "#2b8a3e"}]
```

```quiz
question: "r1 has an active policy (10.255.0.5, color 100). r5 advertises a route with color 200 and next hop 10.255.0.5. How is it forwarded?"
choices:
  - text: "Over the IGP shortest path, using r5's Node-SID: no policy matches (10.255.0.5, 200)"
    correct: true
    why: "Steering matches next hop and color together. With no matching policy and CO=00, the route resolves normally."
  - text: "Into the color-100 policy, because the endpoint matches"
    why: "The color is half of the key; color 200 is a different intent."
  - text: "It is dropped until a color-200 policy exists"
    why: "Only a strict null-endpoint policy could drop it; by default it falls back to the IGP."
```

```quiz
question: "Why must an operator strip Color communities on routes received from an external BGP (eBGP) peer?"
choices:
  - text: "Color is transitive, so an outsider could tag its routes to ride your premium policies"
    correct: true
    why: "The headend steers on whatever color the route carries; letting customers set it hands them your traffic engineering."
  - text: "Because eBGP can't carry extended communities"
    why: "It can: transitive extended communities cross AS boundaries, which is exactly the risk."
  - text: "Because colors from outside break the BSID"
    why: "BSIDs are local labels; the risk is unauthorized steering, not label conflicts."
```

## Flexible Algorithm (RFC 9350)

Explicit SR-TE policies work well for a few high-value flows. But a full mesh of per-pair policies
across 500 PE routers needs up to `250,000` policies. **Flex-Algo** solves the same problem inside
the IGP itself. Every router computes one or more extra SPF trees, each with its own metric type and
link constraints. It advertises a separate Prefix-SID per algorithm.

Algorithm numbers `0–127` are reserved for algorithms the Internet Engineering Task Force (IETF)
standardizes; `0` is standard IGP SPF. **Flexible Algorithms use `128–255`** (RFC 9350 §4).

### Where Flex-Algo came from

RFC 9350, published in February 2023, starts from a common mismatch. An operator sets its IGP metrics to reflect link bandwidth, but some user traffic is sensitive to delay, so the best IGP path is not the best path for that traffic. Other traffic must keep to links with particular attributes, which one metric can't express either. Until then such paths were built as traffic-engineered paths, installed in the forwarding tables beside or instead of the IGP's own. The five authors came from Cisco, Juniper and one enterprise, Edward Jones.

The RFC's decision: **let the IGP compute the constrained paths itself, on every router, and give a prefix one SID per algorithm, so that a single SID stands for the whole constrained path.** A headend that wants the low-delay path pushes one label instead of building a policy with its own segment list.

```show
title: "The best path by bandwidth is not the best by delay"
text: Step through a delay-sensitive flow on a bandwidth-based metric, a per-headend policy, then Flex-Algo.
simplifies: "The lesson's six routers. Which side has the high delay, and labels 16105 (index 105 for algorithm 128) and the policy's list, are examples in the style of the srmpls-flex-algo labs; IS-IS flooding and the FAD are not shown."
stage:
  nodes:
    r1: {at: [60, 140], label: "r1 (headend)"}
    r2: {at: [260, 40]}
    r3: {at: [460, 40]}
    r4: {at: [260, 240]}
    r6: {at: [460, 240]}
    r5: {at: [660, 140], label: "r5"}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
start:
  ports:
    r2:r3: {text: "high bandwidth, high delay", tone: muted}
simulate:
  - caption: "The IGP metric reflects bandwidth, so the shortest path runs north. The delay-sensitive flow follows it over the high-delay link."
    send: [{path: [r1, r2, r3, r5], label: "voice", color: "#e8590c"}]
    ports: {r2:r3: {text: "high delay", tone: bad}}
  - caption: "Before Flex-Algo: r1 holds a traffic-engineered policy with an explicit segment list south. Every headend that wants low delay needs its own."
    send: [{path: [r1, r4, r6, r5], label: "[16004][16006][16005]", color: "#7048e8"}]
  - caption: "With Flex-Algo, every router also computes algorithm 128, which leaves out the high-delay link. r5 advertises a second SID for it, index 105."
    ports: {r1:r4: {text: "algorithm 128 tree", tone: info}, r4:r6: {text: "algorithm 128 tree", tone: info}}
  - caption: "In the end r1 pushes one label, 16105, and every router along algorithm 128's tree forwards it south. RFC 9350 made that standard in 2023."
    send: [{path: [r1, r4, r6, r5], label: "[16105]", color: "#2b8a3e"}]
```

### Defining, electing and participating in a Flex-Algo

Every Flex-Algo runs on four building blocks:

1. **Flexible Algorithm Definition (FAD, RFC 9350 §5.1):** Advertised inside IS-IS Router Capability Type-Length-Value (TLV) 242, carrying four core fields plus optional constraint sub-TLVs:
   - **Flex-Algorithm (1 byte):** `128–255`.
   - **Metric-Type (1 byte):** `0` = IGP metric, `1` = Minimum Unidirectional Link Delay (RFC 8570), `2` = TE Default Metric.
   - **Calc-Type (1 byte):** `0` = standard SPF.
   - **Priority (1 byte):** `0–255` election priority.
   - **Sub-TLVs:** Exclude-Any, Include-Any, or Include-All Administrative Groups (RFC 9350 §6), or Exclude Shared Risk Link Groups (SRLGs).
2. **Consistent FAD election (RFC 9350 §5.3):** Every router in the area must compute with the
   *exact same* FAD, or packets can loop. So routers elect one winning FAD per algorithm: **highest
   Priority** first, then **highest IS-IS System ID** on a tie. Operators usually advertise the FAD
   from two routers, for redundancy, and the rest of the area follows. A router that can't support
   the winning FAD (an unknown metric type, say) must stop participating in that algorithm (RFC
   9350 §5.3).
3. **Participation (RFC 9350 §11):** A router signals that it participates in algorithm `128` by listing `128` in its IS-IS SR-Algorithm sub-TLV (RFC 8667 §3.2). Any router that does not advertise `128` is excluded from the algorithm 128 topology.
4. **Per-algorithm Prefix-SIDs (RFC 9350 §14.1):** Each loopback advertises one Prefix-SID per algorithm (e.g., index `5` / label `16005` for Algorithm `0`, and index `105` / label `16105` for Algorithm `128`). The label itself encodes both *where* to go and *which constrained tree* to follow.

Step through a FAD election and what participation means, on the same six routers.

```show
title: Electing the FAD for algorithm 128
text: Step through two routers advertising different definitions and every router choosing the same winner.
simplifies: "A throwaway run of srmpls-flex-algo-constraints: r1's FAD from Task 2, then r4 set to priority 250. Only the fields that decide the election are shown."
scene:
  type: table
  from: "srmpls-flex-algo-constraints (throwaway run), FRR 10.4.1 show isis flex-algo 128 on r1 and r4"
tables:
  "definitions (FADs) for 128":
    columns: [source, priority, metric type, exclude-any]
    rows:
      - ["0000.0000.0001 (r1)", "200", igp, "bit 0"]
  "Who runs which definition":
    columns: [router, source, equal to local]
    rows:
      - [r1, "0000.0000.0001", "yes"]
      - [r4, "0000.0000.0001", "no"]
simulate:
  - caption: "r1 advertises a definition for 128 (a Flex-Algo Definition, FAD, in TLV 242): priority 200, IGP metric, leave out links with admin-group bit 0. It is the only candidate, so r1 and r4 both run it. r4 lists 128 but has no definition of its own, so Equal to local reads no."
    mark: {"definitions (FADs) for 128": {"0000.0000.0001 (r1)": ok}}
  - caption: "r4 now advertises its own definition for 128, priority 250, which leaves nothing out."
    tables: {"definitions (FADs) for 128": {set: [["0000.0000.0004 (r4)", "250", igp, "not-set"]]}}
  - caption: "Every router compares the candidates by priority, then by highest System ID. 250 beats 200, so both r1 and r4 now run r4's definition, and the constraint is gone area-wide."
    tables: {"Who runs which definition": {set: [[r1, "0000.0000.0004", "no"], [r4, "0000.0000.0004", "yes"]]}}
    mark: {"definitions (FADs) for 128": {"0000.0000.0004 (r4)": ok, "0000.0000.0001 (r1)": muted}}
  - caption: "Taking part is a separate signal: every router lists 128 in its SR-Algorithm sub-TLV and advertises a second Prefix-SID, such as r4's index 104 next to index 4."
    tables: {"Who runs which definition": {set: [[r4, "0000.0000.0004", "yes · index 104"]]}}
```

```quiz
question: "r1 and r2 both advertise a FAD for 128 with priority 200. Which one does every router use?"
choices:
  - text: "r2's: on a priority tie, the highest System ID wins, and 0000.0000.0002 > 0000.0000.0001"
    correct: true
    why: "Every router applies the same rule, so they all compute the same tree and avoid loops."
  - text: "r1's, because it was advertised first"
    why: "Timing would make routers disagree; RFC 9350 uses priority, then System ID."
  - text: "Each router uses the one from its nearest neighbor"
    why: "That could give different trees on neighboring routers and loop packets. The election is area-wide and deterministic."
```

<details class="deeper"><summary>Going deeper: the FAD on the wire, and where a delay metric comes from</summary>

The FAD is IS-IS sub-TLV 26 inside Router Capability TLV 242 (RFC 9350 §5.1). For "algorithm 128,
minimize delay, priority 200" the fixed part is four bytes after type and length:

| Byte | Field | Value |
|---|---|---|
| 1 | Flex-Algorithm | `128` (`0x80`) |
| 2 | Metric-Type | `1` (min unidirectional link delay) |
| 3 | Calc-Type | `0` (SPF) |
| 4 | Priority | `200` (`0xC8`) |

Constraints follow as sub-sub-TLVs: Exclude Admin Group (type 1), Include-Any (2), Include-All (3),
Definition Flags (4, whose M-flag says to use per-algorithm prefix metrics between areas) and
Exclude SRLG (5). A router that doesn't understand one of them must stop participating (§5.3),
because computing a different tree from its neighbors would create loops.

**Delay values.** Metric-Type 1 uses the Min Delay field of the Min/Max Unidirectional Link Delay
sub-TLV (type 34, RFC 8570 §4.2), a 24-bit value in microseconds. Routers fill it either from a static per-interface setting or
from active measurement such as the Two-Way Active Measurement Protocol (RFC 5357). If a
link has no delay advertised, an algorithm using delay prunes it (§13, rule 5): a missing metric
is never treated as zero.

</details>

### Link attributes (ASLA) and pruning order (RFC 9350 §12–§13)

To exclude or include links, operators tag interfaces with **Extended Administrative Groups** (RFC
7308). These are a bit mask of named affinities, such as bit `0` = `HIGH-DELAY`. RFC 9350 §12 says
where routers advertise the link attributes Flex-Algo uses: in an **Application-Specific Link
Attributes (ASLA)** sub-TLV (RFC 8919), with the **Flex-Algo application bit (`0x10`, bit 3)** set.
That keeps Flex-Algo's attributes apart from older RSVP-TE ones.

Before running SPF for algorithm `128`, every participating router prunes the Link-State Database (LSDB) in a strict order (RFC 9350 §13):

```mermaid
flowchart LR
  LSDB[(IS-IS LSDB)] --> E1["1. Drop non-participating<br/>routers"]
  E1 --> E2["2. Drop links matching<br/>Exclude-Any or an excluded SRLG"]
  E2 --> E3["3. Keep only links matching<br/>Include-Any / Include-All"]
  E3 --> E4["4. Drop links with no value<br/>for the FAD's metric"]
  E4 --> SPF["5. Run SPF using<br/>FAD Metric-Type"]
```

Sometimes a destination has no surviving path in algorithm `128`. Then RFC 9350 §14.1 says packets
carrying an algorithm `128` label **must be dropped**, never leaked onto Algorithm `0`.

BGP can still move *new* traffic, though. Say a service route resolves through a policy that goes
inactive when the algorithm `128` label disappears. BGP fallback may then send new packets over
Algorithm `0`, unless a policy blocks that.

Step through algorithm 128 with an Exclude-Any constraint on a link tagged `HIGH-DELAY`.

```show
title: Pruning, then SPF, for algorithm 128
text: Step through the pruning order and the one-label path for 16105, then a path that no longer exists.
simplifies: r2–r3 carries the high-delay affinity (bit 0) in an ASLA sub-TLV; the FAD excludes it. Metrics are not shown.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "Algorithm 128 SPF on r1":
    columns: [step, result]
    rows: []
simulate:
  - caption: Step 1, drop routers that don't list 128. All six participate, so nothing is dropped.
    tables: {"Algorithm 128 SPF on r1": {set: [["1. participants", all six]]}}
  - caption: Step 2, drop links matching Exclude-Any. r2–r3 carries the high-delay affinity, so it leaves the algorithm-128 graph (algorithm 0 still uses it).
    links: {r2:r3: blocked}
    ports: {r2:r3: {text: high delay, tone: bad}}
    tables: {"Algorithm 128 SPF on r1": {set: [["2. Exclude-Any", "r2–r3 removed"]]}}
  - caption: SPF on what is left gives the south path. A packet with the single label 16105 follows it, and every router agrees because they computed the same pruned tree.
    tables: {"Algorithm 128 SPF on r1": {set: [["3-4. SPF", "r1, r4, r6, r5"]]}}
    send: [{path: [r1, r4, r6, r5], label: "16105", color: "#2b8a3e"}]
  - caption: Now r4–r6 also fails. Algorithm 128 has no path left to r5, so packets carrying 16105 are dropped rather than leaking onto the north path of algorithm 0.
    links: {r4:r6: down}
    send: [{path: [r1, r4], label: "16105", color: "#2b8a3e", drop: "no algo-128 path"}]
```

```quiz
question: "A participating router does not support the winning FAD's metric type. What must it do?"
choices:
  - text: "Stop participating in that algorithm, so it is left out of the algorithm's tree"
    correct: true
    why: "Computing with a different definition could make it disagree with its neighbors and loop packets."
  - text: "Compute algorithm 128 with the IGP metric instead"
    why: "Using a different metric than everyone else is exactly what causes inconsistent trees."
  - text: "Advertise its own FAD with priority 255"
    why: "That would override the area's definition for everyone, the 'rogue FAD' problem."
```

```quiz
question: "Algorithm 128 loses its last path to r5. What happens to packets that arrive carrying 16105?"
choices:
  - text: "They are dropped"
    correct: true
    why: "RFC 9350 forbids silently forwarding them over algorithm 0, which may violate the constraint, such as avoiding a link."
  - text: "They fall back to the algorithm 0 path"
    why: "The label demands the constrained tree; leaking onto another tree would break the promise the constraint makes."
  - text: "They are sent to r1 for re-routing"
    why: "There's no such mechanism; BGP may later re-resolve new traffic, but labeled packets in flight are dropped."
```

## Choosing between SR-TE policies and Flex-Algo

| Criterion | Explicit SR-TE Policies (RFC 9256) | Flexible Algorithm (RFC 9350) |
|---|---|---|
| Label stack depth | Multiple labels (depends on hops pinned) | **1 label** per destination (`16105`) |
| State at scale (500 PEs) | Up to `N²` headend policies | 1 FAD + 1 extra Prefix-SID per PE |
| Path control | Exact hop-by-hop or link-by-link pinning, weighted ECMP | Topology-wide constraint (low delay, avoid affinity) |
| Reroute after topology change | Headend/PCE must recompute or switch candidate path | IGP recomputes the constrained tree automatically |
| Best fit | Bandwidth-engineered flows, strict hop pinning, controller-driven TE | Domain-wide latency planes, disjoint dual-plane slices |

In practice, carriers combine both. Flex-Algo builds the domain-wide planes (low latency, or
disjoint paths) with single-label forwarding. SR-TE policies then steer specific BGP colors onto
them. Such a policy often carries a single Flex-Algo SID, or a Flex-Algo SID plus a waypoint.

```quiz
question: "A provider wants a low-latency plane to every one of 500 PEs. Why does Flex-Algo scale better than explicit policies?"
choices:
  - text: "One FAD and one extra Prefix-SID per PE gives every PE a low-latency path, with no per-pair policy"
    correct: true
    why: "Policies grow with PE pairs (up to N²). Flex-Algo is one more tree computed by the IGP itself."
  - text: "Flex-Algo needs no IGP"
    why: "Flex-Algo lives inside the IGP; it computes extra trees from the same link-state database."
  - text: "Flex-Algo pins every hop exactly"
    why: "Pinning exact hops is what explicit policies do; Flex-Algo applies a topology-wide rule."
```

## Seen in a running lab

In `srmpls-traffic-engineering-color-steering`, `r1` holds one policy towards `r5` with two
candidate paths, and `r5` tags the Gold prefix with color 100:

```text
r1# show sr-te policy detail

Endpoint: 10.255.0.5  Color: 100  Name:   BSID: 24001  Status: Active
    Preference: 100  Name: BACKUP  Type: explicit  Segment-List: VIA-NORTH  Protocol-Origin: Local
  * Preference: 200  Name: PRIMARY  Type: explicit  Segment-List: VIA-SOUTH  Protocol-Origin: Local

r1# show bgp ipv4 unicast 192.168.3.0/24
...
    10.255.0.5 (metric 40) from 10.255.0.5 (10.255.0.5)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Extended Community: Color:00:100
...
r1# show ip route 192.168.3.0/24
...
  *   10.0.2.1, via eth2, label 16006/16005, weight 1

r1# show ip route 192.168.2.0/24
...
  *   10.0.1.1, via eth1, label 16005, weight 1

r1# show mpls table
...
 24001          SR-TE       10.0.2.1  16006/16005
```

What the output shows:

- The policy is keyed by `<color 100, endpoint 10.255.0.5>`. The `*` marks the active candidate
  path, `PRIMARY`, chosen for its higher preference.
- `Color:00:100` is the Color Extended Community: CO bits `00`, color `100`.
- The Gold route matches the policy and leaves on `eth2` (south, towards `r4`). Uncolored Bulk
  follows the IGP's best path north, with the single label `16005`.
- `VIA-SOUTH` is configured as `16004, 16006, 16005`, yet only `16006/16005` is pushed. `16004` is
  the neighbor `r4`'s node SID, which PHP would remove at once. So `r1` drops it and sends the
  packet to `r4` directly.
- The BSID `24001` sits in the label table with the same stack.

In `srmpls-flex-algo-low-latency`, algorithm 128 excludes links carrying the `HIGH-DELAY` affinity
(bit 0, set on the delayed `r2–r3` link), and `r5` advertises a second prefix SID for it:

```text
r1# show isis database detail r5.00-00
...
  Extended IP Reachability: 10.255.0.5/32 (Metric: 10)
    Subtlvs:
      SR Prefix-SID Index: 5, Algorithm: 0, Flags: NODE PHP
      SR Prefix-SID Index: 105, Algorithm: 128, Flags: NODE PHP
...
r1# show isis flex-algo
Area core: Algorithm 128
...
 Elected and running Flexible-Algorithm Definition:
  Source: 0000.0000.0001
  Priority: 200
...
  Metric type: igp
...
  Exclude-any admin-group: 0x00000001
            Bit positions: 0
...
r1# show mpls table
...
 16005          SR (IS-IS)  10.0.1.1  16005
...
 16105          SR (IS-IS)  10.0.2.1  16105
...
```

One loopback, two SIDs: index 5 for the default algorithm and index 105 for algorithm 128. `r1`
won the Flexible Algorithm Definition election (it is the `Source`, priority 200). Label `16005`
follows the IGP metric north, while `16105` leaves south via `10.0.2.1`, because algorithm 128's
tree is computed without the excluded `r2–r3` link. In this lab the Gold route resolves to
`label 16105` through an SR policy whose segment list is just that one SID.

## What goes wrong and how you see it

- **Headend-only validation blind spot.** An explicit SR-TE candidate path stays `Active` as long
  as its *first* segment resolves on the headend. A link further down can break while the first hop
  stays up. Then traffic is silently dropped, unless **Seamless Bidirectional Forwarding Detection
  (S-BFD, RFC 7880)** checks the whole policy path end to end.
- **One-way steering.** A policy only on `r1` puts `r1 → r5` traffic on the low-latency plane. Return
  traffic, `r5 → r1`, still takes the slow default path. Only one direction of the round trip gets
  faster.
- **Rogue high-priority FAD.** The highest-priority FAD wins area-wide. So one misconfigured router
  advertising a conflicting FAD at priority `255` rewrites every router's algorithm `128` paths at
  once.
- **Untrusted BGP Color communities.** Color (`0x030b`) is a transitive extended community. Accept
  it from an eBGP peer and outsiders can steer their bulk traffic onto your premium tunnels. Strip
  it at the edge.

Step through the headend-only validation blind spot.

```show
title: An explicit path breaks beyond its first segment
text: Step through a failure on r6–r5 while PRIMARY's first segment still resolves on r1.
simplifies: PRIMARY's list pins r6 and then r5's link from r6 with an Adj-SID, so IS-IS can't route around the failure. No S-BFD is running.
stage:
  nodes:
    r1: {at: [60, 140], label: headend}
    r2: {at: [260, 40], label: north}
    r3: [460, 40]
    r4: {at: [260, 240], label: south}
    r6: [460, 240]
    r5: {at: [660, 140], label: endpoint}
  links: [r1-r2, r2-r3, r3-r5, r1-r4, r4-r6, r6-r5]
tables:
  "r1: policy (r5, 100)":
    columns: [candidate path, state]
    rows:
      - [PRIMARY, "valid · active"]
simulate:
  - caption: PRIMARY's first segment resolves via r4, so r1 considers the path valid and sends Gold traffic along it.
    send: [{path: [r1, r4, r6, r5], label: "Gold", color: "#2b8a3e"}]
  - caption: The r6–r5 link fails. r1's first segment still resolves, so the policy stays active.
    links: {r6:r5: down}
    ports: {r6:r5: {text: down, tone: muted}}
  - caption: Traffic follows the pinned path and dies at r6. Seamless BFD probing along the whole policy would have caught this and switched to BACKUP.
    send: [{path: [r1, r4, r6, r5], label: "Gold", color: "#2b8a3e", drop: "link down at r6"}]
```

```quiz
question: "A policy is configured only on r1 toward r5, using the low-latency path. What happens to round-trip delay between the sites?"
choices:
  - text: "Only the r1-to-r5 direction improves; r5's replies still take r5's default path"
    correct: true
    why: "SR policies are unidirectional. For both directions, r5 needs its own policy toward r1."
  - text: "Both directions improve, because the reply follows the same path back"
    why: "Nothing makes return traffic follow the forward path; r5 routes by its own tables."
  - text: "Neither direction improves until both ends are configured"
    why: "The forward direction is steered as soon as r1's policy is active."
```

## Check your understanding

1. Headend `r1` has two valid candidate paths for `<color 100, endpoint 10.255.0.5>`: `BACKUP` (preference `100`, Local) and `PRIMARY` (preference `200`, PCEP). Which one becomes active, and what happens to BSID `24001`?

   <details class="deeper"><summary>Answer</summary>

   `PRIMARY` wins because preference (`200 > 100`) is evaluated before Protocol-Origin. BSID `24001` stays `24001`, while its underlying LFIB next hop and label stack switch atomically to `PRIMARY`'s segment list.

   </details>

2. Why does a router strip the first label (`16004`) from `[16004, 16006, 16005]` when `r4` is directly connected with PHP enabled?

   <details class="deeper"><summary>Answer</summary>

   `r1` is already the penultimate hop for `16004` (`r4`), whose LFIB action is `implicit-null` (pop). Stripping `16004` at `r1` sends the packet directly out the link to `r4` with `[16006, 16005]`, saving 4 bytes of MPLS header overhead.

   </details>

3. Two routers advertise a FAD for algorithm `128`: `r1` at priority `200` (excluding bit 0) and `r4` at priority `250` (no constraints). Which definition does `r6` run?

   <details class="deeper"><summary>Answer</summary>

   `r4`'s definition. Every router elects the highest-priority FAD (`250 > 200`), so the whole area drops the bit-0 exclusion and algorithm `128` reverts to the unconstrained topology.

   </details>

4. Why is Flex-Algo preferred over explicit SR-TE policies when you want every PE in a 500-router backbone to have a low-latency path to every other PE?

   <details class="deeper"><summary>Answer</summary>

   Flex-Algo requires only one FAD and one extra Prefix-SID per PE (500 labels, single-label forwarding, automatic IGP rerouting), whereas explicit SR-TE would require up to 250,000 per-pair policies.

   </details>

## Where you'll see this

- `srmpls-traffic-engineering-sr-policies`: building `<headend, color, endpoint>` policies, explicit segment lists, and BSIDs with first-segment PHP reduction.
- `srmpls-traffic-engineering-candidate-paths`: preference-based candidate-path selection and atomic BSID switchover.
- `srmpls-traffic-engineering-color-steering`: tagging prefixes with BGP Color Extended Communities (`0x030b`) and steering them on the headend.
- `srmpls-flex-algo-definitions`: FAD advertisement, election, participation, and per-algorithm Prefix-SIDs.
- `srmpls-flex-algo-constraints`: tagging links with Extended Admin Groups in ASLA and pruning links in algorithm `128`.
- `srmpls-flex-algo-low-latency`: steering Gold onto a single-label Flex-Algo SID and testing failure fallback.
- `srmpls-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 9256 §2.3, §2.7, §2.9, §2.10](https://www.rfc-editor.org/rfc/rfc9256#section-2.9): Protocol-Origin defaults, default preference 100, candidate path tie-breaks and re-selection, policy validity
- [RFC 9256 §5.1–§5.2](https://www.rfc-editor.org/rfc/rfc9256#section-5.1): when an explicit segment list is invalid; dynamic candidate paths
- [RFC 9256 §6.2, §6.2.1](https://www.rfc-editor.org/rfc/rfc9256#section-6.2): where BSIDs come from and why a dynamic BSID survives candidate-path changes
- [RFC 9256 §8.8.1](https://www.rfc-editor.org/rfc/rfc9256#section-8.8.1): color-only steering fallbacks; [RFC 9830 §2.1, §3](https://www.rfc-editor.org/rfc/rfc9830#section-3): SR Policy SAFI 73, the C and O bits, Type 3 treated as Type 0
- [RFC 8664](https://www.rfc-editor.org/rfc/rfc8664): PCEP extensions for Segment Routing, the SR Explicit Route Object
- [RFC 9350 §1, §5.1, §5.3, §6, §13](https://www.rfc-editor.org/rfc/rfc9350#section-13): February 2023, authors from Cisco, Juniper and Edward Jones; §1: IGP metric reflecting bandwidth while traffic is delay-sensitive, affinity constraints, such paths installed as traffic-engineered paths, a Prefix-SID that represents a path computed for one Flex-Algorithm; the FAD sub-TLV, stopping participation, constraint sub-sub-TLVs, pruning rules
- [RFC 8570 §4.2](https://www.rfc-editor.org/rfc/rfc8570#section-4.2): Min/Max Unidirectional Link Delay sub-TLV; [RFC 5357](https://www.rfc-editor.org/rfc/rfc5357): Two-Way Active Measurement Protocol
