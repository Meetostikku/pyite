# Model-driven operations troubleshooting

## Introduction

**What this lab is.** Automation moves the work from a person at a keyboard to scripts that run on a
schedule. When something goes wrong, the symptom often shows up far from the cause: in a report, in
an alert, or in a ticket from someone who only saw the effect. This lab hands you
three such tickets on a team's nightly automation, and asks you to trace each one to where it lives.

**Where the module's story stands.** `auto-primer` told how operators asked for routers that
programs could drive, and the module's labs built the pieces: the data model and datastores in
`auto-yang`, `Get` and `Set` over the gRPC Network Management Interface (gNMI) in `auto-gnmi`, and
intent files with checks in `auto-config-as-code`. Here those pieces are in daily use by a team, and
your job is to read them the way you would read any other network problem: from the evidence.

**Where this lab fits.** It is the last lab of the module *Model-driven operations and telemetry*,
after `auto-config-as-code`. It runs on SR Linux only.

## Before you start

- `auto-yang` and `auto-reading-yang-datastores`: the `running` and `state` datastores, and `config false`
  leaves.
- `auto-gnmi` and `auto-reading-gnmi-telemetry`: the gRPC Network Management Interface (gNMI), its
  `Get` with a data type, and `Set` with `update` against `replace`.
- `auto-config-as-code` and `auto-reading-config-as-code`: the intent file, `diff.sh`, `deploy.sh` and
  `validate.sh` this lab's team runs, and closed-loop validation.

## Scenario

It is Thursday, Dec 24. The team that runs `r1` keeps its intent for `lo0` in a file on `ci` and has a
nightly job run `/opt/netops/deploy.sh` at 02:00: push the intent over gNMI, run `validate.sh`, write a
report. Since Monday, three tickets have come in. Each comes from someone who saw a symptom, not a cause.
Find the cause, fix it where it lives with the smallest change, and confirm it with the evidence the
person who wrote the ticket would accept. Work them in order: each one's symptom is easier to read once the
one before is fixed.

| Node | Role | Address | Loopback |
|---|---|---|---|
| `ci` | automation runner: `gnmic`, `jq`, the team's scripts in `/opt/netops` | `eth1` `192.168.1.10/24` | — |
| `r1` | Nokia SR Linux, the managed router, gNMI on `192.168.1.1:57400` | `e1-1` `192.168.1.1/24`; `e1-2` `10.0.1.0/31` → `r2` | `system0` `10.255.0.1`; `lo0` (from the intent file) |
| `r2` | Nokia SR Linux, run by another team | `e1-1` `10.0.1.1/31` → `r1` | `system0` `10.255.0.2` |

`/opt/netops/reports/changes.log` on `ci` is the team's change log; `nightly.log` next to it has one line per
night from the deploy.

> **What's real here.** SR Linux, its gNMI server and `gnmic` are the real programs; every message you read
> comes from them. The lines in `nightly.log` and `changes.log` before today were written when the lab
> started.

> **Tested.** The lab's checks were run against the routers on Dec 27, 2026: the fault checks fail before
> the fixes and pass after them.

## Concepts for this lab

### A method for a model-driven problem

Between a line in an intent file and the router sit a script, a gNMI request and a datastore. The method is
the same for every ticket:

1. **Reproduce the symptom** the way the person saw it: the report's last line, the address that answers,
   the link that is down.
2. **Run the script's request by hand**, with the same path, data type and operation, and read the whole
   answer, not only the script's verdict.
3. **Ask the router what it holds**: `running` for configuration, `state` for what is really happening.
4. **Find where the wrong behavior comes from**: the intent file, the script, or the router.
5. **Fix it there**, deliver it the way the nightly job does, and confirm it with the ticket's evidence.

### Where each answer lives

| Question | Where to ask |
|---|---|
| What the nightly run said, and what changed this week | `tail /opt/netops/reports/nightly.log`, `cat /opt/netops/reports/changes.log` on `ci` |
| What a script really sends | `cat /opt/netops/<script>.sh`: the path, the `--type`, the `set` flags |
| What `r1` is configured with | `gnmic … get --type config --path …`, or `info from running …` in `sr_cli` |
| What `r1` is doing | `gnmic … get --type state --path …`, or `show interface brief` in `sr_cli` |
| Whether a Set did what was meant | the same `Get` before and after the Set |

Every `gnmic` command in this lab starts the same way; it is written `gnmic …` below:

```bash on:ci
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify get --encoding json_ietf --type config --path /interface[name=lo0]
```

- `-a 192.168.1.1:57400`: `r1`'s gNMI server, its address and port.
- `-u admin -p NokiaSrl1!`: the lab's login on SR Linux.
- `--skip-verify`: accept the router's lab certificate without checking it (a lab shortcut, never in production).
- `get`: the gNMI `Get` Remote Procedure Call (RPC). `--encoding json_ietf` asks for JavaScript Object
  Notation (JSON) as Request for Comments (RFC) 7951 encodes it.
- `--type config`: the data type, here configuration leaves only; `state` asks for the read-only ones too.
- `--path /interface[name=lo0]`: the path to read in the router's Yet Another Next Generation (YANG) model.

### Two datastores, two questions

`running` holds what someone configured; `state` holds what the router reports, the read-only `config false`
leaves (operational state, counters, timestamps) next to the configuration. A gNMI `Get` picks between them
with its data type: `CONFIG`, `STATE`, `OPERATIONAL` or `ALL`. A comparison is only as good as the question it
asks: an intent file holds configuration, so it can only ever match configuration.

### What a Set does to what is already there

A gNMI `SetRequest` carries `delete`, `replace` and `update` operations, applied as one transaction. The
gNMI specification: an `update` that names an existing path changes the leaves it names and leaves the rest
as they were, while a `replace` makes the subtree at the path hold exactly what the request carries, with
leaves it doesn't name removed or returned to their defaults. Both succeed; they leave different routers
behind. `auto-gnmi` measured the difference on this same `lo0`.

### A validation that can fail

A post-change check earns its place only if it would fail on the problem it is for. Two habits keep it
honest: read the state of everything the change depends on, not only the object it changed; and, once, break
the thing on purpose and see the check go red. A commit that succeeded proves the configuration was valid,
not that the network works (`auto-reading-config-as-code`).

## Part 1 — Ticket 1: drift every night, and nobody touched r1

> **Ticket.** "Since Tuesday the drift report says DRIFT_DETECTED every single run, and the nightly deploy
> stops at validation. Nobody has logged in to r1 since Monday. We've started ignoring it, which worries me.
> — team lead"

### Where to look

Reproduce it, then read what the report says differs, line by line:

```bash on:ci
tail -n 4 /opt/netops/reports/nightly.log
cat /opt/netops/reports/changes.log
/opt/netops/diff.sh
cat /opt/netops/diff.sh
```

```show
title: "Live: gNMI between ci and r1"
text: "Live: TCP port 57400 on ci's link to r1. Run diff.sh and a Get by hand, and see each request cross the link."
live:
  link: ci:eth1
  filter: tcp port 57400
  label: "gNMI (TLS/HTTP/2)"
  color: "#1c7ed6"
```

Then make the script's request yourself, once with each data type, and compare the answers with the
intent file:

```bash on:ci
gnmic … get --encoding json_ietf --type config --path /interface[name=lo0]
gnmic … get --encoding json_ietf --type state --path /interface[name=lo0]
jq . /opt/netops/intent/r1-lo0.json
```

**Predict.** If nobody changed `r1`, which lines in the report's diff could still differ from the intent file
on every run, and why would they change between runs?

**Task 1.** Make the drift report compare like with like, so it reports only real differences between `r1`
and the intent file. Change nothing on `r1`. Run **The drift report** in **Tests**: it may still say
`DRIFT_DETECTED`, if a difference is real.

**What the check confirms.** `diff.sh` runs to its verdict, and its output lists none of `r1`'s read-only
leaves.

## Part 2 — Ticket 2: a retired address still answers

> **Ticket.** "CHG-311 retired 10.255.99.1 from r1's lo0 on Monday. The intent file has only 10.255.10.1, the
> change was reviewed, and the deploy has run every night since. 10.255.99.1 still answers from r1. — address
> management"

### Where to look

With the drift report fixed, it shows the real difference. Run the deploy as the nightly job does, then read
`r1` before and after it:

```bash on:ci
/opt/netops/diff.sh
gnmic … get --encoding json_ietf --type config --path /interface[name=lo0]/subinterface[index=0]/ipv4
/opt/netops/deploy.sh
gnmic … get --encoding json_ietf --type config --path /interface[name=lo0]/subinterface[index=0]/ipv4
cat /opt/netops/deploy.sh
```

```show
title: "Live: the deploy's Set and the Gets around it"
text: "Live: TCP port 57400 on ci's link to r1. One Set from deploy.sh, then validate.sh's Gets."
live:
  link: ci:eth1
  filter: tcp port 57400
  label: "gNMI (TLS/HTTP/2)"
  color: "#2b8a3e"
```

**Predict.** The Set in `deploy.sh` returns without an error, and the intent file lists one address. After
the Set, how many addresses will `lo0` have, and what would decide that?

**Task 2.** Make the deploy leave `r1`'s `lo0` exactly as the intent file describes it, then deliver it the
way the nightly job does: run `/opt/netops/deploy.sh`. Don't edit `r1` by hand.

**What the check confirms.** The drift report ends with `NO_DRIFT`, and `/tmp/deploy-report.txt` says
`DEPLOY_VALIDATED`.

## Part 3 — Ticket 3: the link to r2 is down, and validation passes

> **Ticket.** "Since our maintenance window on Wednesday (CHG-318), r2 has had no link to r1: 10.0.1.0 doesn't
> answer from r2. Your team says the deploy validates r1 after every run and r1 is fine. We checked our side
> twice. — r2 team"

### Where to look

Start from the ticket's evidence, then from the validation's:

```bash on:r1
show interface brief
info from running interface ethernet-1/2 admin-state
info from state interface ethernet-1/2 oper-state
```

```bash on:ci
/opt/netops/validate.sh
cat /opt/netops/validate.sh
```

```show
title: "Live: the link between r1 and r2"
text: "Live: IP packets on r1's link to r2. A link that is down carries nothing at all."
live:
  link: r1:e1-2
  filter: "ip"
  label: "r1–r2"
  color: "#e8590c"
```

**Predict.** `validate.sh` prints `VALIDATION_PASS`. Which states does it read from `r1`, and could it have
printed anything else on Wednesday night?

**Task 3.** Bring the `r1`–`r2` link back up from `r1`'s side, and make the validation read the state the
deploy depends on, so that it would fail the next time the link is down. Run **The post-change validation**
in **Tests**.

**What the check confirms.** `r1`'s `ethernet-1/2` is operationally up, and `validate.sh` reports it in its
last line.

## Summary

- You worked three tickets with one method: reproduce the symptom, repeat the request by hand, ask
  the router what it holds, find where the wrong behavior comes from, and fix it there.
- Reproducing a symptom the way the person saw it gives you the evidence that will later show the
  ticket is closed.
- A script's verdict is a summary. The whole answer to the request it sends says more.
- The cause of a wrong result can sit in the intent file, in the script or on the router, and each
  has its own place to look.
- One Set request is applied as one transaction.
- A fix is finished when it is delivered the way the normal job delivers it and confirmed with the
  ticket's own evidence.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intent file | The file that holds what the team wants the router's configuration to be | A method for a model-driven problem |
| Symptom | What the person who wrote the ticket saw, which is not yet the cause | A method for a model-driven problem |
| Change log | The team's own record of what was changed and when | Where each answer lives |
| Path | Names the part of the router's YANG model to read | Where each answer lives |
| Set request | One message whose operations are applied as one transaction | What a Set does to what is already there |
| Evidence | What the person who wrote the ticket saw, checked again to show that the fix worked | A method for a model-driven problem |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-troubleshooting
```

## Security lens

- A drift report that people have learned to skip is a monitoring gap: a real change by an intruder would be
  easy to miss. Keep the report something the team reads.
- The scripts on `ci` hold the router's login in plain text, as in the earlier labs. On a real runner it
  belongs in a secret store, readable only by the job.
- `--skip-verify` accepts any certificate, so a host in the middle could answer as `r1`. Real automation
  checks the router's certificate against a known authority.
- The change log and the router's own commit history are two records. When they disagree, the router's is
  the one that says what happened.

## Further consideration

1. Ticket 1 made the whole deploy stop at validation for three nights. Would you rather a drift report that
   people have stopped reading stop the deploy, or only warn? What could each choice hide?
2. Ticket 2's Set succeeded every night. What could the deploy log about each Set, so that the log
   shows what the router held afterwards?
3. How would you test a validation script itself, without breaking the production link?
4. Each ticket's cause was a small edit to a script, reviewed by nobody. Which of the `auto-gitops` and
   `auto-cicd` habits would have caught each one, and at which stage?

## Reference

- [gNMI specification](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): §3.3, the `Get` data types `CONFIG`, `STATE`, `OPERATIONAL` and `ALL` (Ticket 1); §3.4.3 and §3.4.4, one `SetRequest` as one transaction, and what `replace` and `update` do to the leaves they don't name (Ticket 2).
- [RFC 8342, Network Management Datastore Architecture](https://www.rfc-editor.org/rfc/rfc8342.html): configuration datastores against the operational state datastore (Ticket 1).
- [RFC 7950, YANG 1.1](https://www.rfc-editor.org/rfc/rfc7950.html): `config false` nodes are state data (Ticket 1).
- [gnmic: get](https://gnmic.openconfig.net/cmd/get/) and [gnmic: set](https://gnmic.openconfig.net/cmd/set/): `--type`, `--update-path`/`--update-file` and `--replace-path`/`--replace-file` (Tickets 1 and 2).
- [Nokia SR Linux documentation](https://documentation.nokia.com/srlinux/): `show interface brief`, `info from running` and `info from state` (Ticket 3).
