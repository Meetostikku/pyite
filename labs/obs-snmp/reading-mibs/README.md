# Reading a MIB: objects, tables and indexes

## Introduction

**Recap.** `snmp-primer` told the story of the Simple Network Management Protocol (SNMP): a manager asks an agent on each device for values, the agent can also send notifications of its own, and the protocol has three versions in use. This lesson is about the values themselves: how they are named, and where their meaning is written down.

**The problem: an address with no meaning.** Every value an SNMP agent can give you has an address, the **object identifier (OID)**, a list of numbers such as `1.3.6.1.2.1.31.1.1.1.6.13719`. On its own that address means nothing. What turns it into "bytes received on r1's eth1, as a 64-bit counter" is a **Management Information Base (MIB) module**: a text file that names each object, says what type of value it holds, whether you can change it, and what it means.

Think of the OID tree as a library's shelf numbers and a MIB module as the catalog: the number finds the book, the catalog tells you what's in it. A manager that has the right MIB module can print names instead of numbers. One that doesn't still gets the same values, just as numbers, which is what you'll see for OSPF and BGP in `snmp-scale-agentx`.

**Where MIBs came from.** The rules for writing MIBs have their own authors. M. Rose and K. McCloghrie wrote the first Structure of Management Information (SMI) and MIB, RFCs 1065 and 1066, in August 1988, and their revisions, RFCs 1155 and 1156, in May 1990 ([RFC 1157 §7](https://www.rfc-editor.org/rfc/rfc1157.html#section-7)). MIB-II, RFC 1213 of March 1991, has the same two as editors. SMIv2 in its current form, RFC 2578 of April 1999, was edited by K. McCloghrie, D. Perkins and J. Schoenwaelder, and names J. Case, K. McCloghrie, M. Rose and S. Waldbusser as the authors of the previous version ([RFC 2578](https://www.rfc-editor.org/rfc/rfc2578.html)).

**Where this lesson fits.** This is the second lesson of the SNMP module, after `snmp-primer`, and the last reading before the hands-on series. The `snmp-scale-*` labs that follow, from `snmp-scale-poll` to `snmp-scale-agentx`, read the tables this lesson explains: the interface tables first, then the routing daemons' own MIBs.

## Before you start

- `snmp-primer`: the two ends of SNMP, the manager that asks and the agent that answers, and that every value has a numeric address.
- `services-logging-snmp-frr`: running an `snmpget` (one value) and an `snmpwalk` (a whole subtree) by hand.

## The big picture

The split between values and meanings matters because the two halves live in different places. The values live only in the agent, on the router: it reads them from the kernel or from a routing daemon at the moment you ask. The meanings live only in MIB files, on the manager: the agent never sends a name, a type description or a unit. So when something looks wrong, it helps to ask which half is wrong. A value that doesn't change is the agent's half. A name that prints as numbers, or a number nobody can explain, is the manager's half.

The specifications don't say why names and descriptions stay off the wire. The effect is that an agent answers with numeric OIDs and values only, and that every management station has to keep its own catalog of MIB files up to date. Whenever a file is missing, engineers see raw numbers like the BGP peer state in the card below.

```show
title: The same agent, with and without the catalog
text: "nms reads two values from r1's agent. It has the MIB file for one of them, and not for the other."
simplifies: "Two values from two runs; the agent sends the same bytes either way, only nms's printing differs."
scene:
  type: table
  from: "snmp-scale-poll and snmp-scale-agentx, snmpget and snmpwalk on nms, net-snmp 5.9.4"
tables:
  "what nms prints":
    columns: [value, "MIB file on nms?", "printed as", "answer"]
    rows:
      - ["eth1 bytes in", "IF-MIB: yes", "IF-MIB::ifHCInOctets.13719", "Counter64: 4585868848"]
simulate:
  - caption: "nms asks for .1.3.6.1.2.1.31.1.1.1.6.13719. It has IF-MIB, so it prints a name, and the agent's answer is typed: a Counter64."
    mark: {"what nms prints": {"eth1 bytes in": {"printed as": ok}}}
  - caption: "nms walks BGP4-MIB's bgpPeerState. The agent answers just as well, but nms has no BGP4-MIB file, so it names only as far as mib-2 and prints the rest as numbers."
    tables: {"what nms prints": {set: [["BGP peer state", "BGP4-MIB: no", "mib-2.15.3.1.2.10.0.1.1", "INTEGER: 6"]]}}
    mark: {"what nms prints": {"BGP peer state": {"printed as": warn}}}
  - caption: "The value is right either way: 6 is established, but only the MIB's text says so. Reading the numbers by hand is what the rest of this lesson teaches."
    mark: {"what nms prints": {"BGP peer state": {answer: info}}}
```

```quiz
question: "On nms, a walk of r1 prints `SNMPv2-SMI::mib-2.15.3.1.2.10.0.1.1 = INTEGER: 6`. Which half is missing, and where would you fix it?"
choices:
  - text: "The meaning: nms lacks the MIB file for that subtree, so the fix is on nms, not on r1"
    correct: true
    why: "The agent answered with a value; only the name and the meaning of 6 are missing, and those come from MIB files on the manager."
  - text: "The value: r1's agent doesn't support BGP4-MIB, so it answered with a placeholder"
    why: "An agent without the object answers noSuchObject or skips it in a walk; INTEGER 6 is a real answer."
  - text: "Both: the agent must send the MIB file before nms can print names"
    why: "An agent never sends names or definitions, only OIDs and values."
```

This lesson has nothing to run. It shows how to read a MIB definition, how tables and their indexes work, how the Interfaces MIB (IF-MIB) fits its two tables together, and how to look anything up with `snmptranslate`. You run the commands in it on `nms` in any `snmp-scale-*` lab.

```mermaid
flowchart TD
  R["iso(1).org(3).dod(6).internet(1)"] --> M["mgmt(2).mib-2(1)"]
  R --> P["private(4).enterprises(1)<br/>vendors' own MIBs"]
  M --> S["system(1)<br/>sysName, sysUpTime"]
  M --> I["interfaces(2).ifTable(2)<br/>the original table"]
  M --> X["ifMIB(31).ifMIBObjects(1).ifXTable(1)<br/>the extension"]
  M --> O["ospf(14), bgp(15)<br/>routing MIBs"]
  X --> H["ifXEntry(1).ifHCInOctets(6)"]
  H --> V["… .6.13719<br/>one value: eth1's"]
```

### Concepts for this lesson

- **MIB module.** A file that defines a group of objects, written in the language SMIv2.
- **SMIv2.** The Structure of Management Information, version 2 ([RFC 2578](https://www.rfc-editor.org/rfc/rfc2578.html)): the rules for writing MIB modules.
- **Object type.** One kind of value, such as `ifHCInOctets`, defined once in a MIB module.
- **Instance.** One actual value of an object type: eth1's `ifHCInOctets`. Its OID is the object's OID plus an **index**.
- **Scalar.** An object with exactly one instance, such as `sysUpTime`. Its index is always `.0`.
- **Table.** An object with one row per thing: per interface, per neighbor. Its rows are found by their **index**.

## The tree and its names

The OID tree is shared by everyone. Its top is fixed by international standards: `1.3.6.1` is `iso.org.dod.internet`, and under it, `2.1` is `mgmt.mib-2`, where the Internet Engineering Task Force's (IETF) standard MIBs live. Vendors get their own branch under `1.3.6.1.4.1`, `private.enterprises`, numbered by the Internet Assigned Numbers Authority (IANA): net-snmp's number is 8072, which you'll meet in `r1`'s engine ID in `snmp-scale-v3`.

```show
title: From a number to a name, one level at a time
text: "How snmptranslate reads the OID of eth1's 64-bit input counter on r1, from the top of the tree."
simplifies: "One path through the tree; each node has many siblings not drawn."
scene:
  type: tree
  layout: outline
  from: "snmp-scale-poll, snmptranslate -Td IF-MIB::ifHCInOctets on nms, net-snmp 5.9.4"
  nodes:
    - {id: internet, label: "1.3.6.1 internet"}
    - {id: mib2, parent: internet, label: "2.1 mgmt.mib-2", hidden: true}
    - {id: ifmib, parent: mib2, label: "31 ifMIB", hidden: true}
    - {id: obj, parent: ifmib, label: "1 ifMIBObjects", hidden: true}
    - {id: table, parent: obj, label: "1 ifXTable", hidden: true}
    - {id: entry, parent: table, label: "1 ifXEntry (a row)", hidden: true}
    - {id: col, parent: entry, label: "6 ifHCInOctets (column)", hidden: true}
    - {id: inst, parent: col, label: "13719 eth1 (ifIndex)", hidden: true}
simulate:
  - caption: "Every SNMP OID on the Internet starts with 1.3.6.1: iso(1), org(3), dod(6), internet(1)."
    mark: {internet: info}
  - caption: "2.1 is mib-2, where the IETF's standard MIB modules hang. 31 is IF-MIB's extension branch, ifMIB, and 1 under it holds its objects."
    add: [mib2, ifmib, obj]
  - caption: "1 is ifXTable, and 1 under that is ifXEntry: the definition of one row. Tables and rows have no values of their own."
    add: [table, entry]
    mark: {entry: muted}
  - caption: "6 is the column ifHCInOctets, a Counter64. Still a definition, not a value."
    add: [col]
    mark: {col: info}
  - caption: "The last number is the row: ifIndex 13719, eth1 on r1 in that run. Only now is it one value, 1.3.6.1.2.1.31.1.1.1.6.13719, which the agent answered with 4,585,868,848."
    add: [inst]
    mark: {inst: ok}
```

`snmptranslate` turns names into numbers and back, using the MIB files on `nms`:

```bash on:nms
snmptranslate -On IF-MIB::ifHCInOctets.13719
snmptranslate .1.3.6.1.2.1.31.1.1.1.6.13719
snmptranslate .1.3.6.1.2.1.15.3.1.2
```

- `-On`: print the answer as numbers.
- With a number and no option, it prints the name it knows.

```text
.1.3.6.1.2.1.31.1.1.1.6.13719
IF-MIB::ifHCInOctets.13719
SNMPv2-SMI::mib-2.15.3.1.2
```

The third shows what happens without the MIB module: `nms` has no BGP4-MIB file, so it can name only as far as `mib-2` and prints the rest as numbers. Translated by hand with RFC 4273, `15.3.1.2` is `bgp.bgpPeerTable.bgpPeerEntry.bgpPeerState`.

The numbers in the tree are permanent. A later revision of a MIB module may add objects and clarify its text, but it may not change what an existing object means: a new meaning needs a new object with a new number, and the old one is marked `deprecated` or `obsolete` and keeps its number ([RFC 2578 §10](https://www.rfc-editor.org/rfc/rfc2578.html#section-10)). That's why IF-MIB didn't change `ifInOctets` to 64 bits, but added `ifHCInOctets` elsewhere, and why OIDs written in a poller's configuration years ago still mean the same thing. Names are a convenience on top, and net-snmp prints the module with each one, `IF-MIB::ifName`, so you can see where a name came from.

The tree also divides the work. [RFC 1155 §3.1.4](https://www.rfc-editor.org/rfc/rfc1155.html#section-3.1.4) says the private subtree is administered by the Internet Assigned Numbers Authority (IANA), which gives a company its own node under enterprises, and the company defines objects beneath it. Standard objects live under the mgmt subtree instead (RFC 2578 §4). The cost of the permanence rule is that old definitions stay in the tree forever: a 32-bit counter can't be widened in place, so modern MIBs carry side-by-side extensions that engineers have to tell apart.

<details class="deeper"><summary>Going deeper: where the MIB files come from, and loading more</summary>

net-snmp's tools read MIB **modules**, each a text file, from a list of directories, and load a default list of modules from them (snmpcmd(1)):

- `-m MIBLIST` names the modules to load, separated by colons. With a leading `+`, they are loaded in addition to the default list; `-m ALL` loads every module it finds. The environment variable `MIBS` does the same for every command.
- `-M DIRLIST` names the directories to search; with a leading `+`, they're added to the default ones. The environment variable `MIBDIRS` does the same.
- The built-in default list is `SNMPv2-TC:SNMPv2-MIB:IF-MIB:IP-MIB:TCP-MIB:UDP-MIB:SNMP-VACM-MIB`. That's why `IF-MIB` names work on `nms` without any option.

On `nms` the files are in `/usr/share/snmp/mibs`, and there is no copy of BGP4-MIB or OSPF-MIB, so `snmp-scale-agentx` reads them as numbers. To print names you'd put the module's file in a directory on the search list and load it with `-m +BGP4-MIB`. The file comes from the RFC that defines it ([RFC 4273](https://www.rfc-editor.org/rfc/rfc4273.html) for BGP4-MIB) or, for a vendor's own MIBs, from the vendor. A module usually `IMPORTS` names from other modules, so those must be found too, or the tools warn and leave the names out.

</details>

```quiz
question: "IF-MIB needed a 64-bit byte counter. Why was ifHCInOctets added under a new number instead of changing ifInOctets to Counter64?"
choices:
  - text: "A number's meaning never changes once given, so every existing manager would otherwise misread it"
    correct: true
    why: "Managers built for ifInOctets expect a Counter32 at that OID; the tree stays stable by adding new objects beside the old ones."
  - text: "Counter64 objects must live under ifMIB(31)"
    why: "Any branch can hold a Counter64; the placement came from IF-MIB's extension table, not from a rule about types."
  - text: "SNMPv1 can't read a number that has changed"
    why: "SNMPv1 can't carry Counter64 at all, but that's about the type, not about numbers changing."
```

```quiz
question: "Suppose a walk prints a name that starts `SNMPv2-SMI::enterprises.8072.` What do you know before looking anything up?"
choices:
  - text: "It's in a vendor's private branch, number 8072 under enterprises, and nms has no MIB module that names the rest"
    correct: true
    why: "1.3.6.1.4.1 is private.enterprises, and the number after it is the vendor's IANA enterprise number: 8072 is net-snmp's."
  - text: "It's an IETF standard object under mib-2"
    why: "Standard MIBs sit under mgmt.mib-2, 1.3.6.1.2.1; enterprises is 1.3.6.1.4.1."
  - text: "The agent sent a value with no name, which is an error"
    why: "Agents never send names; printing as numbers past a point only means the manager lacks the module."
```

## One object, read line by line

Here is how `snmptranslate -Td` (`-T` for a translation option, `d` for the full definition) prints the object behind that number:

```bash on:nms
snmptranslate -Td IF-MIB::ifHCInOctets
```

```text
IF-MIB::ifHCInOctets
ifHCInOctets OBJECT-TYPE
  -- FROM	IF-MIB
  SYNTAX	Counter64
  MAX-ACCESS	read-only
  STATUS	current
  DESCRIPTION	"The total number of octets received on the interface,
            including framing characters.  This object is a 64-bit
            version of ifInOctets. …"
::= { iso(1) org(3) dod(6) internet(1) mgmt(2) mib-2(1) ifMIB(31) ifMIBObjects(1) ifXTable(1) ifXEntry(1) 6 }
```

| Line | Means |
|---|---|
| `OBJECT-TYPE` | this defines an object (RFC 2578 §7) |
| `SYNTAX Counter64` | its type: a 64-bit counter that only goes up, and wraps to zero after 2^64 − 1 |
| `MAX-ACCESS read-only` | you can read it, never set it |
| `STATUS current` | in use; `deprecated` or `obsolete` would mean "don't build on this" |
| `DESCRIPTION` | what it means, in words: the part a manager can't work out for itself |
| `::= { … 6 }` | where it hangs: number 6 under `ifXEntry` |

The rest of the description, cut here, says the counter can jump at a restart and points at `ifCounterDiscontinuityTime`, the subject of `snmp-scale-wrap`.

```show
title: Reading a definition, one clause at a time
text: "The definition snmptranslate prints for ifHCInOctets, and what each clause tells a poller."
simplifies: "The DESCRIPTION is cut after its first sentences, and the full path in the last line is shortened."
scene:
  type: terminal
  host: "nms"
  prompt: "#"
  from: "snmp-scale-poll, snmptranslate -Td on nms, net-snmp 5.9.4"
simulate:
  - caption: "snmptranslate -Td prints the definition from IF-MIB, the module it came from, as the MIB file writes it."
    run:
      cmd: "snmptranslate -Td IF-MIB::ifHCInOctets"
      out: |
        IF-MIB::ifHCInOctets
        ifHCInOctets OBJECT-TYPE
          -- FROM       IF-MIB
          SYNTAX        Counter64
          MAX-ACCESS    read-only
          STATUS        current
          DESCRIPTION   "The total number of octets received on the interface,
                    including framing characters.  This object is a 64-bit
                    version of ifInOctets. …"
        ::= { … ifMIB(31) ifMIBObjects(1) ifXTable(1) ifXEntry(1) 6 }
      hl: {"OBJECT-TYPE": info}
  - caption: "SYNTAX says how to use the number: a Counter64 only rises and wraps, so only the difference of two readings means anything."
    run:
      hl: {"Counter64": ok}
  - caption: "MAX-ACCESS read-only: a poller can read it, and a Set to it would fail. Configuration objects say read-write or read-create."
    run:
      hl: {"read-only": ok}
  - caption: "STATUS current: safe to build on. deprecated would mean a replacement exists and this one is kept for older managers; obsolete, that it's no longer to be implemented."
    run:
      hl: {"current": ok}
  - caption: "DESCRIPTION is the meaning in words, and the only place it lives. Here: framing is counted, so the bytes are frames, not just packets' payload."
    run:
      hl: {"including framing characters": warn}
  - caption: "The last line is where it hangs: number 6 under ifXEntry. Add a row's ifIndex to it and you have one value's OID."
    run:
      hl: {"ifXEntry(1) 6": info}
```

"Including framing characters" is worth stopping on. It's why the rate a poller computes is higher than the rate an application sends: `snmp-scale-poll` predicts 8.28 Mbit/s on a link where `pc1` sends 8 Mbit/s of payload, because every 1,200-byte datagram also carries UDP, IPv4 and Ethernet headers. The DESCRIPTION is where that difference is explained, and no other clause would tell you.

### The clauses you'll see less often

An `OBJECT-TYPE` can carry a few more optional clauses ([RFC 2578 §7](https://www.rfc-editor.org/rfc/rfc2578.html#section-7)):

| Clause | Says | Example |
|---|---|---|
| `UNITS` | the units, in words, when the type alone doesn't say | for example `"seconds"` |
| `REFERENCE` | where the meaning is defined in more detail, often another standard | a section of an IEEE standard for an Ethernet counter |
| `DEFVAL` | the value an agent may give a new row's column if the manager doesn't set it | a row created with a default status |
| `INDEX` or `AUGMENTS` | only on a table's entry: how rows are found (next section) | `INDEX { ifIndex }` |

A counter can't have a `DEFVAL` ([RFC 2578 §7.9](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.9)): its starting value is undefined on purpose, which is the reason a single reading of it means nothing.

### A whole module, top to bottom

`snmptranslate` shows one object at a time. A MIB file has a fixed shape around them, and knowing it makes a vendor's file readable even before any tool has loaded it:

1. **`DEFINITIONS ::= BEGIN` and `IMPORTS`.** The module's name, then the names it borrows from other modules: types from SNMPv2-SMI, textual conventions (named versions of existing types, explained below) from SNMPv2-TC, `mib-2` itself. A tool that can't find an imported module can't fully read this one.
2. **`MODULE-IDENTITY`.** Exactly one per module: contact details, a revision history, and the module's own OID, a branch for its objects ([RFC 2578 §5](https://www.rfc-editor.org/rfc/rfc2578.html#section-5)). IF-MIB's is `ifMIB`, number 31 under `mib-2`, where `ifXTable` hangs; the older `ifTable` stays at `interfaces(2)`, where MIB-II (RFC 1213, the MIB that defined it first) put it.
3. **`OBJECT-TYPE` definitions.** Scalars, tables, entries and columns, as above. Most of a file.
4. **`NOTIFICATION-TYPE` definitions.** The notifications the agent may send, and which objects each carries ([RFC 2578 §8](https://www.rfc-editor.org/rfc/rfc2578.html#section-8)). IF-MIB defines `linkDown` and `linkUp`, each carrying `ifIndex`, `ifAdminStatus` and `ifOperStatus`: the trap `snmp-scale-traps` receives.
5. **Conformance.** `OBJECT-GROUP`, `NOTIFICATION-GROUP` and `MODULE-COMPLIANCE` ([RFC 2580](https://www.rfc-editor.org/rfc/rfc2580.html)): which objects an agent must implement to claim it supports the module. IF-MIB's compliance statement is where its counter groups are tied to interface speeds, the rule behind RFC 2863 §3.1.6.

Reading a new vendor MIB, start at `MODULE-IDENTITY` for the branch, skim the `OBJECT-TYPE` names for the tables you need, and read the `DESCRIPTION` of each column you plan to graph.

### The types you'll meet

| SYNTAX | Holds | Read it as |
|---|---|---|
| `Counter32`, `Counter64` | a count that only rises, and wraps | only the difference between two readings means anything |
| `Gauge32` | a value that rises and falls, such as a speed | the number itself means something |
| `TimeTicks` | hundredths of a second, such as `sysUpTime` | divide by 100 for seconds |
| `INTEGER { up(1), down(2) … }` | a number from a list | the name in braces |
| `OCTET STRING`, `DisplayString` | bytes, or text | as text, if it's a DisplayString |
| `IpAddress` | four bytes | an IPv4 address |

`Counter` and `Gauge` are the two you'll graph. A counter's value alone is useless: `4,585,868,848` bytes since some moment you don't know. A gauge's value alone is the answer: `ifHighSpeed` is the interface's speed in millions of bits per second.

[RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6) defines a counter as a non-negative integer that only increases until it wraps, with no defined initial value, and gives its MAX-ACCESS as read-only or accessible-for-notify; the RFC doesn't say why. One effect is that no manager can reset a counter under another, so every poller has to store its previous sample and subtract. Graphing a raw counter just draws a staircase.

<details class="deeper"><summary>Going deeper: textual conventions</summary>

A **textual convention** gives an existing type a name and a meaning, without changing what goes on the wire ([RFC 2578](https://www.rfc-editor.org/rfc/rfc2578.html) calls it a sub-type of a base type). `DisplayString` is an `OCTET STRING` that holds printable text, at most 255 bytes; `TruthValue` is an `INTEGER` where 1 is true and 2 is false. RFC 2579 defines the common ones, and an object's `SYNTAX` clause names the convention where its module used one.

A few you'll meet in this module, and how to read each:

| Textual convention | Base type | Read it as |
|---|---|---|
| `DisplayString` (RFC 2579) | `OCTET STRING (SIZE (0..255))` | text: `ifDescr`, `sysName` |
| `PhysAddress` (RFC 2579) | `OCTET STRING` | a link-layer address, printed as hex bytes: `ifPhysAddress` |
| `TimeStamp` (RFC 2579) | `TimeTicks` | the value of `sysUpTime` when something happened: `ifCounterDiscontinuityTime` |
| `InterfaceIndex` (RFC 2863) | `Integer32 (1..2147483647)` | a row of `ifTable`, in another table or a notification |
| `RowStatus` (RFC 2579) | `INTEGER` | the life of a row a manager creates: active, createAndGo, destroy… |

`TimeStamp` is the one that traps people. Its value isn't a date: it's the agent's uptime, in hundredths of a second, at the moment the thing happened. To turn it into a time of day, you need the agent's current `sysUpTime` too, read at about the same moment, and the wall-clock time of that reading. For `ifCounterDiscontinuityTime`, 0 means no break in the counters since the agent started, which is what `snmp-scale-wrap` reads on every interface ([RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html)).

The base type is what the agent sends; the convention is only in the MIB file. A manager without the module that defines a convention still gets the value, just printed by its base type: hex bytes instead of a MAC address, a plain number instead of a named state.

</details>

```quiz
question: "A column's SYNTAX is Gauge32 and its DESCRIPTION says it's the number of routes in a table. A poller reads 412, then 398. What's the right reading?"
choices:
  - text: "There are 398 routes now: a gauge's value is the answer, and it can go down"
    correct: true
    why: "A gauge holds a current level that rises and falls; unlike a counter, its value alone means something."
  - text: "The counter wrapped between the two readings"
    why: "Gauges don't wrap; only counters do, and a counter would never go down by 14 without wrapping or resetting."
  - text: "Nothing can be said from one reading; only the difference of two means anything"
    why: "That rule is for counters. A gauge's value is meaningful on its own."
```

```quiz
question: "An object is defined with MAX-ACCESS read-only and SYNTAX Counter32. Which is true?"
choices:
  - text: "You can read it, and only the difference of two readings, minding wraps at 2^32, gives a useful number"
    correct: true
    why: "read-only means no Set; Counter32 means it rises, wraps to zero after 4,294,967,295, and has no defined starting value."
  - text: "You can reset it to zero with a Set before you start measuring"
    why: "read-only refuses every Set, and counters aren't meant to be reset by managers anyway; you take differences instead."
  - text: "Its value is the number of events since the device booted"
    why: "A counter has no defined starting value (RFC 2578 §7.1.6): it may not have started at zero, or at boot."
```

## Tables: rows, columns and an index

Most of what a router knows comes in tables: one row per interface, per neighbor, per route. SMIv2 builds a table from three pieces ([RFC 2578 §7.1.12](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.12)):

- a **table** object (`ifTable`), which holds nothing itself;
- an **entry** object (`ifEntry`), the definition of one row, with an `INDEX` clause that says which column identifies a row;
- **columns** under the entry (`ifDescr`, `ifInOctets`), each an object type.

```bash on:nms
snmptranslate -Td IF-MIB::ifEntry
```

```text
ifEntry OBJECT-TYPE
  MAX-ACCESS	not-accessible
  STATUS	current
  INDEX		{ ifIndex }
::= { iso(1) org(3) dod(6) internet(1) mgmt(2) mib-2(1) interfaces(2) ifTable(2) 1 }
```

`INDEX { ifIndex }` says: a row is found by its `ifIndex`, and the index is added to the end of every column's OID. So the OID of one value is **column + index**: `ifInOctets` is `…ifEntry.10`, and eth1's is `…ifEntry.10.13719`. `MAX-ACCESS not-accessible` means you can't read the row as a whole, only its columns.

Putting the column number before the row index feels backwards if you are used to spreadsheets, where a row lives together. The reason is the GetNextRequest, which asks for the next object after a given OID (the section on the walk and the poll shows it at work). [RFC 1157 §3.2.6.3](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.2.6.3) explains: this naming strategy admits the fullest exploitation of GetNextRequest, because it assigns names for related variables so as to be contiguous in the lexicographical ordering of all variable names.

The effect is that all instances of one column sit next to each other, so a poller that only graphs bytes can walk just the byte column. Fetching a complete row means naming several columns in one request and reassembling them by index on the manager.

```show
title: A table, column by column
text: "Part of r1's ifTable as a walk returns it, and how each OID splits into a column and an index."
simplifies: "Three rows and three columns of the 22 in ifTable; ifIndex values from one run of the lab, which change every time the lab starts."
scene:
  type: table
  from: "snmp-scale-poll, snmpbulkwalk of IF-MIB::ifTable on nms, net-snmp 5.9.4"
tables:
  "r1's ifTable":
    columns: [ifIndex, "ifDescr (.2)", "ifOperStatus (.8)", "ifInOctets (.10)"]
    rows:
      - ["1", lo, "up(1)", "…"]
      - ["13719", eth1, "up(1)", "…"]
      - ["13723", eth3, "up(1)", "…"]
simulate:
  - caption: "Each row is one interface, found by its ifIndex. The numbers don't start at 1 or go in order: they are whatever the agent gave each interface."
    mark: {"r1's ifTable": {"13719": info}}
  - caption: "Each cell has its own OID: column, then row. eth1's ifDescr is ifEntry.2.13719; its ifOperStatus is ifEntry.8.13719."
    mark: {"r1's ifTable": {"13719": {"ifDescr (.2)": ok, "ifOperStatus (.8)": ok}}}
  - caption: "A walk reads the table column by column: every row's ifDescr, then every row's ifOperStatus, and so on. That's the order of the OIDs, so it's the order a GetNext or GetBulk walk goes."
    mark: {"r1's ifTable": {"1": {"ifDescr (.2)": info}, "13723": {"ifDescr (.2)": info}}}
```

Indexes don't have to be one number. OSPF-MIB's neighbor table is indexed by the neighbor's address and an interface number ([RFC 4750](https://www.rfc-editor.org/rfc/rfc4750.html)), so an index looks like `.10.0.1.1.0`: the four parts of the address 10.0.1.1, then 0. BGP4-MIB's peer table is indexed by the peer's address. That's why `bgpPeerState` for 10.0.1.1 is `…15.3.1.2.10.0.1.1`.

Read an index like that from the right, and you can often tell what the row is about without any tool. Four numbers that each fit in a byte, at the end of a routing MIB's OID, are very likely an IPv4 address. A long run of small numbers between 32 and 126 is often a string, one character per number. The definition's `INDEX` clause is the only way to be sure, but the shape gives you a first guess when a walk prints only numbers.

<details class="deeper"><summary>Going deeper: indexes that aren't one number</summary>

[RFC 2578 §7.7](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.7) says exactly how each index type becomes sub-identifiers at the end of the OID:

| Index type | Becomes | Example |
|---|---|---|
| an integer | one number | `ifIndex` 13719 → `.13719` |
| `IpAddress` | four numbers, a.b.c.d | 10.0.1.1 → `.10.0.1.1` |
| a fixed-length string | one number per byte | a 6-byte MAC address → six numbers |
| a variable-length string | its length, then one number per byte | `"mon"` → `.3.109.111.110` |
| the same, marked `IMPLIED` | the bytes only, no length | `"mon"` → `.109.111.110` |
| an `OBJECT IDENTIFIER` | its length, then its numbers (or only its numbers, if `IMPLIED`) | |

The length in front of a string is what lets an agent split an index made of several strings, and keeps the rows in a useful order: shorter strings sort first. `IMPLIED` drops it, so it's allowed only on the last part of an index, where nothing follows that would need splitting off.

An example from this module: SNMPv3's access control keeps a table that maps users to groups, `vacmSecurityToGroupTable` ([RFC 3415](https://www.rfc-editor.org/rfc/rfc3415.html)), indexed by the security model and the user name. In `snmp-scale-v3`, the user `mon` under the User-based Security Model (USM, security model 3) is put in the group `monitoring`. That row's index is `.3.3.109.111.110`: model 3, then a string of length 3, then the bytes of `m`, `o`, `n`. Its `vacmGroupName` column holds `monitoring`.

</details>

```quiz
question: "In OSPF-MIB's neighbor table, a value's OID ends in `.10.0.1.1.0`. The INDEX is the neighbor's IP address and an interface number. Which neighbor is it?"
choices:
  - text: "The neighbor at 10.0.1.1, on an interface numbered 0"
    correct: true
    why: "An IpAddress index takes four sub-identifiers, a.b.c.d, and the integer after it takes one."
  - text: "Neighbor 10, on interface 0.1.1.0"
    why: "The INDEX lists the address first, and an IpAddress always takes four numbers, so 10.0.1.1 is the address."
  - text: "It can't be told without the MIB file loaded on the manager"
    why: "With the INDEX clause from the RFC you can split it by hand; the file only saves you the work."
```

```quiz
question: "A walk prints `IF-MIB::ifInOctets.13723`. Numerically that's `…ifEntry.10.13723`. What does each part say?"
choices:
  - text: "10 is the column, ifInOctets; 13723 is the row, the interface whose ifIndex is 13723"
    correct: true
    why: "A cell's OID is the column's OID plus the row's index, here a single ifIndex."
  - text: "10 is the interface number, and 13723 is the counter's value"
    why: "Values never appear in OIDs; the value is printed after the equals sign."
  - text: "10.13723 together is the ifIndex"
    why: "ifTable's INDEX is just ifIndex, one integer, so only the last number is the row."
```

## IF-MIB's two tables

`ifTable` came first, in MIB-II ([RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html), 1991), with 32-bit counters. When links got faster, a 32-bit byte counter could wrap in seconds, so RFC 2863 added `ifXTable`, with 64-bit "high capacity" counters (their names start with HC) and a few more columns such as `ifName`, `ifAlias` and `ifHighSpeed`.

```bash on:nms
snmptranslate -Td IF-MIB::ifXEntry
```

```text
ifXEntry OBJECT-TYPE
  MAX-ACCESS	not-accessible
  STATUS	current
  AUGMENTS	{ ifEntry }
::= { … ifMIB(31) ifMIBObjects(1) ifXTable(1) 1 }
```

`AUGMENTS { ifEntry }` says: every row of `ifXTable` belongs to a row of `ifTable`, with the same index. It doesn't need its own `INDEX`: for each interface in `ifTable` there's exactly one row here, found by the same `ifIndex`. The two tables are one table split in two, so you can read `ifDescr.13719` from one and `ifHCInOctets.13719` from the other and know they're the same interface.

[RFC 2578 §7.8](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.8) says a row augmentation is identified by the base row's INDEX, and that creating a base row implies creating its augmentations, so an extension row appears and disappears with its interface. The RFC tells designers to use AUGMENTS when the relationship is one-to-one (§7.8.1). When an extension covers only some rows, such as a media-specific table that extends ifTable, it says to use an INDEX clause identical to the existing table's instead, because the relationship is sparse. It says outright that AUGMENTS would be incorrect for ifTable and its media-specific MIBs, since not all interfaces are of the same media.

```show
title: One interface, two tables
text: "eth1's row in ifTable and its row in ifXTable, joined by one ifIndex."
simplifies: "A few columns of each table; the values are those of snmp-scale-wrap's run."
scene:
  type: table
  from: "snmp-scale-wrap, snmpget on nms, net-snmp 5.9.4"
tables:
  ifTable:
    columns: [ifIndex, ifDescr, "ifInOctets (Counter32)"]
    rows:
      - ["13719", eth1, "70,310,725"]
  ifXTable:
    columns: [ifIndex, ifName, "ifHCInOctets (Counter64)"]
    rows:
      - ["13719", eth1, "4,365,278,021"]
simulate:
  - caption: "The same ifIndex in both: ifXTable's row AUGMENTS ifTable's row. Together they describe one interface."
    mark: {ifTable: {"13719": info}, ifXTable: {"13719": info}}
  - caption: "The two byte counters count the same bytes. The 32-bit one has wrapped once already in this run; the 64-bit one hasn't, and won't for a long time."
    mark: {ifTable: {"13719": {"ifInOctets (Counter32)": warn}}, ifXTable: {"13719": {"ifHCInOctets (Counter64)": ok}}}
  - caption: "4,365,278,021 − 2^32 = 70,310,725: the 32-bit counter is the 64-bit one's low 32 bits. Graph the 64-bit one."
```

[RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6) says when an interface must have them: 64-bit byte counters on interfaces faster than 20 Mbit/s, and 64-bit packet counters too on interfaces faster than 650 Mbit/s. The `-Tp` option prints the whole table as a tree, with each column's type and access:

```bash on:nms
snmptranslate -Tp IF-MIB::ifXTable | head -20
```

```text
+--ifXTable(1)
   +--ifXEntry(1)
      +-- -R-- String    ifName(1)
      +-- -R-- Counter   ifInMulticastPkts(2)
      …
      +-- -R-- Counter64 ifHCInOctets(6)
      …
      +-- -RW- EnumVal   ifLinkUpDownTrapEnable(14)
      +-- -R-- Gauge     ifHighSpeed(15)
```

- `-R--` is read-only, `-RW-` read-write.
- `Counter` in this view is a `Counter32`; `EnumVal` is an `INTEGER` with named values.

Because the tables share an index, a poller can read a column of each in one request: `ifName`, from `ifXTable`, to know which interface a row is, and `ifHCInOctets` from the same table with `ifOperStatus` from `ifTable`, all for the same `ifIndex`. That join is only as good as the index, which is the next question.

<details class="deeper"><summary>Going deeper: where IF-MIB's two tables came from</summary>

IF-MIB's extension table is older than RFC 2863. IF-MIB's own revision history says its initial revision, dated November 1993, was published as part of RFC 1573, which RFC 2863 lists as "Evolution of the Interfaces Group of MIB-II" by K. McCloghrie and F. Kastenholz, January 1994. The same two wrote RFC 2863 in June 2000, and the module credits its revisions in RFC 2233 and RFC 2863 to the IETF's Interfaces MIB Working Group ([RFC 2863 §6](https://www.rfc-editor.org/rfc/rfc2863.html#section-6)).

</details>

<details class="deeper"><summary>Going deeper: why ifIndex changes, and what to key on instead</summary>

[RFC 2863 §3.1.5](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.5) asks little of `ifIndex`. Each interface's value "must remain constant at least from one re-initialization" of the agent to the next, and a removed interface's number may not go to a *different* new interface until then. It needn't be contiguous, and it needn't survive a restart: an agent may number everything afresh whenever its `sysUpTime` goes back to zero.

On this module's routers the agent uses the Linux kernel's own interface numbers, which change every time the lab starts. That's why the values in these lessons, 13719 for r1's eth1, are "from one run", and why `snmp-scale-poll` reads `ifName` first and maps names to indexes every time it starts.

Real devices differ. Some keep their numbers across reboots on their own (Cisco's CatOS switches did, for physical interfaces), and some need to be told: on Cisco IOS, `snmp-server ifindex persist` saves the table to non-volatile memory so each interface gets the same `ifIndex` after a reload. Either way, a poller that stores only an `ifIndex` can't tell when a number starts meaning another interface. Safer keys, from IF-MIB itself:

- **`ifName`**, "the name of the interface as assigned by the local device" ([RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html)): `eth1`, the name an engineer uses. It changes only if the interface is renamed.
- **`ifAlias`**, the description an operator sets. [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html) makes it non-volatile: an interface keeps its `ifAlias` across reboots.

A careful poller reads the name and the index together on every start, and again after any `sysUpTime` reset, and stores history by name.

</details>

```quiz
question: "You read ifDescr.13719 from ifTable and ifHCInOctets.13719 from ifXTable. Why can you be sure they describe the same interface?"
choices:
  - text: "ifXEntry AUGMENTS ifEntry, so each ifXTable row is the same interface's row, under the same ifIndex"
    correct: true
    why: "An augmenting row reuses its base row's index; the two tables are one table split in two."
  - text: "Because both columns are Counter64"
    why: "ifDescr is a DisplayString; the types don't join anything, the shared index does."
  - text: "You can't: the two tables are numbered independently"
    why: "That would be true of a table with its own INDEX; AUGMENTS rules it out."
```

```quiz
question: "A poller stored eth1's history under ifIndex 13719. After the router restarts, 13719 belongs to another interface. What should the poller have done?"
choices:
  - text: "Keyed the history by ifName, and re-read the name-to-index map after every restart"
    correct: true
    why: "RFC 2863 only keeps ifIndex constant until the agent re-initializes; the name is what identifies the interface."
  - text: "Nothing: ifIndex values are fixed by the standard"
    why: "The standard fixes them only between re-initializations; this module's routers renumber on every start."
  - text: "Polled more often, so the restart couldn't be missed"
    why: "Seeing the restart helps, but the poller still has to find which index each interface now has."
```

## How the walk and the poll meet the MIB

Two things from this lesson come back in every lab of the module.

**A walk follows the tree's order.** GetNext and GetBulk ask for "the next OID after this one", and the next OID after the last row of a column is the first row of the next column. So a walk of `ifXTable` reads it column by column, and `snmpbulkwalk` with a large max-repetitions gets several columns' worth in one packet (`snmp-scale-poll`).

**The counter's width decides the poll interval.** A counter is useful only if you read it at least once per wrap. At a full 1 Gbit/s, a 32-bit byte counter (`ifInOctets`) wraps in about 34 seconds; a 64-bit one (`ifHCInOctets`) in thousands of years. The column you choose sets how often you must poll (`snmp-scale-wrap`).

```show
title: Why the column matters for the poll interval
text: "How long each byte counter lasts at a link's full speed: 2^32 or 2^64 bytes × 8 ÷ the speed."
simplifies: "Full speed all the time; a real link's average is lower, but a poller must survive the peaks."
stage:
  nodes:
    r1: {at: [140, 120], label: r1}
    nms: {at: [440, 120], kind: server, label: nms}
  links: [{r1-nms: "1 Gbit/s"}]
simulate:
  - caption: "ifInOctets, 32 bits: 4,294,967,296 bytes × 8 ÷ 10^9 bit/s = about 34 seconds. A poll every 5 minutes misses about nine wraps."
    send:
      - {path: [nms, r1], label: "ifInOctets", color: "#c92a2a", pdu: {proto: SNMP GetRequest, wraps: "every 34 s at 1 Gbit/s"}}
  - caption: "ifHCInOctets, 64 bits: 2^64 bytes × 8 ÷ 10^9 bit/s = about 4,700 years. Any poll interval is safe."
    send:
      - {path: [nms, r1], label: "ifHCInOctets", color: "#2b8a3e", pdu: {proto: SNMP GetRequest, wraps: "every ~4,700 years"}}
  - caption: "So the MIB decides the poller's design: read the HC columns, with SNMPv2c or v3, which can carry a Counter64. SNMPv1 can't."
```

There's a third thing the MIB decides, less visibly: what ends a walk. A walk asks for "the next OID" until the answer is outside the subtree it started in. For a GetNext walk of `ifXTable`, the 91st answer in `snmp-scale-poll` was the first object past the table, and the walk stopped there. If nothing at all follows in the agent's view, the agent says so with a special value, `endOfMibView`, instead of an object ([RFC 3416 §3](https://www.rfc-editor.org/rfc/rfc3416.html#section-3)). Either way, the tree's order is what tells a manager it has everything.

<details class="deeper"><summary>Going deeper: how GetBulk fills a response</summary>

A GetBulk request carries a list of OIDs and two numbers, **non-repeaters** and **max-repetitions**. [RFC 3416 §4.2.3](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3) defines what comes back:

- **N** is the smaller of non-repeaters and the number of OIDs in the request. The first N OIDs get one GetNext each, like a scalar read.
- **R** is the number of OIDs left after those N. Each of them gets up to **M**, max-repetitions, GetNexts in a row.
- So a response holds at most N + M × R values.

The order matters for reading the answer. After the N single values, the repeating ones come **row by row**, not column by column: the first successor of every repeating OID, then the second successor of every one, and so on. The RFC numbers them: the (N + (i − 1) × R + r)-th value is repetition i of repeating OID r.

Take a request like the one `snmp-scale-poll`'s quiz describes: non-repeaters 1, the OIDs `sysUpTime`, `ifName` and `ifHCInOctets`, and say max-repetitions 2. The non-repeater is written `sysUpTime`, without its `.0`, because it gets a GetNext too: the object after `sysUpTime` is `sysUpTime.0`, while asking for `sysUpTime.0` itself would return the object after it, `sysContact.0`. On r1 the answer comes back as:

1. `sysUpTime.0`, the non-repeater
2. `ifName.1` (lo), then `ifHCInOctets.1`, repetition 1 of each column
3. `ifName.13717` (eth0), then `ifHCInOctets.13717`, repetition 2

That's one row of the table per repetition, with the agent's clock in front: exactly what a poller needs to make one rate per interface from one request.

Two rules keep it safe. If the full answer wouldn't fit in a message, the agent doesn't answer with an error; it sends fewer values, dropping them from the end, and the manager continues from the last OID it got. A GetRequest that would not fit gets a tooBig error, but a GetBulk gets a shorter answer; [RFC 3416 §4.2.3](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3) doesn't say why. The effect is that the manager keeps useful data on every response and resumes from the last OID it received, instead of guessing a smaller max-repetitions and retrying.

The second rule is that the agent never stops at the edge of a table: if `ifName` runs out of rows before M repetitions, the next "successor" is the first row of the next column, `ifInMulticastPkts`. The manager has to notice that an answer has left the subtree it asked for and throw the overshoot away: the larger max-repetitions is against the rows left, the more it throws away.

</details>

<details class="deeper"><summary>Going deeper: one OID and one value on the wire</summary>

SNMP messages are encoded with the Basic Encoding Rules (BER) of Abstract Syntax Notation One (ASN.1), defined in ITU-T X.690, in the definite-length form only ([RFC 3417 §8](https://www.rfc-editor.org/rfc/rfc3417.html#section-8)). BER writes every item as **tag, length, value** (TLV): one byte that says what it is, then how many bytes follow, then those bytes.

**The OID.** An `OBJECT IDENTIFIER` has tag `06`. Its first two numbers are packed into one byte as 40 × first + second, so `1.3` becomes 43, `2B`. Every other number is written in base 128, seven bits per byte, with the top bit set on every byte except a number's last. Numbers below 128 are one byte each. Worked out by hand from those rules, eth1's `ifHCInOctets` from the cards, `1.3.6.1.2.1.31.1.1.1.6.13719`, becomes:

```text
06 0C  2B 06 01 02 01 1F 01 01 01 06 EB 17
```

- `06` is the tag, `0C` the length: 12 bytes follow.
- `2B` is 1.3; `06 01 02 01` is 6.1.2.1; `1F` is 31; `01 01 01 06` is 1.1.1.6.
- `EB 17` is 13719: 13719 = 107 × 128 + 23. 107 is `6B`, written `EB` with the top bit set to say "more follows"; 23 is `17`, the last byte.

**The value.** SMIv2's own types are tagged in the `APPLICATION` class ([RFC 2578](https://www.rfc-editor.org/rfc/rfc2578.html)): `IpAddress` is `APPLICATION 0`, `Counter32` 1, `Gauge32` 2, `TimeTicks` 3, `Counter64` 6. On the wire the class adds `40`, so `Counter64` is tag `46`. Its value is written as a BER `INTEGER`, in as few bytes as hold it in two's complement. 4,585,868,848, the first reading in `snmp-scale-poll`, is `1 1156 CE30` in hexadecimal, five bytes `01 11 56 CE 30`, so the whole binding is, again by hand:

```text
30 15  06 0C 2B 06 01 02 01 1F 01 01 01 06 EB 17  46 05 01 11 56 CE 30
```

That's one **variable binding**, a SEQUENCE (tag `30`, 21 bytes) of the name and its value. In a request the value is a NULL, `05 00`, as a placeholder. A value whose top bit would be set needs a leading `00`, so the largest `Counter32`, 4,294,967,295, takes five bytes, `41 05 00 FF FF FF FF`, and not four.

The protocol data unit (PDU), the SNMP message type around the bindings, has a context-class tag, `A0` plus its type number from [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html): `A0` GetRequest, `A1` GetNextRequest, `A2` Response, `A5` GetBulkRequest, `A6` InformRequest, `A7` SNMPv2-Trap, `A8` Report. That number is the "type 7" and "type 6" of the traps lab: a capture shows it as the first byte of the PDU.

</details>

```quiz
question: "A GetBulk asks for ifName and ifHCInOctets with non-repeaters 0 and max-repetitions 3. In what order do the values come back?"
choices:
  - text: "Row by row: ifName and ifHCInOctets of the first interface, then of the second, then of the third"
    correct: true
    why: "Each repetition gives one successor of every repeating OID, so the response is a table read one row at a time."
  - text: "Column by column: three ifNames, then three ifHCInOctets"
    why: "That's the order of a walk over the whole table, one column at a time; within one GetBulk, repetitions interleave the columns."
  - text: "In any order the agent likes; the manager sorts them"
    why: "RFC 3416 fixes the position of every value in the response."
```

```quiz
question: "A poller reads only ifXTable's ifHCInOctets with GetBulk, max-repetitions 50, on a router with 5 interfaces. What else comes back, and what should the poller do with it?"
choices:
  - text: "Values from the columns after ifHCInOctets, because the agent keeps going past the column's last row; the poller discards them"
    correct: true
    why: "GetNext's successor of the last row is the next column's first row, and GetBulk doesn't stop at a column's edge."
  - text: "Nothing: the agent stops at the column's last row"
    why: "The agent only knows lexicographic order, not where the manager's interest ends."
  - text: "An error, because 50 is more than the number of rows"
    why: "Max-repetitions is a maximum; asking for more than exist isn't an error."
```

## Summary

- An agent sends only numeric OIDs and values; names, types and meanings live in MIB modules on the manager, so a missing MIB file gives you numbers, not wrong values.
- A number in the tree never changes its meaning, which is why 64-bit counters were added as new objects beside the 32-bit ones.
- In a definition, SYNTAX gives the type, MAX-ACCESS says whether you can set it, STATUS says whether to build on it, and DESCRIPTION holds the meaning in words.
- Only the difference between two readings of a counter means something, while a gauge's value is the answer by itself.
- The OID of one value in a table is the column's OID followed by the row's index, and an index can be several numbers, such as the four parts of an IPv4 address.
- Each row of ifXTable augments the row of ifTable with the same ifIndex, so the two tables describe the same interfaces.
- An ifIndex is only constant until the agent re-initializes, so a careful poller stores history by interface name.
- A walk follows the order of the tree, column by column, and ends when an answer falls outside the subtree it started in.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Object identifier (OID) | The list of numbers that addresses one object or value | The big picture |
| MIB module | A file that defines a group of objects: names, types and meanings | The big picture |
| SMIv2 | The rules for writing MIB modules | Concepts for this lesson |
| Object type | One kind of value, defined once in a MIB module | Concepts for this lesson |
| Instance | One actual value of an object type: the object's OID plus an index | Concepts for this lesson |
| Scalar | An object with exactly one instance, whose index is always .0 | Concepts for this lesson |
| Counter | A count that only rises, and wraps | One object, read line by line |
| Gauge | A value that rises and falls, and means something on its own | One object, read line by line |
| Textual convention | A name and a meaning given to an existing type, without changing what is sent | One object, read line by line |
| Index | The part of an OID that says which row of a table a value is in | Tables: rows, columns and an index |
| Augmentation | An extension table whose rows reuse the base table's index, one to one | IF-MIB's two tables |
| ifIndex | The number an agent gives each interface, and the index of both interface tables | IF-MIB's two tables |

## Check your understanding

1. You see `SNMPv2-SMI::mib-2.14.10.1.6.10.0.1.1.0 = INTEGER: 8` in a walk. How would you find out what it means, and which part is the index?
2. A column has `SYNTAX Counter32`. Can you graph its raw value? What do you need instead?
3. Why does `ifXEntry` have `AUGMENTS` and no `INDEX`? What would go wrong if the two tables had different indexes?
4. A walk of `ifTable` returns every `ifDescr` first, then every `ifType`. Why that order?
5. Which column would you read for an interface's speed on a 10 Gbit/s link, and why not `ifSpeed`?

## Where you'll see this

- `snmp-scale-poll`: walking ifTable and ifXTable, and mapping ifIndex to ifName.
- `snmp-scale-wrap`: Counter32 against Counter64, and a real wrap.
- `snmp-scale-v3`: views made of subtrees of this tree.
- `snmp-scale-agentx`: OSPF-MIB and BGP4-MIB read as numbers.

## Reference

- [RFC 2578](https://www.rfc-editor.org/rfc/rfc2578.html): SMIv2, OBJECT-TYPE, SYNTAX, MAX-ACCESS, the naming hierarchy and the mgmt and private subtrees (§4), Counter32 initial value and access (§7.1.6), tables and INDEX (§7), how an index becomes sub-identifiers (§7.7), AUGMENTS and the sparse-relationship rule (§7.8, §7.8.1), MODULE-IDENTITY (§5), NOTIFICATION-TYPE (§8), the APPLICATION tags of its types, and what a revision may change (§10)
- [RFC 1157 §3.2.6.3](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.2.6.3): why instance names put the object type before the instance, for GetNext (Tables)
- [RFC 1155 §3.1.4](https://www.rfc-editor.org/rfc/rfc1155.html#section-3.1.4): the private and enterprises subtrees, administered by IANA (The tree and its names)
- [RFC 2579](https://www.rfc-editor.org/rfc/rfc2579.html): textual conventions such as DisplayString, PhysAddress, TimeStamp, RowStatus and TruthValue
- [RFC 2580](https://www.rfc-editor.org/rfc/rfc2580.html): conformance statements, OBJECT-GROUP and MODULE-COMPLIANCE (A whole module)
- [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): IF-MIB, ifXTable and when 64-bit counters are required (§3.1.6), ifIndex numbering and ifAlias across reboots (§3.1.5), InterfaceIndex
- [RFC 3415](https://www.rfc-editor.org/rfc/rfc3415.html): VACM's vacmSecurityToGroupTable, a table indexed by strings (Tables)
- [RFC 3416 §3 and §4.2.3](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.3): PDU types and their tags, endOfMibView, and how GetBulk fills a response (How the walk and the poll meet the MIB)
- [RFC 3417 §8](https://www.rfc-editor.org/rfc/rfc3417.html#section-8): SNMP messages in BER, definite length only (How the walk and the poll meet the MIB)
- [ITU-T X.690](https://www.itu.int/rec/T-REC-X.690): the Basic Encoding Rules, tag, length and value
- [Microsoft Learn, OBJECT IDENTIFIER](https://learn.microsoft.com/en-us/windows/win32/seccertenroll/about-object-identifier): a worked example of BER's OID encoding, 40 × first + second and base 128
- [Cisco, ifIndex Persistence](https://www.cisco.com/c/en/us/support/docs/ip/simple-network-management-protocol-snmp/28420-ifIndex-Persistence.html): `snmp-server ifindex persist` (IF-MIB's two tables)
- [net-snmp snmpcmd(1)](http://www.net-snmp.org/docs/man/snmpcmd.html): `-m`, `-M`, `MIBS`, `MIBDIRS` and the default MIB list (The tree and its names)
- [RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html): MIB-II, the original ifTable
- [RFC 4273](https://www.rfc-editor.org/rfc/rfc4273.html) and [RFC 4750](https://www.rfc-editor.org/rfc/rfc4750.html): BGP4-MIB and OSPF-MIB, and their table indexes
- [IANA Private Enterprise Numbers](https://www.iana.org/assignments/enterprise-numbers/): the vendor branches under 1.3.6.1.4.1
- [net-snmp snmptranslate(1)](http://www.net-snmp.org/docs/man/snmptranslate.html): `-On`, `-Td`, `-Tp`
- [RFC 1157 §7](https://www.rfc-editor.org/rfc/rfc1157.html#section-7): RFC 1065 and RFC 1066 (August 1988) and RFC 1155 and RFC 1156 (May 1990), by M. Rose and K. McCloghrie (Introduction)
- [RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html), K. McCloghrie and M. Rose, editors, March 1991: MIB-II's editors and date (Introduction)
- [RFC 2578](https://www.rfc-editor.org/rfc/rfc2578.html), April 1999: its editors, K. McCloghrie, D. Perkins and J. Schoenwaelder, and the authors of the previous version (Introduction)
- [RFC 2863 §6 and §8](https://www.rfc-editor.org/rfc/rfc2863.html#section-6), K. McCloghrie and F. Kastenholz, June 2000: IF-MIB's revision history, from RFC 1573 through RFC 2233 to RFC 2863, and RFC 1573's title, authors and date (IF-MIB's two tables)
