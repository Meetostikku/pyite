# Customer signaling with NO_EXPORT and Large Communities

## Scenario

`isp` (Free Range Routing (FRR), Autonomous System (AS) 65001) now enforces valley-free routing, advertising all three of `cust`'s prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) to both `peer` (AS 65200) and `transit` (AS 65300). Now `cust` (FRR, AS 65100) wants `198.51.101.0/24` kept strictly local to AS 65001 and `198.51.100.0/24` advertised to `peer` but withheld from `transit`. In this lab you implement both with `NO_EXPORT` and Large Communities.

| Prefix | Customer goal | Community signal | Result on `peer` / `transit` |
|---|---|---|---|
| `198.51.101.0/24` | Local to AS 65001 only | `no-export` (Request for Comments (RFC) 1997) | Suppressed from both |
| `198.51.100.0/24` | Reach `peer`, hide from `transit` | `65001:1:65300` (RFC 8092) | Reaches `peer`, blocked from `transit` |

## Concepts for this lab

With valley-free routing in place (`bgp-policy-communities-valley-free-frr`), `isp` advertises all of `cust`'s prefixes to both `peer` and `transit`. In practice, multihomed customers frequently need finer control over individual prefixes — keeping a staging subnet local, withholding one prefix from a specific upstream, requesting AS-path prepending, or blackholing an attacked `/32` — without waiting for manual provider edits. Two community mechanisms deliver that self-service signaling (see `bgp-reading-policy-and-communities` for the full wire formats):

- **Well-known standard communities (RFC 1997):** Reserved 32-bit values honored automatically by every Border Gateway Protocol (BGP) speaker with no custom policy required. **`NO_EXPORT`** (`0xFFFFFF01`) keeps a route inside the receiving AS (allowing Internal BGP (iBGP) propagation across your backbone while blocking all External BGP (eBGP) advertisement). **`NO_ADVERTISE`** (`0xFFFFFF02`) is even stricter: it blocks re-advertisement to *any* peer, including iBGP.
- **BGP Large Communities (RFC 8092, Attribute Type `32`, optional transitive):** 96-bit communities carrying three 32-bit unsigned integers — `Global-Administrator : Local-Data-1 : Local-Data-2`. Standard 32-bit communities (`16:16`) broke once 4-octet Autonomous System Numbers (ASNs, RFC 6793) arrived, and 64-bit Extended Communities (RFC 4360, Type `16`) still lacked space for two 32-bit ASNs plus an action code. RFC 8195 standardizes the layout `Operator-ASN : Action : Target-ASN`, so `65001:1:65300` unambiguously means "AS 65001, execute action 1 (do not advertise) toward AS 65300".

```figure
type: header
title: "Standard community (RFC 1997): 4 bytes, written 65001:100"
fields:
  - {name: Autonomous System, short: ASN, bits: 16, value: 65001, about: "The AS that defines the tag"}
  - {name: Value, bits: 16, value: 100, about: "What that AS means by the tag"}
```

```figure
type: header
title: "Extended community (RFC 4360 §2): 8 bytes"
fields:
  - {name: Type (high-order), short: Type, bits: 8, about: "Community family and whether it is transitive"}
  - {name: Sub-Type (low-order), short: Sub-Type, bits: 8, about: "Which community within that family, such as route target"}
  - {name: Value, bits: 48, about: "Structure depends on the type"}
```

```figure
type: header
title: "Large community (RFC 8092 §3): 12 bytes, written 65001:1:65300"
fields:
  - {name: Global Administrator, bits: 32, value: 65001, about: "The AS number that defines the tag, up to 4 bytes"}
  - {name: Local Data Part 1, bits: 32, value: 1, highlight: true, about: "First number the administrator defines, here the action"}
  - {name: Local Data Part 2, bits: 32, value: 65300, highlight: true, about: "Second number the administrator defines, here the target AS"}
```

Trace what happens to both customer prefixes inside `isp`:

- **`198.51.101.0/24` (`no-export`):** `cust` attaches RFC 1997's well-known `NO_EXPORT` (`0xFFFFFF01`). `isp` accepts it into `Loc-RIB` (and would share it over Internal BGP (iBGP) inside AS `65001`), yet automatically withholds it from both `peer` and `transit` with zero custom export rules.
- **`198.51.100.0/24` (`65001:1:65300`):** `cust` attaches Large Community `65001:1:65300`, and `isp`'s `import-cust` appends `65001:100` (`additive`), so the route enters `Loc-RIB` carrying **both**. In `export-to-peer`, it matches `comm-cust` and is advertised normally. In `export-to-transit`, **sequence order is critical**: a `deny` sequence matching `65001:1:65300` must sit *before* the `permit 10` that matches `65001:100`, otherwise `permit 10` matches first and leaks the prefix to `transit`. FRR always evaluates sequences in numeric order, whatever order you typed them in, so a new `deny 5` lands ahead of `permit 10` on its own. (Leaving gaps between sequence numbers, `10`, `20`, `30`, is the habit that makes this possible.)

In `show bgp ipv4 unicast <prefix>` on `isp`, verify both results directly: `198.51.100.0/24` lists `Community: 65001:100` and `Large Community: 65001:1:65300` on separate lines and `Advertised to peers` without `transit` (`10.0.3.1`), while `198.51.101.0/24` lists `no-export` and `Not advertised to any peer`. FRR keeps the two kinds apart in configuration too: `set community` and `bgp community-list` for standard and well-known communities, `set large-community` and `bgp large-community-list` for large ones.

## Before you start

- `bgp-policy-communities-valley-free-frr`: valley-free export policies and community matching.

## Well-known `NO_EXPORT` and RFC 8092 Large Communities

Customers often need to steer where their Internet Service Provider (ISP) advertises specific prefixes without opening a support ticket for manual policy edits. Border Gateway Protocol (BGP) gives customers two self-service signaling tools:

- **Well-known `NO_EXPORT` (Request for Comments (RFC) 1997):** A built-in "do not leave this AS" sticker understood by every BGP router. When `cust` attaches `no-export` to `198.51.101.0/24`, `isp` keeps the route internally (and may still share it over Internal Border Gateway Protocol (iBGP)) but refuses to advertise it to **any** External Border Gateway Protocol (eBGP) neighbor — with zero custom export policy needed on `isp`.
- **BGP Large Communities (RFC 8092):** When `cust` wants `198.51.100.0/24` advertised to `peer` (AS 65200) but withheld from `transit` (AS 65300), `NO_EXPORT` is too blunt. Large Communities carry three 32-bit integers (`Global-Administrator : Action : Target ASN`, where ASN is an Autonomous System Number), so `65001:1:65300` cleanly means "AS 65001, run action 1 (do not advertise) toward AS 65300":

```text
Global-Administrator : Local-Data-1 (Action) : Local-Data-2 (Target ASN)
       65001         :          1            :          65300
```

```show
title: Selective suppression via NO_EXPORT and Large Community 65001:1:65300
text: After Task 1, 198.51.101.0/24 (no-export) stays inside isp, while 198.51.100.0/24 (65001:1:65300) reaches peer but is blocked from transit.
simulate:
  - {from: cust, to: isp, label: "198.51.101.0/24 [no-export]", at: 0, color: "#c92a2a"}
  - {from: cust, to: isp, label: "198.51.100.0/24 [65001:1:65300]", at: 0.6, color: "#1c7ed6"}
  - {from: isp, to: peer, label: "198.51.100.0/24 → peer (OK)", at: 1.6, color: "#2b8a3e"}
  - {from: isp, to: transit, label: "198.51.100.0/24 → transit (BLOCKED)", at: 1.8, color: "#c92a2a"}
```

**Predict:** After `cust` tags `198.51.100.0/24` with `65001:1:65300` and `198.51.101.0/24` with `no-export`, which exact prefixes will remain on `transit` (AS 65300) and `peer` (AS 65200)?

**Task 1.** On `cust`, tag `198.51.100.0/24` with Large Community `65001:1:65300` and `198.51.101.0/24` with well-known `no-export` in `route-map TO-ISP`; then on `isp`, add a large-community list `lc-no-transit` and a `deny 5` sequence in `export-to-transit` that matches it:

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
configure terminal
bgp large-community-list standard lc-no-transit seq 10 permit 65001:1:65300
route-map export-to-transit deny 5
 match large-community lc-no-transit
exit
end
```

A `deny` sequence ends the route-map for whatever it matches: the route isn't advertised, and `permit 10` never sees it.

Wait a few seconds, then inspect both prefixes on `isp`, and `transit`'s table:

```on:isp
show bgp ipv4 unicast 198.51.100.0/24
show bgp ipv4 unicast 198.51.101.0/24
show route-map export-to-transit
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 198.51.100.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:transit
show bgp ipv4 unicast
```

On `isp`:

```text
BGP routing table entry for 198.51.100.0/24, version 17
Paths: (1 available, best #1, table default)
  Advertised to peers:
  10.0.1.1 10.0.2.1
  65100
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 200, valid, external, best (First path received)
      Community: 65001:100
      Large Community: 65001:1:65300

BGP routing table entry for 198.51.101.0/24, version 18
Paths: (1 available, best #1, table default, not advertised to EBGP peer)
  Not advertised to any peer
  65100
    10.0.1.1 from 10.0.1.1 (10.255.0.2)
      Origin IGP, metric 0, localpref 200, valid, external, best (First path received)
      Community: 65001:100 no-export
```

`198.51.100.0/24` is advertised to `cust` (`10.0.1.1`, which drops it on seeing its own AS in the path) and `peer` (`10.0.2.1`), but not to `transit` (`10.0.3.1`). `198.51.101.0/24` carries `no-export` beside the `65001:100` tag `isp` added, and FRR spells out the consequence on the `Paths:` line: `not advertised to EBGP peer`. In `show route-map export-to-transit`, under `BGP:`, the `deny, sequence 5` entry has its own `Invoked` count, so you can see the new sequence doing its work. (FRR prints the route-map once per routing daemon; only the `BGP:` block is in use here.)

On `transit`, `198.51.100.0/24` and `198.51.101.0/24` are gone; only `192.168.1.0/24` still arrives from `isp`. Run **Traceroute h1 → h2** from **Tests** to confirm `h1 → cust → isp → peer → h2` still works.

### What happened

Sequence order inside `export-to-transit` did the work: `deny 5` (`lc-no-transit`) runs **before** `permit 10` (`comm-cust`), so it blocked `198.51.100.0/24` from AS 65300 even though the route also carried `65001:100`. Meanwhile `198.51.101.0/24` needed no policy rule at all — FRR honored RFC 1997's built-in `no-export` automatically.

<details class="deeper"><summary>Going deeper: 4-octet ASNs, RFC 8092 wire format, and vendor community syntax</summary>

Well-known `NO_EXPORT` has fixed 32-bit value `0xFFFFFF01` (RFC 1997). Standard 32-bit communities (`16-bit ASN : 16-bit value`) could not fit two 32-bit ASNs once 4-octet ASNs (RFC 6793) arrived, and 64-bit Extended Communities (RFC 4360) still lacked room for `32-bit ASN : Action : 32-bit Target ASN`. **RFC 8092** solved this with a **96-bit** optional transitive attribute (type `32`), and **RFC 8195** documents `ASN:Action:Target` conventions.

**Vendor syntax:** FRR 10.4 separates `bgp community-list` / `set community` from `bgp large-community-list` / `set large-community`, as Cisco does; Nokia SR Linux 25.10 keeps standard, well-known, and large communities in one unified `community-set`. Whatever the syntax, the wire format is the same, so a customer on one vendor can signal a provider on another.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-policy-communities-customer-signaling-frr
```

## Security lens

- If an ISP accepts Remotely Triggered Blackhole (RTBH) (`65535:666`, RFC 7999) or suppression communities without validating prefix ownership, one customer can blackhole or hide another customer's Internet Protocol (IP) space.
- Notice it: inspect received communities and export targets with `show bgp ipv4 unicast 198.51.100.0/24` (its `Advertised to peers` line), or list every route carrying the signal with `show bgp ipv4 unicast large-community 65001:1:65300`.
- Stop it: accept signaling communities only on prefixes that already passed the customer's ingress prefix-set (and Resource Public Key Infrastructure (RPKI) or Internet Routing Registry (IRR) validation), and strip internal action communities on egress.

## Further consideration

1. Suppose `isp` has an internal route reflector inside AS 65001. Does `no-export` stop `isp` from advertising `198.51.101.0/24` to its iBGP route reflector, and which well-known RFC 1997 community stops even iBGP propagation?
2. Many ISPs let customers signal `BLACKHOLE` (`65535:666`, RFC 7999) on a `/32` during a Distributed Denial-of-Service (DDoS) attack. What happens inside `isp` when that `/32` is accepted, and what guardrails stop a customer from blackholing someone else's IP?

## Reference

- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997): Well-known `NO_EXPORT` and `NO_ADVERTISE` communities
- [RFC 8092 & RFC 8195](https://www.rfc-editor.org/rfc/rfc8092): BGP Large Communities Attribute and operational conventions
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#large-communities-attribute): large communities and large-community lists
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `set large-community additive`
