# Configuration as code

## Introduction

**The problem.** **Imperative** scripts list step-by-step edits ("add this address, then delete that line"), which break if the router's starting state is unexpected. **Declarative** configuration as code stores the complete desired end state in structured JavaScript Object Notation (JSON) or YAML Ain't Markup Language (YAML) files under version control. For the full methodology and fleet rollout patterns, see `auto-reading-config-as-code`.

**Where it came from.** The idea is older than any router's Application Programming Interface (API). In 1993 Mark Burgess wrote the first version of the CFEngine IT automation tool ([Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess)). Describing configuration as a desired state instead of typing commands is the idea behind what is now called infrastructure as code. Network operators asked for the same thing at the Internet Architecture Board's 2002 workshop, reported in Request for Comments (RFC) 3535: given configuration A and configuration B, generate the operations to get from A to B with minimal changes, and let text tools like diff and version control work on configurations ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). This lab does both.

**Where this lab fits.** It is the last lab of the module *Model-driven operations and telemetry*
before `auto-troubleshooting`, and it is where the module's pieces meet: the datastores from
`auto-yang`, `Set` from `auto-gnmi`, and live checks like those in `auto-telemetry`. The reading
`auto-reading-config-as-code` explains the method in depth; this lab runs it against one router.

## Before you start

<!-- only: srl -->
- `auto-yang`: Yet Another Next Generation (YANG) datastores (`candidate`, `running`, `state`) and atomic transactions.
- `auto-gnmi`: gRPC Network Management Interface (gNMI) `Get`, `Set` with `replace` versus `update`, and idempotence.
- `auto-telemetry`: verifying live operational state over gNMI.
- `auto-reading-config-as-code`: deeper dive into declarative intent, canonicalized `CONFIG`-only diffs, `commit confirmed`, checkpoints, and closed-loop validation.
<!-- /only -->
<!-- only: frr -->
- `auto-yang-frr`: Yet Another Next Generation (YANG) datastores (`candidate`, `running`, operational) and atomic transactions in FRRouting (FRR).
- `auto-gnmi-frr`: model-driven get and set from an automation host, `replace` versus `merge`, idempotence, and the `frr-api` client.
- `auto-telemetry-frr`: watching live operational state.
- `auto-reading-config-as-code`: deeper dive into declarative intent, canonicalized configuration-only diffs, `commit confirmed`, checkpoints, and closed-loop validation.
<!-- /only -->

## Scenario

<!-- only: srl -->
An automation runner, `ci`, manages the Nokia SR Linux router `r1` (`192.168.1.1:57400`). `r1` connects to its peer `r2` over `10.0.1.0/31`. Both routers run SR Linux because it has a full YANG model, named checkpoints, `commit confirmed` (a commit that undoes itself unless you confirm it in time) and a gNMI server. FRRouting (FRR) has none of these natively; its twin lab, `auto-config-as-code-frr`, builds the same ideas from files and scripts.
<!-- /only -->
<!-- only: frr -->
An automation runner, `ci`, manages the FRR router `r1` (`192.168.1.1`). `r1` connects to its peer `r2` over `10.0.1.0/31`. `ci` reaches `r1`'s management daemon, `mgmtd`, over Secure Shell (SSH), with the same small `frr-api` client you used in `auto-gnmi-frr`. This time the SSH access is already set up.
<!-- /only -->

<!-- only: srl -->
The source of truth for `r1`'s `lo0` interface is a file on `ci`: `/opt/netops/intent/r1-lo0.json`. It says `description: "prod-loopback"` and address `10.255.10.1/32`. Last night at 3 a.m., an on-call engineer edited `r1` by hand in the Command-Line Interface (CLI). They changed the description to `"temp-3am-hotfix"` and added a temporary address, `10.255.99.1/32`. They never updated the intent file.
<!-- /only -->
<!-- only: frr -->
The source of truth for `r1`'s `lo0` interface is a file on `ci`: `/opt/netops/intent/r1-lo0.json`. It says description `prod-loopback`, address `10.255.10.1/32`, enabled. Last night at 3 a.m., an on-call engineer edited `r1` by hand in the Command-Line Interface (CLI). They changed the description to `temp-3am-hotfix` and added a temporary address, `10.255.99.1/32`. They never updated the intent file.
<!-- /only -->

In this lab you work from `ci` in three steps:

1. Detect that configuration drift and reconcile it (Part 1).
<!-- only: srl -->
2. Protect risky changes with a named rollback checkpoint and `commit confirmed` (Part 2).
3. Roll out a version-2 intent change through a closed-loop pipeline that checks live operational state (Part 3).
<!-- /only -->
<!-- only: frr -->
2. Protect risky changes with a saved golden checkpoint and a rollback timer (Part 2).
3. Roll out a version-2 intent change through a pipeline that checks live state, and rolls itself back when the check fails (Part 3).

FRR has the building blocks for all of this: YANG datastores, `replace` edits, a commit history with rollback, and save/load of whole configurations. It lacks some finished features a commercial router ships, most notably `commit confirmed`, a commit that undoes itself unless you confirm it in time. Where it does, the lab builds the feature from those blocks and says so. The SR Linux twin, `auto-config-as-code`, uses the built-in versions.
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
<!-- only: srl -->
| `ci` | automation runner (`gnmic`, `jq`, scripts) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (SR Linux) | `system0` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (drift) | `e1-1` `192.168.1.1/24` → `ci`; `e1-2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (SR Linux) | `system0` `10.255.0.2/32` | `e1-1` `10.0.1.1/31` → `r1` |
<!-- /only -->
<!-- only: frr -->
| `ci` | automation runner (`frr-api`, `jq`, scripts) | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | managed router (FRR) | `lo` `10.255.0.1/32`; `lo0` `10.255.10.1/32`, `10.255.99.1/32` (drift) | `eth1` `192.168.1.1/24` → `ci`; `eth2` `10.0.1.0/31` → `r2` |
| `r2` | peer router (FRR) | `lo` `10.255.0.2/32` | `eth1` `10.0.1.1/31` → `r1` |
<!-- /only -->

## Concepts for this lab

### Declarative intent, diffs, and drift

<!-- only: srl -->
The desired state is a JSON file. The router's `running` datastore is a structured YANG tree. So a program can compare the two directly: fetch the live configuration over gNMI with **`--type config`**, tidy both JSON documents into the same shape, and run a unified **`diff`**.
<!-- /only -->
<!-- only: frr -->
The desired state is a JSON file. The router's `running` datastore is a structured YANG tree. So a program can compare the two directly: fetch the live configuration, tidy both JSON documents into the same shape, and run a unified **`diff`**.
<!-- /only -->

<!-- only: srl -->
Ask for `config`, never `state`. The `state` view mixes in operational fields (`ifindex`, `last-change`, `oper-state`, counters) that never belong in an intent file, so every comparison would show false differences.
<!-- /only -->
<!-- only: frr -->
Read the configuration view (`frr-api get config`, which reads running), never the state view. State mixes in operational fields (`if-index`, `mtu`, up/down counters) that never belong in an intent file, so every comparison would show false differences.
<!-- /only -->

**Canonicalization** is that tidying step, and it is what makes an automated diff reliable. Two JSON objects that mean the same thing can still differ as text:

<!-- only: srl -->
- the keys come in a different order (`"description"` before `"admin-state"`);
<!-- /only -->
<!-- only: frr -->
- the keys come in a different order;
<!-- /only -->
- the indentation differs;
<!-- only: srl -->
- the live answer includes the YANG list key (`"name": "lo0"`), which lives in the gNMI path, not in the intent file.
<!-- /only -->
<!-- only: frr -->
- the live answer includes the YANG list key (`"name": "lo0"`), which you already gave in the path.
<!-- /only -->

So a drift detector runs four mechanical steps:

<!-- only: srl -->
1. Fetch `running` with `gnmic get --type config`.
2. Unwrap the target object and strip the keys that are already in the path.
<!-- /only -->
<!-- only: frr -->
1. Fetch running for the path.
2. Unwrap the target object and strip the key.
<!-- /only -->
3. Sort all keys alphabetically with `jq -S`.
4. Run `diff -u`. Lines starting with `-` show what is on the router now; lines starting with `+` show what the intent file requires.

<!-- only: srl -->
Any difference between the intent file and `running` is **configuration drift**, usually from an undocumented manual change such as the 3 a.m. hotfix. How you push the intent file decides whether the drift goes away:
<!-- /only -->
<!-- only: frr -->
Any difference between the intent file and running is **configuration drift**, usually from an undocumented manual change such as the 3 a.m. hotfix. How you push the intent file decides whether the drift goes away:
<!-- /only -->

<!-- only: srl -->
- gNMI `update` merges the file in. It would restore `description` but leave `10.255.99.1/32` behind.
- gNMI **`replace`** at `/interface[name=lo0]` overwrites the whole subtree, atomically. `r1` then matches the intent file exactly, in one idempotent Remote Procedure Call (RPC).
<!-- /only -->
<!-- only: frr -->
- A `merge` would restore the description but leave `10.255.99.1/32` behind.
- **`replace`** at `/frr-interface:lib/interface[name="lo0"]` overwrites the whole `lo0` subtree. `r1` then matches the intent file exactly, in one idempotent commit.
<!-- /only -->

<!-- only: srl -->
```mermaid
flowchart LR
  INT["Intent file<br/>(r1-lo0.json)"] --> DIFF{"diff against<br/>r1 running"}
  DIFF -->|"drift found"| PUSH["gNMI Set<br/>(replace)"]
  PUSH --> VAL{"Validate<br/>state + diff"}
  VAL -->|fail| RB["Rollback to<br/>checkpoint"]
  VAL -->|pass| DONE["Deploy validated"]
```
<!-- /only -->
<!-- only: frr -->
```mermaid
flowchart LR
  INT["Intent file<br/>(r1-lo0.json)"] --> DIFF{"diff against<br/>r1 running"}
  DIFF -->|"drift found"| PUSH["frr-api set<br/>replace"]
  PUSH --> VAL{"Validate<br/>state + diff"}
  VAL -->|fail| RB["mgmt rollback<br/>to the commit before"]
  VAL -->|pass| DONE["Deploy validated"]
```
<!-- /only -->

### Checkpoints, commit confirmed, and rollback

**A real incident.** On 4 October 2021, a command meant to assess Meta's backbone capacity disconnected all of its data centers from each other. Its Domain Name System (DNS) servers then withdrew their Border Gateway Protocol (BGP) announcements. The outage also took down the tools engineers would have used to repair it remotely, so they had to work on site (Meta Engineering post-mortem, 2021).

<!-- only: srl -->
When a bad change breaks your management path, an external script cannot push an undo. The router itself must rescue you. Two safety nets on the router exist for this:
<!-- /only -->
<!-- only: frr -->
When a bad change breaks your management path, an external script cannot push an undo. The router itself must rescue you. Routers offer three related safety nets:
<!-- /only -->

<!-- only: srl -->
- **Named checkpoints.** A full snapshot of `running`, saved on the router (`tools system configuration generate-checkpoint name golden`). Rolling back loads the snapshot into `candidate` and commits it in one atomic transaction.
- **`commit confirmed`.** It is standardized for the Network Configuration Protocol (NETCONF) in RFC 6241 §8.4, and SR Linux has it natively. It commits a candidate with a countdown timer (`commit confirmed timeout 10`). You must run `commit confirmed accept` before the timer expires. If you can't, because your change broke the management path, the router rolls back to the previous configuration by itself.
<!-- /only -->
<!-- only: frr -->
- **A commit history.** FRR's `mgmtd` records every committed transaction with a timestamp ID (`show mgmt commit-history`, the last 10). `mgmt rollback commit-id <ID>` (or `mgmt rollback last <N>`) restores running to exactly that commit, in one transaction. Later commits are dropped from the history.
- **Named checkpoints.** A full snapshot of running, kept on the router to return to hours or weeks later. FRR has no named checkpoints. But `mgmt save-config running <file>` writes the whole running datastore as YANG JSON, and `mgmt load-config <file> replace` followed by `mgmt commit apply` puts it back. That pair *is* a checkpoint, with a file name as its name.
- **`commit confirmed`.** It is standardized for the Network Configuration Protocol (NETCONF) in RFC 6241 §8.4, and is built into Junos, Nokia SR Linux and most other commercial router software. You commit with a countdown timer. If you don't confirm before it runs out, because your change cut you off, the router rolls back by itself. **FRR has no `commit confirmed`.** In Part 2 you build one on `r1` from a background timer and `mgmt rollback`. That is how operators have long done it on Linux-based routers.
<!-- /only -->

<!-- only: srl -->
The two protect different time windows:
<!-- /only -->
<!-- only: frr -->
The three protect different time windows:
<!-- /only -->

| Safety net | Horizon | Rescues you when |
|---|---|---|
<!-- only: srl -->
| `commit confirmed` | seconds to minutes: a dead-man's switch | a bad Access Control List (ACL), routing policy or interface shutdown cuts management access before any script can send an undo |
| named checkpoint | hours: a baseline on the router's disk (`/etc/opt/srlinux/checkpoint/`) | a change passed `commit confirmed` and the first checks, but causes a subtle application failure later, under peak load |
<!-- /only -->
<!-- only: frr -->
| rollback timer | seconds to minutes: a dead-man's switch | a bad Access Control List (ACL), routing policy or interface shutdown cuts management access |
| commit history | between the two: precise, but only ten deep | you need to return to an exact recent commit |
| checkpoint | hours or longer: a baseline you keep | a change passed every check, but causes a subtle failure later, under peak load |
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

### Closed-loop validation: three layers of defense

<!-- only: srl -->
A `SetResponse OK` from gNMI proves only that the YANG schema accepted your change. Safe configuration-as-code pipelines stack three independent checks:
<!-- /only -->
<!-- only: frr -->
An `OK` from the router proves only that the YANG schema accepted your change. Safe configuration-as-code pipelines stack three independent checks:
<!-- /only -->

<!-- only: srl -->
1. **Pre-flight schema validation** (`commit validate` or gNMI's implicit candidate validation) catches syntax errors, wrong types, and broken `leafref` pointers before anything touches `running`.
2. **A rollback safety net** (`commit confirmed` or a pre-change named checkpoint) guarantees recovery even if the change breaks management connectivity or causes a delayed outage.
3. **Closed-loop post-change validation** runs right after every push, before the deployment is marked healthy. It queries `config`, to confirm zero drift with `diff.sh`, and `state`, to confirm `oper-state: "up"` on the managed interfaces.
<!-- /only -->
<!-- only: frr -->
1. **Pre-flight schema validation** (`mgmtd` checks every edit against the YANG model before it reaches the candidate) catches syntax errors, wrong types and impossible values before anything touches running.
2. **A rollback safety net** (a recorded commit ID, a rollback timer, or a saved checkpoint) guarantees recovery even if the change breaks management connectivity or causes a delayed outage.
3. **Closed-loop post-change validation** runs right after every push, before the deployment is marked healthy. It checks configuration, for zero drift with `diff.sh`, and live state: the managed interfaces really are up.
<!-- /only -->

<!-- only: srl -->
Why the third layer can't be skipped: a change can be valid YANG and match its intent file exactly, yet still break the network. Only reading `state` shows what the router is actually doing, and stops the rollout before a mistake spreads across a fleet. Part 3 asks you to predict one such case.
<!-- /only -->
<!-- only: frr -->
Why the third layer can't be skipped: a change can be valid YANG and match its intent file exactly, yet still break the network. Only reading live state shows what the router is actually doing. Part 3 asks you to predict one such case, and then try it.
<!-- /only -->

## Part 1 — Detecting and reconciling drift

### Comparing desired state against running configuration

<!-- only: srl -->
The intent file `/opt/netops/intent/r1-lo0.json` on `ci` declares the exact desired subtree for `r1` `lo0`. The helper script `/opt/netops/diff.sh` runs the four steps from Concepts:
<!-- /only -->
<!-- only: frr -->
The intent file `/opt/netops/intent/r1-lo0.json` on `ci` declares the exact desired subtree for `r1`'s `lo0`, in the same YANG JSON that `mgmtd` speaks. The helper script `/opt/netops/diff.sh` runs the four steps from Concepts:
<!-- /only -->

<!-- only: srl -->
1. It fetches `r1`'s live configuration for `/interface[name=lo0]` over gNMI (`--type config`).
2. It strips the list key `"name"`, which lives in the path, not in the file.
3. It normalizes both JSON documents with `jq -S`.
<!-- /only -->
<!-- only: frr -->
1. It fetches `r1`'s running configuration for `lo0` with `frr-api get config`.
2. It strips the list key `"name"`.
3. It normalizes both documents with `jq -S`.
<!-- /only -->
4. It runs `diff -u`.

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: Drift detection and reconciliation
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
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```show
title: What diff.sh printed, and what replace did
text: "The drift on r1's lo0 as diff.sh reports it, then Task 1's push and the check after it."
simplifies: "The diff is split over two steps; nothing else is left out."
scene: {type: terminal, host: "root@ci", prompt: "#", from: "auto-config-as-code-frr, frr-api and FRR 10.4.1 (a run of this lab, Dec 21)"}
simulate:
  - caption: "diff.sh reads r1's running lo0 with frr-api get config and diffs it against the intent file. The description is the 3 a.m. one, and the file also wants enabled: true, which r1 doesn't hold."
    run:
      cmd: /opt/netops/diff.sh
      out: |
        --- r1 running
        +++ intent
        @@ -1,13 +1,10 @@
         {
        -  "description": "temp-3am-hotfix",
        +  "description": "prod-loopback",
           "frr-zebra:zebra": {
        +    "enabled": true,
      hl: {'-  "description": "temp-3am-hotfix",': bad, '+  "description": "prod-loopback",': ok}
  - caption: "The second address is on r1 and not in the file. diff lines the two lists up line by line, so the extra address shows as a split block. diff.sh exits 1."
    run:
      out: |2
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
      hl: {'-        "ip": "10.255.99.1",': bad, DRIFT_DETECTED: bad}
  - caption: "Task 1 replaces the lo0 subtree with the intent file in one commit (frr-api set replace)."
    run:
      cmd: "frr-api set replace '/frr-interface:lib/interface[name=\"lo0\"]' @/opt/netops/intent/r1-lo0.json"
      out: "OK: committed (or nothing to change)"
      hl: {"OK: committed": ok}
  - caption: "diff.sh again: running now equals the file, so it prints NO_DRIFT and exits 0."
    run: {cmd: /opt/netops/diff.sh, out: NO_DRIFT, hl: {NO_DRIFT: ok}}
```
<!-- /only -->

<!-- only: srl -->
Inspect the intent file and run `/opt/netops/diff.sh` (or **Check configuration drift on r1 lo0** from **Tests**):
<!-- /only -->
<!-- only: frr -->
Inspect the intent file and the drift detector, then run it (or **Check configuration drift on r1 lo0** from **Tests**):
<!-- /only -->

<!-- only: srl -->
```bash on:ci
cat /opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh || true
```
<!-- /only -->
<!-- only: frr -->
```bash on:ci
cat /opt/netops/intent/r1-lo0.json
cat /opt/netops/diff.sh
/opt/netops/diff.sh
```
<!-- /only -->

<!-- only: srl -->
Sample output from `/opt/netops/diff.sh`:
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
Lines starting with `-` exist on `r1` right now (`temp-3am-hotfix`, the second address); they will be removed or replaced. Lines starting with `+` come from the intent file; they will be applied. The `"enabled": true` line is drift too: the intent says it explicitly, and `r1`'s configuration doesn't. (`diff` lines up the two lists by text. That is why the removed address shows up as a split `prefix-length` block.)
<!-- /only -->

<details class="deeper"><summary>Going deeper: reading the diff line by line</summary>

`diff -u` prints the unified format (diffutils manual, "Detailed Description of Unified Format"):

- **`---` and `+++`** name the first and second file. `diff.sh` doesn't write either document to
<!-- only: srl -->
  disk: it hands `diff` two process substitutions, `<(printf … "$LIVE")` and `<(printf … "$WANT")`, and
  Bash names each as an open file under `/dev/fd/`. That is why the header says `/dev/fd/63` (the live
  `running`) and `/dev/fd/62` (the intent). The FRR version of this lab passes `--label` twice to print
  readable names instead.
- **`@@ -8,9 +8,6 @@`** starts a hunk, one area where the files differ. `-8,9` means "line 8 of the
  first file, 9 lines"; `+8,6` means "line 8 of the second file, 6 lines". The second hunk above shows
  9 lines of `running` (3 of context, the 3 removed lines of `10.255.99.1/32`, 3 more of context) against 6
  of intent (the same 6 context lines). The first hunk, `-1,6 +1,6`, swaps one line for one, so both
  sides stay 6 lines long.
<!-- /only -->
<!-- only: frr -->
  disk: it hands `diff` two process substitutions, `<(printf … "$LIVE")` and `<(printf … "$WANT")`,
  which Bash passes as open files under `/dev/fd/`. Without `--label`, the header would print those
  names (`/dev/fd/63`, as in the SR Linux version of this lab); `--label "r1 running" --label "intent"`
  replaces them with readable ones.
- **`@@ -1,13 +1,10 @@`** starts a hunk, one area where the files differ. `-1,13` means "line 1 of
  the first file, 13 lines"; `+1,10` means "line 1 of the second file, 10 lines". Count them above: 8
  context lines appear on both sides, 5 lines are only in `running` (the old description and the
  split block of `10.255.99.1`), and 2 only in the intent (the new description and `"enabled": true`).
  8 + 5 = 13 and 8 + 2 = 10.
<!-- /only -->

- **The other lines** start with one character: a space for a context line, the same in both files;
  `-` for a line only in the first file; `+` for a line only in the second. With `-u`, `diff` shows
<!-- only: srl -->
  three lines of context around each change, which is why unchanged neighbors such as `"subinterface"`
  or `"ip-prefix"` appear at all.
<!-- /only -->
<!-- only: frr -->
  three lines of context around each change, which is why unchanged neighbors such as `"frr-zebra:zebra"`
  or `"ipv4-addrs"` appear at all.
<!-- /only -->

Two practical points follow. Because the intent file is the *second* file, `-` always means "on the
router, not wanted" and `+` "wanted, not on the router"; swap the two arguments and every sign flips.
And the line numbers count lines of the *normalized* JSON, not of anything on the router: they only
help you find the spot in the two documents the script built.

</details>

<!-- only: srl -->
**Predict:** `/opt/netops/diff.sh` calls `gnmic get --type config`, as Concepts advises. Suppose it called `--type state` instead, right after a clean push with no drift at all. Which kinds of `lo0` fields would still show up as `-` lines?
<!-- /only -->
<!-- only: frr -->
`/opt/netops/validate.sh`, which you will use in Part 3, already fails for the same reason:
<!-- /only -->

<!-- only: srl -->
**Task 1.** On `ci`, reconcile the drift on `r1` `lo0`. Push `/opt/netops/intent/r1-lo0.json` with `gnmic set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json`. Then run `/opt/netops/diff.sh` again to confirm `NO_DRIFT`.
<!-- /only -->
<!-- only: frr -->
```text
VALIDATION_FAIL: lo0=up eth2=up drift=found
```
<!-- /only -->

<!-- only: srl -->
```bash on:ci
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh
```
<!-- /only -->
<!-- only: frr -->
**Predict:** `diff.sh` reads the configuration view (`frr-api get config`), as Concepts advises. Suppose it used `frr-api get all` instead, right after a clean push with no drift at all. Which kinds of fields would still show up as `-` lines?

**Task 1.** On `ci`, reconcile the drift on `r1`'s `lo0`. Push `/opt/netops/intent/r1-lo0.json` with `frr-api set replace` at `/frr-interface:lib/interface[name="lo0"]`. Then run `/opt/netops/diff.sh` again to confirm `NO_DRIFT`.

```bash on:ci
frr-api set replace '/frr-interface:lib/interface[name="lo0"]' @/opt/netops/intent/r1-lo0.json
/opt/netops/diff.sh
```

```text
OK: committed (or nothing to change)
NO_DRIFT
```
<!-- /only -->

### What happened

<!-- only: srl -->
Before the push, `diff.sh` printed the two pieces of drift (`temp-3am-hotfix` and `10.255.99.1/32`) and exited non-zero (`DRIFT_DETECTED`). Sending the intent file with `--replace-path /interface[name=lo0]` replaced the whole `lo0` subtree atomically. That removed `10.255.99.1/32` and restored `prod-loopback`. Running `diff.sh` again printed `NO_DRIFT` and exited 0.
<!-- /only -->
<!-- only: frr -->
Before the push, `diff.sh` printed the drift and exited non-zero (`DRIFT_DETECTED`). `replace` at `/frr-interface:lib/interface[name="lo0"]` replaced the whole `lo0` subtree in one commit. `zebra` removed `10.255.99.1/32` from the interface, restored `prod-loopback` and recorded `enabled`. Running `diff.sh` again printed `NO_DRIFT` and exited `0`.
<!-- /only -->

<!-- only: srl -->
Querying `--type config` was essential. `--type state` includes operational fields (`ifindex`, `last-change`, `oper-state`, `statistics`) that never appear in a declarative intent file. They would show up as false drift on every run.
<!-- /only -->
<!-- only: frr -->
Reading configuration was essential. Here is what `get all` returns for an interface:
<!-- /only -->

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: why replace at /interface[name=lo0] is safe here, and when it isn't</summary>
<!-- /only -->
<!-- only: frr -->
```bash on:ci
frr-api get all '/frr-interface:lib/interface[name="eth2"]' | head -12
```
<!-- /only -->

<!-- only: srl -->
`--replace-path /interface[name=lo0] --replace-file r1-lo0.json` tells `r1`: "after this Set, the
whole `lo0` entry is exactly this file." Everything under `lo0` that the file doesn't mention is
deleted, whoever put it there. That is what removes `10.255.99.1/32`, and it is also the risk:
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
- **The file must be complete for its scope.** If someone adds a second subinterface to `lo0` on
<!-- /only -->
<!-- only: frr -->
`vrf`, `if-index`, `mtu` and the up/down counters never appear in an intent file. Diffing against them would report false drift on every run, and `up-count` changes every time a link bounces.

<details class="deeper"><summary>Going deeper: why replace at interface[name="lo0"] is safe here, and when it isn't</summary>

`frr-api set replace '/frr-interface:lib/interface[name="lo0"]' @r1-lo0.json` tells `r1`: "after
this commit, the whole `lo0` entry is exactly this file." Everything under `lo0` that the file
doesn't mention is deleted, whoever put it there. That is what removes `10.255.99.1/32`, and it is
also the risk:

- **The file must be complete for its scope.** If someone adds a second address to `lo0` on
<!-- /only -->
  purpose and forgets the file, the next deploy deletes it. The intent file, not the router, is
  the source of truth for everything under the replaced path.
- **Scope is a contract between teams.** Replace at the level one team owns: an interface, a
<!-- only: srl -->
  routing policy, a peer group. Replacing `/interface` (all of them) from a file that lists only
  loopbacks would delete every physical interface's configuration.
- **References outside the scope still count.** `network-instance default` refers to `lo0.0`. If
  the file dropped subinterface 0, the leafref from the network instance would fail and the whole
  Set would be rejected, which is the safe outcome.
<!-- /only -->
<!-- only: frr -->
  route map, a prefix list. Replacing `/frr-interface:lib` (every interface) from a file that lists
  only loopbacks would delete the configuration of every other interface.
- **Only `mgmtd`'s tree is covered.** In FRR 10.4, BGP and Open Shortest Path First (OSPF) configuration live outside
  `mgmtd`, so neither a replace nor a diff of the YANG tree sees them. Configuration as code for
  them still means rendering and pushing `frr.conf` text, the approach of the `auto-iac-*` labs.
<!-- /only -->

A drift report is also a review aid: it is exactly the set of nodes a replace is about to change.
<!-- only: srl -->
Pipelines usually show it to a human (or attach it to the pull request) before the first push to
a router, then run unattended once the diff is routinely empty.
<!-- /only -->
<!-- only: frr -->
Pipelines usually show it to a human (or attach it to the pull request) before the first push to a
router, then run unattended once the diff is routinely empty.
<!-- /only -->

</details>

> **Think about it:** Sometimes a 3 a.m. hotfix was actually necessary to keep the network up. What should an operator do before letting an automated drift-reconciliation job overwrite a manual change?

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why does diff.sh use frr-api get config rather than get all?"
choices:
  - text: "get all mixes in operational state that is never in the intent file, so every run would show false drift"
    correct: true
    why: "Compare configuration with configuration."
  - text: "get all is not supported by mgmtd"
    why: "It works; it just returns too much."
  - text: "get config includes the hotfix and get all doesn't"
    why: "Both include it; get all adds noise."
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "The replace at /frr-interface:lib/interface[name=\"lo0\"] was one commit. What did it change?"
choices:
  - text: "Removed 10.255.99.1/32, restored prod-loopback, and recorded enabled, all at once"
    correct: true
    why: "Replace makes the whole subtree match the intent in one transaction."
  - text: "Only the address"
    why: "The whole lo0 subtree was replaced, description included."
  - text: "Nothing, because it matched already"
    why: "diff.sh reported DRIFT_DETECTED before the push."
```
<!-- /only -->

## Part 2 — Checkpoints and a rollback timer

### Testing a safety rope before you need it

<!-- only: srl -->
Before any risky change, an operator or pipeline saves a named checkpoint on the router, so getting back is one command. Even better, `commit confirmed timeout <seconds>` starts a rollback timer, a dead-man's switch. If the change locks you out and you can't send `commit confirmed accept`, the router rolls itself back when the timer expires.
<!-- /only -->
<!-- only: frr -->
Before any risky change, an operator or pipeline saves a checkpoint, so getting back is one command. Even better, a rollback timer is a dead-man's switch. If the change locks you out and you can't cancel the timer, the router rolls itself back when the timer expires.
<!-- /only -->

<details class="deeper"><summary>Going deeper: where commit confirmed came from</summary>

Commit confirmed was first standardized for the Network Configuration Protocol (NETCONF) in
[RFC 4741 §8.4](https://www.rfc-editor.org/rfc/rfc4741.html#section-8.4) (December 2006) and revised
in RFC 6241 §8.4.

</details>

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

<!-- only: srl -->
### What if a commit locks you out?
<!-- /only -->
<!-- only: frr -->
**Task 2.** On `r1`, save a golden checkpoint. Write the whole running datastore to `/etc/frr/golden.json` with `mgmt save-config`, look inside it, and note the commit it was taken at.
<!-- /only -->

<!-- only: srl -->
**Predict:** You change the `ethernet-1/2` description to `broken-change` with `commit confirmed timeout 10`. Then you wait 12 seconds without running `commit confirmed accept`. What will `info from running interface ethernet-1/2 description` show at second 2, and at second 12?
<!-- /only -->
<!-- only: frr -->
```on:r1
configure terminal
mgmt save-config running /etc/frr/golden.json
end
show mgmt commit-history
```
<!-- /only -->

<!-- only: srl -->
**Task 2.** On `r1`, save a named checkpoint called `golden`. Then run the `commit confirmed timeout 10` experiment on `ethernet-1/2` and wait 12 seconds without confirming. Verify that `r1` rolled `ethernet-1/2` back to `to-r2`, and that your `golden` checkpoint is still there.
<!-- /only -->
<!-- only: frr -->
```vendors
junos:
  cmd: |
    # configuration mode: save the configuration to a file
    save /var/tmp/golden.conf
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-configuration-managing.html
```
<!-- /only -->

<!-- only: srl -->
```on:r1
tools system configuration generate-checkpoint name golden comment pre-change-baseline
info from state system configuration checkpoint *
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ls -l /etc/frr/golden.json
jq -c '[.["frr-interface:lib"].interface[] | {name, description}]' /etc/frr/golden.json
```
<!-- /only -->

<!-- only: srl -->
```vendors
junos:
  cmd: |
    # Junos keeps one rescue configuration, not named checkpoints
    request system configuration rescue save
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/request-system-configuration-rescue-save.html
```
<!-- /only -->
<!-- only: frr -->
```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201200127746816990 2026-12-01T20:01:27,746816990
   1 20261201200113234564898 2026-12-01T20:01:13,234564898
```
<!-- /only -->

<!-- only: srl -->
Sample output from `info from state system configuration checkpoint *`:
<!-- /only -->
<!-- only: frr -->
```text
-rw-r-----    1 frr      frr           1041 Dec  1 20:01 /etc/frr/golden.json
[{"name":"eth1","description":"to-ci"},{"name":"eth2","description":"to-r2"},{"name":"lo","description":null},{"name":"lo0","description":"prod-loopback"}]
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
Each line of the commit history is one transaction: its slot (`0` is the newest), its ID, and when it was recorded, by `r1`'s clock. Slot 1 is the startup configuration loaded when `r1` booted. Slot 0 is your Task 1 replace. The checkpoint is the same YANG JSON you have been reading all along, for the whole router: four interfaces, with `lo0` already corrected.
<!-- /only -->

<!-- only: srl -->
Each checkpoint records:
<!-- /only -->
<!-- only: frr -->
### What if a change locks you out?
<!-- /only -->

<!-- only: srl -->
- its numeric slot (`checkpoint 0` is the newest);
- an optional `name` and `comment`, so humans can tell checkpoints apart;
- `created`, a Coordinated Universal Time (UTC) timestamp;
- the SR Linux `version` and the `username`;
- the snapshot `size` in bytes.
<!-- /only -->
<!-- only: frr -->
**Predict:** You note the newest commit ID and start a timer that rolls back to it in 10 seconds. Then you change `eth2`'s description to `broken-change` and never cancel the timer. What does `eth2`'s description read at second 2, and at second 12? What does the commit history look like afterwards?
<!-- /only -->

<!-- only: srl -->
Now run the `commit confirmed timeout 10` drill on `r1`. Check at once, wait 12 seconds, and check again:
<!-- /only -->
<!-- only: frr -->
Run this in `r1`'s shell. The first three lines do the work:
<!-- /only -->

<!-- only: srl -->
```on:r1
enter candidate
set / interface ethernet-1/2 description broken-change
commit confirmed timeout 10
info from running interface ethernet-1/2 description
```
<!-- /only -->
<!-- only: frr -->
1. Store the newest commit ID.
2. Start the timer in the background.
3. Make the risky change.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```bash on:r1
ID=$(vtysh -c 'show mgmt commit-history' | awk '$1 == "0" {print $2}'); echo $ID
( sleep 10; vtysh -c 'configure terminal' -c "mgmt rollback commit-id $ID" ) >/dev/null 2>&1 &
vtysh -c 'configure terminal' -c 'interface eth2' -c 'description broken-change'
sleep 2; date +%T; vtysh -c 'show interface eth2 json' | jq -r .eth2.description
sleep 10; date +%T; vtysh -c 'show interface eth2 json' | jq -r .eth2.description
vtysh -c 'show mgmt commit-history'
```
<!-- /only -->

<!-- only: srl -->
SR Linux prints `Commit confirmed (automatic rollback in 10 seconds)` and immediately shows `description broken-change`. Wait 12 seconds without accepting, then verify the automatic rollback:
<!-- /only -->
<!-- only: frr -->
```vendors
junos:
  cmd: |
    # the router runs the timer itself:
    configure exclusive
    # make the change, then:
    commit confirmed 1
    # rolls back after 1 minute unless you commit again
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/configure-command.html
sros:
  cmd: |
    # the router runs the timer itself; in the candidate, after the change:
    commit confirmed 1
    # rolls back after 1 minute unless you run: commit confirmed accept
  doc: https://documentation.nokia.com/sr/23-7-2/books/7x50-shared/md-cli-user/edit-configuration.html
```
<!-- /only -->

<!-- only: srl -->
```on:r1
info from running interface ethernet-1/2 description
```
<!-- /only -->
<!-- only: frr -->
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

Now try the long-horizon tool. Make another bad change. Then put the golden checkpoint back with `mgmt load-config ... replace`, which loads the file into the candidate in place of what is there, and commit:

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

```vendors
ios-xe:
  cmd: |
    configure replace flash:golden.cfg
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/syst-mgmt/b-system-management/m_cm-config-rollback-0.html
junos:
  cmd: |
    # configuration mode
    load override /var/tmp/golden.conf
    commit
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli/topics/topic-map/junos-config-files-loading.html
sros:
  cmd: |
    # MD-CLI candidate, at the top of configure
    load full-replace cf3:golden.cfg
    commit
  doc: https://documentation.nokia.com/sr/23-10-1/books/md-cli-command-reference/_config_modes.html
```

`eth2`'s description is `to-r2` again.
<!-- /only -->

### What happened

<!-- only: srl -->
Right after `commit confirmed timeout 10`, `running` showed `description broken-change`. No `commit confirmed accept` arrived within 10 seconds. So SR Linux loaded the configuration from before the commit, and `ethernet-1/2` went back to `description to-r2`.
<!-- /only -->
<!-- only: frr -->
Two seconds after the change, running showed `broken-change`. At ten seconds the background timer ran `mgmt rollback commit-id`, and `r1` restored running to that commit in one transaction. `eth2` was back to `to-r2`, and the `broken-change` commit had vanished from the history: rollback drops the commits after the one you return to.
<!-- /only -->

<!-- only: srl -->
Your `golden` checkpoint is still stored on `r1` (`info from state system configuration checkpoint *`). Say a later change passes `commit confirmed`, but causes a subtle application bug an hour later. Then `enter candidate`, `tools system configuration checkpoint golden load` and `commit now` restore the router to that exact baseline, in one atomic transaction.
<!-- /only -->
<!-- only: frr -->
That is a `commit confirmed` built from two pieces FRR does have. It runs *on the router*, which is the whole point: it works even when nobody can reach `r1` any more.
<!-- /only -->

<!-- only: srl -->
#### What `r1` printed
<!-- /only -->
<!-- only: frr -->
The golden checkpoint covers what the history can't. It doesn't scroll away after ten commits. You can copy it off the router, keep it in version control, or load it onto a replacement router. `mgmt load-config golden.json replace` plus `mgmt commit apply` made running equal to the checkpoint in one transaction.
<!-- /only -->

<!-- only: srl -->
The drill, captured in this lab: `commit confirmed timeout 10` with no accept, and `r1` reverting itself:
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: what a real confirmed commit guarantees that the home-made timer doesn't</summary>
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
RFC 6241 §8.4 defines NETCONF's confirmed commit, and comparing it with the background `sleep`
shows what the timer has to get right:
<!-- /only -->

<!-- only: srl -->
Thirteen seconds later, with no `commit confirmed accept`:
<!-- /only -->
<!-- only: frr -->
| Property | NETCONF confirmed commit | The timer in this lab |
|---|---|---|
| Default timeout | 600 s, set with `<confirm-timeout>` | whatever you `sleep` |
| Confirm | a plain `<commit>` before it expires | `kill` the background job |
| Session drops | reverts at once (unless `<persist>`) | keeps counting; only the timer reverts |
| Router reboots | comes back with the old configuration | the timer dies; the change stays |
| Someone else commits meanwhile | locking is advised; a revert undoes their change too | `mgmt rollback` also drops every later commit, theirs included |
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
Two consequences for production use. The timer must outlive your login: a job tied to your SSH
session may be killed when the session closes, which is why such scripts are started detached
(`setsid` or `nohup`). And a reboot or `bgpd` restart in the window defeats it, so a home-made
confirm protects against lock-outs, not against every failure. Junos and SR Linux build the same
idea into the router's commit itself (`commit confirmed`, 10 minutes by default on both).
<!-- /only -->

</details>

<!-- only: srl -->
> **Think about it:** Why is `commit confirmed` effective against a bad firewall or routing change that breaks management access, yet *not* a substitute for post-change operational checks?
<!-- /only -->
<!-- only: frr -->
> **Think about it:** Why is a rollback timer effective against a bad firewall or routing change that breaks management access, yet *not* a substitute for post-change checks of live state?
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "The timer rolls back to the noted commit after 10 s. What does eth2's description read at second 12, and what happened to the broken-change commit?"
choices:
  - text: "to-r2, and the broken-change commit is gone from the history"
    correct: true
    why: "Rollback restores the commit and drops the ones after it."
  - text: "broken-change, because nobody confirmed"
    why: "No confirm means the timer fires and rolls back."
  - text: "to-r2, with broken-change still listed in the history"
    why: "mgmt rollback removes later commits."
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "What does the golden checkpoint file give you that the commit history doesn't?"
choices:
  - text: "It doesn't scroll away, and it can be copied off the router, versioned, or loaded onto a replacement"
    correct: true
    why: "The history only keeps the last ten commits on this router."
  - text: "It rolls back automatically"
    why: "You load it yourself with load-config and commit apply."
  - text: "It includes operational state"
    why: "It's the running datastore, configuration only."
```
<!-- /only -->

## Part 3 — Closed-loop deployment and validation

### Turning intent + push + checks into one repeatable pipeline

<!-- only: srl -->
In production configuration as code, engineers never run one-off `gnmic set` commands by hand. They edit the intent file, review the change, and run a pipeline script, `/opt/netops/deploy.sh`. It does three things:
<!-- /only -->
<!-- only: frr -->
In production configuration as code, engineers don't run one-off `frr-api set` commands by hand. They edit the intent file, review the change, and run a pipeline script, `/opt/netops/deploy.sh`. It does four things:
<!-- /only -->

<!-- only: srl -->
1. Pushes the declarative intent file with gNMI `replace`.
2. Runs `/opt/netops/validate.sh`. That checks zero configuration drift (`diff.sh`) **and** live operational state: `lo0.0` and `ethernet-1/2` both `oper-state: up`, read with gNMI `Get --type state`.
3. Only if every check passes, writes a timestamped report: `/tmp/deploy-report.txt` with `DEPLOY_VALIDATED <UTC timestamp>`.
<!-- /only -->
<!-- only: frr -->
1. Records the newest commit ID on `r1` as its rollback point.
2. Pushes the declarative intent file with `replace`.
3. Runs `/opt/netops/validate.sh`. That checks zero drift (`diff.sh`) **and** live state: `lo0` and `eth2` operationally up, read from `show interface ... json`. (FRR's YANG state has no oper-status leaf; see `auto-yang-frr`.)
4. If every check passes, writes `DEPLOY_VALIDATED <time> commit <ID>` to `/tmp/deploy-report.txt`. If validation fails, it runs `mgmt rollback commit-id` to the rollback point, checks that `r1` is healthy again, and writes `DEPLOY_ROLLED_BACK`.
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
Step 4's automatic rollback is the pipeline's version of `commit confirmed`. It relies on `ci` still reaching `r1`; the router-side timer from Part 2 is the version that doesn't.
<!-- /only -->

<!-- only: srl -->
Inspect `/opt/netops/validate.sh` and `/opt/netops/deploy.sh` on `ci` first:
<!-- /only -->
<!-- only: frr -->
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
<!-- /only -->

```bash on:ci
cat /opt/netops/validate.sh
cat /opt/netops/deploy.sh
```

<!-- only: srl -->
**Predict:** Say someone set `admin-state: "disable"` on `lo0` in `/opt/netops/intent/r1-lo0.json` and ran `/opt/netops/deploy.sh`. What would `gnmic set` return, and what would `/opt/netops/validate.sh` return?
<!-- /only -->
<!-- only: frr -->
**Predict:** Say someone set `"enabled": false` for `lo0` in the intent file and ran `/opt/netops/deploy.sh`. What would `frr-api set`, `diff.sh` and `validate.sh` each say? What should `r1` look like afterwards?
<!-- /only -->

<!-- only: srl -->
**Task 3.** On `ci`, change `description` in `/opt/netops/intent/r1-lo0.json` to `"prod-loopback-v2"`. Run `/opt/netops/deploy.sh`, and confirm both `VALIDATION_PASS` and `DEPLOY_VALIDATED`.
<!-- /only -->
<!-- only: frr -->
### What if the intent itself is wrong?
<!-- /only -->

<!-- only: srl -->
```bash on:ci
jq '.description = "prod-loopback-v2"' /opt/netops/intent/r1-lo0.json > /tmp/r1-lo0.json
mv /tmp/r1-lo0.json /opt/netops/intent/r1-lo0.json
/opt/netops/deploy.sh
```
<!-- /only -->
<!-- only: frr -->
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

The push succeeded, because it is valid YANG. There was no drift, because the router matched the broken intent exactly. But `lo0=down`. The pipeline rolled `r1` back by itself and then checked the router's state again: `r1 healthy`. On `r1`, `show interface lo0 json` shows `lo0` up, with one more `linkDowns` than before: the short outage the pipeline caught.

**Task 3.** On `ci`, restore the good intent and change its `description` to `prod-loopback-v2`. Run `/opt/netops/deploy.sh`, and confirm both `VALIDATION_PASS` and `DEPLOY_VALIDATED`.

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
<!-- /only -->

Verify the final state on `r1`:

<!-- only: srl -->
```on:r1
info from state interface lo0 | as json
```
<!-- /only -->
<!-- only: frr -->
```on:r1
show mgmt commit-history
show interface lo0 json
```
<!-- /only -->

```vendors
junos:
  cmd: show interfaces lo0 terse
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-interfaces-terse.html
```

<!-- only: frr -->
```text
Last 10 commit history:
Slot Commit-ID               Commit-Record-Time
   0 20261201200158467477548 2026-12-01T20:01:58,467477548
   1 20261201200145501709957 2026-12-01T20:01:45,501709957
   2 20261201200145471597041 2026-12-01T20:01:45,471597041
   3 20261201200127746816990 2026-12-01T20:01:27,746816990
   4 20261201200113234564898 2026-12-01T20:01:13,234564898
```

<!-- /only -->
### What happened

<!-- only: srl -->
`deploy.sh` ran its three steps:
<!-- /only -->
<!-- only: frr -->
`deploy.sh` pushed the updated intent with `replace`. `validate.sh` found zero drift and both interfaces up. The report records the commit ID the deployment produced (slot 0). The failed what-if deployment is nowhere in the history: the rollback removed it. Slots 1 and 2 are your `load-config` restore and the `another-bad-idea` change from Part 2.
<!-- /only -->

<!-- only: srl -->
1. It pushed the updated intent file to `r1` with gNMI `replace`.
2. It checked that `diff.sh` returned `NO_DRIFT`, and read `r1`'s `state` datastore to confirm `lo0.0` and `ethernet-1/2` were still `oper-state: up`.
3. It wrote `DEPLOY_VALIDATED <timestamp>` to `/tmp/deploy-report.txt`.
<!-- /only -->
<!-- only: frr -->
The prediction's answer: `frr-api set` said `OK`, `diff.sh` said `NO_DRIFT`, **and only the state check caught `lo0=down`.** That is why configuration as code pairs declarative intent with operational checks.
<!-- /only -->

<details class="deeper"><summary>Going deeper: what makes a post-change check trustworthy</summary>

`validate.sh` is small, but production validators follow the same rules at any size:

- **Wait for convergence, with a deadline.** Right after a commit, an interface or a BGP session
  may still be coming up. A check retries for a bounded time (say 60 s) and fails only if the
  state never arrives. Without the retry, it fails good changes; without the deadline, it hangs.
<!-- only: srl -->
- **Check the effect, not only the object.** `lo0.0` being up proves the interface works. A BGP
<!-- /only -->
<!-- only: frr -->
- **Check the effect, not only the object.** `lo0` being up proves the interface works. A BGP
<!-- /only -->
  change also needs the session state, the number of prefixes received and sent, and a reachability
  test across the path the change was meant to affect.
- **Compare before and after.** A snapshot taken before the change (routes, neighbors, prefix
<!-- only: srl -->
  counts) and compared afterwards catches side effects nobody wrote a check for: a route that
  disappeared from a table you didn't touch.
<!-- /only -->
<!-- only: frr -->
  counts) and compared afterwards catches side effects nobody wrote a check for.
<!-- /only -->
- **Exit codes drive the pipeline.** `diff.sh` and `validate.sh` end with non-zero status on
<!-- only: srl -->
  failure, so `deploy.sh` can stop, roll back and never write `DEPLOY_VALIDATED`. Text such as
  `VALIDATION_PASS` is for humans; the exit code is for programs.
<!-- /only -->
<!-- only: frr -->
  failure, so `deploy.sh` can stop, roll back and re-validate. Text such as `VALIDATION_PASS` is
  for humans; the exit code is for programs.
<!-- /only -->

</details>

<!-- only: srl -->
The answer to the prediction: if `r1-lo0.json` had set `admin-state: "disable"`, `gnmic set` would have succeeded, because it is valid YANG. `diff.sh` would have reported `NO_DRIFT`, because `r1` would match the file. **But `validate.sh` would have caught `lo0.0=down` and failed the deployment.** That is why configuration as code pairs declarative intent with operational state checks.
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: absence is not a value</summary>

Why does the intent file say `"enabled": true` at all, when `true` is how the interface starts? Because of what happened when this lab was first written without it:

1. The intent had no `enabled` leaf.
2. The broken deploy set `"enabled": false`.
3. The rollback restored running to a configuration with no `enabled` leaf.

Running was correct, but `lo0` stayed **down**. Deleting `enabled: false` from FRR's configuration does not bring an interface back up; only an explicit `enabled: true` (the CLI's `no shutdown`) does. The rollback had restored the configuration tree, not the device.

Two lessons. Intent should state what you mean, not rely on defaults. And post-rollback validation is not optional: `deploy.sh` now checks `r1`'s state again after rolling back and says `STILL BROKEN, call a human` if it isn't healthy.

</details>
<!-- /only -->

<details class="deeper"><summary>Going deeper: scaling configuration as code to a fleet</summary>

Here `ci` manages one router with a JSON file and shell scripts. Across hundreds of routers, teams:

- store per-site intent in Git;
- generate device payloads from templates or Python models;
- test changes first in a virtual twin, such as containerlab;
- roll out in canary waves: one rack, then one row, then the fleet;
<!-- only: srl -->
- halt automatically if streaming telemetry shows rising drops or session flaps.
<!-- /only -->
<!-- only: frr -->
- halt automatically if telemetry shows rising drops or session flaps.

Tools such as Ansible, Nornir or Terraform do the fleet orchestration; the per-device steps are the ones you just ran.
<!-- /only -->

</details>

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "The intent sets enabled false on lo0. What do frr-api set, diff.sh and validate.sh say?"
choices:
  - text: "OK, NO_DRIFT, and validate.sh fails with lo0=down"
    correct: true
    why: "Valid intent applied exactly can still break service; only a state check catches it."
  - text: "frr-api set refuses it"
    why: "false is a valid value."
  - text: "diff.sh reports drift"
    why: "Running matches the (bad) intent exactly."
```
<!-- /only -->

<!-- only: srl -->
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
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Why is the failed what-if deployment nowhere in the commit history?"
choices:
  - text: "deploy.sh rolled back after validation failed, and rollback drops the later commits"
    correct: true
    why: "Closed-loop: the pipeline undid its own bad change."
  - text: "frr-api never committed it"
    why: "It committed; validation ran after the commit."
  - text: "The history only lists successful validations"
    why: "The history lists commits; this one was removed by the rollback."
```
<!-- /only -->

## Implementation notes

<!-- only: srl -->
- **SR Linux checkpoints versus NETCONF confirmed commit.** RFC 6241 §8.4 defines `<commit><confirmed/></commit>` for NETCONF over Secure Shell (SSH). SR Linux has the same mechanism natively in its CLI (`commit confirmed timeout <sec>` / `accept` / `reject`). It stores full JSON snapshots under `/etc/opt/srlinux/checkpoint/` with `tools system configuration generate-checkpoint`.
- **gNMI `Set` and `commit confirmed`.** The core gNMI `Set` commits at once, with no confirmed-commit timer (OpenConfig gNMI spec §3.4). OpenConfig later defined an optional commit-confirmed extension. SR Linux's gNMI server supports version 0.1.0 of it, but support across vendors is uneven. So production gNMI pipelines either take a checkpoint before calling `gnmic set`, to roll back if validation fails, or use the extension or NETCONF where the router supports them.
- **Why SR Linux, not FRR.** FRR has no native checkpoints, no `commit confirmed` and no gNMI server, so drift detection and atomic rollback need external tooling on FRR. The FRR twin, `auto-config-as-code-frr`, builds them from `mgmtd`'s commit history and scripts.
<!-- /only -->
<!-- only: frr -->
- **What FRR provides, and what the lab builds.** FRR 10.4's `mgmtd` provides the YANG datastores, `replace` edits, a 10-entry commit history with `mgmt rollback commit-id` / `last N`, and `mgmt save-config` / `mgmt load-config`. It has no named checkpoints and no `commit confirmed`. The golden checkpoint here is a saved file; the rollback timer is a shell background job on `r1`; the pipeline's automatic rollback lives in `deploy.sh`.
- **`mgmtd` scope.** Only `zebra` (interfaces, addresses) and `staticd` (static routes) configuration is in `mgmtd`'s datastores in FRR 10.4. Rollback and save/load cover those; BGP and Open Shortest Path First (OSPF) configuration is outside them.
- **NETCONF confirmed-commit.** RFC 6241 §8.4 defines `<commit><confirmed/></commit>` for NETCONF over SSH. The OpenConfig gRPC Network Management Interface (gNMI) `Set` commits immediately with no timer, so gNMI pipelines also record a rollback point before pushing, exactly as `deploy.sh` does.
- **State, not YANG, for link status.** FRR's YANG interface state has no oper-status leaf, so `validate.sh` reads `show interface <name> json`.
<!-- /only -->

## Summary

- The intent file holds the complete desired state. You compared it with the router's running
  configuration, after putting both in the same shape, and found the drift a hand edit had left.
<!-- only: srl -->
- You pushed the file with a replace, which removed the extra address. An update would have left it
<!-- /only -->
<!-- only: frr -->
- You pushed the file with a replace, which removed the extra address. A merge would have left it
<!-- /only -->
  behind.
- The comparison reads configuration only. Live state holds fields that never belong in an intent
  file, so it would report false drift on every run.
<!-- only: srl -->
- You saved a named checkpoint, a full snapshot of running that you can load back in one
  transaction.
- You ran a confirmed commit and never accepted it. The router undid the change by itself, which is
  what saves you when a change cuts off your access.
- You ran a pipeline that pushes the intent, checks for drift, reads live state and writes a report
  only if every check passes.
<!-- /only -->
<!-- only: frr -->
- You saved a checkpoint file of the whole running configuration, broke something, and loaded the
  file back in one transaction.
- FRR has no confirmed commit, so you built one from a background timer and a rollback. It ran on
  the router and undid the change with no help from outside.
- You ran a pipeline on a broken intent. The push succeeded and there was no drift, but the check of
  live state found the interface down and the pipeline rolled the router back.
<!-- /only -->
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
<!-- only: frr -->
| Commit history | The list of recent transactions, each of which you can roll back to | Checkpoints, commit confirmed, and rollback |
<!-- /only -->
| Commit confirmed | A commit with a countdown that rolls back unless you confirm it in time | Checkpoints, commit confirmed, and rollback |
| Dead-man's switch | A timer that acts when nobody stops it; here, the rollback timer | Checkpoints, commit confirmed, and rollback |
| Pre-flight validation | Checks the change against the schema before anything touches running | Closed-loop validation: three layers of defense |
| Post-change validation | Reads configuration and live state after a push, before the change is called healthy | Closed-loop validation: three layers of defense |
| Closed-loop pipeline | Pushes the intent, then checks the real result before it reports success | Turning intent + push + checks into one repeatable pipeline |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check auto-config-as-code
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check auto-config-as-code-frr
```
<!-- /only -->

## Further consideration

1. A colleague argues that once every router is managed by `deploy.sh`, engineers should never have write access to the CLI. What are the operational pros and cons of "break-glass" CLI access during an emergency?
<!-- only: srl -->
2. `validate.sh` here checks only `r1`'s local interface `oper-state`. What additional end-to-end or control-plane checks would you add before declaring a BGP routing-policy deployment healthy?
3. Explain the difference between a **pre-flight** check (`commit validate` against the YANG schema), a **rollback timer** (`commit confirmed`), and a **post-change** check (`validate.sh` against `state`). Give one failure mode that only each of the three catches.
4. In a fleet of 200 routers, a bug in a shared template pushes a broken prefix list to all 200 routers in parallel via `gnmic set`. How do canary waves and automated telemetry gates contain the blast radius?
<!-- /only -->
<!-- only: frr -->
2. `validate.sh` here checks only `r1`'s local interface state. What additional end-to-end or control-plane checks would you add before declaring a BGP routing-policy deployment healthy?
3. Explain the difference between a **pre-flight** check (YANG validation of each edit), a **rollback timer** (Part 2), and a **post-change** check (`validate.sh`). Give one failure mode that only each of the three catches.
4. `mgmtd` keeps only the last 10 commits. A pipeline that makes many small commits can push its own rollback point out of the history before it needs it. How would you make `deploy.sh` robust against that?
5. In a fleet of 200 routers, a bug in a shared template pushes a broken prefix list to all 200 routers in parallel. How do canary waves and automated telemetry gates contain the blast radius?
<!-- /only -->

## Reference

- [diffutils manual: Detailed Description of Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Detailed-Unified.html) and [Unified Format](https://www.gnu.org/software/diffutils/manual/html_node/Unified-Format.html): `---`/`+++` header, `--label`, hunk `@@ -start,count +start,count @@` (Going deeper: the diff); `diff --help` in diffutils 3.10: `-u` shows 3 lines of context by default
- [Bash manual: Process Substitution](https://www.gnu.org/software/bash/manual/html_node/Process-Substitution.html): `<(list)` passed as a file name, by named pipe or `/dev/fd` (Going deeper: the diff)
- [RFC 4741 §8.4](https://www.rfc-editor.org/rfc/rfc4741.html#section-8.4), December 2006: the first definition of the Confirmed Commit Capability (Going deeper: where commit confirmed came from).
<!-- only: srl -->
- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4): NETCONF Confirmed Commit Capability and automatic rollback semantics (Concepts, Part 2).
- [OpenConfig gNMI Specification §3.3–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `Get` (`CONFIG` vs `STATE`) and atomic `Set` (`replace`) (Parts 1, 3).
- [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): checkpoints under `/etc/opt/srlinux/checkpoint` (0 is the newest), `tools system configuration checkpoint <id> load|revert`, `confirmed-accept`/`confirmed-reject`, commit confirmed default 10 minutes (Part 2).
- [Nokia SR Linux 26.7 System Management: CLI interface](https://documentation.nokia.com/srlinux/26-7/books/system-mgmt/cli-interface.html): `commit confirmed [timeout <1-86400>]` and `commit confirmed accept|reject` (Part 2).
- [Nokia SR Linux 25.3 data model reference: tools system](https://documentation.nokia.com/srlinux/25-3/books/data-model-reference/srl_nokia-tools-system_0.html): checkpoint key is a number or an operator-defined name; `load`, `revert`, `generate-checkpoint name … comment …` (Part 2).
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): support for v0.1.0 of the gNMI commit-confirmed extension (Implementation notes).
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): real-world incident illustrating why automated safety checks and out-of-band / rollback mechanisms matter (Concepts).
<!-- /only -->
<!-- only: frr -->
- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4): NETCONF Confirmed Commit Capability and automatic rollback semantics (Concepts, Part 2); §8.4.1: session loss reverts unless `<persist>`, reboot reverts, follow-up commit resets the timer, locking advised (Going deeper).
- [Juniper: Commit the candidate configuration only after confirmation using NETCONF](https://networkingdocs.hpe.com/documentation/us/en/software/junos/netconf/topics/task/netconf-configuration-committing-with-confirmation.html): Junos confirmed commit, default 600 seconds; [Nokia SR Linux 26.7 CLI interface](https://documentation.nokia.com/srlinux/26-7/books/system-mgmt/cli-interface.html): `commit confirmed`, default 600 seconds (Going deeper).
- [FRR 10.4 `mgmtd/mgmt_be_adapter.c`](https://github.com/FRRouting/frr/blob/stable/10.4/mgmtd/mgmt_be_adapter.c): the back ends mgmtd covers (no `bgpd` or `ospfd`) (Going deeper).
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): the command, DNS servers withdrawing BGP advertisements, on-site recovery (Concepts).
- [OpenConfig gNMI Specification §3.3–§3.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md): `Get` (`CONFIG` vs `STATE`) and atomic `Set` (`replace`), for comparison (Concepts, Part 1).
- [FRR MGMTd (Management Daemon)](https://docs.frrouting.org/en/latest/mgmtd.html): `mgmt edit`, `show mgmt commit-history`, `mgmt rollback`, `mgmt save-config`, `mgmt load-config` (Parts 1–3, Going deeper).
<!-- /only -->
- [Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess): Burgess wrote the first version of CFEngine in 1993 (Introduction).
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: §3, operator requirements 6 (generate the operations from configuration A to B with minimal changes) and 10 (diff and version management tools on configurations) (Introduction).
