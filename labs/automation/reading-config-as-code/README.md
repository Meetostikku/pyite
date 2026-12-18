# Declarative intent, drift, and safe rollouts

Knowing how to push a change over the gRPC Network Management Interface (gNMI) solves only half of network automation. The harder half is **not breaking the network at scale**. Automation that can configure two hundred routers in ten seconds can also break two hundred routers in ten seconds.

Configuration as code treats the network like software. This lesson covers its four habits:

- keep the desired state in version control;
- detect drift, the gap between that state and the router;
- protect each change with a rollback safety net on the router;
- check the live network before calling a rollout done.

## Imperative scripts versus declarative intent

An **imperative** script lists steps: "add address `10.255.10.1/32` to `lo0`, delete address `10.255.99.1/32`, change the description to `prod-loopback`." That works only if you know exactly how the router starts. Perhaps `10.255.99.1/32` was already deleted, or someone added a third address, `10.255.88.1/32`, last night. Then the script either fails or leaves leftovers behind.

**Declarative** configuration as code keeps the complete **desired state** (the **intent**) in files under version control, such as Git. The files are structured data: JavaScript Object Notation (JSON) or YAML Ain't Markup Language (YAML). They don't say *how* to get there; they say *what the subtree must look like*. Every change is a pull request reviewed by a teammate and kept in the commit history. An automation runner applies it with an idempotent gNMI `replace`, one that is safe to repeat.

| Aspect | Imperative script | Declarative intent |
|---|---|---|
| What you write | Sequence of edit steps | Complete desired end state |
| Sensitive to starting state? | Yes — fails or leaves leftovers | No — `replace` converges from any state |
| Easy to review before push? | Must mentally simulate steps | Plain diff of desired vs running |
| Safe to re-run? | Often no | Yes — idempotent by design |

```show
title: An imperative script trips on yesterday's change
text: The same goal sent two ways to r1, whose lo0 gained an extra address last night.
simplifies: One router and one subtree, lo0's addresses.
stage:
  nodes:
    runner: {at: [150, 200], kind: host, label: automation runner}
    r1: {at: [750, 200], kind: router}
  links: [runner-r1]
tables:
  "r1: lo0 addresses":
    columns: [address]
    rows:
      - [10.255.88.1/32]
simulate:
  - caption: "Imperative: add 10.255.10.1/32, delete 10.255.99.1/32. The delete fails, because that address is already gone, and 10.255.88.1/32 is left behind."
    send: [{from: runner, to: r1, label: "add .10.1 · delete .99.1", color: "#e8590c"}, {from: r1, to: runner, label: "error: .99.1 not found", color: "#c92a2a", at: 0.5}]
    tables: {"r1: lo0 addresses": {set: [[10.255.10.1/32]]}}
  - caption: "Declarative: replace lo0's addresses with exactly [10.255.10.1/32]. Whatever the starting state, the result is the same."
    send: [{from: runner, to: r1, label: "replace: [.10.1]", color: "#e8590c"}]
    tables: {"r1: lo0 addresses": {del: [10.255.88.1/32]}}
  - caption: Running it again changes nothing. The intent file can be reviewed as a plain diff and re-run safely.
    send: [{from: runner, to: r1, label: "replace: [.10.1]", color: "#e8590c"}]
```

```quiz
question: "Why does declarative intent converge from any starting state while an imperative script may not?"
choices:
  - text: "It describes the end state, and replace makes the router match it whatever was there"
    correct: true
    why: "Imperative steps assume a starting state; intent doesn't."
  - text: "Declarative files are executed in a safer order"
    why: "There is no order; the file describes a result."
  - text: "Imperative scripts can't use gNMI"
    why: "They can; the problem is assuming what's already on the router."
```

## How gNMI applies intent: replace, update and delete

Declarative intent needs an operation that means "make this subtree look exactly like my file".
In gNMI that operation is **`replace`**. A gNMI `SetRequest` can carry three kinds of change:
`delete` (remove a path), `replace` (make a path equal to the given value) and `update` (merge the
given value into what is there). The gNMI specification (§3.4.4) is precise about the difference.
When the path is a list, `replace` "MUST remove all collection entries that are not supplied".
`update` only adds or changes the entries it names, and can never delete a leaf.

Inside `replace` there is one more rule, for leaves the client leaves out. If the schema gives the
leaf no default, it is deleted. If it has a default, it goes back to the default. So the intent file
doesn't have to spell out every default, but any value it omits really does disappear from the
router.

Take the lab's pipeline. Its `deploy.sh` runs `gnmic set --replace-path /interface[name=lo0]
--replace-file` with the intent file, which lists one address, `10.255.10.1/32`, and the description
`prod-loopback`. After the 3 a.m. edit, `r1` has two addresses and the description
`temp-3am-hotfix`. The `replace` sets the description and removes `10.255.99.1/32`, because the
address list in the intent doesn't include it. The same file sent as an `update` would have
changed the description but left the extra address in place: the drift would survive the push.

```show
title: The same intent file, sent as update and as replace
text: Step through r1's lo0 after the 3 a.m. edit, receiving the lab's intent file two ways.
simplifies: One subinterface of lo0, and only the leaves the intent file sets; the real SetRequest carries the whole JSON subtree.
stage:
  nodes:
    ci: {at: [60, 130], kind: host, label: "ci (pipeline)"}
    r1: {at: [420, 130], label: "r1 lo0"}
  links: [{ci-r1: gNMI}]
tables:
  "r1: lo0 in running":
    columns: [leaf, value]
    rows:
      - [description, temp-3am-hotfix]
      - [address 10.255.10.1/32, present]
      - [address 10.255.99.1/32, present]
simulate:
  - caption: "An update merges the file into what is there. The description changes, but update can only add or change entries, so 10.255.99.1/32 survives."
    send: [{from: ci, to: r1, label: "Set update lo0", color: "#1c7ed6"}]
    tables: {"r1: lo0 in running": {set: [[description, prod-loopback]]}}
    ports: {r1:ci: {text: still drifted, tone: warn}}
  - caption: "A replace makes the subtree equal to the file. Every list entry the file doesn't supply is removed, so 10.255.99.1/32 goes."
    send: [{from: ci, to: r1, label: "Set replace lo0", color: "#2b8a3e"}]
    tables: {"r1: lo0 in running": {del: [address 10.255.99.1/32]}}
    ports: {r1:ci: {text: matches intent, tone: ok}}
  - caption: "Sending the same replace again changes nothing: the subtree already equals the file. That is what idempotent means."
    send: [{from: ci, to: r1, label: "Set replace lo0", color: "#2b8a3e"}]
```

**One request, one transaction.** Everything in a single `SetRequest` is applied together or not at
all: if any part fails, the target MUST roll back to its state before the request, and telemetry
must not show any of the change until all of it has been accepted (gNMI specification §3.4.3).
Within the request the order is fixed: deletes first, then replaces (the newer `union_replace`
mode, then `replace`), then updates. Say a pipeline must change several paths together, such as an
interface and the Border Gateway Protocol (BGP) neighbour that uses it. It puts them in one
`SetRequest`. Two requests are two transactions, and the first can succeed while the second fails.

## Diffs and configuration drift

Even in a fully automated network, someone eventually logs in to a router's Command-Line Interface (CLI) at 3 a.m. during an outage. They type a hotfix and go back to sleep without updating the intent repository. The difference between what the intent file says and what is actually in the router's `running` datastore is **configuration drift**.

The intent file and the router's Yet Another Next Generation (YANG) `running` datastore are both structured data. So detecting drift is mechanical:

1. Fetch the subtree from the router as **`CONFIG` (`running`) only**, never `STATE` (`operational`).
2. **Canonicalize** both JSON documents: sort object keys alphabetically and make the formatting the same, so a harmless difference in key order never looks like drift.
3. Compute a unified **diff** between live `running` and the desired intent.

Why only `CONFIG`? The `operational` (`state`) datastore mixes the applied configuration with live fields that never belong in an intent file: `oper-state`, `ifindex`, `last-change`, and packet counters. A diff against `state` would report false drift on every run.

### Worked example: reading a drift diff

Say the intent file for `lo0` declares `description: "prod-loopback"` and one address, `10.255.10.1/32`. A 3 a.m. manual edit changed the description and added `10.255.99.1/32`. Canonicalize both and run a diff, and it shows exactly the two things that differ:

- `- "description": "temp-3am-hotfix"` / `+ "description": "prod-loopback"`
- `- "ip-prefix": "10.255.99.1/32"`

<details class="deeper"><summary>Going deeper: canonicalizing two configurations so the diff means something</summary>

A diff of two JSON files compares text, so any difference in *how* the same configuration is
written shows up as drift. Canonicalizing removes every such difference before the comparison:

- **Key order.** JSON objects are unordered, so `{"a":1,"b":2}` and `{"b":2,"a":1}` are equal.
  Sort keys at every level (`jq -S` does this). Request for Comments (RFC) 8785 defines a full JSON Canonicalization Scheme
  for when bytes must match exactly, for example before signing.
- **List order.** YANG lists are either `ordered-by system` (the router chooses the order; sort them
  by key before diffing) or `ordered-by user` (the order is configuration: access control list (ACL) entries, policy
  statements; never sort these, because a reordered ACL is a real change).
- **Module prefixes.** RFC 7951 (§4) puts the module name on a member only at the top of the
  document and where the module changes, so the same node is `srl_nokia-interfaces:interface` in a
  full dump and plain `interface` inside a subtree fetched from a deeper path. Strip or add prefixes
  the same way on both sides.
- **Types.** 64-bit numbers are strings in `JSON_IETF` (`"1500"` versus `1500`); compare with the
  schema's type, or normalize both.
- **Defaults.** If the intent file spells out a default the router doesn't store in running (or
  the reverse), every run reports drift. Choose one policy and apply it to both sides.

Get these right and an empty diff means "no drift", which is what lets a pipeline run the check
every few minutes and page only on real changes.

</details>

Before fixing drift automatically, an engineer asks one question: **was the manual change a forgotten experiment, or an emergency fix that is still keeping production alive?** If it was an experiment, pushing the intent file with gNMI `replace` erases the drift cleanly. If it was a needed fix, the engineer first **adopts** it: they update the intent file in version control, then let the pipeline confirm zero drift.

```show
title: Detect drift, then decide whether to adopt or erase
text: The worked example, with lo0 on r1 changed by hand at 3 a.m.
simplifies: One router and one subtree; canonicalising is shown as one step.
stage:
  nodes:
    git: {at: [150, 80], kind: host, label: intent (git)}
    runner: {at: [150, 320], kind: host, label: runner}
    r1: {at: [750, 200], kind: router}
  links: [git-runner, runner-r1]
tables:
  "diff (running vs intent)":
    columns: [line]
    rows: []
simulate:
  - caption: The runner reads lo0 from running with --type config, not state, and canonicalises both documents.
    send: [{from: runner, to: r1, label: "Get --type config", color: "#1c7ed6"}, {from: git, to: runner, label: intent, color: "#1c7ed6", at: 0.3}]
  - caption: The diff shows exactly two differences, the hotfix description and the extra address.
    tables: {"diff (running vs intent)": {set: [["- description: temp-3am-hotfix"], ["- ip-prefix: 10.255.99.1/32"]]}}
  - caption: "A person asks: forgotten experiment or live fix? An experiment is erased by pushing the intent with replace. A real fix is first adopted into git, then the pipeline confirms zero drift."
    send: [{from: runner, to: r1, label: replace lo0, color: "#e8590c"}]
    tables: {"diff (running vs intent)": {del: ["- description: temp-3am-hotfix", "- ip-prefix: 10.255.99.1/32"]}}
```

```quiz
question: "Before erasing drift automatically, what should an engineer ask?"
choices:
  - text: "Whether the manual change was a forgotten experiment or an emergency fix still keeping production up"
    correct: true
    why: "A live fix should be adopted into the intent first, not erased."
  - text: "Whether the router supports replace"
    why: "Capability isn't the question; consequences are."
  - text: "Who made the change, so it can be reverted at once"
    why: "Reverting blindly can undo a fix that's protecting traffic."
```

### Two people editing one router

Drift has a quieter cousin: two changes made at the same time. SR Linux handles it with
**configuration candidates**. When a session enters candidate mode, the router takes two snapshots
of `running`: one to edit and one kept as the **baseline**, the state the edits were made against.
A candidate is **shared** or **private**. Shared is the CLI's default: everyone in it edits one
copy, and a commit applies everyone's changes. Private is the default for gNMI and JSON Remote
Procedure Call (JSON-RPC) clients: each has its own copy, and a commit applies only that session's
changes (Nokia SR Linux Configuration Basics Guide, "Configuration candidates").

The baseline is how SR Linux spots a clash. If someone else commits while you edit, your baseline
is out of date. Updating it, which also happens automatically at commit, takes a fresh snapshot
of `running`, replays your changes onto it, and reports each conflict as a warning or an error.
`enter candidate exclusive` goes further and locks every other user out of the candidate. That
matters for a confirmed commit in a shared candidate: a rollback would also undo whatever another
user committed in the meantime. That is why Request for Comments (RFC) 6241 §8.4 advises locking
the configuration for the whole window.

## Router-side safety nets: checkpoints and commit confirmed

On 4 October 2021, a command meant to assess Meta's backbone capacity disconnected all of its data centers from each other. Its Domain Name System (DNS) servers could no longer reach the data centers, so they withdrew their BGP announcements. The outage also took out the tools engineers would have used to fix it remotely, and they had to work on site (Meta Engineering post-mortem, 2021).

The lesson for automation: when a bad change breaks your management path, a runner on another subnet can't send "please undo that". The router itself has to rescue you.

Two router-side mechanisms act as a safety rope:

- **Named checkpoints**: a full snapshot of the `running` datastore, saved on the router before a change begins. Say a deployment causes subtle trouble an hour later. Loading the checkpoint into `candidate` and committing puts the whole router back as it was before the change, in one atomic transaction.
- **`commit confirmed`**: applies a candidate configuration together with a **countdown timer**, for example 10 seconds or 5 minutes. The change stays only if the operator or controller sends an explicit **confirm** (accept) before the timer runs out. If the change breaks management access, no accept can arrive, and the router rolls back to the pre-commit configuration by itself when the timer hits zero. RFC 6241 §8.4 standardizes it for the Network Configuration Protocol (NETCONF), and operating systems such as SR Linux and Junos build it into their CLIs.

<details class="deeper"><summary>Going deeper: the exact rules of NETCONF's confirmed commit</summary>

RFC 6241 §8.4 is the reference most implementations follow, and its details decide whether the
safety net really holds:

- **The timer.** `<commit><confirmed/></commit>` applies the candidate and starts a timer, by
  default **600 seconds**; `<confirm-timeout>` changes it. A plain `<commit>` before it expires
  confirms. A second confirmed commit resets the timer and may carry more changes.
- **Session loss reverts.** If the session that issued the confirmed commit ends for any reason
  before it is confirmed, the server reverts at once, without waiting for the timer, unless the
  commit carried `<persist>`. Then any session can confirm by quoting the same `<persist-id>`.
  That is exactly the behaviour you want when the change cut your own connection.
- **A reboot reverts.** If the device restarts before confirmation, it comes back with the
  pre-change configuration.
- **Cancel.** `<cancel-commit>` reverts immediately, for when post-change checks fail.
- **Lock first.** With a shared candidate, a revert also undoes other people's changes made in the
  meantime. The RFC says to lock the configuration for the whole window.

Junos and SR Linux implement the same idea in their CLIs (`commit confirmed`, default 10 minutes on
both). Junos confirms with a plain `commit`. SR Linux accepts with `commit confirmed accept` or
`tools system configuration confirmed-accept`, and rejects with the matching `reject` forms. Choose
a timer longer than your post-change checks take, or the router reverts a good change while you are
still verifying it.

</details>

```mermaid
stateDiagram-v2
  [*] --> RunningV1: baseline (checkpoint saved)
  RunningV1 --> ConfirmedPending: commit confirmed (timer starts)
  ConfirmedPending --> RunningV2: accept arrives before timeout
  ConfirmedPending --> RunningV1: timer expires (automatic rollback)
  RunningV2 --> RunningV1: manual rollback to checkpoint
```

Notice one protocol detail. The core gNMI `Set` (gNMI specification §3.4) commits at once and has **no** confirmed-commit timer of its own. OpenConfig later defined an optional commit-confirmed extension to gNMI, and vendors support it unevenly. So production gNMI pipelines do one or more of these:

- take a checkpoint before calling `Set`, so the pipeline can roll back if post-change checks fail;
- use the extension where the router supports it;
- fall back to NETCONF or the router's own CLI for risky edits to the management plane.

<details class="deeper"><summary>Going deeper: the gNMI commit-confirmed extension, version 0.1.0</summary>

OpenConfig's extension (dated September 2023) adds confirmed commit to gNMI without a new Remote
Procedure Call (RPC): a `Commit` message rides in the `extension` field of an ordinary `SetRequest`. It deliberately keeps
only part of NETCONF's behaviour, because its clients are expected to be programs:

- **One commit at a time.** The server has a single pending commit. Each carries an `id` chosen by
  the client, and the confirm or cancel must quote the same `id` (a wrong one is `INVALID_ARGUMENT`).
- **Four actions:** `commit` starts the window, with `rollback_duration` (10 minutes if left out);
  `confirm` keeps the change; `cancel` reverts it now; `set_rollback_duration` replaces the
  remaining time with a new value (it doesn't add to it).
- **The window blocks other writes.** While a commit is pending, a second `commit`, or any `Set`
  without the extension, fails with `FAILED_PRECONDITION`. Other automation can't slip a change into
  the rollback window, which is the same protection NETCONF gets by asking for a lock.
- **No amending.** The client sends its full change with the commit; unlike NETCONF, a follow-up
  commit can't add more changes to the pending one.

The extension leaves out NETCONF's revert when the client's session drops: the timer alone decides.
As the main text says, check that your router supports the extension before relying on it.

</details>

```quiz
question: "Standard gNMI Set has no confirmed-commit timer. How do gNMI pipelines protect risky changes?"
choices:
  - text: "Take a checkpoint before the Set and roll back if post-change checks fail, or use NETCONF or vendor confirmed-commit for management-plane edits"
    correct: true
    why: "The pipeline adds the safety the protocol lacks."
  - text: "gNMI Set rolls back automatically on failure"
    why: "Set is atomic for validation errors, but a valid change that breaks things stays."
  - text: "They don't need protection, because Set is idempotent"
    why: "Idempotence makes retries safe; it doesn't undo a bad change."
```

```quiz
question: "Why must the rollback for a management-breaking change come from the router itself?"
choices:
  - text: "Once the change cuts the management path, the runner can't reach the router to undo it"
    correct: true
    why: "That's exactly what commit confirmed's timer handles."
  - text: "Runners aren't allowed to roll back"
    why: "They can, if they can reach the router."
  - text: "Checkpoints can only be loaded at the console"
    why: "They can be loaded remotely, when the router is reachable."
```

## Closed-loop validation: three layers of defence

A common beginner mistake is to treat "the router accepted my configuration" as "the deployment succeeded". Real configuration-as-code pipelines layer **three separate checks**, because each catches a failure the other two can't see:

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

Post-change validation reads live state, with gNMI `Get --type state` or streaming telemetry. When it also halts or rolls back by itself on failure, the pipeline is **closed-loop**: it watches the real effect of its own change instead of firing and forgetting.

```show
title: Three checks, three different failures
text: The same pipeline catching three different bad changes on r1.
simplifies: One router; each check shown as one exchange.
stage:
  nodes:
    runner: {at: [150, 200], kind: host, label: pipeline}
    r1: {at: [750, 200], kind: router}
  links: [runner-r1]
simulate:
  - caption: "Pre-flight: a typo names ethernet-1/9, which doesn't exist. commit validate rejects it, and running never changes."
    send: [{from: runner, to: r1, label: commit validate, color: "#1c7ed6"}, {from: r1, to: runner, label: leafref error, color: "#c92a2a", at: 0.5}]
  - caption: "Rollback timer: an access control list (ACL) blocks the runner's subnet. No accept arrives, so r1 reverts itself when commit confirmed's timer runs out."
    send: [{from: runner, to: r1, label: commit confirmed, color: "#e8590c"}, {from: runner, to: r1, label: accept, color: "#e8590c", at: 0.5, drop: "blocked by the new ACL"}]
  - caption: "Post-change validation: admin-state disable on a transit port. Valid YANG, zero drift, but a state read shows oper-state down, so the pipeline rolls back to the checkpoint."
    send: [{from: runner, to: r1, label: "Get --type state", color: "#1c7ed6"}, {from: r1, to: runner, label: "oper-state: down", color: "#c92a2a", at: 0.5}]
```

```quiz
question: "Which check is the only one that catches valid configuration that silently breaks forwarding?"
choices:
  - text: "Post-change operational validation against state"
    correct: true
    why: "Schema checks pass and the timer is accepted; only state shows the damage."
  - text: "commit validate"
    why: "The configuration is valid YANG, so it passes."
  - text: "commit confirmed"
    why: "The runner can still reach the router, so it accepts."
```

### What pre-flight validation really checks

"Valid" has an exact meaning in YANG. RFC 7950 §8.1 lists what a valid configuration must satisfy:

- every leaf value matches its type, including the type's `range`, `length` and `pattern`;
- every list entry has all its keys;
- every `must` expression is true;
- every reference made with `path` (a `leafref`) points to something that exists;
- `unique` constraints on lists hold;
- `mandatory`, `min-elements` and `max-elements` are respected.

It also says: "The running configuration datastore MUST always be valid."

The timing depends on the datastore (§8.3.3). An edit made straight to `running` is checked at the
end of the edit. An edit made to `candidate` is checked only at `commit` or an explicit `validate`,
which is why a candidate can hold a half-finished change for a while. Here is what that catches and
what it can't. A `leafref` that points to an interface nobody configured is refused. An address
that doesn't fit its type's pattern is refused. But `admin-state disable` on a transit port is a
valid enumeration value and sails through. That is exactly the gap the third layer, post-change
validation, exists to close.

<details class="deeper"><summary>Going deeper: SR Linux checkpoints and the rescue configuration</summary>

A **checkpoint** on SR Linux is a JSON file holding the complete configuration, stored in
`/etc/opt/srlinux/checkpoint` as `checkpoint-<n>.json`. It is compressed with gzip when it is
larger than 1 Mb, in the guide's words.
The lowest number is the newest: `checkpoint-0.json` is always the most recent. The router keeps the
10 most recent by default; when a new one would exceed the maximum, the oldest is removed and the
others are renumbered. `tools system configuration generate-checkpoint` or `save checkpoint` makes
one, optionally with a name and a comment, and the system can make one after every commit
(`auto-checkpoint true`), commented "automatic checkpoint after commit <n>".

Two ways back: `tools system configuration checkpoint <id> load` puts the checkpoint in the
candidate for you to inspect and commit, while `... checkpoint <id> revert` loads it, throws away
the candidate's present changes and commits in one step.

The **rescue configuration** is a checkpoint with a different job. It is loaded automatically at
boot if the normal `config.json` fails to load; if both are missing or fail, SR Linux regenerates
and commits its factory configuration. A pipeline that saves a known-good rescue configuration on
every router has a floor to fall back to even when a bad startup file would otherwise leave a router
on its factory defaults.

All of these facts come from Nokia's SR Linux 25.10 Configuration Basics Guide, "Configuration
checkpoints" and "Rescue configuration".

</details>

## Containing blast radius across a fleet

Moving from one router to two hundred brings a new risk. A bug in a shared template can pass YANG validation on every device, and still take down the whole network if it is pushed everywhere at once. The **blast radius** is how much of the network one bad change can hit. Production networks limit it with three practices:

- **Digital twins**: test the exact generated configurations in a virtual copy of the topology (such as a containerlab lab) before touching production hardware.
- **Canary waves**: roll out to one non-critical router or rack first. Wait and check telemetry, then expand to one row, and only then to the whole fleet.
- **Automated telemetry gates**: watch live streaming telemetry during each wave (`on-change` session states and `sample` drop counters). Halt the rollout automatically if error counters spike or adjacencies flap.

```show
title: A canary wave stops a bad template early
text: A template change rolls out in waves; the second wave trips the telemetry gate.
simplifies: Three waves of one, four and many routers; the gate is one check per wave.
stage:
  nodes:
    pipe: {at: [100, 200], kind: host, label: pipeline}
    canary: {at: [400, 60], label: "wave 1: 1 router"}
    row: {at: [400, 200], label: "wave 2: 1 row"}
    fleet: {at: [400, 340], label: "wave 3: the rest"}
    gate: {at: [760, 200], kind: host, label: telemetry gate}
  links: [pipe-canary, pipe-row, pipe-fleet, canary-gate, row-gate, fleet-gate]
simulate:
  - caption: The change is pushed to one non-critical router. Its sessions stay up and its drop counters stay flat, so the gate passes.
    send:
      - {path: [pipe, canary], label: Set, color: "#e8590c"}
      - {path: [canary, gate], label: "sessions up", color: "#2b8a3e", at: 0.5}
    ports: {gate:canary: {text: pass, tone: ok}}
  - caption: Wave 2 goes to one row. A case the canary didn't have shows up, and an adjacency starts flapping.
    send:
      - {path: [pipe, row], label: Set, color: "#e8590c"}
      - {path: [row, gate], label: "adjacency down", color: "#c92a2a", at: 0.5}
    ports: {gate:row: {text: fail, tone: bad}}
  - caption: The gate halts the rollout and the row is rolled back to its checkpoint. Wave 3 never starts, so the rest of the fleet never sees the bug.
    send:
      - {path: [pipe, row], label: rollback, color: "#1c7ed6"}
    ports: {pipe:fleet: {text: not started, tone: muted}}
```

```quiz
question: "A shared template bug passes validation on all 200 routers. What limits the damage?"
choices:
  - text: "Canary waves with telemetry gates: one router first, then a row, halting if errors rise"
    correct: true
    why: "A bad change is caught while it affects few devices."
  - text: "Pushing to all 200 at once so the bug is found quickly"
    why: "That maximises the blast radius."
  - text: "commit validate on every router"
    why: "The bug passes validation; that's the scenario."
```

## What goes wrong and how you see it

- **False drift from querying `state`.** A diff of the intent file against `--type state` flags `ifindex`, `last-change`, and counters as drift on every run. Switching the diff query to `--type config` removes the noise.
- **Overwriting an emergency hotfix.** Blindly reconciling drift erases a 3 a.m. fix that was still protecting production traffic. Review the diff before pushing, and adopt real fixes into version control first.
- **Valid YANG breaking live traffic.** A typo in an intent file sets `admin-state: "disable"` on a loopback or transit interface. `Set` returns OK and `diff` shows zero drift, yet post-change `state` validation catches `oper-state: "down"` at once.
- **Locking yourself out without a timer.** An ACL or routing change that blocks the automation runner's subnet leaves no way to send a fix over the network. A `commit confirmed` timer makes the router revert itself even when it is unreachable.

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
- `auto-iac-idempotence`: the same drift idea with Ansible: check mode, diffs and a router someone edited by hand.
- `auto-iac-tofu-state`: OpenTofu finding and undoing a 3 a.m. hand edit, and adopting a record made by hand.
- `auto-iac-pipeline`: a validate, apply, verify pipeline that refuses a bad change and proves a good one worked.

## Reference

- [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785): JSON Canonicalization Scheme.
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950): §7.7.7 (`ordered-by system` and `ordered-by user`); §8.1, §8.3.3 (what a valid data tree must satisfy; running must always be valid; candidate validated at commit or validate).
- [RFC 7951 §4, §6.1](https://www.rfc-editor.org/rfc/rfc7951): module-qualified member names; 64-bit numbers as strings.
- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241#section-8.4): confirmed commit: 600-second default, revert on session loss unless `<persist>`, revert after a reboot, follow-up commits reset the timer, `<cancel-commit>`, locking advised for shared datastores.
- [Juniper: Commit the candidate configuration only after confirmation using NETCONF](https://networkingdocs.hpe.com/documentation/us/en/software/junos/netconf/topics/task/netconf-configuration-committing-with-confirmation.html) and [Junos CLI: activating a configuration after confirming it](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/task/configuration/junos-cli-configuration-activating-after-confirming.html): Junos confirmed commit, default 10 minutes (600 seconds), confirmed by a plain commit.
- [Nokia SR Linux 26.7 System Management: CLI interface](https://documentation.nokia.com/srlinux/26-7/books/system-mgmt/cli-interface.html): `commit confirmed [timeout]`, `commit confirmed accept|reject`, default 600 seconds; [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): `tools system configuration confirmed-accept` and `confirmed-reject`; shared, private and exclusive candidates, the baseline and its update, checkpoints (location, numbering, 10 kept, auto-checkpoint, load and revert), the rescue configuration.
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): SR Linux supports v0.1.0 of the gNMI commit-confirmed extension.
- [OpenConfig gNMI Commit Confirmed Extension, version 0.1.0](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-commit-confirmed.md): a `Commit` message in the SetRequest extension; commit, confirm, cancel and set_rollback_duration; one pending commit identified by `id`; 10-minute default; FAILED_PRECONDITION for other Sets during the window; no amending.
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): the backbone command, DNS servers withdrawing BGP advertisements, and recovery on site.
- [OpenConfig gNMI specification §3.4.3, §3.4.4](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#343-transactions): one SetRequest is one transaction; order delete, union_replace, replace, update; `replace` removes unsupplied list entries and resets omitted leaves to their default or deletes them; `update` can't delete leaves.
