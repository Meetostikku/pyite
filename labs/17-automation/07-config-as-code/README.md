# Configuration as code

## Before you start

- `auto-yang`: Yet Another Next Generation (YANG) datastores (`candidate`, `running`, `state`) and atomic transactions.
- `auto-gnmi`: gNMI `Get`, `Set` with `replace` versus `update`, and idempotence.
- `auto-telemetry`: verifying live operational state over gNMI.
- `auto-reading-config-as-code`: deeper dive into declarative intent, canonicalized `CONFIG`-only diffs, `commit confirmed`, checkpoints, and closed-loop validation.

## Scenario

An automation runner `ci` manages Nokia SR Linux router `r1` (`192.168.1.1:57400`), which connects to peer `r2` over `10.0.1.0/31`. Both routers run SR Linux because it provides a full Yet Another Next Generation (YANG) model, named checkpoints, `commit confirmed`, and a gRPC Network Management Interface (gNMI) server; Free Range Routing (FRR) does not expose those primitives natively.

The source of truth for `r1`'s `lo0` interface lives on `ci` in `/opt/netops/intent/r1-lo0.json` (`description: "prod-loopback"`, address `10.255.10.1/32`). Last night at 3 a.m., an on-call engineer edited `r1` by hand via the Command-Line Interface (CLI) — changing the description to `"temp-3am-hotfix"` and adding a temporary address `10.255.99.1/32` — and never updated the intent file.

In this lab you detect and reconcile that configuration drift from `ci`, protect risky changes with a named rollback checkpoint and `commit confirmed`, and roll out a version-2 intent change through a closed-loop deployment pipeline that validates live operational state.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `ci` | automation runner (`gnmic`, `jq`, scripts) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (drift) | `e1-1` `192.168.1.1/24` → `ci`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |

## Concepts for this lab

### Declarative intent, diffs, and drift

**Imperative** scripts list step-by-step edits ("add this address, then delete that line"), which break if the router's starting state is unexpected. **Declarative** configuration as code stores the complete desired end state in structured JavaScript Object Notation (JSON) or YAML Ain't Markup Language (YAML) files under version control. For the full methodology and fleet rollout patterns, see `auto-reading-config-as-code`.

Because the desired state is a JSON file and the router's `running` datastore is a structured YANG tree, a program can fetch the live configuration over gNMI using **`--type config`**, canonicalize both JSON documents, and run a unified **`diff`**. Querying `config` (never `state`) is essential because `state` mixes in dynamic operational fields (`ifindex`, `last-change`, `oper-state`, counters) that never belong in an intent file.

Canonicalization is what makes automated diffs reliable. Two semantically identical JSON objects can still fail a raw text diff if keys appear in a different order (`"description"` before `"admin-state"`), if indentation differs, or if the live response includes the YANG list key (`"name": "lo0"`) that lives in the gNMI path rather than inside the intent file. A drift detector therefore runs four mechanical steps: fetch `running` via `gnmic get --type config`, unwrap the target object and strip path-encoded keys, sort all keys alphabetically with `jq -S`, and run `diff -u` so `-` lines show what currently exists on the router and `+` lines show what the intent file requires.

Any difference between the intent file and `running` is **configuration drift** — usually caused by an undocumented manual change. Suppose an on-call engineer edited `r1`'s `lo0` at 3 a.m., changing `description` to `"temp-3am-hotfix"` and adding `10.255.99.1/32`. Pushing the intent file with gNMI `update` would restore `description` but leave `10.255.99.1/32` behind; pushing it with gNMI **`replace`** at `/interface[name=lo0]` atomically overwrites the entire subtree so `r1` converges to the exact intent file in one idempotent Remote Procedure Call (RPC).

```mermaid
flowchart LR
  INT["Intent file<br/>(r1-lo0.json)"] --> DIFF{"diff against<br/>r1 running"}
  DIFF -->|"drift found"| PUSH["gNMI Set<br/>(replace)"]
  PUSH --> VAL{"Validate<br/>state + diff"}
  VAL -->|fail| RB["Rollback to<br/>checkpoint"]
  VAL -->|pass| DONE["Deploy validated"]
```

### Checkpoints, commit confirmed, and rollback

On 4 October 2021, a command meant to assess Meta's backbone capacity disconnected all of its data centers from each other. Its Domain Name System (DNS) servers then withdrew their Border Gateway Protocol (BGP) announcements, and the outage took down the tools engineers would have used to repair it remotely, so they had to work on site (Meta Engineering post-mortem, 2021). When a bad change breaks your management path, an external script cannot push an undo — the router itself must rescue you. Two router-side safety nets exist specifically for this:

- **Named checkpoints**: a full snapshot of `running` saved locally on the router (`tools system configuration generate-checkpoint name golden`). Rolling back loads the snapshot into `candidate` and commits it in one atomic transaction.
- **`commit confirmed`** (originally standardized for Network Configuration Protocol (NETCONF) in Request for Comments (RFC) 6241 §8.4, and native to SR Linux): commits a candidate with a countdown timer (`commit confirmed timeout 10`). If you do not explicitly run `commit confirmed accept` before the timer expires — because your change broke the management path — the router automatically rolls back to the prior configuration.

The two mechanisms protect different failure windows. `commit confirmed` is a short-horizon dead-man's switch (seconds to minutes) that rescues you immediately when a bad Access Control List (ACL), routing policy, or interface shutdown severs management reachability before any external script can send an undo. A named checkpoint is a long-horizon baseline stored on the router's disk (`/etc/opt/srlinux/checkpoint/`) that lets you roll back cleanly hours later if a change passed `commit confirmed` and initial checks but triggers a subtle application failure under peak load.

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

### Closed-loop validation: three layers of defence

A `SetResponse OK` from gNMI proves only that the YANG schema accepted your change. Safe configuration-as-code pipelines layer three independent checks:

1. **Pre-flight schema validation** (`commit validate` or gNMI's implicit candidate validation) catches syntax errors, wrong types, and broken `leafref` pointers before anything touches `running`.
2. **A rollback safety net** (`commit confirmed` or a pre-change named checkpoint) guarantees recovery even if the change breaks management connectivity or causes a delayed outage.
3. **Closed-loop post-change validation** queries both `config` (confirming zero drift via `diff.sh`) and `state` (confirming `oper-state: "up"` on managed interfaces) immediately after every push before marking the deployment healthy.

Consider why that third layer is non-negotiable: an intent file that accidentally sets `admin-state: "disable"` on `lo0` is 100% valid YANG, succeeds in `gnmic set`, and reports `NO_DRIFT` in `diff.sh`, yet silently takes the loopback down. Reading `state` over gNMI catches `lo0.0=down` immediately and halts the rollout before the mistake spreads across a fleet.

## Part 1 — Detecting and reconciling drift

### Comparing desired state against running configuration

The intent file `/opt/netops/intent/r1-lo0.json` on `ci` declares the exact desired subtree for `r1` `lo0`. The helper script `/opt/netops/diff.sh` fetches `r1`'s live `config` datastore for `/interface[name=lo0]` over gNMI, strips the list key `"name"` (which lives in the path rather than the file), normalizes both JSON documents with `jq -S`, and runs `diff -u`.

```show
title: Drift detection and reconciliation over gNMI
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

Lines prefixed with `-` exist on `r1` right now (`temp-3am-hotfix`, `10.255.99.1/32`) and will be removed or replaced; lines prefixed with `+` (`prod-loopback`) come from the intent file and will be applied.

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
  three lines of context around each change, which is why unchanged neighbours such as `"subinterface"`
  or `"ip-prefix"` appear at all.

Two practical points follow. Because the intent file is the *second* file, `-` always means "on the
router, not wanted" and `+` "wanted, not on the router"; swap the two arguments and every sign flips.
And the line numbers count lines of the *normalized* JSON, not of anything on the router: they only
help you find the spot in the two documents the script built.

</details>

**Predict:** Notice `/opt/netops/diff.sh` calls `gnmic get --type config` instead of `--type state`. What would happen to the diff if you queried `--type state` instead?

**Task 1.** On `ci`, reconcile the drift on `r1` `lo0` by pushing `/opt/netops/intent/r1-lo0.json` with `gnmic set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json`, then re-run `/opt/netops/diff.sh` to confirm `NO_DRIFT`.

```bash on:ci
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh
```

### What happened

Before the push, `diff.sh` printed the exact two lines of drift (`temp-3am-hotfix` and `10.255.99.1/32`) and exited non-zero (`DRIFT_DETECTED`). Sending the intent file with `--replace-path /interface[name=lo0]` replaced the entire `lo0` subtree atomically, removing `10.255.99.1/32` and restoring `prod-loopback`. Running `diff.sh` again printed `NO_DRIFT` and exited 0.

Querying `--type config` was essential: `--type state` includes dynamic operational fields (`ifindex`, `last-change`, `oper-state`, `statistics`) that never appear in a declarative intent file, which would cause false-positive drift on every run.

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

## Part 2 — Checkpoints and commit confirmed

### Testing a safety rope before you need it

Before any risky change, an operator or pipeline saves a named checkpoint on the router so rollback is one command. Even better, `commit confirmed timeout <seconds>` starts a dead-man's switch: if the change locks you out so you cannot send `commit confirmed accept`, the router rolls itself back automatically when the timer expires.

```show
title: Commit confirmed rolls back automatically if unconfirmed
text: "Simulated. r1 saves checkpoint golden, applies a bad change with a 10 s timer, and auto-reverts when no accept arrives."
tables:
  "r1: ethernet-1/2 description":
    columns: [time, running, timer]
    rows:
      - ["t = 0 s", to-r2, idle]
simulate:
  - caption: "You save a named checkpoint golden on r1, then apply description broken-change with commit confirmed timeout 10."
    ports: {r1:e1-2: {text: "confirmed: 10s", tone: warn}}
    tables:
      "r1: ethernet-1/2 description":
        set:
          - ["t = 1 s", broken-change, "counting down"]
  - caption: "What-if lockout: you wait 12 seconds without running commit confirmed accept. r1 automatically rolls back to to-r2."
    ports: {r1:e1-2: {text: "rolled back", tone: ok}}
    tables:
      "r1: ethernet-1/2 description":
        set:
          - ["t = 11 s", to-r2, "reverted"]
```

### What if a commit locks you out?

**Predict:** If you change `ethernet-1/2` description to `broken-change` using `commit confirmed timeout 10` and wait 12 seconds without running `commit confirmed accept`, what will `info from running interface ethernet-1/2 description` show at second 2 versus second 12?

**Task 2.** On `r1`, save a named checkpoint called `golden`, then run the `commit confirmed timeout 10` experiment on `ethernet-1/2`, wait 12 seconds without confirming, and verify that `r1` rolled `ethernet-1/2` back to `to-r2` while keeping your `golden` checkpoint.

```on:r1
tools system configuration generate-checkpoint name golden comment pre-change-baseline
info from state system configuration checkpoint *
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

Each checkpoint records its numeric slot (`checkpoint 0` is the newest), optional `name` and `comment` for human auditability, `created` Coordinated Universal Time (UTC) timestamp, SR Linux `version`, `username`, and snapshot `size` in bytes.

Now run the `commit confirmed timeout 10` drill on `r1`, check immediately, wait 12 seconds, and check again:

```on:r1
enter candidate
set / interface ethernet-1/2 description broken-change
commit confirmed timeout 10
info from running interface ethernet-1/2 description
```

SR Linux prints `Commit confirmed (automatic rollback in 10 seconds)` and immediately shows `description broken-change`. Wait 12 seconds without accepting, then verify the automatic rollback:

```on:r1
info from running interface ethernet-1/2 description
```

### What happened

Immediately after `commit confirmed timeout 10`, `running` showed `description broken-change`. Because no `commit confirmed accept` arrived within 10 seconds, SR Linux automatically loaded the pre-commit snapshot and reverted `ethernet-1/2` to `description to-r2`.

Meanwhile, your named `golden` checkpoint remains stored on `r1` (`info from state system configuration checkpoint *`). If a later change passes `commit confirmed` but causes a subtle application bug an hour later, `enter candidate`, `tools system configuration checkpoint golden load`, and `commit now` restores the router to that exact baseline in one atomic transaction.

<details class="deeper"><summary>Going deeper: how SR Linux runs a confirmed commit and stores checkpoints</summary>

**The timer.** A confirmed commit applies the change at once, saves the previous running
configuration and starts a timer. Nokia's documentation gives a default of 10 minutes when no
timeout is given (the lab uses 10 seconds so you can watch it). The change is kept with `commit
confirmed accept` or `tools system configuration confirmed-accept`; `commit confirmed reject` or
`tools system configuration confirmed-reject` reverts at once. If the timer runs out first, SR Linux reverts on its own, as
you saw.

**Compared with NETCONF.** RFC 6241 §8.4 adds two rules worth knowing when you meet confirmed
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

In production configuration as code, engineers never run ad-hoc `gnmic set` commands by hand. They edit the intent file, review the change, and run a pipeline script (`/opt/netops/deploy.sh`) that:

1. Pushes the declarative intent file via gNMI `replace`.
2. Runs automated validation (`/opt/netops/validate.sh`) checking both zero configuration drift (`diff.sh`) and live operational state (`lo0.0` and `ethernet-1/2` both `oper-state: up` via gNMI `Get --type state`).
3. Records a timestamped validation report (`/tmp/deploy-report.txt` containing `DEPLOY_VALIDATED <UTC timestamp>`) only if every check passes.

```show
title: Closed-loop deployment pushes v2 intent and validates state
text: "Simulated. deploy.sh pushes prod-loopback-v2 via gNMI Set, then validates live state and zero drift."
simulate:
  - caption: "ci updates r1-lo0.json to prod-loopback-v2 and deploy.sh sends gNMI Set (replace) to r1."
    send:
      - {from: ci, to: r1, label: "Set replace (v2)", color: "#1c7ed6"}
    ports: {r1:e1-1: {text: "applying v2", tone: info}}
  - caption: "validate.sh queries r1's state datastore (lo0.0 and e1-2 oper-state) and verifies zero drift via diff.sh."
    send:
      - {from: ci, to: r1, label: "Get state + diff", color: "#e8590c"}
      - {from: r1, to: ci, label: "lo0.0=up e1-2=up", color: "#2b8a3e", at: 0.7}
    ports: {ci:eth1: {text: "DEPLOY_VALIDATED", tone: ok}}
```

Inspect `/opt/netops/validate.sh` and `/opt/netops/deploy.sh` on `ci` first:

```bash on:ci
cat /opt/netops/validate.sh
cat /opt/netops/deploy.sh
```

**Predict:** If someone updated `/opt/netops/intent/r1-lo0.json` to set `admin-state: "disable"` on `lo0` and ran `/opt/netops/deploy.sh`, what would `gnmic set` return, and what would `/opt/netops/validate.sh` return?

**Task 3.** On `ci`, update `/opt/netops/intent/r1-lo0.json` so `description` is `"prod-loopback-v2"`, run `/opt/netops/deploy.sh`, and confirm both `VALIDATION_PASS` and `DEPLOY_VALIDATED`.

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

`deploy.sh` pushed the updated intent file to `r1` with gNMI `replace`, verified that `diff.sh` returned `NO_DRIFT`, queried `r1`'s `state` datastore to prove `lo0.0` and `ethernet-1/2` remained `oper-state: up`, and wrote `DEPLOY_VALIDATED <timestamp>` to `/tmp/deploy-report.txt`.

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

Notice the answer to the prediction: if `r1-lo0.json` had set `admin-state: "disable"`, `gnmic set` would have succeeded (it is valid YANG!), and `diff.sh` would have reported `NO_DRIFT`, **but `validate.sh` would have caught `lo0.0=down` and failed the deployment**. That is why configuration as code pairs declarative intent with operational state checks.

<details class="deeper"><summary>Going deeper: scaling configuration as code to a fleet</summary>

Here `ci` manages one router with a JSON file and shell scripts. Across hundreds of routers, teams store per-site intent in Git, generate device payloads from templates or Python models, test changes first in a virtual twin (like containerlab!), roll out in canary waves (one rack, then one row, then the fleet), and halt automatically if streaming telemetry shows rising drops or session flaps.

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

- **SR Linux checkpoints vs NETCONF confirmed-commit.** RFC 6241 §8.4 defines `<commit><confirmed/></commit>` for NETCONF over Secure Shell (SSH). SR Linux provides the same mechanism natively in its CLI (`commit confirmed timeout <sec>` / `accept` / `reject`) and stores full JSON snapshots under `/etc/opt/srlinux/checkpoint/` via `tools system configuration generate-checkpoint`.
- **gNMI `Set` and `commit confirmed`.** The core gNMI `Set` commits immediately without a confirmed-commit timer (OpenConfig gNMI spec §3.4). OpenConfig later defined an optional commit-confirmed extension, and SR Linux's gNMI server supports version 0.1.0 of it, but support across vendors is uneven. Production gNMI pipelines either take a pre-change checkpoint before calling `gnmic set` so they can roll back on failed validation, or use the extension or NETCONF where the router supports them.
- **Why SR Linux, not FRR.** FRR does not provide native checkpoints, `commit confirmed`, or a gNMI server, so drift detection and atomic rollback require external tooling on FRR.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-config-as-code
```

## Further consideration

1. A colleague argues that once every router is managed by `deploy.sh`, engineers should never have write access to the CLI. What are the operational pros and cons of "break-glass" CLI access during an emergency?
2. `validate.sh` here checks only `r1`'s local interface `oper-state`. What additional end-to-end or control-plane checks would you add before declaring a Border Gateway Protocol (BGP) routing-policy deployment healthy?
3. Explain the difference between a **pre-flight** check (`commit validate` against the YANG schema), a **rollback timer** (`commit confirmed`), and a **post-change** check (`validate.sh` against `state`). Give one failure mode that only each of the three catches.
4. In a fleet of 200 routers, a bug in a shared template pushes a broken prefix list to all 200 routers in parallel via `gnmic set`. How do canary waves and automated telemetry gates contain the blast radius?

## Reference

- [diffutils manual: Detailed Description of Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Detailed-Unified.html) and [Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Unified-Format.html): `---`/`+++` header, `--label`, hunk `@@ -start,count +start,count @@` (Going deeper: the diff); `diff --help` in diffutils 3.10: `-u` shows 3 lines of context by default
- [Bash manual: Process Substitution](https://www.gnu.org/software/bash/manual/html_node/Process-Substitution.html): `<(list)` passed as a file name, by named pipe or `/dev/fd` (Going deeper: the diff)
- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241#section-8.4): NETCONF Confirmed Commit Capability and automatic rollback semantics (Concepts, Part 2).
- [OpenConfig gNMI Specification §3.3–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `Get` (`CONFIG` vs `STATE`) and atomic `Set` (`replace`) (Parts 1, 3).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): checkpoints under `/etc/opt/srlinux/checkpoint` (0 is the newest), `tools system configuration checkpoint <id> load|revert`, `confirmed-accept`/`confirmed-reject`, commit confirmed default 10 minutes (Part 2).
- [Nokia SR Linux 26.7 System Management: CLI interface](https://documentation.nokia.com/srlinux/26-7/books/system-mgmt/cli-interface.html): `commit confirmed [timeout <1-86400>]` and `commit confirmed accept|reject` (Part 2).
- [Nokia SR Linux 25.3 data model reference: tools system](https://documentation.nokia.com/srlinux/25-3/books/data-model-reference/srl_nokia-tools-system_0.html): checkpoint key is a number or an operator-defined name; `load`, `revert`, `generate-checkpoint name … comment …` (Part 2).
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): support for v0.1.0 of the gNMI commit-confirmed extension (Implementation notes).
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): real-world incident illustrating why automated safety checks and out-of-band / rollback mechanisms matter (Concepts).
