# From business flows to a rule base

A firewall policy is not a list of ports someone remembered. It is a written answer to one question:
which conversations does the business need, and which must never happen? This lesson follows that
answer from a list of business flows, through zones and a zone-pair matrix, to a rule base that is
ordered, built from objects and documented. Then it turns to what happens next, years later: the rule
base rots, and someone has to review it. It closes with what changes for IPv6.

`firewall-primer` set out what a firewall decides and the words vendors use. The `policy` series
(`firewall-policy-zones` to `firewall-policy-ipv6`) builds everything here on one firewall.

## The process at a glance

```mermaid
flowchart LR
  F["flow inventory<br/>who needs what, why, owner"] --> Z["zones<br/>groups of equal trust"]
  Z --> M["zone-pair matrix<br/>deny in every cell nobody asked for"]
  M --> R["rule base<br/>objects, order, comments"]
  R --> T["test<br/>every allowed and forbidden flow"]
  T --> V["review<br/>regularly, with hit counts and owners"]
  V -->|changes| F
```

Each step produces something a reviewer can read: a list, a table, a file, a test result, a record.
That is the point. A policy nobody can read can't be checked, and a policy that isn't checked drifts
away from what the business needs.

## The flow inventory

A **flow** is one kind of conversation: a source, a destination, a service (protocol and port),
and the direction in which the conversation starts. A **flow inventory** lists every flow the business
needs, with the reason and an **owner**, the person or team who can say whether it is still needed.
It also lists flows that must *not* happen, so they can be tested too. Here are a few lines of the one
the `policy` series uses:

| Id | From | To | Service | Expect | Why | Owner |
|---|---|---|---|---|---|---|
| `R01` | internet | web server (DMZ) | TCP 80 | allow | public web site | web team |
| `R05` | staff | app server | TCP 443 | allow | staff use the business app | app team |
| `R09` | web server | app server | TCP 443 | allow | the web site calls the app | app team |
| `D07` | web server | staff | TCP 22 | deny | a broken-into DMZ server must not reach staff | security |
| `D08` | log server | internet | TCP 443 | deny | the management zone talks to nobody outside | ops |

Where do the lines come from? From the people who run the services, from the old firewall's logs if
there is one, and from what is listening on each server. Three habits make the list useful. Write
the service, not "the app": Transmission Control Protocol (TCP) port 443, User Datagram Protocol
(UDP) port 53. Write who starts it: replies need no line of their own on a stateful firewall. And
write the forbidden flows that matter most, the ones an attacker would want, because a test that only
proves allowed flows work never notices an open door.

## Zones and trust

A **zone** is a group of networks whose machines get the same trust and need roughly the same flows.
Common zones are the internet (outside), a demilitarized zone (DMZ) for servers the internet reaches,
staff, guests, internal servers and management. You find them by grouping the inventory: machines that
appear in the same rows, in the same role, belong together.

Zones follow **trust**: how bad would it be if a machine in the zone were broken into, and how likely
is it? Guests' phones are not managed by the company; staff laptops are, but people click on email;
servers hold the data; the management zone holds the keys to everything else. The internet is
untrusted by definition. Two rules of thumb follow. A zone is only as trustworthy as its weakest
machine, so don't mix guests and staff. And the zones that hold the most valuable things should be
reachable by the fewest others: the management zone may reach into every zone to administer it, and
no other zone may reach into it.

## The zone-pair matrix

A **zone pair** is one direction between two zones. The **zone-pair matrix** has a row for each
source zone and a column for each destination zone. Each cell lists the flows that pair may start, or
says **deny**. With six zones there are 30 pairs, and in a good design most of them say deny.

| from \ to | outside | DMZ | staff | guest | servers | mgmt |
|---|---|---|---|---|---|---|
| **outside** | - | web: TCP 80, 443; UDP 53 | deny | deny | deny | deny |
| **DMZ** | deny | - | deny | deny | app: TCP 443 | deny |
| **staff** | TCP 443, ping | deny | - | deny | app: TCP 443 | deny |
| **guest** | TCP 80, 443 | deny | deny | - | deny | deny |
| **servers** | TCP 443 | deny | deny | deny | - | deny |
| **mgmt** | deny | admin: TCP 22 | deny | deny | admin: TCP 22 | - |

The matrix is the policy in one picture. A reviewer can see at a glance that the DMZ, the zone
most likely to be broken into from the internet, reaches only one thing; that guests reach only the
internet; that nothing reaches the management zone. Writing "deny" in a cell is a decision, not a
gap: it says the pair was considered.

```show
title: From an inventory to a matrix
text: Step through three inventory lines becoming cells of the matrix, and one cell nobody asked for.
simplifies: Three flows and one firewall; a real inventory has dozens of lines and the matrix is filled the same way.
stage:
  nodes:
    staff: {at: [40, 60], label: "staff zone", kind: host}
    dmz: {at: [40, 220], label: "DMZ: web", kind: server}
    fw: {at: [250, 140], label: firewall}
    app: {at: [460, 60], label: "servers: app", kind: server}
    gst: {at: [460, 220], label: "guest zone", kind: host}
  links:
    - staff-fw
    - dmz-fw
    - fw-app
    - fw-gst
tables:
  "matrix (part)":
    columns: [pair, cell]
    rows:
      - ["staff → servers", "?"]
      - ["DMZ → servers", "?"]
      - ["DMZ → staff", "?"]
      - ["guest → servers", "?"]
simulate:
  - caption: "R05: staff use the business app on TCP 443. The staff → servers cell gets that one service."
    send:
      - {path: [staff, fw, app], label: "R05 :443", color: "#2b8a3e"}
    tables: {"matrix (part)": {set: [["staff → servers", "app: TCP 443"]]}}
  - caption: "R09: the web site calls the app on TCP 443. The DMZ → servers cell gets the same service, from the web server only."
    send:
      - {path: [dmz, fw, app], label: "R09 :443", color: "#2b8a3e"}
    tables: {"matrix (part)": {set: [["DMZ → servers", "app: TCP 443 from web"]]}}
  - caption: "D07: a broken-into web server must not reach staff. The cell says deny, and the line becomes a test."
    send:
      - {from: dmz, to: fw, label: "D07 :22", color: "#c92a2a", drop: "deny"}
    tables: {"matrix (part)": {set: [["DMZ → staff", "deny (tested by D07)"]]}}
  - caption: "No line asks for guest → servers. The cell says deny like every cell nobody asked for: default deny."
    send:
      - {from: gst, to: fw, label: "guest → app", color: "#c92a2a", drop: "deny"}
    tables: {"matrix (part)": {set: [["guest → servers", "deny"]]}}
```

## What the controls ask for

Security frameworks state the same design as requirements. National Institute of Standards and
Technology (NIST) Special Publication (SP) 800-53 Rev. 5 is the catalogue of security controls used by
United States federal systems and widely outside them. Three of its controls are this lesson:

- **SC-7, Boundary Protection.** Monitor and control communications at the external managed
  interfaces and at key internal ones; put publicly accessible components in their own subnetworks,
  separated from internal networks; and connect to external networks only through managed boundary
  devices. In plain words: firewalls at the edge *and inside*, and a DMZ.
- **SC-7(5), Deny by Default — Allow by Exception.** Deny network traffic by default and allow it by
  exception. Every "deny" cell of the matrix.
- **AC-4, Information Flow Enforcement.** Enforce approved authorizations for controlling the flow
  of information within the system and between connected systems. The inventory is the list of
  approved authorizations, and the rule base enforces it.

The Firewall Security Requirements Guide (SRG), which the US Defense Information Systems Agency
publishes for any firewall product, restates them as checkable requirements. V-206694 says the
firewall must deny traffic by default and allow it by exception; V-206703 and V-206704 ask for
ingress filters on traffic coming in through any external interface and egress filters on traffic
leaving through any internal one; V-206714 asks for a log record when packets are sent between zones
that may not communicate. NIST SP 800-41 Rev. 1 §4 says the same in prose: block all traffic in and
out that the policy doesn't expressly permit.

## From matrix to rule base

The matrix says *what*; the rule base says it to the firewall. Four things make the difference
between a rule base that can be maintained and one that can't.

### Order

Most firewalls read rules from the top and stop at the first one that matches; NIST SP 800-41 Rev. 1
§5.2.2 notes this and asks for rules as specific as possible. So order is part of the meaning: a
broad accept placed early silently overrides every narrower rule after it. Two habits keep order
safe. Give each zone pair its own section (in nftables, its own chain, chosen by a map of zone pairs),
so a rule can only affect the pair it is written for. And put nothing broad above the zone sections.
`firewall-policy-order` replays a change that broke this.

### Objects

An **object** is a name for an address, a range, a port, or a combination: `app_servers`,
`web_services`, `admin_access`. Rules use the names. Adding a server is then one edit in one object,
not one edit in every rule that mentions the server, and a reviewer reads "staff reach the app
servers on 443" instead of decoding numbers. Name objects after what they are for, and share an
object between rules only when the things it serves must really change together.

### Comments, owners and expiry

Every rule should say why it exists. NIST SP 800-41 Rev. 1 §5.2.2 asks for a comment on every rule.
A useful comment holds three things: the flow it serves (its id in the inventory), the **owner** who
can say whether it is still needed, and, for a temporary rule, an **expiry** date. The owner is what
makes a later review possible: without one, a rule that might be needed can't be removed, so it
stays forever.

### Change control

A change to the policy is a request (who needs what, why, until when), an approval, the change made
in the policy file (not typed live on the firewall), a test, and a record. A rule typed live in a
hurry is the classic way a rule base goes wrong: it lands at the top, it is broader than the request,
and it has no comment. NIST SP 800-41 Rev. 1 §5.5 asks for every change to be reviewed, with who
made it and why.

## Why rule bases rot

A rule base starts clean and gets worse with every year. Projects end and their rules stay; people
leave and their rules lose their owners; a migration copies an old firewall's rules next to the new
ones; an emergency change is never cleaned up. NIST SP 800-41 Rev. 1 §5.5 notes that rule sets grow
more complicated over time, and asks for reviews often and at regular intervals, not only when an
audit or an incident forces one.

A **review** reads every rule and sorts what is wrong into five kinds:

| Finding | What it is | Example |
|---|---|---|
| **shadowed** | a rule above matches everything this one would, with a different verdict, so this one never applies | a "block the partner range on 443" drop below an "allow 443" accept |
| **redundant** | a rule above matches everything this one would, with the same verdict | "allow guests 443" below "allow guests 80 and 443" |
| **stale** | the thing it was for is gone: a decommissioned server, an ended contract, an owner who left | database traffic to a server that was switched off last year |
| **too broad** | it allows more than the flow needs | every port to the internet, a whole network where one host was meant |
| **undocumented** | no comment, no owner, no ticket | "allow TCP 8080 to web", and nobody knows why |

Each finding gets an **action**, remove, keep or change, agreed with the owner, and goes in a
**review record**. The record is what the next review starts from.

```show
title: A shadowed rule
text: Step through two packets meeting a chain where a broad rule sits above a narrow one.
simplifies: One chain of three rules; a real rule base hides the same pattern among hundreds.
stage:
  nodes:
    partner: {at: [40, 60], label: "partner host", kind: host}
    other: {at: [40, 220], label: "other host", kind: host}
    fw: {at: [250, 140], label: firewall}
    web: {at: [460, 140], label: "web server", kind: server}
  links:
    - partner-fw
    - other-fw
    - fw-web
tables:
  "chain outside_to_dmz":
    columns: ["#", rule, hits]
    rows:
      - ["1", "web: TCP 80, 443 accept", "0"]
      - ["2", "partner range, TCP 443 drop", "0"]
      - ["3", "deny", "0"]
simulate:
  - caption: Any host opens the web site on TCP 443. Rule 1 matches and accepts.
    send:
      - {path: [other, fw, web], label: ":443", color: "#2b8a3e"}
    tables: {"chain outside_to_dmz": {set: [["1", "web: TCP 80, 443 accept", "1"]]}}
  - caption: A host in the partner range, which rule 2 is meant to block, opens the same port. Rule 1 matches first and accepts. Rule 2 is never read.
    send:
      - {path: [partner, fw, web], label: ":443", color: "#c92a2a"}
    tables: {"chain outside_to_dmz": {set: [["1", "web: TCP 80, 443 accept", "2"]]}}
  - caption: After a month rule 2 still has zero hits. Its owner thinks the partner is blocked; it isn't. A review marks it shadowed and asks the owner whether the block is still needed at all.
    tables: {"chain outside_to_dmz": {set: [["2", "partner range, TCP 443 drop (shadowed)", "0"]]}}
```

## Hit counts and their limits

Most firewalls count how many times each rule matched: the **hit count**. It is the review's best
evidence and easy to misread. A large count proves a rule is used. A count of zero proves much less:

- **The counter was reset.** Many firewalls reset counters when the rules are reloaded or the device
  restarts. A rule loaded yesterday has had one day to count.
- **The period was too short.** A rule for a job that runs once a year has zero hits for eleven
  months. Its comment should say so.
- **Something above took the traffic.** A broad accept earlier in the list matches first, so the
  narrow rule a flow *should* use counts nothing, even though the flow works every day. Remove the
  broad rule and the zero turns into thousands.

So a zero is a question for the owner, not a verdict. Save the counters before any change that resets
them, look at a long enough period, and read zeros in the light of the rules above them.
`firewall-policy-review` has all three cases.

```show
title: A month of hit counts
text: Step through a month on a chain where a broad rule sits above the zone rules.
simplifies: Three rules and round numbers; the review lab's month has 43 rules.
stage:
  nodes:
    staff: {at: [40, 140], label: staff, kind: host}
    fw: {at: [250, 140], label: firewall}
    app: {at: [460, 60], label: "app server", kind: server}
    vault: {at: [460, 220], label: "records vault", kind: server}
  links:
    - staff-fw
    - fw-app
    - fw-vault
tables:
  "hit counts":
    columns: [rule, hits]
    rows:
      - ["broad: any port to servers (old ticket)", "0"]
      - ["staff → app TCP 443", "0"]
      - ["yearly archive sync (1 January)", "0"]
simulate:
  - caption: Staff use the app all month. The broad rule above matches first and counts every connection.
    send:
      - {path: [staff, fw, app], label: ":443", color: "#e8590c"}
    tables: {"hit counts": {set: [["broad: any port to servers (old ticket)", "23050"]]}}
  - caption: The month ends. The staff rule shows zero, though the flow is needed. The yearly sync shows zero too, and must stay.
    tables: {"hit counts": {set: [["yearly archive sync (1 January)", "0 (runs once a year)"]]}}
  - caption: The broad rule is removed. The same traffic now reaches the staff rule, which starts counting.
    send:
      - {path: [staff, fw, app], label: ":443", color: "#2b8a3e"}
    tables: {"hit counts": {del: ["broad: any port to servers (old ticket)"], set: [["staff → app TCP 443", "counting"]]}}
```

## IPv6 policy

Everything above applies to IPv6, and NIST SP 800-41 Rev. 1 §4.1.2 asks for exactly that: the same
rules, deny by default included, for both IP versions. Four things are different in practice.

**The policy must cover both versions.** A dual-stack network has two ways in. A policy written for
IPv4 only leaves IPv6 open, or, as often, closed by a blanket rule nobody remembers. Test every flow
over both versions.

**No address translation to hide behind.** IPv6 networks normally use global addresses, so inside
machines are directly addressable from outside unless the policy denies it. That was never really
the job of Network Address Translation (NAT): SP 800-41 Rev. 1 §3.2 says not to count on NAT for
firewall protection. The zone policy is the protection, in both versions.

**ICMPv6 must partly pass.** IPv6 relies on Internet Control Message Protocol for IPv6 (ICMPv6)
more than IPv4 relies on ICMP. Routers don't fragment IPv6 packets, so a sender learns the path's
largest packet size from **Packet Too Big** messages; drop them and large packets vanish. Request for
Comments (RFC) 4890 lists what a firewall must not drop. In transit (§4.3.1): Destination
Unreachable, Packet Too Big, Time Exceeded code 0, Parameter Problem codes 1 and 2, and echo request
and reply. To the firewall itself (§4.4.1) it adds Neighbor Discovery (router and neighbor
solicitations and advertisements), without which the firewall can't reach its own neighbours.

**Extension headers.** An IPv6 packet can carry extension headers between the IPv6 header and the
transport header. The **type 0 routing header** (RH0) let a packet bounce between two routers many
times, which turned a small stream into a large one along the whole path; RFC 5095 deprecated it, and
says firewalls must be able to drop type 0 *without* dropping other routing header types. RFC 7045
asks forwarding nodes to pass extension headers by default and to drop a standard one only by a
configurable policy. RFC 9098 looks at why packets with extension headers are so often dropped on the
internet, and what that costs. The Firewall SRG's V-223012 asks the firewall to inspect IPv6 traffic
for unknown or out-of-order extension headers. In practice: drop RH0 by type, early in the rule base,
and don't drop extension headers wholesale.

```show
title: An RH0 packet at the firewall
text: Step through a plain IPv6 packet and one with a type 0 routing header.
simplifies: One firewall rule stands for the whole IPv6 policy; the routing header is shown as a label.
stage:
  nodes:
    out: {at: [40, 140], label: internet host, kind: host}
    fw: {at: [250, 140], label: firewall}
    web: {at: [460, 140], label: "web server (DMZ)", kind: server}
  links:
    - out-fw
    - fw-web
start:
  ports:
    fw:out: {text: "rt type 0 drop", tone: ok}
simulate:
  - caption: A plain IPv6 SYN to the web server on TCP 80 passes the routing-header rule and the zone policy accepts it.
    send:
      - {path: [out, fw, web], label: "IPv6 SYN :80", color: "#2b8a3e"}
  - caption: The same SYN carrying a type 0 routing header is dropped by type, before any accept is read. A routing header of another type would pass.
    send:
      - {from: out, to: fw, label: "IPv6 + RH0 + SYN", color: "#c92a2a", drop: "RH0"}
```

## What goes wrong

- **A matrix nobody wrote down.** The rules become the only description of the policy, and nobody
  can tell a mistake from an intention.
- **Testing only what should work.** The forbidden flows are where the holes are.
- **Live changes.** A rule typed on the firewall in a hurry: at the top, too broad, no comment.
- **Removing every zero-hit rule.** Some are needed yearly; some count zero because a broad rule sits
  above them.
- **IPv4 only, or "no ICMPv6".** Either leaves IPv6 open or breaks it.

## Check your understanding

1. The guest zone and the staff zone both need the internet on TCP 443 and nothing else. Why keep
   them as two zones anyway?
2. A rule "allow staff to 192.168.5.0/24 on any port" has 85,000 hits a month. Is it safe to keep?
   What would you ask, and what would you change?
3. A rule has zero hits after a reload last week. List three reasons it might still be needed.

```quiz
question: "A drop rule for one partner network sits below an accept for the same port from anywhere. What is it?"
choices:
  - text: "Shadowed: the accept above matches everything it would, with a different verdict, so it never applies"
    correct: true
    why: "Its owner thinks the partner is blocked; the rule above lets them in."
  - text: "Redundant: it does what the accept above does"
    why: "Redundant rules have the same verdict as the rule that covers them; this one has the opposite."
  - text: "Stale: it has zero hits"
    why: "Zero hits is the symptom; the cause is the rule above."
```

```quiz
question: "Which ICMPv6 message, if dropped, makes large IPv6 packets vanish across a link with a smaller MTU (maximum transmission unit)?"
choices:
  - text: "Packet Too Big (type 2)"
    correct: true
    why: "IPv6 routers don't fragment; the sender learns the path MTU only from Packet Too Big."
  - text: "Echo Request (type 128)"
    why: "Ping is useful for testing but not needed for large packets to get through."
  - text: "Router Advertisement (type 134)"
    why: "That configures hosts on a link; it doesn't cross the firewall in transit."
```

## Where you'll see this

- `firewall-policy-zones`: a flow inventory, a six-zone matrix and one chain per zone pair.
- `firewall-policy-objects`: objects, and one file loaded as one transaction.
- `firewall-policy-order`: a live change in the wrong place, and logged denies.
- `firewall-policy-review`: an inherited 43-rule base, its hit counts, and a review record.
- `firewall-policy-ipv6`: the same policy for IPv6, ICMPv6 per RFC 4890, and RH0.

## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) (release 5.2.0, [OSCAL catalog](https://raw.githubusercontent.com/usnistgov/oscal-content/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json)): SC-7 Boundary Protection, SC-7(5) Deny by Default — Allow by Exception, AC-4 Information Flow Enforcement
- [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy](https://csrc.nist.gov/pubs/sp/800/41/r1/final): §3.2 NAT, §4 deny by default, §4.1.2 IPv6, §5.2.2 rule sets and comments, §5.5 reviews and changes
- Firewall Security Requirements Guide V3R4: [V-206694](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206694) (deny by default), [V-206703](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206703) (ingress filters), [V-206704](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206704) (egress filters), [V-206714](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206714) (log traffic between zones not authorized to communicate), [V-223012](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223012) (IPv6 extension headers)
- [RFC 4890](https://www.rfc-editor.org/rfc/rfc4890), Recommendations for Filtering ICMPv6 Messages in Firewalls: §4.3.1, §4.4.1
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095), Deprecation of Type 0 Routing Headers in IPv6
- [RFC 7045](https://www.rfc-editor.org/rfc/rfc7045), Transmission and Processing of IPv6 Extension Headers: §2.1
- [RFC 9098](https://www.rfc-editor.org/rfc/rfc9098), Operational Implications of IPv6 Packets with Extension Headers
