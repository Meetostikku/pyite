# Write the change request: CHG-1001, reviewed and approved

## Introduction

**What a change request is, and the problem it solves.** A **change request** is the written record of one
change: why, what, how risky, what it could hurt, when, the plan, and the way back. Writing it before the work is
the point. The author has to answer the questions a reviewer would ask while there is still time to change the
plan. Without it, a change lives in one person's head, and the colleague who reviews it, the owner who accepts its
risk and the responder who later asks "what changed?" all have nothing to read.

**Where it came from.** `chg-primer` tells where change management came from: the government beginnings of ITIL (formerly the
Information Technology Infrastructure Library), the guides of the National Institute of Standards and Technology
(NIST), the Site Reliability Engineering (SRE) book and DevOps Research and Assessment (DORA). The form itself has
a published model, which `chg-primer` takes apart: NIST prints a sample change request in Special Publication (SP) 800-128, its Appendix E, ending in a work plan with a
back-out plan, the rollback written before the work starts ([NIST SP
800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final)).

**Where it's used today.** NIST's control catalog, SP 800-53, asks for proposed changes to be reviewed
and approved or disapproved (control CM-3, taken apart in the Concepts below), and that catalog is written "for
information systems and organizations" ([NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)).
Forges now build the form in: Gitea, the one these labs run, has issue forms, a YAML (YAML Ain't Markup Language) file in the repository whose
fields can be marked required (Gitea docs, issue and pull request templates). Copperleaf's change requests are
such issues.

**Where this lab fits.** This is the first hands-on lab of `ops-change`, and the first of the window series, after
the readings `chg-primer` and `chg-reading-window`. You write CHG-1001, with a blast radius read from NetBox, a
rollback trigger that can be measured and a window outside the shop's busy hours. The next labs carry it out:
`chg-window-precheck` decides go or no-go, and `chg-window-run` runs the window.

## Before you start

- `chg-primer` and `chg-reading-window`: change requests, their states, blast radius and rollback triggers. This lab
  writes one; the readings say why each field is there.
- `sot-primer` (optional): NetBox as the source of truth. Here you only read from it.
- Next lab starts each lab of this series from the reference state: it redeploys the network and applies the earlier
  labs' solutions, so the issue numbers this workbook names are the ones you get.

## Scenario

You are on change duty at Copperleaf Outfitters this week. Facilities wants the optic (the plug-in module that
drives a fiber link) on the `edge2`–`core2` link
(`edge2 eth3`, `core2 eth2`) out: it has flapped twice, and they pull it tomorrow. A spare pair, `edge2 eth5` to
`core2 eth5`, is already cabled, with no address on it yet. Moving the link is CHG-1001, and nobody touches a router
until it is written down, reviewed by sam and approved by priya, the shop's owner. In this lab you write it. sam
and priya are small programs in the lab's Gitea that answer by fixed rules.

In the table, AS is an autonomous system, eBGP the external Border Gateway Protocol (BGP) session to a provider,
and OSPF Open Shortest Path First, the routing protocol inside Copperleaf. The ops LAN (local area network) is
management only.

| Node | Role | Addresses |
|---|---|---|
| `edge1` | Internet edge, AS 64500, eBGP to `isp1` | lo `10.255.0.1`, eth2 `100.64.1.1/31`, eth3 `10.0.0.0/31` → core1, eth4 `10.0.0.6/31` → edge2 |
| `edge2` | Internet edge, AS 64500, eBGP to `isp2` | lo `10.255.0.2`, eth2 `100.64.2.1/31`, eth3 `10.0.0.2/31` → core2, eth4 `10.0.0.7/31`, eth5 spare |
| `core1` | Harbor Street core, OSPF area 0 | lo `10.255.0.3`, eth2 `10.0.0.1/31`, eth3 `10.0.0.4/31`, eth4 `198.51.100.1/26` (web1) |
| `core2` | Millbrook core, OSPF area 0 | lo `10.255.0.4`, eth2 `10.0.0.3/31`, eth3 `10.0.0.5/31`, eth4 `198.51.100.65/26` (web2), eth5 spare |
| `web1`, `web2` | the shop | `198.51.100.10`, `198.51.100.74` |
| `cust1`, `cust2` | customers behind `isp1`, `isp2`, probing the shop every second | `203.0.113.10`, `192.0.2.10` |
| `ctl`, `git`, `netbox` | your workstation, Gitea, NetBox (ops LAN `192.168.0.0/24`) | `.10`, `.11`, `.20` |

## Concepts for this lab

### A change request is a form that asks a reviewer's questions

The Introduction says what a change request is and why it is written before the work. The National Institute of Standards and Technology (NIST) puts the
same idea in its control catalog, Special Publication (SP) 800-53: control CM-3 asks to "Review proposed
configuration-controlled changes" and approve or disapprove them, and CM-4 asks to analyze changes "prior to change
implementation".

Copperleaf's change requests are issues in Gitea's `ops/tracker`, opened from an **issue form**: a YAML (YAML
Ain't Markup Language) file in the repository that describes the fields, each with a label, a hint and
`required: true`, so the form can't be sent with a field empty (Gitea docs, issue and pull request templates).

When you submit it, Gitea writes each field into
the issue's text as a heading and its value:

```text
### Blast radius

shop (web1 and web2, owner priya): ...
```

That plain layout is why a colleague, a pipeline and a lab check can all read one field without guessing.

### Blast radius: read it, don't remember it

The **blast radius** of a change is everything it could hurt if it goes wrong: the devices it touches and the
services that depend on them. People list what they remember, and they forget the dependency nobody wrote down. At
Copperleaf, each service in NetBox carries a custom field `depends_on`, a "Multiple object" field holding the
devices the service needs (NetBox docs, custom fields).

So the question "what could CHG-1001 hurt?" has an answer
you can ask for: every service whose `depends_on` includes `core2` or `edge2`, and the owner recorded on it.

### A rollback trigger is a number decided in advance

The **rollback trigger** is the condition that makes you undo the change without a discussion. It must name a metric
the team can measure, a threshold, and a duration, the stretch of time it is measured over. "If the shop looks
unhealthy" fails all three: in the middle of the window nobody can say whether it has fired. Copperleaf has two
measurements ready: `chg-watch` shows each customer's probe loss over the last 30 seconds, and `chg-check` shows every
BGP session.

## Part 1 — What CHG-1001 could hurt: the blast radius from NetBox

### Why

The link you move carries more than it looks. `cust2`, behind `isp2`, reaches the shop through `edge2`, and its
traffic to `web1` crosses `core2` on the way. `web2` hangs off `core2` alone. A reviewer who reads only "move one
link" will not see that. The blast radius field is where you make them see it, with a list taken from NetBox.

### How

NetBox's REST (representational state transfer) application programming interface (API) returns every service with its
custom fields. A version 2 API token goes in the header as `Authorization: Bearer nbt_<key>.<token>` (NetBox docs,
REST API). The `depends_on` field comes back as a list of the related devices, each with its name, so `jq` can keep
the services whose list names `core2`.

```show
title: "Which services depend on core2"
text: "The two shop services in Copperleaf's NetBox, read the way the blast radius asks: does depends_on include core2, and who owns it?"
simplifies: "Values from the series' NetBox fixture (configs: nb-seed's data); the API answer itself is the next card."
scene:
  type: table
  from: "chg-window NetBox fixture: services, depends_on and contacts (nb-seed)"
tables:
  ipam.services:
    columns: [service, on, depends_on, owner]
    rows:
      - [shop on web1, web1, "core1, core2, edge1, edge2", priya]
      - [shop on web2, web2, "core1, core2, edge1, edge2", priya]
simulate:
  - caption: "NetBox has two services named shop, one on each web server. The shop is up when either of them answers."
    mark: {ipam.services: {shop on web1: info, shop on web2: info}}
  - caption: "Both list core2 in depends_on: whichever web server answers, its traffic may need core2. So the shop is inside CHG-1001's blast radius."
    mark: {ipam.services: {shop on web1: {depends_on: warn}, shop on web2: {depends_on: warn}}}
  - caption: "Both list priya as Owner. She is the one who must accept the risk, and the one the Communication field names."
    mark: {ipam.services: {shop on web1: {owner: ok}, shop on web2: {owner: ok}}}
```

```show
title: "The blast radius, asked of NetBox"
text: "The two shop services with their depends_on lists, then who is assigned to them."
simplifies: "The same two API calls as Task 1, with jq printing the raw fields instead of sentences. Each depends_on entry is cut to its device name (… marks the cut), and the contact list to the shop's four lines of 21."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-request, PYITE run 2026-12-24"}
simulate:
  - caption: "Both services named shop, each with its depends_on list: core2 is in both, next to core1, edge1 and edge2."
    run:
      cmd: "curl -s ... \"$NETBOX_URL/api/ipam/services/?name=shop\" | jq -c '.results[] | {name, ...}'"
      out: |
        {"name":"shop","parent":"web1","device":null,"cf":{"depends_on":[…
          …"name":"core1"… …"name":"core2"… …"name":"edge1"… …"name":"edge2"…]}}
        {"name":"shop","parent":"web2","device":null,"cf":{"depends_on":[…
          …"name":"core1"… …"name":"core2"… …"name":"edge1"… …"name":"edge2"…]}}
      hl: {'"name":"core2"': warn}
  - caption: "Who is assigned to those services, and in which role: priya as Owner, sam as Operator, once per service."
    run:
      cmd: "curl -s ... \"$NETBOX_URL/api/tenancy/contact-assignments/\" | jq -c '.results[] | {object: ...}'"
      out: |
        {"object":"shop","type":"ipam.service","contact":"priya","role":"Owner"}
        {"object":"shop","type":"ipam.service","contact":"priya","role":"Owner"}
        {"object":"shop","type":"ipam.service","contact":"sam","role":"Operator"}
        {"object":"shop","type":"ipam.service","contact":"sam","role":"Operator"}
      hl: {'"contact":"priya","role":"Owner"': ok}
```

**Predict.** `cust1` comes in through `isp1` and `edge1`. Is it inside CHG-1001's blast radius?

**Task 1.** Read the blast radius from NetBox, then open CHG-1001. First the two questions:

```bash on:ctl
. /etc/copperleaf/env; nb-wait
curl -sS -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/services/?limit=50" | jq -r '.results[]
  | select([.custom_fields.depends_on[]?.name] | index("core2"))
  | "\(.name) on \(.parent.name): depends on \([.custom_fields.depends_on[].name] | join(", "))"'
curl -sS -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/tenancy/contact-assignments/?object_type=ipam.service&limit=50" \
  | jq -r '.results[] | "\(.object.name): \(.contact.name) (\(.role.name))"'
```

| Part | Meaning |
|---|---|
| `. /etc/copperleaf/env` | sets `NETBOX_URL` and `NETBOX_TOKEN`; `nb-wait` waits until NetBox holds Copperleaf's data |
| `/api/ipam/services/?limit=50` | all services, up to 50 in one page |
| `select([...depends_on[]?.name] \| index("core2"))` | keep a service only if a device named `core2` is in its list |
| `.parent.name` | the device the service runs on |
| `contact-assignments/?object_type=ipam.service` | who is assigned to services, with their role |

Now open the form: [Open Gitea](web:git:3000), sign in as `you` / `you-lab-pw1` (a test account of this lab),
go to `ops/tracker` → **Issues** → **New issue** → **Change request**, and look at its fields. You can fill it there,
or write the same text on `ctl` and send it with `chg open TITLE BODYFILE LABEL`, which makes the same API call. For
the **Rollback trigger**, write what most first drafts say, and see what review makes of it:

```bash on:ctl
mkdir -p ~/changes/CHG-1001
cat > ~/changes/CHG-1001/request.md <<'EOF'
### Why

The edge2-core2 optic (edge2 eth3, core2 eth2) has flapped twice; facilities pull it tomorrow. The spare pair edge2 eth5 - core2 eth5 is cabled. If we don't move the link first, core2 loses its direct uplink when the optic goes.

### What changes

core2: 10.0.0.3/31 and its OSPF settings move from eth2 to eth5. edge2: 10.0.0.2/31 and its OSPF settings move from eth3 to eth5. routers/core2.conf and routers/edge2.conf in netops/network, deployed by the pipeline.

### Risk

medium

### Blast radius

shop (web1 and web2, owner priya, operator sam): both services list core2 and edge2 in depends_on. web2 sits behind core2 alone; cust2's traffic to web1 crosses edge2 and core2.

### Window

today, one hour, outside the shop's busy hours (to agree with priya)

### Plan

1. chg-check pre CHG-1001; /go only if it is clean
2. Drain core2 (ssh core2: router ospf, max-metric router-lsa administrative); wait until edge2 reaches web1's LAN through edge1
3. Pull request: the two addresses and their OSPF lines to eth5; merge; the pipeline deploys edge2 and core2
4. Wait for core2's OSPF adjacency to edge2 on eth5 (Full)
5. Undrain core2 (no max-metric router-lsa administrative)
6. chg-check post CHG-1001; NetBox: the two addresses on eth5

### Pre-check

chg-check pre: every OSPF adjacency Full, every BGP session Established, probe loss 0 % from cust1 and cust2.

### Rollback trigger

Roll back if the shop looks unhealthy.

### Rollback plan

Revert the pull request's merge commit through the pipeline (the old optic is still in until facilities pull it), then undrain core2.

### Post-check

chg-check post: no difference from the pre-check except the edge2-core2 adjacency's interfaces (edge2 eth3 to eth5, core2 eth2 to eth5).

### Communication

priya before the window, at go and at the end; the shop team's channel if it rolls back.
EOF
chg open "CHG-1001 core2: uplink to edge2 on the new port" ~/changes/CHG-1001/request.md change
```

`chg open` prints the new issue's number: `#5`, after the four issues the team opened before you. The label
`change` is the one the form sets by itself.

### What happened

The Predict: yes. `cust1`'s traffic never crosses `core2` on its way to `web1`, but the shop as a service lists
`core2` and `edge2`, so the shop is in the blast radius, and every customer of it with it. The blast radius is about
services and their owners, not about one customer's path. That is also why the list comes from NetBox: it names the
owner, priya, whose approval the change needs.

Within a few seconds sam answers on the issue: his review is the next
Part.

```quiz
question: "A colleague writes the blast radius of CHG-1001 as \"core2 and edge2\". What is missing?"
choices:
  - text: "The services that depend on them and who owns those services: the shop, and priya"
    correct: true
    why: "The devices are what the change touches; the blast radius is what that could hurt, which is the services in their depends_on, and the people behind them."
  - text: "Nothing: the routers are the blast radius"
    why: "A reviewer can't judge the risk from device names alone. The shop's owner must accept it, so the shop has to be named."
  - text: "Every device in NetBox, to be safe"
    why: "Listing everything tells the reviewer nothing. The depends_on lists say which services can actually be hurt."
```

## Part 2 — A rollback trigger that can be measured

### Why

Halfway through a window, something looks odd. Is it the change? Is it bad enough? Under pressure people argue,
and the longer they argue, the longer customers suffer. A trigger written before the window ends the argument: the
measurement crosses the threshold, and you roll back. sam's review asks for exactly that.

### How

A trigger needs three parts: a **metric** the team really measures, a **threshold**, and a **duration**. The
duration trades two errors against each other. Google's Site Reliability Engineering (SRE) Workbook names them for
alerts: **precision**, "The proportion of events detected that were significant", and **detection time**, "How long
it takes to send notifications".

A short duration holds few probes, so one stray loss is a large share of them and fires the trigger (poor
precision). A very long one dilutes a real loss and lets customers suffer before you act (slow detection).
Copperleaf's team uses 30 seconds of probe loss, the window `chg-watch` reads, and the threshold fits it: at one
probe a second, a single lost probe is 3.3 % of 30, under the 5 %, and two are 6.7 %, over it.

```show
title: "The review, on the issue"
text: "What happens on CHG-1001 after you open it with a vague trigger, then fix it."
simplifies: "The colleagues are pyite-bots rules in this lab's Gitea (configs: bots.yaml); their words are shortened. Each answers within about 10 seconds."
scene:
  type: ladder
  from: "chg-window bots.yaml: sam-review-trigger-vague, priya-approves"
  parties: [{you: you}, {tracker: "ops/tracker #5"}, {sam: sam}, {priya: priya}]
simulate:
  - caption: "You open CHG-1001. Its Rollback trigger reads: roll back if the shop looks unhealthy."
    send: [{from: you, to: tracker, label: "open CHG-1001"}]
  - caption: "sam reads it. The trigger holds no number, so nobody could tell in the window when it fired. He asks for the metric, the threshold and how long."
    send: [{from: sam, to: tracker, label: "trigger can't be measured"}]
    mark: {sam: {text: review, tone: warn}}
  - caption: "You edit the request: probe loss over 5 % for 30 s, or a BGP session to an ISP down. Then you comment /ready."
    send: [{from: you, to: tracker, label: "edit trigger, /ready"}]
  - caption: "priya reads the trigger again. Now it names a measured condition, so she sets chg:approved and names the shop's busy hours."
    send: [{from: priya, to: tracker, label: "chg:approved"}]
    mark: {priya: {text: approved, tone: ok}}
```

Read sam's comment first: `chg show 5`, or the issue in Gitea.

**Predict.** If you comment `/ready` before changing the trigger, what will priya do?

**Task 2.** Replace the trigger with a measured one, send the new text, then comment `/ready`:

```bash on:ctl
sed -i 's|^Roll back if the shop looks unhealthy\.$|Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch), or any BGP session to an ISP down (chg-check show).|' ~/changes/CHG-1001/request.md
N=$(chg number CHG-1001); T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  "http://git:3000/api/v1/repos/ops/tracker/issues/$N" \
  -d "$(jq -n --rawfile b ~/changes/CHG-1001/request.md '{body: $b}')" | jq -r '"#\(.number) edited"'
chg comment "$N" /ready
```

| Part | Meaning |
|---|---|
| `chg number CHG-1001` | the issue number whose title starts with `CHG-1001` |
| `-X PATCH .../issues/$N` | Gitea's "Edit an issue" call; `body` replaces the issue's text (the Edit button in the web page does the same) |
| `jq -n --rawfile b FILE '{body: $b}'` | the file's text as a JSON (JavaScript Object Notation) string, so quotes and new lines survive |
| `/ready` | the team's word for "ready for approval" (`ops/tracker`'s README) |

### What happened

The Predict: she waits. priya's rule reads the trigger itself, not your comment, and answers that sam's point
stands. With a number in it she sets `chg:approved` (`chg show 5` lists the labels). The rule is as simple as a
person skimming: a digit in the field. A real reviewer reads more, and so should you: "over 5 %" is measured by
`chg-watch`, "for 30 s" is the window it reads, and "BGP session down" is a line in `chg-check show`.

```quiz
question: "Which trigger lets the window act without a discussion?"
choices:
  - text: "cust2's probe loss over 5 % for 30 s, as chg-watch shows it"
    correct: true
    why: "It names a measured metric, a threshold and a duration: anyone watching chg-watch can say when it fired."
  - text: "Roll back if priya says the shop is slow"
    why: "That depends on a person noticing and deciding in the window, which is the argument the trigger is there to avoid."
  - text: "Any lost probe"
    why: "It names no share and no stretch of time, so one stray loss at any moment of the window undoes the change. A threshold over a duration can be weighed in the review."
```

## Part 3 — A window outside the busy hours

### Why

Approval says the change is acceptable; the **window** says when its risk is lowest. priya's approval names the
shop's busy hours, 12:00–14:00 shop time in America/Chicago. The form asks for the window in Coordinated Universal
Time (UTC), because the routers, the logs and the pipeline all keep UTC. A window copied from a clock in another
time zone is how a change lands in the middle of lunch.

### How

Let the machine convert rather than counting hours in your head: `date` on `ctl` reads a time given in a named
zone, `TZ="America/Chicago"` inside the date string, and `-u` prints it in UTC. The offset between Chicago and UTC
is not the same all year, which is one more reason not to write it from memory.

```show
title: "priya's busy hours in UTC"
text: "Two conversions, then a window that avoids them."
simplifies: "Only the two conversions; the window itself is chosen in Task 3."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-request, GNU date on pyite/auto, PYITE run 2026-12-24"}
simulate:
  - caption: "The busy hours start at 12:00 in Chicago. In UTC that is:"
    run:
      cmd: "date -u -d 'TZ=\"America/Chicago\" 12:00'"
      out: "Thu Dec 24 18:00:00 UTC 2026"
      hl: {"18:00:00 UTC": warn}
  - caption: "And they end at 14:00 Chicago time. The window must not overlap the two."
    run:
      cmd: "date -u -d 'TZ=\"America/Chicago\" 14:00'"
      out: "Thu Dec 24 20:00:00 UTC 2026"
      hl: {"20:00:00 UTC": warn}
```

**Task 3.** Convert the busy hours, pick a one-hour window today that stays clear of them, write it into the
request, and tell priya:

```bash on:ctl
date -u -d 'TZ="America/Chicago" 12:00'; date -u -d 'TZ="America/Chicago" 14:00'
W="$(date -u +%F) $(date -u -d '+1 hour' +%H):00-$(date -u -d '+2 hour' +%H):00 UTC"; echo "$W"
```

If that hour overlaps the busy hours you just printed, set `W` by hand, for example `W="$(date -u +%F) 21:00-22:00
UTC"`. Then:

```bash on:ctl
sed -i "/^### Window$/,/^### Plan$/s|^today, .*|$W|" ~/changes/CHG-1001/request.md
N=$(chg number CHG-1001); T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH \
  "http://git:3000/api/v1/repos/ops/tracker/issues/$N" \
  -d "$(jq -n --rawfile b ~/changes/CHG-1001/request.md '{body: $b}')" | jq -r '"#\(.number) edited"'
chg comment "$N" "Window: $W, outside the busy hours (12:00-14:00 America/Chicago). I'll tell you at go and at the end."
chg show "$N" | head -n 3
```

`sed -i "/^### Window$/,/^### Plan$/s|^today, .*|$W|"` replaces the placeholder line only between the Window and
Plan headings, so no other field is touched.

### What happened

CHG-1001 now carries `change` and `chg:approved`, a trigger with numbers, and a window in UTC with a start and an
end. In the states of `chg-primer` it went draft, review, approved, and with the window it is scheduled. Nothing
on the network has changed yet. The record already does its work: anyone on the team can see what will happen,
when, and when it will be undone. The next lab opens the window with the pre-check.

```quiz
question: "priya approved CHG-1001, but the window you wrote falls inside the shop's busy hours. What is the right move?"
choices:
  - text: "Move the window and tell priya: the approval was for a change outside the busy hours"
    correct: true
    why: "Her approval named the condition. A window inside it is a different risk from the one she accepted."
  - text: "Keep it: the change is approved"
    why: "Approval and timing are separate questions; the busy hours are when a mistake hurts most customers."
  - text: "Remove chg:approved yourself"
    why: "The approval is priya's to give or take back; moving the window keeps her decision valid."
```

## Summary

- You wrote CHG-1001 before anyone touched a router, in a form whose required fields ask what a reviewer would ask.
- You read its blast radius from NetBox: both shop services list core2 in their dependencies, and priya owns them.
- The blast radius names services and their owners, not only the devices the change touches.
- sam's review rejected a trigger without a number, and priya approved only once the trigger had a number in it; a real reviewer also checks that it names a metric, a threshold and a duration.
- The trigger's duration is a trade-off: a short one fires on a stray loss, a long one lets customers suffer before you act.
- Approval says a change is acceptable; the window, written in UTC outside the busy hours, says when its risk is lowest.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Change request | the written record of one change: why, what, the risk, what it could hurt, when, the plan and the way back | A change request is a form that asks a reviewer's questions |
| Issue form | a file in the repository that describes the fields of a new issue and which are required | A change request is a form that asks a reviewer's questions |
| Blast radius | everything a change could hurt: the devices it touches and the services that depend on them | Blast radius: read it, don't remember it |
| Rollback trigger | the measured condition that makes you undo the change without a discussion | A rollback trigger is a number decided in advance |
| Precision | the share of detected events that were significant | Part 2 — A rollback trigger that can be measured |
| Detection time | how long it takes to send notifications | Part 2 — A rollback trigger that can be measured |
| Window | the agreed time for the change, chosen for when its risk is lowest | Part 3 — A window outside the busy hours |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-window-request
```

## Security lens

- The change request is the first place an unreviewed change would show up as missing. `chg list all` on `ctl`
  lists every change request; a router change without one is the thing to ask about.
- Approval is a label anyone with write access to `ops/tracker` can set. Gitea records who set it (the issue's
  timeline: `GET /repos/ops/tracker/issues/5/timeline`), so check the approver, not just the label.
- The NetBox token on `ctl` reads the whole source of truth. Keep such tokens scoped and out of change requests
  and logs; this one is a lab-only test value.

## Further consideration

1. Copperleaf's form makes every field required, even for a one-line change. When does a required field help the
   reviewer, and when does it teach people to type filler? How would you tell from the requests?
2. The blast radius comes from `depends_on`, which people keep up to date by hand. What would you check, and how
   often, so that a missing dependency is found before a change relies on the list?

## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), control text from [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): CM-3 review and approve proposed configuration-controlled changes; CM-4 analyze changes prior to implementation; the abstract, a catalog of controls for information systems and organizations (Introduction, Concepts)
- [NIST SP 800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-128.pdf)): Appendix E sample change request, its fields and the work plan with a back-out plan (Introduction)
- [Gitea docs, Issue and pull request templates](https://docs.gitea.com/usage/issue-pull-request-templates): issue forms in YAML, field types (markdown, textarea, input, dropdown), `required` validations, `title` and `labels` (Introduction, Concepts, Task 1)
- [Gitea API, Edit an issue](https://docs.gitea.com/api/operations/issue-edit-issue/): `PATCH /repos/{owner}/{repo}/issues/{index}` with `body` (Tasks 2 and 3)
- [Gitea API, List an issue's comments and events](https://docs.gitea.com/api/operations/issue-get-comments-and-timeline/): the timeline and its label events (Security lens)
- [NetBox docs, Custom fields](https://netboxlabs.com/docs/netbox/customization/custom-fields/): the Multiple object type; custom data in the `custom_fields` attribute (Concepts, Part 1)
- [NetBox docs, Services](https://netboxlabs.com/docs/netbox/models/ipam/service/): a service and its parent device (Part 1)
- [NetBox docs, REST API](https://netboxlabs.com/docs/netbox/integrations/rest-api/): v2 tokens in `Authorization: Bearer nbt_<key>.<token>`; related objects as brief nested representations (Part 1)
- [Google SRE Workbook, Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): precision and detection time, and short windows that fire on brief blips (Part 2)
- The colleagues' answers come from this series' `pyite-bots` rules (`configs/git.sh`, rules from `bots.yaml`): sam's review, priya's approval and her busy hours (Parts 2 and 3).
