# Customer signaling with NO_EXPORT and Large Communities

## Scenario

`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now enforces valley-free routing, advertising all three of `cust`'s prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) to both `peer` (AS 65200) and `transit` (AS 65300). Now `cust` (FRRouting (FRR), AS 65100) wants `198.51.101.0/24` kept strictly local to AS 65001 and `198.51.100.0/24` advertised to `peer` but withheld from `transit`. In this lab you implement both with `NO_EXPORT` and Large Communities.

| Prefix | Customer goal | Community signal | Result on `peer` / `transit` |
|---|---|---|---|
| `198.51.101.0/24` | Local to AS 65001 only | `no-export` (Request for Comments (RFC) 1997) | Suppressed from both |
| `198.51.100.0/24` | Reach `peer`, hide from `transit` | `65001:1:65300` (RFC 8092) | Reaches `peer`, blocked from `transit` |

## Concepts for this lab

With valley-free routing in place (`bgp-policy-communities-valley-free`), `isp` advertises all of `cust`'s prefixes to both `peer` and `transit`. In practice, multihomed customers frequently need finer control over individual prefixes — keeping a staging subnet local, withholding one prefix from a specific upstream, requesting AS-path prepending, or blackholing an attacked `/32` — without waiting for manual provider edits. Two community mechanisms deliver that self-service signaling (see `bgp-reading-policy-and-communities` for the full wire formats):

- **Well-known standard communities (RFC 1997):** Reserved 32-bit values honored automatically by every Border Gateway Protocol (BGP) speaker with no custom policy required. **`NO_EXPORT`** (`0xFFFFFF01`) keeps a route inside the receiving AS (allowing Internal BGP (iBGP) propagation across your backbone while blocking all External BGP (eBGP) advertisement). **`NO_ADVERTISE`** (`0xFFFFFF02`) is even stricter: it blocks re-advertisement to *any* peer, including iBGP.
- **BGP Large Communities (RFC 8092, Attribute Type `32`, optional transitive):** 96-bit communities carrying three 32-bit unsigned integers — `Global-Administrator : Local-Data-1 : Local-Data-2`. Standard 32-bit communities (`16:16`) broke once 4-octet Autonomous System Numbers (ASNs, RFC 6793) arrived, and 64-bit Extended Communities (RFC 4360, Type `16`) still lacked space for two 32-bit ASNs plus an action code. RFC 8195 documents the common layout `Operator-ASN : Action : Target-ASN`. The numbers mean only what the operator publishes, so in AS 65001's scheme `65001:1:65300` means "AS 65001, do action 1 (do not advertise) toward AS 65300".

```figure
type: header
title: "Standard community: 4 bytes, written 65001:100"
note: "Layout from RFC 1997."
fields:
  - {name: Autonomous System, short: ASN, bits: 16, value: 65001, about: "The AS that defines the tag"}
  - {name: Value, bits: 16, value: 100, about: "What that AS means by the tag"}
```

```figure
type: header
title: "Extended community: 8 bytes"
note: "Layout from RFC 4360 §2."
fields:
  - {name: Type (high-order), short: Type, bits: 8, about: "Community family and whether it is transitive"}
  - {name: Sub-Type (low-order), short: Sub-Type, bits: 8, about: "Which community within that family, such as route target"}
  - {name: Value, bits: 48, about: "Structure depends on the type"}
```

```figure
type: header
title: "Large community: 12 bytes, written 65001:1:65300"
note: "Layout from RFC 8092 §3."
fields:
  - {name: Global Administrator, bits: 32, value: 65001, about: "The AS number that defines the tag, up to 4 bytes"}
  - {name: Local Data Part 1, bits: 32, value: 1, highlight: true, about: "First number the administrator defines, here the action"}
  - {name: Local Data Part 2, bits: 32, value: 65300, highlight: true, about: "Second number the administrator defines, here the target AS"}
```

Trace what happens to both customer prefixes inside `isp`:

- **`198.51.101.0/24` (`no-export`):** `cust` attaches RFC 1997's well-known `NO_EXPORT` (`0xFFFFFF01`). `isp` accepts it into `Loc-RIB` (and would share it over Internal BGP (iBGP) inside AS `65001`), yet automatically withholds it from both `peer` and `transit` with zero custom export rules.
- **`198.51.100.0/24` (`65001:1:65300`):** `cust` attaches Large Community `65001:1:65300`, and `isp`'s `import-cust` appends `65001:100` (`add`), so the route enters `Loc-RIB` carrying **both** communities. In `export-to-peer`, it matches `comm-cust` and is advertised normally. In `export-to-transit`, **statement order is critical**: a `reject` statement matching `65001:1:65300` must sit *before* the general `accept` statement matching `65001:100`, otherwise `statement 10` matches first and leaks the prefix to `transit`. Because SR Linux evaluates policy statements in insertion order (`ordered-by-user`) rather than by statement number, you delete and re-add `statement 10` after inserting `statement 5`.

In `show network-instance default protocols bgp routes ipv4 prefix ... detail` on `isp`, verify both results directly: `198.51.100.0/24` displays `Communities : 65001:100, 65001:1:65300` and `was advertised to: [ 10.0.2.1 ]` (`peer` only), while `198.51.101.0/24` displays `no-export` and is advertised to zero eBGP peers. Notice also that SR Linux stores standard, well-known, and Large Communities in one unified `community-set`, whereas FRR keeps `set community` and `set large-community` separate.

## Before you start

- `bgp-policy-communities-valley-free`: valley-free export policies and community matching.

## Well-known `NO_EXPORT` and RFC 8092 Large Communities

Customers often need to steer where their Internet Service Provider (ISP) advertises specific prefixes without opening a support ticket for manual policy edits. Border Gateway Protocol (BGP) gives customers two self-service signaling tools:

- **Well-known `NO_EXPORT` (Request for Comments (RFC) 1997):** A built-in "do not leave this AS" sticker understood by every BGP router. When `cust` attaches `no-export` to `198.51.101.0/24`, `isp` keeps the route internally (and may still share it over Internal Border Gateway Protocol (iBGP)) but refuses to advertise it to **any** External Border Gateway Protocol (eBGP) neighbor — with zero custom export policy needed on `isp`.
- **BGP Large Communities (RFC 8092):** When `cust` wants `198.51.100.0/24` advertised to `peer` (AS 65200) but withheld from `transit` (AS 65300), `NO_EXPORT` is too blunt. Large Communities carry three 32-bit integers (`Global-Administrator : Action : Target ASN`, where ASN is an Autonomous System Number), so `65001:1:65300` cleanly means "AS 65001, run action 1 (do not advertise) toward AS 65300":

```text
Global-Administrator : Local-Data-1 (Action) : Local-Data-2 (Target ASN)
       65001         :          1            :          65300
```

Step through both signals, as they'll behave once Task 1 is in place:

```show
title: Two customer signals, two different reaches
text: Simulated. How isp treats each tagged prefix after Task 1.
tables:
  "Where each prefix ends up":
    columns: [prefix, signal, peer, transit]
    rows: []
simulate:
  - caption: cust announces 198.51.101.0/24 with NO_EXPORT and 198.51.100.0/24 with large community 65001:1:65300. isp also adds its own 65001:100 to both.
    send:
      - {from: cust, to: isp, label: "101/24 no-export", color: "#2b8a3e"}
      - {from: cust, to: isp, label: "100/24 65001:1:65300", color: "#2b8a3e", at: 0.4}
  - caption: NO_EXPORT needs no policy at all. isp keeps 198.51.101.0/24 for its own use but sends it to no eBGP neighbor.
    send:
      - {from: isp, to: peer, label: "198.51.101.0/24", color: "#c92a2a", drop: "no-export"}
      - {from: isp, to: transit, label: "198.51.101.0/24", color: "#c92a2a", drop: "no-export"}
    tables: {"Where each prefix ends up": {set: [["198.51.101.0/24", "no-export", "-", "-"]]}}
  - caption: 198.51.100.0/24 goes to peer, because export-to-peer has no rule about 65001:1:65300 and accepts 65001:100.
    send: [{from: isp, to: peer, label: "198.51.100.0/24", color: "#2b8a3e"}]
    tables: {"Where each prefix ends up": {set: [["198.51.100.0/24", "65001:1:65300", sent, "-"]]}}
  - caption: export-to-transit checks statement 5 first, lc-no-transit, and rejects it before statement 10 can accept its 65001:100.
    send: [{from: isp, to: transit, label: "198.51.100.0/24", color: "#c92a2a", drop: "statement 5"}]
    tables: {"Where each prefix ends up": {set: [["198.51.100.0/24", "65001:1:65300", sent, "rejected"]]}}
```

**Predict:** After `cust` tags `198.51.100.0/24` with `65001:1:65300` and `198.51.101.0/24` with `no-export`, which exact prefixes will remain on `transit` (AS 65300) and `peer` (AS 65200)?

**Task 1.** On `cust` (FRR), tag `198.51.100.0/24` with Large Community `65001:1:65300` and `198.51.101.0/24` with well-known `no-export` in `route-map TO-ISP`, and on `isp` (SR Linux) add `statement 5` (before `statement 10`) in `export-to-transit` to reject `lc-no-transit`:

```on:cust
configure terminal
ip prefix-list PFX-NO-TRANSIT seq 10 permit 198.51.100.0/24
ip prefix-list PFX-NO-EXPORT seq 10 permit 198.51.101.0/24
route-map TO-ISP permit 10
 match ip address prefix-list PFX-NO-TRANSIT
 set large-community 65001:1:65300 additive
exit
route-map TO-ISP permit 20
 match ip address prefix-list PFX-NO-EXPORT
 set community no-export additive
exit
end
```

```on:isp
enter candidate
delete / routing-policy policy export-to-transit statement 10
set / routing-policy community-set lc-no-transit member [ 65001:1:65300 ]
set / routing-policy policy export-to-transit statement 5 match bgp community-set lc-no-transit
set / routing-policy policy export-to-transit statement 5 action policy-result reject
set / routing-policy policy export-to-transit statement 10 match bgp community-set comm-cust
set / routing-policy policy export-to-transit statement 10 action policy-result accept
commit now
```

SR Linux evaluates policy statements in insertion order (`ordered-by-user`), not numerically by name, so deleting and re-adding `statement 10` places `statement 5` ahead of it.

Wait 5 seconds, then inspect both prefixes on `isp` and `transit`:

```on:isp
show network-instance default protocols bgp routes ipv4 prefix 198.51.100.0/24 detail
show network-instance default protocols bgp routes ipv4 prefix 198.51.101.0/24 detail
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 198.51.100.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:transit
show bgp ipv4 unicast
```

On `isp`, `198.51.100.0/24` shows `Communities : 65001:100, 65001:1:65300` and `was advertised to: [ 10.0.2.1 ]` (`peer` only), while `198.51.101.0/24` shows `no-export` and is advertised to no eBGP peer. Run **Traceroute h1 → h2** from **Tests** to confirm `h1 → cust → isp → peer → h2` still works.

Step through the UPDATE messages behind that output, with the signals `cust` attached:

```show
title: Selective suppression via NO_EXPORT and Large Community 65001:1:65300
text: After Task 1, 198.51.101.0/24 (no-export) stays inside isp, while 198.51.100.0/24 (65001:1:65300) reaches peer but is blocked from transit.
simulate:
  - caption: cust's route-map TO-ISP attaches well-known NO_EXPORT to 198.51.101.0/24. isp accepts it (adding its own 65001:100) but, by RFC 1997, sends it to no eBGP neighbor.
    send:
      - {from: cust, to: isp, label: "198.51.101.0/24 [no-export]", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 198.51.101.0/24, AS_PATH: "65100", COMMUNITY: no-export}, tag: [NLRI, COMMUNITY]}
    ports: {isp:e1-1: {text: "101/24: keep", tone: warn}}
  - caption: cust attaches Large Community 65001:1:65300 to 198.51.100.0/24, which asks isp (global administrator 65001) not to advertise it (action 1) to AS 65300.
    send:
      - {from: cust, to: isp, label: "198.51.100.0/24 [65001:1:65300]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: "65100", LARGE_COMMUNITY: "65001:1:65300"}, tag: [NLRI, LARGE_COMMUNITY]}
  - caption: export-to-peer has no rule about the large community and accepts the 65001:100 tag, so peer gets 198.51.100.0/24.
    send:
      - {from: isp, to: peer, label: "198.51.100.0/24 → peer (OK)", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65001 65100, NEXT_HOP: 10.0.2.0}, tag: [NLRI, AS_PATH]}
  - caption: export-to-transit checks statement 5 first. It matches lc-no-transit and rejects the route before statement 10 is ever checked. transit gets neither prefix.
    send:
      - {from: isp, to: transit, label: "198.51.100.0/24 → transit (BLOCKED)", color: "#c92a2a", drop: "statement 5 (lc-no-transit)"}
```

### What happened

Statement order inside `export-to-transit` did the work: placing `statement 5` (`lc-no-transit` → `reject`) **before** `statement 10` (`comm-cust` → `accept`) blocked `198.51.100.0/24` from AS 65300 even though it also carried `65001:100`. Meanwhile `198.51.101.0/24` needed no policy rule at all — SR Linux honored RFC 1997's built-in `no-export` automatically.

```show
title: Why statement order matters
text: Simulated. A what-if; export-to-transit with statement 10 evaluated before statement 5.
simulate:
  - caption: 198.51.100.0/24 carries both 65001:100 and 65001:1:65300. Statement 10, match 65001:100 and accept, is checked first.
    ports: {isp:e1-3: {text: "stmt 10 matches", tone: warn}}
  - caption: Evaluation stops at the first match, so the route is sent to transit and statement 5's reject is never reached. The customer's request is silently ignored.
    send: [{from: isp, to: transit, label: "198.51.100.0/24", color: "#c92a2a"}]
    ports: {isp:e1-3: {text: leaked, tone: bad}}
```

<details class="deeper"><summary>Going deeper: 4-octet ASNs, RFC 8092 wire format, and vendor community syntax</summary>

Well-known `NO_EXPORT` has fixed 32-bit value `0xFFFFFF01` (RFC 1997). Standard 32-bit communities (`16-bit ASN : 16-bit value`) could not fit two 32-bit ASNs once 4-octet ASNs (RFC 6793) arrived, and 64-bit Extended Communities (RFC 4360) still lacked room for `32-bit ASN : Action : 32-bit Target ASN`. **RFC 8092** solved this with a **96-bit** optional transitive attribute (type `32`), and **RFC 8195** documents `ASN:Action:Target` conventions.

**SR Linux vs FRR:** SR Linux 25.10 stores standard, well-known, and large communities in one unified `community-set`, while FRR 10.4 separates `bgp community-list` / `set community` from `bgp large-community-list` / `set large-community`.

</details>

<details class="deeper"><summary>Going deeper: the well-known communities and what each one does</summary>

Well-known communities are values in the reserved range `65535:0`–`65535:65535` (`0xFFFF0000`–`0xFFFFFFFF`). Only the first three below come from RFC 1997, which says every community-aware BGP speaker implements them. The others are defined later, and a router acts on them only if a policy or a feature tells it to.

| Value | Name | Defined in | What it does |
| --- | --- | --- | --- |
| `0xFFFFFF01` (`65535:65281`) | `NO_EXPORT` | RFC 1997 | Don't send outside this AS (or outside this confederation) |
| `0xFFFFFF02` (`65535:65282`) | `NO_ADVERTISE` | RFC 1997 | Don't send to any peer, iBGP included |
| `0xFFFFFF03` (`65535:65283`) | `NO_EXPORT_SUBCONFED` | RFC 1997 | Don't send to any external peer, including other member ASes of a confederation |
| `65535:0` | `GRACEFUL_SHUTDOWN` | RFC 8326 | "I'm about to take this link down": receivers lower `LOCAL_PREF` so traffic moves first |
| `65535:1` | `ACCEPT_OWN` | RFC 7611 | Lets a Provider Edge router accept a Virtual Private Network (VPN) route it originated itself, after a route reflector changed the route's targets |
| `65535:6` / `65535:7` | `LLGR_STALE` / `NO_LLGR` | RFC 9494 | Long-lived graceful restart marking |
| `65535:666` | `BLACKHOLE` | RFC 7999 | "Drop traffic to this prefix", honored only where the provider has agreed to it |

`NO_EXPORT` is checked when a route is **sent**, not when it is received. That's why `isp` keeps `198.51.101.0/24` in its own `Loc-RIB` and still uses it to forward traffic to `cust`; it just never puts it in an eBGP `Adj-RIB-Out`.

A mistake to avoid is a customer attaching `NO_EXPORT` to its **only** announcement of a prefix to a single upstream. The upstream uses the route but never re-announces it, so the rest of the Internet can't reach that prefix through that upstream. `NO_EXPORT` suits more-specific routes used for traffic engineering inside a provider, with a covering aggregate announced normally.

</details>

<details class="deeper"><summary>Going deeper: a large community byte by byte</summary>

`65001:1:65300` is three 4-byte unsigned integers, so it is always 12 bytes:

| Field | Decimal | Hex on the wire |
| --- | --- | --- |
| Global Administrator | 65001 | `00 00 FD E9` |
| Local Data Part 1 | 1 | `00 00 00 01` |
| Local Data Part 2 | 65300 | `00 00 FF 14` |

The attribute in the BGP UPDATE message adds a 3-byte header: flags `0xC0` (optional, transitive), type `32` (`0x20`), length `12` (`0x0C`). So the whole attribute is `C0 20 0C 00 00 FD E9 00 00 00 01 00 00 FF 14`, 15 bytes. A second large community on the same route adds 12 more bytes and changes the length to 24.

RFC 8092 rules that matter in practice:

- The attribute length must be a non-zero multiple of 12. If it isn't, the receiver treats the UPDATE as a withdrawal of its routes (RFC 8092 §6, using the RFC 7606 treat-as-withdraw approach), instead of resetting the session.
- Senders must not repeat a value, and a receiver silently removes any duplicates (§3); duplicates alone don't make the attribute malformed.
- The Global Administrator should be the ASN of the network that defines the meaning. A large community whose first field is a private ASN, or someone else's ASN, carries no agreed meaning on the Internet.

The same request written as a standard community would need two 32-bit ASNs in 32 bits in total, which is impossible once either ASN is above 65535. That is the whole reason large communities exist.

</details>

<details class="deeper"><summary>Going deeper: how a provider implements action communities</summary>

An action community does nothing until the provider writes a policy that looks for it. In this lab, `65001:1:65300` works only because `isp`'s export policy toward `transit` has a statement that matches it and rejects. A safe implementation of each action has three pieces:

1. **Accept it only from customers.** Scrub `65001:*:*` large communities and `65001:*` standard communities from peers and transit at import, so only customers can ask for actions.
2. **Check the prefix first.** The action applies only to prefixes that already passed the customer's prefix filter. Otherwise a customer could, for example, attach a "do not advertise" or blackhole value to a prefix it doesn't own.
3. **Match it at export, before the general accept.** The "do not send to AS X" check sits in the policy toward AS X, ahead of the statement that accepts all customer routes.

RFC 8195 §4 gives example action families: do not export to a given AS or region, prepend toward a given AS or region, and change `LOCAL_PREF` inside the provider (making the link a backup). Blackholing (RFC 7999) is another. RFC 8195 §2 encourages providers to publish the values they support.

Blackholing deserves extra care. A `/32` with `BLACKHOLE` makes the provider drop all traffic toward that address, which is the point during an attack and a disaster if misused. RFC 7999 says a receiver accepts it only under conditions agreed with the customer, such as prefixes the customer is authorized to announce (§3.3), notes that blackhole prefixes are typically `/32` or `/128`, and says it should add `NO_EXPORT` or `NO_ADVERTISE` so the blackhole stays local (§3.2).

</details>

```quiz
question: "Why did `isp` need no policy change at all for `198.51.101.0/24` (`no-export`)?"
choices:
  - text: "NO_EXPORT is a well-known community that every BGP router acts on by itself"
    correct: true
    why: "RFC 1997 reserves it with a fixed meaning: never advertise outside the local AS. No custom rule is needed."
  - text: "`export-to-transit` statement 5 covers it too"
    why: "Statement 5 matches the large community `65001:1:65300` only. `198.51.101.0/24` is held back by NO_EXPORT on every eBGP session."
  - text: "`cust` didn't announce it to `isp`"
    why: "`cust` did announce it, and `isp` has it in its table. It just isn't passed to any other AS."
```

```quiz
question: "`198.51.100.0/24` carries `65001:100` and `65001:1:65300`. Why must the reject statement come before the customer-accept statement?"
choices:
  - text: "Statements are evaluated in order and the first match ends the evaluation"
    correct: true
    why: "If the general accept came first it would match `65001:100` and the specific reject would never be checked."
  - text: "Large communities are only checked after standard ones"
    why: "The policy checks whatever its statements ask for, in statement order, whatever the community type."
  - text: "Reject statements are ignored when they come last"
    why: "A reject works anywhere, but only on routes that reach it without matching an earlier statement."
```

```quiz
question: "Why use `65001:1:65300` instead of NO_EXPORT for `198.51.100.0/24`?"
choices:
  - text: "NO_EXPORT would also block it from `peer`; the large community blocks only AS 65300"
    correct: true
    why: "NO_EXPORT stops every eBGP neighbor. The large community names one action and one target AS."
  - text: "NO_EXPORT doesn't work on SR Linux"
    why: "It works: `198.51.101.0/24` in this same lab is held back by NO_EXPORT."
  - text: "Standard communities can't carry the value 65300"
    why: "65300 fits in 16 bits. The issue is the meaning: NO_EXPORT has one fixed, all-or-nothing meaning."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-policy-communities-customer-signaling
```

## Security lens

- If an ISP accepts Remotely Triggered Blackhole (RTBH) (`65535:666`, RFC 7999) or suppression communities without validating prefix ownership, one customer can blackhole or hide another customer's Internet Protocol (IP) space.
- Notice it: inspect received communities and export targets with `show network-instance default protocols bgp routes ipv4 prefix 198.51.100.0/24 detail`.
- Stop it: accept signaling communities only on prefixes that already passed the customer's ingress prefix-set (and Resource Public Key Infrastructure (RPKI) or Internet Routing Registry (IRR) validation), and strip internal action communities on egress.

## Further consideration

1. Suppose `isp` has an internal route reflector inside AS 65001. Does `no-export` stop `isp` from advertising `198.51.101.0/24` to its iBGP route reflector, and which well-known RFC 1997 community stops even iBGP propagation?
2. Many ISPs let customers signal `BLACKHOLE` (`65535:666`, RFC 7999) on a `/32` during a Distributed Denial-of-Service (DDoS) attack. What happens inside `isp` when that `/32` is accepted, and what guardrails stop a customer from blackholing someone else's IP?

## Reference

- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): Well-known `NO_EXPORT` and `NO_ADVERTISE` communities
- [RFC 8092 & RFC 8195](https://www.rfc-editor.org/rfc/rfc8092): BGP Large Communities Attribute and operational conventions
- [Nokia SR Linux 25.10 Routing Policy Documentation](https://documentation.nokia.com/srlinux/): unified `community-set`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `set large-community additive`
- [RFC 7999](https://www.rfc-editor.org/rfc/rfc7999): BLACKHOLE community
- [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326): GRACEFUL_SHUTDOWN community
- [RFC 1997, Well-known Communities](https://www.rfc-editor.org/rfc/rfc1997): NO_EXPORT, NO_ADVERTISE, NO_EXPORT_SUBCONFED and the reserved range
- [RFC 7611](https://www.rfc-editor.org/rfc/rfc7611): ACCEPT_OWN (0xFFFF0001)
- [RFC 9494](https://www.rfc-editor.org/rfc/rfc9494): LLGR_STALE (0xFFFF0006) and NO_LLGR (0xFFFF0007)
- [RFC 8092 §3, §6](https://www.rfc-editor.org/rfc/rfc8092): large community format, duplicates, error handling
- [RFC 8195 §2, §4](https://www.rfc-editor.org/rfc/rfc8195): informational and action communities, action examples
- [RFC 7999 §3.2–3.3](https://www.rfc-editor.org/rfc/rfc7999#section-3.2): local scope and acceptance of blackholes
