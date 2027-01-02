# PYITE Workbook ICD

**Interface Control Document: how a workbook lab is written, for human authors and AI generators**

| | |
|---|---|
| Version | 1.44 (2026-12-31) |
| Applies to | every directory under `labs/` |
| Consumers | the PYITE web UI (workbook, topology, show-in-action, Tests, Checks, IPAM), `labctl` (start, check, solve, validate), `scripts/test-labs.sh` |
| Companion | [LAB_FORMAT.md](LAB_FORMAT.md) is the full `lab.yaml` field reference; this document is the contract for writing a lab *as a workbook* |

The key words **MUST**, **MUST NOT**, **SHOULD** and **MAY** have their RFC 2119 meanings. A lab that
breaks a MUST is rejected by `labctl validate` (where it can be checked by a machine) or in review.

---

## 1. What a workbook is

A workbook lab teaches one topic by having the learner change a running network and *watch* the
protocol respond. It has four parts that must agree with each other:

| Part | File | Read by | Purpose |
|---|---|---|---|
| Topology | `<id>.clab.yml` | labctl, UI, containerlab | what to deploy ([LAB_FORMAT.md](LAB_FORMAT.md#the-topology-idclabyml)) |
| Checks and tests | `lab.yaml` | labctl, UI | how to grade it; one-click traffic |
| Starting state | `configs/<node>.<ext>` | containerlab | the "before" network |
| Reference answer | `solution/<node>.<ext>` | `labctl solve` | the "after" network |
| Narrative | `README.md` | UI Workbook panel | what the learner reads, pastes, runs and watches |

The central rule: **every task in the README is graded by at least one check in `lab.yaml`, every
check fails on the starting configs, and every check passes after the solution is applied.**

### 1.1 Teach the why and the how

The purpose of a PYITE workbook is understanding, not configuration practice. Config is only the
lever the learner pulls to make the mechanism visible. Every lab MUST answer, for its topic:

* **Why it exists:** the problem it solves, what people did before it, and what that cost. Why the
  protocol was designed this way rather than another way (the trade-off the designers chose).
* **How it works:** the actual mechanism. State machines and their transitions, the messages and the
  fields in them that matter, the algorithm (SPF, best-path, DF election…), the tables it builds
  (RIB, FIB, LFIB, LSDB, MAC-VRF…), timers and what they protect against.
* **How you know:** where each of those is visible in the running lab: which capture, which field,
  which state table, which counter. A learner SHOULD be able to point at the evidence for every
  claim the README makes.
* **Why implementations differ:** where SR Linux and FRR (or the RFC and an implementation) behave
  differently, what the learner observed, and why it matters in a real network.

Ground every mechanism claim in a source: the RFC section, or the vendor documentation for
implementation behavior. Prefer showing over telling; prefer the learner predicting an outcome
before observing it.

### 1.2 Teach, don't recite

Depth (§1.1) is not the same as density. A workbook reads like a good colleague explaining at a
whiteboard, not like an RFC digest. The learner should finish each Part able to explain the
mechanism to someone else in their own words.

* **Write for first-timers.** Many learners are meeting the concept for the first time, not
  refreshing it. Never assume they know a term a previous lab didn't teach. Concise means cutting
  filler, not cutting explanation.
* **Acronyms.** Spell out every acronym at its first use in each workbook, e.g. "Dynamic Host Configuration Protocol (DHCP)". Learners open labs out of order, so earlier labs don't count.
* **Example for every concept.** A table of terms (record types, port numbers, states) is a summary,
  not teaching. Give each item the question it answers, a concrete example (a real record, header,
  command and its output) and when you'd use it. Then the table can recap. Worked examples (a
  subnet calculated step by step) use values that don't give away a task's answer.
* **Plain idea first.** Open every concept with one or two sentences a newcomer understands, with no
  jargon: what problem, and the gist of the answer. Precise terms, fields and RFC numbers come after.
* **Make it relatable.** Use a concrete story ("the fiber fails in one direction…") or an everyday
  analogy where it genuinely helps, then say where the analogy stops being true. At most one per
  concept; never force one.
* **One idea at a time.** Paragraphs of at most 6 sentences (lint: 150 words). Introduce one new term
  at a time and define it the first time it appears. Build on what earlier labs taught; refer back
  instead of re-explaining.
* **Need to know, now.** Include a field, value, timer or byte only if the learner will see it or
  use it in this lab. Anything else (frame encodings, history, edge cases) goes in a fold:

  ```html
  <details class="deeper"><summary>Going deeper: how the hello is framed</summary>

  …markdown…

  </details>
  ```
* **Real incidents and "what ifs".** Where a real incident shows the problem (a hijack, a leak, an
  outage), tell it in two or three sentences, accurately and with a source under `## Reference`.
  Then let the learner cause it: play the attacker, make the operator's mistake, break the link,
  and watch the mechanism respond. A "what if" the learner runs teaches more than one they read.
* **Show, then name.** Prefer a table, a sequence or the live capture to a paragraph describing it.
  Let the learner see the thing, then give it its name.
* **No padding.** No restating the heading, no "In this section we will…", no summary of what was
  just said, no stacked qualifiers. Cut every sentence that teaches nothing.
* **Teach it here (user, 2026-11-29).** PYITE is an educational tool: the more detail the better.
  A lab MUST NOT assume the learner took everything it needs from the module primer. Each workbook
  opens with `## Concepts for this lab` (§4.1). It teaches every protocol, message, state and
  operation the tasks use: what it is, why it exists, how it works step by step, and what it looks
  like on the wire and in `show` output. Link back to the reading lesson for more, but don't rely on it.
* **Budget.** About 400–900 words of prose per Part, and at most 6,000 words of prose in the whole
  workbook (code blocks, tables, headings, quotes, folds and the reference list excluded; list items
  count like paragraphs, and the 150-word paragraph limit applies to each item; lint enforces the
  total, and `scripts/review-labs.py` counts the same way). If a topic needs more, it is two labs.

**Before** (accurate, but a wall of facts):

> Original ISO/IEC 10589 point-to-point IS-IS Hellos (P2P IIH, PDU type 17) carried no neighbor list,
> so a router receiving unidirectional hellos on a broken fiber could declare its adjacency `Up` while
> the remote end saw nothing — blackholing traffic. RFC 5303 fixed this by adding TLV 240
> (Point-to-Point Three-Way Adjacency), carrying an Adjacency Three-Way State (2 = Down,
> 1 = Initializing, 0 = Up), the sender's 4-byte Extended Local Circuit ID, and the echoed Neighbor
> System ID and Neighbor Extended Local Circuit ID…

**After** (same facts the learner needs, in the order they need them):

> **The problem.** A fiber can fail in one direction. If r1 still hears r3 but r3 hears nothing from
> r1, the original IS-IS brought the adjacency up on r1 anyway, and r1 sent traffic into a dead link.
>
> **The fix.** Each hello now says who the sender can hear (RFC 5303). It's like a phone call where
> you only start talking once the other person repeats your name back: until r3's hello lists r1, r1
> knows its own hellos aren't arriving.
>
> | r1 sends | r3 replies | Result |
> |---|---|---|
> | "Down: I hear nobody" | "Initializing: I hear r1" | r1 goes Up |
> | "Up: I hear r3" | | r3 goes Up |
>
> In the capture you'll see this as TLV 240 in every hello.


## 2. Directory contract

```
labs/<module>/<slug>/
├── lab.yaml               MUST   (with a generated `uid:`, written once, never edited)
├── <id>.clab.yml          MUST   the topology (`labctl clab <id> --write`)
├── README.md              MUST   the workbook (this ICD, §4–§6)
├── configs/<node>.cli     SR Linux startup commands (`set /` lines)
├── configs/<node>.conf    FRR frr.conf
├── configs/<node>.sh      host script, run once after links come up
└── solution/task<N>/<node>.<ext>  per-task steps: SHOULD for task labs, MUST for troubleshooting labs
```

* The lab's id is derived from its path: the module's `track:` plus the folder name
  (`labs/bgp/best-path/` in a module with `track: bgp` is `bgp-best-path`). It MUST match
  `^[a-z0-9][a-z0-9-]{1,60}$`; folder names carry no numbers.
* **Order comes from lists, not folder names** (ADR-0017): `labs/areas.yaml` lists each area's
  `modules:`, a module's `module.yaml` lists its `labs:` (a series is listed like a lab), and a series'
  `series.yaml` lists its `steps:`. Adding a lab is a folder plus one list line, and `labctl new
  <module>/<slug>` writes both. `labctl validate` fails a folder that isn't listed, a list entry with no
  folder, and a folder still named `NN-<slug>`. Renaming a lab renames its folder and its list line,
  and keeps the old id in `aliases:` ([LAB_FORMAT.md](LAB_FORMAT.md)).
* Node names MUST be short and role-based: `r1`, `pe1`, `p1`, `rr1`, `spine1`, `leaf1`, `ce1`, `h1`,
  `gpu1`. They appear in the topology, the README and every command, so keep them stable.
* A file in `solution/` MUST be named after an existing node.
* New labs SHOULD split the solution by task: `solution/task<N>/` holds only the delta for the
  workbook's **Task N.**, so `labctl solve <id> --task N` turns on exactly that task's checks.
  (In a troubleshooting lab, one folder per ticket or fault.) `labctl validate` rejects a `task<N>/`
  with no matching **Task N.** in the README. Older labs with flat `solution/<node>.<ext>` files
  still work.

### 2.1 Series: short labs on one topology

New and converted curriculum labs come in **series**: 3–6
short labs, one idea each, that share one running topology. The exemplars are
`labs/switching/mac/` and `labs/switching/vlans/`.

```
labs/<module>/<series>/
├── series.yaml            MUST   uid, title, level, tags, summary, ipam, tests every lab can run,
│                                 and `steps:`, the step folders in order (ADR-0017)
├── <series id>.clab.yml   MUST   the shared topology
├── configs/<node>.<ext>   the starting configs for lab 1
└── <slug>/                one directory per step, named in `steps:`
    ├── lab.yaml           MUST   title, duration, summary, objectives (id `<series id>-<slug>`),
    │                             checks, and tests only this lab needs
    ├── README.md          MUST   the workbook
    └── solution/task<N>/  MUST   per-task solution
```

* Lab N (the Nth entry in `steps:`) starts from `configs/` plus the solutions of labs 1…N−1, applied in order. Nothing is
  copied, so a fix in an early lab flows into the rest. Each lab numbers its own tasks from 1.
* Solutions MUST be safe to apply twice (`bridge fdb replace`, not `add`): **Next lab ▶** applies
  the current lab's solution again on the way to the next one.
* Each lab's checks MUST fail at its own start (after the earlier labs' solutions) and pass after
  its own solution. `scripts/test-labs.sh <series>` tests the whole series on one deploy.
* A series lab's workbook teaches one idea (no word budget since 1.42). Its Scenario
  (2–4 sentences) picks up where the last lab ended. It MUST end with a **`## Security lens`**
  section before Further consideration (except troubleshooting labs): 3–5 bullets on what an attacker could do
  with what was just built, how you'd notice it (a real command), and how you'd stop it.
* Further consideration needs only 2 questions in a series lab. Implementation notes MAY move into a
  "Going deeper" fold.
* `## Introduction` (§4.1) in a series: the first lab of the module carries the protocol's full story
  (what it is, the problem it solves, where it came from). Each later lab opens with a short recap
  of it, a few sentences that point back at that lab, and then the background of its own topic, so
  the same story isn't told ten times.
* `labctl start <series> [--at N]`, `labctl next`, and `labctl status` (shows the lab a series is at).

### 2.2 Reading lessons: plain English, no lab

Module `start-here` opens the course with **reading lessons**: a concept explained in plain
English with a diagram, before the learner touches a router. Every module opens with one
(`primer`), and a module adds more **concept lessons** where its labs need them. Each is a
`reading-<slug>` folder, listed in the module's `labs:` right before the first lab that uses it;
moving it is moving its list line. For example, `ospf/reading-lsas-lsdb-and-spf` is listed just
before `lsdb-spf`. A concept lesson covers one cluster of ideas in depth (e.g. LSA types,
the LSDB and flooding). A reading lesson is a folder
like any lab, with `type: reading` in `lab.yaml`:

```
labs/start-here/what-a-network-is/
├── lab.yaml     MUST   type: reading, title, level, duration, summary, objectives
└── README.md    MUST   the lesson
```

* No `topology`, `checks`, `tests` or `solution/`: there is nothing to start (`labctl start`
  refuses), so the UI hides the lab controls, shows the lesson full width and ends it with
  **Mark as read** and **Next ▶**.
* A process the lesson describes step by step (flooding, a handshake, a negotiation) SHOULD get a
  ` ```show ` card with a `stage:` (§6.1 "Stages") next to its diagram: the learner can step through
  it. Every `show` card in a reading lesson MUST have a stage.
* README: one H1, at least one ` ```mermaid ` diagram, `## Introduction` as its first section (as in
  §4.1, from 1.44), and these sections, in this order, at the end:
  `## Summary` with `### Key terms` (as in §4.1, from 1.43),
  `## Check your understanding` (3–5 questions the learner answers in their head, each with its
  answer in a fold) and `## Where you'll see this` (the lab ids where the idea comes back). The
  `objectives` in `lab.yaml` are shown above the lesson, as for labs.
* Plain English first: everyday analogies, define each term the first time it appears. Readers are
  both newcomers and people going deep: the plain path comes first, detail goes in "Going deeper"
  folds. No total word budget (1.42): depth and the reasons why come first. Paragraphs and list items
  have 150 words at most (`labctl validate` checks).
* Commands and real output are welcome, in this order: the concept first, then the command, then
  every option and argument explained (a list or table), then the output read field by field. A
  command never stands in for the idea. Say where the learner runs it ("you run this in
  `<lab-id>`"); a reading lesson starts nothing itself.
* Real examples (a real rule, CVE, configuration or capture) are welcome when they are sourced.
  Questions test the method (how to find, read or decide), never recall of one specific rule id,
  CVE number or command flag.
* Every `show` card tells a story a newcomer can follow: every line means one thing, numbers are
  measured or sourced, table cells are explained, and the last step says what happened in the end.

## 3. `lab.yaml` contract (summary)

Full reference: [LAB_FORMAT.md](LAB_FORMAT.md). A workbook lab MUST set:

```yaml
id: bgp-03-best-path
title: BGP best-path selection           # sentence case, no lab number
module: 08-bgp                           # see §9 for module ids
order: 3
level: intermediate                      # foundation | intermediate | advanced | expert
duration: 60                             # minutes, honest estimate
tags: [bgp, best-path, local-pref, med]
summary: One sentence for the lab list. Says what the learner will be able to do.
objectives:                              # 3–6, each observable and graded
  - Predict the best path using the BGP decision process
# the topology is <id>.clab.yml next to lab.yaml (LAB_FORMAT.md); every node MUST have a
# position in its annotations file (see §8.4); write both with: labctl clab <lab> --write
checks: [...]                            # §7
tests: [...]                             # SHOULD: one-click traffic scenarios (§7.3)
ipam: [...]                              # SHOULD: every prefix in the addressing table (§8.2)
names: off                               # MAY: only in labs that teach name resolution (§8.2)
```

## 4. README.md structure

The README is GitHub-flavored Markdown rendered in the Workbook panel. ```` ```mermaid ```` diagrams
are drawn (§6.3). Raw HTML (except `<details class="deeper">` folds) and images are **not** rendered;
MUST NOT be used.

### 4.1 Required outline, in this order

```markdown
# <Title>                              exactly one H1, same as lab.yaml title
                                       (the UI shows lab.yaml objectives under it)
## Introduction                        MUST (from 1.44), first: what the protocol or technology is,
                                       the problem it solves, where it came from, where this lab fits
## Before you start                    MAY: prerequisite labs, one line each
## Scenario                            the story, the starting state, the goal
<addressing table>                     MUST: every node, loopback, AS/role, interface addressing

## Concepts for this lab               MUST (from 1.14): teach what the tasks use (§1.2 Teach it here);
                                       troubleshooting labs teach the method and the protocols, never the faults

## Part 1 — <Concept>                  2–6 parts; one concept each
<explain → show in action → task(s) → observe>

## Part N — <Concept>

## Implementation notes                SHOULD: SR Linux vs FRR vs RFC differences you observed
## Summary                             MUST (from 1.43): 5–8 bullets that restate what to remember,
### Key terms                            then a | Term | Meaning | Taught in | table of 6–12 terms
## Verify                              MUST: the console block `labctl check <id>`
## Further consideration             MUST: 3–5 open design questions
## Reference                           MUST: RFC sections and vendor docs the lab relies on
```

The UI shows the `objectives` from `lab.yaml` in a box under the title ("In this lab you will"), and
the VS Code guide shows them too, so a README doesn't repeat them. Troubleshooting labs and drills don't
show them, because an objective can name the fault. Write them as things the learner
can do afterwards ("Read FRR's best-path reason"), not topics ("BGP"). `## Summary` adds nothing new:
each bullet restates a point the lesson made. Each key term's Meaning matches the lesson's own
definition, and *Taught in* names the Part or section. `labctl validate` warns when `## Summary` or
its `### Key terms` is missing or misplaced (an error once every lesson has them).

**`## Introduction` comes first (1.44; user: "a background introduction, then start talking about
implementation stuff").** Before any scenario or command, in plain words and in depth: what the
protocol or technology is and the problem it solves, where it came from (the real problem or event
that made it exist, and the design decision it led to), and where this lab fits in its module. Every
fact is sourced in `## Reference`, as everywhere else. Within a series, only the first lab tells the
full story (§2.1). History that explains one specific mechanism ("the name Active made sense once")
needs that mechanism taught first, so it goes in a "Going deeper" fold inside the Part that teaches
it, not in the Introduction. There is no closing `## Background` section any more. For now an
Introduction carries no ` ```play ` or ` ```show ` blocks: a narrated backstory stays in Part 1,
right after the Introduction, and the Introduction points to it (main, Jan 1; to revisit as a
"Part 0" clip when video production resumes, since the recorder counts only Parts). `labctl
validate` warns when `## Introduction` is missing or isn't the first section (an error once every
lesson has one).

Optional sections: `## Before you start` (prerequisite labs, one line each), right after the
Introduction, and `## Clean up` (only if the lab changes something outside its own nodes, which is
rare).

`## Reference` lists each source as a plain link with what it was used for, e.g.
`- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): the decision process (Part 2)`.

### 4.2 Inside a Part

Each Part follows **why → how → show → predict → do → observe → explain** (§1.1):

1. **Why:** the problem this part of the protocol solves, in one paragraph. Start from a situation
   the learner can picture ("two routers on a LAN both think they should flood…").
2. **How:** the mechanism, precisely: the state machine, message fields, algorithm or table involved.
   Use a short table or ASCII sketch where it helps. Cite the RFC section.
3. **Show** it with a `show` block (§6) when packets or state move between nodes.
4. **Predict** (SHOULD): before the task, ask what the learner expects to happen and why.
5. **Do**: one or more tasks, each starting with a bold label on its own paragraph:
   `**Task 3.** Lower the hold timer on the peer group to …`. Tasks are numbered continuously
   across Parts (Task 1 … Task N), so the Checks panel and the text can refer to them.
6. **Observe**: tell the learner exactly what to look at to confirm it worked: a show command, a
   capture preset on a named link, a Tests scenario, the Flows panel. Name the field or line.
7. **Explain what happened:** connect the observation back to the mechanism. Why did the state change
   in that order? What would have happened with a different value? This paragraph is mandatory; a
   Part that ends at "it works" has not taught anything.
8. MAY end with a `> **Think about it:** …` blockquote: a question the lab does not answer.
9. **Check:** close the Part with 1–3 ```` ```quiz ```` questions on what it taught (§6.7), except in
   troubleshooting labs.

Configuration SHOULD be the smaller share of a Part. If a Part is mostly code blocks, split the
mechanism out or cut config the learner already practiced in an earlier lab.

### 4.3 Writing rules

* Write to an experienced engineer re-learning the topic: precise, no filler, no marketing.
* Every command MUST be real and copy-paste correct for the platform version in `images.yaml`
  (SR Linux 25.10, FRR 10.4, Alpine host tools). Never invent CLI. If unsure of a syntax, verify it on
  a running lab before publishing (`labctl exec <lab> <node> '<cmd>'`).
* Refer to UI elements by their on-screen names in **bold**: **Tests**, **Checks**, **Flows**,
  **Capture**, the **BGP** capture preset, **IPAM**, **Show in action**.
* Name links as `r1–r2` (en dash) and interfaces as `r1 e1-1`.
* Troubleshooting labs MUST NOT reveal the fault in the README, the check names or the hints.
  Hints may point at *where to look*, never at the answer.
* Math MAY use LaTeX, drawn by KaTeX: `$…$` inline, and `$$…$$` on its own line for a display formula,
  e.g. `$$2^{32-p} - 2$$`. Inline math follows Pandoc's rule: no space just inside either `$`, and no
  digit right after the closing one, so "$5 to $10" stays text. Write `\$` for a literal dollar sign
  that would otherwise pair up.

## 5. Code blocks

Code blocks in the README are interactive: each one gets a node picker and a **⇥ paste** button
that types the block into that node's terminal (the learner presses Enter).

### 5.1 Info string → behavior

| Fence | Paste button | Target node |
|---|---|---|
| ` ``` ` (no language) | yes | guessed (§5.2) |
| ` ```on:r1 ` or ` ```cli r1 ` | yes | **r1**, pinned |
| ` ```bash on:h1 `, ` ```sh on:h1 ` | yes | **h1**, pinned; on a router, its Linux shell instead of the CLI |
| ` ```console `, ` ```text `, ` ```output `, ` ```plain ` | no | — (commands run on your Mac/VM, or sample output) |
| ` ```yaml `, ` ```yml `, ` ```json `, ` ```show ` | no | — |
| ` ```mermaid ` | no | — (drawn as a diagram, §6.3) |

### 5.2 Target node

Authors SHOULD pin every pasteable block with `on:<node>`. An unpinned block targets the last node
name mentioned in the three preceding paragraphs, else the first router, which is fragile.
`on:<node>` MUST name a node in the topology (checked by `labctl validate`).

### 5.3 Content of a pasteable block

The block is typed into the node's **CLI terminal** (sr_cli, vtysh) or, for hosts, bash. So:

* **SR Linux** blocks MUST be a complete candidate session:
  ```
  enter candidate
  set / network-instance default protocols bgp autonomous-system 65001
  commit now
  ```
* **FRR** blocks MUST be complete vtysh input: `configure terminal` … `end`, then any `show` lines.
* **Host** blocks are bash; use the host tools (§8.5).
* One block = one node. Repeating a change on a second node is a second block (pinned to it) or the
  instruction "Do the mirror image on r2", followed by the values that differ.
* Sample output uses ` ```text ` and SHOULD be trimmed to the lines that matter.
* **Restart steps.** FRR starts a restarted daemon from the saved configuration, so anything the learner
  typed since the last `write memory` is gone after a step that stops or restarts a routing daemon
  (`kill`, `pkill` or `killall` naming an FRR daemon such as `ospfd`, `bgpd` or `isisd` and letting
  `watchfrr` start it again; `systemctl`, `service` or `frrinit.sh` on `frr`). Such a step MUST remind the
  learner to save first: a `write memory` block on that node, or the words `write memory` in the
  sentence before it. `labctl validate` warns (it does not fail) when a runnable block, or inline code in
  the prose, restarts a daemon with no `write memory` (or `copy running-config startup-config`) in the
  40 lines before it. Signals that don't end the daemon (`-HUP`, `-USR1`, `-USR2`, `-STOP`, `-CONT`)
  and ` ```text ` output are not restart steps. The platform never saves for the learner.

### 5.4 Other vendors (` ```vendors ` blocks)

A ` ```vendors ` block placed **directly after** a command block shows the same step on other
vendors' gear. The Workbook draws tabs over the command block: this lab's platform first (runnable,
with its paste button), then one tab per vendor, labeled "not run in this lab" with a link to the
vendor's documentation. The protocol stays the lesson; the tabs help readers who will meet it on
other gear.

````markdown
```on:r3
show network-instance default protocols ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html#ai9j784lwf
```
````

* Keys: `ios-xe`, `junos`, `sros` (also `ios`, `ios-xr`, `eos`). `cmd` may be several lines
  (`cmd: |`) for a short config snippet. `doc` is required and MUST be `https://`.
* **Where:** the commands a learner would look up on their own gear: the key `show`/verify
  commands and the core config of each Part. Not every block; three to six per lab is plenty.
* **Accuracy:** the labs can't run these operating systems, so every `cmd` MUST come from the page
  in `doc`. Find that page by searching the vendor's own documentation site, open it, and check the
  command is on it. **Never build a doc URL by hand**: guessed URLs are almost always dead. If you
  can't find the page, leave that vendor out. (Some vendor sites refuse scripted requests, e.g.
  Cisco answers `curl` with 403, so a status code alone doesn't prove a link is dead.)
* Same meaning only: if a vendor does the step differently (different defaults, no equivalent),
  leave it out rather than show a near miss, or say so in a `# comment` line in `cmd`.
* Not in troubleshooting tickets' fault areas: a vendor's config for the broken feature can hint
  at the fix. Verify commands are fine there.

### 5.5 Web page links

A lab node's web page (Grafana, Prometheus, a load balancer's stats page, a learner's own server) is
declared in `lab.yaml` or `series.yaml` under `web:` ([LAB_FORMAT.md](LAB_FORMAT.md#web-pages-web)),
and a task that needs the page links to it with the `web:` link form:

```markdown
**In the browser.** [Open Grafana](web:monitor:3000) and choose **Dashboards → Routers**.
```

The link renders as a button, grayed until the lab is running, that opens the page in a new browser
tab named after it (one tab per page, reused). Pages are never shown inside PYITE. `labctl validate`
fails a `web:<node>:<port>` link the lab doesn't declare. Rules:

* Link where a task needs the page, not in every Part: the node window lists every declared page anyway.
* Keep the API task and its check: the browser is where the learner looks, the API is what is graded.
* A login the page needs is the lab's own test credential, stated where it is used and kept in the
  lab's config file (never a real password).

### 5.6 Links to other labs and modules

Write another lab's id, an old id kept in its `aliases:`, or a module folder name as inline code, and the UI makes
it a link: `` `platform-linux-stack` `` opens that lab, and `` `tcp` `` opens the module's first lab. The tooltip shows the
title and, for a learner, their progress. Only an exact match links, so commands and file names in code are never
touched. Use this for every prerequisite in `## Before you start` and for cross-references in the text.

## 6. `show` blocks (show in action)

A fenced block with the info string `show` renders as a card with **▶ Live**, **▶ Simulate** and
**■ Stop**. The body is YAML.

### 6.1 Schema

```yaml
title: KEEPALIVE on its interval          # required, shown on the card
text: One sentence on what to watch for.  # optional
live:                                     # optional: animate real packets captured on one link
  link: r1:e1-1                           # required: "<node>:<interface>" of an existing link
  filter: tcp port 179                    # BPF capture filter (tcpdump syntax), or a preset's name: filter: BGP
  match: KEEPALIVE                        # optional, case-insensitive regex on tshark's summary line
  label: KEEPALIVE                        # optional, text on the moving dot (default: decoded message type)
  color: "#2b8a3e"                        # optional
  after: 2                                # optional, for lab tests only: the tasks done when the card plays (below)
  test: false                             # optional, for lab tests only: don't play this card in test-labs --live
simulate:                                 # optional: scripted animation, no lab traffic needed
  - from: r1                              # either from + to (adjacent nodes)…
    to: r2
    label: OPEN AS65001                   # text on the dot; keep it under ~30 characters
    color: "#1c7ed6"                      # optional, default the flow color
    at: 1.8                               # seconds after Simulate is pressed (default 0)
    every: 4                              # optional: repeat every N seconds
    count: 3                              # optional: with every, stop after N sends
    speed: 700                            # optional: milliseconds per hop (default 700)
  - path: [h1, r1, r2, h2]                # …or a multi-hop path
    label: ICMP echo
```

A `show` block MUST have `title` and at least one of `live` / `simulate`.

#### Steps: one caption at a time

For a sequence the learner should follow step by step, give each `simulate:` entry a `caption`. The
card then gets step controls (|◀ ◀ ▶ ▶|, "step 2 of 5"), shows one caption at a time and the tables
that change, and draws on the topology: frames moving along links, chips at link ends (a port's role,
state or setting), links marked down or blocked, and a red ✕ with the reason where a frame is dropped.
It plays one step and pauses; **Next** goes on and **Play** runs the rest. Play lab plays it through.
Use it for what the lab can't run for real (RSTP, DHCP snooping, ARP inspection on a Linux bridge) or
to show a defense before the learner builds it. Nothing in it is protocol-specific: a step is data.

```yaml
title: RSTP when the sw2–sw3 cable fails
text: Simulated. Linux bridges don't run RSTP.
start:                                  # optional: the topology before step 1
  ports:                                # "<node>:<interface>": a chip at that end of its link
    sw3:eth1: {text: "alt · discard", tone: warn}   # tone: ok, info (default), warn, bad, muted
    sw3:eth2: "root · fwd"              # plain text is tone info
  links: {sw3:eth1: blocked}            # either end names the link: up, down or blocked
tables:                                 # optional: tables shown on the card, by title
  "sw3: ports":
    columns: [port, role, state]        # the first column is each row's key
    rows:
      - [eth1, alternate, discarding]
      - [eth2, root, forwarding]
simulate:
  - caption: The sw2–sw3 cable fails.   # required on every step, one or two sentences
    links: {sw3:eth2: down}
    ports: {sw3:eth2: {text: down, tone: muted}}   # null removes a chip
    tables: {"sw3: ports": {set: [[eth2, disabled, discarding]]}}   # set: add or replace by key; del: [keys]
  - caption: sw3's alternate port takes over and tells the root.
    send:                               # frames: the same fields as a timed entry (path or from/to, label,
      - {from: sw3, to: sw1, label: "BPDU: TC", color: "#2b8a3e"}   # color, at, speed)
      - {from: rogue, to: sw1, label: OFFER, color: "#c92a2a", drop: "untrusted port"}   # stops at sw1's port
    ports: {sw3:eth1: {text: "root · fwd", tone: ok}}
    tables: {"sw3: ports": {set: [[eth1, root, forwarding]]}}
```

* Each step shows the state before it, plays its frames, then applies its `ports`, `links` and
  `tables` changes: chips that changed flash, changed rows are marked and deleted rows struck
  through. A step without frames applies at once. Going back rebuilds the state from `start`.
* A dropped frame (`drop: <reason>`) stops just before the last node in its path and leaves a red ✕
  with the reason until the next step. Keep reasons short: "untrusted port", "no binding".
* Chip text is short (under ~16 characters): `root · fwd`, `trusted`, `locked · 1 MAC`.
* 2–8 steps, at most 12. Once one entry has a caption, every entry MUST have one, and frames go under
  `send:`. `start` and `tables` need steps. `labctl validate` checks all of this: nodes, links and
  ends exist, tones and link states are known, and every row fits its table's columns.
* Write `tone: muted`, not `off`: YAML reads `off` as false.
* Captions are prose for a first-timer (§1.2): say what happens and why, in the lab's node names.

#### Stages: a topology of its own

**Status: built 2026-12-06 (`labctl/ui/stage.js`).** A reading lesson has no lab topology, and a lab's
topology is not always the right picture for an idea. A `show` card with a **`stage:`** draws its own
small topology inside the card, from the YAML, and plays its captioned steps there: the same frames,
port chips, link states, drops and tables as above. It sits in the text column, drawn at rest (its
`start` state) until the learner presses **▶ Simulate**; **⛶ Open large** opens the same card in its own
full-size window (`stage.html`), stage on the left and the steps beside it, for big stages.

```yaml
title: One changed LSA floods across the area
text: Step through r4's new Router-LSA reaching every router.
simplifies: One area of point-to-point links, slowed down; Hellos and the SPF run are not shown.   # MUST
stage:
  nodes:                                 # name: [x, y], or {at: [x, y], label, kind}
    r1: [40, 130]                        # x and y in 0-1000; the drawing is fitted to the column
    r2: {at: [250, 30], label: north}    # label: one short line beside the node (24 characters)
    r3: {at: [250, 230], kind: router}   # kind: router (default, a circle), switch, host, or an icon kind (below)
    r4: [460, 130]
  links:                                 # "a-b", {a-b: label}, or {a, b, label, a_if, b_if}
    - r1-r2
    - {r1-r3: cost 10}                   # the label is drawn mid-link (12 characters)
    - {a: r2, b: r4, a_if: eth2, b_if: eth1}
    - r3-r4
start:
  ports: {r4:eth1: {text: awaiting ack, tone: warn}}   # r4's end of the r2–r4 link, by its interface
simulate:
  - caption: r4 floods its new LSA out every interface with a Full neighbor.
    send:
      - {from: r4, to: r2, label: LSU}
      - {from: r4, to: r3, label: LSU}
  - caption: r2 acknowledges it.
    send: [{from: r2, to: r4, label: LSAck, color: "#2b8a3e"}]
    ports: {r4:eth1: null, r2:r1: ok}    # null removes a chip; r2:r1 is r2's end of the r1–r2 link
```

* **Icon nodes** (user, 2026-12-10: a reading can model whatever conveys the point, not only networks).
  An icon node is drawn as a rounded tile with a line drawing, its name and label beside or under it.
  Two ways to get one:
  * `kind:` one of the built-in icons: `phone`, `rotary` (an old desk phone), `operator` (a person
    with a headset), `switchboard`, `exchange` (a central office building), `pbx`, `gateway`, `server`,
    `cloud`, `mux` (a multiplexer or channel bank). The tile's border takes the kind's family color.
  * `icon:` on any node: a built-in icon name, **your own SVG path data** on a 24 × 24 grid (starts
    with `M`, path commands and numbers only, at most 2000 characters; drawn as a 1.6-wide line, no
    fill), or **one or two symbol characters** (an emoji such as `☎` or `📠`; no letters or digits).
    `icon:` wins over `kind:`'s own drawing.

  ```yaml
  nodes:
    caller: {at: [40, 60], kind: rotary, label: caller}
    coil:   {at: [220, 60], icon: "M3 12c1.5-5 3 5 4.5 0s3 5 4.5 0 3 5 4.5 0 3 5 4.5 0", label: loading coil}
    fax:    {at: [400, 60], icon: "📠"}
  ```

  Use an icon when a router circle would mislead (a telephone, a person, a building, a server);
  keep `router`, `switch` and `host` for network devices.
* **Link ends** on a stage are named `<node>:<peer>` (`r2:r1` is r2's end of the r1–r2 link), or
  `<node>:<interface>` when the link gives `a_if`/`b_if` (then only that name). One link per pair of
  nodes.
* Steps follow every rule above: frames run between linked nodes only (a multi-hop `path` follows
  links), and every port, link and node a step names must be on the stage.
* A stage card plays **captioned steps only**: no `live:` (nothing real to watch) and no timed sends.
* **`simplifies:` is required:** one or two sentences on what the picture leaves out or slows down.
  The card shows it after **"Simulated, not real packets."** (every
  simulation says what it simplifies). It MUST NOT contradict the protocol: the steps are still
  faithful in order, names and direction (§6.2).
* **Sizes:** at most 16 nodes and 24 links, nodes at least 36 apart, coordinates 0–1000. A diagram of
  about 450 × 250 fits the column best; place nodes so each link has room for a chip at both ends and
  its label in the middle (about 200 apart for chips like `awaiting ack`). Labels go below a node, or
  on whichever side no link leaves from.
* In a **lab** workbook a stage card is checked against its stage, not the lab topology; use one when
  the lab's own topology can't show the idea. In a **reading lesson** every `show` card MUST have a
  stage or a scene (there is no topology to play on; see "Scenes" below).
* `engine:` (steps computed by a tested function instead of written ones) makes an **engine card**:
  see "Engine cards" below.
* `labctl validate` checks the stage (keys, positions, spacing, sizes, kinds, labels, links between
  known nodes) and then the card's steps against it. Look at the card in the Workbook too: chips that
  cover a link label mean the nodes need more room.

#### Engine cards: computed steps and "what if"

**Status: built 2026-12-08 (`labctl/ui/engine-card.js`; engines `spf.js`, `bestpath.js`).** A `show` card with
**`engine:`** doesn't play written steps: a small, unit-tested engine computes them from the card's
inputs, and the learner can **change an input and run it again**. The card shows **"Simulated, not real packets:"** with the card's `simplifies:`, step controls
(|◀ ◀ ▶ ▶|) and **⟲ Reset**, which puts every input back as the lesson wrote it. After a change, a
**"What changed"** table compares the result with the lesson's own.

* **Reading lessons only.** A what-if next to a running lab, or in a troubleshooting lab, would hand
  out a computed right answer; `labctl validate` rejects an engine card in a lab's workbook.
* An engine card has no `simulate`, `start`, `tables` or `live`: the engine makes the steps. It MUST
  have `title` and `simplifies:` (what the engine leaves out).
* The lesson text around the card MUST agree with what the engine computes for the card as written;
  the module's tests run the lessons' cards through the engine (`labctl/tests/test_spf.py`,
  `test_bestpath.py`).

**`engine: spf`**: Dijkstra's shortest-path tree on the card's stage, one vertex per step (RFC 2328
§16.1, ISO/IEC 10589 Annex C.2): the root at cost 0; each vertex added to the tree offers its neighbors
to the candidate list at its cost plus its link's cost out; a cheaper offer replaces the entry, an equal
one adds its next hops (ECMP), a dearer one changes nothing; the cheapest candidate moves into the tree,
a network before a router at equal cost; next hops per RFC 2328 §16.1.1. The stage shows the tree, the
candidates (the next one marked) and each vertex's cost; beside it, the tree and the candidate list as
tables with next hops. Clicking a link opens its costs (one per direction) and **failed**; **Run SPF
again** recomputes and restarts at step 1. Open large works as for stages.

```yaml
title: "Try it: r1's SPF, then change a cost"
text: Step through r1's Dijkstra run, then click a link to change its cost or fail it.
engine: spf
simplifies: Phase 1 only (routers and one transit network, no stub prefixes); every link passes the two-way check.
spf:
  root: r1                 # required: the router that runs SPF
  protocol: ospf           # ospf (default): "SPF tree", "Candidate List", costs 1-65535
                           # isis: "PATHS", "TENT", "pseudonode", costs 1-16777214
stage:                     # the stage rules above, plus:
  nodes:
    r1: {at: [40, 140], label: root}
    r2: [230, 40]
    lan: {at: [440, 240], kind: switch}   # kind switch: a transit network (OSPF) or pseudonode (IS-IS)
    r3: [230, 240]
  links:                   # the label is the cost, and every link needs one:
    - {r1-r2: 10}          #   both directions 10
    - {r1-r3: "10/40"}     #   out of r1 10, out of r3 40 (drawn as a chip at each end)
    - {r3-lan: 10}         #   to a network: the router's cost into it; out of a network is 0 (RFC 2328 A.4.3)
```

* Nodes are routers (the default kind) and networks (`kind: switch`); no hosts. Two networks are never
  linked directly. Costs are whole numbers from 1 (RFC 2328 Appendix C.3: greater than 0).
* The engine leaves out stub networks and prefixes (Phase 2), the two-way check (a failed link is down
  both ways), areas and the Overload bit: say which of these matter in `simplifies:`.

**`engine: bestpath`**: one router's paths for one prefix, run through the BGP decision process in
FRR's order (FRR 10.4 docs "Route Selection"; `bgpd/bgp_route.c`), numbered as the bgp lessons
number it: 0 Weight, 1 `LOCAL_PREF`, 2 locally originated, 3 `AS_PATH` length, 4 `ORIGIN`, 5 MED
(only between paths whose `AS_PATH` starts with the same AS, unless `always_compare_med`), 6 eBGP over
iBGP, 7 IGP cost, 9a the oldest eBGP path (unless `compare_routerid`), 9b Router ID (the
`ORIGINATOR_ID` if set), 9c `CLUSTER_LIST` length, 9d peer address (lower, as FRR's code decides). A
table has one row per rule and one column per path: a path a rule finds worse is crossed out, the row
that leaves one path "decides" and later rows are grayed. The steps walk the rules one at a time; under
the table, **What if [path] had [attribute] [value]?** answers at once, and changes add up until **⟲
Reset**. The winner line gives FRR's own name for the reason (`Local Pref`, `Peer Type`, …), as
`show bgp` prints it.

```yaml
title: "Try it: edge2's best path, rule by rule"
engine: bestpath
simplifies: Only the attributes the worked example gives; multipath (step 8) is not shown.
bestpath:
  router: edge2                  # required, shown in the heading
  prefix: 198.51.100.0/24        # required
  what_if: [local_pref, as_path, med]   # optional: weight, local_pref, as_path, origin, med, igp_cost, peer
  always_compare_med: false      # optional (bgp always-compare-med)
  compare_routerid: false        # optional (bgp bestpath compare-routerid: skips 9a)
  paths:                         # 2-4 paths
    - name: A                    # required, 12 characters
      via: isp2                  # optional: the neighbor it came from (16 characters)
      peer: ebgp                 # ebgp (default), ibgp or local (originated on this router)
      local_pref: 100            # default 100
      as_path: "65200 65300"     # an eBGP path's starts with the neighbor's AS; {65301 65302} is a set (counts 1)
      origin: igp                # igp (default), egp, incomplete
      med: 0                     # leave out for "no MED" (compared as 0)
      # weight (default 0; 32768 for local), igp_cost, oldest: true, router_id, originator_id,
      # cluster_list (a length, default 0), peer_address (IPv4)
```

* Give only what the lesson gives. If the paths, as written, would need a value the card leaves out
  (IGP cost, which path came first, router IDs, peer addresses), `labctl validate` says which; in a
  learner's what-if the card stops at that rule and says it isn't given, instead of guessing.
* The engine applies each rule to all remaining paths at once; FRR compares two at a time in arrival
  order. They agree except with MEDs from different neighbor ASes among three or more paths (what
  `bgp deterministic-med` addresses): say so in `simplifies:` if a card has such paths.

#### Scenes: pictures that aren't a network

**Status: built 2026-12-19 (`labctl/ui/scene.js`, `labctl/pyite/scene.py`).** Some ideas have no network
to draw: a Git history, a pipeline, a play across hosts, a NetBox table, an API call, a command and what
it prints. A `show` card with a **`scene:`** (instead of a `stage:`) draws one of five generic pictures and
plays its captioned steps on it, with the same controls as every step card (|◀ ◀ ▶ ▶|, Play, one caption
at a time, Open large, side tables, `pdu:` header tables). Pick the type by what the idea is, not by
subject (user, Dec 19). Keep topology cards wherever a network actually matters.

| `type:` | Draw it for | Items a step can name |
|---|---|---|
| `lanes` | rows against ordered columns: pipeline stages and jobs, an Ansible play across hosts, boot order | each cell `<lane>.<slot>`, or your own `items:` |
| `tree` | `layout: graph`: Git commits on one row per branch; `layout: outline`: files, folders, processes | its `nodes` |
| `table` | the card's own `tables:`, drawn as the picture: users and permissions, NetBox objects, ok/changed per host | its tables (by name) |
| `ladder` | parties left to right and messages down the page: API calls, SIP | its `parties` |
| `terminal` | a command, then its output, with the part that matters highlighted | (none: steps use `run:`) |

Every type uses the same **step keys** (all optional except `caption`):

| Key | Does |
|---|---|
| `mark: {item: chip}` | A chip or tone on an item: `"text"`, a bare tone (`ok`, `info`, `warn`, `bad`, `muted`), `{text, tone}`, or `null` to clear it. What changed flashes. |
| `add: [ids]` / `del: [ids]` | Show or remove an item declared with `hidden: true` (a new commit, a new file, a job that starts). |
| `pins: {name: item}` | Move a named pointer: a Git branch or `HEAD` onto a commit; `now` onto a lanes slot (the column that is running). `null` removes it. |
| `send: [...]` | Messages (ladder, lanes): `from`, `to`, `label`, `color`, `at`, `speed`, `drop`, `pdu`, `new`, `tag`, as frames on other cards. |
| `run: {cmd, out, hl}` | Terminal: the command, its output, and `hl:` `{<exact text>: tone}` for the part that matters. |
| `tables:` | `set` / `del` rows, as on every step card (in a `table` scene these are the picture). |

On the scene, any type: **`from:`**, the real run its values come from (below: MUST).

`start:` takes `mark` and `pins`. Every item is declared in the scene, so the picture is laid out once,
from every state the card can reach, and nothing moves between steps.

```yaml
title: One run of site.yml, task by task
text: Each task runs on every host before the next one starts.
simplifies: Four of the play's tasks; the SSH sessions and the module copy are left out.   # MUST
scene:
  type: lanes
  lanes: [srv1, srv2]                       # rows: names, or {name: label}
  slots: [{facts: Gathering Facts}, {key: copy key}, {hello: install hello}]   # columns, in order
  # items: [{id, lane, at: <slot>, span: 2, text, hidden}]   instead of a cell per lane x slot (bars that span)
simulate:
  - caption: srv2's apt run fails, so Ansible takes srv2 out of the rest of the play.
    pins: {now: hello}
    mark: {srv1.hello: {text: changed, tone: warn}, srv2.hello: {text: failed, tone: bad}}
```

```yaml
scene:
  type: tree
  layout: graph                             # one row per branch, commits left to right, in the order listed
  rows: [main, add-r3-peer]
  pins: {HEAD: muted, main: info}           # optional: each pin's tone
  nodes:
    - {id: 8b41d7e, row: main, label: r2 peer}
    - {id: c9d0e12, row: add-r3-peer, parents: [8b41d7e], label: r3 peer, hidden: true}
    - {id: 51ce9aa, row: main, parents: [8b41d7e, c9d0e12], label: "Merge #1", hidden: true}   # two parents: a merge
start: {pins: {main: 8b41d7e, HEAD: 8b41d7e}}
simulate:
  - caption: Ben commits the peer on a branch; HEAD follows him.
    add: [c9d0e12]
    pins: {add-r3-peer: c9d0e12, HEAD: c9d0e12}
# layout: outline (the default) draws an indented tree: nodes [{id, label, parent, hidden}], each listed
# right after its parent or that parent's other children (the order is the drawing's order)
```

```yaml
scene:
  type: table
  refs: {dcim.interfaces: {device: dcim.devices}}   # the device column names a row of dcim.devices: draw an arrow
tables:
  dcim.devices: {columns: [name, role, status], rows: [[r2, router, planned]]}
  dcim.interfaces: {columns: [name, device, mtu], rows: [[r2-eth2, r2, "9000"]]}
simulate:
  - caption: r2 goes live; its eth2 has the wrong MTU.
    tables: {dcim.devices: {set: [[r2, router, active]]}}
    mark: {dcim.devices: {r2: {status: ok}}, dcim.interfaces: {r2-eth2: {mtu: bad}}}   # a row's tone, or per column
```

```yaml
scene:
  type: ladder
  parties: [{script: inventory.py}, {netbox: NetBox API}, {db: PostgreSQL}]   # 2-6, left to right
simulate:
  - caption: The script sends only the field it changes.
    send: [{from: script, to: netbox, label: "PATCH /api/dcim/devices/7/",
            pdu: {proto: HTTP PATCH, body: '{"status": "active"}'}, new: [body]}]
    mark: {script: "status → active"}
```

```yaml
scene: {type: terminal, host: "ben@laptop: router-config", prompt: "$", from: "<lab id>, <tool> <version>"}
simulate:
  - caption: He commits; Git answers with the branch and the new commit's short ID.
    run:
      cmd: git commit -am "Peer r1 with r3"
      out: |
        [add-r3-peer c9d0e12] Peer r1 with r3
         1 file changed, 3 insertions(+)
      hl: {c9d0e12: ok}
      # from: on a run instead, when the steps come from different runs
```

* **A ladder** keeps every earlier message in gray and draws the current step's in orange as it plays
  (user, Dec 19); a `drop:` message stops short with a red ✕ and its reason. Messages go between two
  different parties: mark a party for something it does on its own.
* **A Git graph** draws an edge from each parent: along the parent's row, across in the gap between two
  columns (a branch turns just after its parent, a merge just before the merge commit), then along the
  child's row, so an edge never crosses a commit's label. Branch and `HEAD` chips stack above the commit.
* **A table scene's arrows** run out of the referring row's right edge, along a lane of their own beside
  the tables and into the referred row's right edge: never over a cell (user, Dec 19). The referring
  column's header gets a →. Changed cells are outlined; a deleted row is struck through for its step.
* **A terminal** keeps earlier commands and output above in gray, like scrollback, and highlights only
  the current step's `hl:` text. Output is pasted from a real run and trimmed to what matters; nothing is
  run or fetched. `cmd: ""` (or no `cmd`) carries on the same command's output, for a long run split over
  several steps. A run with only `hl:` (no `cmd`, no `out`) prints nothing: it moves the highlight on the
  output just shown, to read one output field by field without printing it again (#1363); its `hl:` text
  must be in that output. Lines wrap; the box shows the last 18.
* **A ladder message's time:** `time: "+40 ms"` (at most 16 characters) prints the time the message
  leaves at the left of its row, for ideas about timing (BFD against the hold time, RTO doubling, the
  delayed-ACK stall). `late: N` (1–3) makes the message land N rows below where it leaves, so it slopes
  across the messages sent while it is on its way: a CANCEL that crosses the 200 OK. In a ladder with a
  late message every label sits at its message's start, and no message leaves from a row where one
  lands. Both are for ladder messages only; a dropped message never lands, so it takes no `late`. The
  times, like every value, come from the real run.
  ```yaml
  send:
    - {from: proxy, to: bob, label: CANCEL, time: "+900 ms", late: 2}
    - {from: bob, to: proxy, label: 200 OK, time: "+901 ms", late: 1}
  ```
* **Two terminals:** a pair may also be two terminals side by side (user, Dec 19): SR Linux next to FRR,
  a task run with and without `no_log`. Each has an `id:`, and a step's `run:` names the terminal it
  goes to, `run: {srl: {cmd, out, hl}, frr: {cmd, out, hl}}`; a step may run on one or both. Each
  terminal keeps its own scrollback and limits, and its own `from:` (or one on every run it gets).
* **A pair:** `scene:` may be a list of two different types, or two terminals (user, Dec 19): a terminal next to the
  table it changes, a Git graph next to the file it changes. `scene: [{type: terminal, …}, {type: lanes, …}]`.
  The same steps drive both: each key goes to the scene whose item it names (`run` to the terminal, a
  `mark` to the scene that has that item, `now` to the lanes, other pins to the graph), so item names
  must differ between the two, and a message's `from` and `to` must be in the same one. They stack in the
  Workbook column and sit side by side in Open large. `labctl validate` checks each key against the
  scene it targets.
* **Real runs only (MUST, user, Dec 19).** Every value a scene shows comes from a real run, trimmed but
  never invented: each terminal `out:`, table value, ladder message, recap count and Git commit list. A
  lab's scene shows that lab's own run; a reading lesson, which has no lab, takes it from a throwaway run
  in the VM on the pinned image. Write where it came from in **`from:`**, on the scene (any type) or on
  a step's `run:` (one line, 100 characters): `from: tofu-infra-shared-state, OpenTofu 1.13.12`.
  `labctl validate` warns on a terminal scene with no `from:` (on the scene, or on every run). Keep real
  wording too: Ansible's PLAY RECAP lists a failed host with its counts (`failed=1`), not "not run".
* The card's note line says **"Simplified:"** and the card's `simplifies:` (user, Dec 19), which is
  required as on stage cards and says what was trimmed or left out.
* A scene card has no `stage`, `engine` or `live`, no `ports` or `links` in steps, and plays captioned
  steps only (2–8, at most 12). It works in labs and in reading lessons.
* **Sizes:** lanes: 8 lanes, 8 slots, 32 items; slot labels 24 characters, lane labels 16, item text and
  chips 24. Tree: 16 nodes, 4 rows, labels 24. Table: 3 tables, 6 columns, 12 rows at any step, cells 32
  characters. Ladder: 2–6 parties (labels 20), 16 messages (labels 40). Terminal: 12 output lines a
  step, 60 lines in all, 100 characters a line.
* `labctl validate` checks all of this, the same way the Workbook reads it (`scene.py` and `scene.js`
  are tested against each other): types and keys, that every `mark`, `add`, `del`, `pins` and `send`
  names a real item, tones, sizes, that each `hl` text is in its step's output, and table refs. The UI
  test `scene-overlap.spec.mjs` draws every scene card in the course at every step at 1920 × 1080 and
  fails on any two labels covering each other, any arrow or line crossing a label, or a label cut off.

#### Protocol fields: what a packet carries

**Status: built 2026-12-06 (`labctl/ui/pdu.js`, `labctl/pyite/pdu.py`).** A frame can say what is in
it. A moving packet then carries a one-line **tag** of its key fields under its label
(`Hello/Dead 10/40 s · Neighbors 10.255.0.4`), and a step card shows that step's PDUs as compact
**header tables** under the caption: a title row with the protocol and message (and the frame's
source and destination node), then field and value, with the fields this step added or changed marked
like changed table rows. Two frames with fields: two tables side by side; three or more: tabs. It works
on the lab topology, on stages and in the Open large window.

```yaml
simulate:
  - caption: r2 answers with r4 in its neighbor list, so r4 goes to 2-Way.
    send:
      - path: [r2, sw1, r4]
        label: "Hello → 2-Way"
        pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Hello/Dead: 10/40 s, Priority: 50,
              DR: 10.0.10.2, BDR: 0.0.0.0, Neighbors: 10.255.0.4}   # keys in display order
        new: [Neighbors]          # optional: fields to mark as added or changed in this step
        tag: [Neighbors, DR]      # optional: fields for the tag (default: the first three)
```

* `pdu:` is a mapping: `proto` (required, 32 characters: the protocol and message, `BGP UPDATE`)
  and then up to 12 fields, `<name>: <value>`, in the order the table shows them. Names are short
  (16 characters), values a scalar or a list of scalars (shown joined with `, `), at most 40
  characters: abbreviate, it is a compact header, not a dissection. Pick the handful of fields the
  step is about (timers, IDs, flags, sequence and acknowledgment numbers, the prefix), not every one.
* `new:` and `tag:` name fields of the frame's own `pdu` (`tag:` at most 4). The tag is cut with "…"
  past 56 characters, so tag the two or three fields that matter for the moment. `bad:` (2026-12-20)
  names the fields that are wrong, the one a failure lab is about (the Dead interval that doesn't match,
  the MTU too large): the table draws them in red. Every value comes from a real capture of the lab.
  In Play's video mode a card keeps one size through its steps: its tables hold every row they will
  show (rows not shown yet are invisible), its caption and packet area keep their largest step's
  height, and a step's packet fields open once the packet arrives.
* Timed entries (no captions) can carry `pdu:` too: they get the tag (no table, as they have no step
  area).
* Use real values from the lab's configs (addresses, router IDs, timers, AS numbers); when a value is
  abstract in the text (`seq x`), say so (`x (3767359610)`). Quote values YAML would read as numbers
  or booleans when the text matters (`"0x80000005"`, `"on"`). Field names follow the viewer wording:
  source/destination address, port, MAC; never "from"/"to".
* `labctl validate` checks `pdu`, `new` and `tag` (types, lengths, that `new`/`tag` name real fields,
  `new`/`tag` without a `pdu`) and gives the README line of each `pdu:`.

**Live cards** decode real packets into the same compact form: the card asks the capture for
`detail=pdu`, the UI server runs tshark (already in the VM) with `-T ek` and a fixed field list, and
`pdu.py` turns each packet into a few key fields, so each live dot carries a tag the same way. It knows
OSPF (Hello, DB Description, LS Request/Update/Ack, v2 and v3), IS-IS (IIH, LSP, CSNP, PSNP), BGP
(OPEN, UPDATE, KEEPALIVE, NOTIFICATION), LDP (Hello, Initialization, Label Mapping/Withdraw/Release),
ARP, ICMP and ICMPv6 (echo, Neighbor Discovery), DHCP, DNS, TCP (flags, seq/ack, window, options), BFD,
VRRP and PIM (Hello, Join/Prune). Other protocols animate as before, without a tag. The capture also
reports whether the captured interface sent each frame, which places packets that have no IP address
(IS-IS, ARP) on the right side of the link. Nothing changes in the card's YAML.

### 6.2 Semantics and rules

* **Simulate** is labeled "simulated — not real packets" in the UI. It MUST still be faithful:
  right direction, order, relative timing and message names. Use it to explain sequences that are
  too fast, too rare or too slow to watch live (session setup, convergence, failover).
* **Live** captures on the given link while the card is active and animates each packet matching
  `filter` and `match`, so it MUST only be used for traffic that actually crosses that link in the
  lab's current state (say so in the text if a task has to be done first).
* `test-labs.py --live` plays every Live card (Gitea #1492): it puts the lab in the card's state, runs the
  lab tests the card's `text` names (by their exact names, as the Tests panel shows them), captures on
  `live.link` and expects one packet to match. The state is `live.after` when given, else "after Task N"
  in the text, else "in Task N" or "when you run Task N" (N), else "before Task N" (N-1), else the number of **Task N.** paragraphs above the card. A
  card with no named test watches the lab's own traffic, and one whose state comes from a task captures
  while that task is applied. So name the test in the text when the card needs one, and set
  `live.test: false` only for traffic no test can make reliably (a hash-dependent path), saying why in
  the card's text.
* Every node in `from`, `to` and `path` MUST exist; consecutive nodes MUST be directly linked
  (otherwise the dot jumps across empty space). Both are checked by `labctl validate`.
* `live.link` MUST name an endpoint of an existing link. `filter` SHOULD name one of the capture
  presets, so it matches what the learner sees in the Capture panel and each filter is written down in
  one place: `filter: VRRP` stands for that preset's BPF (`proto 112`). The presets are in
  `labctl/ui/protocols.yaml`, one per protocol the course teaches, each with its filter, a one-line
  explanation, its glossary term and the IANA registry or RFC its numbers come from. A name is matched
  exactly, so lower-case BPF keywords (`mpls`, `isis`, `arp`) stay BPF. `labctl validate` fails a
  capitalized one-word `filter` that is not a preset (`filter: VRRPP`), and warns when workbook prose
  names a preset that doesn't exist (**Bogus** preset). Spell out a BPF filter only when no preset
  fits (`udp and dst 239.1.1.1`). Typical `match` values for the most used presets:

  | Preset | Filter | Typical `match` values |
  |---|---|---|
  | BGP | `tcp port 179` | `OPEN`, `UPDATE`, `KEEPALIVE`, `NOTIFICATION` |
  | BFD | `udp port 3784 or udp port 3785 or udp port 4784` | `Up`, `Down`, `Init` |
  | IS-IS | `isis or ether proto 0x8870` | `Hello`, `LSP`, `CSNP`, `PSNP` |
  | OSPF | `proto 89` | `Hello`, `LS Update`, `LS Ack` |
  | VRRP | `proto 112` | — |
  | PIM | `pim` | `Join`, `Register`, `Bootstrap` |
  | LDP | `tcp port 646 or udp port 646` | — |
  | SIP | `port 5060 or port 5061` | `INVITE`, `REGISTER`, `BYE`, `401`, `200` |
  | RPKI-RTR | `tcp port 323` | `Serial Notify`, `Reset Query`, `End of Data` |
  | BMP | `tcp port 11019` (no IANA port; PYITE uses 11019) | `Route Monitoring`, `Peer Up`, `Peer Down`, `Stats` |
  | ICMP | `icmp or icmp6` | `request`, `reply` |

  Workbook prose names a preset in bold, as the Capture panel shows it: "choose the **VRRP** preset".
  In the Capture panel the lab's own protocols come first: presets the workbook names, then presets
  whose name, glossary term, aliases or `tags:` match the lab's `lab.yaml` tags, then the ones its text
  mentions most; every other preset is under **More ▾**.

* Colors: use the shared palette so cards look consistent. Control plane `#1c7ed6` (blue),
  route/state changes `#2b8a3e` (green), data plane request `#e8590c` (orange), reply `#c2255c`
  (pink), errors/teardown `#c92a2a` (red). Omit `color` for the default flow color.
* Keep a card to one idea; 2–8 simulated steps. Put the card *before* the task it illustrates.

### 6.3 Diagrams (`mermaid` blocks)

Many learners understand a picture before a paragraph. A ```` ```mermaid ```` block is drawn in the
Workbook in the UI's theme colors. Use one wherever a picture explains faster than prose. Each Part
SHOULD have at least one diagram or `show` card.

| Type | Use it for | Example |
|---|---|---|
| `sequenceDiagram` | message exchanges in time order | TCP handshake, DHCP DORA, BGP OPEN, PMTUD |
| `stateDiagram-v2` | protocol state machines | BGP FSM, OSPF neighbor states, STP port states |
| `flowchart` | decisions and processes | "near or far?", best-path selection, ACL evaluation |
| `block-beta` | layouts and nesting | encapsulation (headers in wire order), a /24 cut into /26s |
| `packet-beta` | simple 32-bit headers (prefer a §6.6 `header` figure) | a TCP or UDP header |

Rules (each one learned from a diagram that didn't work):

* **Fit the column.** A diagram is scaled down to the Workbook's width, about 500 px. Keep its natural
  width near that or its text becomes unreadable. Short labels; in `block-beta` the longest label sets
  every column's width. Put explanations in the prose or a table, not in the boxes. A diagram never
  shrinks below 75%: anything wider scrolls sideways. Prefer `flowchart TD` to `LR` for chains of
  long labels. In a `sequenceDiagram`, every extra participant and every long message widens it.
* **Names, URLs and emails are safe in labels.** Mermaid reads labels as Markdown and can't draw
  links, so the UI writes dots and `://` as entities before drawing. This covers quoted labels,
  `|edge labels|` and state transitions, so write `www.pyite.lab` normally. Elsewhere (a bare node
  text `A[www.x.lab]`), quote the label.
* **Don't nest `flowchart` subgraphs** to show encapsulation: they stack vertically and the titles
  overlap. Use `block-beta` with spanning rows instead.
* **No spoilers.** A diagram placed before a **Predict** or a task MUST NOT show the answer (a subnet's
  broadcast address, the TTL web sees). Put the answer's diagram in "What happened".
* One idea per diagram, under about 12 elements. Use the lab's node names.
* `packet-beta` rows are 32 bits at 16 px per bit (set by the UI), so a 32-bit header fits.
* `labctl validate` checks the diagram type. Check that it draws in the Workbook panel before
  you finish: a syntax error shows as a red box with the source.
* Static pictures only. For anything that moves on the lab's own topology, use a `show` card.

### 6.5 Play steps (` ```play ` blocks)

**Status: player v1 built (2026-11-24, `labctl/ui/play.js`); recorded narration and
the `zoom`, `capture`, `highlight` and `until` actions added for the narrated videos (2026-12-19); video mode,
`view`, `mark` and `zoom: prev` (2026-12-20); `card`, `show: <title>` and `view: card` (2026-12-21).** Every lab plays without play
blocks: the player builds **auto steps** from the workbook, one per `##`/`###` section (skipping
Before you start, Verify and Reference), and a `**Task N.**` paragraph starts a step that applies
solution task N and runs the checks. Each step reads its prose, focuses the nodes it names and fires
its first `show` card. Add ` ```play ` blocks only where the auto steps tell the story badly: once a
lab has any, they replace the auto steps for that lab.

**Play lab** walks a learner through the lab before they try it: the browser reads the workbook
aloud with captions, highlights the topology, and drives the real lab.
A ` ```play ` block is one step. It is invisible when reading normally; the player stops at each one.

````markdown
r1 and r2 send Hellos every 10 seconds. Once each sees its own Router ID in the other's Hello,
they move to 2-Way.

```play
focus: [r1, r2]
show: next
```

**Task 1.** Bring up OSPF on r2.

```play
say: Now we fix r2. Watch the Checks panel when the solution is applied.
focus: [r2]
solve: 1
check: true
wait: 5
```
````

```yaml
say: One or two plain sentences.  # optional; default: read the text between the previous step
                                  # (or heading) and this one. Captions always show what is spoken.
focus: [r1, r2]                   # optional: highlight and pan to these nodes
view: topology                    # optional, video mode: topology, terminal, checks, capture or card fills the frame
zoom: next                        # optional: enlarge the next figure, diagram, table or code block below for this
                                  #   step; prev: the last one above it, since the previous step; same: the
                                  #   previous play step's (so several steps can mark one figure)
mark: [~, Down, [Init, Two-way]]  # optional: outline the part of the step's visual named here (a diagram state,
                                  #   a figure field, a table cell, matched by its whole text), one entry per
                                  #   spoken sentence: a text, a [list] of texts, or ~ to keep the last one
capture: {link: "r2:eth1", filter: "proto 89"}  # optional: open Capture on that link with this BPF filter, started
show: next                        # optional: run the next `show` card below (live if it can, else simulate), or
                                  #   name a card anywhere in the workbook by its title, so several steps can use it
card: [0, 1, ~, 2]                # optional, with show: step that card with the words, one entry per spoken sentence:
                                  #   its step number (0: its start state), or ~ to stay; the card never plays live
run: next                         # optional: type the next pinned command block below into its node and press Enter
highlight: ["Full/DR", "2-Way"]   # optional, with run: mark these texts in the output run: produced
test: "Ping r1 → r2"              # optional: run a Tests-panel entry by name
solve: 1                          # optional: apply solution task 1 (labctl solve --task 1)
link: {link: "r1:eth1", up: false}  # optional: pull or reconnect a cable (ICD §8.8)
until: {node: r4, cmd: "show ip ospf neighbor", match: "Full/", timeout: 60}  # optional: hold the step until the
                                  #   command's output matches the regular expression (or the timeout, default 60 s)
check: true                       # optional: run the checks after the action
wait: 5                           # optional: seconds to pause after the step (default: until speech ends)
```

Rules:

* Actions run in the order listed above (`zoom`, `capture`, `show`, `run`, `highlight`, `test`, `solve`,
  `link`, `until`, `check`), after the narration starts, so the learner hears what to watch before it
  happens. A zoom, the highlights and the marks last until the next step.
* **Video mode** (`?video=1`, what `scripts/dev/record-lab.mjs` records): one visual at a time fills a
  1920x1080 frame, with a title line over it and the captions under it, and no workbook or other panels.
  The visual is what the step zooms (fitted whole), the terminal its `run:` types into (the output
  alone, large, with its highlights), the topology with the card for `show:`, or what `view:` names; a
  step with none of them keeps the one before. Name a state, field or cell with `mark:` as the narration
  reaches it. In diagrams meant for the videos, lead each label with what it means in plain words and
  give the RFC's name under it (`Two-way` over `2-Way`), and mark the plain label.
* **Show what is being said** (user, 2026-12-20): every step's visual is about its narration at that moment.
  A state change gets the state diagram with the state marked or a card whose table changes; an election, a
  table of candidates and the roles as they fall; a packet exchange, a ladder (`sequenceDiagram`) with each
  message marked as it is read; real values, the terminal with those lines highlighted. Step a card with
  `card:` so each change lands on the sentence that names it. A stage card (or `view: card`) fills the frame
  by itself; a card that draws on the topology sits beside it. Never leave a card's `live:` Hellos running
  under narration about something else: with `card:` the card plays its written steps. A `card:` entry
  `{still: N}` shows step N's result with nothing replayed or lit (an intro that holds before the action).
  A link state `none` draws a link faintly until a step sets it (an adjacency that has not formed yet).
  A card's `video_text:` replaces its subtitle in the videos, where text about the Live and Simulate buttons
  means nothing.
* **Every thing the narration names is lit** (user, 2026-12-20, #1161): a sentence that says "the highlighted
  fields" or "these fields", or names several fields, rows or lines, has a `mark:` entry listing each one (lit
  together, or one more per sentence, staying lit). `labctl/tests/test_play_marks.py` fails a plural sentence
  whose mark names fewer than two. A mark that matches no labeled element marks that text in a terminal or
  code block instead, and is lit again as output arrives, so a sentence can name a line still being printed.
  A table cell is matched by its whole text even with markup inside (code, an abbreviation), a Mermaid subgraph
  title lights its whole box, and a card that redraws its caption, packets or tables lights the sentence's
  marks again. Several steps can mark one figure with `zoom: same`.
* Video-only step keys: `type_at:` (one entry per command of `run:`: the sentence it is typed at, so the
  command lands when the narration reaches it), `label:` (a short chip naming what the zoom shows and where,
  e.g. "show ip ospf database network, on r4") and `think:` (seconds held on a question, with a countdown,
  before the video goes on). A step that zooms a router's `on:` configuration block before the task's
  `solve:` types it into that router's CLI, all but its `commit`; the `solve:` step then shows one pane per
  router it configures, each with its own commit output, and its `type_at: [k]` holds the commits for sentence k.
* Run the checks after the routers have had time to converge: put `check: true` on the step that shows
  the result, or hold it with `until:`, not on the step that applies the fix (a check run 2 s after a
  solve shows a FAIL).
* **Recorded narration** (`scripts/dev/narrate.py`): a step's `say:` text can be pre-rendered with a local
  open-source voice (Kokoro-82M, one voice: af_heart, so animations are timed to one narration); a step
  without a clip shows its captions only (the browser voice was removed on 2026-12-22). Write `say:` lines for listening: whole sentences, numbers and
  addresses as they appear in the captions (the pronunciation pass reads them), no Markdown tables.
  `scripts/dev/record-lab.mjs` turns a played lab into a video. narrate.py runs Kokoro natively on the Mac by
  default (the pyite/tts image's exact pins and model files, checked by sha256; `--vm` renders in the image).
* **Video replay** (`?video=1&replay=1`, 2026-12-20; video mode only, so a learner's Play is unchanged): a video
  recorded with no lab, on the Mac. `record-lab.mjs --capture` makes one quick real run in the VM: it resets the
  lab unsolved and does every `run:`, `solve:`, `check:` and `test:` at the moment the walkthrough would reach
  it, saving the outputs next to the video as `<lab-id>.runs.json` (never committed). `record-lab.mjs --replay`
  then records against the Mac's UI test server: no lab start; a `run:` step shows the saved output in a
  terminal, with its `highlight:`s, and a `check:` the saved results. A step that needs the lab and has no saved
  run stops the recording before it starts, so a video never shows output no real run produced. `link:`,
  `until:` and `capture:` can't be replayed: record those labs in the VM.
  A big lab's video (`video:` in lab.yaml) is recorded the same way with
  `--viewer`: `--capture` starts the lab if needed (and stops it after), opens the viewer of the running lab's
  UI with this checkout's viewer files, and keeps every answer the lab gives while it walks the chapters'
  flows; in replay a question the capture didn't ask stops the recording.
  In replay each command is typed into a CLI frame at the router's own prompt (`A:r1#` on SR Linux, `r2#` and
  its config modes in FRR's vtysh) at about 38 characters a second, then its output scrolls in and the
  highlights light; a `solve:` step types the code block it zooms (faster past 6 lines). Pauses between clips
  are capped at 1.2 s, and a run made after the fix carries the measured wait as a "N s after the fix" label
  instead of silence. The capture pass also decodes every OSPF packet on one router end of each link
  (`--capture-filter`, default OSPF), holding the unfixed lab for 45 s first (`--capture-hold`), so the field
  values on cards can be checked against real packets (`packets`, with `solved_t` splitting before and after).
* The text between steps is what gets highlighted and read, so steps follow the workbook's order:
  one step per idea, usually one or two per Part. A Task's step applies that task's solution
  (`solve: N`), so every lab with Play steps MUST split its solution by task (ICD §2).
* Play starts the lab unsolved if it isn't running, and ends with **Reset and try it yourself**.
  Steps leave every link up by the end.
* `*-troubleshooting` labs have **no** play steps: playing the fixes would give the tickets away.
* `run: next` and `show: next` refer to the next matching block after this step, before the
  following step; `labctl validate` will check that one exists.

### 6.4 Glossary (`labctl/ui/glossary.yaml`)

One shared file explains every acronym and term for a first-timer. The Workbook underlines each
glossary term in prose (not in code, links, headings or diagrams). Hovering or focusing a term shows
its entry, with a link to the lab that teaches it.

* Each entry has `expansion`, `explain` (what it is and what problem it solves, in 2–3 plain
  sentences), `example` (concrete and everyday) and `lab` (the lab that teaches it), plus optional
  `see` (related terms) and `spelled` (other accepted spellings of the expansion).
* Using an acronym that isn't in the glossary? Add an entry in the same change.
* The glossary supports, but doesn't replace, §1.2: still spell the acronym out at its first use in
  the workbook.
* **One acronym, two subjects.** When a term means something else in another subject area (CO is
  Color-Only in networking and Central Office in telephony), the entry keeps its main meaning and adds
  `senses:`, keyed by area id from `labs/areas.yaml`, each with its own `expansion`, `explain`,
  `example`, `lab` (and optional `see`, `spelled`). A lab in that area gets that meaning, in the hover
  and in the §1.2 check; the hover tags a term that has senses with its subject.

  ```yaml
  CO:
    expansion: 'Color-Only'          # networking, the main meaning
    explain: '...'
    senses:
      voip:
        expansion: 'Central Office'
        explain: '...'
        example: '...'
        lab: 'pstn-reading-how-the-phone-network-works'
  ```
* **Several meanings in one subject.** When the same letters mean different things within one
  subject (CE is Customer Edge in MPLS VPNs and Congestion Experienced in ECN; RS is Router
  Solicitation and Route Server), the entry has no top-level `expansion`: it lists `meanings:`, each
  with `expansion`, `short` (one line), `explain`, `example`, `lab`, optional `see` and `spelled`, and
  a `module:` and/or `tags:` hint. A `module:` hint is a module id with or without its number
  (`mpls` or `mpls`; an FRR version's labs share their original's module); `tags:` match the lab's
  `tags`. Write the meanings as separate entries in the list, never as a parenthetical "(in ECN, CE
  means…)" inside one explanation.
  * **Hover:** when exactly one meaning's hint matches the open lab, the tip shows that meaning, with
    an "also means" line naming the others. Otherwise (no hint matches, or several do) it shows the
    term, "N meanings" and one line per meaning: its expansion, `short`, and the lab that teaches it.
  * **§1.2 check:** any listed meaning's `expansion` or `spelled` counts as spelled out.
  * `meanings:` may sit inside an area's sense too; the area picks the sense first.

  ```yaml
  CE:
    meanings:
      - expansion: 'Customer Edge'
        short: 'The customer''s router on a provider VPN link.'
        explain: '...'
        example: '...'
        lab: 'mpls-l3vpn-vrf-pe-ce'
        module: [mpls, bgp, srv6]
      - expansion: 'Congestion Experienced'
        short: 'The ECN mark a congested router sets instead of dropping a packet.'
        explain: '...'
        lab: 'tcp-queues-ecn-ecn'
        module: [tcp, qos, ai-networking, big-labs]
  ```
* **What "at first use" means (`labctl validate`).** The spelled-out form comes before the term's first
  use in the prose, or in the same sentence ("Bidirectional Forwarding Detection (BFD)", "BFD
  (Bidirectional Forwarding Detection)", "BFD, short for bidirectional forwarding detection,"); the next
  sentence, bullet or table cell is too late. Headings, the title, code and the Reference section
  aren't uses. A term inside a compound (ACK in SYN-ACK) isn't a use of it. A miss fails the lab
  (`GLOSS_FIRST_USE_IS_ERROR` in `core.py`).
* **The workbook's own spelling counts.** The §1.2 check also accepts a spelled-out form written in
  the workbook as `Title Case Words (TERM)` or `TERM (Title Case Words)`, when the words abbreviate to
  the term (start with its first letter and hold its letters in order). So a lesson may expand a term
  in a sense the glossary doesn't list, such as TCA as Traffic Conditioning Agreement in DiffServ;
  add that meaning to the glossary too when learners will hover it.
* **Not acronyms.** Capitalized words that aren't terms to teach live in
  `labctl/pyite/not_acronyms.yaml`, not in code: `words` (product names, RFC 2119 keywords, protocol
  keywords such as HTTP methods) and `fields` (protocol field names and values written in capitals,
  such as `IS` in "Extended IS Reachability", `LS`, the EVPN `MAX-ET` tag, IANA block names). Add a
  word there rather than a glossary entry when it names a field, not a concept.

### 6.6 Figures (` ```figure ` blocks)

**Status: built 2026-11-30 (`labctl/ui/figure.js`).** A ```` ```figure ```` block is YAML that the
Workbook draws as a picture in the UI's theme colors. It covers the two pictures Mermaid draws
badly: **packet headers** (`type: header`) and **encapsulation** (`type: stack`), plus **MPLS label
stacks** (`type: labels`) and **addresses with prefix brackets** (`type: address`). Ladders, state
machines and flowcharts stay in Mermaid (§6.3: `sequenceDiagram`, `stateDiagram-v2`, `flowchart`).
Use a `header` figure instead of `packet-beta` for any header with flags, odd sizes or
variable-length parts.

**Headers** are drawn as the RFC bit grid, 32 bits to a row, with the bit ruler on top:

````markdown
```figure
type: header
title: 802.1Q tag, carrying VLAN 20
note: "Layout from IEEE 802.1Q."
fields:
  - {name: TPID, bits: 16, value: "0x8100", about: "Tag Protocol Identifier: where the EtherType was"}
  - {name: PCP, bits: 3, value: 0, about: Priority Code Point}
  - {name: DEI, bits: 1, value: 0, about: Drop Eligible Indicator}
  - {name: VID, bits: 12, value: 20, highlight: true, about: VLAN Identifier}
```
````

| Key | Meaning |
|---|---|
| `title` | MUST. Names the figure (also read by screen readers). Say which header and, if it shows one, which packet. Plain words: no RFC numbers in the title, they go in `note`. |
| `note` | Optional (headers and stacks): one short line drawn small under the title. Use it for the source: `"Layout from RFC 791 §3.1."`, `"Layout from RFC 2131 §2. The options are defined in RFC 2132."` (stacks: `"Encapsulation from RFC 2784."`). Quote it. |
| `width` | Bits per row: 32 (default), 16 or 8. Use 8 to blow up a flags byte. |
| `fields` | In wire order. Each has `name` and exactly one of `bits` or `bytes`. |
| `bits` / `bytes` | A whole number, `var` (variable length), or a range in quotes such as `"46-1500"`. A variable field ends its row with a ragged edge and the next field starts a new row. A long fixed field is drawn shortened (below). `0` marks a field that is in the layout but empty in this packet (a keepalive's data): it is drawn as a dashed row of its own, `no data · 0 bytes` with a `value`, `empty · 0 bytes` without. It must start a row (after a variable field, or where the fields before it fill whole rows). |
| `hex` | Optional, on the figure (not a field): this packet's bytes in quotes, `hex: "03 06 40 00 00 00 00 05"` (spaces, colons and `0x` are ignored). Drawn under the grid as a dump, 16 bytes a row: offset, hex, and the bytes as text (`.` for unprintable), as Wireshark and `tcpdump -X` show them. The bytes of a `highlight` field are highlighted in the dump too, and hovering a byte names its field. Give exactly as many bytes as the fields add up to (with a variable field: at least the bytes before it). Use it instead of inlining the bytes as code next to the figure. |
| `value` | Optional: the value in this packet, shown under the name with the size (`0x63825363 · 4 bytes`). Quote hex (`"0x8100"`): unquoted, YAML turns it into a decimal number (the lint catches it). |
| `short` | Optional: a shorter label when the name doesn't fit its box (`TTL` for Time to Live). A name that doesn't fit and has no `short` gets a letter (a, b, c…). Either way a key under the figure spells it out. |
| `about` | Optional: one plain phrase. Shown when you hover the field, and in the key under the figure for shortened names. |
| `highlight` | Optional: `true` picks out the field the text is about. One or two per figure. |

**Every field shows its size** under its name: in bits for every field up to and including 32 bits
(`1 bit`, `4 bits`, `16 bits`, `32 bits`), in bytes above that (`6 bytes`, `16 bytes`; a larger field
that is not whole bytes stays in bits); a variable field shows
`variable` or its range. With a `value` the line is `value · size`. A field too narrow for that line
shows its value alone if that fits, and its size goes in the key under the figure (`B  Broadcast, 1 bit:
…`); a lettered or `short` field's key entry always gives the size. The hover tooltip gives it too.
Authors write nothing for this: it comes from `bits`/`bytes`.

**Long fields are shortened.** Fields are drawn to scale, except that a fixed-size field whose
whole-row part is more than 2 rows tall (more than 64 bits at 32 bits a row) is drawn 2 rows high, with
an RFC-style zigzag break on both side edges and its real size under its name (`64 bytes`). Hovering
still gives the full size, the byte total under the figure is the true total, and the rows after it stay
aligned. A long field that starts part-way through a row, or ends part-way through one, keeps those
partial rows; only its whole rows in the middle are shortened. This happens by itself: there is no key
for it. (The DHCP message's `sname`, 64 bytes, and `file`, 128 bytes, are drawn this way; so are the
16-byte IPv6 addresses.)

**Stacks** show headers in wire order, outermost first. Give `hops` to show how they change along
a path: each hop is a row, a value that changed since the previous hop is highlighted, and a layer
in `drop` is drawn as "not present" (an 802.1Q tag on an access link, a label popped at the
penultimate hop).

````markdown
```figure
type: stack
title: One packet from pc1 to pc2, hop by hop
layers:
  - {name: Ethernet, bytes: 14}
  - {name: 802.1Q tag, bytes: 4}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "pc1 → sw1", values: {Ethernet: "pc1 → r1 MAC", IPv4: "TTL 64"}, drop: [802.1Q tag]}
  - {at: "sw1 → r1", values: {Ethernet: "pc1 → r1 MAC", 802.1Q tag: "VID 10", IPv4: "TTL 64"}}
  - {at: "r1 → sw1", values: {Ethernet: "r1 → pc2 MAC", 802.1Q tag: "VID 20", IPv4: "TTL 63"}}
```
````

| Key | Meaning |
|---|---|
| `title`, `note` | As for headers. |
| `layers` | Each has `name`; optional `bits`/`bytes` (as for headers), `note` (one short line, shown without hops), `about` (hover), `highlight`, and `group`: consecutive layers with the same group get a bracket labeled with it ("the original frame from h1"). |
| `hops` | Optional. Each has `at` (where on the path: `"r1 → r2"`), `values` (layer name → what to show there) and `drop` (layers not present there). |

**Label stacks** (`type: labels`, added 1.28) draw MPLS and SR-MPLS label stacks, so a lesson never
invents layer names such as "Top label" and "Bottom label, S=1". Each entry is a label number, or a
mapping with `label` (0–1048575) and optional `tc` (0–7), `ttl` (0–255), `name`, `about` and
`highlight`. Entries are top first. The S bit is worked out (1 on the bottom entry only, RFC 3032
§2.1); an `s:` that disagrees is an error.

````markdown
```figure
type: labels
title: A repaired packet for r3 after r1–r2 fails, hop by hop
note: "Label stack entries from RFC 3032 §2.1."
payload: IPv4
hops:
  - {at: "r1 → r6", labels: [16005, 15001, 16003], payload: "dst 10.255.0.3"}
  - {at: "r6 → r5", labels: [15001, 16003], payload: "dst 10.255.0.3"}
  - {at: "r4 → r3", labels: [], payload: "dst 10.255.0.3"}
```
````

| Key | Meaning |
|---|---|
| `title`, `note` | As for headers. |
| `entries` | One stack, drawn to scale as a 32-bit grid: one row per entry (Label 20 bits, TC 3, S 1, TTL 8), its `name` to the left (or `top` / `bottom`), the `payload` as a dashed row under it, and the stack's size (`3 entries · 12 bytes`). |
| `hops` | A stack per hop instead (give `entries` or `hops`, not both). Each has `at`, `labels` (the stack there, top first; `[]` for none) and optional `payload` (what to show in the payload box). Stacks line up from the bottom, so a pushed label appears on the left and a popped one leaves a dashed slot; a label that changed since the hop before is highlighted, and each row ends with the bytes of labels (`+12 bytes`). TC and TTL get a column only when some entry gives them. |
| `payload` | Optional: what the stack carries (`IPv4`). |

**Addresses** (`type: address`, added 1.28) draw an IPv4 or IPv6 address in full (8 groups of 4 hex
digits, or 4 octets) with brackets under it for its parts: a /48 site prefix, /64 subnet and interface
ID; an SRv6 locator, function and argument; an SSM range.

````markdown
```figure
type: address
title: "r2's SID fc00:0:2:1:: split into its fields"
note: "SID format from RFC 8986 §3.1."
address: "fc00:0:2:1::"
parts:
  - {name: Block, bits: 32, group: Locator}
  - {name: Node, bits: 16, group: Locator}
  - {name: Function, bits: 16, highlight: true}
```
````

| Key | Meaning |
|---|---|
| `title`, `note` | As for headers. Quote a title with an IPv6 address in it (below). |
| `address` | The address as written (`"fc00:0:2:1::"`, `192.168.30.70/26`; a `/len` is ignored). Quote IPv6. An IPv6 address that was shortened gets a line saying it is written out in full. |
| `parts` | From the left. Each has `name` and `bits`; optional `value` (shown with the size), `about` (hover), `highlight` (its digits are highlighted) and `group`: consecutive parts with the same group get a second bracket (Block + Node = Locator). Each bracket shows its size and where it ends (`16 bits · /48`); a name too wide for its bracket gets a letter and goes in the key. The parts may stop short of the whole address; the rest has no bracket. A boundary inside a group or octet is drawn as a tick through it. |
| `binary` | IPv4 only: `true` shows each octet in binary under its decimal, so a /26 boundary falls between two bits. |

Rules:

* **Fit the column.** A 32-bit header is about 520 px wide and is scaled to the Workbook column.
  Keep stack values short (`TTL 63`, `VID 20`, `label 16003`): the widest value sets the column.
* **One header per figure.** For a TLV inside a header, draw the header with the TLV as one field,
  then a second figure for the TLV.
* **Use the lab's own values** (its addresses, VLANs, labels) where the figure shows a packet.
* **No spoilers** (as §6.3): a value the learner is about to predict goes in the figure after the
  answer, not before. Troubleshooting labs never show a broken value.
* `labctl validate` checks every figure: the YAML, the keys, sizes that add up to whole bytes, and
  hop names that match layers. Check that it draws in the Workbook panel too.
* **Quote titles and captions with a `: ` in them.** YAML ends a value at a colon followed by a space,
  so `title: The prefix 2001:db8:: is for documentation` breaks the block (`::` then a space). When a
  ```` ```figure ```` or ```` ```show ```` block isn't valid YAML, `labctl validate` names the README
  line of the problem and of the block's fence, quotes the offending line, and says which key to
  quote.
* **Quote a caption, title or other text with a ` #` in it** (`#!/bin/bash`, `packet #100`). YAML
  reads ` #` as the start of a comment, so the card shows only the words before it; the block still
  parses. `labctl validate` fails a ```` ```show ```` or ```` ```figure ```` block with such a value.
* **No key twice in one mapping** (two `caption:` in one step, two `title:`). The Workbook reads blocks
  with js-yaml, which refuses the whole block; `labctl validate` reads ```` ```show ````, ```` ```figure ````,
  ```` ```quiz ````, ```` ```vendors ```` and ```` ```play ```` blocks the same way and reports it.
* Figure text isn't checked for acronyms, so spell them out in the prose around it (§1.2).
* Until a figure is written, mark the place with `<!-- figure: <type> <what> -->`.

### 6.7 Quizzes (` ```quiz ` blocks)

**Status: built 2026-12-06 (`labctl/ui/quiz.js`).** A ```` ```quiz ```` block is one multiple-choice
question, drawn as a **Check your understanding** card. It checks what the learner just learned. It is
not a test: no score, no records, no timer (a test engine is later work).

````markdown
```quiz
question: "r1 and r2 both show 2-Way on the LAN. Why don't they go Full?"
choices:
  - text: "Their Hello timers differ"
    why: "Then they wouldn't become neighbors at all: mismatched timers stop them before 2-Way."
  - text: "Neither is the DR or BDR"
    correct: true
    why: "On a broadcast network DROthers only go Full with the DR and BDR; 2-Way between two DROthers is normal."
  - text: "An MTU mismatch"
    why: "An MTU mismatch stalls them in ExStart/Exchange, after 2-Way, not at 2-Way."
```
````

| Key | Meaning |
|---|---|
| `question` | MUST. One question, in the lab's node names. |
| `choices` | MUST. 2 to 5 choices, shown in the order written (never shuffled), lettered A–E, so text may say "the second choice". |
| `text` | MUST, on every choice. The answer as the learner would say it. |
| `why` | MUST, on every choice: why this choice is right, or why it is wrong. |
| `correct` | `true` on exactly one choice. |
| `multi` | Reserved for questions with several right answers; not built yet, so `labctl validate` rejects `multi: true`. |

Inline Markdown (`` `code` ``, `**bold**`, `*italic*`) works in `question`, `text` and `why`; HTML is
shown as text.

**How it behaves.** Clicking a choice marks it right (✓) or wrong (✗) at once and shows its `why`.
The learner may try the other choices freely. Once the right one is found, every choice shows its
`why`, so the card explains the whole question. Choices are buttons, so the keyboard works (Tab,
Enter, Space), and the verdict is announced to screen readers. The Play lab player doesn't read
cards aloud and skips over them.

**Where.** Close each Part with 1–3 quiz questions on what that Part taught: after "What happened"
and any **Think about it**, before the next `##` heading. In a series lab without `## Part N`
headings, the Part is the `##` section with the Task in it. Reading lessons MAY put one after a
section. Authors MAY add others where they fit.

**Troubleshooting labs and incident drills.** A troubleshooting lab has no quiz blocks: a question
could hint at the fault, and `labctl validate` rejects them. labctl counts a lab as a troubleshooting
lab by its id (`*troubleshooting*`, `tshoot-*`), or by `troubleshooting:` in lab.yaml, which decides first:

| `troubleshooting:` | Faults sealed (#1854) | Play steps (§6.5) | Quizzes |
|---|---|---|---|
| `true` | yes | none | none |
| `drill` | yes | none | allowed, on the process only: a question MUST NOT name or hint at the fault |
| `false` | no | allowed | allowed: the lab is not a troubleshooting lab, whatever its id |

`drill` is for incident drills (k8sops-incident, inc-drill), whose Parts teach a process (declare,
command, communicate, hand over) around a fault the learner still has to find. "Faults sealed" means
labctl takes each node's setup script (`/pyite-init.sh`, `/pyite-radios.sh`) off the node once it ran.
A troubleshooting lab's nodes also have no `exec:` lines of their own in the `.clab.yml`, because the
VS Code extension shows that file: node setup goes in the node's script (an FRR node: an `init:` script).

**Writing good questions:**

* **Test understanding, not recall of trivia.** Ask what happens, which router, why a state is
  reached, what changes if a value changes. Never "which command shows…", a default number for its
  own sake, or an RFC section number.
* **Wrong choices are the real misconceptions**: what a learner who half-understood would pick
  ("the highest priority always wins", "the younger LSA is newer"). No joke answers, and no
  "all of the above".
* **Each `why` is 1–2 sentences**, plain (§1.2): for the right choice, the mechanism; for a wrong one,
  what would really happen in that case. Spell out acronyms in the prose around the card.
* **Packet direction:** say source and destination, or ingress and egress interface, never "from/to"
  (it is ambiguous in a `why`, where the learner has no picture).
* Accurate: every `why` must agree with the workbook text and the RFC. The lab's own values (its
  addresses, priorities, MTUs) make better questions than generic ones.
* **No spoilers:** a quiz closes a Part, after its Task. It never sits before a **Predict** whose
  answer it gives.
* **Troubleshooting labs have no quiz blocks** (`labctl validate` errors): a question, or a wrong
  choice's `why`, could hint at the fault.

`labctl validate` checks each block, with its README line number: the YAML, the keys, 2–5 choices,
`text` and `why` on every choice, exactly one `correct: true`, no repeated choice. The review lint
(`scripts/review-labs.py`) warns about every Part with no quiz, so sweeps can find the gaps.

## 7. Checks and tests

### 7.1 Checks (grading)

Each check runs one command on one node; see LAB_FORMAT.md for fields. For a workbook:

* Every task MUST have at least one check; every objective MUST be covered by a check.
* `name` states the expected end state, in the learner's words, prefixed with the task number:
  `Task 2: r2 has an established eBGP session to r1`.
* Prefer structured output: SR Linux `info from state … | as json` / FRR `… json` with `jq` +
  `equals`. Fall back to `contains` on stable strings (`" 0% packet loss"`).
* End-to-end reachability checks run on hosts with `via: sh`, e.g. `ping -c3 -W1 192.168.2.10`.
* SR Linux data-plane pings MUST run in the default network instance:
  `ip netns exec srbase-default ping …` with `via: sh`.
* `hint` SHOULD name the command that shows the problem, not the fix.
* Checks MUST be deterministic once converged; `labctl check --wait` retries for convergence.
* A check whose end state is slow by design (FRR IS-IS routes: about 30 s, one `lsp-gen-interval`)
  sets `wait:` (seconds, at most 90; LAB_FORMAT.md), so the learner's own Check retries instead of failing.

### 7.2 Fail-before, pass-after

`scripts/test-labs.sh <id>` deploys the lab, expects **every** check to fail, applies `solution/`,
and expects every check to pass. A lab MUST pass it. A check that already passes on the starting
configs grades nothing, so it is reported as `PASSED-BEFORE` and fails the lab. The one exception is a
"baseline" fact the learner is asked to observe: name it `Baseline: …` (or set `baseline: true`).

**Check names drive learner progress.** Start every graded check's name with `Task N: ` (the
workbook's Task number). A task counts as done for the learner once all of its checks pass in one
run, and the lab is done when every task is. `Baseline: …` checks never count. A check without a
`Task N:` prefix counts as a task of its own, which makes the "n/m tasks" count wrong.

### 7.3 Tests (one-click traffic)

`tests:` entries appear in the **Tests** panel as buttons. Each has `name`, `node`, `cmd` and
optional `description`, `trace: true` (highlight a traceroute path on the topology) and `ecmp: true`
(an ECMP or aliasing demonstration, allowed 8 `iperf3` streams instead of 4, §8.6). Use them
for anything the README asks the learner to *run and watch*: traceroutes, steady pings while
breaking something, iperf, `nf-traffic mix`, `nf-srv6 ping`. Long-running tests SHOULD have a
bounded duration (`-c`, `-t`, `timeout 60 …`); the learner can stop any run from the panel.
A test MAY add `record: 2m` (at most `10m`) to record data-plane packets on every link while it
runs, so the learner can replay them in Flows → History afterwards (§8.7).

``` yaml
tests:
  - name: Fetch the page through the firewall
    node: client
    cmd: curl -m 5 http://10.0.0.80/
    record: 1m
```

## 8. Platform conventions

### 8.1 Interfaces

SR Linux `e1-1`, `e1-2`, … (in CLI `ethernet-1/1`, subinterface `.0`). FRR and hosts `eth1`, `eth2`, …
`eth0`/`mgmt0` are management and MUST NOT appear in a lab.

### 8.2 Addressing plan

Unless the topic needs otherwise, use the same plan as the lab builder so labs feel familiar:

| Use | IPv4 | IPv6 |
|---|---|---|
| Router–router link n | `10.0.<n>.0/31` | `2001:db8:0:<n>::/127` |
| Router–host LAN n | `192.168.<n>.0/24`, router `.1`, host `.10` | `2001:db8:<n>::/64`, router `::1`, host `::10` |
| Router loopback i | `10.255.0.<i>/32` | `2001:db8:ffff::<i>/128` |
| SRv6 locator for node i | — | `fc00:0:<i>::/48` |
| SR-MPLS | SRGB `16000–23999`, node SID index `i` (label `16000+i`) | |
| BGP AS | eBGP `65000+i`; one iBGP AS `65000` | |

Record every prefix in `ipam:` with a description (§3).

**Node names come from `ipam:` (#865).** On every FRR and host node, a node's name resolves to its lab
address: a router's to its loopback, a host's to its first address in `ipam:`, and every address also
answers to `<node>-<iface>` (`r1-eth2`, `r1-lo`). So `ping h2` and `ssh srv1` cross the lab's own links,
firewalls and faults. Names never reach the management network, and a name the lab doesn't define
resolves nowhere. A node missing from `ipam:` has no name, so list every node a task reaches by name.
Lab configs MUST NOT write lab names into `/etc/hosts` themselves. A lab that teaches name resolution
(its own DNS server, `/etc/hosts`, `resolv.conf` or `nsswitch.conf` as the subject) sets `names: off`
in lab.yaml (a series: series.yaml) and writes what it teaches in its configs. Details:
[LAB_FORMAT.md](LAB_FORMAT.md#node-names-names).

### 8.3 Platform choice

SR Linux for data-center, EVPN-VXLAN and gNMI labs. FRR for MPLS, LDP, SR-MPLS, TI-LFA, SRv6 and
anywhere Linux data-plane visibility helps. Hosts (`kind: host`) for traffic and SRv6 end systems.
Mixed labs are welcome when the point is interoperability.

### 8.4 Layout

Every node MUST have `pos: [x, y]`. Draw the network the way an engineer would on a whiteboard:
traffic flows left to right, core in the middle, hosts at the edges, spines above leaves, about
150 px between neighbors. Use `label` for the role or AS (`AS65001`, `RR`, `spine`).

### 8.5 Host tools

| Tool | Use |
|---|---|
| `nf-traffic ping/probe/web/dns/iperf/udp/mix/stop` | low-rate client traffic; `probe` for ACL tests |
| `nf-srv6 encap/inline/end/dx4/del/show/ping` | host as SRv6 source (H.Encaps/H.Insert) and endpoint (End.DT4/DT6/DT46, End.DX4) |
| `traceroute -n -q1 -w1`, `mtr`, `iperf3`, `curl`, `scapy`, `tcpdump`, `socat` | as usual |
| `iperf` (2.x) | multicast sender/receiver (`iperf -s -u -B 239.1.1.1`, `iperf -c 239.1.1.1 -u -T 8`) |
| `rdisc6`, `ndisc6` | send router/neighbor solicitations and print the replies (IPv6 ND labs) |
| `stayrtr` | RPKI-to-router server fed from a local VRP JSON file (`stayrtr -cache /path/vrps.json -checktime=false`) |
| `gnmic` | gNMI client for SR Linux (capabilities, get, set, subscribe) |

Hosts listen on `$NF_LISTEN` (default tcp 22/80/443, udp 53) and run an iperf3 server.

### 8.6 Traffic budget

PYITE is a learning environment on a shared VM, not a load tester. Use the **least traffic that
makes the mechanism visible**: a blackhole, a queue, a policer or a failover shows up at a few
Mbit/s just as clearly as at line rate, and floods starve every other lab's control plane.

| Generator | MUST |
|---|---|
| `iperf3` / `iperf` client | pass an explicit `-b` of at most `20M` per stream (`-b 0` means unlimited and is not allowed); `-P` at most 4, or at most 8 (and `-b` × `-P` at most `40M`) in an ECMP or aliasing demonstration (below) |
| duration | `-t` at most 10 s in `checks:` and `tests:` (they repeat under `--wait`), at most 60 s in the README |
| `ping` | no `-f`; `-i` no smaller than `0.05` (20 packets/s) |
| `nf-traffic` | rate at most `20M` (its defaults are already within budget) |
| `hping3`, `scapy` loops | no flood modes; send counted, paced packets |

**ECMP and aliasing demonstrations.** Linux hashes each TCP socket onto one next hop at random, so a
split of a few flows across equal-cost paths (ECMP) or across the VTEPs of an Ethernet segment
(EVPN aliasing) is a set of coin tosses: with four flows every one of them lands on the same path in
one run of eight, and the demonstration looks broken. A test or check whose purpose is to show flows
spread across equal paths MAY run up to 8 streams: mark it `ecmp: true` (§7.3). A README code block
MAY run up to 8 streams only when its command is exactly that of a test or check marked `ecmp: true`
in the same lab or its series ("Run *X* from Tests (or below)"). Nothing else gets the exception.

``` yaml
tests:
  - name: "Multi-flow ECMP test h1 → h2 (8 flows, 5 s)"
    node: h1
    cmd: iperf3 -c 192.168.2.10 -b 5M -P 8 -t 5
    ecmp: true
```

Grade outcomes, not performance: a check asserts that data arrived (`.end.sum_received.bytes` above
a threshold), that loss is below a bound, or that a counter moved, never a throughput figure or
"zero retransmits", which depend on how busy the VM is.

`labctl validate` enforces this table on `checks:`, `tests:` and README code blocks. As a backstop,
the host iperf3 server runs with `--server-bitrate-limit 50M/2` and aborts any test above it.

### 8.7 Flow history

Learners can look back at traffic they didn't watch live. The Flows panel has a **History** view:
a timeline with one tick per packet over the last 5 minutes, and a filterable list of decoded
packets (time, link, protocol, from → to, summary). Clicking a packet or pressing **Replay** sends
it across the topology. **⤓ pcap** downloads everything recorded, for Wireshark.

* **Control plane, always on.** From the moment a lab starts, every link records ARP, STP, LLDP,
  LACP, OSPF, IS-IS, BGP, LDP, BFD, PIM, IGMP, VRRP, RSVP, DHCP, DNS, NTP, ICMP, SNMP, Kerberos and
  LDAP packets (a ring of 4 × 1 MB per link). That's enough to replay an adjacency forming, a DORA
  exchange or a traceroute after the fact. Workbooks MAY say so: "missed it? open Flows → History".
  Which protocols, and how each is summarized and drawn, is one descriptor per protocol
  (`labctl/pyite/decoders/`).
* **Bulk streams, always on.** Syslog (514) and flow export (NetFlow on UDP 2055, IPFIX on 4739)
  are one-way and can be chatty, so they get a ring of their own (2 × 4 MB per link) and push
  nothing out of the control-plane ring. They get counters and charts, not a ladder: a lab's
  `views: [streams: [syslog, ipfix]]` shows them in the viewer's Experiments tab
  (`GET /api/labs/<id>/streams?proto=syslog|ipfix`).
* **Data plane, on request.** **⏺ Record data 2 min** in Flows, or `record:` on a test (§7.3),
  captures the headers (128 bytes) of every packet on every link, capped at 2 × 4 MB per link.
* Recording follows §8.6: it observes, it never adds traffic.

### 8.8 Link failure drills

Right-click a link on the topology for **Take link down (pull the cable)** and **Bring link up**.
From a terminal, `labctl link <id> <node:iface> down|up` does the same. Down sets one end's
interface down (a Linux end when there is one), so both ends lose carrier, exactly like a pulled
cable. Routing protocols notice through their own timers or BFD, and the link turns red and dashed.

Use it for convergence and failover tasks ("take the r1–r2 link down and watch where traffic
goes"), with flow history (§8.7) to replay what the protocols did. A check can't pull a cable, so
grade the resulting state (a route, a path, a neighbor). Reference solutions MUST leave every
link up.

### 8.9 Switches

A switch is a `host` node with a Linux bridge (`ip link add br0 type bridge`). The UI reads its live
state and shows:

* **On the topology:** a dot at the switch end of each link, colored by STP state (green
  forwarding, amber blocking, blue listening/learning, gray disabled); a blocked link drawn dotted
  amber; a crown on the root bridge; a pulse when a port changes state.
* **In the node window's Switch view** (the default view for switches): the root bridge and the
  path to it; each port's STP state, role, cost, peer and VLANs (native, tagged); and the live MAC
  address table, where new entries flash.
* **In Flows → History:** a frame flooded out of several ports is replayed across all of them at
  once.
* **In the legend and on hover:** the topology's legend box lists only what the diagram shows at
  that moment (node kinds, link states, STP dots, the blocked link, the root crown, VLANs, peering
  chips, traffic, step-card marks), and hovering a link or node explains it ("sw1 eth1: blocking: STP
  turned it off so the network has no loop"). It folds to an ⓘ Legend button (Layers ▸ Legend). A new
  overlay adds its key in `legendHtml()` in `labctl/ui/app.js`, so nothing on the diagram goes
  unexplained.

What the kernel bridge runs for real: classic STP (802.1D, `stp_state 1`, about 30 s to converge,
which is good for watching the states), VLANs and trunks (`vlan_filtering 1`, `bridge vlan`),
MAC learning and aging, and LACP (`bond` mode 802.3ad). Some switch security is real too (Linux 6.8,
tested 2026-11-25): a locked port that drops unknown source MACs, like port security
(`bridge link set dev eth3 learning off locked on` plus static entries), BPDU guard (`guard on`), root
guard (`root_block on`) and a MAC table limit (`fdb_max_learned`). RSTP, MST, DHCP snooping and ARP
inspection aren't available: teach them with step cards (§6.1, Steps) and diagrams.

``` sh
# configs/sw1.sh: an STP root bridge with an access port in VLAN 10 and a trunk
ip link add br0 type bridge stp_state 1 vlan_filtering 1 priority 4096
for i in eth1 eth2; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
bridge vlan add dev eth1 vid 10 pvid untagged; bridge vlan del dev eth1 vid 1
bridge vlan add dev eth2 vid 10
ip link set br0 up
```

### 8.10 Security labs

Security content is defensive: a lab builds a defense, then proves it holds. The security track adds
three things to a lab:

* **A test node:** a `host` node with `role: tester` (workbooks call the node by its part in the story,
  such as mallory). It is drawn as a red diamond, and the **defense tests** are mounted
  read-only at `/opt/defense-tests` (from `security/defense-tests/` in the repo). Each is a short script,
  so the learner can read what it sends; none is explained as a technique to use elsewhere. The scripts refuse eth0, the
  management network, and keep to the traffic budget (§8.6): at most 500 frames a second, 10 000
  frames and 60 seconds a run.
* **Defense tests in the Tests panel:** a `tests:` entry with `defense_test: true`, run on the test
  node. It's shown in red with a "Test your defense" button.
* **Checks that re-run a defense test:** a check with `defense_test: <test name>` runs that test first,
  waits `pause` seconds (default 2, at most 30), then runs its own command. It passes when the
  defense holds, so the check fails at the start and passes after the fix, like any other check.

``` yaml
tests:
  - {name: MAC flood from mallory, node: mallory, defense_test: true, cmd: /opt/defense-tests/check-mac-limit -i eth1 -n 2000}
checks:
  - name: The flood no longer fills sw1's MAC table
    defense_test: MAC flood from mallory
    node: sw1
    via: sh
    cmd: bridge -j fdb show br br0
    jq: '[.[] | select(.ifname == "eth3" and (.state // "") == "")] | length == 0'
```

**The safety line.** Every lab with a test node opens with the same note, added by the UI, so the
workbook doesn't repeat it: *"For this lab only. The defense tests here run inside your lab and nowhere
else. Sending their traffic on a network you don't own, or aren't allowed to test, is illegal."*

The old names still load, so an older lab or pack keeps working: `role: attacker` reads as `role: tester`,
and `attack:` on a test or check reads as `defense_test:`. Write the new names.

### 8.11 Runs: levers, convergence runs and runs declared in data

A lab's Runs tab comes from `views: - runs:` (the full declaration is in the docstrings of
`labctl/pyite/levers.py` and `convergence.py`; `labctl validate` checks it). Two things a convergence run
(`workload: convergence`) can add (#316):

* **`role:` on a lever** tells the verdict what the lever means: `bfd`, `hello`, `spf`, `drain`, `restart`,
  `frr` (fast reroute) or `ldpsync` (LDP–IGP synchronization, RFC 5443). A role-`ldpsync` lever MAY leave
  its commands to the engine: list the routers in `nodes:` and give the choices `"on"` and `"off"` with no
  `cmd`. Each choice then types FRR's `mpls ldp-sync` / `no mpls ldp-sync` under `router isis <instance>`
  (the instance from the node's config file, or the lever's `instance:`) or under `router ospf`, by the
  run's `protocol`. FRR routers only: PYITE's SR Linux (7220 IXR-D2L) has no LDP.
* **`watch_routes:`** (optional, at most 8 `{node, dst}`, FRR routers) adds core routes to "back as
  before": each is read with `show ip route <dst> json` (protocol, metric, next hops, labeled or not)
  before the fault, just before the repair and about once a second after it. With `after_repair:` the run
  keeps probing until each is as it was, and the verdict says when each came back. Use it where the probe's
  own ends don't show the recovery: the routes between the PEs' loopbacks while the IGP holds a repaired
  link at its maximum metric. Runs without it behave as before.
* **`before_fault:`** on a knob's choice (`{seconds: N, cmd: {router: [lines]}}`, N from 0.1 to 30) types those
  lines into each router's CLI N seconds before the fault, after the network has settled, for work that begins
  just before a change has taken effect. The event strip marks when they were sent (a dashed mark left of the
  fault line, and a `−N s` row in the event list), with the CLI's refusal if it refused them. The choice's own
  `cmd` is the state before them: applied with the levers and typed again right after the repair, so the next
  run starts from it. Runs without it behave as before.

```yaml
views:
  - runs:
      workload: convergence
      protocol: isis
      probe: {node: h1, dst: 192.168.2.10}
      after_repair: 90
      watch_routes:
        - {node: pe1, dst: 10.255.0.3}     # pe2's loopback, seen from pe1
      levers:
        - {id: fault, kind: fault, default: cut, choices: [{value: cut, label: "Pull pe1–p1", fault: cut, link: "p1:eth1"}]}
        - id: sync
          label: LDP–IGP sync on the core
          role: ldpsync
          nodes: [pe1, p1, p2, pe2]
          default: "on"
          choices: [{value: "on", label: "On"}, {value: "off", label: "Off"}]
```

#### Runs declared in data (`workload: probes`, #1476)

A lab whose experiment fits neither traffic classes (QoS) nor a convergence run declares its own: commands
at set times (`steps`), commands run once or again and again during the window (`probes`), how each
probe's output becomes named numbers (`metrics`), and the `tiles`, `chart` and `verdict` built from them.
No Python is needed. The full reference is the docstring of `labctl/pyite/probes.py`; `labctl validate`
checks every name, regular expression, JSON path and rule. Levers work as in every Runs lab.

* **Steps** run at `at:` seconds into the window: the marked event (disable a user, start a load, pull a
  route). A step with an `id:` is something a tile can measure from (`since:`).
* **Probes** run `cmd:` on `node:` once, or `every:` N seconds (at most `count:` times, or `until:` the
  first `fail` or `ok`), or `at: end`, after the window (read a log, count records). `ok:` says what
  success is: exit code 0 (the default), `{match: regex}` or `{nomatch: regex}`. Every run records
  `ok`, `rc` and `elapsed_ms` besides its own metrics.
* **Metrics** read a probe's output: `{regex: ..., group: 1}`, `{count: regex}` (lines matching), or
  `{json: path}` into the output's first JSON value (`a.b[0]`, `[*]`, `[name=voice_t1]`, with
  `reduce:` count, sum, min, max or avg over a list). `scale:` multiplies (seconds to ms: 1000).
* **Tiles** turn samples into one number each: first, last, min, max, avg, sum, delta, rate (per second),
  count, ok_count, fail_count, ok_share, first_fail and first_ok (seconds to the first failed or
  successful run), elapsed, or `lever` (a lever's value, usually with `show: false`, for the verdict).
  `skip:`, `scale:`, `share_of:` (a percentage of other tiles), `unit:` and `better: lower | higher`.
* **Chart:** one of `series` (metrics over time; `rate: true` for counters), `bars` (tiles, pinned run
  beside) or `lanes` (per interval, which metric grew most: the path a class took).
* **Verdict:** the first rule whose `if:` holds. Conditions compare tiles, numbers and `pinned.<tile>`
  (`first > 2 * cached`, `ssh_off is missing`), joined by `and` / `or`; a rule naming `pinned.` holds
  only when a run is pinned. `say:` and `why:` fill `{tile}`, `{pinned.tile}` and `{lever.<id>}`. Every
  number in a verdict comes from the run (§6b rule: never a claim the run didn't measure). A run's
  commands are the lab's own, filled only with checked lever values; `%{name}` (curl's `-w`) is left
  as written.

```yaml
views:
  - timeline: dns           # a lab with a protocol ladder too gets two modes in the tab: Runs and the ladder
  - runs:
      workload: probes
      seconds: 6
      levers:
        - {id: delay, label: "Delay on ns1's replies", node: ns1, range: [0, 200], unit: ms, default: 0,
           cmd: "tc qdisc replace dev eth1 root netem delay {v}ms"}
      probes:
        - id: ask
          node: client
          cmd: "dig +tries=1 +time=3 www.pyite.lab @10.0.0.53"
          every: 1
          count: 5
          metrics:
            query_ms: {regex: "Query time: (\\d+) msec"}
      tiles:
        - {id: first, label: "First answer", probe: ask, metric: query_ms, value: first, unit: ms}
        - {id: cached, label: "The four after it", probe: ask, metric: query_ms, value: avg, skip: 1, unit: ms}
      chart: {kind: series, probe: ask, metrics: [query_ms], unit: ms}
      verdict:
        - if: "first > 2 * cached"
          say: "The first answer took {first}; the four after it came from the cache in {cached}."
        - say: "The first answer took {first}, the four after it {cached} on average."
```

The example labs are `basics-dns` (Part 3, the resolver's cache) and, for host state,
`logs-performance-cpu-memory` (Part 3).

##### Set up, measure, put back: the general recipe (#1847)

The same workload carries any lab's experiment of the form "switch the lab to a state, run a workload, read
numbers, compare runs", in any area, with no Python. Nothing in it knows a protocol: commands are the lab's
own, filled only with checked lever values.

* **Levers** are numbers (`range`, `step`, `unit`) or choices (an enum: `choices: [{value: vxlan}, ...]`).
  A lever with no `cmd` is a setting that `setup`, steps and probes read as `{id}`; a choice is filled in as
  its value (an identifier), a number as plain digits.
* **`setup:`** `[{node, cmd, when?, timeout?, ready?}]` runs in order after the levers are applied and before
  the window, on any nodes. A failing item stops the run and shows its output. `ready: N` runs that item again
  every 2 s until it exits 0, for at most N seconds: the state switch's "is it done yet" (a rollout, a
  session up, a daemon listening). `when: {lever: [values]}` runs an item only for those values, so one
  choice lever can run different commands. `timeout:` caps one run (default 120 s).
* **`settle:`** N waits N seconds (0 to 600) after setup, before the window opens.
* **`captures:`** `[{id, node, iface, filter?, label?}]` runs tcpdump on that node's interface from just
  before the window opens to just after it closes (at most two minutes past it). A capture is a probe whose
  one sample has the metrics `packets` and `bytes` (frame bytes), so tiles and charts name it by its id. The
  node's image needs tcpdump (pyite/host, pyite/frr and pyite/linux have it).
* **`restore:`** `[{node, cmd, when?, timeout?}]` runs after every run, also one whose setup or window failed:
  it puts back what the run changed. A restore that fails is reported in the run's commands, not raised.
* **The run's own workload** is a step (`at:` seconds) or a probe; **the measure** is usually one `at: end`
  probe that prints a JSON object, read with `{json: path}`. A probe's `{regex: ...}` reads a value out of
  any output (`ip route get`'s `mtu`); `{count: ...}` counts lines.
* **Derived tiles:** `ratio_of: [a, b]` is tile a divided by tile b (then its own `scale`, 100 for %).
* Setup and restore commands are listed with the levers' commands in the strip; each run keeps them.
* **Compare:** one run per lever value, pinned and compared side by side as every Runs lab does (§6b).

A non-observability example, the shape the Kubernetes area uses (encapsulation mode and MTU):

```yaml
views:
  - runs:
      workload: probes
      seconds: 30
      levers:
        - id: mode
          label: Encapsulation
          default: vxlan
          choices: [{value: vxlan, label: VXLAN}, {value: ipip, label: IP in IP}, {value: none, label: None}]
        - {id: mtu, label: Pod MTU, range: [1200, 1500], step: 10, default: 1450}
      setup:
        - {node: cp, cmd: "kubectl patch ippool default-ipv4-ippool --type merge -p '{\"spec\":{\"mtu\":{mtu}}}'"}
        - {node: cp, cmd: "kubectl patch ippool default-ipv4-ippool --type merge -p '{\"spec\":{\"vxlanMode\":\"Always\",\"ipipMode\":\"Never\"}}'",
           when: {mode: [vxlan]}}
        - {node: cp, cmd: "kubectl -n kube-system rollout status ds/calico-node --timeout=5s", ready: 180}
      settle: 5
      captures:
        - {id: wire, label: "leaf1 eth1", node: leaf1, iface: eth1, filter: "udp port 4789 or ip proto 4"}
      probes:
        - id: perf
          node: cp
          at: 1
          timeout: 60
          cmd: "kubectl exec pod-a -- iperf3 -c 10.244.2.10 -n 20M -J"
          metrics:
            payload: {json: end.sum_sent.bytes}
            retr: {json: end.sum_sent.retransmits}
        - {id: route, node: w1, at: end, cmd: "ip route get 10.244.2.10", metrics: {mtu: {regex: "mtu (\\d+)"}}}
      tiles:
        - {id: payload, label: Payload sent, probe: perf, metric: payload, value: first, scale: 0.000001, unit: MB}
        - {id: wire_b, label: On leaf1's link, probe: wire, metric: bytes, value: first, scale: 0.000001, unit: MB}
        - {id: overhead, label: Wire bytes per payload byte, ratio_of: [wire_b, payload], better: lower}
        - {id: retr, label: Retransmits, probe: perf, metric: retr, value: first, unit: count, better: lower}
      chart: {kind: bars, title: "Payload and what crossed the wire", tiles: [payload, wire_b]}
      verdict:
        - say: "{lever.mode}: {overhead} bytes crossed leaf1's link per byte of payload."
```

The Observability labs that use it: `snmp-scale-poll` (GetBulk max-repetitions; walk time and packets per
walk), `snmp-scale-traps` (loss toward the manager; traps lost against informs lost),
`syslog-pipeline-transport` (loss and UDP or TCP; numbered lines lost), `flow-edge-timeouts` (active and
idle timeouts; records per transfer and the delay to the first) and `flow-edge-sampling` (1-in-N sampling;
the error per flow size).

#### Shift runs (`workload: shift`, #1580)

An on-call lab's run is a whole shift: the lab's own player (`play:`) starts a fixed sequence of faults on
one node while the lab's alerting pages people, and when it ends the run reads the pager's log
(`pager:`) for the shift's window and counts what reached a person. The tiles are fixed: `pages`
(notifications to the primary on call), `escalations`, `duplicates` (an alert that had already paged),
`after_hours` (pages in the clock file's quiet hours), `no_action` (marked no action, or not marked and
not an `acted:` alert), `outage_paged` (yes or no: an `outage:` alert paged someone) and `outage_page_s`
(from the outage's fault going in to its first page: a system time, never a target). The pager log is
pyite-pager's (docs/ITOPS_COMPONENTS.md §2.5). The verdict uses the probes grammar over those ids. The player
prints one JSON line per fault as it starts (`{"fault", "label", "node", "ts"}`, plus `"outage": true` on the
real outage) and a last line `{"shift", "start", "end", "short"}`; the faults
become the run's steps and the pages a series over the shift. `record:` (optional) appends each run's
tiles as one JSON line on the pager's node, for the lab's checks. The full reference is the docstring of
`labctl/pyite/shift.py`.

```yaml
views:
  - runs:
      workload: shift
      seconds: 960                 # the most the play may take (60 to 1800)
      measured_on: "pyite-pager's log on mon"
      play: {node: mon, cmd: "oncall-shift play --json"}
      pager: {node: mon, log: /var/log/pyite-pager.jsonl, clock: /var/lib/oncall/clock.json}
      outage: [ShopDown]
      acted: [ShopDown, DiskFilling]
      record: /var/lib/oncall/shift-results.jsonl
      levers:
        - id: alerts
          label: Alert configuration
          node: mon
          default: found
          choices:
            - {value: found, label: "As found", cmd: "oncall-alerts use found"}
            - {value: tuned, label: "Tuned", cmd: "oncall-alerts use tuned"}
      verdict:
        - if: "outage_paged == 0"
          say: "The outage paged nobody: {pages} pages, none of them the shop being down."
        - if: "pinned.pages > 2 * pages"
          say: "{pages} pages against {pinned.pages}, and the outage still paged."
        - say: "{pages} pages; {no_action} of them needed nothing, {after_hours} came in the night."
```

#### One task done two ways (`workload: method`, #1577)

A lab that compares how an operations task went when it was done one way and another (a runbook by hand
in a terminal against a workflow, say) declares `workload: method`. The learner picks the way with a
choice lever that has no commands (it only labels the run), presses Run and does the task. The run
measures it **from system records only**: command logs (JSONL, `{"t", "cmd", "rc", "by"}` per command,
written by the lab's own PROMPT_COMMAND hook), customers' probe logs (ops-probe's JSONL: `{"ts": ISO-8601, "target", "ok", ...}` per
target per round, `target: shop` for its aggregate; field names configurable) and a `drained:` state polled every second. The window closes once the
state was seen on, then off, then `settle:` seconds more, or at `seconds:` (the most it waits, 60 to 1800;
then "not finished"). Tiles: `typed`, `failed` (per `log:` or all), `loss_probes`, `loss_seconds` (per
`customer:` or all), `drained_seconds`, `drained_spells`, `finished`. **Never the learner's time:** no tile,
chart axis or strip text shows the window's length or a countdown, and `labctl validate` refuses one. The
chart is `bars`; the verdict grammar is the one above. The results list each log's commands in order with
their exit codes. Full reference: the docstring of `labctl/pyite/method.py`.

```yaml
  - runs:
      workload: method
      seconds: 900
      settle: 10
      prompt: "Do the task now: drain edge2, then restore it."
      levers:
        - {id: method, label: Method, default: hand, choices: [{value: hand, label: Runbook by hand}, {value: workflow, label: Workflow}]}
      logs:
        - {id: you, label: Typed on ctl, node: ctl, path: /var/log/pyite/commands.jsonl}
        - {id: workflow, label: Run by the workflow, node: git, path: /var/log/pyite/workflow-commands.jsonl, by: workflow}
      customers:
        - {id: cust1, node: cust1, path: /var/log/ops-probe.jsonl, target: shop}
      drained: {node: edge2, cmd: "vtysh -c 'show running-config bgpd' | grep -c 'bgp graceful-shutdown'", match: "^[1-9]"}
      tiles:
        - {id: typed, label: Commands typed, value: typed, log: you, better: lower}
        - {id: lost, label: Probes lost, value: loss_probes, better: lower}
        - {id: done, label: Task done, value: finished, show: false}
      chart: {kind: bars, tiles: [typed, lost]}
      verdict:
        - {if: "done == 0", say: "The task wasn't finished."}
        - say: "Customers lost {lost} probes with {lever.method}."
```

#### Host state (`state:` on a probe, #1477)

A probe with `state:` instead of `cmd:` reads what the host reports, with a fixed command and reader
(`labctl/pyite/hoststate.py`): `units:` (systemd: state, memory and peak in MiB, processor seconds,
restarts, out-of-memory kills), `mounts:` (size, used, use %), `sockets:` (TCP by state, UDP; `{ports:
[...]}` adds one 1-or-0 per port), `load:` (load average, memory available, processors) and `disks:` (block
devices by the name the lab gives them, `sdb`: size, the tree `lsblk -J` reports as text, one line per path
down to a leaf, the devices built on the disk, whether anything on it is mounted, and as a RAID member its
state, the array's missing members and resync %). Metric names
are `<unit>.mem_mib`, `<path>.use_pct`, `tcp.listen`, `load1` and so on. A tile's `rate` of
`<unit>.cpu_s` with `scale: 100` is the unit's share of one processor. State probes also feed the
Experiments tab's **Live** panel, polled every 2 s while the tab is open (`live: false` leaves a probe
out of it). A load the run starts belongs in a unit of its own (`systemd-run --unit=...`), never in a
unit the learner's tasks change.

### 8.12 Provider tabs (`views: - tabs:`)

A lab or series asks for viewer tabs filled by a provider (ADR-0020, `labctl/pyite/tabs/`) by id, in tab order,
each optionally with its options. `labctl validate` checks the ids and options. A troubleshooting lab may declare
only providers marked fit for one; there their answers are evidence: state only, no verdict, no red marks.
A step's own `views:` replaces the series' list, except `tabs:`: a step whose views list no `tabs:` keeps the
series' tabs.

```yaml
views:
  - tabs: [cloud-path, cloud-api]        # or {cloud-routes: {api: api}} for options
```

The Cloud networking providers: `cloud-path` (a flow's hops, each with its deciding entry), `cloud-routes` (one
route table in cloud terms), `cloud-flowlogs` (flow log records) and `cloud-api` (one `tofu apply` as a ladder).
Each provider module's docstring lists its options.

## 9. Curriculum placement

| Module id | Topic |
|---|---|
| `basics` | layers and encapsulation, IPv4 addressing and subnetting, DHCP, DNS |
| `switching` | MAC learning, VLANs and trunks, inter-VLAN routing, spanning tree, LACP, LLDP, L2 security |
| `routing` | IP forwarding, static routes, BFD, IPv6, VRRP |
| `ip-services` | NAT/PAT, ACLs, device management and AAA, NTP, syslog, SNMP |
| `tcp` | TCP connections, reliability, flow and congestion control, ECN, segment size, troubleshooting |
| `ospf` | OSPFv2 and OSPFv3 in depth |
| `isis` | IS-IS in depth |
| `bgp` | eBGP, iBGP, route reflection, policy, path selection, troubleshooting |
| `internet-edge` | RPKI, route leaks, session hardening, BMP |
| `multicast` | IGMP/MLD, PIM-SM, SSM, anycast RP and MSDP |
| `qos` | DiffServ, policing and shaping, queuing and AQM |
| `mpls` | LDP, MPLS forwarding, L3VPN |
| `sr-mpls` | SR-MPLS with IS-IS, TI-LFA, SR policy, Flex-Algo |
| `srv6` | SRv6 locators and SIDs, host-driven SID lists, L3VPN, uSID |
| `datacenter` | leaf-spine, EVPN-VXLAN, multihoming, border leaf |
| `ai-networking` | GPU fabrics, rail-optimized designs, ECMP and congestion signaling |
| `automation` | YANG, gNMI, streaming telemetry, configuration as code (in the Automation area since Dec 20, 2026, with `auto-iac-intro` and `auto-monitoring`) |
| `troubleshooting` | troubleshooting method and a final multi-protocol incident |
| `my-labs` | labs made in the builder |

This table lists the Networking modules. Every module, by area and in course order, is in
`labs/areas.yaml`.

A lab SHOULD say which earlier labs it assumes under `## Before you start`.

Prerequisites are also data (Gitea #1478), so the home page and the lesson can show them. A
`module.yaml` (or one lesson's `lab.yaml`) MAY name what it builds on with `requires:`: module keys,
series names or lesson ids, in any area, one or a list (`requires: [ip-services, security-reading-authentication]`).
A module's `after:` counts as one more. `labctl validate` fails on a target that doesn't exist and on a
cycle (a lesson takes on its module's prerequisites, and a module its lessons'). The lesson page shows
them at the top of `## Before you start`, each marked met (a module: its check-in passed or every lesson
done; a series: every step done; a lesson: done) or not yet. It never blocks the learner. Keep the prose section for the why ("you
should be comfortable with ...").

## 10. AI generation protocol

An AI generating a lab MUST follow this section in addition to everything above.

**Input:** a topic request, this ICD, LAB_FORMAT.md, one complete reference lab, and the node kinds
from `images.yaml`. `labctl prompt "<request>"` assembles exactly that.

**Output:** every file of the lab directory, each preceded by a line `--- <relative path> ---`, and
nothing else (no commentary between files).

**Rules:**

1. Plan before writing: topology, addressing (§8.2), the before/after state, the list of tasks, and
   one check per task. The README is written last, from that plan.
2. Use only commands you are certain exist on SR Linux 25.10 / FRR 10.4 / Alpine. Where you are not
   certain, mark the line with `# VERIFY` in the solution file; a human or a validation run removes
   the marker. Never mark lines in the README.
3. Keep starting configs minimal and correct: everything except the thing being taught works.
4. `solution/` contains only the delta the tasks ask for.
5. Every `show` block obeys §6; every pasteable block obeys §5.
6. Self-check before answering:
   - [ ] every Part answers why and how, and ends by explaining what the learner observed (§1.1, §4.2)
   - [ ] every concept opens with a plain-language idea and has a concrete example (no reference-only tables); jargon defined at first use; detail the lab doesn't use is in a fold; no padding (§1.2)
   - [ ] every mechanism claim cites an RFC section or vendor doc listed under `## Reference`
   - [ ] every task ↔ at least one check, and check names start with the task number
   - [ ] every check would fail on `configs/` and pass after `solution/`
   - [ ] every node name in README, checks, tests and show blocks exists in the topology
   - [ ] every `path` / `from`→`to` in a show block follows real links
   - [ ] addressing table in the README matches `configs/` and `ipam:`
   - [ ] no fault revealed in a troubleshooting lab
   - [ ] all traffic is within the budget (§8.6)

**Acceptance:** `labctl validate <id>` reports no errors and `scripts/test-labs.sh <id>` passes.

## 11. Review checklist (humans)

| | |
|---|---|
| Teaches one topic, 45–90 minutes | |
| Scenario explains the starting state and the goal | |
| Each Part: why → how → show → do → observe → explain what happened | |
| Every mechanism claim has evidence in the lab and a source in Reference | |
| Explanation outweighs configuration | |
| Commands tested on a running lab; pinned with `on:<node>` | |
| `show` cards are faithful and illustrate the next task | |
| Checks: one per task, named by task, fail-before/pass-after | |
| Tests panel covers everything the learner is told to run | |
| Further consideration questions go deep: trade-offs, failure modes, scale, migration | |
| `labctl validate` clean, `scripts/test-labs.sh` passes | |

## 12. Template

```markdown
# <Title>

## Before you start

Finish `<previous-lab-id>`; you should be comfortable with <concept>.

## Scenario

<Two short paragraphs: the network, what works, what does not yet, what the learner will build.>

| Node | Role | Loopback | Interfaces |
|------|------|----------|------------|
| r1 | AS65001 edge | 10.255.0.1/32 | e1-1 10.0.1.0/31 → r2 |

## Part 1 — <Concept>

<Explain the mechanism and why it exists.>

```show
title: <What moves>
text: <What to watch for>
simulate:
  - {from: r1, to: r2, label: "<message>", color: "#1c7ed6"}
```

**Task 1.** <Imperative instruction with the exact values.>

```on:r1
enter candidate
set / ...
commit now
```

Verify with `<show command>`. In **Capture** on the r1–r2 link, choose the **<preset>** preset and
look for <field>.

> **Think about it:** <a question that goes beyond the lab>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check <id>
```

## Further consideration

1. <Design trade-off>
2. <Failure mode at scale>
3. <Migration or operational question>
```

## 13. Change log

| Version | Date | Change |
|---|---|---|
| 1.0 | 2026-11-23 | First version: structure, code-block and show-block contracts, conventions, AI protocol |
| 1.1 | 2026-11-23 | §1.1 teach the why and how; Part flow why → how → … → explain; Reference and Discussion required; Implementation notes; curriculum names |
| 1.2 | 2026-11-23 | §8.6 traffic budget, enforced by `labctl validate` and an iperf3 server limit |
| 1.3 | 2026-11-23 | §1.2 teach, don't recite: plain idea first, relatable, one idea at a time, folds, word budget (linted) |
| 1.4 | 2026-11-23 | §1.2 write for first-timers, an example for every concept; §6.3 diagram width floor, labels with names and URLs |
| 1.5 | 2026-11-23 | §2 per-task solution folders (`solution/task<N>/`), `labctl solve --task N` |
| 1.6 | 2026-11-23 | §1.2 spell out every acronym at first use in each workbook |
| 1.7 | 2026-11-23 | §6.4 shared glossary with hover explanations in the Workbook |
| 1.8 | 2026-11-23 | §8.7 flow history (control plane always, data on request); `record:` on tests |
| 1.9 | 2026-11-23 | §8.8 link failure drills: topology menu and `labctl link` |
| 1.10 | 2026-11-23 | §8.9 switches: live STP, VLAN and MAC table visuals |
| 1.14 | 2026-11-29 | §1.2 "Teach it here" and `## Concepts for this lab` (§4.1); budgets roughly doubled: standalone 6,000, series 2,500, reading 4,000 words, paragraphs 150; §2.2 concept lessons (`NN-reading-<slug>`) inside modules; generated figures (§6.6, coming) |
| 1.12 | 2026-11-24 | §4.1 "Discussion (senior / principal level)" renamed **Further consideration** (validate accepts both while labs are migrated) |
| 1.11 | 2026-11-24 | §2.1 series: short labs on one topology, 1200-word budget, Security lens, idempotent solutions |
| 1.13 | 2026-11-24 | §4.1 migration done: every lab uses **Further consideration**; validate no longer accepts the old heading |
| 1.14 | 2026-11-25 | §6.1 step cards: captioned `simulate:` steps with port chips, link states, drops and tables |
| 1.16 | 2026-12-06 | §5.5 web page links: `[Open Grafana](web:monitor:3000)` buttons for pages declared in `web:` |
| 1.15 | 2026-11-30 | §6.6 generated figures: ```` ```figure ```` `header` (RFC bit grid) and `stack` (encapsulation, hop by hop), drawn by the UI and checked by `labctl validate` |
| 1.17 | 2026-12-06 | §6.1 stages: a `show` card with `stage:` draws its own small topology (reading lessons), with `simplifies:` and an Open large window; §2.2 reading lessons use them |
| 1.19 | 2026-12-06 | §6.1 protocol fields: `pdu:` (with `new:`, `tag:`) on simulated frames puts a tag under the moving packet and header tables on step cards; live cards decode the same compact fields (`detail=pdu`) |
| 1.18 | 2026-12-06 | §6.7 quiz cards: ```` ```quiz ```` "Check your understanding" closing each Part (§4.2 step 9), each choice explains why; checked by `labctl validate`, gaps warned by the review lint; none in troubleshooting labs |
| 1.20 | 2026-12-08 | §6.1 engine cards: `engine: spf` computes Dijkstra's steps on a stage, with what-if (change a cost, fail a link) in reading lessons only |
| 1.21 | 2026-12-08 | §6.1 engine cards: `engine: bestpath`, the BGP decision process in FRR's order, one row per rule, with a what-if selector |
| 1.22 | 2026-12-08 | §8.6 traffic budget: tests and checks marked `ecmp: true` (ECMP and aliasing demonstrations), and README blocks running their command, may use 8 `iperf3` streams, 40M in all |
| 1.23 | 2026-12-08 | §5.3 restart steps: a step that restarts an FRR daemon reminds the learner to `write memory` first; `labctl validate` warns when it doesn't |
| 1.24 | 2026-12-08 | §6.6 figures: optional `note:` under the title (RFC sources move there, out of titles); long fixed header fields are drawn 2 rows high with break marks and their size |
| 1.25 | 2026-12-08 | §6.6 header figures show every field's size under its name (`value · size` with a value); a field too narrow for it has the size in the key |
| 1.26 | 2026-12-09 | §6.6 header figures give every field up to 32 bits its size in bits (`16 bits`); larger fields keep bytes |
| 1.27 | 2026-12-11 | §1.2 word budget: list items count as prose (and each item gets the 150-word paragraph limit); validate and review-labs.py count alike (Q59/Q63/Q68) |
| 1.28 | 2026-12-11 | §6.6 figures: `bytes: 0` (an empty field, drawn dashed), `hex:` dumps on header figures, `type: labels` (MPLS label stacks, one or per hop) and `type: address` (addresses with prefix brackets); invalid YAML in a figure or show block is reported with its README line and a quoting hint (Q62/Q66/Q67/Q70) |
| 1.29 | 2026-12-11 | §6.4 glossary: `senses:` per subject area; `meanings:` for several meanings in one subject (module/tags hints pick one in the hover, any counts for §1.2); an inline "Words (TERM)" expansion counts; not-acronym words and field names are data in `not_acronyms.yaml` (Q65, Q67, Q70) |
| 1.30 | 2026-12-13 | §6.6: a key given twice in one mapping of a workbook block is an error, as in the Workbook's js-yaml (#689) |
| 1.31 | 2026-12-16 | §8.2 node names resolve to lab addresses from `ipam:`, not to management addresses; `names: off` for labs that teach name resolution (#865) |
| 1.32 | 2026-12-16 | §2.2 reading lessons: commands and real output allowed (concept, command, every argument, output); questions test the method, not recall of ids or flags; show cards end with the outcome (user decisions, Dec 16) |
| 1.33 | 2026-12-19 | §6.1 scene cards: `scene:` with five types (lanes, tree as graph or outline, table with arrows between rows, ladder, terminal) or a pair of any two, the shared step keys `mark`, `add`/`del`, `pins`, `send`, `run`; `from:` and the real-runs MUST (validate warns on a terminal without it); checked by `labctl validate` and the scene overlap UI test (user, Dec 19) |
| 1.34 | 2026-12-19 | §6.1 scenes: a ladder message's `time:` label and `late: N` (lands N rows lower, crossing later messages); a pair of two terminals, each with an `id:`, and `run: {<id>: {...}}` (user, Dec 19) |
| 1.35 | 2026-12-23 | §8.11 runs declared in data (`workload: probes`: steps, probes, metrics by regex, count or JSON path, tiles, a series, bars or lanes chart, verdict rules) and host state (`state:` probes, the Live panel); runs and a protocol ladder share the Experiments tab as two modes (#1476, #1477) |
| 1.36 | 2026-12-23 | §2–§2.2: order comes from the `modules:`, `labs:` and `steps:` lists, ids from the module's track plus the folder name, no `NN-` folders (ADR-0017); §6.1 a terminal step with only `hl:` moves the highlight (#1363); §6.5 a play step without a clip shows captions only (the browser voice is removed), and a big lab's video is recorded with `record-lab --viewer` (Dec 22) |
| 1.37 | 2026-12-23 | §8.11 shift runs (`workload: shift`: an on-call shift played, the pager's log counted into fixed tiles; `record:`) (#1580) |
| 1.38 | 2026-12-24 | §6.1–6.2 Live cards are played by `test-labs.py --live`: their state (`live.after`, "after/before Task N", the tasks above), tests named in `text`, and `live.test: false` (Gitea #1492) |
| 1.39 | 2026-12-24 | §8.11 one task done two ways (`workload: method`: a runbook by hand against a workflow, measured from command logs, probe logs and a drained state only; never the learner's time) (#1577) |
| 1.40 | 2026-12-25 | §8.11 host state: `disks:` (block devices: the `lsblk -J` tree, RAID member state, degraded count, resync %), a row per disk in the Live panel |
| 1.41 | 2026-12-25 | §6.7 `troubleshooting: true / drill / false` in lab.yaml: an incident drill (`drill`) is sealed and has no play steps, but keeps process quizzes; troubleshooting labs keep node setup out of `.clab.yml` `exec:` (#1854) |
| 1.42 | 2026-12-26 | §1.2 no total word budget for workbooks or readings (user: "We can discard our word count limits"); the 150-word paragraph limit stays |
| 1.43 | 2026-12-27 | §4.1, §2.2 every lesson ends with `## Summary` and `### Key terms`; lab.yaml `objectives` shown under the title (UI and VS Code guide); history in `## Background` or a fold (textbook pass; validate warns until all lessons have them) |
| 1.44 | 2026-12-31 | §4.1, §2.1, §2.2 every lesson opens with `## Introduction` (what it is, the problem it solves, where it came from, where the lab fits), before Before you start and Scenario; in a series only the first lab tells the full story; the closing `## Background` goes away, and mechanism-specific history moves into a "Going deeper" fold in its Part (user, Jan 1; validate warns until the sweep is done) |
