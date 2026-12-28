# Configuration as code

## Before you start

- `auto-yang`: Yet Another Next Generation (YANG) datastores (`candidate`, `running`, `state`) and atomic transactions.
- `auto-gnmi`: gRPC Network Management Interface (gNMI) `Get`, `Set` with `replace` versus `update`, and idempotence.
- `auto-telemetry`: verifying live operational state over gNMI.
- `auto-reading-config-as-code`: deeper dive into declarative intent, canonicalized `CONFIG`-only diffs, `commit confirmed`, checkpoints, and closed-loop validation.

## Scenario

An automation runner, `ci`, manages the Nokia SR Linux router `r1` (`192.168.1.1:57400`). `r1` connects to its peer `r2` over `10.0.1.0/31`. Both routers run SR Linux because it has a full YANG model, named checkpoints, `commit confirmed` (a commit that undoes itself unless you confirm it in time) and a gNMI server. FRRouting (FRR) has none of these natively; its twin lab, `auto-config-as-code-frr`, builds the same ideas from files and scripts.

The source of truth for `r1`'s `lo0` interface is a file on `ci`: `/opt/netops/intent/r1-lo0.json`. It says `description: "prod-loopback"` and address `10.255.10.1/32`. Last night at 3 a.m., an on-call engineer edited `r1` by hand in the Command-Line Interface (CLI). They changed the description to `"temp-3am-hotfix"` and added a temporary address, `10.255.99.1/32`. They never updated the intent file.

In this lab you work from `ci` in three steps:

1. Detect that configuration drift and reconcile it (Part 1).
2. Protect risky changes with a named rollback checkpoint and `commit confirmed` (Part 2).
3. Roll out a version-2 intent change through a closed-loop pipeline that checks live operational state (Part 3).

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `ci` | automation runner (`gnmic`, `jq`, scripts) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (drift) | `e1-1` `192.168.1.1/24` → `ci`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |

## Concepts for this lab

### Declarative intent, diffs, and drift

**Imperative** scripts list step-by-step edits ("add this address, then delete that line"), which break if the router's starting state is unexpected. **Declarative** configuration as code stores the complete desired end state in structured JavaScript Object Notation (JSON) or YAML Ain't Markup Language (YAML) files under version control. For the full methodology and fleet rollout patterns, see `auto-reading-config-as-code`.

The idea is older than any router's Application Programming Interface (API) (see Background). Describing configuration as a desired state instead of typing commands is the idea behind what is now called infrastructure as code. Network operators asked for the same thing at the Internet Architecture Board's 2002 workshop, reported in Request for Comments (RFC) 3535: given configuration A and configuration B, generate the operations to get from A to B with minimal changes, and let text tools like diff and version control work on configurations ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). This lab does both.

The desired state is a JSON file. The router's `running` datastore is a structured YANG tree. So a program can compare the two directly: fetch the live configuration over gNMI with **`--type config`**, tidy both JSON documents into the same shape, and run a unified **`diff`**.

Ask for `config`, never `state`. The `state` view mixes in operational fields (`ifindex`, `last-change`, `oper-state`, counters) that never belong in an intent file, so every comparison would show false differences.

**Canonicalization** is that tidying step, and it is what makes an automated diff reliable. Two JSON objects that mean the same thing can still differ as text:

- the keys come in a different order (`"description"` before `"admin-state"`);
- the indentation differs;
- the live answer includes the YANG list key (`"name": "lo0"`), which lives in the gNMI path, not in the intent file.

So a drift detector runs four mechanical steps:

1. Fetch `running` with `gnmic get --type config`.
2. Unwrap the target object and strip the keys that are already in the path.
3. Sort all keys alphabetically with `jq -S`.
4. Run `diff -u`. Lines starting with `-` show what is on the router now; lines starting with `+` show what the intent file requires.

Any difference between the intent file and `running` is **configuration drift**, usually from an undocumented manual change such as the 3 a.m. hotfix. How you push the intent file decides whether the drift goes away:

- gNMI `update` merges the file in. It would restore `description` but leave `10.255.99.1/32` behind.
- gNMI **`replace`** at `/interface[name=lo0]` overwrites the whole subtree, atomically. `r1` then matches the intent file exactly, in one idempotent Remote Procedure Call (RPC).

```mermaid
flowchart LR
  INT["Intent file<br/>(r1-lo0.json)"] --> DIFF{"diff against<br/>r1 running"}
  DIFF -->|"drift found"| PUSH["gNMI Set<br/>(replace)"]
  PUSH --> VAL{"Validate<br/>state + diff"}
  VAL -->|fail| RB["Rollback to<br/>checkpoint"]
  VAL -->|pass| DONE["Deploy validated"]
```

### Checkpoints, commit confirmed, and rollback

**A real incident.** On 4 October 2021, a command meant to assess Meta's backbone capacity disconnected all of its data centers from each other. Its Domain Name System (DNS) servers then withdrew their Border Gateway Protocol (BGP) announcements. The outage also took down the tools engineers would have used to repair it remotely, so they had to work on site (Meta Engineering post-mortem, 2021).

When a bad change breaks your management path, an external script cannot push an undo. The router itself must rescue you. Two safety nets on the router exist for this:

- **Named checkpoints.** A full snapshot of `running`, saved on the router (`tools system configuration generate-checkpoint name golden`). Rolling back loads the snapshot into `candidate` and commits it in one atomic transaction.
- **`commit confirmed`.** It is standardized for the Network Configuration Protocol (NETCONF) in RFC 6241 §8.4, and SR Linux has it natively. It commits a candidate with a countdown timer (`commit confirmed timeout 10`). You must run `commit confirmed accept` before the timer expires. If you can't, because your change broke the management path, the router rolls back to the previous configuration by itself.

The two protect different time windows:

| Safety net | Horizon | Rescues you when |
|---|---|---|
| `commit confirmed` | seconds to minutes: a dead-man's switch | a bad Access Control List (ACL), routing policy or interface shutdown cuts management access before any script can send an undo |
| named checkpoint | hours: a baseline on the router's disk (`/etc/opt/srlinux/checkpoint/`) | a change passed `commit confirmed` and the first checks, but causes a subtle application failure later, under peak load |

```mermaid
sequenceDiagram
  participant O as operator / runner
  participant R as r1 (SR Linux)
  O->>R: commit confirmed timeout 10
  Note over R: running updated, 10 s timer starts
  Note over O,R: management lost — no accept arrives
  Note over R: timer expires at t = 10 s
  R-->>R: automatic rollback to previous running
```

### Closed-loop validation: three layers of defense

A `SetResponse OK` from gNMI proves only that the YANG schema accepted your change. Safe configuration-as-code pipelines stack three independent checks:

1. **Pre-flight schema validation** (`commit validate` or gNMI's implicit candidate validation) catches syntax errors, wrong types, and broken `leafref` pointers before anything touches `running`.
2. **A rollback safety net** (`commit confirmed` or a pre-change named checkpoint) guarantees recovery even if the change breaks management connectivity or causes a delayed outage.
3. **Closed-loop post-change validation** runs right after every push, before the deployment is marked healthy. It queries `config`, to confirm zero drift with `diff.sh`, and `state`, to confirm `oper-state: "up"` on the managed interfaces.

Why the third layer can't be skipped: a change can be valid YANG and match its intent file exactly, yet still break the network. Only reading `state` shows what the router is actually doing, and stops the rollout before a mistake spreads across a fleet. Part 3 asks you to predict one such case.

## Part 1 — Detecting and reconciling drift

### Comparing desired state against running configuration

The intent file `/opt/netops/intent/r1-lo0.json` on `ci` declares the exact desired subtree for `r1` `lo0`. The helper script `/opt/netops/diff.sh` runs the four steps from Concepts:

1. It fetches `r1`'s live configuration for `/interface[name=lo0]` over gNMI (`--type config`).
2. It strips the list key `"name"`, which lives in the path, not in the file.
3. It normalizes both JSON documents with `jq -S`.
4. It runs `diff -u`.

```show
title: Drift detection and reconciliation
text: "Live: gNMI traffic on ci–r1 (TCP 57400). Before Task 1, diff.sh exposes the 3 a.m. manual edits on r1 lo0."
live:
  link: ci:eth1
  filter: tcp port 57400
  label: "gNMI (TLS/HTTP/2)"
  color: "#1c7ed6"
tables:
  "r1: lo0 running vs intent":
    columns: [field, intent, running]
    rows:
      - [description, prod-loopback, temp-3am-hotfix]
      - [addresses, 10.255.10.1/32, "10.255.10.1/32, 10.255.99.1/32"]
simulate:
  - caption: "ci runs diff.sh, fetching r1 lo0 via gNMI Get (--type config) and comparing against r1-lo0.json."
    send:
      - {from: ci, to: r1, label: "Get lo0 (config)", color: "#1c7ed6"}
      - {from: r1, to: ci, label: "temp-3am-hotfix + .99", color: "#c92a2a", at: 0.7}
    ports: {r1:e1-1: {text: "DRIFT_DETECTED", tone: bad}}
  - caption: "Task 1 pushes r1-lo0.json with gNMI Set (replace). r1 restores description prod-loopback and removes 10.255.99.1/32."
    send:
      - {from: ci, to: r1, label: "Set replace r1-lo0.json", color: "#2b8a3e"}
    ports: {r1:e1-1: {text: "NO_DRIFT", tone: ok}}
    tables:
      "r1: lo0 running vs intent":
        set:
          - [description, prod-loopback, prod-loopback]
          - [addresses, 10.255.10.1/32, 10.255.10.1/32]
```

```show
title: What diff.sh printed, and what replace did
text: The drift on r1's lo0 as diff.sh reports it, then Task 1's push and the check after it.
simplifies: The gnmic connection flags are shown as "..."; the SetResponse is trimmed to its result, and the diff to its two hunks.
scene: {type: terminal, host: "root@ci", prompt: "#", from: "auto-config-as-code, gnmic and SR Linux v25.10.1 (a throwaway run of this lab)"}
simulate:
  - caption: "diff.sh reads lo0 from r1's running (--type config) and diffs it against the intent file. The first hunk: r1 has the 3 a.m. description; the file wants prod-loopback."
    run:
      cmd: /opt/netops/diff.sh
      out: |
        --- /dev/fd/63
        +++ /dev/fd/62
        @@ -1,6 +1,6 @@
         {
           "admin-state": "enable",
        -  "description": "temp-3am-hotfix",
        +  "description": "prod-loopback",
           "subinterface": [
      hl: {'-  "description": "temp-3am-hotfix",': bad, '+  "description": "prod-loopback",': ok}
  - caption: "The second hunk: an address that is on r1 and not in the file. diff.sh exits 1 with DRIFT_DETECTED."
    run:
      out: |
        @@ -8,9 +8,6 @@
                 "address": [
                   {
                     "ip-prefix": "10.255.10.1/32"
        -          },
        -          {
        -            "ip-prefix": "10.255.99.1/32"
                   }
                 ],
        DRIFT_DETECTED
      hl: {'-            "ip-prefix": "10.255.99.1/32"': bad, DRIFT_DETECTED: bad}
  - caption: "Task 1 pushes the intent file with replace at /interface[name=lo0]. r1 answers with one REPLACE result."
    run:
      cmd: "gnmic ... set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json"
      out: |
        {
          "source": "192.168.1.1:57400",
          "time": "2026-12-19T18:37:46.343259172Z",
          "results": [
            {
              "operation": "REPLACE",
              "path": "interface[name=lo0]"
            }
          ]
        }
      hl: {'"operation": "REPLACE"': ok}
  - caption: "diff.sh again: running now equals the file, so it prints NO_DRIFT and exits 0."
    run: {cmd: /opt/netops/diff.sh, out: NO_DRIFT, hl: {NO_DRIFT: ok}}
```

Inspect the intent file and run `/opt/netops/diff.sh` (or **Check configuration drift on r1 lo0** from **Tests**):

```bash on:ci
cat /opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh || true
```

Sample output from `/opt/netops/diff.sh`:

```text
--- /dev/fd/63
+++ /dev/fd/62
@@ -1,6 +1,6 @@
 {
   "admin-state": "enable",
-  "description": "temp-3am-hotfix",
+  "description": "prod-loopback",
   "subinterface": [
     {
       "index": 0,
@@ -8,9 +8,6 @@
         "address": [
           {
             "ip-prefix": "10.255.10.1/32"
-          },
-          {
-            "ip-prefix": "10.255.99.1/32"
           }
         ],
         "admin-state": "enable"
DRIFT_DETECTED
```

Lines starting with `-` exist on `r1` right now (`temp-3am-hotfix`, `10.255.99.1/32`); they will be removed or replaced. Lines starting with `+` (`prod-loopback`) come from the intent file; they will be applied.

<details class="deeper"><summary>Going deeper: reading the diff line by line</summary>

`diff -u` prints the unified format (diffutils manual, "Detailed Description of Unified Format"):

- **`---` and `+++`** name the first and second file. `diff.sh` doesn't write either document to
  disk: it hands `diff` two process substitutions, `<(printf … "$LIVE")` and `<(printf … "$WANT")`, and
  Bash names each as an open file under `/dev/fd/`. That is why the header says `/dev/fd/63` (the live
  `running`) and `/dev/fd/62` (the intent). The FRR version of this lab passes `--label` twice to print
  readable names instead.
- **`@@ -8,9 +8,6 @@`** starts a hunk, one area where the files differ. `-8,9` means "line 8 of the
  first file, 9 lines"; `+8,6` means "line 8 of the second file, 6 lines". The second hunk above shows
  9 lines of `running` (3 of context, the 3 removed lines of `10.255.99.1/32`, 3 more of context) against 6
  of intent (the same 6 context lines). The first hunk, `-1,6 +1,6`, swaps one line for one, so both
  sides stay 6 lines long.

- **The other lines** start with one character: a space for a context line, the same in both files;
  `-` for a line only in the first file; `+` for a line only in the second. With `-u`, `diff` shows
  three lines of context around each change, which is why unchanged neighbors such as `"subinterface"`
  or `"ip-prefix"` appear at all.

Two practical points follow. Because the intent file is the *second* file, `-` always means "on the
router, not wanted" and `+` "wanted, not on the router"; swap the two arguments and every sign flips.
And the line numbers count lines of the *normalized* JSON, not of anything on the router: they only
help you find the spot in the two documents the script built.

</details>

**Predict:** `/opt/netops/diff.sh` calls `gnmic get --type config`, as Concepts advises. Suppose it called `--type state` instead, right after a clean push with no drift at all. Which kinds of `lo0` fields would still show up as `-` lines?

**Task 1.** On `ci`, reconcile the drift on `r1` `lo0`. Push `/opt/netops/intent/r1-lo0.json` with `gnmic set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json`. Then run `/opt/netops/diff.sh` again to confirm `NO_DRIFT`.

```bash on:ci
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh
```

### What happened

Before the push, `diff.sh` printed the two pieces of drift (`temp-3am-hotfix` and `10.255.99.1/32`) and exited non-zero (`DRIFT_DETECTED`). Sending the intent file with `--replace-path /interface[name=lo0]` replaced the whole `lo0` subtree atomically. That removed `10.255.99.1/32` and restored `prod-loopback`. Running `diff.sh` again printed `NO_DRIFT` and exited 0.

Querying `--type config` was essential. `--type state` includes operational fields (`ifindex`, `last-change`, `oper-state`, `statistics`) that never appear in a declarative intent file. They would show up as false drift on every run.

<details class="deeper"><summary>Going deeper: why replace at /interface[name=lo0] is safe here, and when it isn't</summary>

`--replace-path /interface[name=lo0] --replace-file r1-lo0.json` tells `r1`: "after this Set, the
whole `lo0` entry is exactly this file." Everything under `lo0` that the file doesn't mention is
deleted, whoever put it there. That is what removes `10.255.99.1/32`, and it is also the risk:

- **The file must be complete for its scope.** If someone adds a second subinterface to `lo0` on
  purpose and forgets the file, the next deploy deletes it. The intent file, not the router, is
  the source of truth for everything under the replaced path.
- **Scope is a contract between teams.** Replace at the level one team owns: an interface, a
  routing policy, a peer group. Replacing `/interface` (all of them) from a file that lists only
  loopbacks would delete every physical interface's configuration.
- **References outside the scope still count.** `network-instance default` refers to `lo0.0`. If
  the file dropped subinterface 0, the leafref from the network instance would fail and the whole
  Set would be rejected, which is the safe outcome.

A drift report is also a review aid: it is exactly the set of nodes a replace is about to change.
Pipelines usually show it to a human (or attach it to the pull request) before the first push to
a router, then run unattended once the diff is routinely empty.

</details>

> **Think about it:** Sometimes a 3 a.m. hotfix was actually necessary to keep the network up. What should an operator do before letting an automated drift-reconciliation job overwrite a manual change?

```quiz
question: "Why does diff.sh read --type config rather than --type state?"
choices:
  - text: "state adds operational leaves like counters and oper-state that are never in the intent file, so every run would show false drift"
    correct: true
    why: "Compare like with like: configuration against configuration."
  - text: "state is slower to read"
    why: "Speed isn't the issue; the extra fields are."
  - text: "config includes the 3 a.m. hotfix and state doesn't"
    why: "Both include it; state just adds a lot of noise."
```

```quiz
question: "How did the replace on /interface[name=lo0] remove the hotfix?"
choices:
  - text: "It made the whole lo0 subtree match the intent file, removing 10.255.99.1/32 and restoring the description"
    correct: true
    why: "Replace deletes anything not in the payload, atomically."
  - text: "It deleted lo0 and recreated it later"
    why: "It happened in one transaction; lo0 never disappeared."
  - text: "It merged the intent file into the existing config"
    why: "That's update, which would have left the stale address."
```

## Part 2 — Checkpoints and a rollback timer

### Testing a safety rope before you need it

Before any risky change, an operator or pipeline saves a named checkpoint on the router, so getting back is one command. Even better, `commit confirmed timeout <seconds>` starts a rollback timer, a dead-man's switch. If the change locks you out and you can't send `commit confirmed accept`, the router rolls itself back when the timer expires.

```show
title: A rollback timer undoes an unconfirmed change
text: The Task 2 drill on r1, in the order it happened, with the times r1 recorded.
simplifies: The times are r1's own (checkpoint created, commit 4 started and ended); the reads are labeled by what they returned.
scene:
  type: lanes
  from: "auto-config-as-code, SR Linux v25.10.1: checkpoint list and commit history (a throwaway run)"
  lanes: [{you: "you, in sr_cli"}, {running: running config}, {timer: rollback timer}]
  slots: [{ckpt: "18:37:52 checkpoint"}, {commit: "18:38:09.8 commit"}, {read: read at once}, {expire: "18:38:19.8 timeout"}, {after: read again}]
simulate:
  - caption: "You save a restore point (checkpoint) named golden (comment pre-change-baseline). ethernet-1/2's description in running is to-r2."
    pins: {now: ckpt}
    mark: {you.ckpt: {text: golden saved, tone: info}, running.ckpt: {text: to-r2, tone: ok}}
  - caption: "commit confirmed timeout 10 applies broken-change at once. r1 prints: Commit confirmed (automatic rollback in 10 seconds)."
    pins: {now: commit}
    mark: {you.commit: {text: commit confirmed 10, tone: warn}, running.commit: {text: broken-change, tone: warn}, timer.commit: {text: 10 s running, tone: warn}}
  - caption: "info from running reads broken-change: the change is live, not waiting for an accept."
    pins: {now: read}
    mark: {you.read: {text: info from running, tone: info}, running.read: {text: broken-change, tone: warn}}
  - caption: "No commit confirmed accept arrives. Ten seconds after the commit started, r1 loads the configuration from before it."
    pins: {now: expire}
    mark: {timer.expire: {text: no accept, tone: bad}, running.expire: {text: to-r2, tone: ok}}
  - caption: "Reading again returns to-r2. r1's commit history lists the confirmed commit, commit 4, as failed: the rollback is on record."
    pins: {now: after}
    mark: {you.after: {text: info from running, tone: info}, running.after: {text: to-r2, tone: ok}, timer.after: {text: "commit 4: failed", tone: muted}}
```

### What if a commit locks you out?

**Predict:** You change the `ethernet-1/2` description to `broken-change` with `commit confirmed timeout 10`. Then you wait 12 seconds without running `commit confirmed accept`. What will `info from running interface ethernet-1/2 description` show at second 2, and at second 12?

**Task 2.** On `r1`, save a named checkpoint called `golden`. Then run the `commit confirmed timeout 10` experiment on `ethernet-1/2` and wait 12 seconds without confirming. Verify that `r1` rolled `ethernet-1/2` back to `to-r2`, and that your `golden` checkpoint is still there.

```on:r1
tools system configuration generate-checkpoint name golden comment pre-change-baseline
info from state system configuration checkpoint *
```

```vendors
junos:
  cmd: |
    # Junos keeps one rescue configuration, not named checkpoints
    request system configuration rescue save
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/request-system-configuration-rescue-save.html
```

Sample output from `info from state system configuration checkpoint *`:

```text
    checkpoint 0 {
        name golden
        comment pre-change-baseline
        created "2026-11-30T20:16:09.116Z (now)"
        version v25.10.1
        username srlinux
        size 115666
    }
    checkpoint 1 {
        name clab-initial
        comment "set by containerlab"
        ...
    }
```

Each checkpoint records:

- its numeric slot (`checkpoint 0` is the newest);
- an optional `name` and `comment`, so humans can tell checkpoints apart;
- `created`, a Coordinated Universal Time (UTC) timestamp;
- the SR Linux `version` and the `username`;
- the snapshot `size` in bytes.

Now run the `commit confirmed timeout 10` drill on `r1`. Check at once, wait 12 seconds, and check again:

```on:r1
enter candidate
set / interface ethernet-1/2 description broken-change
commit confirmed timeout 10
info from running interface ethernet-1/2 description
```

```vendors
junos:
  cmd: |
    configure exclusive
    # make the change, then:
    commit confirmed 1
    # the timer counts minutes; commit again to keep the change
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/configure-command.html
sros:
  cmd: |
    # in the candidate, after the change:
    commit confirmed 1
    # the timer counts minutes; keep the change with: commit confirmed accept
  doc: https://documentation.nokia.com/sr/23-7-2/books/7x50-shared/md-cli-user/edit-configuration.html
```

SR Linux prints `Commit confirmed (automatic rollback in 10 seconds)` and immediately shows `description broken-change`. Wait 12 seconds without accepting, then verify the automatic rollback:

```on:r1
info from running interface ethernet-1/2 description
```

### What happened

Right after `commit confirmed timeout 10`, `running` showed `description broken-change`. No `commit confirmed accept` arrived within 10 seconds. So SR Linux loaded the configuration from before the commit, and `ethernet-1/2` went back to `description to-r2`.

Your `golden` checkpoint is still stored on `r1` (`info from state system configuration checkpoint *`). Say a later change passes `commit confirmed`, but causes a subtle application bug an hour later. Then `enter candidate`, `tools system configuration checkpoint golden load` and `commit now` restore the router to that exact baseline, in one atomic transaction.

#### What `r1` printed

The drill, captured in this lab: `commit confirmed timeout 10` with no accept, and `r1` reverting itself:

```text
r1# info from running interface ethernet-1/2 description
    description to-r2
r1# enter candidate
r1# set / interface ethernet-1/2 description broken-change
r1# commit confirmed timeout 10
Commit confirmed (automatic rollback in 10 seconds)
All changes have been committed. Leaving candidate mode.
r1# info from running interface ethernet-1/2 description
    description broken-change
```

Thirteen seconds later, with no `commit confirmed accept`:

```text
r1# info from running interface ethernet-1/2 description
    description to-r2
r1# info from state system configuration commit *
...
    commit 3 {
        type shared
        name default
        status failed
        username root
        started "2026-12-09T05:17:31.618Z (18 seconds ago)"
        ended "2026-12-09T05:17:41.632Z (8 seconds ago)"
        persist-id ""
    }
```

The change was live at once (`broken-change` in `running`), and reverted by itself when the timer ran
out. SR Linux's commit history records the confirmed commit as `failed`, ending exactly 10 seconds
after it started: the router keeps an audit trail of the rollback, not just the restored value.

<details class="deeper"><summary>Going deeper: how SR Linux runs a confirmed commit and stores checkpoints</summary>

**The timer.** A confirmed commit applies the change at once, saves the previous running
configuration and starts a timer. Nokia's documentation gives a default of 10 minutes when no
timeout is given (the lab uses 10 seconds so you can watch it). The change is kept with `commit
confirmed accept` or `tools system configuration confirmed-accept`; `commit confirmed reject` or
`tools system configuration confirmed-reject` reverts at once. If the timer runs out first, SR Linux reverts on its own, as
you saw.

**Compared with NETCONF.** RFC 6241 §8.4 has two rules worth knowing when you meet confirmed
commits elsewhere: the change is also reverted the moment the session that made it closes (unless
the commit carried `<persist>`), and a reboot before confirmation comes back with the old
configuration. Check how each platform treats a dropped Secure Shell (SSH) session before you rely
on it.

**Checkpoints.** A checkpoint is the complete running configuration saved as a JSON file on the
router's disk, plus the metadata you read: name, comment, creation time, software version, user and
size. Slot 0 is always the newest, so numbers shift as new checkpoints are made; scripts should
refer to checkpoints by `name` (the checkpoint key accepts the number or the name). `tools system
configuration checkpoint golden load` loads it into a candidate, so it goes through the same
validation and atomic commit as any other change, and you can `diff` it before committing;
`... checkpoint golden revert` loads and commits in one step.

</details>

> **Think about it:** Why is `commit confirmed` effective against a bad firewall or routing change that breaks management access, yet *not* a substitute for post-change operational checks?

```quiz
question: "commit confirmed timeout 10, and no accept. What does running show at second 2 and at second 12?"
choices:
  - text: "broken-change at second 2, to-r2 at second 12 after the automatic rollback"
    correct: true
    why: "The change is live until the timer expires unconfirmed."
  - text: "to-r2 both times, because the change waits for accept"
    why: "Commit confirmed applies immediately; accept only keeps it."
  - text: "broken-change both times"
    why: "The router rolls back by itself when the timer ends."
```

```quiz
question: "A change passed commit confirmed but causes a subtle bug an hour later. How do you recover?"
choices:
  - text: "Load the golden checkpoint into a candidate and commit it"
    correct: true
    why: "The checkpoint is a named baseline you can return to atomically."
  - text: "Wait for commit confirmed to roll it back"
    why: "Its timer only runs until you accept; after that the change is permanent."
  - text: "Reboot the router"
    why: "A reboot loads the same running configuration."
```

## Part 3 — Closed-loop deployment and validation

### Turning intent + push + checks into one repeatable pipeline

In production configuration as code, engineers never run one-off `gnmic set` commands by hand. They edit the intent file, review the change, and run a pipeline script, `/opt/netops/deploy.sh`. It does three things:

1. Pushes the declarative intent file with gNMI `replace`.
2. Runs `/opt/netops/validate.sh`. That checks zero configuration drift (`diff.sh`) **and** live operational state: `lo0.0` and `ethernet-1/2` both `oper-state: up`, read with gNMI `Get --type state`.
3. Only if every check passes, writes a timestamped report: `/tmp/deploy-report.txt` with `DEPLOY_VALIDATED <UTC timestamp>`.

```show
title: Closed-loop deployment pushes v2 intent and validates state
text: Task 3 on ci, stage by stage, with what deploy.sh printed and what r1 recorded.
simplifies: The jq edit and deploy.sh are shown as two commands; validate.sh's two gNMI Gets and its diff.sh run are one step.
scene:
  - type: lanes
    from: "auto-config-as-code, gnmic and SR Linux v25.10.1 (a throwaway run of this lab)"
    lanes: [ci, r1]
    slots: [{edit: edit intent}, {push: "1/3 push (replace)"}, {check: "2/3 validate"}, {report: "3/3 report"}]
  - {type: terminal, host: "root@ci", prompt: "#", from: "auto-config-as-code, gnmic and SR Linux v25.10.1 (a throwaway run)"}
simulate:
  - caption: "You change one value in the intent file: the description becomes prod-loopback-v2."
    pins: {now: edit}
    mark: {ci.edit: {text: prod-loopback-v2, tone: info}}
    run: {cmd: "jq '.description = \"prod-loopback-v2\"' ... (then mv into place)", out: ""}
  - caption: "deploy.sh sends the file as an overwrite (a gNMI Set replace). r1 runs it as its own private transaction (commit 5, grpcrpc-2 in its history)."
    pins: {now: push}
    mark: {ci.push: {text: overwrite (Set replace), tone: info}, r1.push: {text: commit 5 complete, tone: ok}}
    run:
      cmd: /opt/netops/deploy.sh
      out: |
        [1/3] Pushing declarative intent to r1...
  - caption: "validate.sh reads r1's live status, the state datastore (lo0.0 and ethernet-1/2 oper-state) and runs diff.sh: both up, no drift."
    pins: {now: check}
    mark: {r1.check: {text: "lo0.0 up, e1-2 up", tone: ok}, ci.check: {text: VALIDATION_PASS, tone: ok}}
    run:
      out: |
        [2/3] Running post-change validation...
        VALIDATION_PASS: lo0.0=up ethernet-1/2=up drift=none
      hl: {VALIDATION_PASS: ok}
  - caption: "Only after every check passed does deploy.sh write the report the lab's check reads."
    pins: {now: report}
    mark: {ci.report: {text: DEPLOY_VALIDATED, tone: ok}}
    run:
      out: |
        [3/3] Recording validation report...
        DEPLOY_VALIDATED 2026-12-19T18:38:51Z
      hl: {DEPLOY_VALIDATED: ok}
```

Inspect `/opt/netops/validate.sh` and `/opt/netops/deploy.sh` on `ci` first:

```bash on:ci
cat /opt/netops/validate.sh
cat /opt/netops/deploy.sh
```

**Predict:** Say someone set `admin-state: "disable"` on `lo0` in `/opt/netops/intent/r1-lo0.json` and ran `/opt/netops/deploy.sh`. What would `gnmic set` return, and what would `/opt/netops/validate.sh` return?

**Task 3.** On `ci`, change `description` in `/opt/netops/intent/r1-lo0.json` to `"prod-loopback-v2"`. Run `/opt/netops/deploy.sh`, and confirm both `VALIDATION_PASS` and `DEPLOY_VALIDATED`.

```bash on:ci
jq '.description = "prod-loopback-v2"' /opt/netops/intent/r1-lo0.json > /tmp/r1-lo0.json
mv /tmp/r1-lo0.json /opt/netops/intent/r1-lo0.json
/opt/netops/deploy.sh
```

Verify the final state on `r1`:

```on:r1
info from state interface lo0 | as json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

### What happened

`deploy.sh` ran its three steps:

1. It pushed the updated intent file to `r1` with gNMI `replace`.
2. It checked that `diff.sh` returned `NO_DRIFT`, and read `r1`'s `state` datastore to confirm `lo0.0` and `ethernet-1/2` were still `oper-state: up`.
3. It wrote `DEPLOY_VALIDATED <timestamp>` to `/tmp/deploy-report.txt`.

<details class="deeper"><summary>Going deeper: what makes a post-change check trustworthy</summary>

`validate.sh` is small, but production validators follow the same rules at any size:

- **Wait for convergence, with a deadline.** Right after a commit, an interface or a BGP session
  may still be coming up. A check retries for a bounded time (say 60 s) and fails only if the
  state never arrives. Without the retry, it fails good changes; without the deadline, it hangs.
- **Check the effect, not only the object.** `lo0.0` being up proves the interface works. A BGP
  change also needs the session state, the number of prefixes received and sent, and a reachability
  test across the path the change was meant to affect.
- **Compare before and after.** A snapshot taken before the change (routes, neighbors, prefix
  counts) and compared afterwards catches side effects nobody wrote a check for: a route that
  disappeared from a table you didn't touch.
- **Exit codes drive the pipeline.** `diff.sh` and `validate.sh` end with non-zero status on
  failure, so `deploy.sh` can stop, roll back and never write `DEPLOY_VALIDATED`. Text such as
  `VALIDATION_PASS` is for humans; the exit code is for programs.

</details>

The answer to the prediction: if `r1-lo0.json` had set `admin-state: "disable"`, `gnmic set` would have succeeded, because it is valid YANG. `diff.sh` would have reported `NO_DRIFT`, because `r1` would match the file. **But `validate.sh` would have caught `lo0.0=down` and failed the deployment.** That is why configuration as code pairs declarative intent with operational state checks.

<details class="deeper"><summary>Going deeper: scaling configuration as code to a fleet</summary>

Here `ci` manages one router with a JSON file and shell scripts. Across hundreds of routers, teams:

- store per-site intent in Git;
- generate device payloads from templates or Python models;
- test changes first in a virtual twin, such as containerlab;
- roll out in canary waves: one rack, then one row, then the fleet;
- halt automatically if streaming telemetry shows rising drops or session flaps.

</details>

```quiz
question: "The intent file sets admin-state disable on lo0. What do gnmic set, diff.sh and validate.sh report?"
choices:
  - text: "set succeeds, diff.sh says NO_DRIFT, and validate.sh fails because lo0.0 is down"
    correct: true
    why: "Valid YANG and matching intent don't mean a working network; state checks do."
  - text: "set fails because disable is invalid"
    why: "disable is a valid value; the schema can't know your intent."
  - text: "All three pass"
    why: "validate.sh checks oper-state and catches the down loopback."
```

```quiz
question: "Why does deploy.sh run diff.sh again after pushing?"
choices:
  - text: "To prove the router's configuration now matches the intent exactly"
    correct: true
    why: "NO_DRIFT after the push confirms the change landed as written."
  - text: "To roll back if anything differs"
    why: "diff.sh only reports; rollback is a separate step."
  - text: "To check interface counters"
    why: "Counters are state; validate.sh checks state."
```

## Implementation notes

- **SR Linux checkpoints versus NETCONF confirmed commit.** RFC 6241 §8.4 defines `<commit><confirmed/></commit>` for NETCONF over Secure Shell (SSH). SR Linux has the same mechanism natively in its CLI (`commit confirmed timeout <sec>` / `accept` / `reject`). It stores full JSON snapshots under `/etc/opt/srlinux/checkpoint/` with `tools system configuration generate-checkpoint`.
- **gNMI `Set` and `commit confirmed`.** The core gNMI `Set` commits at once, with no confirmed-commit timer (OpenConfig gNMI spec §3.4). OpenConfig later defined an optional commit-confirmed extension. SR Linux's gNMI server supports version 0.1.0 of it, but support across vendors is uneven. So production gNMI pipelines either take a checkpoint before calling `gnmic set`, to roll back if validation fails, or use the extension or NETCONF where the router supports them.
- **Why SR Linux, not FRR.** FRR has no native checkpoints, no `commit confirmed` and no gNMI server, so drift detection and atomic rollback need external tooling on FRR. The FRR twin, `auto-config-as-code-frr`, builds them from `mgmtd`'s commit history and scripts.

## Summary

- The intent file holds the complete desired state. You compared it with the router's running
  configuration, after putting both in the same shape, and found the drift a hand edit had left.
- You pushed the file with a replace, which removed the extra address. An update would have left it
  behind.
- The comparison reads configuration only. Live state holds fields that never belong in an intent
  file, so it would report false drift on every run.
- You saved a named checkpoint, a full snapshot of running that you can load back in one
  transaction.
- You ran a confirmed commit and never accepted it. The router undid the change by itself, which is
  what saves you when a change cuts off your access.
- You ran a pipeline that pushes the intent, checks for drift, reads live state and writes a report
  only if every check passes.
- Schema validation, a rollback safety net and a check of live state each catch a failure the other
  two miss.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Declarative | Stores the complete desired end state in files, not the steps to reach it | Declarative intent, diffs, and drift |
| Intent file | The file under version control that is the source of truth for part of the router | Declarative intent, diffs, and drift |
| Canonicalization | Putting two documents in the same shape so that only real differences show | Declarative intent, diffs, and drift |
| Configuration drift | Any difference between the intent file and the running configuration | Declarative intent, diffs, and drift |
| Replace | Overwrites a whole subtree so the router matches the file exactly | Declarative intent, diffs, and drift |
| Checkpoint | A full snapshot of running, kept to return to later | Checkpoints, commit confirmed, and rollback |
| Commit confirmed | A commit with a countdown that rolls back unless you confirm it in time | Checkpoints, commit confirmed, and rollback |
| Dead-man's switch | A timer that acts when nobody stops it; here, the rollback timer | Checkpoints, commit confirmed, and rollback |
| Pre-flight validation | Checks the change against the schema before anything touches running | Closed-loop validation: three layers of defense |
| Post-change validation | Reads configuration and live state after a push, before the change is called healthy | Closed-loop validation: three layers of defense |
| Closed-loop pipeline | Pushes the intent, then checks the real result before it reports success | Turning intent + push + checks into one repeatable pipeline |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-config-as-code
```

## Further consideration

1. A colleague argues that once every router is managed by `deploy.sh`, engineers should never have write access to the CLI. What are the operational pros and cons of "break-glass" CLI access during an emergency?
2. `validate.sh` here checks only `r1`'s local interface `oper-state`. What additional end-to-end or control-plane checks would you add before declaring a BGP routing-policy deployment healthy?
3. Explain the difference between a **pre-flight** check (`commit validate` against the YANG schema), a **rollback timer** (`commit confirmed`), and a **post-change** check (`validate.sh` against `state`). Give one failure mode that only each of the three catches.
4. In a fleet of 200 routers, a bug in a shared template pushes a broken prefix list to all 200 routers in parallel via `gnmic set`. How do canary waves and automated telemetry gates contain the blast radius?

## Background

**Desired state on servers.** In 1993 Mark Burgess wrote the first version of the CFEngine IT
automation tool
([Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess)).

**Commit confirmed.** It was first standardized for NETCONF in
[RFC 4741 §8.4](https://www.rfc-editor.org/rfc/rfc4741.html#section-8.4) (December 2006) and revised
in RFC 6241 §8.4.

## Reference

- [diffutils manual: Detailed Description of Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Detailed-Unified.html) and [Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Unified-Format.html): `---`/`+++` header, `--label`, hunk `@@ -start,count +start,count @@` (Going deeper: the diff); `diff --help` in diffutils 3.10: `-u` shows 3 lines of context by default
- [Bash manual: Process Substitution](https://www.gnu.org/software/bash/manual/html_node/Process-Substitution.html): `<(list)` passed as a file name, by named pipe or `/dev/fd` (Going deeper: the diff)
- [RFC 4741 §8.4](https://www.rfc-editor.org/rfc/rfc4741.html#section-8.4), December 2006: the first definition of the Confirmed Commit Capability (Background).
- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4): NETCONF Confirmed Commit Capability and automatic rollback semantics (Concepts, Part 2).
- [OpenConfig gNMI Specification §3.3–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `Get` (`CONFIG` vs `STATE`) and atomic `Set` (`replace`) (Parts 1, 3).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): checkpoints under `/etc/opt/srlinux/checkpoint` (0 is the newest), `tools system configuration checkpoint <id> load|revert`, `confirmed-accept`/`confirmed-reject`, commit confirmed default 10 minutes (Part 2).
- [Nokia SR Linux 26.7 System Management: CLI interface](https://documentation.nokia.com/srlinux/26-7/books/system-mgmt/cli-interface.html): `commit confirmed [timeout <1-86400>]` and `commit confirmed accept|reject` (Part 2).
- [Nokia SR Linux 25.3 data model reference: tools system](https://documentation.nokia.com/srlinux/25-3/books/data-model-reference/srl_nokia-tools-system_0.html): checkpoint key is a number or an operator-defined name; `load`, `revert`, `generate-checkpoint name … comment …` (Part 2).
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): support for v0.1.0 of the gNMI commit-confirmed extension (Implementation notes).
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): real-world incident illustrating why automated safety checks and out-of-band / rollback mechanisms matter (Concepts).
- [Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess): Burgess wrote the first version of CFEngine in 1993 (Background).
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: §3, operator requirements 6 (generate the operations from configuration A to B with minimal changes) and 10 (diff and version management tools on configurations) (Concepts: declarative intent).
