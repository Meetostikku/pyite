# SNMPv3: users, keys and views

## Before you start

- `snmp-scale-wrap`: this lab starts with `nms` polling `r1` and `r2` with the community `lab-ro`.
- `services-logging-snmp-frr` made a first Simple Network Management Protocol version 3 (SNMPv3) user. This lab explains what that user really is, and adds what it left out: views.

## Scenario

Two teams need `r1`. The monitoring team polls interface counters every few minutes. The audit team checks once a week that each router's name, location and contact are right, and must see nothing else. Today both would use `lab-ro`, a community that any listener on the operations network can read from the wire, and that shows the whole agent: every object of every Management Information Base (MIB) it serves. You'll give each team its own SNMPv3 user, with the level of protection its data needs, and a view that shows only its part of the tree.

The nodes and addresses are those of the series: `nms` (192.168.2.10) polls `r1` at 192.168.2.1. The test secrets in this lab:

| User | Team | Authentication | Privacy |
|---|---|---|---|
| `mon` | monitoring | SHA-256, `mon-auth-pass` | AES-128, `mon-priv-pass` |
| `audit` | audit | SHA-256, `audit-auth-pass` | none |

## Concepts for this lab

### Two jobs: who you are (USM) and what you may see (VACM)

SNMPv3 splits security in two, in Request for Comments (RFC) 3411:

- The **User-based Security Model (USM)** (RFC 3414) proves who sent a message and that nobody changed it, and can encrypt it. It works per user.
- The **View-based Access Control Model (VACM)** (RFC 3415) decides what that user may read or write. It works per group of users.

A community did both jobs badly at once: knowing the word was the identity, and the identity got the community's whole view.

### Security levels

Each message says which protection it uses, in its `msgFlags` field (RFC 3412):

| Level | msgFlags bits | What it gives |
|---|---|---|
| `noAuthNoPriv` | none | a user name only; anyone can claim it |
| `authNoPriv` | auth | each message signed with a key; changes and replays are caught |
| `authPriv` | auth + priv | signed and encrypted; a listener sees only the user name and a block of ciphertext |

The authentication protocol here is a keyed hash, Hash-based Message Authentication Code (HMAC), with SHA-256, truncated to 192 bits (`usmHMAC192SHA256AuthProtocol`, RFC 7860 §4). Privacy is the Advanced Encryption Standard (AES) with 128-bit keys, AES-128, in cipher feedback (CFB) mode (RFC 3826). Privacy always needs authentication too: there is no `noAuthPriv`.

### Engines, boots and time

Every SNMP entity has an **engine** with an **snmpEngineID**, unique in the network. Two more values protect against replayed messages (RFC 3414 §2.2):

- `snmpEngineBoots`: how many times the engine has restarted.
- `snmpEngineTime`: seconds since the last restart.

The engine that holds the data, here the agent on `r1`, is the **authoritative** engine. A signed request must carry its current boots and a time within 150 seconds of its clock (RFC 3414 §2.2.3), or it's refused as not in the time window. A captured message replayed ten minutes later fails that check.

The manager learns these values by **discovery** (RFC 3414 §4): its first request has no user and no engine ID, and the agent answers with a **Report** that carries its engine ID, boots and time.

### Keys are localized to the engine

You type a password, but the agent never stores it. From the password, USM derives a key, and then hashes that key with the agent's engine ID into a **localized key**, one per user per engine (RFC 3414 §2.6). Two consequences:

1. A key stolen from one router is useless on another, because their engine IDs differ.
2. If a router's engine ID changes, every user's localized key no longer matches, and every user stops working. That's why this lab's routers have a fixed engine ID (`engineID r1-agent` in `snmpd.conf`), set before any user existed.

### VACM in four lines

net-snmp writes VACM with four directives in `snmpd.conf` (snmpd.conf(5)):

| Directive | Example | Means |
|---|---|---|
| `createUser` | `createUser mon SHA-256 … AES …` | a USM user (in the persistent file, see below) |
| `group` | `group monitoring usm mon` | `mon`, under USM, is in the group `monitoring` |
| `view` | `view monView included .1.3.6.1.2.1.2` | the view `monView` includes this subtree |
| `access` | `access monitoring "" usm priv exact monView none none` | the group, its required level, and its read, write and notify views |

For an object outside a user's view, the agent answers `No Such Object`, as though the object didn't exist (RFC 3415 §3.2, RFC 3416 §4.2.1). A user whose message is below the group's required level gets an `authorizationError`.

## Part 1 — A monitoring user that sees interfaces only

### The idea

The monitoring team reads interface counters, which tell an attacker how busy each link is. They get `authPriv` and a view of the two interface tables, `interfaces` (`.1.3.6.1.2.1.2`, holding `ifTable`) and `ifMIB` (`.1.3.6.1.2.1.31`, holding `ifXTable`), plus one object from the `system` group: `sysUpTime` (`.1.3.6.1.2.1.1.3`), the clock every rate is divided by (lab 2).

```show
title: One request at three security levels
text: "Three requests for one value from a run of this lab, as Wireshark's dissector reads them on r1–nms."
simplifies: "Only the fields that change between the levels; the engine ID is r1's, in hexadecimal."
scene:
  type: table
  from: "snmp-scale-v3, net-snmp 5.9.4, tshark on nms eth1"
tables:
  "what a listener reads":
    columns: [level, user, msgFlags, "OID in clear?", "MAC (bytes)"]
    rows:
      - [v2c, "community lab-ro", "-", "yes: 1.3.6.1.2.1.1.5.0", "none"]
simulate:
  - caption: "SNMPv2c: the community and the requested OID are plain text in every packet."
    mark: {"what a listener reads": {v2c: {user: bad}}}
  - caption: "authNoPriv as audit: msgFlags 05 (reportable, authenticated). The OID is still readable, but a 24-byte MAC signs the message, so it can't be changed or replayed."
    tables: {"what a listener reads": {set: [[authNoPriv, audit, "05", "yes: 1.3.6.1.2.1.1.5.0", "24"]]}}
    mark: {"what a listener reads": {authNoPriv: {"MAC (bytes)": ok}}}
  - caption: "authPriv as mon: msgFlags 07 (reportable, authenticated, encrypted). The OID is gone; the scoped PDU is an encrypted block. Only the user name stays readable."
    tables: {"what a listener reads": {set: [[authPriv, mon, "07", "no: encryptedPDU", "24"]]}}
    mark: {"what a listener reads": {authPriv: {"OID in clear?": ok}}}
```

**Task 1.** On `r1`, add the view, the group and the access rule to `snmpd.conf`, create the user in the persistent file, and restart the agent:

```bash on:r1
snmpd-ctl stop
cat >> /etc/snmp/snmpd.conf <<'CONF'
view   monView      included  .1.3.6.1.2.1.2
view   monView      included  .1.3.6.1.2.1.31
view   monView      included  .1.3.6.1.2.1.1.3
group  monitoring  usm  mon
access monitoring  ""   usm  priv  exact  monView  none  none
CONF
mkdir -p /var/lib/net-snmp
echo 'createUser mon SHA-256 mon-auth-pass AES mon-priv-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start
```

- `createUser` goes in `/var/lib/net-snmp/snmpd.conf`, the agent's **persistent file**: at start, `snmpd` reads the line, derives the localized keys, and replaces the line with a `usmUser` line holding them. `snmpd-ctl stop` first, because `snmpd` rewrites that file when it stops.
- `access monitoring "" usm priv exact monView none none`: the group `monitoring`, the default context `""`, model `usm`, the minimum level `priv`, an exact context match, then the read view `monView`, no write view and no notify view.

From `nms`, read an interface name and the router's name as `mon`:

```bash on:nms
snmpget -v3 -l authPriv -u mon -a SHA-256 -A mon-auth-pass -x AES -X mon-priv-pass 192.168.2.1 IF-MIB::ifName.1 sysName.0
```

- `-l authPriv` is the security level; `-u` the user; `-a`/`-A` the authentication protocol and password; `-x`/`-X` the privacy protocol and password.

### What happened

`ifName.1 = STRING: lo` comes back, and `sysName.0 = No Such Object available on this agent at this OID`. A view is a set of subtrees, so it can hold one object of a group (`sysUpTime`) without the rest of it. The agent knows `sysName`. It answered as though it didn't, because the object is outside `mon`'s view (RFC 3415 §3.2). Now look at the persistent file:

```bash on:r1
grep '^usmUser' /var/lib/net-snmp/snmpd.conf
```

The `createUser` line is gone. In its place is a `usmUser` line with the engine ID and two long hexadecimal keys. The passwords aren't stored anywhere on the router.

```quiz
question: "Why does sysName.0 come back as No Such Object for mon, though the agent has it?"
choices:
  - text: "It's outside mon's view, and VACM answers as if an object outside the view didn't exist"
    correct: true
    why: "The view decides what exists for that group."
  - text: "mon's level is too low to read sysName"
    why: "A level that's too low gives authorizationError, for every object."
  - text: "sysName isn't in the SNMPv3 MIBs"
    why: "Every version reads the same MIB objects."
```

## Part 2 — An auditor that sees only the system group

### The idea

The audit team reads `sysName`, `sysLocation` and `sysContact`, in the `system` group (`.1.3.6.1.2.1.1`). Those aren't secret, so `authNoPriv` is enough: the message is signed, so nobody can fake or replay the answer, but it isn't encrypted.

**Task 2.** On `r1`, add the user `audit` in the group `auditors`, with a view of the `system` group and the level `auth`:

```bash on:r1
snmpd-ctl stop
cat >> /etc/snmp/snmpd.conf <<'CONF'
view   systemView  included  .1.3.6.1.2.1.1
group  auditors    usm  audit
access auditors    ""   usm  auth  exact  systemView  none  none
CONF
echo 'createUser audit SHA-256 audit-auth-pass' >> /var/lib/net-snmp/snmpd.conf
snmpd-ctl start
```

Then try `audit` both ways, and `mon` at a level below its group's:

```bash on:nms
snmpwalk -v3 -l authNoPriv -u audit -a SHA-256 -A audit-auth-pass 192.168.2.1 | head -5
snmpget -v3 -l authNoPriv -u audit -a SHA-256 -A audit-auth-pass 192.168.2.1 IF-MIB::ifName.1
snmpget -v3 -l authNoPriv -u mon -a SHA-256 -A mon-auth-pass 192.168.2.1 IF-MIB::ifName.1
```

### What happened

The walk from the top of the tree stops at the end of the `system` group: `sysDescr`, `sysObjectID`, `sysUpTime` and the rest, then nothing. A walk only ever walks through the view. `audit` asking for `ifName` gets `No Such Object`. `mon` without privacy gets `Reason: authorizationError (access denied to that object)`: its credentials are right, but its group demands `priv`, and this message isn't encrypted.

```show
title: Discovery, then a signed request
text: "The first exchange of every SNMPv3 conversation, from a capture of this lab: the manager learns r1's engine, then signs with it."
simplifies: "One request; the manager keeps what it learned for later requests to the same agent."
scene:
  type: ladder
  parties: [{nms: "nms (manager)"}, {r1: "r1 (authoritative)"}]
  from: "snmp-scale-v3, net-snmp 5.9.4, tshark on nms eth1"
simulate:
  - caption: "nms knows the user and password, but not r1's engine. It sends a request with no user, no engine ID, boots 0 and time 0."
    send:
      - {from: nms, to: r1, label: "discovery: empty user", pdu: {proto: SNMPv3 GetRequest, msgFlags: "04 (reportable)", User: "(none)", Engine ID: "(none)", Boots/Time: "0 / 0"}}
  - caption: "r1 answers with a Report: the counter usmStatsUnknownEngineIDs, its engine ID, its boots and its time."
    send:
      - {from: r1, to: nms, label: "Report: unknownEngineIDs", color: "#2b8a3e", pdu: {proto: SNMPv3 Report, OID: "1.3.6.1.6.3.15.1.1.4.0", Engine ID: "80:00:1f:88:04:72:31:2d:61:67:65:6e:74", Boots/Time: "2 / 13"}, new: [Engine ID, Boots/Time]}
  - caption: "nms localizes audit's key to that engine ID and sends the real request, signed, with r1's boots and time."
    send:
      - {from: nms, to: r1, label: "GetRequest sysName.0", pdu: {proto: SNMPv3 GetRequest, msgFlags: "05 (auth)", User: audit, Boots/Time: "2 / 13", OID: "1.3.6.1.2.1.1.5.0"}, new: [User]}
  - caption: "r1 checks the signature with its stored localized key and the time window, and answers, signed in turn."
    send:
      - {from: r1, to: nms, label: "Response: r1", color: "#2b8a3e", pdu: {proto: SNMPv3 Response, msgFlags: "01 (auth)", User: audit, Value: r1}}
```

```quiz
question: "An attacker records mon's signed and encrypted request and sends it again to r1 ten minutes later. What happens?"
choices:
  - text: "r1 refuses it: its time is more than 150 seconds from r1's clock"
    correct: true
    why: "The authoritative engine checks boots and time on every authenticated message (RFC 3414 §2.2.3)."
  - text: "r1 answers, because the signature is still valid"
    why: "The signature covers the time fields, and the time window catches the replay."
  - text: "r1 answers, but the attacker can't read the answer"
    why: "It doesn't answer at all: the request fails the timeliness check."
```

## Part 3 — Communities live in VACM too

### The idea

`lab-ro` still sees the whole agent, so all the work above can be bypassed with one word. On net-snmp, a `rocommunity` line can name a view with `-V`, and the community then sees only that. The poller from labs 1 and 2 reads only the interface tables and `sysUpTime`, exactly `monView`, so give `lab-ro` that view.

**Task 3.** On `r1`, limit `lab-ro` to `monView`:

```bash on:r1
sed -i 's/^rocommunity lab-ro 192.168.2.10$/rocommunity lab-ro 192.168.2.10 -V monView/' /etc/snmp/snmpd.conf
snmpd-ctl restart
```

```bash on:nms
snmpget -v2c -c lab-ro 192.168.2.1 IF-MIB::ifName.1 sysUpTime.0 sysContact.0
poll-rate 192.168.2.1 eth1 10 1
```

```show
title: A view limits what a community sees, not who can read it
text: "Watch r1–nms with the SNMP preset while you run the get above: the community and every value still cross the wire as plain text."
live:
  link: r1:eth2
  filter: SNMP
```

### What happened

`ifName` still answers, `sysName` and `sysContact` come back as `No Such Object`, and the poller still works. Behind the scenes net-snmp turned `rocommunity` into VACM entries: a security name for the community, a group for it, and an access rule with the named view (snmpd.conf(5) describes it as shorthand). A community is now just one more principal in VACM, with no protection on the wire. The plan from here is to move every poller to `mon` and then delete the community; lab 4 sends notifications with SNMPv3 too.

```quiz
question: "Which change makes mon's polls safe to send across a network you don't control?"
choices:
  - text: "authPriv: the scoped PDU is encrypted and every message is signed"
    correct: true
    why: "authNoPriv signs but leaves the OIDs and values readable."
  - text: "A smaller view"
    why: "A view limits what mon sees, not what a listener on the path reads."
  - text: "A longer community string"
    why: "A community is sent in clear text, whatever its length."
```

## Verify

```console
labctl check snmp-scale-v3
```

## Implementation notes

<details class="deeper"><summary>Going deeper: net-snmp details, and other vendors</summary>

- `SHA-256` and `AES` are net-snmp's names for usmHMAC192SHA256AuthProtocol and AES-128 in CFB mode. net-snmp also accepts `SHA-512`; `MD5` and `DES` still exist for old devices and shouldn't be used.
- `rouser mon priv -V monView` is net-snmp's shorthand for the `group` and `access` lines of Part 1. The long form shows what VACM really holds.
- On Nokia SR Linux (release 25.7), the agent runs per network instance under `system snmp`, and supports SNMPv2c and SNMPv3. An SNMPv3 user is a `security-entry` inside an `access-group`, which also sets the security level (`no-auth-no-priv` or `auth-priv`); the authentication protocols include HMAC-SHA-256 and up to HMAC-SHA-512, and privacy includes CFB128-AES-128 (the AES of this lab) and AES-192 and AES-256, with some combinations not allowed ([SR Linux 25.7: SNMP](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/snmp.html)).

</details>

## Security lens

- A monitoring user with `authNoPriv` lets anyone on the path read every counter it polls. Choose the level by what the view shows, not by habit.
- Views are least privilege for SNMP: a user that can read the whole tree can map the network (routes, neighbors, Address Resolution Protocol (ARP) tables). Give each team only its subtrees.
- The localized keys in `/var/lib/net-snmp/snmpd.conf` are as good as passwords on that router. Keep the file readable by root only (`ls -l` it), and rotate users when a router leaves the network.
- Leaving any community, even view-limited, keeps a clear-text credential alive. Remove it once nothing uses it; check with a capture that no SNMPv2c traffic is left.

## Further consideration

1. Your audit team asks for `authPriv` "to be safe". What does it cost them and the routers, and what would they gain for the `system` group?
2. An attacker can't read authPriv traffic, but can see who polls which router how often, from the packet sizes and timing. What could that tell them?

## Reference

- [RFC 3411](https://www.rfc-editor.org/rfc/rfc3411): engines, security models and access control models (Concepts)
- [RFC 3414 §2.2, §2.2.3, §2.6, §4](https://www.rfc-editor.org/rfc/rfc3414): snmpEngineBoots and snmpEngineTime, the 150-second window, key localization, discovery (Concepts, Part 2)
- [RFC 3415 §2, §3.2](https://www.rfc-editor.org/rfc/rfc3415): groups, security levels, views, isAccessAllowed (Concepts, Parts 1–3)
- [RFC 3416 §4.2.1](https://www.rfc-editor.org/rfc/rfc3416#section-4.2.1): noSuchObject in a response (Part 1)
- [RFC 7860 §4](https://www.rfc-editor.org/rfc/rfc7860#section-4): HMAC-SHA-2 authentication for USM (Concepts)
- [RFC 3826](https://www.rfc-editor.org/rfc/rfc3826): AES-128 CFB privacy for USM (Concepts)
- [net-snmp snmpd.conf(5)](http://www.net-snmp.org/docs/man/snmpd.conf.html): `createUser`, `group`, `view`, `access`, `rocommunity -V`, `engineID` (Parts 1–3)
