# Declarative intent, drift, and safe rollouts

Knowing how to push a change over the gRPC Network Management Interface (gNMI) solves only half of network automation. The harder half is **not breaking the network at scale**: automation that can configure two hundred routers in ten seconds can also break two hundred routers in ten seconds. This lesson explains how configuration as code treats the network like software — storing desired state in version control, detecting drift, protecting changes with router-side rollback safety nets, and validating live operational state before declaring a rollout done.

## Imperative scripts versus declarative intent

An **imperative** script lists step-by-step instructions: "add address `10.255.10.1/32` to `lo0`, delete address `10.255.99.1/32`, change the description to `prod-loopback`." That works only if you know the exact starting state of the router. If `10.255.99.1/32` was already deleted, or if someone added a third address `10.255.88.1/32` last night, the script either fails or leaves garbage behind.

**Declarative** configuration as code stores the complete **desired state** (the **intent**) in structured JavaScript Object Notation (JSON) or YAML Ain't Markup Language (YAML) files under version control (such as Git). Instead of describing *how* to get there, the file describes *what the subtree must look like*. Every change is a pull request reviewed by a teammate, tracked with commit history, and applied by an automation runner using an idempotent gNMI `replace`.

| Aspect | Imperative script | Declarative intent |
|---|---|---|
| What you write | Sequence of edit steps | Complete desired end state |
| Sensitive to starting state? | Yes — fails or leaves leftovers | No — `replace` converges from any state |
| Easy to review before push? | Must mentally simulate steps | Plain diff of desired vs running |
| Safe to re-run? | Often no | Yes — idempotent by design |

## Diffs and configuration drift

Even in a fully automated network, someone eventually logs into a router's Command-Line Interface (CLI) at 3 a.m. during an outage, types a hotfix, and goes back to sleep without updating the intent repository. The difference between what the intent file says and what is actually in the router's `running` datastore is **configuration drift**.

Because both the intent file and the router's Yet Another Next Generation (YANG) `running` datastore are structured data, detecting drift is mechanical:

1. Fetch the target subtree from the router using **`CONFIG` (`running`) only** — never `STATE` (`operational`).
2. **Canonicalize** both JSON documents (sort object keys alphabetically and normalize formatting) so harmless key-order differences never look like drift.
3. Compute a unified **diff** between live `running` and desired intent.

Why is `CONFIG`-only essential? The `operational` (`state`) datastore mixes applied configuration with dynamic fields that never belong in an intent file: `oper-state`, `ifindex`, `last-change`, and packet counters. Diffing an intent file against `state` would report false-positive drift on every single run.

### Worked example: reading a drift diff

Suppose the intent file for `lo0` declares `description: "prod-loopback"` and a single address `10.255.10.1/32`, while a 3 a.m. manual edit changed the description and added `10.255.99.1/32`. Canonicalizing both and running a diff highlights the exact two lines that diverged:

- `- "description": "temp-3am-hotfix"` / `+ "description": "prod-loopback"`
- `- "ip-prefix": "10.255.99.1/32"`

Before reconciling drift automatically, an engineer asks one crucial question: **was the manual change a forgotten experiment, or an emergency fix that is still keeping production alive?** If it was an experiment, pushing the intent file with gNMI `replace` erases the drift cleanly. If it was a needed fix, the engineer first updates the intent file in version control to **adopt** the fix, then lets the pipeline verify zero drift.

## Router-side safety nets: checkpoints and commit confirmed

In October 2021, a routine backbone maintenance command at Meta inadvertently severed its data centers from the Internet and withdrew its Border Gateway Protocol (BGP) routes, cutting off remote management access to the very routers engineers needed to fix (Meta Engineering post-mortem, 2021). When a bad change breaks your management path, an automation runner sitting on another subnet cannot send a "please undo that" command — the router itself has to rescue you.

Two router-side mechanisms act as a safety rope:

- **Named checkpoints**: a full snapshot of the `running` datastore stored locally on the router before a change begins. If a deployment causes subtle trouble an hour later, loading the checkpoint into `candidate` and committing restores the entire router to its exact pre-change baseline in one atomic transaction.
- **`commit confirmed`** (standardized for the Network Configuration Protocol (NETCONF) in Request for Comments (RFC) 6241 §8.4, and built natively into operating systems such as SR Linux and Junos): applies a candidate configuration together with a **countdown timer** (for example, 10 seconds or 5 minutes). The change stays active only if the operator or controller sends an explicit **confirm/accept** before the timer expires. If the change breaks management connectivity — so no accept can arrive — the router automatically rolls back to the pre-commit snapshot when the timer hits zero.

```mermaid
stateDiagram-v2
  [*] --> RunningV1: baseline (checkpoint saved)
  RunningV1 --> ConfirmedPending: commit confirmed (timer starts)
  ConfirmedPending --> RunningV2: accept arrives before timeout
  ConfirmedPending --> RunningV1: timer expires (automatic rollback)
  RunningV2 --> RunningV1: manual rollback to checkpoint
```

Notice an important protocol detail: standard gNMI `Set` (OpenConfig gNMI spec §3.4) commits immediately and has **no** built-in confirmed-commit timer. Production gNMI pipelines compensate by taking a pre-change checkpoint before calling `Set` (so the pipeline can roll back if post-change checks fail), or by using NETCONF or vendor-specific confirmed-commit extensions for risky management-plane edits.

## Closed-loop validation: three layers of defence

A common beginner mistake is treating "the router accepted my configuration" as "the deployment succeeded." Real configuration-as-code pipelines layer **three distinct checks**, because each catches a failure mode the other two cannot see:

| Layer | When it runs | What it checks | Failure mode only it catches |
|---|---|---|---|
| **Pre-flight validation** (`commit validate`) | Before `running` changes | YANG schema types, `leafref`, `must` rules | Typo in an interface name or invalid prefix syntax |
| **Rollback timer** (`commit confirmed`) | During cutover | Whether the operator/runner can still reach the router | Firewall rule or routing edit that severs management access |
| **Post-change operational validation** | Immediately after commit | `state` datastore (`oper-state`, BGP sessions, counters) and zero drift | Valid YANG config that silently broke forwarding (such as `admin-state: disable` on a transit port or a prefix filter that dropped customer routes) |

```mermaid
flowchart LR
  INT["Intent file<br/>(version control)"] --> PRE["1. Pre-flight<br/>schema + diff"]
  PRE --> PUSH["2. Checkpoint +<br/>atomic push"]
  PUSH --> POST["3. Closed-loop<br/>state validation"]
  POST -->|fail| RB["Rollback to<br/>checkpoint"]
  POST -->|pass| OK["Deploy<br/>validated"]
```

When post-change validation reads live operational state (via gNMI `Get --type state` or streaming telemetry) and automatically halts or rolls back on failure, the pipeline becomes **closed-loop**: it observes the real effect of its own change instead of firing and forgetting.

## Containing blast radius across a fleet

Moving from one router to two hundred introduces a new risk: a bug in a shared template can pass YANG validation on every device and still take down the entire network if pushed everywhere at once. Production networks contain blast radius with three practices:

- **Digital twins**: test the exact generated configs in a virtual copy of the topology (such as a containerlab lab) before touching production hardware.
- **Canary waves**: roll out to one non-critical router or rack first, wait and verify telemetry, then expand to one row, and only then to the full fleet.
- **Automated telemetry gates**: watch live streaming telemetry (`on-change` session states and `sample` drop counters) during each wave, and halt the rollout automatically if error counters spike or adjacencies flap.

## What goes wrong and how you see it

- **False-positive drift from querying `state`.** Diffing an intent file against `--type state` flags `ifindex`, `last-change`, and counters as drift on every run. Switching the diff query to `--type config` eliminates the noise.
- **Overwriting an emergency hotfix.** Blindly running automated drift reconciliation erases a 3 a.m. fix that was still protecting production traffic. Review the diff before pushing, and adopt legitimate fixes into version control first.
- **Valid YANG breaking live traffic.** A typo in an intent file sets `admin-state: "disable"` on a loopback or transit interface. `Set` returns OK and `diff` shows zero drift, yet post-change `state` validation catches `oper-state: "down"` immediately.
- **Locking yourself out without a timer.** Pushing an Access Control List (ACL) or routing change that blocks the automation runner's subnet leaves no way to send a fix over the network. A `commit confirmed` timer guarantees the router reverts itself even when unreachable.

## Check your understanding

1. A drift-detection script fetches `/interface[name=lo0]` using gNMI `Get --type state` and compares it to a JSON intent file. Why does it report drift even immediately after pushing the intent file?

   <details class="deeper"><summary>Answer</summary>

   `--type state` includes dynamic `config false` operational fields (`oper-state`, `ifindex`, `last-change`, counters) that do not appear in a declarative intent file. Drift detection must query `--type config` so it compares only configured intent against `running`.

   </details>

2. An intent file accidentally sets `admin-state: "disable"` on a production loopback. Which of the three safety layers — pre-flight YANG validation, `commit confirmed`, or post-change operational validation — catches the mistake, and why don't the others?

   <details class="deeper"><summary>Answer</summary>

   Post-change operational validation catches it by seeing `oper-state: "down"` in `state`. Pre-flight YANG validation passes because `"disable"` is a valid enumeration value, and `commit confirmed` would still be accepted if disabling that loopback did not break management access.

   </details>

3. Why is a `commit confirmed` timer still valuable even when you already saved a named checkpoint before making a change?

   <details class="deeper"><summary>Answer</summary>

   A named checkpoint only helps if you can still reach the router to tell it to load and commit the checkpoint. If your change severs management access, `commit confirmed` rolls the router back automatically without needing any further command from you.

   </details>

4. A team's drift detector discovers an unrecorded BGP policy change on a core router at 9 a.m. Why should they inspect the diff before blindly pushing the intent file to reconcile it?

   <details class="deeper"><summary>Answer</summary>

   The manual change may have been an emergency hotfix applied overnight to stop an outage or block a route leak. Overwriting it blindly would re-introduce the outage; instead, the team should verify why it was made and adopt it into the intent repository if it is still needed.

   </details>

## Where you'll see this

- `auto-config-as-code`: detecting and reconciling 3 a.m. configuration drift with `diff.sh` and gNMI `replace`, saving a named `golden` checkpoint, watching `commit confirmed timeout 10` roll back automatically, and running a closed-loop `deploy.sh` + `validate.sh` pipeline.
