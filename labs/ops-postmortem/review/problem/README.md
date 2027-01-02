# Problems: what three different incidents share

## Introduction

**What this lab is about.** A postmortem looks at one incident. Some causes sit behind several incidents that looked different when they happened, and each was closed once the service worked again. Problem management is the work that looks across incidents for that shared cause, and keeps going until it is removed; a problem record links the incidents it explains, and that link is what shows a pattern and the problem's full impact ([Atlassian, Problem management](https://www.atlassian.com/itsm/problem-management)).

**The story so far.** `pm-primer`'s Introduction tells where postmortems came from, and `pm-reading-actions`'s where the words incident, problem, known error and workaround came from: the Information Technology Infrastructure Library (ITIL), which began as United Kingdom government guidance in the 1980s ([Wikipedia, ITIL](https://en.wikipedia.org/wiki/ITIL)). This lab's own topic is the cause it finds, a limit on packet size; where the method for finding that limit came from is told in a fold in Concepts, once the mechanism is taught.

**Where this lab fits.** This is the last lab of the postmortem module's review series, after `pm-review-actions`. It answers the one question the review left open, whether anything like this happened before, and hands a known error to the next on-call engineer. `pm-troubleshooting` follows it and ends the module.

## Before you start

- `pm-review-actions`: the postmortem's actions, opened as issues #7 to #9. This lab starts where it ended.
- `pm-reading-actions`, section "Incidents, problems and known errors": the four words this lab uses, with the leaking-roof picture.
- `rb-primer`: what a runbook holds and why. This lab writes one for the team's runbook lint.
- Assumed: how a connection's opening handshake works, and in outline what a routing protocol and a packet header are. Packet size limits are taught here.
- Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own issues, pull requests and files from the earlier labs are replaced by the reference ones. The issue and pull request numbers below are the ones that start gives.

## Scenario

The postmortem for CHG-1014 is written and its actions are open. One question in the review is still unanswered: has anything like this happened before? jo searches the tracker and finds three closed incidents from the last few months, all closed with some form of "we don't know why". A hanging checkout, a flapping Border Gateway Protocol (BGP) session and missing product images look like three different stories.

Today you count the tracker's incidents by a category that shows what they share, read them side by side, prove it on the network with packets of two sizes and a link's maximum transmission unit (MTU), and record it so that the next on-call engineer doesn't start from nothing.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/ops` and `/root/network` cloned, a Gitea token in `~/.config/gitea/token` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5: `netops/ops` (the tracker), `netops/network` (routers, checks, runbooks; `main` protected) | `eth1` `192.168.0.11/24` |
| `mon` | Prometheus, Alertmanager, Loki, the pager; `pm-check` | `eth1` `192.168.0.12/24` |
| `edge1` | FRRouting (FRR) edge router, eBGP to isp1 | `eth1` `.1`; `eth2` `100.64.1.1/31` |
| `edge2` | FRR edge router, eBGP to isp2 | `eth1` `.2`; `eth2` `100.64.2.1/31`, MTU 1500 |
| `core1`, `core2` | FRR site cores, Open Shortest Path First (OSPF) area 0 with the edges | `eth1` `.3`, `.4`; the shop's local area networks (LANs) `198.51.100.1`, `198.51.100.65` |
| `web1`, `web2` | the shop's web servers | `198.51.100.10`, `198.51.100.74` |
| `isp1` | the first Internet service provider (ISP), with cust1 | `eth1` `100.64.1.0/31`; cust1 LAN `203.0.113.0/24` |
| `isp2` | the second ISP, with cust2 | `eth1` `100.64.2.0/31`, MTU 1400; cust2 LAN `192.0.2.0/24` |
| `cust1`, `cust2` | a customer behind each ISP, probing the shop | `203.0.113.10`, `192.0.2.10` |
| `sw1` | the ops switch joining every `eth1` | |

Your Gitea account is `you` (test password in `/root/gitea-login.txt` on ctl). Every link and loopback, with its Internet Protocol (IP) address, is in the IP address management (**IPAM**) panel.

## Concepts for this lab

### Incident, problem, known error, workaround

These four words come from ITIL, a framework for IT service management that started as government guidance (see the Introduction). Atlassian's ITIL guide gives each word a plain meaning:

| Term | ITIL meaning (Atlassian's wording, shortened) | In this lab |
|---|---|---|
| **Incident** | an unplanned interruption to a service, or a drop in its quality | #1, #2, #3: each one bad evening, each closed |
| **Problem** | a cause, or potential cause, of one or more incidents | what made all three happen; you open it as one issue |
| **Known error** | a problem that has been analyzed but not yet resolved | once you have proved the cause on edge2 |
| **Workaround** | reduces or removes the impact of an incident or problem without a full resolution | a runbook that keeps Transmission Control Protocol (TCP) connections working through isp2 |

The split matters because the two kinds of work end at different times. Incident management ends when the shop works again; jo was right to close #1 once the reports stopped. Problem management goes on until the cause is removed.

ITIL 4 splits that work into problem identification (spotting problems, for example in recurring incidents), problem control (analyzing them and documenting workarounds) and error control (managing known errors and raising a change request for the permanent fix). This lab walks you through the first two and hands over to the third: identification in Parts 1 and 2 (a count, then the records read side by side), then problem control in Part 3 (the cause proven) and Part 4 (the workaround written down). Error control is what stays open at the end: a known error waiting for its permanent fix.

### A link's MTU, and what happens to a packet that is too big

**The plain idea.** Every link has a largest packet it carries, its **maximum transmission unit (MTU)**. Ethernet's usual MTU is 1500 bytes. A packet larger than the next link's MTU must be split into fragments or dropped.

**Don't fragment.** Every IPv4 header has a Don't Fragment (DF) flag, and a router may not split a packet that has it set. The TCP packets in this lab carry it: a capture on edge2's `eth2` shows `flags [DF]` on each.

To still find the largest size that fits, the sender uses **Path MTU Discovery**, defined in Request for Comments (RFC) 1191: a router that can't forward a DF packet drops it and sends back an Internet Control Message Protocol (ICMP) message, "fragmentation needed and DF set", with the next link's MTU in it. The sender lowers its packet size and tries again.

**Why it was built this way.** Before RFC 1191, a host sending to a destination off its own network used the lesser of 576 bytes and its first link's MTU. The RFC names two faults with that: it often sends "smaller datagrams than necessary", wasting Internet resources, and it still doesn't prevent fragmentation on paths below 576. Its goal is packets "of the largest size that does not require fragmentation" along the path ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)). The trade-off is the one this lab meets: the method depends on routers sending, and networks delivering, an ICMP message.

**When it fails.** RFC 2923 calls the failure a **black hole** (not to be confused with CHG-1014's blackhole route, which discards packets on purpose). If the ICMP message never arrives, the sender keeps sending packets that are too big, forever. The RFC's symptom list could be a summary of this tracker: pings and small exchanges succeed, and a TCP connection hangs at its first large packet until it times out.

On edge2's circuit there is a worse case than a lost ICMP message: nobody sends one. The two ends of one link disagree. edge2's `eth2` believes the link carries 1500 bytes, so edge2 sees no reason to send "fragmentation needed": the packet fits its own link. isp2's side takes at most 1400 since isp2 moved the circuit onto a tunnel, and it drops the larger packet on arrival. An MTU mismatch on a single link is a black hole that Path MTU Discovery can't see.

A later RFC answers black holes in general: RFC 4821, Packetization Layer Path MTU Discovery. Its abstract describes probing a path "with progressively larger packets", and §2 says it resolves many robustness problems of the classical method "since it does not depend on the delivery of ICMP messages" ([RFC 4821 §2](https://www.rfc-editor.org/rfc/rfc4821.html#section-2)). It runs in the sending host; the workaround in Part 4 works in the router instead, on the TCP connections that cross it.

<details class="deeper"><summary>Going deeper: who wrote the path MTU RFCs, and when</summary>

RFC 1191 was written by J. Mogul of Digital Equipment Corporation's Western Research Laboratory and S. Deering of Stanford University, and published in November 1990. It cites Kent and Mogul's paper "Fragmentation Considered Harmful", a workshop paper of August 1987 ([RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html)).

RFC 2923 (K. Lahey, September 2000) is an Informational RFC that catalogs the problems seen in practice ([RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html)). RFC 4821, the later answer, is by Matt Mathis and John W. Heffner of the Pittsburgh Supercomputing Center (March 2007) ([RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html)).

</details>

### TCP's maximum segment size

Each TCP connection starts with a SYN (synchronize) segment in each direction, and each SYN carries a **maximum segment size (MSS)** option: the largest amount of data, in bytes, that its sender wants to receive in one segment. RFC 9293 §3.7.1 defines it as the effective MTU minus the fixed IP and TCP headers. Each header is 20 bytes without options, so on a 1500-byte link the MSS is 1460. Each side then sends segments no larger than what the other announced.

That gives a router a lever. If edge2 rewrites the MSS in every SYN that crosses `eth2`, both ends send smaller segments, and the packets fit isp2's 1400 bytes without any ICMP at all. This is **MSS clamping**, and the iptables `TCPMSS` target does it. Its manual says it is meant for the case where ICMP "Fragmentation Needed" is blocked and large transfers hang while small ones work.

## Part 1 — Count before you read: a category that shows the trend

### Why

Atlassian's guide to problem management names the first source of problems plainly: "spotting problems through trend analysis of incident records" and recurring incidents, and it asks for each problem to be logged with a category ([Atlassian, Problem management](https://www.atlassian.com/itsm/problem-management)). Trend analysis is counting: give each incident a category, count each category, and look for one that holds more than its share.

The catch is the category: a count shows a pattern only in what you count by. This tracker labels every incident with a severity, `sev1` to `sev3`, which says how bad an evening was, not why. Count by something closer to the cause, such as the path the affected traffic took, and incidents may pile up in one place.

<details class="deeper"><summary>Going deeper: why four incidents are a pointer, not a proof</summary>

Four incidents are not statistics. A count this small is a reason to read the records side by side (Part 2) and then prove the cause on the network (Part 3); it is never the proof itself. It is the limit `pm-review-timeline` found for incident metrics: incidents are few and varied, so a number across them suggests a question rather than answering it. A real tracker with hundreds of incidents makes the count stronger, but the same rule holds: the category tells you where to look, and only evidence from the system tells you what is wrong there.

</details>

### How: labels, and the API's label filter

In Gitea a category is a **label**, and the issue list of Gitea's application programming interface (API) takes a `labels` filter. First, every incident in netops/ops with the labels it has now. On ctl:

```bash on:ctl
T=$(cat ~/.config/gitea/token); API=http://git:3000/api/v1/repos/netops/ops
curl -s -H "Authorization: token $T" "$API/issues?type=issues&state=all&labels=incident&limit=50" \
  | jq -r '.[] | "#\(.number) [\([.labels[].name] | join(","))] \(.title)"'
```

| Part | What it does |
|---|---|
| `state=all&labels=incident` | open and closed issues that have the label `incident` ([Gitea API, List a repository's issues](https://docs.gitea.com/api/1.25/operations/issue-list-issues/)) |
| `limit=50` | up to 50 on one page, more than this tracker holds |
| `[.labels[].name] \| join(",")` | each issue's label names, comma separated |

```text
#5 [incident,sev2] Shop down for customers behind isp1
#3 [incident,sev3] Product images missing for some customers
#2 [incident,sev2] edge2's BGP session to isp2 flaps every few minutes
#1 [incident,sev3] Checkout hangs for some customers
```

Count them by severity, one label at a time:

```bash on:ctl
for l in sev1 sev2 sev3; do
  echo "$l $(curl -s -H "Authorization: token $T" "$API/issues?type=issues&state=all&labels=$l&limit=50" \
    | jq '[.[] | select(any(.labels[]; .name == "incident"))] | length')"
done
```

| Part | What it does |
|---|---|
| `labels=$l` | issues with this one label |
| `select(any(.labels[]; .name == "incident"))` | keeps only the issues that also carry `incident` |
| `length` | how many are left: the count |

```text
sev1 0
sev2 2
sev3 2
```

Two and two: no pattern. Now the path. Each body says who was hurt; print its first line that names an ISP:

```bash on:ctl
curl -s -H "Authorization: token $T" "$API/issues?type=issues&state=all&labels=incident&limit=50" \
  | jq -r '.[] | "#\(.number) \(.title)\n    \(.body | split("\n") | map(select(test("isp[12]"))) | first // "(no line names an ISP)")"'
```

| Part | What it does |
|---|---|
| `.body \| split("\n")` | the issue's body, as a list of lines |
| `map(select(test("isp[12]")))` | only the lines that name isp1 or isp2 (`test` is a regular-expression match, [jq manual](https://jqlang.org/manual/)) |
| `first // "…"` | the first such line, or the note when there is none |

```text
#5 Shop down for customers behind isp1
    **Declared** 00:26:24 UTC by you. **Severity 2:** the shop doesn't load for customers behind isp1 (cust1's probes all fail); customers behind isp2 (cust2) are fine.
#3 Product images missing for some customers
    **Impact.** Product pages load their text but most images stay blank, for some customers; small icons show. priya's test account behind isp2 sees it; cust1 (isp1) doesn't.
#2 edge2's BGP session to isp2 flaps every few minutes
    Severity 2 (all traffic through isp2 moves to isp1 at each flap; customers of isp2 see a few seconds of loss each time). Commander: sam.
#1 Checkout hangs for some customers
    **Impact.** Some customers report that the checkout page spins after they press *Pay*; the shop's front page and product lists load fine. Every report so far comes from customers of isp2. cust1 (isp1) checks out fine.
```

```show
title: "Two ways to count the same four incidents"
text: "Step through the tracker's incidents counted by severity, then by the path their traffic took."
simplifies: "One row per incident; the counts are the API's answers from this lab's capture run."
scene: {type: table, from: "pm-review-problem capture run, Dec 25: netops/ops incidents, labels and API counts"}
tables:
  incidents:
    columns: [issue, severity, path]
    rows:
      - ["#1", sev3, "?"]
      - ["#2", sev2, "?"]
      - ["#3", sev3, "?"]
      - ["#5", sev2, "?"]
simulate:
  - caption: "By severity: sev2 twice, sev3 twice. The count spreads evenly, and shows nothing."
    mark: {incidents: {"#1": {severity: info}, "#2": {severity: info}, "#3": {severity: info}, "#5": {severity: info}}}
  - caption: "By path, read from each body: #5 is CHG-1014, behind isp1. The other three all name isp2."
    tables: {incidents: {set: [["#1", sev3, isp2], ["#2", sev2, isp2], ["#3", sev3, isp2], ["#5", sev2, isp1]]}}
  - caption: "Counted by path: isp2 three, isp1 one. Three different stories share one path: the pointer Part 2 follows."
    mark: {incidents: {"#1": {path: warn}, "#2": {path: warn}, "#3": {path: warn}, "#5": {path: ok}}}
```

**Predict.** Once each incident has a `path:` label, what will the same counting loop print for `path:isp1` and `path:isp2`?

**Task 1.** Create the labels `path:isp1` and `path:isp2`, put `path:isp2` on #1, #2 and #3 and `path:isp1` on #5, and count again. First the labels:

```bash on:ctl
for p in isp1 isp2; do
  jq -n --arg n "path:$p" --arg d "the affected traffic went through $p" '{name: $n, color: "#bfd4f2", description: $d}' \
    | curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/labels" -d @- \
    | jq -r '"\(.id) \(.name)"'
done
```

| Part | What it does |
|---|---|
| `POST $API/labels` | creates a label in the repository: a name, a color and a description ([Gitea API, Create a label](https://docs.gitea.com/api/1.25/operations/issue-create-label/)) |
| `jq -n --arg …` | builds the JavaScript Object Notation (JSON) body, so the colon and the spaces are quoted correctly |

```text
14 path:isp1
15 path:isp2
```

Then label the incidents, and count:

```bash on:ctl
lid() { curl -s -H "Authorization: token $T" "$API/labels?limit=50" | jq --arg n "$1" '[.[] | select(.name == $n) | .id]'; }
for n in 1 2 3; do
  curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/issues/$n/labels" \
    -d "{\"labels\": $(lid path:isp2)}" | jq -r --arg n "$n" '"#\($n): " + ([.[].name] | join(","))'
done
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/issues/5/labels" \
  -d "{\"labels\": $(lid path:isp1)}" | jq -r '"#5: " + ([.[].name] | join(","))'
for l in path:isp1 path:isp2; do
  echo "$l $(curl -s -H "Authorization: token $T" "$API/issues?type=issues&state=all&labels=$l&limit=50" \
    | jq '[.[] | select(any(.labels[]; .name == "incident"))] | length')"
done
```

| Part | What it does |
|---|---|
| `lid NAME` | the label's ID as a one-element JSON list: adding labels takes IDs |
| `POST $API/issues/$n/labels` | adds the labels to the ones the issue has, and answers with all of them ([Gitea API, Add a label to an issue](https://docs.gitea.com/api/operations/issue-add-label/)) |
| the last loop | the same count as before, now by path |

```text
#1: incident,path:isp2,sev3
#2: incident,path:isp2,sev2
#3: incident,path:isp2,sev3
#5: incident,path:isp1,sev2
path:isp1 1
path:isp2 3
```

On mon:

```bash on:mon
pm-check trend
```

```text
correct: every incident has its path label; path:isp1 1, path:isp2 3
```

### What happened

The Predict: `path:isp1 1`, `path:isp2 3`. The incidents didn't change between the two counts, only the question. The count doesn't say what is wrong on the isp2 path, only where Part 2 reads next.

```quiz
question: "Counted by severity, the four incidents split two and two; counted by path, three share isp2. Why did one count show a trend and the other not?"
choices:
  - text: "A count shows a pattern only in the category you count by; severity says how bad an evening was, the path says something about where the cause is"
    correct: true
    why: "Trend analysis is only as good as its categories. Pick one close to the cause, such as a path, a component or a supplier."
  - text: "The severity labels were wrong"
    why: "They are fine: they rate impact. Impact just isn't shared by these incidents; the path is."
  - text: "Severity counts need more incidents than path counts"
    why: "Both counted the same four incidents. The difference is the question, not the sample."
```

```quiz
question: "Three of four incidents carry path:isp2. Is the cause now known?"
choices:
  - text: "No: the count is a pointer to read the records and test a hypothesis on the network; four incidents prove nothing alone"
    correct: true
    why: "Small counts move by chance. The proof comes in Part 3, with packets of two sizes on edge2's link."
  - text: "Yes: isp2 is the cause, so the problem record can blame isp2"
    why: "A path is where to look. What on that path, and why, still needs evidence, and a problem record states a cause, not a culprit."
  - text: "Yes, if the count is over half"
    why: "No share of four makes a proof. The count decides what to examine next, not what is true."
```

## Part 2 — Three incidents, one problem

### Why

Each incident was handled on its own, by a different commander, and each ended without a cause: one "went away by itself", one ended with isp2's maintenance, one was fixed by a cache clear "we think". Read separately, none looks worth more work. The count in Part 1 says to read them together.

### How: read the records side by side

Read each incident for three things, not for its story: **who** was affected, **which path** the traffic took, and **what got through** and what didn't. A symptom ("checkout hangs", "images blank") differs between incidents; the conditions behind it often don't.

[Open Gitea](web:git:3000) and look at the closed issues of netops/ops, or read them from ctl with Gitea's API:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
curl -s -H "Authorization: token $T" \
  'http://git:3000/api/v1/repos/netops/ops/issues?type=issues&state=closed&labels=incident' \
  | jq -r '.[] | "#" + (.number|tostring) + " " + .created_at + " " + .title + "\n" + .body + "\n"'
for n in 1 2 3; do
  curl -s -H "Authorization: token $T" http://git:3000/api/v1/repos/netops/ops/issues/$n/comments \
    | jq -r '.[] | .user.login + ": " + .body'; echo ---
done
```

| Part | What it does |
|---|---|
| `GET /repos/netops/ops/issues` | lists the repository's issues (Gitea API, List a repository's issues) |
| `type=issues` | issues only, not pull requests |
| `state=closed&labels=incident` | closed ones with the label `incident` |
| `jq -r '…'` | prints each issue's number, creation time (Coordinated Universal Time (UTC), the `Z`), title and body as plain text |
| `/issues/$n/comments` | the comments on issues 1 to 3: the team's notes after the body |

```text
#3 2026-12-06T19:40:00Z Product images missing for some customers
...
**Impact.** Product pages load their text but most images stay blank, for some customers; small icons show. priya's test account behind isp2 sees it; cust1 (isp1) doesn't.
...
- 19:52 jo: from edge2, `ping -M do -s 1472 192.0.2.10` (a 1500-byte packet that must not be fragmented) gets no answer; `ping -M do -s 1372` works. From edge1 both work
...
#2 2026-11-06T09:05:00Z edge2's BGP session to isp2 flaps every few minutes
...
- 09:20 edge2 logs `hold time expired` each time, always while isp2 is sending us a large routing update; keepalives (small) arrive fine
- 09:50 isp2's NOC: they are still working on the access tunnel they moved our circuit onto six weeks ago, maintenance ticket ISP2-88213
...
#1 2026-10-11T18:20:00Z Checkout hangs for some customers
...
- 19:05 sam: a capture on edge2's link to isp2 shows web2 resending the same full-size segments (1500-byte packets) again and again; small packets get through
...
sam: isp2 says their side of our circuit now runs through a GRE tunnel; they quoted an interface MTU of 1400 on their side. Ours is 1500. Not sure it matters for BGP, sessions usually survive that.
```

The dates are relative to the lab's clock, so yours differ. The list also shows #5, CHG-1014's incident, which has nothing to do with isp2.

```show
title: "Three incidents, read for what they share"
text: "Step through the three closed incidents, one row at a time, then read the table by column instead of by row."
simplifies: "Each incident is cut to one cell per question; the full bodies and comments are in Gitea. #5 (CHG-1014) is left out: it is behind isp1."
scene:
  type: table
  from: "pm-review-problem, the closed incidents #1 to #3 and their comments in netops/ops (Gitea 28.5)"
tables:
  incidents:
    columns: [issue, symptom, affected, small packets, large packets]
    rows:
      - ["#1", checkout hangs, "?", "?", "?"]
      - ["#2", BGP session flaps, "?", "?", "?"]
      - ["#3", images blank, "?", "?", "?"]
simulate:
  - caption: "#1: only customers of isp2 report it. sam's capture on edge2's link to isp2 shows full-size segments resent again and again; small packets get through."
    tables: {incidents: {set: [["#1", checkout hangs, isp2 customers, get through, resent forever]]}}
  - caption: "#2: the session that fails is edge2's own, to isp2. It drops while isp2 sends a large update; keepalives, 19 bytes each, arrive fine."
    tables: {incidents: {set: [["#2", BGP session flaps, edge2–isp2 session, keepalives fine, large update lost]]}}
  - caption: "#3: priya's account behind isp2 sees it, cust1 doesn't. Small icons show. jo's ping from edge2: 1400 bytes answer, 1500 don't."
    tables: {incidents: {set: [["#3", images blank, isp2 customers, icons, ping 1500 fails]]}}
  - caption: "Read by column: every row is the path through isp2, every row is fine with small packets and broken with large ones. sam's comment on #2 even names a size: isp2's side is 1400, ours 1500."
    mark: {incidents: {"#1": {affected: warn, large packets: bad}, "#2": {affected: warn, large packets: bad}, "#3": {affected: warn, large packets: bad}}}
```

**Predict.** If the cause is packet size on edge2's circuit, why did a cache clear seem to fix #3, and why did #1 "go away by itself"?

**Task 2.** Open a problem record: one issue in netops/ops with the label `problem` whose body links #1, #2 and #3 and says what they share. On ctl:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
API=http://git:3000/api/v1/repos/netops/ops
cat > ~/problem.md <<'EOF'
Three incidents that looked different all touched only the path through isp2, and only large packets:

- #1 checkout hangs for isp2's customers: full-size segments from web2 retransmitted, small packets fine
- #2 edge2's BGP session to isp2 flaps while isp2 sends large updates; isp2 moved our circuit onto a tunnel with MTU 1400
- #3 product images missing for isp2's customers; `ping -M do -s 1472` fails from edge2, `-s 1372` works
EOF
L=$(curl -sS -H "Authorization: token $T" "$API/labels?limit=50" | jq '[.[] | select(.name == "problem") | .id]')
jq -n --arg t "Problem: large packets lost on edge2's link to isp2" --rawfile b ~/problem.md --argjson l "$L" \
  '{title: $t, body: $b, labels: $l}' \
  | curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/issues" -d @- \
  | jq -r '"#\(.number) \(.title)"'
```

| Part | What it does |
|---|---|
| `cat > ~/problem.md <<'EOF'` | writes the body to a file; the quotes around `EOF` keep the shell from touching the backticks |
| `GET $API/labels` and `select(.name == "problem")` | the label's ID: creating an issue takes label IDs, not names (Gitea API, Create an issue) |
| `jq -n --rawfile b ~/problem.md` | builds the JSON request with the file as the body, so quotes and new lines are escaped correctly |
| `POST $API/issues -d @-` | creates the issue from the JSON on standard input |
| `#1`, `#2`, `#3` in the body | Gitea turns each into a link to that issue (Gitea docs, Automatically linked references) |

### What happened

```text
#10 Problem: large packets lost on edge2's link to isp2
```

Issues #6 to #9 are the postmortem and its actions, so the problem is #10. Open it in Gitea: each incident number in its body is a link, and the record is now the one place that shows the problem's full impact.

The Predict: neither fix touched the cause. Each incident ended when the traffic that needed large packets stopped or changed, a cache that served smaller responses or customers who gave up. That is why nobody found it: a fix that "worked" for an unrelated reason closes the incident and hides the problem.

```quiz
question: "#1 ended by itself, #2 with isp2's maintenance, #3 with a cache clear. Why open a problem record instead of leaving them closed?"
choices:
  - text: "The incidents are over, but the cause they share isn't: a problem outlives its incidents until it is removed"
    correct: true
    why: "Incident management ends when the service is back. Problem management goes on until the cause is found and removed."
  - text: "To reopen the three incidents and manage them again"
    why: "They stay closed: the service came back each time. The problem record is a new, separate record that links them."
  - text: "Because each incident needs its own postmortem first"
    why: "A postmortem looks at one incident. A problem record looks across incidents, which is what found the pattern here."
```

## Part 3 — Confirm the cause: a known error

### Why

So far the shared cause is a hypothesis drawn from three tickets written by three people. Problem control means analyzing it until it is proven, and only then writing it down as a **known error**: the cause, the evidence, and what would remove it. A known error that's never been tested sends the next engineer off in the wrong direction.

### How: probe the circuit with packets that may not be split

`ping` sends ICMP echo requests. Two of its options turn it into an MTU probe (iputils ping manual):

| Option | Meaning |
|---|---|
| `-M do` | set DF: "packets too large will be rejected", never fragmented |
| `-s 1372` | 1372 bytes of ICMP data. The ICMP header adds 8 bytes, the IPv4 header 20 |
| `-c 2` | send two requests, then stop |
| `-W 1` | wait at most one second for a reply when none comes |

So `-s` is not the packet size. The arithmetic is the whole point:

```figure
type: stack
title: The 1500-byte probe, ping -M do -s 1472
note: "Header sizes from the iputils ping manual: 8 bytes of ICMP header, 20 bytes of IPv4 header without options."
layers:
  - {name: IPv4 header, bytes: 20, note: "DF set by -M do"}
  - {name: ICMP header, bytes: 8, note: "echo request"}
  - {name: ICMP data, bytes: 1472, highlight: true, note: "-s 1472"}
```

1472 + 8 + 20 = 1500 bytes, the largest packet edge2's `eth2` sends. 1372 + 8 + 20 = 1400, the largest isp2's side takes. If both go through, the circuit is fine; if only the smaller does, the limit is 1400.

```show
title: "Two probes on edge2–isp2"
text: "Simulated: the two sizes jo tried in #3, sent from edge2 to isp2's end of the circuit."
simplifies: "Two probes instead of two of each; the IPv4 and ICMP headers are folded into the total length."
start:
  ports:
    edge2:eth2: "mtu 1500"
    isp2:eth1: {text: "mtu 1400", tone: warn}
simulate:
  - caption: "A 1400-byte echo request, DF set. It fits both ends, so isp2 answers with a 1400-byte reply."
    send:
      - {from: edge2, to: isp2, label: "echo 1400 B", color: "#e8590c", pdu: {proto: ICMP Echo request, Total length: 1400, DF: "set", ICMP data: 1372}}
      - {from: isp2, to: edge2, label: "reply 1400 B", color: "#c2255c", at: 1}
  - caption: "A 1500-byte echo request. It fits edge2's eth2, so edge2 sends it and has no reason to send ICMP back. isp2's side takes only 1400 and drops it."
    send:
      - {from: edge2, to: isp2, label: "echo 1500 B", color: "#e8590c", drop: "over 1400", pdu: {proto: ICMP Echo request, Total length: 1500, DF: "set", ICMP data: 1472}, bad: [Total length]}
  - caption: "The same happens to web2's full-size TCP segments to cust2 in #1: they leave edge2 and vanish at isp2's end. Nothing tells web2 to send smaller ones."
    send:
      - {path: [web2, core2, edge2, isp2], label: "TCP 1500 B", color: "#e8590c", drop: "over 1400"}
```

```show
title: "Live: echo requests on edge2–isp2"
text: "Live: while you run Task 3's pings, the requests cross edge2–isp2. Only the 1400-byte ones get a reply."
live:
  link: edge2:eth2
  filter: ICMP
```

**Predict.** On a real circuit, what would `ping -s 1472` print on edge2: an error, or nothing?

**Task 3.** Confirm the cause on the network, then record it as a known error. First on edge2, its MTU and the two probes to isp2's end of the circuit:

```bash on:edge2
ip link show eth2 | head -1
ping -c 2 -W 1 -M do -s 1372 100.64.2.0; ping -c 2 -W 1 -M do -s 1472 100.64.2.0
```

```text
8727: eth2@if8726: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
PING 100.64.2.0 (100.64.2.0) 1372(1400) bytes of data.
1380 bytes from 100.64.2.0: icmp_seq=1 ttl=64 time=0.112 ms
1380 bytes from 100.64.2.0: icmp_seq=2 ttl=64 time=0.163 ms
...
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
PING 100.64.2.0 (100.64.2.0) 1472(1500) bytes of data.
ping: sendmsg: No buffer space available
ping: sendmsg: No buffer space available
...
2 packets transmitted, 0 received, 100% packet loss, time 2050ms
```

Read it line by line. `mtu 1500` is edge2's belief about the link. `1372(1400)` is ping saying it sends 1372 data bytes in a 1400-byte packet. Each reply is `1380 bytes`, the ICMP part only: 1372 of data plus the 8-byte header. The 1500-byte probe gets no reply at all. Then isp2's end (the interface numbers differ per run):

```bash on:isp2
ip link show eth1 | head -1
```

```text
8726: eth1@if8727: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1400 qdisc noqueue state UP mode DEFAULT group default
```

Small traffic still works across this circuit. From cust2, the shop's front page, 106 bytes, loads:

```bash on:cust2
curl -s -o /dev/null -w '%{http_code} %{size_download}\n' --max-time 5 http://198.51.100.74/
```

```text
200 106
```

Now add the known error to the record, and the label. On ctl, with the number Task 2 printed:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
API=http://git:3000/api/v1/repos/netops/ops
N=10
cat >> ~/problem.md <<'EOF'

## Known error

edge2's eth2 sends 1500-byte packets; isp2's side of the circuit takes at most 1400 since its tunnel move
(netops/ops#2). Packets over 1400 bytes are dropped with no ICMP back, so TCP never learns a smaller size.
Confirmed on edge2: `ping -M do -s 1372 100.64.2.0` answers, `ping -M do -s 1472 100.64.2.0` gets nothing.
Permanent fix: isp2 restores 1500 on the circuit, or we set eth2's MTU to 1400 in a change.
EOF
jq -n --rawfile b ~/problem.md '{body: $b}' \
  | curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH "$API/issues/$N" -d @- >/dev/null
K=$(curl -sS -H "Authorization: token $T" "$API/labels?limit=50" | jq '[.[] | select(.name == "known-error") | .id]')
jq -n --argjson l "$K" '{labels: $l}' \
  | curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/issues/$N/labels" -d @- >/dev/null
curl -s -H "Authorization: token $T" "$API/issues?type=issues&state=all&labels=problem" \
  | jq -r '.[] | "#\(.number) \(.state) [\([.labels[].name]|join(","))] \(.title)"'
```

| Part | What it does |
|---|---|
| `cat >> ~/problem.md` | appends the section to the same body file, so the links from Task 2 stay |
| `PATCH $API/issues/$N` with `{body}` | replaces the issue's body; fields you don't send are kept (Gitea API, Edit an issue) |
| `POST $API/issues/$N/labels` | adds labels to the ones the issue has (Gitea API, Add a label to an issue) |
| the last `GET` | the problem issues, with their state and labels |

### What happened

```text
#10 open [known-error,problem] Problem: large packets lost on edge2's link to isp2
```

The record now says what the cause is, how anyone can see it in two commands, and what would remove it. On mon, `pm-check problem` says what is still missing:

```bash on:mon
pm-check problem
```

```text
not yet: the '## Workaround' section names no runbooks/<file>.md
```

The Predict: on a real circuit, ping would print nothing for the large probe, only the 100% loss. edge2's interface sends the packet and isp2's end drops it out of edge2's sight. In this lab the circuit is a virtual cable, and Linux reports the drop back to the sender, hence `No buffer space available` (Implementation notes). Either way, nothing tells the sender the size that would fit: no ICMP comes back.

<details class="deeper"><summary>Going deeper: why #2 broke a BGP session that small keepalives kept alive</summary>

BGP runs over TCP. A BGP message can be up to 4096 bytes, a KEEPALIVE is 19 (RFC 4271 §4, §4.4), and a large update fills full-size TCP segments. TCP delivers bytes to BGP in order (RFC 9293), so when a full-size segment is lost and every retransmission of it is lost too, the keepalives sent after it reach edge2's TCP but can't be handed to BGP.

The hold timer counts the time since the last KEEPALIVE or UPDATE BGP has received; when it runs out, BGP sends a Hold Timer Expired NOTIFICATION and closes the session (RFC 4271 §6.5). The new session starts with small messages, works for a while, and fails again at the next large update: a flap.

</details>

```quiz
question: "On edge2, ping -M do -s 1372 to isp2 gets replies and -s 1472 doesn't. What does that prove?"
choices:
  - text: "Packets of 1400 bytes cross the circuit and packets of 1500 don't, so the limit lies between them, at isp2's 1400"
    correct: true
    why: "-s is the data size: 1372 + 8 (ICMP) + 20 (IPv4) = 1400, 1472 + 8 + 20 = 1500. DF stops either from being split."
  - text: "The circuit takes 1372 bytes at most"
    why: "-s counts ICMP data only. The packet on the wire is 28 bytes larger."
  - text: "isp2 is blocking ICMP"
    why: "The smaller echo requests are answered, so ICMP itself gets through. Only size decides."
```

## Part 4 — The workaround, as a runbook

### Why

The permanent fix isn't in Copperleaf's hands today: isp2 restores 1500 on its side, or Copperleaf changes edge2's `eth2` to 1400 in a change request, which then goes through change management like any other change. Until one of them happens, the next customer behind isp2 will hit the same hang. **Problem control** includes documenting a workaround, one that the on-call engineer can find and apply during the next incident, without rediscovering everything in this lab. In this team, that is a runbook in `netops/network`, checked by `tools/rb-lint.py`.

### How: clamp the MSS on edge2

The workaround makes TCP stop sending segments that don't fit. edge2 rewrites the MSS in every SYN through `eth2` to **1360**:

```figure
type: stack
title: The largest TCP packet once the MSS is 1360
note: "RFC 9293 §3.7.1: the MSS is the MTU minus the fixed IP and TCP headers, 20 bytes each."
layers:
  - {name: IPv4 header, bytes: 20}
  - {name: TCP header, bytes: 20}
  - {name: TCP data, bytes: 1360, highlight: true, note: "MSS 1360"}
```

1400 − 20 − 20 = 1360. The iptables manual uses the same 40 bytes for IPv4 in its `--clamp-mss-to-pmtu` option, which works from the path MTU edge2 knows. That option would compute 1460 here, because edge2 believes the link carries 1500. So the runbook sets the value with `--set-mss 1360`.

```text
iptables -t mangle -A FORWARD -o eth2 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360
```

| Part | What it does |
|---|---|
| `-t mangle` | the table "for specialized packet alteration" |
| `-A FORWARD` | appends to the chain for packets "being routed through the box": customers' traffic, not edge2's own |
| `-o eth2` / `-i eth2` | packets leaving through `eth2`, and in the second rule, arriving on it |
| `-p tcp --tcp-flags SYN,RST SYN` | TCP packets with SYN set and RST (reset) clear: the two handshake packets that carry the MSS option |
| `-j TCPMSS --set-mss 1360` | rewrites the MSS option to 1360; since Linux 2.6.25 a smaller MSS is left as it is |

```show
title: "edge2 rewrites the MSS of a new connection"
text: "Simulated: what the runbook's two rules do to a connection from cust2 to web2."
simplifies: "The 9460 values are from a capture on edge2 eth2 of cust2's probe of web1 (both links have MTU 9500 in this lab; web2's too). The 1360 is what the rule writes; the rules aren't applied in this lab. The timestamp and window options are left out."
start:
  ports:
    edge2:eth2: {text: "TCPMSS 1360", tone: info}
    isp2:eth1: {text: "mtu 1400", tone: warn}
simulate:
  - caption: "cust2 opens a connection. Its SYN offers MSS 9460, from its own 9500-byte link. edge2 rewrites it to 1360 on the way in, so web2 learns 1360."
    send:
      - {path: [cust2, isp2, edge2], label: "SYN mss 9460", color: "#1c7ed6", pdu: {proto: TCP SYN, Source address: 192.0.2.10, MSS: 9460}}
      - {path: [edge2, core2, web2], label: "SYN mss 1360", color: "#1c7ed6", at: 2, pdu: {proto: TCP SYN, Source address: 192.0.2.10, MSS: 1360}, new: [MSS]}
  - caption: "web2's SYN-ACK offers 9460 too. The second rule rewrites it as it leaves through eth2, so cust2 learns 1360."
    send:
      - {path: [web2, core2, edge2], label: "SYN-ACK mss 9460", color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source address: 198.51.100.74, MSS: 9460}}
      - {path: [edge2, isp2, cust2], label: "SYN-ACK mss 1360", color: "#c2255c", at: 2, pdu: {proto: TCP SYN-ACK, Source address: 198.51.100.74, MSS: 1360}, new: [MSS]}
  - caption: "Now web2's largest segment is 1360 bytes of data, a 1400-byte packet. It fits isp2's side, and the checkout page arrives."
    send:
      - {path: [web2, core2, edge2, isp2, cust2], label: "TCP 1400 B", color: "#e8590c"}
```

**Predict.** The rules are in the `FORWARD` chain. Would they help #2, edge2's own BGP session to isp2?

**Task 4.** Write the workaround as a runbook on netops/network `main` (it is protected, so by pull request) that passes `tools/rb-lint.py`, and name it in the problem's `## Workaround` section. On ctl, the branch and the runbook. The workbook can't show a code fence inside a block, so the block writes `~~~` at each fence of the runbook, and `sed` turns each into three backticks (`\x60` is GNU sed's escape for a backtick, byte 0x60):

```bash on:ctl
cd /root/network && git switch -q main && git pull -q
git switch -c you/mss-clamp-runbook
cat > runbooks/edge2-isp2-mss-clamp.md <<'MD'
# Runbook: clamp TCP's segment size on edge2 (the isp2 MTU known error)

## Purpose

Keep TCP through isp2 working while isp2's side of the circuit takes only 1400-byte packets: edge2 rewrites the
maximum segment size (MSS) that new connections announce, so neither end sends a segment that doesn't fit.

## When to use

Customers behind isp2 report pages or images that hang while small pages load, and step 1 shows the size limit.
The problem record is netops/ops "Problem: large packets lost on edge2's link to isp2".

## Preconditions

A shell on edge2 (`labctl connect edge2`), and a change request for the workaround (standard change).

## Steps

### 1. Confirm the size limit on the circuit

~~~sh
ping -c 2 -W 1 -M do -s 1372 100.64.2.0; ping -c 2 -W 1 -M do -s 1472 100.64.2.0
~~~

Expected output

~~~text
2 packets transmitted, 2 received, 0% packet loss
2 packets transmitted, 0 received, 100% packet loss
~~~

**If** both sizes answer, the limit is gone: this runbook doesn't apply; escalate to the network on-call.

### 2. Clamp the MSS of new connections through eth2, both directions

~~~sh
iptables -t mangle -A FORWARD -o eth2 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360
iptables -t mangle -A FORWARD -i eth2 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360
iptables -t mangle -L FORWARD -n
~~~

Expected output

~~~text
TCPMSS     6    --  0.0.0.0/0            0.0.0.0/0            tcp flags:0x06/0x02 TCPMSS set 1360
TCPMSS     6    --  0.0.0.0/0            0.0.0.0/0            tcp flags:0x06/0x02 TCPMSS set 1360
~~~

**If** a rule is already there, don't add it twice: go to Verify.

## Verify

`iptables -t mangle -L FORWARD -n -v` on edge2 shows both rules, and their packet counters grow as customers
behind isp2 open connections.

## Rollback

`iptables -t mangle -F FORWARD` on edge2 removes both rules.

## Escalation

Network on-call, then sam (isp2's contact for the circuit).

## Owner

Owner: sam
Last tested: 2026-12-24
MD
sed -i 's/^~~~/\x60\x60\x60/' runbooks/edge2-isp2-mss-clamp.md
python3 tools/rb-lint.py runbooks/edge2-isp2-mss-clamp.md
```

```text
runbooks/edge2-isp2-mss-clamp.md: ok
```

The lint checks structure only: the eight sections, numbered steps, a `sh` block and an `Expected output` block in each step, at least one `**If**` decision, and an owner with a test date. Whether the commands are right is what following the runbook shows. The expected iptables lines are from the same rules run in a throwaway container of edge2's image (iptables 1.8.10). Now the commit, the pull request and its merge, then the workaround section on the problem:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
git add runbooks/edge2-isp2-mss-clamp.md
git commit -qm "runbooks: the MSS clamp workaround for the isp2 MTU known error"
git push -q -u origin you/mss-clamp-runbook
PR=$(curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
  http://git:3000/api/v1/repos/netops/network/pulls \
  -d '{"title": "runbooks: MSS clamp workaround for isp2", "head": "you/mss-clamp-runbook", "base": "main"}' | jq -r .number)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
  http://git:3000/api/v1/repos/netops/network/pulls/$PR/merge -d '{"Do": "merge"}'
git switch -q main && git pull -q && git log --oneline -2
N=10
cat >> ~/problem.md <<'EOF'

## Workaround

Clamp TCP's maximum segment size on edge2 for connections through eth2: runbooks/edge2-isp2-mss-clamp.md.
EOF
jq -n --rawfile b ~/problem.md '{body: $b}' | curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X PATCH http://git:3000/api/v1/repos/netops/ops/issues/$N -d @- >/dev/null
```

| Part | What it does |
|---|---|
| `POST /repos/netops/network/pulls` | opens the pull request from your branch into `main` (Gitea API, Create a pull request) |
| `POST /pulls/$PR/merge` with `Do: merge` | merges it with a merge commit (Gitea API, Merge a pull request); `main` needs no approval here |
| `git log --oneline -2` | the merge and your commit, now on `main` |
| `## Workaround` with `runbooks/<file>.md` | where `pm-check` looks for the runbook's path |

### What happened

```text
remote:
remote: Create a new pull request for 'you/mss-clamp-runbook':
remote:   http://git:3000/netops/network/pulls/new/you/mss-clamp-runbook
remote:
4624066 Merge pull request 'runbooks: MSS clamp workaround for isp2' (#4) from you/mss-clamp-runbook into main
ff4aeed runbooks: the MSS clamp workaround for the isp2 MTU known error
```

The `remote:` lines are Gitea's usual note for a newly pushed branch; you open the pull request with the API instead. The commit IDs differ in your run. Then on mon:

```bash on:mon
pm-check problem
```

```text
correct: problem #10 links #1, #2, #3; runbooks/edge2-isp2-mss-clamp.md passes rb-lint
```

```show
title: "Problem #10, from three incidents to a workaround"
text: "Step through the record you built, following ITIL's phases."
simplifies: "The record's priority and owner are left out; the change request for the permanent fix isn't opened in this lab."
scene:
  type: tree
  layout: outline
  from: "pm-review-problem, netops/ops issue #10 and netops/network pull request #4 (Gitea 28.5)"
  nodes:
    - {id: prb, label: "#10 problem"}
    - {id: i1, parent: prb, label: "#1 checkout hangs", hidden: true}
    - {id: i2, parent: prb, label: "#2 BGP flaps", hidden: true}
    - {id: i3, parent: prb, label: "#3 images missing", hidden: true}
    - {id: ke, parent: prb, label: "known error: MTU 1400", hidden: true}
    - {id: wa, parent: ke, label: "runbook: MSS clamp, #4", hidden: true}
    - {id: fix, parent: prb, label: "fix: isp2 or a change", hidden: true}
simulate:
  - caption: "Problem identification (Tasks 1 and 2): three closed incidents, counted by path, then linked to one record by what they share."
    add: [i1, i2, i3]
    mark: {prb: {text: open, tone: warn}}
  - caption: "Problem control (Task 3): the cause is proven on edge2 and written down. The problem is now a known error."
    add: [ke]
    mark: {ke: info, prb: {text: known-error, tone: warn}}
  - caption: "Problem control, continued (Task 4): the workaround is a runbook on main, merged by pull request #4 and named in the record."
    add: [wa]
    mark: {wa: ok}
  - caption: "Error control is still open: the permanent fix, isp2 restoring 1500 or a change that sets eth2 to 1400. When it is done and confirmed, the runbook is retired and #10 is closed."
    add: [fix]
    mark: {fix: warn}
```

The Predict: no. `FORWARD` sees packets routed through edge2. edge2's own BGP session starts and ends on edge2, so its packets pass through `OUTPUT` and `INPUT` instead (iptables manual). The workaround covers the customers' connections, #1 and #3; #2 needs the permanent fix, one more reason to get it done.

```quiz
question: "Why does the runbook set the MSS to 1360 instead of using --clamp-mss-to-pmtu?"
choices:
  - text: "edge2's eth2 believes the link carries 1500, so clamping to the path MTU would give 1460, which still doesn't fit isp2's 1400"
    correct: true
    why: "--clamp-mss-to-pmtu works from the MTU edge2 knows. The limit is on isp2's side, where edge2 can't see it."
  - text: "1360 is TCP's default MSS"
    why: "The default without an MSS option is 536 for IPv4 (RFC 9293). 1360 is 1400 − 20 (IPv4) − 20 (TCP)."
  - text: "--clamp-mss-to-pmtu only works for IPv6"
    why: "It works for both: path MTU minus 40 for IPv4, minus 60 for IPv6."
```

## Implementation notes

- **The circuit is a virtual cable.** Every link in the lab is a Linux veth pair. When a packet is larger than the receiving end's MTU, the kernel drops it and returns `NET_XMIT_DROP` to the sender (`drivers/net/veth.c`), which reaches the socket as `ENOBUFS` (`net_xmit_errno` in `include/linux/netdevice.h`): ping's `No buffer space available`. A real circuit gives the sender no such hint.
- **Other links are larger.** cust2's and web2's links and edge2's link to core2 have MTU 9500 in this lab (`ip link show`), which is why the captured SYNs offer MSS 9460. The lab's start scripts set edge2–isp2 to 1500 on edge2's side and 1400 on isp2's.

## Summary

- A count shows a pattern only in the category you count by. By severity the four incidents split evenly; by path, three shared isp2.
- A count is a pointer, not a proof. The records read side by side gave a hypothesis, and probes on the network proved it.
- An incident ends when the service is back; a problem lasts until its cause is removed. You linked three closed incidents to one problem record.
- The two ends of edge2's circuit disagreed about the MTU, 1500 against 1400. Large packets were dropped with no ICMP message back, so small traffic worked and large transfers hung.
- Two pings that may not be fragmented, of 1400 and 1500 bytes in all, show the limit. The size given to ping is data only; the headers add 28 bytes.
- With the cause proven, the problem became a known error: the cause, the evidence and what would remove it.
- Your runbook clamps TCP's MSS to 1360, which fits 1400-byte packets. It helps customers' connections through edge2, not edge2's own BGP session, so the permanent fix is still needed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Problem | a cause, or potential cause, of one or more incidents | Incident, problem, known error, workaround |
| Known error | a problem that has been analyzed but not yet resolved | Incident, problem, known error, workaround |
| Workaround | something that reduces or removes the impact without a full resolution | Incident, problem, known error, workaround |
| Trend analysis | giving each incident a category, counting, and looking for one with more than its share | Part 1 — Count before you read: a category that shows the trend |
| MTU | maximum transmission unit: the largest packet a link carries | A link's MTU, and what happens to a packet that is too big |
| Don't Fragment (DF) | the IPv4 flag that forbids routers to split a packet | A link's MTU, and what happens to a packet that is too big |
| Path MTU Discovery | finding the largest size that fits a path from the ICMP messages routers send back | A link's MTU, and what happens to a packet that is too big |
| Black hole | a path that drops packets that are too big without the sender ever learning it | A link's MTU, and what happens to a packet that is too big |
| MSS | maximum segment size: the most data a TCP sender wants to receive in one segment, announced in its SYN | TCP's maximum segment size |
| MSS clamping | a router rewriting the MSS in each SYN so that both ends send smaller segments | TCP's maximum segment size |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pm-review-problem
```

## Security lens

- A firewall that drops every ICMP message makes the same black hole for everyone behind it: RFC 2923 names misconfigured firewalls as a common cause. Let "fragmentation needed" through; `ping -M do -s` at two sizes shows whether a path has a hole.
- The MSS rules sit in edge2's mangle table, where anyone with root on edge2 can add, change or flush them. `iptables -t mangle -L FORWARD -n -v` shows the rules and their counters: a rule nobody's runbook names, or counters that stop growing, are worth a question.
- A problem record lists a weakness of the network and how to trigger it. netops/ops is private; keep it so, and keep problem records out of public trackers.
- A workaround that stays in forever hides the problem: the next change to edge2 may remove the rules without knowing why they are there. The record and the runbook link each other, so whoever finds one finds the other.

## Further consideration

1. The permanent fix is either isp2's (restore 1500 on its side) or Copperleaf's (set edge2's `eth2` to 1400 in a change). What does each cost, who has to agree, and which would you raise as the change request?
2. isp2 moved the circuit onto the tunnel under maintenance ISP2-88213, which #2 names. By #2's account that was six weeks earlier, so the move came before all three incidents, and nobody at Copperleaf connected them for weeks. What would have caught a size limit on the day it appeared: a check, a probe, a question in the supplier's maintenance process?

## Reference

- [Atlassian, Problem management in ITIL](https://www.atlassian.com/itsm/problem-management): ITIL's incident, problem, known error and workaround; the three ITIL 4 phases (identification, control, error control); trend analysis of incident records and recurring incidents as sources of problems, a category for each problem; a problem record linking the incidents it explains, showing a pattern and the full impact (Introduction, Concepts, Parts 1–4)
- [iputils ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-M do` sets DF and rejects packets too large, `-s` and the 8-byte ICMP header, the 20-byte IPv4 header, `-c`, `-W` (Part 3)
- [RFC 1191, Path MTU Discovery](https://www.rfc-editor.org/rfc/rfc1191.html): DF set, "fragmentation needed and DF set" with the next-hop MTU (§2–§4); J. Mogul (DECWRL) and S. Deering (Stanford), November 1990; §1, the 576-byte practice and its faults, the largest size without fragmentation, Kent and Mogul's "Fragmentation Considered Harmful" (Concepts, the RFCs fold)
- [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html), also: K. Lahey, September 2000, Informational (Concepts, the RFCs fold)
- [RFC 4821, Packetization Layer Path MTU Discovery](https://www.rfc-editor.org/rfc/rfc4821.html): M. Mathis and J. Heffner, Pittsburgh Supercomputing Center, March 2007; the abstract's progressively larger probes; §2, no dependence on ICMP delivery (Concepts, the RFCs fold)
- [Wikipedia, ITIL](https://en.wikipedia.org/wiki/ITIL), History: the Central Computer and Telecommunications Agency's recommendations of the 1980s, citing Clifford and van Bon, 2008 (Introduction)
- [RFC 2923, TCP Problems with Path MTU Discovery §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2.1): black holes, missing ICMP, misconfigured firewalls, connections that hang at the first large packet (Concepts, Security lens)
- [RFC 9293, Transmission Control Protocol §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): the MSS option in SYN segments, MTU minus the fixed IP and TCP headers, the default 536 (Concepts, Part 4)
- [RFC 4271, BGP-4 §4, §4.4, §6.5](https://www.rfc-editor.org/rfc/rfc4271.html): 4096-byte maximum message, 19-byte KEEPALIVE, the hold timer and Hold Timer Expired (Part 3)
- [iptables-extensions(8), TCPMSS and tcp](https://ipset.netfilter.org/iptables-extensions.man.html): `--set-mss`, `--clamp-mss-to-pmtu` (path MTU − 40 for IPv4), the case of blocked "Fragmentation Needed", `--tcp-flags` (Part 4)
- [iptables(8)](https://man7.org/linux/man-pages/man8/iptables.8.html): the mangle table, FORWARD for packets routed through the box, OUTPUT for local ones, `-A`, `-L`, `-n`, `-v`, `-F`, `-i`, `-o` (Part 4)
- [Gitea docs, Automatically linked references](https://docs.gitea.com/usage/automatically-linked-references): `#N` in an issue body links that issue (Part 2)
- [Gitea API](https://docs.gitea.com/api/): [List issues](https://docs.gitea.com/api/operations/issue-list-issues/), [Create an issue](https://docs.gitea.com/api/operations/issue-create-issue/) (label IDs), [Create a label](https://docs.gitea.com/api/1.25/operations/issue-create-label/), [Edit an issue](https://docs.gitea.com/api/operations/issue-edit-issue/), [Add a label to an issue](https://docs.gitea.com/api/operations/issue-add-label/), [Create a pull request](https://docs.gitea.com/api/operations/repo-create-pull-request/), [Merge a pull request](https://docs.gitea.com/api/operations/repo-merge-pull-request/) (Parts 1–4)
- [Linux, drivers/net/veth.c](https://github.com/torvalds/linux/blob/master/drivers/net/veth.c) and [include/linux/netdevice.h](https://github.com/torvalds/linux/blob/master/include/linux/netdevice.h): a veth drop returns `NET_XMIT_DROP`, which `net_xmit_errno` turns into `ENOBUFS` (Implementation notes)
