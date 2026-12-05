# Customer signaling with NO_EXPORT and Large Communities

## Scenario

`isp` (Nokia SR Linux, Autonomous System (AS) 65001) now enforces valley-free routing, advertising all three of `cust`'s prefixes (`192.168.1.0/24`, `198.51.100.0/24`, `198.51.101.0/24`) to both `peer` (AS 65200) and `transit` (AS 65300). Now `cust` (Free Range Routing (FRR), AS 65100) wants `198.51.101.0/24` kept strictly local to AS 65001 and `198.51.100.0/24` advertised to `peer` but withheld from `transit`. In this lab you implement both with `NO_EXPORT` and Large Communities.

| Prefix | Customer goal | Community signal | Result on `peer` / `transit` |
|---|---|---|---|
| `198.51.101.0/24` | Local to AS 65001 only | `no-export` (Request for Comments (RFC) 1997) | Suppressed from both |
| `198.51.100.0/24` | Reach `peer`, hide from `transit` | `65001:1:65300` (RFC 8092) | Reaches `peer`, blocked from `transit` |

## Concepts for this lab

With valley-free routing in place (`bgp-policy-communities-valley-free`), `isp` advertises all of `cust`'s prefixes to both `peer` and `transit`. In practice, multihomed customers frequently need finer control over individual prefixes — keeping a staging subnet local, withholding one prefix from a specific upstream, requesting AS-path prepending, or blackholing an attacked `/32` — without waiting for manual provider edits. Two community mechanisms deliver that self-service signaling (see `bgp-reading-policy-and-communities` for the full wire formats):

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 198.51.100.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:transit
show bgp ipv4 unicast
```

On `isp`, `198.51.100.0/24` shows `Communities : 65001:100, 65001:1:65300` and `was advertised to: [ 10.0.2.1 ]` (`peer` only), while `198.51.101.0/24` shows `no-export` and is advertised to no eBGP peer. Run **Traceroute h1 → h2** from **Tests** to confirm `h1 → cust → isp → peer → h2` still works.

### What happened

Statement order inside `export-to-transit` did the work: placing `statement 5` (`lc-no-transit` → `reject`) **before** `statement 10` (`comm-cust` → `accept`) blocked `198.51.100.0/24` from AS 65300 even though it also carried `65001:100`. Meanwhile `198.51.101.0/24` needed no policy rule at all — SR Linux honored RFC 1997's built-in `no-export` automatically.

<details class="deeper"><summary>Going deeper: 4-octet ASNs, RFC 8092 wire format, and vendor community syntax</summary>

Well-known `NO_EXPORT` has fixed 32-bit value `0xFFFFFF01` (RFC 1997). Standard 32-bit communities (`16-bit ASN : 16-bit value`) could not fit two 32-bit ASNs once 4-octet ASNs (RFC 6793) arrived, and 64-bit Extended Communities (RFC 4360) still lacked room for `32-bit ASN : Action : 32-bit Target ASN`. **RFC 8092** solved this with a **96-bit** optional transitive attribute (type `32`), and **RFC 8195** documents `ASN:Action:Target` conventions.

**SR Linux vs FRR:** SR Linux 25.10 stores standard, well-known, and large communities in one unified `community-set`, while FRR 10.4 separates `bgp community-list` / `set community` from `bgp large-community-list` / `set large-community`.

</details>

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
