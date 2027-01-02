# From business flows to a rule base

## Introduction

**What a policy is, and the problem it solves.** A firewall policy is not a list of ports someone remembered. It is a written answer to one question:
which conversations does the business need, and which must never happen? A firewall only does what
its rules say, so a policy nobody wrote down leaves the rules as the only record, and then nobody can
tell a mistake from an intention.

**Where it came from.** `firewall-primer` tells how firewalls began: a gateway that rejects
everything unless someone has chosen to permit it. Choosing is the hard part. Rule bases grew for
years, one project at a time, and in 2004 Avishai Wool measured what that had done to real companies'
firewalls; Part 1 ("What real rule bases looked like") tells what he found. National Institute of Standards and Technology (NIST) Special Publication (SP) 800-41 Rev. 1, the
standard guide, asks for rules as specific as possible with a comment on every one (§5.2.2), and for
regular reviews of the rule set (§5.5).

**Where this lesson fits.** This lesson follows that
answer from a list of business flows, through zones and a zone-pair matrix, to a rule base that is
ordered, built from objects and documented. Then it turns to what happens next, years later: the rule
base rots, and someone has to review it. It closes with what changes for IPv6.

`firewall-primer` set out what a firewall decides and the words vendors use. The `policy` series
(`firewall-policy-zones` to `firewall-policy-ipv6`) builds everything here on one firewall.

## Before you start

- What a firewall decides, what a stateful firewall remembers, and why it denies by default: the module's first lesson covers all three.
- Ports and protocols: what it means that a web server listens on TCP (Transmission Control Protocol) port 443.
- For the last section, that IPv6 exists beside IPv4 on most networks. The lesson explains the IPv6 parts it uses.

## The process at a glance

```play
zoom: next
say: >-
  A firewall policy is not a list of ports someone remembered. It is a written answer to one question: which
  conversations does the business need, and which must never happen? Designing one is a loop of six steps.
  First comes a flow inventory: who needs what, and why, with an owner for every line. Grouping it gives the
  zones: groups of machines that get equal trust. Then the zone-pair matrix, with deny in every cell nobody
  asked for. The matrix becomes the rule base, built from objects, in order, with comments. Then a test of
  every flow, the allowed ones and the forbidden ones. And a review, at regular intervals, with hit counts
  and owners. What the review finds changes the inventory, and the loop starts again. Each step leaves
  something a reviewer can read: a list, a table, a file, a test result, a record. That is the point. A
  policy nobody can read can't be checked, and a policy that isn't checked drifts away from what the
  business needs. This lesson walks the loop, then looks at what happens years later, when the rule base
  rots and someone has to review it. It closes with what changes for IPv6.
mark: ["(none)", ~, [changes, "flow inventorywho needs what, why, owner", "zonesgroups of equal trust",
   "zone-pair matrixdeny in every cell nobody asked for", "rule baseobjects, order, comments",
   "testevery allowed and forbidden flow", "reviewregularly, with hit counts and owners"],
  ["flow inventory", "flow inventorywho needs what, why, owner"],
  ["zones", "zonesgroups of equal trust"],
  ["zone-pair matrix", "zone-pair matrixdeny in every cell nobody asked for"],
  ["rule base", "rule baseobjects, order, comments"],
  ["test", "testevery allowed and forbidden flow"],
  ["review", "reviewregularly, with hit counts and owners"],
  [changes, "flow inventory", "flow inventorywho needs what, why, owner"],
  ["flow inventorywho needs what, why, owner", "zonesgroups of equal trust",
   "zone-pair matrixdeny in every cell nobody asked for", "rule baseobjects, order, comments",
   "testevery allowed and forbidden flow", "reviewregularly, with hit counts and owners"],
  ~, "(none)", ~, ~, ~]
```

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

Two words in the diagram come up again later. An **object** is a named address or service that rules
use instead of numbers ("From matrix to rule base"). A **hit count** is how many times a rule has
matched ("Hit counts and their limits").

### What real rule bases looked like

Picture a company firewall that has been running for years. Every project added a few rules, every
new network another interface, and nobody is sure which old rules still matter. Experts on firewall
mailing lists said corporate firewalls were badly configured, but nobody could measure it: companies
guard their rule sets closely.

Avishai Wool of Tel Aviv University could, because he audited real companies' rule sets for Check
Point FireWall-1, a common commercial firewall, with an analysis tool he had built. In 2004 he
published what he found, counting twelve kinds of error against accepted practice, such as allowing
any service in from outside, or managing the firewall over unencrypted protocols like Telnet.

He
called the results dismal. Nine of the twelve errors were in more than half the rule sets, and
almost 80 percent of the firewalls allowed both any service inbound and insecure access to the
firewall itself.

He also measured each rule set's **complexity**, RC: its rules, plus its network objects, plus the
number of paths between pairs of the firewall's interfaces. The average was 1,121 and the highest
8,521. The only well-configured firewalls, with three errors or fewer, all had an RC under 100, and
errors grew roughly as ln(RC) + 1.5. A small rule set could still be bad, and the sample came from
companies that paid for an audit, so it may lean toward bad ones.

```play
show: next
say: >-
  Picture a company firewall that has been running for years. Every project added a few rules, every new
  network another interface, and nobody is sure which old rules still matter. Experts said corporate
  firewalls were badly configured, but nobody could measure it, because companies guard their rule sets
  closely. Avishai Wool, of Tel Aviv University, could, because he audited real companies' rule sets for
  Check Point FireWall-1 with an analysis tool he had built. In 2004 he published what he found, counting
  twelve kinds of error against accepted practice, such as allowing any service in from outside. He called
  the results dismal: nine of the twelve errors were in more than half the rule sets. Almost 80 percent of
  the firewalls allowed both any service inbound and insecure access to the firewall itself. He also
  measured how complex each rule set was: its rules, plus its network objects, plus the paths between pairs
  of the firewall's interfaces. The average came to 1,121, and the highest to 8,521. The only
  well-configured firewalls, with three errors or fewer, all had a complexity under 100. And the errors grew
  with complexity, roughly as its natural logarithm, plus one and a half. A small rule set could still be
  bad, and the sample came from companies that paid for an audit, so it may lean toward bad ones.
card: [{still: 0}, ~, ~, ~, 1, ~, ~, 2, ~, 3, ~, ~]
mark: ["(none)", ~, ~, ~, "(none)", [errors in over half the sets, 9 of the 12],
  [Any inbound + insecure access, almost 80% of firewalls], ["rule complexity, RC", rules + objects + paths],
  [average RC, "1,121", highest RC, "8,521"], [sets with 3 errors or fewer, all had RC under 100],
  [predicted errors, about ln(RC) + 1.5], "(none)"]
```

```show
title: Twelve errors in real rule bases
text: "Step through what Avishai Wool found in companies' Check Point FireWall-1 rule sets (A Quantitative Study of Firewall Configuration Errors, IEEE Computer, June 2004)."
simplifies: Seven of the study's figures, and three firewalls stand for the audited rule sets; the per-error chart, the operating-system and version comparisons and the scatter plot are left out.
stage:
  nodes:
    tool: {at: [60, 140], kind: server, label: "Wool's analysis tool"}
    fw1: {at: [400, 40], icon: "🧱", label: company firewall}
    fw2: {at: [400, 140], icon: "🧱", label: company firewall}
    fw3: {at: [400, 240], icon: "🧱", label: company firewall}
  links:
    - tool-fw1
    - tool-fw2
    - tool-fw3
tables:
  "Wool, 2004: rule sets audited":
    columns: [finding, value]
    rows:
      - [errors in over half the sets, "?"]
      - [Any inbound + insecure access, "?"]
      - ["rule complexity, RC", "?"]
      - [average RC, "?"]
      - [highest RC, "?"]
      - [sets with 3 errors or fewer, "?"]
      - [predicted errors, "?"]
simulate:
  - caption: Twelve kinds of error were counted. Nine of them were in more than half the rule sets, and almost 80 percent of firewalls had both of two gross ones (Wool, 2004).
    send:
      - {from: fw1, to: tool, label: rule set}
      - {from: fw2, to: tool, label: rule set}
      - {from: fw3, to: tool, label: rule set}
    ports: {fw1:tool: {text: errors, tone: bad}, fw2:tool: {text: errors, tone: bad}, fw3:tool: {text: errors, tone: bad}}
    tables: {"Wool, 2004: rule sets audited": {set: [[errors in over half the sets, 9 of the 12], [Any inbound + insecure access, almost 80% of firewalls]]}}
  - caption: Complexity, RC, adds the rules, the network objects and the paths between pairs of interfaces. It ranged up to 8,521 (Wool, 2004).
    ports: {fw1:tool: {text: "RC 8,521", tone: bad}}
    tables: {"Wool, 2004: rule sets audited": {set: [["rule complexity, RC", rules + objects + paths], [average RC, "1,121"], [highest RC, "8,521"]]}}
  - caption: Every firewall with three errors or fewer had an RC under 100, and errors grew with the logarithm of RC. In the end, small rule bases were the only good ones (Wool, 2004).
    ports: {fw3:tool: {text: RC under 100, tone: ok}}
    tables: {"Wool, 2004: rule sets audited": {set: [[sets with 3 errors or fewer, all had RC under 100], [predicted errors, about ln(RC) + 1.5]]}}
```

His conclusion was that, for well-configured firewalls, **small is beautiful: keep the rule base's
complexity down, and rather than connect yet another subnet to the main firewall, give it a
dedicated firewall of its own**. This lesson's loop is built for the same end. Every rule traces back
to a flow someone still needs, and the review takes out the rules that don't. A follow-up study in
2009, much larger and covering two vendors, found firewalls still poorly configured and complexity
still going with errors.

```play
zoom: next
say: >-
  Every rule, object and interface you add makes the rule base more complex, and the more complex rule
  bases had more errors. So Wool's conclusion was that, for well-configured firewalls, small is beautiful.
  Rather than connect yet another subnet to the main firewall, give that subnet a dedicated firewall of its
  own. This lesson's loop is built for the same end. Every rule traces back to a flow someone still needs,
  and the review takes out the rules that don't. A much larger follow-up study in 2009, covering two
  vendors, found firewalls still poorly configured, and complexity still going with errors.
mark: [["more rules, objects, interfaces", higher complexity, more errors],
  "small is beautiful: a new subnet gets its own firewall", ~,
  ["every rule traced to a flow with an owner", the review takes out the rest], ~,
  [higher complexity, more errors]]
```

```mermaid
flowchart LR
  G["more rules, objects, interfaces"] --> C["higher complexity"]
  C --> E["more errors"]
  S["small is beautiful: a new subnet gets its own firewall"]
  F["every rule traced to a flow with an owner"] --> R["the review takes out the rest"]
```

## The flow inventory

A **flow** is one kind of conversation: a source, a destination, a service (protocol and port),
and the direction in which the conversation starts. A **flow inventory** lists every flow the business
needs, with the reason and an **owner**, the person or team who can say whether it is still needed.
It also lists flows that must *not* happen, so they can be tested too.

Here are a few lines of the one the `policy` series uses. The DMZ in it is the demilitarized zone, the network for the servers
the internet reaches; the next section explains zones:

```play
zoom: next
say: >-
  The first step is a list of conversations. A flow is one kind of conversation: a source, a destination, a
  service, meaning the protocol and the port, and the direction in which the conversation starts. A flow
  inventory lists every flow the business needs, with the reason, and an owner: the person or team who can
  say whether it is still needed. Here are five lines of the one the policy series uses. R01: the internet
  reaches the web server in the DMZ on TCP port 80, for the public web site, and the web team owns it. R05:
  staff use the business app on TCP 443. R09: the web site calls the same app server. Both of those belong
  to the app team. The inventory also lists flows that must not happen, so they can be tested too. D07: a
  web server in the DMZ that has been broken into must not reach staff on TCP port 22. D08: the log server
  must not reach the internet, because the management zone talks to nobody outside.
mark: ["(none)", [From, To, Service], [Why, Owner], [R01, R05, R09, D07, D08],
  [R01, "web server (DMZ)", "TCP 80", public web site, web team],
  [R05, staff use the business app],
  [R09, the web site calls the app], [R05, R09, app team], [D07, D08, deny],
  [D07, a broken-into DMZ server must not reach staff, "TCP 22"],
  [D08, the management zone talks to nobody outside]]
```

| Id | From | To | Service | Expect | Why | Owner |
|---|---|---|---|---|---|---|
| `R01` | internet | web server (DMZ) | TCP 80 | allow | public web site | web team |
| `R05` | staff | app server | TCP 443 | allow | staff use the business app | app team |
| `R09` | web server | app server | TCP 443 | allow | the web site calls the app | app team |
| `D07` | web server | staff | TCP 22 | deny | a broken-into DMZ server must not reach staff | security |
| `D08` | log server | internet | TCP 443 | deny | the management zone talks to nobody outside | ops |

```play
zoom: same
say: >-
  Where do the lines come from? From the people who run the services, from the old firewall's logs if there
  is one, and from what is listening on each server. Three habits make the list useful. First, write the
  service, not "the app": TCP port 443, or UDP port 53. Second, write who starts the conversation. On a
  stateful firewall, the replies need no line of their own. Third, write the forbidden flows that matter
  most, the ones an attacker would want. A test that only proves the allowed flows work never notices an
  open door.
mark: ["(none)", ~, ~, [Service, "TCP 443"], From, ~, [D07, D08], ~]
```

Where do the lines come from? From the people who run the services, from the old firewall's logs if
there is one, and from what is listening on each server. Three habits make the list useful:

- **Write the service, not "the app":** TCP port 443, or User Datagram Protocol (UDP) port 53.
- **Write who starts it.** Replies need no line of their own on a stateful firewall.
- **Write the forbidden flows that matter most,** the ones an attacker would want. A test that only
  proves allowed flows work never notices an open door.

```show
title: Five lines of a flow inventory
text: Step through the lines the policy series uses, the flows the business needs and the ones that must never happen.
simplifies: "Five lines of the inventory, without the Why column; the full list is in the policy series."
scene:
  type: table
  from: "the flow inventory the policy series uses, as in this section's table"
tables:
  "flow inventory":
    columns: [id, from, to, service, expect, owner]
    rows: []
simulate:
  - caption: "R01: the internet reaches the web server in the DMZ on TCP 80, for the public web site. The web team owns it and can say if it is still needed."
    tables: {"flow inventory": {set: [[R01, internet, "web server (DMZ)", "TCP 80", allow, web team]]}}
    mark: {"flow inventory": {R01: ok}}
  - caption: "R05 and R09: staff use the business app, and the web site calls it, both on TCP 443. Each line names who starts the conversation; the replies need no line."
    tables: {"flow inventory": {set: [[R05, staff, app server, "TCP 443", allow, app team], [R09, web server, app server, "TCP 443", allow, app team]]}}
    mark: {"flow inventory": {R05: ok, R09: ok}}
  - caption: "D07: a broken-into DMZ web server must not reach staff on TCP 22. Forbidden flows go in the list so they can be tested too."
    tables: {"flow inventory": {set: [[D07, web server, staff, "TCP 22", deny, security]]}}
    mark: {"flow inventory": {D07: bad}}
  - caption: "D08: the log server must not reach the internet on TCP 443, because the management zone talks to nobody outside."
    tables: {"flow inventory": {set: [[D08, log server, internet, "TCP 443", deny, ops]]}}
    mark: {"flow inventory": {D08: bad}}
  - caption: "Every line has a service, a direction and an owner, and the list ends with both kinds: a test of the allowed lines alone would never notice an open door."
    mark: {"flow inventory": {R01: info, R05: info, R09: info, D07: info, D08: info}}
```

## Zones and trust

A **zone** is a group of networks whose machines get the same trust and need roughly the same flows.
Common zones are the internet (outside), a demilitarized zone (DMZ) for servers the internet reaches,
staff, guests, internal servers and management. You find them by grouping the inventory: machines that
appear in the same rows, in the same role, belong together.

Zones follow **trust**: how bad would it be if a machine in the zone were broken into, and how likely
is it? Guests' phones are not managed by the company; staff laptops are, but people click on email;
servers hold the data; the management zone holds the keys to everything else. The internet is
untrusted by definition.

Two rules of thumb follow. A zone is only as trustworthy as its weakest
machine, so don't mix guests and staff. And the zones that hold the most valuable things should be
reachable by the fewest others: the management zone may reach into every zone to administer it, and
no other zone may reach into it.

```play
zoom: next
say: >-
  The second step groups the inventory into zones. A zone is a group of networks whose machines get the same
  trust and need roughly the same flows. Common zones are the internet, called outside; a demilitarized zone,
  or DMZ, for the servers the internet reaches; staff; guests; internal servers; and management. You find
  them by grouping the inventory: machines that appear in the same rows, in the same role, belong together.
  Zones follow trust. How bad would it be if a machine in the zone were broken into, and how likely is it?
  The internet is untrusted by definition. The DMZ is the zone most likely to be broken into from the
  internet. Guests' phones are not managed by the company. Staff laptops are, but people click on email.
  Servers hold the data. And the management zone holds the keys to everything else. Two rules of thumb
  follow. A zone is only as trustworthy as its weakest machine, so don't mix guests and staff. And the zones
  that hold the most valuable things should be reachable by the fewest others. The management zone may reach
  into every zone to administer it, and no other zone may reach into it.
mark: ["(none)", ~, [outside, DMZ, staff, guest, servers, mgmt], ~, Trust, ~,
  untrusted by definition, most likely to be broken into from the internet, not managed by the company,
  "managed, but people click on email", hold the data, holds the keys to everything else, "(none)",
  [guest, staff], [servers, mgmt], mgmt]
```

The six zones this lesson uses, and what limits the trust in each:

| Zone | What is in it | Trust |
|---|---|---|
| outside | the internet | untrusted by definition |
| DMZ | servers the internet reaches | most likely to be broken into from the internet |
| guest | guests' phones | not managed by the company |
| staff | staff laptops | managed, but people click on email |
| servers | internal servers | hold the data |
| mgmt | management | holds the keys to everything else |

```show
title: Six zones, by trust
text: Step through what limits the trust in each zone, and the two rules of thumb that follow.
simplifies: "One firewall joins the six zones, as in the policy series; the zone-pair rules themselves come in the next section."
stage:
  nodes:
    fw: {at: [420, 150], label: firewall}
    outside: {at: [60, 150], kind: cloud}
    dmz: {at: [200, 30], label: DMZ, kind: server}
    guest: {at: [200, 270], kind: host}
    staff: {at: [640, 30], kind: host}
    servers: {at: [780, 150], kind: server}
    mgmt: {at: [640, 270], kind: host}
  links:
    - outside-fw
    - dmz-fw
    - guest-fw
    - staff-fw
    - servers-fw
    - mgmt-fw
simulate:
  - caption: "The internet is untrusted by definition. The DMZ holds the servers the internet reaches, so it is the zone most likely to be broken into from there."
    ports: {outside:fw: {text: untrusted, tone: bad}, dmz:fw: {text: most exposed, tone: warn}}
  - caption: "Guests' phones are not managed by the company; staff laptops are, but people click on email. A zone is only as trustworthy as its weakest machine, so guests and staff get zones of their own."
    ports: {guest:fw: {text: unmanaged, tone: warn}, staff:fw: {text: "managed, clicks", tone: info}}
  - caption: "Servers hold the data, and the management zone holds the keys to everything else: the most valuable zones."
    ports: {servers:fw: {text: holds the data, tone: info}, mgmt:fw: {text: holds the keys, tone: ok}}
  - caption: "The management zone may reach into every zone to administer it."
    send:
      - {path: [mgmt, fw, servers], label: admin, color: "#1c7ed6"}
      - {path: [mgmt, fw, staff], label: admin, color: "#1c7ed6", at: 0.6}
  - caption: "No other zone may reach into it. The zones holding the most should be reachable by the fewest others, so a staff laptop's try ends at the firewall."
    send:
      - {path: [staff, fw], label: "to mgmt", color: "#c92a2a", drop: "no zone into mgmt"}
```

## The zone-pair matrix

A **zone pair** is one direction between two zones. The **zone-pair matrix** has a row for each
source zone and a column for each destination zone. Each cell lists the flows that pair may start, or
says **deny**. With six zones there are 30 pairs, and in a good design most of them say deny.

```play
zoom: next
say: >-
  The third step is the zone-pair matrix. A zone pair is one direction between two zones. The matrix has a
  row for each source zone and a column for each destination zone. Each cell lists the flows that pair may
  start, or says deny. With six zones there are 30 pairs, and in a good design most of them say deny. The
  matrix is the policy in one picture. Read the DMZ row: the zone most likely to be broken into from the
  internet reaches only one thing, the app server on TCP 443. The guest row reaches only the internet, on
  TCP 80 and 443. And the mgmt column says deny all the way down: nothing reaches the management zone.
  Writing deny in a cell is a decision, not a gap. It says the pair was considered.
mark: ["(none)", ~, 'from \ to', "web: TCP 80, 443; UDP 53", deny, "(none)", [DMZ, "app: TCP 443"],
  [guest, "TCP 80, 443"], mgmt, deny, ~]
```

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

```play
show: next
say: >-
  Here is how inventory lines become cells, in a throwaway run of the zones lab. Four lines of its flow
  inventory are on top, and four cells of the matrix below, not decided yet. R05: staff use the business
  app on TCP 443. So the staff to servers cell gets that one service, as one rule in the chain for that
  pair. R09: the web site calls the app on TCP 443. The DMZ to servers cell gets the same service, but from
  the web server's address only. D07: a web server that has been broken into must not reach staff. That
  pair isn't in the firewall's map of zone pairs, so there is no chain for it at all, and the forward
  chain's drop policy ends it. D05 says guests must never reach the servers. What does the guest to servers
  cell need?
think: 4
wait: 1
card: [0, ~, 1, ~, 2, ~, 3, ~, ~, ~]
mark: ["(none)", [R05, R09, D07, D05], R05, "staff → servers", R09, "DMZ → servers", D07, "DMZ → staff", D05,
  "guest → servers"]
```

```show
title: From an inventory to a matrix
text: "Four lines of a real flow inventory, the matrix cells they became, and the grids that test them, from a throwaway run of firewall-policy-zones."
simplifies: "Four of the inventory's 22 lines and four of the matrix's 30 cells; the reasons column is cut. Each cell shows the rule in its pair's chain, shortened."
scene:
  type: table
  refs: {"matrix (part)": {"from line": "inventory"}}
  from: "throwaway run of firewall-policy-zones: /etc/flowgrid/flows.txt, nft and flowgrid after the solution"
tables:
  "inventory":
    columns: [id, from, to, service, expect, grid]
    rows:
      - [R05, staff:staff1, servers:app1, tcp/443, allow, ""]
      - [R09, dmz:web, servers:app1, tcp/443, allow, ""]
      - [D07, dmz:web, staff:staff1, tcp/22, deny, ""]
      - [D05, guest:guest1, servers:app1, tcp/443, deny, ""]
  "matrix (part)":
    columns: [pair, cell, from line]
    rows:
      - ["staff → servers", "?", R05]
      - ["DMZ → servers", "?", R09]
      - ["DMZ → staff", "?", D07]
      - ["guest → servers", "?", D05]
simulate:
  - caption: "R05: staff use the business app on TCP 443. The staff → servers cell gets that one service, as one rule in the chain staff_to_servers."
    tables: {"matrix (part)": {set: [["staff → servers", "accept tcp/443 to app1", R05]]}}
    mark: {"matrix (part)": {"staff → servers": ok}}
  - caption: "R09: the web site calls the app on TCP 443. The DMZ → servers cell gets the same service, from the web server's address only (chain dmz_to_servers)."
    tables: {"matrix (part)": {set: [["DMZ → servers", "accept tcp/443, web to app1", R09]]}}
    mark: {"matrix (part)": {"DMZ → servers": ok}}
  - caption: "D07: a broken-into web server must not reach staff. There is no dmz_to_staff chain at all: the pair isn't in the zone map, so the forward chain's drop policy ends it."
    tables: {"matrix (part)": {set: [["DMZ → staff", "no chain: deny", D07]]}}
    mark: {"matrix (part)": {"DMZ → staff": bad}}
  - caption: "D05: guests never reach the servers. Same answer, no chain. Every cell nobody asked for says deny, without a rule: default deny."
    tables: {"matrix (part)": {set: [["guest → servers", "no chain: deny", D05]]}}
    mark: {"matrix (part)": {"guest → servers": bad}}
  - caption: "The deny lines are tests too. The grids from staff1, web and guest1 opened the allowed flows and timed out on the denied ones: every line as expected."
    tables:
      "inventory":
        set:
          - [R05, staff:staff1, servers:app1, tcp/443, allow, "open: ok"]
          - [R09, dmz:web, servers:app1, tcp/443, allow, "open: ok"]
          - [D07, dmz:web, staff:staff1, tcp/22, deny, "timeout: ok"]
          - [D05, guest:guest1, servers:app1, tcp/443, deny, "timeout: ok"]
    mark: {"inventory": {R05: ok, R09: ok, D07: ok, D05: ok}}
```

```play
show: From an inventory to a matrix
say: >-
  Nothing: no rule, and no chain. Every cell nobody asked for says deny without a rule of its own. That is
  default deny. The deny lines are tests too. Test grids from staff1, the web server and guest1 opened the
  allowed flows and timed out on the denied ones. Every line came out as expected.
card: [4, ~, ~, 5, ~, ~]
mark: ["guest → servers", ["DMZ → staff", "guest → servers"], ~, [D07, D05], [R05, R09, D07, D05],
  [R05, R09, D07, D05]]
```

## What the controls ask for

Security frameworks state the same design as requirements. National Institute of Standards and
Technology (NIST) Special Publication (SP) 800-53 Rev. 5 is the catalog of security controls used by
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

```play
zoom: next
say: >-
  Security frameworks state the same design as requirements. NIST Special Publication 800-53, revision 5,
  is the catalog of security controls used by United States federal systems, and widely outside them. Three
  of its controls are this lesson. SC-7, Boundary Protection, asks you to monitor and control communications
  at the external managed interfaces, and at key internal ones. It puts publicly accessible components in
  their own subnetworks, separated from internal networks, and connects to external networks only through
  managed boundary devices. In plain words: firewalls at the edge and inside, and a DMZ. SC-7(5), Deny by
  Default, Allow by Exception, says just that: deny network traffic by default, and allow it by exception.
  That is every deny cell of the matrix. AC-4, Information Flow Enforcement, asks the system to enforce
  approved authorizations for the flow of information, within the system and between connected systems. The
  inventory is the list of approved authorizations, and the rule base enforces it.
mark: ["(none)", ~, ["SC-7 Boundary Protection", "SC-7(5) Deny by Default, Allow by Exception",
  "AC-4 Information Flow Enforcement"], "SC-7 Boundary Protection", ~,
  "firewalls at the edge and inside, and a DMZ", "SC-7(5) Deny by Default, Allow by Exception",
  every deny cell of the matrix, "AC-4 Information Flow Enforcement",
  ["the inventory: the approved flows", "the rule base: enforces them"]]
```

```mermaid
flowchart LR
  SC7["SC-7 Boundary Protection"] --> B["firewalls at the edge and inside, and a DMZ"]
  SC75["SC-7(5) Deny by Default, Allow by Exception"] --> D["every deny cell of the matrix"]
  AC4["AC-4 Information Flow Enforcement"] --> I["the inventory: the approved flows"]
  AC4 --> R["the rule base: enforces them"]
```

The Firewall Security Requirements Guide (SRG), which the US Defense Information Systems Agency
publishes for any firewall product, restates them as checkable requirements. V-206694 says the
firewall must deny traffic by default and allow it by exception; V-206703 and V-206704 ask for
ingress filters on traffic coming in through any external interface and egress filters on traffic
leaving through any internal one; V-206714 asks for a log record when packets are sent between zones
that may not communicate.

NIST SP 800-41 Rev. 1 §4 says the same in prose: block all traffic in and
out that the policy doesn't expressly permit.

```play
zoom: next
say: >-
  The Firewall Security Requirements Guide, the SRG, restates them as requirements you can check. The US
  Defense Information Systems Agency publishes it for any firewall product. V-206694 says the firewall must
  deny traffic by default and allow it by exception. V-206703 asks for ingress filters on traffic coming in
  through any external interface. V-206704 asks for egress filters on traffic leaving through any internal
  one. V-206714 asks for a log record when packets are sent between zones that may not communicate. And NIST
  Special Publication 800-41, revision 1, says the same in prose, in section 4: block all traffic in and out
  that the policy doesn't expressly permit.
mark: ["(none)", ~, V-206694, V-206703, V-206704, V-206714, "NIST SP 800-41 Rev. 1 §4"]
```

| Requirement | Asks for |
|---|---|
| V-206694 | deny traffic by default, allow it by exception |
| V-206703 | ingress filters on traffic coming in through any external interface |
| V-206704 | egress filters on traffic leaving through any internal interface |
| V-206714 | a log record when packets are sent between zones that may not communicate |
| NIST SP 800-41 Rev. 1 §4 | block all traffic in and out that the policy doesn't expressly permit |

## From matrix to rule base

The matrix says *what*; the rule base says it to the firewall. Four things make the difference
between a rule base that can be maintained and one that can't.

### Order

Most firewalls read rules from the top and stop at the first one that matches; NIST SP 800-41 Rev. 1
§5.2.2 notes this and asks for rules as specific as possible. So order is part of the meaning: a
broad accept placed early silently overrides every narrower rule after it.

Two habits keep order
safe. Give each zone pair its own section (in nftables, its own chain, chosen by a map of zone pairs),
so a rule can only affect the pair it is written for. And put nothing broad above the zone sections.
`firewall-policy-order` replays a change that broke this.

"Most" is worth taking seriously. OpenBSD's PF reads the whole list, and the *last* matching block
or pass rule decides, unless a rule is marked quick
([pf.conf(5)](https://man.openbsd.org/pf.conf.5)). The same lines in the same order can mean
opposite things on two firewalls. Separate sections for each zone pair help here as well: a short
section is easier to check, and to translate, than one long list.

```play
zoom: next
say: >-
  The matrix says what. The rule base says it to the firewall, and four things make the difference between a
  rule base that can be maintained and one that can't. The first is order. Most firewalls read rules from the
  top and stop at the first one that matches. NIST's firewall guide, Special Publication 800-41, notes this,
  and asks for rules as specific as possible. So order is part of the meaning: a broad accept placed early
  silently overrides every narrower rule after it. Two habits keep order safe. Give each zone pair its own
  section, so a rule can only affect the pair it is written for. In nftables that is its own chain, chosen by
  a map of zone pairs. A pair that isn't in the map gets no chain, and the forward chain's drop policy ends
  it. And put nothing broad above the zone sections.
mark: ["(none)", ~, ~, forward chain, ~, ~, ~, ["chain staff_to_servers", "chain dmz_to_servers"],
  [map of zone pairs, "staff → servers", "DMZ → servers"], [pair not in the map, drop policy], forward chain]
```

```mermaid
flowchart LR
  P["a packet"] --> F["forward chain"] --> M{"map of zone pairs"}
  M -->|"staff → servers"| C1["chain staff_to_servers"]
  M -->|"DMZ → servers"| C2["chain dmz_to_servers"]
  M -->|pair not in the map| X["drop policy"]
```

### Objects

An **object** is a name for an address, a range, a port, or a combination: `app_servers`,
`web_services`, `admin_access`. Rules use the names. Adding a server is then one edit in one object,
not one edit in every rule that mentions the server, and a reviewer reads "staff reach the app
servers on 443" instead of decoding numbers. Name objects after what they are for, and share an
object between rules only when the things it serves must really change together.

```play
zoom: next
say: >-
  The second is objects. An object is a name for an address, a range, a port, or a combination: app servers,
  web services, admin access. Rules use the names. Adding a server is then one edit in one object, not one
  edit in every rule that mentions the server. And a reviewer reads "staff reach the app servers on 443",
  instead of decoding numbers. Name objects after what they are for, and share an object between rules only
  when the things it serves must really change together.
mark: ["(none)", object app_servers, ["rule: staff reach the app servers on 443", "rule: the web site calls the app servers"],
  [a new app server, one edit, object app_servers], "rule: staff reach the app servers on 443", object app_servers]
```

```mermaid
flowchart LR
  N["a new app server"] -->|one edit| O["object app_servers"]
  O --> R1["rule: staff reach the app servers on 443"]
  O --> R2["rule: the web site calls the app servers"]
```

### Comments, owners and expiry

Every rule should say why it exists. NIST SP 800-41 Rev. 1 §5.2.2 asks for a comment on every rule.
A useful comment holds three things: the flow it serves (its id in the inventory), the **owner** who
can say whether it is still needed, and, for a temporary rule, an **expiry** date. The owner is what
makes a later review possible: without one, a rule that might be needed can't be removed, so it
stays forever.

```play
zoom: next
say: >-
  The third is comments, with owners and expiry. Every rule should say why it exists, and the same NIST guide
  asks for a comment on every rule. A useful comment holds three things. The flow it serves, by its id in the
  inventory. The owner, who can say whether the rule is still needed. And, for a temporary rule, an expiry
  date. The owner is what makes a later review possible. Without one, a rule that might be needed can't be
  removed, so it stays forever.
mark: ["(none)", a rule's comment, ["the flow: its id in the inventory", "the owner: who can say it is still needed",
  "the expiry: for a temporary rule"], "the flow: its id in the inventory", "the owner: who can say it is still needed",
  "the expiry: for a temporary rule", "the owner: who can say it is still needed", ~]
```

```mermaid
flowchart LR
  C["a rule's comment"] --> F["the flow: its id in the inventory"]
  C --> O["the owner: who can say it is still needed"]
  C --> E["the expiry: for a temporary rule"]
```

### Change control

A change to the policy is a request (who needs what, why, until when), an approval, the change made
in the policy file (not typed live on the firewall), a test, and a record. A rule typed live in a
hurry is the classic way a rule base goes wrong: it lands at the top, it is broader than the request,
and it has no comment. NIST SP 800-41 Rev. 1 §5.5 asks for every change to be reviewed, with who
made it and why.

```play
zoom: next
say: >-
  The fourth is change control. A change to the policy is a request, saying who needs what, why, and until
  when. Then an approval. Then the change, made in the policy file, not typed live on the firewall. Then a
  test, and a record. A rule typed live in a hurry is the classic way a rule base goes wrong. It lands at the
  top, it is broader than the request, and it has no comment. The NIST guide asks for every change to be
  reviewed, with who made it and why.
mark: ["(none)", request, approval, change in the policy file, [test, record], typed live in a hurry,
  "at the top, too broad, no comment", [approval, record]]
```

```mermaid
flowchart LR
  Q["request"] --> A["approval"] --> C["change in the policy file"] --> T["test"] --> R["record"]
  L["typed live in a hurry"] -.-> W["at the top, too broad, no comment"]
```

### The whole matrix, worked through

Here is the six-zone matrix from earlier turned into a rule base, the way the zones lab in the policy series
builds it.

1. **Count the cells that allow something.** There are 8. The other 22 pairs say deny.
2. **Give each of the 8 its own chain,** and list the 8 pairs in the map of zone pairs.
3. **Write one accept rule per service in the cell,** as narrow as the inventory line behind it.
4. **Write the forward chain that ties them together.** It drops packets that fit no connection, accepts
   packets of connections already allowed, looks up the zone pair in the map, and drops by policy
   whatever is left.

| Cell | The matrix says | Accept rules in its chain |
|---|---|---|
| outside to DMZ | web: TCP 80, 443; UDP 53 | 1. TCP 80 and 443 to the web server<br/>2. UDP 53 to the web server |
| DMZ to servers | app: TCP 443 | TCP 443, from the web server to the app server |
| staff to outside | TCP 443, ping | 1. TCP 443<br/>2. ping requests |
| staff to servers | app: TCP 443 | TCP 443 to the app server |
| guest to outside | TCP 80, 443 | TCP 80 and 443 |
| servers to outside | TCP 443 | TCP 443, from the app server |
| mgmt to DMZ | admin: TCP 22 | TCP 22, from the administrators' host |
| mgmt to servers | admin: TCP 22 | TCP 22, from the administrators' host |
| the other 22 pairs | deny | no chain, no rule, no entry in the map |

That is 10 accept rules for 30 cells. Now follow three first packets through it:

- **Staff open the app on TCP 443.** The pair staff to servers is in the map, its chain accepts TCP 443
  to the app server, and the connection opens. The replies need no rule.
- **Staff try TCP 22 on the app server.** The pair is in the map, but nothing in its chain accepts port
  22. The packet returns to the forward chain, and the drop policy ends it.
- **A guest tries the app on TCP 443.** The pair guest to servers isn't in the map. No chain is read, and
  the same drop policy ends it.

Two steps remain before the rule base is finished. Objects replace the repeated addresses: the app
server appears in three of the ten rules, so it becomes one object. And each accept rule gets a comment
with its inventory line and its owner. The rule for staff to servers would
carry the reason (staff use the business app) and the owner (the app team).

## Why rule bases rot

A rule base starts clean and gets worse with every year. Projects end and their rules stay; people
leave and their rules lose their owners; a migration copies an old firewall's rules next to the new
ones; an emergency change is never cleaned up. NIST SP 800-41 Rev. 1 §5.5 notes that rule sets grow
more complicated over time, and asks for reviews often and at regular intervals, not only when an
audit or an incident forces one.

```play
zoom: next
say: >-
  A rule base starts clean and gets worse with every year. Projects end, and their rules stay. People leave,
  and their rules lose their owners. A migration copies an old firewall's rules next to the new ones. An
  emergency change is never cleaned up. NIST's firewall guide notes that rule sets grow more complicated over
  time. It asks for reviews often and at regular intervals, not only when an audit or an incident forces
  one.
mark: [a rule base that gets worse every year, "projects end, their rules stay",
  "people leave, their rules lose their owners", a migration copies old rules next to the new ones,
  an emergency change is never cleaned up, a rule base that gets worse every year, "(none)"]
```

```mermaid
flowchart LR
  A["projects end, their rules stay"] --> W["a rule base that gets worse every year"]
  B["people leave, their rules lose their owners"] --> W
  C["a migration copies old rules next to the new ones"] --> W
  D["an emergency change is never cleaned up"] --> W
```

A **review** reads every rule and sorts what is wrong into five kinds:

```play
zoom: next
say: >-
  A review reads every rule and sorts what is wrong into five kinds. Shadowed: a rule above matches
  everything this one would, with a different verdict, so this one never applies. For example, a drop for
  the partner range on 443, below an accept for 443. Redundant: a rule above matches everything this one
  would, with the same verdict. "Allow guests 443", below "allow guests 80 and 443". Stale: the thing it was
  for is gone, a server that was switched off, an ended contract, an owner who left. Too broad: it allows more
  than the flow needs, such as every port to the internet, or a whole network where one host was meant. And
  undocumented: no comment, no owner, no ticket. "Allow TCP 8080 to web", and nobody knows why.
mark: [[shadowed, redundant, stale, too broad, undocumented], shadowed,
  'a "block the partner range on 443" drop below an "allow 443" accept', redundant,
  '"allow guests 443" below "allow guests 80 and 443"', stale, too broad, undocumented,
  '"allow TCP 8080 to web", and nobody knows why']
```

| Finding | What it is | Example |
|---|---|---|
| **shadowed** | a rule above matches everything this one would, with a different verdict, so this one never applies | a "block the partner range on 443" drop below an "allow 443" accept |
| **redundant** | a rule above matches everything this one would, with the same verdict | "allow guests 443" below "allow guests 80 and 443" |
| **stale** | the thing it was for is gone: a decommissioned server, an ended contract, an owner who left | database traffic to a server that was switched off last year |
| **too broad** | it allows more than the flow needs | every port to the internet, a whole network where one host was meant |
| **undocumented** | no comment, no owner, no ticket | "allow TCP 8080 to web", and nobody knows why |

Each finding gets an **action**, remove, keep or change, agreed with the owner, and goes in a
**review record**. The record is what the next review starts from.

```play
show: next
think: 4
wait: 1
say: >-
  Watch a shadowed rule at work. The chain from outside to the DMZ has three rules. Rule 1 accepts the web
  site, on TCP 80 and 443, from anywhere. Rule 2 is meant to block one partner's range on 443. Any host opens
  the web site on 443, and rule 1 matches and accepts it. Now a host in the partner range opens the same
  port. Which rule decides?
card: [0, ~, ~, ~, 1, ~, ~]
mark: ["(none)", ["web: TCP 80, 443 accept", "partner range, TCP 443 drop", deny], "web: TCP 80, 443 accept", "partner range, TCP 443 drop",
  [other host, "web: TCP 80, 443 accept"], partner host, ~]
```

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

```play
show: A shadowed rule
say: >-
  Rule 1 does. It matches first and accepts, and rule 2 is never read. After a month, rule 2 still has zero
  hits. Its owner thinks the partner is blocked, and it isn't. A review marks it shadowed, and asks the owner
  whether the block is still needed at all. Each finding gets an action, remove, keep or change, agreed with
  the owner, and it goes in a review record. The record is what the next review starts from.
card: [2, ~, 3, ~, ~, ~, ~]
mark: ["web: TCP 80, 443 accept", "partner range, TCP 443 drop", "partner range, TCP 443 drop (shadowed)",
  partner host, "partner range, TCP 443 drop (shadowed)", "(none)", ~]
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

```play
zoom: next
say: >-
  Most firewalls count how many times each rule matched: the hit count. It is the review's best evidence, and
  it is easy to misread. A large count proves a rule is used. A count of zero proves much less, for three
  reasons. First, the counter was reset. Many firewalls reset their counters when the rules are reloaded or
  the device restarts, so a rule loaded yesterday has had one day to count. Second, the period was too short.
  A rule for a job that runs once a year has zero hits for eleven months, and its comment should say so.
  Third, something above took the traffic. A broad accept earlier in the list matches first, so the narrow
  rule a flow should use counts nothing, even though the flow works every day. Remove the broad rule, and
  the zero turns into thousands. So a zero is a question for the owner, not a verdict. Save the counters
  before any change that resets them, look at a long enough period, and read zeros in the light of the
  rules above them.
mark: ["(none)", ~, "(none)", a count of zero, the counter was reset, ~, the period was too short, ~,
  something above took the traffic, ~, ~, "a question for the owner, not a verdict",
  [the counter was reset, the period was too short, something above took the traffic]]
```

```mermaid
flowchart LR
  Z["a count of zero"] --> A["the counter was reset"]
  Z --> B["the period was too short"]
  Z --> C["something above took the traffic"]
  A --> Q["a question for the owner, not a verdict"]
  B --> Q
  C --> Q
```

```play
show: next
say: >-
  Here are five rules from an inherited rule base, with November's hit counts, from a throwaway run of the
  review lab. Rule 52 sits first in the forward chain, above the zone map. It allows any protocol, on any
  port, to the whole server network, and it counted 85560 connections in the month. Rules 31 and 21 carry
  required flows, and both show zero. The month had 23050 staff connections to app1 on TCP 443, and rule 52
  took every one before they reached their pair's chain. Rule 41 shows zero too, and it must stay. The
  archive sync runs once a year, on the first of January. Rule 45 has 8640 hits: exactly one poll every 5
  minutes for 30 days. The rule is right. What's missing is the comment saying why, and whose it is. After
  the review, rule 52 is removed, the others are kept and documented, and the same month is replayed. Staff
  to app1 now counts 23050 in its own rule, and web to app1 counts 61200.
card: [0, 1, ~, 2, ~, 3, ~, 4, ~, ~, 5, ~]
mark: ["(none)", "52 (forward)", "85560", ["31 (staff_to_servers)", "21 (dmz_to_servers)"], ~,
  "41 (servers_to_outside)", "yearly archive sync, 1 January", "45 (mgmt_to_dmz)", "SNMP polling, no comment",
  ~, ["31 (staff_to_servers)", "21 (dmz_to_servers)", "41 (servers_to_outside)", "45 (mgmt_to_dmz)"],
  ["23050", "61200"]]
```

```show
title: A month of hit counts
text: "Five rules of an inherited rule base with November's hit counts, then the same month after the review, from a throwaway run of firewall-policy-review."
simplifies: "Five of 43 rules, described in words; the review lab replays the month's 298146 connections through the rules instead of waiting a month."
scene:
  type: table
  from: "throwaway run of firewall-policy-review: takeover.sh, month.json, replay-month after the solution"
tables:
  "hit counts, November":
    columns: [rule, what it is, hits]
    rows:
      - ["52 (forward)", "vendor access, any port, TKT-118", "85560"]
      - ["31 (staff_to_servers)", "staff to app1, TCP 443", "0"]
      - ["21 (dmz_to_servers)", "web to app1, TCP 443", "0"]
      - ["41 (servers_to_outside)", "yearly archive sync, 1 January", "0"]
      - ["45 (mgmt_to_dmz)", "SNMP polling, no comment", "8640"]
simulate:
  - caption: "Rule 52 sits first in forward, above the zone map: any protocol, any port, to the whole server network. It counted 85560 connections in the month."
    mark: {"hit counts, November": {"52 (forward)": bad}}
  - caption: "Rules 31 and 21 carry required flows, and both show 0. The month had 23050 staff connections to app1 on TCP 443; rule 52 took every one before they reached their pair's chain."
    mark: {"hit counts, November": {"31 (staff_to_servers)": warn, "21 (dmz_to_servers)": warn}}
  - caption: "Rule 41 shows 0 too, and must stay: the archive sync runs once a year, on 1 January. Zero hits in a month is a question for the owner, not a verdict."
    mark: {"hit counts, November": {"41 (servers_to_outside)": info}}
  - caption: "Rule 45 has 8640 hits, exactly a poll every 5 minutes for 30 days (12 × 24 × 30). The rule is right; what's missing is the comment saying why and whose it is."
    mark: {"hit counts, November": {"45 (mgmt_to_dmz)": info}}
  - caption: "After the review: rule 52 removed, the others kept and documented, the same month replayed. Staff to app1 now counts 23050 in its own rule, web to app1 61200. Handles change with every load."
    tables:
      "hit counts, November":
        del: ["52 (forward)"]
        set:
          - ["31 (staff_to_servers)", "R05 staff to app1, now handle 27", "23050"]
          - ["21 (dmz_to_servers)", "R09 web to app1, now handle 19", "61200"]
          - ["41 (servers_to_outside)", "yearly sync, kept: handle 34", "0"]
          - ["45 (mgmt_to_dmz)", "SNMP polling, owner ops: 38", "8640"]
    mark: {"hit counts, November": {"31 (staff_to_servers)": ok, "21 (dmz_to_servers)": ok}}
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

```play
zoom: next
say: >-
  Everything so far applies to IPv6, and NIST's firewall guide asks for exactly that: the same rules, deny by
  default included, for both IP versions. Four things are different in practice. The first: the policy must
  cover both versions. A dual-stack network has two ways in. A policy written for IPv4 only leaves IPv6 open,
  or, as often, closed by a blanket rule nobody remembers. So test every flow over both versions. The second:
  there is no address translation to hide behind. IPv6 networks normally use global addresses, so inside
  machines can be reached directly from outside, unless the policy denies it. That was never really the job of
  network address translation, NAT, and the NIST guide says not to count on NAT for firewall protection. The
  zone policy is the protection, in both versions.
mark: ["(none)", ~, [IPv4, IPv6], ~, "firewall: one zone policy", [IPv4, IPv6], "(none)",
  "inside machines: global IPv6 addresses", "firewall: one zone policy", ~]
```

```mermaid
flowchart LR
  I["internet"] -->|IPv4| F["firewall: one zone policy"]
  I -->|IPv6| F
  F --> N["inside machines: global IPv6 addresses"]
```

**ICMPv6 must partly pass.** IPv6 relies on Internet Control Message Protocol for IPv6 (ICMPv6)
more than IPv4 relies on ICMP. Routers don't fragment IPv6 packets, so a sender learns the path's
largest packet size from **Packet Too Big** messages; drop them and large packets vanish.

Request for
Comments (RFC) 4890 lists what a firewall must not drop. In transit (§4.3.1): Destination
Unreachable, Packet Too Big, Time Exceeded code 0, Parameter Problem codes 1 and 2, and echo request
and reply. To the firewall itself (§4.4.1) it adds Neighbor Discovery (router and neighbor
solicitations and advertisements), without which the firewall can't reach its own neighbors.

```play
zoom: next
say: >-
  The third: ICMP for IPv6 must partly pass. IPv6 relies on ICMP more than IPv4 does. Routers don't fragment
  IPv6 packets, so a sender learns the path's largest packet size from Packet Too Big messages. Drop them,
  and large packets vanish. RFC 4890 lists what a firewall must not drop. In transit: Destination
  Unreachable, Packet Too Big, Time Exceeded code 0, Parameter Problem codes 1 and 2, and echo request and
  reply. To the firewall itself, it adds Neighbor Discovery: router and neighbor solicitations and
  advertisements. Without them, the firewall can't reach its own neighbors.
mark: ["(none)", ~, Packet Too Big, ~, ~,
  [Destination Unreachable, Packet Too Big, Time Exceeded code 0, Parameter Problem codes 1 and 2,
   echo request and reply],
  ["Neighbor Discovery: router and neighbor solicitations and advertisements"], ~]
```

| Where | ICMPv6 a firewall must not drop (RFC 4890) |
|---|---|
| in transit (§4.3.1) | Destination Unreachable |
| | Packet Too Big |
| | Time Exceeded code 0 |
| | Parameter Problem codes 1 and 2 |
| | echo request and reply |
| to the firewall itself (§4.4.1) | Neighbor Discovery: router and neighbor solicitations and advertisements |

**Extension headers.** An IPv6 packet can carry extension headers between the IPv6 header and the
transport header. The **type 0 routing header** (RH0) let a packet bounce between two routers many
times, which turned a small stream into a large one along the whole path; RFC 5095 deprecated it, and
says firewalls must be able to drop type 0 *without* dropping other routing header types.

RFC 7045
asks forwarding nodes to pass extension headers by default and to drop a standard one only by a
configurable policy. RFC 9098 looks at why packets with extension headers are so often dropped on the
internet, and what that costs.

The Firewall SRG's V-223012 asks the firewall to inspect IPv6 traffic
for unknown or out-of-order extension headers. In practice: drop RH0 by type, early in the rule base,
and don't drop extension headers wholesale.

RFC 5095 explains why it stops at type 0: if even a small percentage of firewalls dropped every routing header by
default, it would become impossible in practice to extend routing headers ([RFC 5095 §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-4.2)). A shortcut taken by many administrators at once
becomes a limit on what the protocol can grow into.

```play
show: next
say: >-
  The fourth: extension headers. An IPv6 packet can carry extension headers between the IPv6 header and the
  transport header. The type 0 routing header, RH0, let a packet bounce between two routers many times, which
  turned a small stream into a large one along the whole path. RFC 5095 deprecated it. It says firewalls must
  be able to drop type 0 without dropping other routing header types. Here the firewall has one rule for it,
  and a plain IPv6 SYN to the web server on TCP 80 passes it, and the zone policy accepts it. The same SYN
  carrying a type 0 routing header is dropped by type, before any accept is read. A routing header of another
  type would pass. RFC 7045 asks forwarding nodes to pass extension headers by default, and to drop a
  standard one only by a configurable policy. RFC 9098 looks at why packets with extension headers are so
  often dropped on the internet, and what that costs. And the Firewall SRG's V-223012 asks the firewall to
  inspect IPv6 traffic for unknown or out-of-order extension headers. In practice: drop RH0 by type, early
  in the rule base, and don't drop extension headers wholesale.
card: [0, ~, ~, ~, ~, 1, 2, ~, ~, ~, ~, ~]
mark: ["(none)", ~, ~, ~, rt type 0 drop, [rt type 0 drop, "web server (DMZ)"], rt type 0 drop, ~, "(none)", ~, ~,
  rt type 0 drop]
```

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

<details class="deeper"><summary>Going deeper: the attack that retired the type 0 routing header</summary>

The header's story shows how a useful idea turns into a weapon. Letting a sender choose stops along
the way sounds harmless, but the specification allowed the same address to appear many times in one
header. Problems were noted as early as 2001. In 2007 Philippe Biondi and Arnaud Ebalard presented
the attack at the CanSecWest conference in Vancouver, and an 88-fold amplification was demonstrated.
RFC 5095 followed that December and deprecated the type entirely, harmless uses included ([RFC 5095
§1](https://www.rfc-editor.org/rfc/rfc5095.html#section-1)).

</details>

## What goes wrong

- **A matrix nobody wrote down.** The rules become the only description of the policy, and nobody
  can tell a mistake from an intention.
- **Testing only what should work.** The forbidden flows are where the holes are.
- **Live changes.** A rule typed on the firewall in a hurry: at the top, too broad, no comment.
- **Removing every zero-hit rule.** Some are needed yearly; some count zero because a broad rule sits
  above them.
- **IPv4 only, or "no ICMPv6".** Either leaves IPv6 open or breaks it.

```play
zoom: next
say: >-
  Five mistakes undo all of this. A matrix nobody wrote down: the rules become the only description of the
  policy, and nobody can tell a mistake from an intention. Testing only what should work: the forbidden
  flows are where the holes are. Live changes: a rule typed on the firewall in a hurry lands at the top, too
  broad, with no comment. Removing every rule with zero hits: some are needed once a year, and some count
  zero because a broad rule sits above them. And IPv4 only, or no ICMP for IPv6 at all: the first leaves
  IPv6 open, and the second breaks it.
mark: ["(none)", [a matrix nobody wrote down, nobody can tell a mistake from an intention],
  [testing only what should work, the holes are in the forbidden flows],
  [live changes, "at the top, too broad, no comment"],
  [removing every zero-hit rule, "needed yearly, or a broad rule above"],
  ["IPv4 only, or no ICMPv6", "IPv6 left open, or broken"]]
```

```mermaid
flowchart LR
  A["a matrix nobody wrote down"] --> A2["nobody can tell a mistake from an intention"]
  B["testing only what should work"] --> B2["the holes are in the forbidden flows"]
  C["live changes"] --> C2["at the top, too broad, no comment"]
  D["removing every zero-hit rule"] --> D2["needed yearly, or a broad rule above"]
  E["IPv4 only, or no ICMPv6"] --> E2["IPv6 left open, or broken"]
```

## Summary

- A policy starts as a flow inventory: a source, a destination, a service, a reason and an owner for every line. Forbidden flows belong in it too, so that they can be tested.
- Zones group machines by trust. The zones that hold the most should be reachable by the fewest others.
- The zone-pair matrix shows the whole policy at a glance. Every cell nobody asked for says deny, and writing it shows that the pair was considered.
- In the rule base, each allowed pair gets its own chain. A denied pair needs no rule, because the drop policy ends it. The six-zone matrix comes to 8 chains and 10 accept rules.
- Order, objects, comments with owners, and change control are what keep a rule base maintainable.
- Rule bases rot. A review sorts what is wrong into shadowed, redundant, stale, too broad and undocumented rules, and agrees an action with each owner.
- A hit count of zero is a question for the owner, not a verdict: the counter may have been reset, the period too short, or a rule above may take the traffic.
- IPv6 needs the same policy, tested separately. Some ICMPv6 messages must pass, and the type 0 routing header is dropped by type.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow inventory | The list of every flow the business needs, with reason and owner, and of flows that must not happen | The flow inventory |
| Owner | The person or team who can say whether a flow is still needed | The flow inventory |
| Zone | A group of networks whose machines get the same trust and need roughly the same flows | Zones and trust |
| Zone pair | One direction between two zones | The zone-pair matrix |
| Zone-pair matrix | A table with a row per source zone and a column per destination zone; each cell lists the allowed flows or says deny | The zone-pair matrix |
| Object | A name for an address, a range, a port or a combination, used in rules | From matrix to rule base |
| Shadowed | Never applies, because a rule above matches everything it would, with a different verdict | Why rule bases rot |
| Redundant | Covered by a rule above that has the same verdict | Why rule bases rot |
| Stale | Kept for something that is gone | Why rule bases rot |
| Review record | The list of findings, each with the action agreed with its owner | Why rule bases rot |
| Hit count | How many times a rule matched | Hit counts and their limits |
| Packet Too Big | The ICMPv6 message from which a sender learns the path's largest packet size | IPv6 policy |

## Check your understanding

1. The guest zone and the staff zone both need the internet on TCP 443 and nothing else. Why keep
   them as two zones anyway?

   <details class="deeper"><summary>Answer</summary>

   Zones follow trust, not ports. Guests' phones are not managed by the company, and a zone is only as
   trustworthy as its weakest machine. In one zone, staff laptops would drop to the guests' level, and
   any flow staff need later, such as the app server, would open for guests too.

   </details>

2. A rule "allow staff to 192.168.5.0/24 on any port" has 85,000 hits a month. Is it safe to keep?
   What would you ask, and what would you change?

   <details class="deeper"><summary>Answer</summary>

   No. The count proves the rule is used, not that every port and every address in it is needed: the rule
   is too broad. Ask its owner which servers and services the hits are for. Then change it to those, for
   example the app server on TCP 443 if that is all the hits show, or remove it if a narrower rule below already covers them. That narrower rule may
   show zero hits today only because this one takes its traffic.

   </details>

3. A rule has zero hits after a reload last week. List three reasons it might still be needed.

   <details class="deeper"><summary>Answer</summary>

   The reload reset the counter, so it has counted for a week at most. Its job may run rarely, such as once
   a year. Or a broader rule above it matches first and takes its traffic.

   </details>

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

- Avishai Wool, ["A Quantitative Study of Firewall Configuration Errors"](https://www.avishaiwool.sites.tau.ac.il/_files/ugd/5dd4a3_3113ac30c2524aa992aa106eef2c731c.pdf), IEEE Computer, June 2004 (author's copy): experts' view and closely guarded rule sets, the twelve errors (items 5 and 11), "dismal", nine of 12 in over half, almost 80 percent, the RC measure, average 1,121 and highest 8,521, three errors or fewer only under RC 100, ln(RC) + 1.5, the audit-sample bias, "small is beautiful" and a dedicated firewall per new subnet
- Avishai Wool, ["Firewall Configuration Errors Revisited"](https://arxiv.org/abs/0911.1240), arXiv 2009: the larger, two-vendor follow-up; still poorly configured, complexity still correlated with errors (abstract)
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) (release 5.2.0, [OSCAL catalog](https://raw.githubusercontent.com/usnistgov/oscal-content/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json)): SC-7 Boundary Protection, SC-7(5) Deny by Default — Allow by Exception, AC-4 Information Flow Enforcement
- [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy](https://csrc.nist.gov/pubs/sp/800/41/r1/final): §3.2 NAT, §4 deny by default, §4.1.2 IPv6, §5.2.2 rule sets and comments, §5.5 reviews and changes (Introduction and the sections that teach them)
- Firewall Security Requirements Guide V3R4: [V-206694](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206694) (deny by default), [V-206703](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206703) (ingress filters), [V-206704](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206704) (egress filters), [V-206714](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206714) (log traffic between zones not authorized to communicate), [V-223012](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223012) (IPv6 extension headers)
- [RFC 4890](https://www.rfc-editor.org/rfc/rfc4890.html), Recommendations for Filtering ICMPv6 Messages in Firewalls: §4.3.1, §4.4.1
- [RFC 5095](https://www.rfc-editor.org/rfc/rfc5095.html), Deprecation of Type 0 Routing Headers in IPv6
- [RFC 7045](https://www.rfc-editor.org/rfc/rfc7045.html), Transmission and Processing of IPv6 Extension Headers: §2.1
- [RFC 9098](https://www.rfc-editor.org/rfc/rfc9098.html), Operational Implications of IPv6 Packets with Extension Headers
- [OpenBSD pf.conf(5)](https://man.openbsd.org/pf.conf.5): the last matching rule decides, and quick
- [RFC 5095 §1 and §4.2](https://www.rfc-editor.org/rfc/rfc5095.html#section-1): the 2001 warnings, the 2007 presentation, the amplification, and why other routing headers must pass (IPv6 policy, Going deeper: the attack that retired the type 0 routing header)
