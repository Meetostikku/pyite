# Reviewing an inherited rule base

## Introduction

**What a review is, and the problem it solves.** A rule base only grows. Every project adds rules,
few are ever removed, and after a merger or a few years nobody can say which rules still matter.
Some are dead, some are hidden under others, and some open more than anyone meant. A **rule-base
review** goes through every rule, records a finding with an owner and an action, and cleans the rule
base to that record without breaking a flow the business needs.

**Where it came from.** `firewall-reading-policy-design`, Part 1 ("What real rule bases looked
like"), tells how Avishai Wool measured real companies' rule sets in 2004 and again in 2009, and
found them poorly configured both times. That is the case for removing rules that do no harm today,
with one caution: the study found that complexity goes with mistakes
([Wool, 2009](https://arxiv.org/abs/0911.1240)), which doesn't prove that each redundant line causes one.

**Where this lab fits.** This is the fourth lab of the `policy` series. It starts from the policy
`firewall-policy-order` left, with its counted denies, and adds the old main office firewall's rules.
The next lab, `firewall-policy-ipv6`, asks whether the reviewed policy holds for IPv6.

## Before you start

- `firewall-policy-order`: rule order, handles, counted and logged denies. This lab starts from that
  policy.
- `firewall-reading-policy-design`: the five kinds of finding a review looks for, and what hit
  counts can and can't tell you.

## Scenario

The company has merged its main office into this site. The migration team carried the old main
office firewall's rules over onto `fw1`, next to yours, and replayed November's connection logs so
every rule has a month of hit counts. The rule base now has 43 rules. Some are needed, some are dead,
one is dangerous. Your job is the review: find each finding, record it with an owner and an action,
and clean the rule base to the record without losing a single required flow.

Everything you need is in `/root/review` on `fw1`:

| File | What it is |
|---|---|
| `fw1-migrated.nft` | the merged rule base: your policy plus the rules marked `from old fw` |
| `takeover.sh` | loads it into `/root/policy/fw1.nft`, replays November, saves `month.json` |
| `month-flows.txt` | November's connections, summed by source, destination and service |
| `notes.txt` | what the change records, the asset list and the owners say |
| `month.json` | (after `takeover.sh`) the rule base with November's hit counts, as `nft -j` prints it |

## Concepts for this lab

### Five kinds of finding

| Finding | What it is | Why it matters |
|---|---|---|
| **shadowed** | a rule that can never match, because a rule above it matches everything it would, with a *different* verdict | its owner thinks it works; it doesn't |
| **redundant** | the same, with the *same* verdict | harmless today, misleading tomorrow: remove the rule above and the other silently takes over |
| **stale** | a rule for something that no longer exists, or an owner who has left | it is an open door nobody watches |
| **too broad** | more than the flow needs: any port, any source, a whole network | every extra port is a service someone can reach |
| **undocumented** | no comment, no owner, no ticket | nobody can say whether it may go |

A **review record** has one line per finding: the rule, the finding, the **action** (`remove`,
`keep`, `change`), the **owner** who agreed, and a note.

National Institute of Standards and Technology (NIST) Special Publication (SP) 800-41 Rev. 1 §5.5 asks
for this kind of review regularly, not only when an audit comes, and for every change since the last review
to be checked.

That is worth doing even for rules that do no harm today: in surveys of real firewalls, the more
complex a rule set was, the more risky items it held. The Introduction gives the source and its
limits.

### What a hit count proves

A rule's counter tells you how many packets it matched since the table was loaded. A big number
proves the rule is used. Zero proves less than it seems:

- **The counter was reset.** Loading the file rebuilds the table, and every counter starts at 0.
  That is why `takeover.sh` saves `month.json` before you change anything.
- **The period was too short.** A yearly job has zero hits for eleven months.
- **A rule above took the traffic.** A broad accept higher up matches first, so the rule below
  that a flow *should* use counts nothing, even though the flow works.

Know your platform before you trust its numbers, too. OpenBSD's PF optimizes a rule set as it loads
it: it can remove duplicates, combine rules and reorder them, and its manual warns that per-rule
statistics then mean something different ([pf.conf(5),
ruleset-optimization](https://man.openbsd.org/pf.conf.5)). A count always belongs to the rules the
firewall runs, which may not be the rules you wrote.

Think of a visitor book at a side door. An empty page for November doesn't prove nobody needs the door,
only that nobody signed. Ask the owner before you lock it.

## Part 1 — Finding what is wrong

```show
title: What the month's hit counts say
text: Simulated, from November's counters. The first rule in forward takes everything bound for the server network before the zone map is read.
start:
  ports:
    fw1:eth3: {text: staff, tone: info}
    fw1:eth2: {text: dmz, tone: info}
    fw1:eth5: {text: servers, tone: warn}
tables:
  "fw1: hit counts, November":
    columns: [handle, chain, rule, hits]
    rows:
      - ["52", forward, "ip daddr 192.168.5.0/24 accept (TKT-118)", "85560"]
      - ["21", dmz_to_servers, "web to @app_servers, TCP 443", "0"]
      - ["31", staff_to_servers, "staff to @app_servers, TCP 443", "0"]
simulate:
  - caption: staff1 opens app1 on TCP 443, a required flow. Rule 52, first in forward, accepts it; staff_to_servers is never read, so its rule 31 counts nothing.
    send:
      - {path: [staff1, fw1, app1], label: "SYN :443", color: "#e8590c"}
  - caption: web calls app1 on TCP 443. Rule 52 takes it too, and rule 21 stays at 0.
    send:
      - {path: [web, fw1, app1], label: "SYN :443", color: "#e8590c"}
  - caption: Remove rule 52 and both flows reach their pair's rule, which accepts them. Zero hits never meant "not needed" here.
    send:
      - {path: [staff1, fw1, app1], label: "SYN :443", color: "#2b8a3e"}
```

**Predict.** Read `notes.txt`. Which of the old rules would you expect to have zero hits in
November, and which zero would be misleading?

Take over the rule base:

```bash on:fw1
cat /root/review/notes.txt
sh /root/review/takeover.sh
```

```text
replayed 298146 connections into 14 counters
taken over: 43 rules in table ip fw; November's counters saved in /root/review/month.json
```

`takeover.sh` copies the merged file to `/root/policy/fw1.nft`, checks and loads it, then runs
`replay-month`, which walks every November connection through the rules the way the kernel would
(first match) and sets the counters. It also loads the old firewall's IPv6 rules, which
`firewall-policy-ipv6` deals with. Now list every rule with its hits from the saved export:

```bash on:fw1
cd /root/review
jq -r '.nftables[] | .rule? // empty | [.handle, .chain, ([.expr[] | .counter.packets? // empty][0]), .comment // "-"] | @tsv' month.json
```

```text
15	outside_to_dmz	116600	-
16	outside_to_dmz	15520	-
17	outside_to_dmz	260	-
18	outside_to_dmz	0	from old fw: block the partner range from HTTPS, TKT-311, owner netops
19	outside_to_dmz		-
20	outside_to_dmz	410	deny outside_to_dmz
...
```

Read the filter left to right. `.nftables[]` walks the export's list of objects (tables, sets,
chains, rules). `.rule? // empty` keeps only rules. For each, it builds a list: the handle, the chain,
the first counter's packet count (rule 19, the log line, has no counter, so that column is blank),
and the comment or `-`. `@tsv` prints the list as tab-separated columns. Add
`| select(.[2] == 0)` before `| @tsv` to see only rules with zero hits; `select(.[3] == "-")`
for rules with no comment. To look at one rule's match in full:

```bash on:fw1
jq -c '.nftables[] | .rule? // empty | select(.handle == 27) | .expr' /root/review/month.json
```

```text
[{"match":{"op":"==","left":{"payload":{"protocol":"tcp","field":"dport"}},"right":{"range":[1,65535]}}},{"counter":{"packets":9258,"bytes":5925120}},{"accept":null}]
```

Rule 27 matches Transmission Control Protocol (TCP) destination ports in the range 1 to 65535:
every port.

Finding shadowed and redundant rules by hand means comparing each rule with every rule above it, which is where a script
helps. `nft-review` is a small one written for this lab: it reads the export, compares each rule's
addresses and ports with the rules above it in the same chain, and reports.

```bash on:fw1
nft-review --from /root/review/month.json
```

```text
chain                handle    hits  finding
outside_to_dmz           15  116600  no-comment
                                    (no comment)
...
outside_to_dmz           18       0  shadowed (by handle 15)
                                    from old fw: block the partner range from HTTPS, TKT-311, owner netops
dmz_to_servers           21       0  zero-hits (no owner in comment); no-comment
                                    (no comment)
...
staff_to_outside         27    9258  too-broad (65535 ports)
...
guest_to_outside         36       0  redundant (by handle 35); zero-hits (documented)
                                    from old fw: guest HTTPS, owner facilities
...
forward                  52   85560  too-broad (any protocol, any port)
                                    from old fw: vendor access to the server network, TKT-118
summary: no-comment 12, redundant 2, shadowed 2, too-broad 2, zero-hits 9
```

Each finding is a line: chain, handle, November's hits, the finding, then the rule's comment
underneath. `shadowed (by handle 15)` names the rule that takes its traffic. `zero-hits
(documented)` means the comment names an owner to ask. Options: `--from FILE` reads a saved export,
without it the live table; `--counters FILE` takes hits from a saved export for the live rules
(matched by their content, since handles change on reload).

**Task 1.** Write `/root/review/record.txt`, one line per finding, fields separated by `;`:
`handle;chain;finding;action;owner;note`. Use the handles in `month.json`, the findings from the
five kinds, and `notes.txt` for owners and actions. Two lines to start you:

```text
handle;chain;finding;action;owner;note
18;outside_to_dmz;shadowed;remove;netops;never matched: the accept above it takes all of TCP 443; TKT-311 closed in 2024
41;servers_to_outside;stale;keep;records team;zero hits in November, but it runs every 1 January; documented
```

Look at each `from old fw` rule, rule 17 (TCP 8080) and rule 45 (User Datagram Protocol, UDP, port 161: the
Simple Network Management Protocol, SNMP). Expect about eleven lines. `nft-review` lists `no-comment` for your own rules too; those you fix in Task 2, without a
record line each.

### What happened

Rule 52 is the dangerous one: any protocol, any port, from any zone to the whole server network,
above the zone map. It is why rules 21, 31 and 48, which carry required flows, have zero hits.
Rule 41 has zero hits and must stay. Rule 45 has 8640 hits, exactly what polling every 5 minutes
for 30 days gives (12 × 24 × 30), and no comment: the rule is right, its documentation is what's
missing, so the action is `change`.

```quiz
question: "Rule 31 (staff to app1 on TCP 443) had zero hits in November. What does that tell you?"
choices:
  - text: "Nothing on its own: rule 52 above took the traffic first; the flow inventory says it's needed"
    correct: true
    why: "A broad accept higher up matches first, so the rule below counts nothing although the flow works."
  - text: "Staff stopped using the app, so the rule can go"
    why: "month-flows.txt has 23050 such connections in November; rule 52 counted them instead."
  - text: "The counter is broken"
    why: "It counted correctly: no packet reached it."
```

## Part 2 — Cleaning to the record

**Predict.** When rule 52 goes, which zero-hit rules start counting, and which flow grid would catch
it if you removed one of them by mistake?

**Task 2.** Clean `/root/policy/fw1.nft` to your record: delete every rule the record removes,
add the comment to rule 45, and give every accept rule a comment with its flow id from the
inventory and its owner, for instance:

```text
    ip daddr @app_servers tcp dport 443 counter accept comment "R05 staff use the business app, owner app team"
```

Open the file with `vi /root/policy/fw1.nft`. Then check and load it, and test:

```bash on:fw1
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
nft-review record /root/review/record.txt --month /root/review/month.json
nft-review --counters /root/review/month.json
```

```text
record: 11 findings, 0 problems
```

`nft-review record` checks every line: a known finding and action, an owner, and for each
`remove`, that the rule (found by its content in `month.json`) is gone from the live table.
`--counters` should now list only zero-hit rules that are `documented`. Run every grid from
**Tests**: each must end `0 mismatches`.

```show
title: The grids after the clean-up
text: Simulated. Each required flow now reaches its own pair's rule; the old broad rules are gone.
tables:
  "fw1 after the review":
    columns: [chain, rules]
    rows:
      - [forward, "invalid, established, zone map, deny"]
      - [staff_to_outside, "R06 TCP 443, R04 ping, deny"]
      - [servers_to_outside, "R10 TCP 443, yearly sync TCP 873, deny"]
simulate:
  - caption: staff1 to app1 on TCP 443 now goes through the zone map to staff_to_servers, whose R05 rule accepts it and counts it.
    send:
      - {path: [staff1, fw1, app1], label: "R05 :443", color: "#2b8a3e"}
  - caption: staff1 to inet-host on TCP 8080 used to pass rule 27. Now staff_to_outside denies and logs it.
    send:
      - {from: staff1, to: fw1, label: "SYN :8080", color: "#c92a2a", drop: "deny staff_to_outside"}
```

### What happened

The rule base went from 43 rules to 34. Every accept now says which flow it serves and who owns it,
so the next review starts from the record, not from guesses. Two findings kept their rule: the
yearly sync (documented, owner known) and the SNMP polling (now documented). The flow grids are
what prove nothing required was lost; `nft-review` only proves the record and the rules agree.

```quiz
question: "Why does nft-review match rules by content (chain and expression) when it compares the live table with month.json?"
choices:
  - text: "Loading the file rebuilds the table, so every rule gets a new handle"
    correct: true
    why: "Handles are given when a rule is added; a reload adds them all again."
  - text: "Handles are only unique per chain"
    why: "They are unique in the table; the problem is that they change on reload."
  - text: "month.json has no handles"
    why: "It does (nft -j includes them), but they are the handles from before the reload."
```

<details class="deeper"><summary>Going deeper: how far a review script can go</summary>

`nft-review` compares addresses, ports and protocols of rules in one chain. It doesn't follow jumps,
look into sets that change at run time, or know about connection state, so treat its output as a
list of candidates. Commercial firewall managers ship rule-usage and shadow reports (hit counts,
first and last hit, unused rules); `firewall-primer` names them. The method is the same: data
first, then an owner's decision on each finding.
</details>

## Summary

- You reviewed a merged rule base of 43 rules, and it came out at 34 with every required flow still working.
- Findings come in five kinds: shadowed, redundant, stale, too broad and undocumented. Each goes into a review record with an action and the owner who agreed.
- The dangerous rule accepted any port from any zone to the servers. It sat above the zone map, so rules that carry required flows showed zero hits.
- Zero hits is not proof that a rule is unneeded. The counter may have been reset, the period may have been too short, or a rule above may have taken the traffic.
- Two findings kept their rule: a yearly job with zero hits and a known owner, and a busy rule that lacked only its comment.
- A review script gives candidates, and owners decide. The script proves that the record and the rules agree; only the flow grids prove that nothing required was lost.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Shadowed | Can never match, because a rule above matches everything it would, with a different verdict | Five kinds of finding |
| Redundant | The same, with the same verdict | Five kinds of finding |
| Stale | For something that no longer exists, or an owner who has left | Five kinds of finding |
| Too broad | Allows more than the flow needs | Five kinds of finding |
| Undocumented | Has no comment, no owner and no ticket | Five kinds of finding |
| Review record | One line per finding: the rule, the finding, the action, the owner who agreed, and a note | Five kinds of finding |
| Action | What the owner agreed to do with the rule: remove, keep or change | Five kinds of finding |
| Hit count | What a rule has matched since the table was loaded | What a hit count proves |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-policy-review
```

## Security lens

- An attacker doesn't need a new hole when an old one is still open: rule 52 gave any compromised
  host in any zone every port on every server. Inherited rules are reviewed first.
- `month-flows.txt` shows 215 connections from the internet to `app1` in November (TCP 443 and
  3389). The zone matrix denies them all; rule 52 let them in.
- Rule 17 accepted 260 connections to a port nothing listens on. Those were scans; with a service
  installed later, they would have been attacks.
- A review record with owners turns "can we remove this?" from a guess into a decision someone signed.
  Keep it with the policy file and start the next review from it.

## Further consideration

1. Rule 41 is kept with zero hits. What would you add to its comment, or to the record, so the next
   reviewer doesn't remove it in December?
2. `month.json` covers one month. For which rules would you want a year of counters before
   deciding, and where would those counts come from if the file is reloaded every week?

## Reference

- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final) §5.2.2 (comments on every rule, specific rules) and §5.5 (regular reviews, changes since the last review, automated review tools) (Concepts, Part 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `-j` JSON output, `counter`, handles (Part 1)
- [jq manual](https://jqlang.org/manual/): `select`, `//`, `@tsv` (Part 1)
- Avishai Wool, ["Firewall Configuration Errors Revisited"](https://arxiv.org/abs/0911.1240), arXiv 2009: both surveys, and complexity against errors (Introduction)
- [OpenBSD pf.conf(5)](https://man.openbsd.org/pf.conf.5): the ruleset optimizer and per-rule statistics (Concepts)
