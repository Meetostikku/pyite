# OpenTofu troubleshooting

## Introduction

**Recap.** `tofu-primer` tells OpenTofu's story, and the series `tofu-infra` built a team's setup step by
step: a module, a state shared in PostgreSQL under a lock, staging and prod, and tests.

**What this lab is about.** A setup with that many parts fails in more places than one folder on one
laptop. One OpenTofu command involves the code, a plug-in for each outside system and the backend that
holds the state, and an error can come from any of them. This lab is practice in reading what OpenTofu
reports, finding which part is speaking, and fixing the cause without changing what the team's records
already hold.

**Where this lab fits.** This is the last lab of the module `auto-opentofu`, after `tofu-infra-test`. It
uses the same nodes as the `tofu-infra` series, with three tickets to work.

## Before you start

- `tofu-infra-shared-state`: the pg backend, its table and its advisory locks.
- `tofu-infra-test`: `tofu fmt`, `validate` and `tofu test` on `modules/service`.
- `auto-iac-tofu-state`: reading a plan, drift, and what the state records.
- You don't have to write database queries: the lab has ready-made ones for the state database.

## Scenario

Kestrel Water runs its production Domain Name System (DNS) names and inventory files from OpenTofu: `modules/service`, called by `/root/infra/live` on `ctl`, with the state in PostgreSQL (`tofu_prod` on `pg`). Yesterday evening the team worked on prod; this morning three tickets are waiting. Work them in order: each one can hide the next.

| Node | Role | Address (lab local area network, LAN) |
|---|---|---|
| `ctl` | the controller the nightly prod run uses: OpenTofu 1.13, `/root/infra` | `eth1` `192.168.0.10/24` |
| `ctl2` | Sam's controller: the same image, a copy of the code | `eth1` `192.168.0.11/24` |
| `pg` | PostgreSQL 16: `tofu_prod`, user `tofu_prod` | `eth1` `192.168.0.30/24` |
| `ns1` | BIND: `lab.example` | `eth1` `192.168.0.53/24` |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | the nightly run on `ctl` | "Every OpenTofu command against prod fails with an error about the state lock. It worked yesterday afternoon." |
| 2 | Priya, on the morning shift | "I re-cloned the code on `ctl` this morning. `tofu init` in `live/` fails, so I can't even plan." |
| 3 | the change reviewers | "Every prod plan wants to replace objects. Nobody changed the code for them, so we have stopped reading plans. That has to end." |

Each ticket's check tells you when it is fixed. A fix should leave prod's records as they are: read `ns1`'s update log (**DNS updates ns1 applied** in **Tests**) before and after.

## Concepts for this lab

### Read OpenTofu's message to the end

OpenTofu's errors say what failed, where, and often what it expected. The first line (`Error: Error acquiring the state lock`, `Error: Failed to query available provider packages`) is the class of problem; the lines under it name the workspace, the provider, the version or the attribute. Most of this lab is reading those lines and following them to the one place that explains them.

That habit pays off because several programs are involved in one command. OpenTofu reads the code, a separate plug-in talks to each outside system, and the backend holds the state. The first question is always which of them is speaking, and the message usually lets you tell.

### Who holds a pg backend lock

The pg backend locks a workspace with a PostgreSQL advisory lock: `pg_try_advisory_lock(<row id>)`, taken by one database session and held until that session unlocks or ends (`tofu-infra-shared-state`). Two views show the holder:

- `pg_locks`: one row per lock held, `locktype = advisory`, the key in `objid`, and the holding session's process id in `pid`.
- `pg_stat_activity`: one row per session, with its `pid`, user, client address, when it connected, its state, and its last query.

Joined on `pid` they give "key 1 is held by a session from 192.168.0.x since 18:05". **Who holds a state lock** and **Connections to the state database** in **Tests** run those queries on `pg`.

The lock error's `Lock Info` (`Who`, `Operation`, `Created`) doesn't help here: on the pg backend it repeats the details of your own failed run, not the holder's (OpenTofu source, pg `client.go`). The database is the only place that knows the holder.

`tofu force-unlock` exists for backends that store a lock as data. The pg backend's unlock runs `pg_advisory_unlock` in your own new session, and an advisory lock can only be released by the session that holds it (PostgreSQL documentation, Advisory Lock Functions).

So on pg, force-unlock can print that it unlocked while the lock stays exactly where it was. A session's locks go when the session goes: when the OpenTofu holding it ends, or when the session is ended on the server with `pg_terminate_backend(pid)` (PostgreSQL documentation, Server Signaling Functions). Ending something you didn't start deserves a look at what it was doing first.

The design explains the difference. PostgreSQL ties an advisory lock to the session that took it, and cleans it up when that session ends ([PostgreSQL 16: Advisory Locks](https://www.postgresql.org/docs/16/explicit-locking.html#ADVISORY-LOCKS)). A backend that stores its lock as data has no such cleaner, so a leftover lock has to be removed with a command. With a session lock, the cleaner is the server itself.

### Version constraints and the dependency lock file

Two files decide which provider version `tofu init` installs (OpenTofu documentation, Dependency Lock File):

| File | Written by | Says | Example |
|---|---|---|---|
| `required_providers` in the code | people | which versions are **allowed** | `version = "~> 3.6"`: 3.6 or any later 3.x |
| `.terraform.lock.hcl` | `tofu init` | which version **was chosen**, and its checksums | `version = "3.6.2"`, `hashes = ["h1:…", "zh:…"]` |

`tofu init` installs the version the lock file names, if it is allowed by the constraints, and checks the package against the lock file's hashes. It only chooses a different version when you ask it to. The lock file belongs in Git, so every machine installs the same build. On `ctl` there is no Internet: providers come only from the mirror in `/opt/pyite/tofu-mirror` (**Providers in this site's mirror** in **Tests**), and `TF_CLI_CONFIG_FILE` points OpenTofu at it.

Why two files, when one could hold the version? They record two different decisions. The constraint says what the authors believe will work, and changes rarely. The lock file says what was actually chosen, and the documentation wants it in version control so that a change of provider is discussed in review like a change of code ([OpenTofu: Dependency Lock File](https://opentofu.org/docs/language/files/dependency-lock/)). Its checksums work as trust on first use: they can't vouch for the first package, but they do catch a later one that differs under the same version number.

### When a plan replaces a resource

A plan marks the attribute that forces a replacement: `# forces replacement` beside it, and `-/+ destroy and then create replacement` above the resource. Some attributes can't be changed in place; for `local_file`, any change of `content` replaces the file. A plan that replaces the same thing every time, with no edit to the code, means some input to that attribute is different at every evaluation. The plan shows the old value and the new one, or `(known after apply)` when the new one isn't known yet: that difference points at where the value comes from.

## Part 1 — Ticket 1: nothing can get the state lock

### Where to look

Reproduce it and read the whole error. `ctl`'s checkout was re-cloned this morning (Ticket 2), so a plan there stops before it reaches the lock; `ctl2` has the same code, already initialized:

```bash on:ctl2
cd /root/infra/live
tofu plan -lock-timeout=10s
```

Then ask the database who holds the lock: run **Who holds a state lock** and **Connections to the state database** in **Tests**, or on `pg`:

```bash on:pg
pg-locks
```

- `-lock-timeout=10s`: wait ten seconds for the lock before giving up, so a lock that is just about to be released doesn't fool you.
- `pg-locks`: the advisory locks in each state database, with the holding session's user, client address and connection time.

Once you know which address holds it, look at that machine: what OpenTofu is running there, and since when (`ps -eo pid,lstart,args`).

```show
title: From a lock error to the session that holds it
text: Step through the method, on this lab's nodes.
simplifies: The queries are drawn as one request each; the holder is left as a question.
tables:
  "what you know":
    columns: [question, answer]
    rows:
      - [which lock, "?"]
      - [held by session, "?"]
      - [from client, "?"]
simulate:
  - caption: "Your plan on ctl2 calls pg_try_advisory_lock on prod's row. The answer is false, again and again, until -lock-timeout runs out."
    send:
      - {path: [ctl2, sw1, pg], label: "try lock", color: "#1c7ed6"}
      - {path: [pg, sw1, ctl2], label: "false", color: "#c92a2a", at: 1.2}
    tables: {"what you know": {set: [[which lock, "tofu_prod, workspace default"]]}}
  - caption: "On pg, pg_locks joined with pg_stat_activity names the session holding that key: its pid, user and client address."
    tables: {"what you know": {set: [[held by session, "pid from pg_locks"], [from client, "client_addr"]]}}
  - caption: "The client address is a lab node. On that node, ps shows which process opened the session, and what it is waiting for."
```

**Task 1.** Free prod's state lock the right way: find the session that holds it and what started it, and end it where it started, so nothing half-done is left behind. Check that `tofu plan` on `ctl2` gets past the lock.

**What the check confirms.** On `ctl2`, a plan with `-lock-timeout=5s` gets the lock.

## Part 2 — Ticket 2: init fails on a fresh checkout

### Where to look

```bash on:ctl
cd /root/infra/live
tofu init
cat .terraform.lock.hcl
grep -A4 required_providers versions.tf
```

Compare three things: what the code allows, what the lock file chose, and what is in this site's mirror (**Providers in this site's mirror** in **Tests**). The error names the provider; the lock file says which version of it `init` was told to install.

```show
title: How tofu init picks a provider version
text: Step through init's decision for one provider.
simplifies: The hash check and the second provider are left out.
simulate:
  - caption: "init reads required_providers in the code: the range of versions allowed."
  - caption: "It reads .terraform.lock.hcl: if a version is locked and the range allows it, that is the version to install, with no new choice."
  - caption: "It asks the only source this site has, the filesystem mirror on ctl, for exactly that version. Either the package is there and its hash matches, or init stops and says why."
```

**Task 2.** Make `tofu init` work on `ctl` again with a provider version this site has and the code allows, recorded so the next checkout gets the same, and without editing the lock file by hand.

**What the check confirms.** `tofu init` succeeds in `live/`, and the version in `.terraform.lock.hcl` for `hashicorp/dns` is the one installed in `.terraform/`.

## Part 3 — Ticket 3: the plan that never settles

### Where to look

Run two plans a minute apart and compare them:

```bash on:ctl
cd /root/infra/live
tofu plan
```

Find the line marked `# forces replacement` and the attribute it is on. Then read where that attribute's value is built: in the root module, or in `/root/infra/modules/service`. Ask of each input to it: is it the same every time the code is evaluated?

```show
title: A plan that never settles
text: Step through one plan, then the next.
simplifies: Only one of the replaced resources is drawn.
tables:
  "one resource":
    columns: [plan, in the state, in the code, result]
    rows: []
simulate:
  - caption: "Plan 1 evaluates the code. One attribute's new value differs from the state's, and that attribute can't change in place."
    tables: {"one resource": {set: [["1", "value A", "value B", replace]]}}
  - caption: "You apply. The state now holds value B."
    tables: {"one resource": {set: [["1", "value B", "value B", applied]]}}
  - caption: "Plan 2 evaluates the code again, and the same attribute comes out different again: replace, again."
    tables: {"one resource": {set: [["2", "value B", "value C", replace]]}}
```

**Task 3.** Make prod's plan show no changes, twice in a row, without hiding real changes from the reviewers: fix the cause in the code and apply once.

**What the check confirms.** Two `tofu plan -detailed-exitcode` runs in a row both exit 0 (no changes).

## Summary

- Read OpenTofu's message to the end. The first line gives the class of problem, and the lines under it name the workspace, the provider, the version or the attribute.
- Several programs work in one command: OpenTofu reads the code, a plug-in talks to each outside system, and the backend holds the state. Ask first which of them is speaking.
- With the pg backend, the database is the place that knows who holds a state lock.
- The version constraint in the code says which provider versions are allowed. The lock file says which one was chosen, with its checksums.
- A plan marks the attribute that forces a replacement, and shows its old and new values.
- You worked three tickets in order, followed each message to its cause, and confirmed each fix with its check.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Plug-in | a separate program that talks to one outside system for OpenTofu | Read OpenTofu's message to the end |
| Advisory lock | the PostgreSQL lock that the pg backend uses to lock a workspace | Who holds a pg backend lock |
| Lock Info | the part of a lock error that, on the pg backend, describes your own failed run | Who holds a pg backend lock |
| Version constraint | the range of provider versions the code allows, written by people | Version constraints and the dependency lock file |
| Dependency lock file | the record of the provider version that was chosen, and its checksums | Version constraints and the dependency lock file |
| Replacement | destroying a resource and creating a new one, when an attribute can't be changed in place | When a plan replaces a resource |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tofu-troubleshooting
```

## Security lens

- A state lock that nobody can explain is worth an incident note: the session's client address and connection time in `pg_stat_activity` say who and when, and PostgreSQL's connection log on `pg` keeps them after the session is gone.
- The lock file's hashes are what stops a different build of a provider, from a compromised mirror or a typo-squatted name, from being installed quietly. Review a change to `.terraform.lock.hcl` like a change to code.
- A plan that always shows changes trains people to approve without reading. That is how an unwanted change gets through: keep plans empty when nothing should change.

## Further consideration

1. The pg backend can't break a lock from outside the session. How would you make sure an apply that someone leaves waiting can't block prod for a whole night?
2. Should a team allow a range such as `~> 3.6` in `required_providers` at all, if the lock file pins the version anyway? What does each choice cost when a security fix for the provider comes out?
3. Whoever added the cause of the third ticket wanted something from it. Once you know what, how would you give it to them without a plan that never settles?

## Reference

- [PostgreSQL 16 documentation: Advisory Locks](https://www.postgresql.org/docs/16/explicit-locking.html#ADVISORY-LOCKS): held by a session, cleaned up when it ends (Concepts)
- [OpenTofu documentation: pg backend](https://opentofu.org/docs/language/settings/backends/pg/): advisory locks, `pg_locks`, no force-unlock (Concepts, Part 1)
- [OpenTofu source: internal/backend/remote-state/pg/client.go](https://github.com/opentofu/opentofu/blob/main/internal/backend/remote-state/pg/client.go): `pg_try_advisory_lock`, `pg_advisory_unlock` in the unlocking session (Concepts)
- [OpenTofu documentation: tofu force-unlock](https://opentofu.org/docs/cli/commands/force-unlock/) and [State locking](https://opentofu.org/docs/language/state/locking/) (Concepts)
- [PostgreSQL 16 documentation: Advisory Lock Functions](https://www.postgresql.org/docs/16/functions-admin.html#FUNCTIONS-ADVISORY-LOCKS) and [Server Signaling Functions](https://www.postgresql.org/docs/16/functions-admin.html#FUNCTIONS-ADMIN-SIGNAL): who can release a lock, `pg_terminate_backend` (Concepts, Part 1)
- [PostgreSQL 16 documentation: pg_locks](https://www.postgresql.org/docs/16/view-pg-locks.html) and [pg_stat_activity](https://www.postgresql.org/docs/16/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW) (Part 1)
- [OpenTofu documentation: Dependency Lock File](https://opentofu.org/docs/language/files/dependency-lock/) and [Version constraints](https://opentofu.org/docs/language/expressions/version-constraints/) (Concepts, Part 2)
- [OpenTofu documentation: tofu init](https://opentofu.org/docs/cli/commands/init/) and [Provider installation, filesystem mirror](https://opentofu.org/docs/cli/config/config-file/#provider-installation) (Part 2)
- [OpenTofu documentation: tofu plan](https://opentofu.org/docs/cli/commands/plan/): `-detailed-exitcode`, replacement in plan output (Concepts, Part 3)
- [hashicorp/local provider: local_file](https://registry.terraform.io/providers/hashicorp/local/latest/docs/resources/file): content changes replace the file (Concepts)
