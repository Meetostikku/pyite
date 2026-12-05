# BGP routing policy, communities, and valley-free economics

Every Border Gateway Protocol (BGP) border is a business boundary. Accepting the wrong route lets
a neighbor hijack your traffic; advertising the wrong route turns your network into an unpaid
transit bridge for someone else. This lesson explains the tools operators use to enforce borders
at scale: prefix filters, Autonomous System (AS)-path regular expressions, Gao–Rexford economics,
and BGP communities.

## Filtering at ingress: prefix-sets and AS-path regex

Before you decide how much you like a route, you must decide whether the neighbor is allowed to
announce it at all (Request for Comments (RFC) 7454). Operators combine two complementary checks
on External BGP (eBGP) ingress:

- **Prefix-sets (allowlists by Internet Protocol (IP) range):** Each prefix entry names a base
  network and an allowed mask-length range, such as `192.168.1.0/24 exact` (only the `/24`) or
  `198.51.100.0/22` with lengths `/22` to `/24`. Anything that misses the allowlist hits
  `default-action reject`. In production, Internet Service Providers (ISPs) generate customer
  prefix-sets automatically from Internet Routing Registry (IRR) records and Resource Public Key
  Infrastructure (RPKI) Route Origin Authorizations (ROAs).
- **AS-path regular expressions:** Match patterns against the text representation of `AS_PATH`
  (for example, `65200 65999`). The core symbols behave like standard text regular expressions:

| Pattern | Meaning | Example matches | Example rejects |
|---|---|---|---|
| `^65200$` | Starts (`^`) and ends (`$`) with `65200` — only directly originated routes | `65200` | `65200 65999`, `65200 65200` |
| `^65200(_65200)*$` | Direct from `65200`, allowing `65200` to prepend itself | `65200`, `65200 65200` | `65200 65999` |
| `_65999$` | Originated by AS `65999` regardless of transit path | `65200 65999` | `65999 65200` |
| `^$` | Empty `AS_PATH` — routes originated locally inside your own AS | *(empty)* | `65100` |

Policies evaluate statements in order from top to bottom and stop at the first match. A route that
matches no statement falls through to the policy's **default action**, which at an eBGP border
should always be **reject**.

Notice the limit of an AS-path filter on its own: `^65200$` stops a peer from leaking a third
party's route (`65200 65999`), but it cannot stop a misconfigured or malicious peer from
announcing someone else's IP prefix directly from AS `65200`. That is why real borders combine
prefix-sets, AS-path filters, max-prefix caps, and RPKI Route Origin Validation (ROV).

## Gao–Rexford economics and valley-free routing

Almost every BGP interconnection on the Internet falls into one of three commercial roles
(formalized by Lixin Gao and Jennifer Rexford in 2001):

| Relationship | Who pays | Typical `LOCAL_PREF` | What you advertise to them |
|---|---|---|---|
| **Customer** | Customer pays you | Highest (e.g. `200`) | Everything: customer, peer, and transit routes |
| **Settlement-free peer** | Neither pays; mutual swap | Middle (e.g. `150`) | **Customer** (and your own) routes only |
| **Transit (provider)** | You pay them | Lowest (e.g. `100`) | **Customer** (and your own) routes only |

Two rules follow directly from the money:

1. **Preference rule:** Prefer customer routes over peer routes, and peer routes over transit
   routes (`200 > 150 > 100`). Setting Local Preference (`LOCAL_PREF`) at ingress guarantees your
   entire AS prefers revenue-generating or free exits over paid transit, even when transit has a
   shorter `AS_PATH`.
2. **Valley-free export rule:** Only propagate a route when **at least one end is a paying
   customer**. A route may climb "up" from a customer to a peer or provider, and descend "down"
   from a provider or peer to a customer — never dip down into your AS from one peer or provider
   and climb back up to another peer or provider.

```mermaid
flowchart TD
  T["Transit Provider<br/>(you pay)"]
  I["Your ISP"]
  P["Settlement-Free Peer<br/>(free swap)"]
  C["Customer<br/>(pays you)"]
  C <-->|"all routes"| I
  I <-->|"customer routes only"| T
  I <-->|"customer routes only"| P
```

Breaking the valley-free rule — for instance, advertising a route learned from a transit provider
to a peer or to a second transit provider — is an **RFC 7908 Type 1 route leak** ("hairpin turn").
Because the leaked path often looks attractive, global traffic pours into your AS from one
upstream and exits through another, saturating your links and running up your transit bill.

## BGP Communities: tagging routes once at ingress

Writing prefix lists into every export policy on every border router does not scale: adding a
single customer would require touching dozens of export filters across the backbone. **BGP
communities** decouple classification from action.

Think of airport baggage tags: check-in prints one sticker noting where the bag came from, and
every sorting belt downstream reads only the sticker. In BGP, your border router stamps each
incoming route once with a community identifying its relationship (for example, `65001:100` for
customer, `65001:200` for peer, `65001:300` for transit). Every export policy then becomes two
lines: match `65001:100` and accept; reject everything else. Adding a hundred new customers
requires **zero** changes to your peer or transit export policies.

### Three generations of communities

BGP has three community attributes on the wire, all **optional transitive** (so intermediate
routers forward them untouched):

| Kind | RFC & Attribute Type | Size | Format | Why it exists |
|---|---|---|---|---|
| **Standard** | RFC 1997, Type `8` | 32 bits (4 bytes) | `16-bit Autonomous System Number (ASN) : 16-bit value` (e.g. `65001:100`) | Original relationship tagging and well-known actions |
| **Extended** | RFC 4360, Type `16` | 64 bits (8 bytes) | `Type : Value` (e.g. `target:65001:10`) | Structured metadata such as Virtual Private Network (VPN) Route Targets and Link Bandwidth |
| **Large** | RFC 8092, Type `32` | 96 bits (12 bytes) | `32-bit Global Admin : 32-bit Action : 32-bit Target` (e.g. `65001:1:65300`) | Cleanly fits 4-byte Autonomous System Numbers (ASNs) alongside an action and a 4-byte target ASN |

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

Standard 32-bit communities ran out of room once 4-byte ASNs (RFC 6793) arrived: a 32-bit ASN
alone fills the entire community, leaving no space for a value or target ASN. **Large Communities**
(RFC 8092, Attribute Type `32`) solved that cleanly with three 32-bit numbers, and **RFC 8195**
standardized the `Global-Administrator : Action : Target` convention.

**Worked example:** Customer AS `65100` wants its ISP (AS `65001`) to advertise `198.51.100.0/24`
to peers, but **not** to transit provider AS `65300`. The customer attaches Large Community
`65001:1:65300` ("AS `65001`, action `1` = do not advertise, target AS `65300`"). On `isp`, an
export policy toward AS `65300` checks `65001:1:65300` **before** the general customer-accept rule
and rejects the prefix.

### Well-known standard communities

RFC 1997 reserves the top of the 32-bit space (`0xFFFF0000`–`0xFFFFFFFF`) for **well-known
communities** that every compliant BGP router acts on automatically with zero custom export
policy:

| Name | Hex Value | Behaviour |
|---|---|---|
| `NO_EXPORT` | `0xFFFFFF01` | Do not advertise outside the local AS (still propagates over Internal BGP (iBGP) inside the AS) |
| `NO_ADVERTISE` | `0xFFFFFF02` | Do not advertise to **any** BGP peer — neither eBGP nor iBGP |
| `NO_EXPORT_SUBCONFED` | `0xFFFFFF03` | Do not advertise outside a confederation sub-AS (or local AS) |
| `BLACKHOLE` (RFC 7999) | `0xFFFF029A` (`65535:666`) | Requests Remotely Triggered Blackhole (RTBH) discard during a Distributed Denial-of-Service (DDoS) attack (requires operator policy) |

## What goes wrong and how you see it

- **Community spoofing on ingress:** Because communities are optional transitive, an external peer
  can pre-stamp your customer tag (`65001:100`) on a route it sends over a peering link, tricking
  your export policy into leaking it to transit. **Fix:** scrub all inbound communities matching
  your own ASN (`65001:*`) at every eBGP edge before stamping your own tags, preserving only
  explicitly documented customer-signaling codes.
- **Overwriting instead of adding:** Attaching a community without the `additive` option wipes out
  existing communities (such as a customer's `no-export` or `65001:1:65300`), silently breaking
  signaling.
- **Wrong statement order in export policy:** Putting the general `accept 65001:100` statement
  *ahead* of `reject 65001:1:65300` matches the customer tag first and leaks the suppressed prefix.
  On platforms that evaluate policy statements in insertion order (like SR Linux), always check
  exact statement order.

## Check your understanding

1. A peer in AS `65200` advertises `198.51.201.0/24` with `AS_PATH 65200 65999`. Does the regex
   `^65200$` accept or reject it?

   <details class="deeper"><summary>Answer</summary>

   It rejects it. `^65200$` requires the entire `AS_PATH` to start and end with `65200`, with no
   trailing ASNs.

   </details>

2. Under the Gao–Rexford valley-free rule, may your ISP advertise a route learned from a
   settlement-free peer to your transit provider? Why or why not?

   <details class="deeper"><summary>Answer</summary>

   No. Neither the peer nor the transit provider is paying you to carry that traffic; re-advertising
   it is an RFC 7908 Type 1 route leak that makes you pay your transit provider to haul a peer's
   traffic.

   </details>

3. What is the difference between `NO_EXPORT` and `NO_ADVERTISE` inside an AS that runs iBGP?

   <details class="deeper"><summary>Answer</summary>

   `NO_EXPORT` allows the route to propagate across iBGP inside the AS but blocks re-advertisement
   to any eBGP peer. `NO_ADVERTISE` stops the receiving router from advertising the route to
   **any** peer, including iBGP peers.

   </details>

4. Why did RFC 8092 introduce 96-bit Large Communities (Attribute Type `32`) when Standard
   Communities already existed?

   <details class="deeper"><summary>Answer</summary>

   Standard communities are 32 bits (`16-bit ASN : 16-bit value`), which cannot encode a 4-byte
   ASN alongside an action code and a 4-byte target ASN. Large communities provide three 32-bit
   fields (`Global Admin : Local Data 1 : Local Data 2`).

   </details>

## Where you'll see this

- `bgp-policy-communities-ingress-filters`: building `prefix-set` and `as-path-set` filters to block unauthorized prefixes and third-party leaks.
- `bgp-policy-communities-communities-localpref`: tagging customer, peer, and transit routes with standard communities and Gao–Rexford `LOCAL_PREF`.
- `bgp-policy-communities-valley-free`: enforcing valley-free export policies by matching relationship communities.
- `bgp-policy-communities-customer-signaling`: selective suppression with well-known `NO_EXPORT` and RFC 8092 Large Communities.
