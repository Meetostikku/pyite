# Configuration as code

## Before you start

- `auto-yang-frr`: Yet Another Next Generation (YANG) datastores (`candidate`, `running`, operational) and atomic transactions in Free Range Routing (FRR).
- `auto-gnmi-frr`: model-driven get and set from an automation host, `replace` versus `merge`, idempotence, and the `frr-api` client.
- `auto-telemetry-frr`: watching live operational state.
- `auto-reading-config-as-code`: deeper dive into declarative intent, canonicalized configuration-only diffs, `commit confirmed`, checkpoints, and closed-loop validation.

## Scenario

An automation runner `ci` manages FRR router `r1` (`192.168.1.1`), which connects to peer `r2` over `10.0.1.0/31`. `ci` reaches `r1`'s management daemon `mgmtd` over Secure Shell (SSH) with the same small `frr-api` client you used in `auto-gnmi-frr`; this time the SSH access is already set up.

The source of truth for `r1`'s `lo0` interface lives on `ci` in `/opt/netops/intent/r1-lo0.json` (description `prod-loopback`, address `10.255.10.1/32`, enabled). Last night at 3 a.m., an on-call engineer edited `r1` by hand through the Command-Line Interface (CLI), changing the description to `temp-3am-hotfix` and adding a temporary address `10.255.99.1/32`, and never updated the intent file.

In this lab you detect and reconcile that configuration drift from `ci`, protect risky changes with a saved golden checkpoint and a rollback timer, and roll out a version-2 intent change through a deployment pipeline that validates live state and rolls itself back when validation fails.

FRR has the building blocks for all of this (YANG datastores, `replace` edits, a commit history with rollback, and save/load of whole configurations) but not every finished feature a commercial router ships. Where FRR lacks one, most notably `commit confirmed`, the lab builds it from those blocks and says so.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `ci` | automation runner (`frr-api`, `jq`, scripts) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (FRR) | `lo` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (drift) | `eth1` `192.168.1.1/24` → `ci`; `eth2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (FRR) | `lo` `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1` |

## Concepts for this lab

### Declarative intent, diffs, and drift

**Imperative** scripts list step-by-step edits ("add this address, then delete that line"), which break if the router's starting state is unexpected. **Declarative** configuration as code stores the complete desired end state in structured JavaScript Object Notation (JSON) or YAML Ain't Markup Language (YAML) files under version control. For the full methodology and fleet rollout patterns, see `auto-reading-config-as-code`.

Because the desired state is a JSON file and the router's `running` datastore is a structured YANG tree, a program can fetch the live configuration, canonicalize both JSON documents, and run a unified **`diff`**. Reading the configuration view (`frr-api get config`, which reads running) and never the state view is essential, because state mixes in dynamic operational fields (`if-index`, `mtu`, up/down counters) that never belong in an intent file.

Canonicalization is what makes automated diffs reliable. Two semantically identical JSON objects can still fail a raw text diff if keys appear in a different order, if indentation differs, or if the live response includes the YANG list key (`"name": "lo0"`) that you already gave in the path. A drift detector therefore runs four mechanical steps: fetch running for the path, unwrap the target object and strip the key, sort all keys alphabetically with `jq -S`, and run `diff -u` so `-` lines show what is on the router now and `+` lines show what the intent file requires.

Any difference between the intent file and running is **configuration drift**, usually caused by an undocumented manual change. Pushing the intent file with a `merge` would restore the description but leave `10.255.99.1/32` behind; pushing it with **`replace`** at `/frr-interface:lib/interface[name="lo0"]` overwrites the whole `lo0` subtree, so `r1` converges to the exact intent file in one idempotent commit.

```mermaid
flowchart LR
  INT["Intent file<br/>(r1-lo0.json)"] --> DIFF{"diff against<br/>r1 running"}
  DIFF -->|"drift found"| PUSH["frr-api set<br/>replace"]
  PUSH --> VAL{"Validate<br/>state + diff"}
  VAL -->|fail| RB["mgmt rollback<br/>to the commit before"]
  VAL -->|pass| DONE["Deploy validated"]
```

### Checkpoints, commit confirmed, and rollback

In October 2021, a single routine maintenance command on Meta's backbone disconnected all its data centers and withdrew its Border Gateway Protocol (BGP) routes, cutting off remote access to the very routers engineers needed to fix (Meta Engineering post-mortem, 2021). When a bad change breaks your management path, an external script cannot push an undo: the router itself must rescue you. Routers offer three related safety nets:

- **A commit history.** FRR's `mgmtd` records every committed transaction with a timestamp ID (`show mgmt commit-history`, the last 10), and `mgmt rollback commit-id <ID>` (or `mgmt rollback last <N>`) restores running to exactly that commit, in one transaction. Later commits are dropped from the history.
- **Named checkpoints**: a full snapshot of running kept on the router to return to hours or weeks later. FRR has no named checkpoints, but `mgmt save-config running <file>` writes the whole running datastore as YANG JSON, and `mgmt load-config <file> replace` followed by `mgmt commit apply` puts it back. That pair *is* a checkpoint, with a file name as its name.
- **`commit confirmed`** (standardized for the Network Configuration Protocol (NETCONF) in Request for Comments (RFC) 6241 §8.4, and built into Junos, Nokia SR Linux and most other commercial router software): commit with a countdown timer. If you don't confirm before it runs out (because your change cut you off), the router rolls back by itself. **FRR has no `commit confirmed`.** In Part 2 you build one on `r1` from a background timer and `mgmt rollback`, which is how operators have long done it on Linux-based routers.

The mechanisms protect different failure windows. A rollback timer is a short-horizon dead-man's switch (seconds to minutes) that rescues you immediately when a bad Access Control List (ACL), routing policy or interface shutdown severs management reachability. A checkpoint is a long-horizon baseline that lets you return cleanly hours later if a change passed every check but triggers a subtle failure under peak load. The commit history sits between: precise, but only ten deep.

```mermaid
sequenceDiagram
  participant O as operator
  participant R as r1 (FRR)
  O->>R: note commit ID, start a 10 s rollback timer
  O->>R: commit the risky change
  Note over R: running updated, timer counting
  Note over O,R: management lost — nobody cancels the timer
  Note over R: t = 10 s
  R-->>R: mgmt rollback commit-id (the noted ID)
```

### Closed-loop validation: three layers of defence

An `OK` from the router proves only that the YANG schema accepted your change. Safe configuration-as-code pipelines layer three independent checks:

1. **Pre-flight schema validation** (`mgmtd` checks every edit against the YANG model before it reaches the candidate) catches syntax errors, wrong types and impossible values before anything touches running.
2. **A rollback safety net** (a recorded commit ID, a rollback timer, or a saved checkpoint) guarantees recovery even if the change breaks management connectivity or causes a delayed outage.
3. **Closed-loop post-change validation** checks both configuration (zero drift via `diff.sh`) and live state (the managed interfaces really are up) immediately after every push, before marking the deployment healthy.

Consider why that third layer is non-negotiable: an intent file that accidentally sets `"enabled": false` on `lo0` is 100% valid YANG, is accepted by `frr-api set`, and reports `NO_DRIFT` in `diff.sh`, yet silently takes the loopback down. Only reading live state catches it. You will try exactly that in Part 3.

## Part 1 — Detecting and reconciling drift

### Comparing desired state against running configuration

The intent file `/opt/netops/intent/r1-lo0.json` on `ci` declares the exact desired subtree for `r1`'s `lo0`, in the same YANG JSON that `mgmtd` speaks. The helper script `/opt/netops/diff.sh` fetches `r1`'s running configuration for `lo0` with `frr-api get config`, strips the list key `"name"`, normalizes both documents with `jq -S`, and runs `diff -u`.

```show
title: Drift detection and reconciliation over SSH
text: "Live: SSH traffic on ci–r1 (TCP 22). Before Task 1, diff.sh exposes the 3 a.m. manual edits on r1 lo0."
live:
  link: ci:eth1
  filter: tcp port 22
  label: "SSH to mgmtd"
  color: "#1c7ed6"
tables:
  "r1: lo0 running vs intent":
    columns: [field, intent, running]
    rows:
      - [description, prod-loopback, temp-3am-hotfix]
      - [addresses, 10.255.10.1/32, "10.255.10.1/32, 10.255.99.1/32"]
      - [enabled, "true", "(not set)"]
simulate:
  - caption: "ci runs diff.sh: frr-api get config reads r1's running lo0 and compares it with r1-lo0.json."
    send:
      - {from: ci, to: r1, label: "get config lo0", color: "#1c7ed6"}
      - {from: r1, to: ci, label: "temp-3am-hotfix + .99", color: "#c92a2a", at: 0.7}
    ports: {r1:eth1: {text: "DRIFT_DETECTED", tone: bad}}
  - caption: "Task 1 pushes r1-lo0.json with replace. r1 restores prod-loopback and removes 10.255.99.1/32."
    send:
      - {from: ci, to: r1, label: "set replace r1-lo0.json", color: "#2b8a3e"}
    ports: {r1:eth1: {text: "NO_DRIFT", tone: ok}}
    tables:
      "r1: lo0 running vs intent":
        set:
          - [description, prod-loopback, prod-loopback]
          - [addresses, 10.255.10.1/32, 10.255.10.1/32]
          - [enabled, "true", "true"]
```

Inspect the intent file and the drift detector, then run it (or **Check configuration drift on r1 lo0** from **Tests**):

```bash on:ci
cat /opt/netops/intent/r1-lo0.json
cat /opt/netops/diff.sh
/opt/netops/diff.sh
```

```text
--- r1 running
+++ intent
@@ -1,13 +1,10 @@
 {
-  "description": "temp-3am-hotfix",
+  "description": "prod-loopback",
   "frr-zebra:zebra": {
+    "enabled": true,
     "ipv4-addrs": [
       {
         "ip": "10.255.10.1",
-        "prefix-length": 32
-      },
-      {
-        "ip": "10.255.99.1",
         "prefix-length": 32
       }
     ]
DRIFT_DETECTED
```

Lines prefixed with `-` exist on `r1` right now (`temp-3am-hotfix`, the second address) and will be removed or replaced; lines prefixed with `+` come from the intent file and will be applied. The `"enabled": true` line is drift too: the intent says it explicitly, and `r1`'s configuration doesn't. (`diff` lines up the two lists by text, which is why the removed address shows up as a split `prefix-length` block.)

`/opt/netops/validate.sh`, which you will use in Part 3, already fails for the same reason:

```text
VALIDATION_FAIL: lo0=up eth2=up drift=found
```

**Predict:** `diff.sh` reads the configuration view (`frr-api get config`). What would happen to the diff if it used `frr-api get all` instead?

**Task 1.** On `ci`, reconcile the drift on `r1`'s `lo0` by pushing `/opt/netops/intent/r1-lo0.json` with `frr-api set replace` at `/frr-interface:lib/interface[name="lo0"]`, then re-run `/opt/netops/diff.sh` to confirm `NO_DRIFT`.

```bash on:ci
frr-api set replace '/frr-interface:lib/interface[name="lo0"]' @/opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh
```

```text
OK: committed (or nothing to change)
NO_DRIFT
```

### What happened

Before the push, `diff.sh` printed the drift and exited non-zero (`DRIFT_DETECTED`). `replace` at `/frr-interface:lib/interface[name="lo0"]` replaced the entire `lo0` subtree in one commit: `zebra` removed `10.255.99.1/32` from the interface, restored `prod-loopback`, and recorded `enabled`. Running `diff.sh` again printed `NO_DRIFT` and exited `0`.

Reading configuration was essential. Here is what `get all` returns for an interface:

```bash on:ci
frr-api get all '/frr-interface:lib/interface[name="eth2"]' | head -12
```

```text
{
  "frr-interface:lib": {
    "interface": [
      {
        "name": "eth2",
        "vrf": "default",
        "description": "to-r2",
        "state": {
          "if-index": 23928,
          "mtu": 1500,
          "mtu6": 1500,
          "speed": 10000,
```

`vrf`, `if-index`, `mtu` and the up/down counters never appear in an intent file, so diffing against them would report false drift on every run (and `up-count` changes every time a link bounces).

> **Think about it:** Sometimes a 3 a.m. hotfix was actually necessary to keep the network up. What should an operator do before letting an automated drift-reconciliation job overwrite a manual change?

## Part 2 — Checkpoints, rollback, and a rollback timer

### Testing a safety rope before you need it

Before any risky change, an operator or pipeline saves a checkpoint, so getting back is one command. Even better, a rollback timer is a dead-man's switch: if the change locks you out so you can't cancel the timer, the router rolls itself back when the timer expires.

```show
title: A rollback timer undoes an unconfirmed change
text: "Simulated. r1 saves golden.json, applies a bad change with a 10 s rollback timer running, and reverts when nobody cancels it."
tables:
  "r1: eth2 description":
    columns: [time, running, timer]
    rows:
      - ["t = 0 s", to-r2, idle]
simulate:
  - caption: "You save /etc/frr/golden.json, note the newest commit ID, start a 10 s rollback timer, and set description broken-change."
    ports: {r1:eth2: {text: "timer: 10s", tone: warn}}
    tables:
      "r1: eth2 description":
        set:
          - ["t = 2 s", broken-change, "counting down"]
  - caption: "What-if lockout: nobody cancels the timer. At 10 s r1 runs mgmt rollback commit-id and eth2 is back to to-r2."
    ports: {r1:eth2: {text: "rolled back", tone: ok}}
    tables:
      "r1: eth2 description":
        set:
          - ["t = 12 s", to-r2, "fired"]
```

**Task 2.** On `r1`, save a golden checkpoint: write the whole running datastore to `/etc/frr/golden.json` with `mgmt save-config`, look inside it, and note the commit it was taken at.

```on:r1
configure terminal
mgmt save-config running /etc/frr/golden.json
end
show mgmt commit-history
```

```bash on:r1
ls -l /etc/frr/golden.json
jq -c '[.["frr-interface:lib"].interface[] | {name, description}]' /etc/frr/golden.json
```

```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201200127746816990 2026-12-01T20:01:27,746816990
   1 20261201200113234564898 2026-12-01T20:01:13,234564898
```

```text
-rw-r-----    1 frr      frr           1041 Dec  1 20:01 /etc/frr/golden.json
[{"name":"eth1","description":"to-ci"},{"name":"eth2","description":"to-r2"},{"name":"lo","description":null},{"name":"lo0","description":"prod-loopback"}]
```

Each line of the commit history is one transaction: its slot (`0` is the newest), its ID, and when it was recorded, by `r1`'s clock. Slot 1 is the startup configuration loaded when `r1` booted; slot 0 is your Task 1 replace. The checkpoint is the same YANG JSON you have been reading all along, for the whole router: four interfaces, with `lo0` already corrected.

### What if a change locks you out?

**Predict:** You note the newest commit ID, start a timer that rolls back to it in 10 seconds, then change `eth2`'s description to `broken-change` and never cancel the timer. What does `eth2`'s description read at second 2, and at second 12? What does the commit history look like afterwards?

Run this in `r1`'s shell. The first line stores the newest commit ID; the second starts the timer in the background; the third is the risky change:

```bash on:r1
ID=$(vtysh -c 'show mgmt commit-history' | awk '$1 == "0" {print $2}'); echo $ID
( sleep 10; vtysh -c 'configure terminal' -c "mgmt rollback commit-id $ID" ) >/dev/null 2>&1 &
vtysh -c 'configure terminal' -c 'interface eth2' -c 'description broken-change'
sleep 2; date +%T; vtysh -c 'show interface eth2 json' | jq -r .eth2.description
sleep 10; date +%T; vtysh -c 'show interface eth2 json' | jq -r .eth2.description
vtysh -c 'show mgmt commit-history'
```

```text
20261201200127746816990
20:01:35
broken-change
20:01:45
to-r2
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201200127746816990 2026-12-01T20:01:27,746816990
   1 20261201200113234564898 2026-12-01T20:01:13,234564898
```

To *confirm* a change instead, you would cancel the timer before it fires: `kill $!` (the process ID of the last background job). Here nobody did, as if the change had cut you off.

Now try the long-horizon tool. Make another bad change, then put the golden checkpoint back with `mgmt load-config ... replace`, which loads the file into the candidate in place of what is there, and commit:

```on:r1
configure terminal
interface eth2
 description another-bad-idea
exit
end
configure terminal file-lock
mgmt load-config /etc/frr/golden.json replace
mgmt commit apply
end
show interface eth2 json
```

`eth2`'s description is `to-r2` again.

### What happened

Two seconds after the change, running showed `broken-change`. At ten seconds the background timer ran `mgmt rollback commit-id`, and `r1` restored running to that commit in one transaction: `eth2` was back to `to-r2`, and the `broken-change` commit had vanished from the history (rollback drops the commits after the one you return to). That is a `commit confirmed` built from two pieces FRR does have. It runs *on the router*, which is the whole point: it works even when nobody can reach `r1` any more.

The golden checkpoint covers what the history can't: it doesn't scroll away after ten commits, and you can copy it off the router, keep it in version control, or load it onto a replacement router. `mgmt load-config golden.json replace` plus `mgmt commit apply` made running equal to the checkpoint in one transaction.

> **Think about it:** Why is a rollback timer effective against a bad firewall or routing change that breaks management access, yet *not* a substitute for post-change checks of live state?

## Part 3 — Closed-loop deployment and validation

### Turning intent + push + checks into one repeatable pipeline

In production configuration as code, engineers don't run ad-hoc `frr-api set` commands by hand. They edit the intent file, review the change, and run a pipeline script (`/opt/netops/deploy.sh`) that:

1. Records the newest commit ID on `r1` as its rollback point.
2. Pushes the declarative intent file with `replace`.
3. Runs `/opt/netops/validate.sh`, which checks zero drift (`diff.sh`) **and** live state: `lo0` and `eth2` operationally up, read from `show interface ... json` (FRR's YANG state has no oper-status leaf; see `auto-yang-frr`).
4. Records `DEPLOY_VALIDATED <time> commit <ID>` in `/tmp/deploy-report.txt` if every check passes. If validation fails, it runs `mgmt rollback commit-id` to the rollback point, checks that `r1` is healthy again, and records `DEPLOY_ROLLED_BACK`.

Step 4's automatic rollback is the pipeline's version of `commit confirmed`. It relies on `ci` still reaching `r1`; the router-side timer from Part 2 is the version that doesn't.

```show
title: Closed-loop deployment pushes v2 intent and validates state
text: "Simulated. deploy.sh pushes prod-loopback-v2, then validates live state and zero drift; a failed validation rolls back."
simulate:
  - caption: "deploy.sh records r1's newest commit ID, then pushes r1-lo0.json with replace."
    send:
      - {from: ci, to: r1, label: "set replace (v2)", color: "#1c7ed6"}
    ports: {r1:eth1: {text: "applying v2", tone: info}}
  - caption: "validate.sh reads lo0 and eth2 state from r1 and confirms zero drift."
    send:
      - {from: ci, to: r1, label: "state + diff", color: "#e8590c"}
      - {from: r1, to: ci, label: "lo0=up eth2=up", color: "#2b8a3e", at: 0.7}
    ports: {ci:eth1: {text: "DEPLOY_VALIDATED", tone: ok}}
```

Inspect the two scripts on `ci` first:

```bash on:ci
cat /opt/netops/validate.sh
cat /opt/netops/deploy.sh
```

**Predict:** If someone set `"enabled": false` for `lo0` in the intent file and ran `/opt/netops/deploy.sh`, what would `frr-api set` say, what would `diff.sh` say, and what would `validate.sh` say? What should `r1` look like afterwards?

### What if the intent itself is wrong?

Try it. Keep a copy of the good intent, break it, and deploy:

```bash on:ci
cp /opt/netops/intent/r1-lo0.json /root/r1-lo0.good.json
jq '.["frr-interface:interface"][0]["frr-zebra:zebra"].enabled = false' /root/r1-lo0.good.json > /opt/netops/intent/r1-lo0.json
/opt/netops/deploy.sh
```

```text
[1/4] Rollback point: r1 commit 20261201200145501709957
[2/4] Pushing declarative intent to r1 (replace)...
OK: committed (or nothing to change)
[3/4] Running post-change validation...
VALIDATION_FAIL: lo0=down eth2=up drift=none
[4/4] Validation failed: rolling r1 back to commit 20261201200145501709957...
DEPLOY_ROLLED_BACK 2026-12-01T20:01:57Z to commit 20261201200145501709957, r1 healthy
```

The push succeeded (it is valid YANG) and there was no drift (the router matched the broken intent exactly), but `lo0=down`. The pipeline rolled `r1` back by itself and then checked the router's state again: `r1 healthy`. On `r1`, `show interface lo0 json` shows `lo0` up, with one more `linkDowns` than before: the short outage the pipeline caught.

**Task 3.** On `ci`, restore the good intent, change its `description` to `prod-loopback-v2`, run `/opt/netops/deploy.sh`, and confirm both `VALIDATION_PASS` and `DEPLOY_VALIDATED`.

```bash on:ci
cp /root/r1-lo0.good.json /opt/netops/intent/r1-lo0.json
jq '.["frr-interface:interface"][0].description = "prod-loopback-v2"' /opt/netops/intent/r1-lo0.json > /tmp/r1-lo0.json
mv /tmp/r1-lo0.json /opt/netops/intent/r1-lo0.json
/opt/netops/deploy.sh
```

```text
[1/4] Rollback point: r1 commit 20261201200145501709957
[2/4] Pushing declarative intent to r1 (replace)...
OK: committed (or nothing to change)
[3/4] Running post-change validation...
VALIDATION_PASS: lo0=up eth2=up drift=none
[4/4] Recording validation report...
DEPLOY_VALIDATED 2026-12-01T20:02:01Z commit 20261201200158467477548
```

Verify the final state on `r1`:

```on:r1
show mgmt commit-history
show interface lo0 json
```

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201200158467477548 2026-12-01T20:01:58,467477548
   1 20261201200145501709957 2026-12-01T20:01:45,501709957
   2 20261201200145471597041 2026-12-01T20:01:45,471597041
   3 20261201200127746816990 2026-12-01T20:01:27,746816990
   4 20261201200113234564898 2026-12-01T20:01:13,234564898
```

### What happened

`deploy.sh` pushed the updated intent with `replace`, `validate.sh` found zero drift and both interfaces up, and the report records the commit ID the deployment produced (slot 0). The failed what-if deployment is nowhere in the history: the rollback removed it. Slots 1 and 2 are your `load-config` restore and the `another-bad-idea` change from Part 2.

The prediction's answer: `frr-api set` said `OK`, `diff.sh` said `NO_DRIFT`, **and only the state check caught `lo0=down`.** That is why configuration as code pairs declarative intent with operational checks.

<details class="deeper"><summary>Going deeper: absence is not a value</summary>

Why does the intent file say `"enabled": true` at all, when `true` is how the interface starts? Because of what happened when this lab was first written without it. The intent then had no `enabled` leaf; the broken deploy set `"enabled": false`; and the rollback restored running to a configuration with no `enabled` leaf. Running was correct, but `lo0` stayed **down**: deleting `enabled: false` from FRR's configuration does not bring an interface back up, only an explicit `enabled: true` (the CLI's `no shutdown`) does. The rollback had restored the configuration tree, not the device.

Two lessons. Intent should state what you mean, not rely on defaults. And post-rollback validation is not optional: `deploy.sh` now checks `r1`'s state again after rolling back and says `STILL BROKEN, call a human` if it isn't healthy.

</details>

<details class="deeper"><summary>Going deeper: scaling configuration as code to a fleet</summary>

Here `ci` manages one router with a JSON file and shell scripts. Across hundreds of routers, teams store per-site intent in Git, generate device payloads from templates or Python models, test changes first in a virtual twin (like containerlab!), roll out in canary waves (one rack, then one row, then the fleet), and halt automatically if telemetry shows rising drops or session flaps. Tools such as Ansible, Nornir or Terraform do the fleet orchestration; the per-device steps are the ones you just ran.

</details>

## Implementation notes

- **What FRR provides, and what the lab builds.** FRR 10.4's `mgmtd` provides the YANG datastores, `replace` edits, a 10-entry commit history with `mgmt rollback commit-id` / `last N`, and `mgmt save-config` / `mgmt load-config`. It has no named checkpoints and no `commit confirmed`. The golden checkpoint here is a saved file; the rollback timer is a shell background job on `r1`; the pipeline's automatic rollback lives in `deploy.sh`.
- **`mgmtd` scope.** Only `zebra` (interfaces, addresses) and `staticd` (static routes) configuration is in `mgmtd`'s datastores in FRR 10.4. Rollback and save/load cover those; BGP and Open Shortest Path First (OSPF) configuration is outside them.
- **NETCONF confirmed-commit.** RFC 6241 §8.4 defines `<commit><confirmed/></commit>` for NETCONF over SSH. The OpenConfig gRPC Network Management Interface (gNMI) `Set` commits immediately with no timer, so gNMI pipelines also record a rollback point before pushing, exactly as `deploy.sh` does.
- **State, not YANG, for link status.** FRR's YANG interface state has no oper-status leaf, so `validate.sh` reads `show interface <name> json`.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-config-as-code-frr
```

## Further consideration

1. A colleague argues that once every router is managed by `deploy.sh`, engineers should never have write access to the CLI. What are the operational pros and cons of "break-glass" CLI access during an emergency?
2. `validate.sh` here checks only `r1`'s local interface state. What additional end-to-end or control-plane checks would you add before declaring a BGP routing-policy deployment healthy?
3. Explain the difference between a **pre-flight** check (YANG validation of each edit), a **rollback timer** (Part 2), and a **post-change** check (`validate.sh`). Give one failure mode that only each of the three catches.
4. `mgmtd` keeps only the last 10 commits. A pipeline that makes many small commits can push its own rollback point out of the history before it needs it. How would you make `deploy.sh` robust against that?
5. In a fleet of 200 routers, a bug in a shared template pushes a broken prefix list to all 200 routers in parallel. How do canary waves and automated telemetry gates contain the blast radius?

## Reference

- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241#section-8.4): NETCONF Confirmed Commit Capability and automatic rollback semantics (Concepts, Part 2).
- [OpenConfig gNMI Specification §3.3–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `Get` (`CONFIG` vs `STATE`) and atomic `Set` (`replace`), for comparison (Concepts, Part 1).
- [FRR MGMTd (Management Daemon)](https://docs.frrouting.org/en/latest/mgmtd.html): `mgmt edit`, `show mgmt commit-history`, `mgmt rollback`, `mgmt save-config`, `mgmt load-config` (Parts 1–3).
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): real-world incident illustrating why automated safety checks and rollback mechanisms matter (Concepts).
