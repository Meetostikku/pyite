# Declarative intent, drift, and safe rollouts

## Introduction

**What this lesson is about.** Knowing how to push a change over the gRPC Network Management Interface (gNMI) solves only half of network automation. The harder half is **not breaking the network at scale**. Automation that can configure two hundred routers in ten seconds can also break two hundred routers in ten seconds.

Configuration as code treats the network like software. This lesson covers its four habits:

- keep the desired state in version control;
- detect drift, the gap between that state and the router;
- protect each change with a rollback safety net on the router;
- check the live network before calling a rollout done.

**Where the module's story stands.** `auto-primer` sketched configuration as code as the last step
of the module, and the readings on YANG and gNMI gave it its pieces: a model, datastores with
commits, and a `Set` that can replace a subtree. This lesson puts those pieces together into a way
of working.

**Where it came from.** The declarative idea is older than network APIs, and one early root is on servers. Describing configuration as a desired state instead of running commands by hand is the idea behind what is now called infrastructure as code. In 1993 Mark Burgess wrote the first version of the CFEngine IT
automation tool
([Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess)).

**Where this lesson fits.** It is the last reading of the module *Model-driven operations and
telemetry*, after `auto-telemetry`. `auto-config-as-code` is its lab, and `auto-troubleshooting`
closes the module.

## Before you start

This lesson comes last of the module's readings and uses ideas from the earlier ones:

- from *Network automation basics*: a commit as an all-or-nothing change, and streaming telemetry;
- from the reading on YANG and datastores: the candidate, running and state copies of the
  configuration, lists with keys, and references that must point at something real;
- from the reading on gNMI: a Get that asks for configuration or state, and a Set that updates,
  replaces or deletes.

It also assumes you have met version control: files with a history, and a pull request that a
teammate reviews. The examples come from this module's configuration as code lab, where a host
called ci runs the pipeline against a router called r1.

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

<details class="deeper"><summary>Going deeper: idempotent is not the same as convergent</summary>

Two words get mixed up in automation talk, and the difference matters.

An operation is **idempotent** when doing it twice has the same effect as doing it once. An
operation is **convergent** when it brings the target to the same end state *whatever state it
started in*. Every convergent operation is idempotent: once the router matches the file, sending
the file again changes nothing. But the reverse is not true.

A gNMI replace of a whole subtree is convergent: wherever the router starts, one application lands
it on the file.

gNMI gives a clean example of each. An `update` with the lab's intent file is idempotent. Send it
once and the description becomes `prod-loopback`. Send it a second time and nothing changes. But it
is not convergent. The gNMI specification (§3.4.4) says that with `update`, only the values named
in the request are treated as changed, and that it is not possible to delete a leaf with it. So
the stray `10.255.99.1/32` survives every `update`, however many times it is sent. A `replace` of
the same file is both. It is idempotent, and it also removes what the file doesn't list, so it
reaches the same end state from any starting point.

Even a gNMI `delete` is safe to repeat. The specification (§3.4.6) says that a delete naming a
path that doesn't exist "MUST be silently accepted". So the trouble with an imperative step list
isn't only that a step might fail. Depending on the tool, deleting something already gone may
raise an error (a CLI script) or be quietly accepted (a gNMI `delete`). Either way, the list was
written for one starting state. It never removes an address it didn't know about, like the
`10.255.88.1/32` someone added last night.

**Why pipelines care: the push that timed out.** Networks fail in the middle of conversations. Say
the runner sends a `SetRequest` and the connection drops before the `SetResponse` comes back. Did
the change apply? From the runner's side there is no way to tell. Two rules make this survivable:

- **The transaction rule.** A `SetRequest` is applied completely or not at all (§3.4.3). So the
  router is in one of only two states: the old configuration or the new one. Nothing in between.
- **Convergence.** If the push was a `replace` of the full desired subtree, sending it again is
  correct in *both* states. If the first one applied, the second changes nothing. If it didn't, the
  second applies it.

So a convergent pipeline can simply retry, or read the subtree back and diff it against the intent.
An imperative script has to work out which steps already ran before it can safely continue.

When a transaction does fail, the response says so in a structured way. The specification
says the target SHOULD set the status of the `SetResponse` to `Aborted` (code 10). The result for
the operation that failed carries the specific error, and the results for the other operations in
the same request are marked `Aborted` too. A pipeline that logs those results can tell which path
was refused, instead of just "the push failed".

</details>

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

Take the pipeline of the configuration as code lab. Its `deploy.sh` runs `gnmic set --replace-path /interface[name=lo0]
--replace-file` with the intent file, which lists one address, `10.255.10.1/32`, and the description
`prod-loopback`. Say someone then edits the router by
hand at 3 a.m., so `r1` has two addresses and the description `temp-3am-hotfix`. The `replace` sets
the description and removes `10.255.99.1/32`, because the address list in the intent doesn't include
it. The same file sent as an `update` would have changed the description but left the extra address
in place: the drift would survive the push.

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
interface and the Border Gateway Protocol (BGP) neighbor that uses it. It puts them in one
`SetRequest`. Two requests are two transactions, and the first can succeed while the second fails.

<details class="deeper"><summary>Going deeper: where you point replace decides what it can delete</summary>

A `replace` is only as safe as the path it names. The rule from §3.4.4 applies to every list under
that path: each entry the value doesn't supply is removed. So the path works like a fence. Inside
it, `replace` may delete anything the file leaves out. Outside it, `replace` can't touch anything.

The lab's `deploy.sh` points at `/interface[name=lo0]`. The fence is one interface. Inside it, the
address list of subinterface 0 is replaced, so the stray `10.255.99.1/32` goes. Outside it, nothing
can change. `ethernet-1/1`, the port `ci` reaches `r1` through, and `ethernet-1/2`, the link to
`r2`, are not under that path.

Now imagine the fence moved up one level by mistake. The same kind of file, holding only `lo0`, is
sent as a `replace` of `/interface`, the list of *all* interfaces. By the same rule, the router must
remove every interface entry the file doesn't supply, `ethernet-1/1` and `ethernet-1/2` included.
The request is valid YANG. The transaction succeeds. And the path the runner used to reach `r1` is
gone. The schema check has nothing to object to. This is the "valid but wrong" kind of change that
the rollback timer, later in this lesson, exists for.

So teams choose the scope of each `replace` on purpose, and both choices have a cost:

- **Narrow**, one list entry as in the lab. A mistake can only damage what is inside the fence. But
  drift outside the fence is never corrected, or even seen. Someone could configure a whole new
  interface by hand, and this pipeline would never notice.
- **Wide**, a whole subtree or the full configuration. Every kind of drift is corrected. But the
  intent must then be *complete*. Anything missing from the file, by accident or on purpose, is
  deleted from the router.

One way to get some of both is to `replace` only the narrow subtrees the pipeline owns, and run a
wide, read-only drift check over everything else. Then changes outside the fence are at least
seen, without any risk of a delete.

**Full replacement on mixed devices.** Some devices can't express all of their configuration in
OpenConfig models. Part of it lives only in the vendor's native CLI. OpenConfig defined a separate
operation for replacing the whole configuration of such a device: **`union_replace`**. The target
merges ("unions") the OpenConfig content and the native CLI content of the request into one
configuration, and uses the result to replace its entire configuration.

If both parts explicitly set different values for the same thing, the preferred behavior is to
reject the request with `INVALID_ARGUMENT`, rather than quietly pick one. A CLI replace should only
erase configuration that the CLI can write. And a `SetRequest` that carries `union_replace` "MUST
NOT contain delete, replace and update operations" (gNMI specification §3.4), so it can't be mixed
with the other three.

</details>

```quiz
question: "A file holds only lo0, and the pipeline sends it as a gNMI replace of /interface instead of /interface[name=lo0]. What happens?"
choices:
  - text: "Every interface the file doesn't list is removed, including the port the runner uses to reach the router"
    correct: true
    why: "replace removes every list entry under its path that the value doesn't supply."
  - text: "Only lo0 changes, because the file only mentions lo0"
    why: "That's how update behaves; replace makes the whole path equal to the file."
  - text: "The router rejects it as invalid YANG"
    why: "The request is valid; it just says the router should have one interface."
```

```quiz
question: "The router has an extra address on lo0 that the intent file doesn't list. Which operation removes it?"
choices:
  - text: "A replace of /interface[name=lo0] with the intent file"
    correct: true
    why: "replace MUST remove every list entry the value doesn't supply."
  - text: "An update of /interface[name=lo0] with the intent file"
    why: "update only adds or changes what it names and can never delete a leaf, so the drift survives."
  - text: "Sending the same update twice"
    why: "update is idempotent; the second one changes nothing."
```

## Diffs and configuration drift

Even in a fully automated network, someone eventually logs in to a router's Command-Line Interface (CLI) at 3 a.m. during an outage. They type a hotfix and go back to sleep without updating the intent repository. The difference between what the intent file says and what is actually in the router's `running` datastore is **configuration drift**.

The intent file and the router's Yet Another Next Generation (YANG) `running` datastore are both structured data. So detecting drift is mechanical:

1. Fetch the subtree from the router as **`CONFIG` (`running`) only**, never `STATE` (`operational`).
2. **Canonicalize** both JSON documents: sort object keys alphabetically and make the formatting the same, so a harmless difference in key order never looks like drift.
3. Compute a unified **diff** between live `running` and the desired intent.

Why only `CONFIG`? The `operational` (`state`) datastore mixes the applied configuration with live fields that never belong in an intent file: `oper-state`, `ifindex`, `last-change`, and packet counters. A diff against `state` would report false drift on every run.

<details class="deeper"><summary>Going deeper: running, intended and applied, or which copy is "the router"?</summary>

"Compare the intent with the router" sounds simple until you ask *which* copy of the router's
configuration. RFC 8342, the Network Management Datastore Architecture (NMDA), separates several
of them:

- **`running`** holds "the current configuration of the device". It is what a commit changes.
- **`intended`** is the configuration "intended to be used by the device". On simple devices,
  the RFC says, running and intended are identical. They differ only where the device transforms
  running first, for example by removing parts marked inactive or by expanding templates.
- **Applied configuration** is configuration "actively in use by a device".
- **`operational`** is "the combination of applied configuration and system state": everything the
  device is really doing, configured or not.

The gap that surprises people is the one between intended and applied. RFC 8342 (§5.3.2) points
out that intended configuration "can refer to resources that are not available or otherwise not
physically present". Those parts are simply not applied. They stay in intended, but they don't
appear in operational. Picture a port configured on a line card that hasn't been installed yet.
A diff of the intent file against `running` says "no drift", because the configuration is there.
Yet the port carries no traffic. A config-only drift check can't see this. That is one more reason
the lesson's third safety layer, a check against state, exists.

The operational datastore also labels where each value came from, with **origin** metadata
(§5.3.4). The values include `intended` (from the configuration), `system` (provided by the
device itself), `learned` (learned from protocol exchanges with other systems), `default` (a
default value from the data model) and `unknown`. A tool that reads origins can tell "this address
is there because I configured it" apart from "this route was learned from a neighbor".

gNMI uses a simpler split. A `GetRequest` can ask for `CONFIG`, data the target "considers to be
read/write", or `STATE`, "the read-only data on the target", or `OPERATIONAL`, read-only data about
software processes (gNMI specification §3.3.1). If the request names no type, the target must
return all three. gnmic follows the same idea: its `--type` flag takes `ALL`, `CONFIG`, `STATE` or
`OPERATIONAL`, and defaults to `ALL`. So a drift script that simply forgets `--type config` asks
for everything, live counters included, and falls straight into the false-drift trap.

</details>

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

<details class="deeper"><summary>Going deeper: the lab's diff.sh, one piece at a time</summary>

The drift check in `auto-config-as-code` is a short script on `ci`. Every idea from this section is
in it, so it is worth reading slowly. This is the script as the lab's `ci.sh` writes it:

```bash
INTENT="/opt/netops/intent/r1-lo0.json"
LIVE=$(gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  get --encoding json_ietf --type config --path /interface[name=lo0] --format json \
  | jq -S '.[0].updates[0].values | to_entries[0].value | (if type == "array" then .[0] else . end) | del(.name)')
WANT=$(jq -S '.' "$INTENT")
if diff -u <(printf '%s\n' "$LIVE") <(printf '%s\n' "$WANT"); then
  echo "NO_DRIFT"
else
  echo "DRIFT_DETECTED"
  exit 1
fi
```

**Fetching the live side.** The `gnmic` command first says where and as whom:

- `-a 192.168.1.1:57400` is the target's gNMI server, in `address:port` form. That is `r1`.
- `-u admin -p NokiaSrl1!` are the username and password. They sit in the script because this is a
  throwaway lab.
- `--skip-verify` tells gnmic to skip the verification of the router's certificate. The session is
  still encrypted with Transport Layer Security (TLS), but gnmic doesn't check *who* it is talking
  to. That is acceptable for a lab router with a self-signed certificate. A production pipeline
  should verify the certificate. Otherwise an impostor at that address could feed it a fake
  "no drift", or receive the intent meant for the real router.

Then the `get` subcommand says what to fetch:

- `--encoding json_ietf` asks for JSON encoded the YANG way (RFC 7951), the same form the intent
  file is written in.
- `--type config` asks for read/write data only, so no counters or `oper-state` can creep in.
- `--path /interface[name=lo0]` names the subtree, the same path `deploy.sh` replaces. The check and
  the push look at exactly the same fence.
- `--format json` makes gnmic print the response as JSON, so `jq` can read it.

**Canonicalizing.** The `jq` filter turns gnmic's response into a document shaped like the intent
file:

- `.[0].updates[0].values` picks the first response, its first update, and the values in it.
- `to_entries[0].value` takes the first value without having to know the exact name of its key.
- `(if type == "array" then .[0] else . end)` unwraps the value if it arrives as a one-entry list,
  so the result is a single interface object either way.
- `del(.name)` removes the interface's `name`. `name` is the key of the interface list, and it is
  already in the path (`[name=lo0]`). The intent file doesn't repeat it. Without this step, every
  run would report `"name": "lo0"` as drift.
- `-S` sorts the keys at every level. The intent side gets the same treatment, `jq -S '.'`, so both
  documents are formatted identically.

**Comparing.** `diff -u` prints a unified diff. The two `<( ... )` parts are bash process
substitution: each runs a command and hands its output to `diff` as if it were a file. That is why
the diff's header in the lab names `/dev/fd/63` and `/dev/fd/62` instead of real file names.
`diff` exits with 0 when it finds no differences, so the `if` prints `NO_DRIFT`. Otherwise the
script prints `DRIFT_DETECTED` and exits with 1. A scheduler or CI job can alert on that exit status
without parsing any text.

**An edge worth knowing.** The script uses `set -e`, but not `set -o pipefail`. The bash manual says
the exit status of a pipeline is the exit status of its *last* command, unless `pipefail` is on. In
`LIVE=$(gnmic ... | jq ...)` that is `jq`, not `gnmic`. So gnmic's failure alone doesn't stop the
script.

Say `r1` can't be reached and gnmic writes nothing to its standard output. Then `jq` gets empty
input, prints nothing and still exits with 0, so `LIVE` ends up empty. The diff reports the whole
intent file as missing: an unreachable router looks like drift. For a lab that is harmless. A
production check should tell "I couldn't check" apart from "I found drift", because the two need
different people woken up.

</details>

Before fixing drift automatically, an engineer asks one question: **was the manual change a forgotten experiment, or an emergency fix that is still keeping production alive?** If it was an experiment, pushing the intent file with gNMI `replace` erases the drift cleanly. If it was a needed fix, the engineer first **adopts** it: they update the intent file in version control, then let the pipeline confirm zero drift.

```show
title: Detect drift, then decide whether to adopt or erase
text: The worked example, on r1 of a throwaway auto-config-as-code run, where lo0 was changed by hand at 3 a.m.
simplifies: The diff is cut to its two hunks; the gnmic connection flags are shown as "..." and the SetResponse is trimmed to its result.
scene: {type: terminal, host: "root@ci", prompt: "#", from: "throwaway run of auto-config-as-code, gnmic and SR Linux v25.10.1"}
simulate:
  - caption: "The runner reads lo0 from running with --type config, not state, sorts both documents' keys (jq -S) and diffs them. First difference: the hotfix description."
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
  - caption: "Second difference: an address that is on r1 and not in the intent. Nothing else differs, because both sides were put in the same order first (canonicalized)."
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
  - caption: "A person asks: forgotten experiment or live fix? This one was an experiment, so the intent is pushed with replace. A real fix would first be adopted into the intent file in git."
    run:
      cmd: "gnmic ... set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json"
      out: |
        "results": [
          {
            "operation": "REPLACE",
            "path": "interface[name=lo0]"
          }
        ]
      hl: {'"operation": "REPLACE"': ok}
  - caption: "The same check again finds zero drift."
    run: {cmd: /opt/netops/diff.sh, out: NO_DRIFT, hl: {NO_DRIFT: ok}}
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

<details class="deeper"><summary>Going deeper: other ways to find drift, by subscription and by comparing routers</summary>

The lab finds drift by **polling**: run `diff.sh`, read the subtree, compare, repeat later. Polling
is simple, and it is stateless. A check that crashes can just run again next time. But it has a
blind spot in time. A hand edit made just after one run stays unseen until the next.

gNMI offers a second way: **subscribe** to the configuration and let the router tell you when it
changes. The gNMI specification (§3.5.1.3) says that subscribing to any syntactically valid path in
the router's supported models must be allowed, and that covers configuration paths too. In
`ON_CHANGE` mode, "data updates are only sent when the value of the data item changes"
(§3.5.1.5.2). In `SAMPLE` mode the router sends the value every `sample_interval` instead. So a
drift detector could hold an `ON_CHANGE` subscription to `/interface[name=lo0]` and run its diff
the moment an update arrives, instead of every few minutes. Before you build on this, check which
paths your router really supports in `ON_CHANGE` mode.

An update by itself doesn't mean drift, though. The pipeline's own `replace` also changes the
subtree and triggers updates. The subscription only says *something changed*. The diff against the
intent file still decides whether the change is drift. It is sensible to keep a slow poll running
as well, as a backstop in case an update is missed or the subscription drops.

**Comparing routers with each other.** Sometimes there is no intent file to compare with, but there
is a router that is known to be right. `gnmic diff` fetches the same paths from a **reference**
target (`--ref`) and one or more **compared** targets (`--compare`), and prints only the
differences. It uses a Get by default and takes the same `--type` flag as `gnmic get`, so
`--type config` works here as well.

In its output, a line starting with `+` is a leaf present on the compared target but not on the
reference. A line starting with `-` is a leaf present on the reference but missing from the compared
target.

It has two good uses: comparing a production router with its digital twin before a rollout, or
comparing routers that should share a section of configuration, such as the same template. It is no
use for values that are meant to differ, such as each router's own addresses.

</details>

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

<details class="deeper"><summary>Going deeper: the 2021 outage, read as a chain of safety nets</summary>

Meta's post-mortem is worth reading as a story about safety nets, because several of them existed
and each one failed in its own way.

**The check before the change had a bug.** Meta's systems were built to audit commands like the
one that caused the outage, and to stop the dangerous ones. The post-mortem says "a bug in that
audit tool prevented it from properly stopping the command". That is the pre-flight layer of this
lesson. It was there, and it was meant to catch exactly this. It is also software, and software has
bugs. A single layer of checks is never enough, which is why this lesson stacks three.

**The way back in was gone.** Many networks keep a separate management network, called
**out-of-band**, so engineers can still reach devices when the production network is down. In this
outage, the post-mortem says, "our primary and out-of-band network access was down", so engineers
were sent to the data centers. Those buildings are designed to be hard to get into, and that slowed
the recovery further. Meta's author calls this a trade-off between security and recovery speed, and
argues it was worth it. For automation, the point is this: when every remote path is gone, the
only safety net still working is one that runs *on the device itself* and needs no message from
outside. That is exactly what a `commit confirmed` timer is.

**Coming back had its own risk.** Once the backbone was restored, the engineers did not switch
everything back on at once. They worried that doing so "could potentially cause a new round of
crashes", and that a sudden jump in power use could put everything "from electrical systems to
caches" at risk. So services came back gradually. That is the same idea as the canary waves later
in this lesson, applied to recovery instead of to a change.

**Practice before you need it.** The post-mortem also describes "storm" exercises, where Meta
simulates a major system failure to practice the response. The lab's Part 2 drill is a tiny version
of that idea. You let a rollback timer run out on purpose, while nothing is at stake, so you know
what it looks like before the day it matters.

</details>

Two router-side mechanisms act as a safety rope:

- **Named checkpoints**: a full snapshot of the `running` datastore, saved on the router before a change begins. Say a deployment causes subtle trouble an hour later. Loading the checkpoint into `candidate` and committing puts the whole router back as it was before the change, in one atomic transaction.
- **`commit confirmed`**: applies a candidate configuration together with a **countdown timer**, for example 10 seconds or 5 minutes. The change stays only if the operator or controller sends an explicit **confirm** (accept) before the timer runs out. If the change breaks management access, no accept can arrive, and the router rolls back to the pre-commit configuration by itself when the timer hits zero. RFC 6241 §8.4 standardizes it for the Network Configuration Protocol (NETCONF), and operating systems such as SR Linux and Junos build it into their CLIs.

<details class="deeper"><summary>Going deeper: the exact rules of NETCONF's confirmed commit</summary>

RFC 6241 §8.4 is the reference most implementations follow, and its details decide whether the
safety net really holds. Confirmed commit is an optional capability in it: a server announces it as
the confirmed-commit capability, version 1.1, and a client can rely on these rules only on a server
that does (§8.4.1):

- **The timer.** `<commit><confirmed/></commit>` applies the candidate and starts a timer, by
  default **600 seconds**; `<confirm-timeout>` changes it. A plain `<commit>` before it expires
  confirms. A second confirmed commit resets the timer and may carry more changes.
- **Session loss reverts.** If the session that issued the confirmed commit ends for any reason
  before it is confirmed, the server reverts at once, without waiting for the timer, unless the
  commit carried `<persist>`. Then any session can confirm by quoting the same `<persist-id>`.
  That is exactly the behavior you want when the change cut your own connection.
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

**Who wrote it.** RFC 6241 is the June 2011 revision of NETCONF, edited by Rob Enns (Juniper
Networks), Martin Bjorklund (Tail-f Systems), Juergen Schoenwaelder (Jacobs University) and Andy
Bierman (Brocade) ([RFC 6241](https://www.rfc-editor.org/rfc/rfc6241.html)).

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
only part of NETCONF's behavior, because its clients are expected to be programs:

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


```show
title: "A checkpoint and a rollback timer on r1"
text: "auto-config-as-code's drill: save a checkpoint, commit a change with a 10-second timer, and never confirm it."
simplifies: "The states of one confirmed commit; the times and names are r1's own from the drill."
scene: {type: table, from: "auto-config-as-code, SR Linux v25.10.1: checkpoint list and commit history (a throwaway run)"}
tables:
  "r1":
    columns: [time, ethernet-1/2 description, safety net]
    rows:
      - ["18:37:52", to-r2, "checkpoint golden saved"]
simulate:
  - caption: "Before the change, r1 saves a checkpoint named golden: a full copy of running to load back later if trouble shows up an hour from now."
    mark: {r1: {"18:37:52": {safety net: ok}}}
  - caption: "commit confirmed timeout 10 applies the change at once and starts the timer. r1 prints: Commit confirmed (automatic rollback in 10 seconds)."
    tables: {r1: {set: [["18:38:09.8", broken-change, "timer: 10 s"]]}}
    mark: {r1: {"18:38:09.8": {ethernet-1/2 description: warn, safety net: warn}}}
  - caption: "No accept arrives, as if the change had cut the management path. At the timeout r1 loads the configuration from before the commit by itself."
    tables: {r1: {set: [["18:38:19.8", to-r2, "rolled back, no accept"]]}}
    mark: {r1: {"18:38:19.8": {ethernet-1/2 description: ok, safety net: ok}}}
  - caption: "The commit history lists commit 4 as failed, and golden is still there for a later rollback by hand."
    mark: {r1: {"18:37:52": {safety net: info}}}
```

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

## Closed-loop validation: three layers of defense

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
text: "Three bad changes on r1 of a throwaway auto-config-as-code run, and the check that caught each one."
simplifies: "The lockout disables ethernet-1/1, the port ci reaches r1 through, instead of an ACL. Each command's output is trimmed to the lines that matter."
scene:
  - type: lanes
    from: "throwaway run of auto-config-as-code, SR Linux v25.10.1 and gnmic, three broken changes"
    lanes: [{typo: "typo in a name"}, {lock: "locks ci out"}, {lo0: "lo0 switched off"}]
    slots: [{pre: "schema check"}, {timer: "rollback timer"}, {post: "check after change"}, {end: running config}]
  - {type: terminal, host: "ci and r1", prompt: "#", from: "throwaway run of auto-config-as-code, SR Linux v25.10.1 and gnmic"}
simulate:
  - caption: "A typo binds ethernet-1/9.0, which doesn't exist. The schema check (commit validate) finds the pointer has no target and rejects the draft. Running never changes."
    pins: {now: pre}
    mark: {typo.pre: {text: rejected, tone: bad}, typo.end: {text: unchanged, tone: ok}}
    run:
      cmd: "(r1) commit validate"
      out: |
        At line 3: Error in /network-instance[name=default]/interface[name=ethernet-1/9.0]:
            subinterface ethernet-1/9.0 not found
        Error: Validate failed
      hl: {"Validate failed": bad}
  - caption: "The second change disables ethernet-1/1, the port ci uses. It is valid, so it commits, but with a rollback timer: commit confirmed timeout 20. At once ci can't reach r1 any more."
    pins: {now: timer}
    mark: {lock.pre: {text: valid, tone: ok}, lock.timer: {text: 20 s running, tone: warn}}
    run:
      cmd: "(r1) commit confirmed timeout 20; (ci) gnmic ... get"
      out: |
        All changes are valid.
        Commit confirmed (automatic rollback in 20 seconds)
        All changes have been committed. Leaving candidate mode.
        GetRequest failed: ... dial tcp 192.168.1.1:57400: connect: no route to host
      hl: {"no route to host": bad, "automatic rollback in 20 seconds": warn}
  - caption: "Locked out, nobody can send the accept. 20 s after the commit started, r1 rolls itself back: ethernet-1/1 is enabled again, ci's Get answers, and the commit is on record as failed."
    mark: {lock.timer: {text: rolled back, tone: ok}, lock.end: {text: restored, tone: ok}}
    run:
      cmd: "(r1) info flat from running interface ethernet-1/1 admin-state; (ci) gnmic ... get"
      out: |
        set / interface ethernet-1/1 admin-state enable
        /srl_nokia-system:system/srl_nokia-system-name:name/host-name: r1
      hl: {"admin-state enable": ok}
  - caption: "The third change is in the intent file: lo0's subinterface gets admin-state disable. The Set is valid YANG and leaves zero drift, but validate.sh reads state and finds lo0.0 down."
    pins: {now: post}
    mark: {lo0.pre: {text: valid, tone: ok}, lo0.timer: {text: not used, tone: muted}, lo0.post: {text: lo0.0 down, tone: bad}}
    run:
      cmd: "(ci) /opt/netops/deploy.sh; /opt/netops/diff.sh"
      out: |
        [1/3] Pushing declarative intent to r1...
        [2/3] Running post-change validation...
        VALIDATION_FAIL: lo0.0=down ethernet-1/2=up
        NO_DRIFT
      hl: {"VALIDATION_FAIL: lo0.0=down": bad, NO_DRIFT: info}
  - caption: "So the pipeline goes back to the restore point saved before the change (checkpoint revert), and the same check passes again. Only a check against state catches valid configuration that breaks the network."
    pins: {now: end}
    mark: {lo0.end: {text: checkpoint restored, tone: ok}}
    run:
      cmd: "(r1) tools system configuration checkpoint before-change revert; (ci) validate.sh"
      out: |
        Successfully reverted configuration
        VALIDATION_PASS: lo0.0=up ethernet-1/2=up drift=none
      hl: {"VALIDATION_PASS": ok}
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

<details class="deeper"><summary>Going deeper: running versus startup, or the change that vanishes at reboot</summary>

There is one more copy of the configuration to keep in mind: the one the router reads when it
boots. RFC 8342 calls it the **startup** configuration datastore, `<startup>`: "the configuration
loaded by the device into the running configuration datastore when it boots". The RFC adds that
`<startup>` exists only on devices that keep the startup configuration separate from running, and
that a new startup configuration is saved by copying data into it, with either an explicit or an
implicit operation.

SR Linux is such a device. Its startup configuration is the file `/etc/opt/srlinux/config.json`.
A commit changes `running`, but on its own it doesn't rewrite that file. The CLI writes it with
`save startup`, which saves the running configuration to the startup file. A commit can do both in
one step: `commit stay save` applies the change, stays in candidate mode, and saves the result to
startup (Nokia SR Linux Configuration Basics Guide, "Configuration management").

This opens a quiet kind of drift. Say a change is committed and works, but nobody saves it. Weeks
later the router reboots, for a software upgrade or a power cut, and loads the old `config.json`.
The change is gone. The intent file still has it, so the drift check suddenly fires on a router
nobody touched. The reverse is just as possible: a hand edit that someone did save survives every
reboot, quietly, until a drift check finds it.

The rescue configuration from the fold above is the floor under all of this. It is loaded only if
`config.json` fails to load. It doesn't help when the startup file loads fine but is simply out of
date.

Three habits close the gap:

- Decide whether your push path also saves startup. Check what your router and your tooling do;
  don't assume it. If it doesn't save, add a save step after the checks pass, not before. Then a
  change that failed its checks never becomes the boot configuration.
- Treat a reboot as a reason to run the drift check, not as an exception to it.
- Remember how a confirmed commit interacts with a reboot. RFC 6241 says a device that restarts
  before the commit is confirmed comes back with the configuration from before the change. So save
  startup only *after* the accept, never during the rollback window.

</details>

## Containing blast radius across a fleet

Moving from one router to two hundred brings a new risk. A bug in a shared template can pass YANG validation on every device, and still take down the whole network if it is pushed everywhere at once. The **blast radius** is how much of the network one bad change can hit. Production networks limit it with three practices:

- **Digital twins**: test the exact generated configurations in a virtual copy of the topology (such as a containerlab lab) before touching production hardware.
- **Canary waves**: roll out to one non-critical router or rack first. Wait and check telemetry, then expand to one row, and only then to the whole fleet.
- **Automated telemetry gates**: watch live streaming telemetry during each wave (`on-change` session states and `sample` drop counters). Halt the rollout automatically if error counters spike or adjacencies flap.

<details class="deeper"><summary>Going deeper: what makes a canary worth trusting</summary>

The word comes from software operations, and Google's Site Reliability Engineering (SRE) workbook
has a full chapter on it. It defines canarying as "a partial and time-limited deployment of a
change in a service and its evaluation". The part that gets the change is the **canary**. The rest,
still on the old version, is the **control**. Its advice carries over to networks well.

**Compare at the same time, not before and after.** It is tempting to measure the canary before the
change and again after it. The workbook warns that before/after evaluation makes degradation hard to
judge, because things change with time. Traffic rises in the evening, a link elsewhere flaps, and
"the degradation may very well have happened in the control system too". Comparing canary and
control *during the same window* removes those effects. Whatever differs is probably the change.

**Use few metrics, and ones the change can move.** The workbook suggests picking the top few
metrics, "perhaps no more than a dozen". They should show real problems, and they should be
*attributable* to the change. A metric that swings widely without hurting the service makes a poor
canary metric. In the `auto-iac-pipeline` drill, the gate counts Full OSPF neighbors on every
router. A hello-interval change acts on exactly that number, so it is a good gate. Total traffic on
the core would be a poor one.

**Wait long enough for the effect to show.** The workbook asks that metric intervals be the same as,
or shorter than, the canary's duration. A one-minute average can't judge a thirty-second canary.
In networks the wait has a second floor: protocol timers. In the drill, the gate runs about 50
seconds after the push. The hellos no longer match, and the neighbors only drop once they have gone
silent for longer than the dead interval. A gate run immediately after the push would have passed.

**One canary at a time, then bigger waves.** The workbook strongly advises running only one canary
deployment at a time, so a failure points at one change. It also describes multi-stage canaries.
Early stages use small populations and the clearest signals, such as crashes and failed requests.
Later stages are larger, so they can show subtler problems. That is the one rack, then one row,
then the fleet pattern above.

**Networks have a twist: the canary and the control share links.** In a web service, canary servers
and control servers mostly don't affect each other. In a network they are often neighbors. The drill
shows it. Only `r1` ran the bad template, yet `r2` and `r3` each lost their neighbor towards `r1`.

The workbook notes in general that shared infrastructure can couple the two populations, so a
failure seen in the control isn't always the control's own fault. It also advises using absolute
measures, such as defined service level objectives (SLOs), alongside the comparison. A network gate
needs both: "is the canary worse than its neighbors?" and "is anything, anywhere, below what we
promised?"

</details>

<details class="deeper"><summary>Going deeper: a fleet change is many transactions, never one</summary>

Earlier, this lesson said one `SetRequest` is one transaction: all of it applies, or none of it.
It is worth being exact about how far that promise reaches. The gNMI specification (§3.4.3) says the
scope of a transaction is "a single `SetRequest` message". In the lab, as in most pipelines, each `SetRequest`
goes to one router. And gnmic, when it renders a request from a template for several routers, generates one Set request per
target. So a change to two hundred routers is two hundred separate transactions. Each is atomic on
its own router. Together they are not atomic at all.

That has practical consequences:

- **Mixed versions are normal.** Halfway through a rollout, some routers run the new
  configuration and some the old. A canary wave makes this state deliberate and long-lived. The
  network must work correctly in it, so a change that only works when *every* router has it
  (both ends of a link changed in a way that must match, say) has to be designed so that each step
  is safe on its own.
- **Partial failure needs a record.** If router 57 refuses its change, routers 1 to 56 already have
  theirs. The pipeline must record which routers got which version, so it can either finish the
  rollout or roll the finished ones back. Nothing in the protocol does this for you.
- **Rollback is also many transactions.** Undoing a wave means one checkpoint revert, or one
  `replace` of the old intent, per router. Each can fail on its own, for the same reasons the
  forward change could.

The OSPF hello-interval drill shows the first point. The change only becomes harmless once *both*
ends of a link have it. A rollout that changes one router at a time breaks every link it touches,
however atomic each single change is.

</details>

```show
title: A canary wave stops a bad template early
text: "A shared FRR template change rolls out to one router first, on a throwaway auto-iac-pipeline run; the post-check gate (verify.yml) runs before the next wave."
simplifies: "Three routers, so the canary is one router and the next wave is the other two; the playbooks' output is trimmed to the lines that matter."
scene:
  - type: lanes
    from: "throwaway run of auto-iac-pipeline, Ansible 2.17 and FRR, a hello-interval change in waves"
    lanes: [{r1: "r1 (canary)"}, {r2: "r2 (wave 2)"}, {r3: "r3 (wave 2)"}]
    slots: [{before: gate before}, {push: wave 1 push}, {gate: gate after}, {back: roll back}, {after: gate again}]
  - {type: terminal, host: "root@controller: /root/iac/ansible", prompt: "#", from: "throwaway run of auto-iac-pipeline, Ansible 2.17 and FRR"}
simulate:
  - caption: "Before the change the gate passes on every router: one Full OSPF neighbor (databases in sync) per fabric link, loopback pings and DNS answers."
    pins: {now: before}
    mark: {r1.before: {text: ok=4, tone: ok}, r2.before: {text: ok=4, tone: ok}, r3.before: {text: ok=4, tone: ok}}
    run:
      cmd: ansible-playbook ../pipeline/verify.yml
      out: |
        r1   : ok=4    changed=0    unreachable=0    failed=0
        r2   : ok=4    changed=0    unreachable=0    failed=0
        r3   : ok=4    changed=0    unreachable=0    failed=0
      hl: {"failed=0": ok}
  - caption: "The template gains one line, an OSPF hello every 5 s instead of 10. FRR's parser accepts it, and wave 1 pushes it to r1 only and reloads FRR there."
    pins: {now: push}
    mark: {r1.push: {text: changed, tone: warn}, r2.push: {text: not yet, tone: muted}, r3.push: {text: not yet, tone: muted}}
    run:
      cmd: ansible-playbook site.yml -l r1
      out: |
        + ip ospf hello-interval 5
        TASK [frr : Let FRR's parser check the candidate (vtysh -C is a dry run)]
        ok: [r1]
        RUNNING HANDLER [frr : reload frr]
        changed: [r1]
        r1   : ok=6    changed=3    unreachable=0    failed=0
      hl: {"+ ip ospf hello-interval 5": warn, "changed: [r1]": warn}
  - caption: "About 50 s later the gate fails. r1's hellos no longer match its neighbors' (5 s against 10 s), so r1 has no Full neighbor, and r2 and r3 each lost the one to r1. The canary hurt its neighbors' links too."
    pins: {now: gate}
    mark: {r1.gate: {text: 0 of 2 Full, tone: bad}, r2.gate: {text: 1 of 2 Full, tone: bad}, r3.gate: {text: 1 of 2 Full, tone: bad}}
    run:
      cmd: ansible-playbook ../pipeline/verify.yml
      out: |
        "msg": "r1 has 0 Full OSPF neighbors, expected 2"
        "msg": "r2 has 1 Full OSPF neighbors, expected 2"
        "msg": "r3 has 1 Full OSPF neighbors, expected 2"
      hl: {"r1 has 0 Full OSPF neighbors": bad}
  - caption: "The rollout stops: wave 2 never starts. The old template goes back and the same play runs on r1 again."
    pins: {now: back}
    mark: {r1.back: {text: changed, tone: info}, r2.back: {text: never sent, tone: muted}, r3.back: {text: never sent, tone: muted}}
    run:
      cmd: "cp /tmp/orig.j2 roles/frr/templates/frr.conf.j2 && ansible-playbook site.yml -l r1"
      out: |
        RUNNING HANDLER [frr : reload frr]
        changed: [r1]
      hl: {"changed: [r1]": info}
  - caption: "The gate passes again on all three. Only one router ever ran the bad template, and r2 and r3 never saw it."
    pins: {now: after}
    mark: {r1.after: {text: ok=4, tone: ok}, r2.after: {text: ok=4, tone: ok}, r3.after: {text: ok=4, tone: ok}}
    run:
      cmd: ansible-playbook ../pipeline/verify.yml
      out: |
        r1   : ok=4    changed=0    unreachable=0    failed=0
        r2   : ok=4    changed=0    unreachable=0    failed=0
        r3   : ok=4    changed=0    unreachable=0    failed=0
      hl: {"failed=0": ok}
```

```quiz
question: "A shared template bug passes validation on all 200 routers. What limits the damage?"
choices:
  - text: "Canary waves with telemetry gates: one router first, then a row, halting if errors rise"
    correct: true
    why: "A bad change is caught while it affects few devices."
  - text: "Pushing to all 200 at once so the bug is found quickly"
    why: "That maximizes the blast radius."
  - text: "commit validate on every router"
    why: "The bug passes validation; that's the scenario."
```

## What goes wrong and how you see it

- **False drift from querying `state`.** A diff of the intent file against `--type state` flags `ifindex`, `last-change`, and counters as drift on every run. Switching the diff query to `--type config` removes the noise.
- **Overwriting an emergency hotfix.** Blindly reconciling drift erases a 3 a.m. fix that was still protecting production traffic. Review the diff before pushing, and adopt real fixes into version control first.
- **Valid YANG breaking live traffic.** A typo in an intent file sets `admin-state: "disable"` on a loopback or transit interface. `Set` returns OK and `diff` shows zero drift, yet post-change `state` validation catches `oper-state: "down"` at once.
- **Locking yourself out without a timer.** An ACL or routing change that blocks the automation runner's subnet leaves no way to send a fix over the network. A `commit confirmed` timer makes the router revert itself even when it is unreachable.


```show
title: "Four ways configuration as code goes wrong"
text: "The list above as a table: what happens, and the signal that shows it."
simplifies: "One line per failure; the closed-loop section has three of them run on r1."
scene: {type: table}
tables:
  failures:
    columns: [failure, you see, the fix]
    rows:
      - [diff against state, "drift on every run", "diff --type config"]
      - [blind reconcile, the 3 a.m. fix erased, "review, adopt first"]
      - [valid but wrong, "Set OK, oper-state down", check state after]
      - [locked out, no way to send a fix, commit confirmed]
simulate:
  - caption: "Diffing intent against state counts ifindex, last-change and counters as drift every run. Diff against config only."
    mark: {failures: {diff against state: warn}}
  - caption: "Reconciling without reading the diff erases a hand fix that was still protecting traffic. Review it, and move real fixes into Git first."
    mark: {failures: {blind reconcile: bad}}
  - caption: "A typo switches an interface off. Set returns OK and the diff shows no drift; only reading state afterwards shows oper-state down."
    mark: {failures: {valid but wrong: warn}}
  - caption: "A change that cuts the runner's path can't be fixed over the network. A rollback timer lets the router undo it alone."
    mark: {failures: {locked out: ok}}
```

```quiz
question: "After a push, Set returned OK and the drift diff is empty, but traffic through the router has stopped. Which failure fits?"
choices:
  - text: "Valid YANG that breaks live traffic, such as admin-state disable on a transit interface"
    correct: true
    why: "The configuration matches the intent exactly; only a check of state shows oper-state down."
  - text: "False drift from querying state"
    why: "That shows drift on every run; here the diff is empty."
  - text: "An overwritten emergency hotfix"
    why: "That erases a hand fix, and the diff before the push would have shown it."
```

## Summary

- An imperative script lists steps and works from one starting state. Declarative intent describes
  the end state in reviewed files, and a replace reaches it from any starting state.
- A replace removes every list entry the file leaves out, so the path it names decides what it can
  delete.
- One Set request is one transaction on one router. Changes that depend on each other go in the same
  request, and a change to a whole fleet is many separate transactions.
- Drift is found by comparing the intent file with the running configuration, never with live state,
  after both have been put in the same order and format.
- Before drift is erased, someone asks whether the hand edit was an experiment or a fix still in
  use. A real fix is adopted into the intent file first.
- A checkpoint is a restore point to load later. A confirmed commit undoes itself, which still works
  when the change has cut off everyone who could send a fix.
- A pre-flight check, a rollback timer and a check of live state after the change each catch a
  failure the other two miss.
- Digital twins, canary waves and telemetry gates limit how much of the network one bad change can
  reach.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intent | The complete desired state, kept in files under version control | Imperative scripts versus declarative intent |
| Declarative | Says what the configuration must look like, not the steps to get there | Imperative scripts versus declarative intent |
| Replace | Makes a path equal to the given value, removing what was not supplied | How gNMI applies intent: replace, update and delete |
| Configuration drift | The difference between the intent file and the router's running configuration | Diffs and configuration drift |
| Canonicalize | Sort keys and make formatting the same, so only real differences show | Diffs and configuration drift |
| Adopt | Put a needed hand fix into the intent file before the next push | Worked example: reading a drift diff |
| Baseline | The snapshot of running that a candidate's edits were made against | Two people editing one router |
| Checkpoint | A full snapshot of running, saved on the router before a change | Router-side safety nets: checkpoints and commit confirmed |
| Commit confirmed | A commit with a countdown that rolls back unless it is accepted in time | Router-side safety nets: checkpoints and commit confirmed |
| Closed-loop | A pipeline that reads live state after its change and halts or rolls back on failure | Closed-loop validation: three layers of defense |
| Blast radius | How much of the network one bad change can hit | Containing blast radius across a fleet |
| Canary wave | Roll out to one non-critical router or rack first, check, then expand | Containing blast radius across a fleet |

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
- `baseline-scan-drift` (Cybersecurity): drift on a server's hardening settings, found by a scheduled scan and put right.

## Reference

- [Interview with CFEngine founder and CTO Mark Burgess](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess): Burgess wrote the first version of CFEngine in 1993 (Introduction).
- R. Enns, M. Bjorklund, J. Schoenwaelder, A. Bierman, editors, [RFC 6241](https://www.rfc-editor.org/rfc/rfc6241.html), June 2011: front matter (editors and organizations); §8.4.1 (the confirmed-commit capability, version 1.1) (Going deeper: NETCONF's confirmed commit).
- [RFC 8785](https://www.rfc-editor.org/rfc/rfc8785.html): JSON Canonicalization Scheme.
- [RFC 7950](https://www.rfc-editor.org/rfc/rfc7950.html): §7.7.7 (`ordered-by system` and `ordered-by user`); §8.1, §8.3.3 (what a valid data tree must satisfy; running must always be valid; candidate validated at commit or validate).
- [RFC 7951 §4, §6.1](https://www.rfc-editor.org/rfc/rfc7951.html): module-qualified member names; 64-bit numbers as strings.
- [RFC 6241 §8.4](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4): confirmed commit: 600-second default, revert on session loss unless `<persist>`, revert after a reboot, follow-up commits reset the timer, `<cancel-commit>`, locking advised for shared datastores.
- [Juniper: Commit the candidate configuration only after confirmation using NETCONF](https://networkingdocs.hpe.com/documentation/us/en/software/junos/netconf/topics/task/netconf-configuration-committing-with-confirmation.html) and [Junos CLI: activating a configuration after confirming it](https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/task/configuration/junos-cli-configuration-activating-after-confirming.html): Junos confirmed commit, default 10 minutes (600 seconds), confirmed by a plain commit.
- [Nokia SR Linux 26.7 System Management: CLI interface](https://documentation.nokia.com/srlinux/26-7/books/system-mgmt/cli-interface.html): `commit confirmed [timeout]`, `commit confirmed accept|reject`, default 600 seconds; [Nokia SR Linux 25.10 Configuration Basics: Configuration management](https://documentation.nokia.com/srlinux/25-10/books/config-basics/configuration-management.html): `tools system configuration confirmed-accept` and `confirmed-reject`; shared, private and exclusive candidates, the baseline and its update, checkpoints (location, numbering, 10 kept, auto-checkpoint, load and revert), the rescue configuration; `save startup` writes running to `/etc/opt/srlinux/config.json`, `commit stay save` commits and saves to startup.
- [Nokia SR Linux 25.7 System Management: gNMI](https://documentation.nokia.com/srlinux/25-7/books/system-mgmt/gnmi.html): SR Linux supports v0.1.0 of the gNMI commit-confirmed extension.
- [OpenConfig gNMI Commit Confirmed Extension, version 0.1.0](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-commit-confirmed.md): a `Commit` message in the SetRequest extension; commit, confirm, cancel and set_rollback_duration; one pending commit identified by `id`; 10-minute default; FAILED_PRECONDITION for other Sets during the window; no amending.
- [Meta Engineering: More details about the October 4 outage (2021)](https://engineering.fb.com/2021/10/05/networking-traffic/outage-details/): the backbone command, DNS servers withdrawing BGP advertisements, and recovery on site; the bug in the audit tool, primary and out-of-band access both down, the gradual restart, storm exercises.
- [OpenConfig gNMI specification §3.3.1, §3.4, §3.4.3, §3.4.4, §3.4.6, §3.5.1.3, §3.5.1.5.2](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-specification.md#343-transactions): one SetRequest is one transaction; order delete, union_replace, replace, update; `replace` removes unsupplied list entries and resets omitted leaves to their default or deletes them; `update` can't delete leaves; a failed transaction's SetResponse status `Aborted` (10); deletes of missing paths silently accepted; union_replace can't be mixed with other operations; GetRequest types CONFIG, STATE, OPERATIONAL (all three if none is named); any valid path may be subscribed; ON_CHANGE and SAMPLE modes.
- [OpenConfig gNMI union_replace](https://github.com/openconfig/reference/blob/master/rpc/gnmi/gnmi-union_replace.md): full replacement from OpenConfig plus native CLI content; INVALID_ARGUMENT for explicit conflicts; CLI replace erases only CLI-writable configuration.
- [RFC 8342](https://www.rfc-editor.org/rfc/rfc8342.html): Network Management Datastore Architecture: §3 and §5.1.1 (startup), §5.1.4 (running and intended identical on simple devices), §5.3.2 (intended configuration that is not applied), §5.3.4 (origin metadata).
- gnmic documentation: [global flags](https://gnmic.openconfig.net/global_flags/) (`-a`, `-u`, `-p`, `--skip-verify`, `--encoding`, `--format`), [get](https://gnmic.openconfig.net/cmd/get/) (`--path`, `--type` with default ALL), [set](https://gnmic.openconfig.net/cmd/set/) (`--replace-path`, `--replace-file`), [diff](https://gnmic.openconfig.net/cmd/diff/diff/) (`--ref`, `--compare`, `+` and `-` lines).
- [GNU Bash manual: Pipelines](https://www.gnu.org/software/bash/manual/html_node/Pipelines.html): a pipeline's exit status is its last command's unless `pipefail` is set.
- [Google SRE workbook: Canarying Releases](https://sre.google/workbook/canarying-releases/): canary definition; canary and control compared at the same time; a few attributable metrics; metric intervals no longer than the canary; one canary at a time; multi-stage canaries; absolute measures such as SLOs.
- [POSIX `diff` utility](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/diff.html): exit status 0 when no differences are found.
