# YANG data models and NMDA datastores

A router knows thousands of facts: interface names, Internet Protocol (IP) addresses, routing tables, neighbor states, and packet counters. This lesson explains how a modern router organizes all of that into a single typed tree using Yet Another Next Generation (YANG), how it validates changes before touching live traffic, and how the Network Management Datastore Architecture (NMDA) keeps drafts, active configuration, and live operational state safely apart.

## The problem: text for humans versus data for programs

Imagine managing a warehouse by calling someone on the phone, asking them to read a clipboard aloud, and transcribing their voice into a spreadsheet. It works until they change the order they read the columns, abbreviate a label, or mishear a number.

That is what Command-Line Interface (CLI) screen-scraping does. Every router vendor prints slightly different tables, wraps long interface names across two lines, and tweaks column headings between software releases. Worse, typing twenty configuration lines into a traditional router applies them one by one: if line fourteen fails because of a typo, lines one through thirteen are already live on the network, leaving the router in a half-configured state nobody ever intended.

Model-driven networking flips the design. Instead of writing a CLI first and bolting an Application Programming Interface (API) onto it later, the router's entire configuration and state are defined by a formal **data model** — a machine-readable contract describing every setting, every counter, its exact data type, and the rules connecting them. Both humans (via the CLI) and programs (via network APIs) interact with that same tree.

## Inside a YANG 1.1 tree

YANG 1.1, standardized in Request for Comments (RFC) 7950, is the schema language network operating systems use to define that tree. A YANG **module** (for example, `srl_nokia-interfaces` or `openconfig-interfaces`) owns a **namespace** — a unique identifier that prevents two modules from colliding if both define a branch with the same name.

Every node in a YANG tree is one of five structural building blocks:

- **Container** (RFC 7950 §7.5): a folder that groups related nodes and holds no value of its own. For example, `ipv4` groups an interface's IP version 4 (IPv4) settings, and `statistics` groups its packet counters.
- **List** (RFC 7950 §7.8): a table of repeating entries of the same shape, such as `interface` or `address`. Every configurable list requires a **key** (RFC 7950 §7.8.2): one or more leaves whose values uniquely identify each row, such as `name` (`ethernet-1/1`) or `ip-prefix` (`10.0.1.0/31`).
- **Leaf** (RFC 7950 §7.6): a single named value at the tip of a branch, carrying a strict type — an integer within a range, a string, a boolean, an IP prefix, or an enumeration such as `enable` or `disable`.
- **Leaf-list** (RFC 7950 §7.7): an ordered or unordered array of simple values of one type, with no child containers — for example, a list of enabled services (`[ gnmi ]`) or physical group member names.
- **Config flag** (RFC 7950 §7.21.1): every node is either `config true` (configuration you can write) or `config false` (operational state populated by the router itself). If a parent container is `config false`, every child beneath it is automatically read-only.

```mermaid
flowchart TD
  R["/ (root)"] --> IF["interface [list, key: name]"]
  IF --> E1["ethernet-1/1"]
  E1 --> AS["admin-state: enable (config true)"]
  E1 --> OS["oper-state: up (config false)"]
  E1 --> SUB["subinterface [list, key: index]"]
  SUB --> S0["0"]
  S0 --> IP4["ipv4 (container)"]
  IP4 --> ADDR["address [list, key: ip-prefix]"]
  ADDR --> P1["10.0.1.0/31"]
```

### Worked example: reading a YANG path

Every value in the tree has an unambiguous **path** from the root, written with `/` separating nodes and `[key=value]` brackets selecting one entry from each list:

`/interface[name=ethernet-1/1]/subinterface[index=0]/ipv4/address[ip-prefix=10.0.1.0/31]`

Read it from left to right like directions in a filing cabinet:

| Segment | YANG node kind | What it selects |
|---|---|---|
| `interface[name=ethernet-1/1]` | list + key `name` | the entry for port `ethernet-1/1` |
| `subinterface[index=0]` | list + key `index` | logical subinterface `0` on that port |
| `ipv4` | container | the IPv4 settings branch |
| `address[ip-prefix=10.0.1.0/31]` | list + key `ip-prefix` | the specific IPv4 prefix entry `10.0.1.0/31` |

Because the path names the exact key at every list level, two programs pointing at `/interface[name=ethernet-1/1]/description` always refer to the exact same leaf, regardless of how the CLI chooses to format or indent its display.

## Schema validation: types, leafref, must, and when

A YANG schema does more than name fields; it acts as a compiler for router configuration. Before a change touches the forwarding plane, the router checks four kinds of constraints defined in RFC 7950:

- **Type and range checks** (RFC 7950 §9): an enumeration leaf like `admin-state` accepts only `enable` or `disable`; a Maximum Transmission Unit (MTU) leaf accepts only integers inside its declared range; an IP prefix leaf must match a valid Classless Inter-Domain Routing (CIDR) pattern.
- **`leafref`** (RFC 7950 §9.9): a foreign-key pointer requiring a leaf's value to match an existing entry elsewhere in the tree. For example, attaching `ethernet-1/2.0` to `network-instance default` uses a `leafref` pointing into `/interface/subinterface`. If `ethernet-1/2` or its `subinterface 0` does not exist in the candidate, validation fails immediately.
- **`must`** (RFC 7950 §7.19.3): an XPath boolean expression enforcing cross-field invariants, such as preventing two subinterfaces from claiming overlapping subnets or forbidding an unsupported feature combination.
- **`when`** (RFC 7950 §7.21.5): makes a branch valid only when another leaf has a specific value — for instance, Virtual LAN (VLAN) tagging leaves only apply when `vlan-tagging` is `true`.

Think of YANG validation like a database schema with foreign keys. It guarantees structural integrity — every reference points to something real, every number is in bounds — before the router commits a single byte to its forwarding hardware.

What YANG validation **cannot** catch is operational intent. Setting `admin-state: disable` on your own management interface, or advertising the wrong Border Gateway Protocol (BGP) prefix, is completely valid YANG. Schema checks prevent broken syntax and dangling references; operational verification checks whether the network still works.

## NMDA datastores: keeping drafts, intent, and reality apart

Early management protocols blurred what an operator typed with what the router was actually doing. RFC 8342 formalized the **Network Management Datastore Architecture (NMDA)**, dividing the router's YANG tree into separate datastores with clear roles:

| Datastore | RFC 8342 section | Writable? | What it holds |
|---|---|---|---|
| **`candidate`** | §5.1.2 | Yes | A staging draft where edits accumulate without affecting live forwarding |
| **`running`** | §5.1.3 | Via commit | The active configuration the router has accepted and saved |
| **`intended`** | §5.2 | No | The running configuration after system expansion (templates applied, inactive nodes stripped) |
| **`operational`** (`state`) | §5.3 | No | The merged live truth: applied configuration plus all `config false` hardware and protocol state |

```mermaid
stateDiagram-v2
  [*] --> Candidate: edit draft
  Candidate --> Validating: commit validate / commit
  Validating --> Candidate: schema or leafref error (running untouched)
  Validating --> Running: all checks pass (atomic swap)
  Running --> Intended: expand templates / inactive
  Intended --> Operational: apply to hardware + merge live state
```

### Why `intended` and `operational` can still disagree

Even after a commit succeeds, `intended` and `operational` (`state`) can differ — and that difference is some of the most valuable diagnostic data in a network:

- **Physical reality.** You set `admin-state: enable` in `running`, so `intended` says the port should be up. If the fiber is unplugged, `operational` reports `oper-state: down` with a reason such as `no-carrier` or `port-admin-disabled`.
- **Pre-provisioning.** You can configure interfaces for a line card before the hardware is physically inserted into the chassis. The configuration sits in `running` and `intended`, while `operational` omits those ports until the card boots.
- **Protocol convergence.** You configure a BGP neighbor in `running`, but `operational` shows `session-state: active` until the remote peer completes the Transmission Control Protocol (TCP) handshake.

That separation is why automation follows a strict two-step rule: **write to `running`, verify against `operational` (`state`)**.

## Transactions and candidate concurrency

When you commit a candidate datastore, the router runs the change as an **atomic transaction**:

1. Validate every leaf type, `leafref`, `must`, and `when` rule across the entire candidate.
2. If **any** rule fails, reject the entire commit and leave `running` completely untouched.
3. If **every** rule passes, swap the candidate into `running` in one indivisible step so no half-applied intermediate state ever exists.

### Shared, private, and exclusive candidates

On a busy router, two people — or a human and an automation pipeline — may connect at the same time. How their drafts interact depends on the candidate mode:

- **Shared candidate**: all sessions edit the same scratchpad. If Alice stages a routing policy and Bob runs commit to change an interface description, Bob accidentally commits Alice's unfinished policy too.
- **Private candidate**: each session gets its own isolated draft. Alice and Bob cannot accidentally commit each other's unfinished edits, though the router must check for conflicts if both edit the same leaf.
- **Exclusive candidate** (or datastore lock): one session locks the candidate so no other writer can stage edits until the lock is released. Programmatic APIs such as gRPC Network Management Interface (gNMI) `Set` open an implicit private transaction on the server for each request, avoiding shared-scratchpad collisions altogether.

## Native, OpenConfig, and IETF YANG models

A router can expose more than one YANG tree at the same time:

- **Native vendor models** (for example, Nokia `srl_nokia-*`): designed alongside the operating system itself, covering 100% of platform features with zero translation loss.
- **OpenConfig models** (`openconfig-*`): vendor-neutral schemas maintained by network operators covering common features such as interfaces, BGP, and network instances, so one automation script can talk to multiple vendors with the same paths.
- **Internet Engineering Task Force (IETF) models** (`ietf-*`): standards-track schemas such as `ietf-interfaces` (RFC 8343) and `ietf-yang-library` (RFC 8525), widely used for Network Configuration Protocol (NETCONF) and system metadata.

The trade-off is coverage versus portability. Native models expose every platform knob immediately; OpenConfig models let multi-vendor teams reuse paths at the cost of occasional vendor-specific deviations or extensions.

## What goes wrong and how you see it

- **Broken `leafref` on commit.** An operator binds a subinterface to a routing instance before creating the subinterface (or misspells its name). Validation rejects the entire transaction, naming the exact path and missing target, while `running` stays unchanged.
- **Writing to a `config false` path.** A script tries to set `oper-state` or a counter. Because the schema marks the leaf `config false`, the router rejects the edit before it ever reaches a datastore.
- **Checking only commit status.** A script treats "commit succeeded" as proof that a link is working. Comparing `running` (`admin-state: enable`) with `state` (`oper-state: down`) reveals the mismatch immediately.
- **Shared-candidate collision.** An engineer leaves unreviewed edits in a shared candidate, and an unrelated commit pushes them live. Using private candidates or atomic API transactions eliminates this failure mode.

## Check your understanding

1. A YANG list `address` holds IPv4 prefixes on a subinterface, with `ip-prefix` as its key. Why must every configuration list in YANG define a key?

   <details class="deeper"><summary>Answer</summary>

   Without a key, neither a human nor a program can uniquely address, update, or delete one specific row in the list. The key (`[ip-prefix=10.0.1.0/31]`) makes every entry's path unambiguous and repeatable.

   </details>

2. You stage two edits in `candidate`: a valid description on `lo0`, and a binding in `network-instance default` pointing to a non-existent subinterface `ethernet-1/9.0`. When you commit, what happens to the `lo0` description in `running`?

   <details class="deeper"><summary>Answer</summary>

   Nothing is written to `running`. The missing `ethernet-1/9.0` violates a `leafref` constraint, so the router rejects the entire candidate atomically, including the valid `lo0` description.

   </details>

3. An interface has `admin-state: enable` in `running`, yet packets cannot cross it. Which NMDA datastore tells you whether the link is actually up, and why can the two datastores disagree?

   <details class="deeper"><summary>Answer</summary>

   The `operational` (`state`) datastore. `running` records only what you asked for; `operational` combines applied configuration with live physical and protocol reality, such as a cut cable or an unplugged transceiver.

   </details>

4. Why might a team choose OpenConfig YANG models for core interface and BGP automation, yet still use native vendor YANG models for platform-specific features?

   <details class="deeper"><summary>Answer</summary>

   OpenConfig provides vendor-neutral paths so one script works across multiple router vendors, whereas native models cover 100% of a platform's hardware and software knobs that vendor-neutral schemas may not model yet.

   </details>

## Where you'll see this

- `auto-yang`: walking SR Linux's YANG tree, comparing `running` against `state` on a disabled link, watching `leafref` validation reject a broken candidate, and committing a loopback atomically.
- `auto-gnmi`: addressing the exact same YANG paths over the network with `JSON_IETF` encoding and atomic `Set` transactions.
- `auto-telemetry`: subscribing directly to `config false` operational leaves and counter containers in the `state` datastore.
- `auto-config-as-code`: diffing declarative JavaScript Object Notation (JSON) intent files against the `running` datastore while ignoring `config false` operational fields.
