# Shared state in PostgreSQL, with a lock

## Introduction

**Recap.** `tofu-primer` tells OpenTofu's story and why a team needs one shared state, and
`tofu-reading-state` opens that state: what a snapshot holds, how backends and locks came to Terraform,
and how the `pg` backend keeps a state in PostgreSQL.

**The problem this lab solves.** A state file on one machine is a record that only that machine can read.
The documentation says that in a team it is important for everyone to work with the same state, so that
operations apply to the same remote objects, and that "Remote state is the recommended solution to this
problem". A backend that supports it also takes a lock, so two people can't run OpenTofu on the state at
the same time ([Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/)).

**Where the pg backend came from.** Mars Hall proposed it for Terraform in October 2018, because he wanted
to run Terraform inside an app on Heroku, a hosting platform whose database add-on is PostgreSQL ([pull
request 19070](https://github.com/hashicorp/terraform/pull/19070)). `tofu-reading-state` has the rest of
that story.

**Where this lab fits.** This is the second step of the series `tofu-infra`, in the module
`auto-opentofu`. It takes the code from `tofu-infra-modules`, moves its state into PostgreSQL and shares it
with a colleague; `tofu-infra-environments` then gives staging a state of its own.

## Before you start

- `tofu-reading-state`: what the state records, backends, locks and migrating a state.
- `tofu-infra-modules`: `live/` calls `modules/service` for the portal and the meters.
- You don't need to know PostgreSQL, beyond the idea that a database holds tables made of rows.

## Scenario

The production state is a file, `/root/infra/live/terraform.tfstate`, on `ctl`. Sam works on the same services from `ctl2`, and from there OpenTofu can't see that file: Sam's plan would try to create every Domain Name System (DNS) record again. You move the state into PostgreSQL on `pg`, where both of you read and write it, and then the two of you apply at the same moment to see what the lock does.

| Node | Role | Address (lab local area network, LAN) |
|---|---|---|
| `ctl` | you: OpenTofu 1.13 | `eth1` `192.168.0.10/24` |
| `ctl2` | Sam: OpenTofu 1.13, no code yet | `eth1` `192.168.0.11/24` |
| `pg` | PostgreSQL 16: databases `tofu_prod` and `tofu_staging` | `eth1` `192.168.0.30/24`, port 5432 |
| `ns1` | BIND: `lab.example` | `eth1` `192.168.0.53/24` |

## Concepts for this lab

### A backend keeps the state somewhere shared

A **backend** is where OpenTofu reads and writes a root module's state. Without one, it is the `local` backend: a file in the working directory. A shared backend puts the state where every machine that runs the code can reach it, and adds a **lock**, so two runs can't write it at once (OpenTofu documentation, Backends). The backend is set in a `terraform` block, and `tofu init` connects to it.

A shared state changes who can hurt whom. With a file per person, the danger is that each file is missing the others' work. With one shared record, the danger is two writers at the same moment.

The lock answers the second problem, and its price is waiting: only one run at a time can work on a state, even when two changes have nothing to do with each other. Not every backend offers a lock; the documentation calls locking optional for a backend ([OpenTofu: State Storage and Locking](https://opentofu.org/docs/language/state/backends/)), so check for it before you choose one.

### The pg backend: one row per workspace

OpenTofu's `pg` backend keeps the state in PostgreSQL 10 or later. In the database you name, it creates a schema `terraform_remote_state` and a table `states` with three columns (OpenTofu documentation, pg backend):

| Column | Holds | Example |
|---|---|---|
| `id` | a serial number, also the key of the row's lock | `1` |
| `name` | the workspace name, unique; `default` when you use none | `default` |
| `data` | the whole state, the same JavaScript Object Notation (JSON) text as `terraform.tfstate` | `{"version": 4, "serial": 7, ...}` |

Each `tofu apply` that changes something writes the row again with a higher `serial`. Workspaces (`tofu-infra-environments`) are more rows in the same table.

### The connection string and the password

The backend's `conn_str` is a PostgreSQL connection Uniform Resource Identifier (URI): `postgres://tofu_prod@pg/tofu_prod?sslmode=disable` means user `tofu_prod`, host `pg`, database `tofu_prod`, no encryption. The password is not in it. OpenTofu's PostgreSQL client reads the standard settings of libpq, PostgreSQL's client library, and libpq looks up a password in `~/.pgpass`, one line per server, database and user (PostgreSQL documentation, The Password File):

```text
pg:5432:tofu_prod:tofu_prod:prod-state-lab-pw
```

Keeping the password apart from the address also means the two can travel differently. The address belongs in the code, where every colleague needs it. The password belongs to a person or a machine, and changing it shouldn't need a commit.

The backend documentation warns why this matters: values given in the `terraform` block or with `-backend-config` are copied into `.terraform/` and into saved plan files.

### Advisory locks

PostgreSQL has **advisory locks**: locks on a number that mean whatever the application decides, held by a database session until it releases them or disconnects (PostgreSQL documentation, Advisory Locks). The pg backend locks a workspace by its row's `id` with `pg_try_advisory_lock(id)`, which returns at once, true or false, and never waits (OpenTofu source, `pg/client.go`). Creating a new workspace takes a second lock, on a number made from the schema and table names.

A lock that lives in the session answers an old question: who cleans up after a crash? With a flag written into a table, a run that dies leaves the flag behind.

PostgreSQL's documentation names that as an advantage of advisory locks: the server cleans them up by itself when the session ends ([PostgreSQL: Advisory Locks](https://www.postgresql.org/docs/16/explicit-locking.html#ADVISORY-LOCKS)). The other side of the bargain is that a run which is alive but idle keeps the lock for as long as it stays connected.

So a lock is visible in the system view `pg_locks` as a row with `locktype = advisory`, the key in `objid`, and the process id (`pid`) of the session that holds it. Joined with `pg_stat_activity`, that gives the client's address and the user. **Who holds a state lock** in **Tests** (on `pg`) runs that query.

### What the second run does

A run that finds the lock taken stops with `Error acquiring the state lock`, unless it was given `-lock-timeout`. With `-lock-timeout=2m` it tries again and again, for up to two minutes, and goes on as soon as the lock is free. While it waits, it holds no lock itself, so `pg_locks` shows only the first run's row.

Stopping at once is the safe default. If OpenTofu can't get the lock it doesn't continue, because a second writer could corrupt the state ([OpenTofu: State Locking](https://opentofu.org/docs/language/state/locking/)). Waiting is a choice you make for a run: sensible when you know a colleague will finish soon, less so in a script where nobody is watching the clock.

## Part 1 — Moving the state into PostgreSQL

### The idea

Add the backend and run `tofu init` again. OpenTofu notices that the backend changed and that the old one holds a state, and offers to copy it across: the **migration**. The resources aren't touched; only where their record lives changes.

```show
title: tofu init -migrate-state, from a file to a row
text: "Live: the PostgreSQL traffic on pg's link. Run Task 1 and watch ctl's connection."
live:
  link: pg:eth1
  filter: tcp port 5432
simulate:
  - caption: "tofu init reads backend.tf: the backend changes from local to pg. It connects as tofu_prod, with the password from ~/.pgpass."
    send:
      - {path: [ctl, sw1, pg], label: "connect tofu_prod", color: "#1c7ed6"}
  - caption: "It creates the schema terraform_remote_state, the table states and its index, if they aren't there yet."
    send:
      - {path: [ctl, sw1, pg], label: "CREATE TABLE states", color: "#1c7ed6"}
  - caption: "It locks the new workspace, then writes the local state into it as the row named default."
    send:
      - {path: [ctl, sw1, pg], label: "INSERT default", color: "#e8590c"}
      - {path: [pg, sw1, ctl], label: "INSERT 0 1", color: "#2b8a3e", at: 1.2}
  - caption: "From now on plan and apply read and write that row; the local file is no longer used."
```

```show
title: The state moves from a file into a row
text: "What Task 1 changed, read before and after tofu init -migrate-state: PostgreSQL's states table on pg, and the state files on ctl."
simplifies: "pg-states' columns are cut to id, name, serial, resources and bytes; ctl's files are the three that matter, with ls's sizes."
scene: {type: table, from: "tofu-infra-shared-state, pg-states and ls on ctl, OpenTofu 1.13.12, Dec 21 run"}
tables:
  "tofu_prod: terraform_remote_state.states":
    columns: [id, name, serial, resources, bytes]
    rows: []
  "ctl: /root/infra/live":
    columns: [file, what it holds]
    rows:
      - [terraform.tfstate, "the state: 6 objects"]
simulate:
  - caption: "Before Task 1, pg-states finds no states table in tofu_prod at all: the state is still a file on ctl, which only ctl can read."
  - caption: "tofu init -migrate-state connects as tofu_prod, creates the schema and the table, and copies the state in as one row, named default (no workspace). Six objects, as before; the serial starts again at 1."
    tables:
      "tofu_prod: terraform_remote_state.states": {set: [["1", default, "1", "6", "3903"]]}
    mark: {"tofu_prod: terraform_remote_state.states": {"1": ok}}
  - caption: "On ctl the old file is now empty (0 bytes) and a backup keeps the last local copy, every attribute in it. .terraform/terraform.tfstate only records the backend: type pg and its conn_str, no password."
    tables:
      "ctl: /root/infra/live":
        set:
          - [terraform.tfstate, "0 bytes: no longer used"]
          - [terraform.tfstate.backup, "5827 bytes: the old state"]
          - [.terraform/terraform.tfstate, "the backend: type pg"]
    mark: {"ctl: /root/infra/live": {terraform.tfstate.backup: warn}}
```

**Predict.** After the migration, what is left of `terraform.tfstate` on `ctl`, and what will `tofu state list` show?

**Task 1.** Add `backend.tf` to `live/` and migrate:

```bash on:ctl
cd /root/infra/live
cat > backend.tf <<'TF'
# Keep the state in PostgreSQL on pg, database tofu_prod (OpenTofu's pg backend). The user name is in the
# connection string; the password comes from ~/.pgpass, never from this file.
terraform {
  backend "pg" {
    conn_str = "postgres://tofu_prod@pg/tofu_prod?sslmode=disable"
  }
}
TF
cat ~/.pgpass
tofu init -migrate-state
tofu state list
```

- A second `terraform` block in another file is allowed; OpenTofu merges them.
- `tofu init -migrate-state`: reconnect to the new backend and copy the existing state into it. It asks before copying: answer `yes` (in a script, `-force-copy` answers for you).
- `sslmode=disable`: this lab's PostgreSQL has no certificate. A real one should require Transport Layer Security (TLS) (Security lens).

Then run **State rows in PostgreSQL** in **Tests**.

### What happened

```text
Successfully configured the backend "pg"! OpenTofu will automatically
use this backend unless the backend configuration changes.
```

```text
== tofu_prod
 id |  name   | serial | resources | bytes
----+---------+--------+-----------+-------
  1 | default |      1 |         6 |  3903
```

The Predict: `tofu state list` shows the same six objects, now read from PostgreSQL, and nothing was sent to `ns1`. The row's `serial` started again at 1 (the local file was at 3); the six objects came across unchanged. The state's `lineage` is the identity it was given when it was first created.

On `ctl`, `terraform.tfstate` is now an empty file, and `terraform.tfstate.backup` still holds the last local state, with every attribute in it: delete it once you trust the new backend. `.terraform/terraform.tfstate` records the backend (type `pg` and its `conn_str`); that file is the working directory's settings, not the infrastructure's state.

```quiz
question: "Why is the password in ~/.pgpass and not in conn_str?"
choices:
  - text: "backend.tf is code that goes into Git, and the backend's settings are copied into .terraform/ and into saved plans"
    correct: true
    why: "The pg backend documentation says so; libpq's password file keeps the secret on the machine, readable only by its owner."
  - text: "OpenTofu refuses a password in conn_str"
    why: "It accepts one; the risk is where the string ends up, not whether it works."
  - text: "PostgreSQL only checks passwords from ~/.pgpass"
    why: "The server checks the password however the client sends it; ~/.pgpass is only where the client finds it."
```

## Part 2 — Sam works from the same state

### The idea

Sam needs the code, not the state. In a team the code comes from Git (`gitops-repo-push`); here Sam copies it from `ctl` over Secure Shell (SSH), leaving out `.terraform/` and any local state. When Sam runs `tofu init`, `backend.tf` points `ctl2` at the same row.

```show
title: Sam's first init and plan
text: "Live: PostgreSQL on ctl2's link. Run Task 2 and watch ctl2 read the state row."
live:
  link: ctl2:eth1
  filter: tcp port 5432
simulate:
  - caption: "rsync copies live/ and modules/ from ctl over SSH: code only."
    send:
      - {path: [ctl, sw1, ctl2], label: "*.tf files", color: "#e8590c"}
  - caption: "tofu init on ctl2 reads backend.tf and connects to tofu_prod as tofu_prod, with the password from ctl2's own ~/.pgpass."
    send:
      - {path: [ctl2, sw1, pg], label: "connect tofu_prod", color: "#1c7ed6"}
  - caption: "tofu plan locks row default, reads its data column, refreshes each object, and unlocks."
    send:
      - {path: [ctl2, sw1, pg], label: "SELECT data … default", color: "#1c7ed6"}
      - {path: [pg, sw1, ctl2], label: "state, serial 1", color: "#2b8a3e", at: 1.2}
      - {path: [ctl2, sw1, ns1], label: "query portal, meters", color: "#1c7ed6", at: 2.2}
```

**Predict.** If the state had stayed in a file on `ctl`, what would Sam's first `tofu plan` propose?

**Task 2.** On `ctl2`, copy the code and plan:

```bash on:ctl2
rsync -a --exclude .terraform --exclude 'terraform.tfstate*' ctl:/root/infra/live ctl:/root/infra/modules /root/infra/
cd /root/infra/live
tofu init
tofu state list
tofu plan
```

| Option | Meaning |
|---|---|
| `rsync -a` | copy whole directories, keeping times and permissions |
| `--exclude .terraform` | not `ctl`'s working directory: Sam's `tofu init` makes its own |
| `--exclude 'terraform.tfstate*'` | no old local state files |

### What happened

```text
module.meters.dns_a_record_set.this
module.meters.dns_cname_record.alias["readings"]
module.meters.local_file.inventory
module.portal.dns_a_record_set.this
module.portal.dns_cname_record.alias["www"]
module.portal.local_file.inventory
...
  # module.meters.local_file.inventory has been deleted
  # module.portal.local_file.inventory has been deleted
  # module.meters.local_file.inventory will be created
  # module.portal.local_file.inventory will be created
Plan: 2 to add, 0 to change, 0 to destroy.
```

`ctl2` reads the same six objects from row `default`, and the DNS records match: nothing to do for them. The Predict: with the state only on `ctl`, Sam's plan would have been `6 to add`, as if nothing existed.

The two inventory files are a different story. `local_file` manages a file on the machine that runs OpenTofu; on `ctl2` there is none, so the refresh finds them "deleted" and the plan would write them there. Shared state doesn't make a local file shared: a team keeps such output somewhere every runner reaches, or out of OpenTofu. Don't apply this plan; Part 3 uses it.

```quiz
question: "Sam's ctl2 has its own .terraform directory. What is in it, and is it shared?"
choices:
  - text: "The providers and the backend settings for ctl2's working copy; it is per machine and never shared"
    correct: true
    why: "tofu init builds it on each machine; the shared part is only the row in PostgreSQL."
  - text: "A copy of the state, kept in sync with PostgreSQL"
    why: "With a remote backend OpenTofu reads the state from the backend at each run; it keeps no local copy."
  - text: "Nothing yet: it is filled at the first apply"
    why: "tofu init fills it: the providers from the mirror and the backend configuration."
```

## Part 3 — Two applies at once

### The idea

Sam starts an apply, one that would rewrite the meters' inventory file on `ctl2`, and sits at `Enter a value:` reading the plan. OpenTofu took the lock before it planned, and holds it until Sam answers, so the plan Sam reads is the one that would be applied. You start your own apply meanwhile.

```show
title: Two applies, one lock
text: "PostgreSQL's own log of the two runs, with every statement logged: Sam's apply on ctl2 waits at its prompt for a minute while your runs on ctl ask for the same lock."
simplifies: "log_statement = all was switched on for this run only. Each arrow is one statement from the log, at the time it logged; the second key each try also locks and frees at once (for new workspaces) is left out, and so are the replies, except where OpenTofu printed one."
scene:
  - type: ladder
    parties: [{sam: "ctl2: Sam's apply"}, {pg: "pg: PostgreSQL"}, {you: "ctl: your runs"}]
    from: "tofu-infra-shared-state, pg's log (log_statement = all), OpenTofu 1.13.12, Dec 21 run"
  - {type: table}
tables:
  "pg-locks":
    columns: [pid, user, client, key, granted, state]
    rows: []
simulate:
  - caption: "Sam's apply connects as tofu_prod and asks for advisory lock 1, the id of row default. It gets it, and keeps its session open while Sam reads the plan."
    send:
      - {from: sam, to: pg, label: "pg_try_advisory_lock(1)", time: "05:30:31.034"}
    tables: {"pg-locks": {set: [["137", tofu_prod, 192.168.0.11, "1", t, idle]]}}
    mark: {"pg-locks": {"137": warn}}
  - caption: "A plain tofu plan on ctl asks for the same key and is refused. It stops at once (in 0.09 s) with Error acquiring the state lock, and holds nothing."
    send:
      - {from: you, to: pg, label: "pg_try_advisory_lock(1)", time: "05:30:43.678"}
      - {from: pg, to: you, label: "Workspace is already locked: default", color: "#c92a2a"}
  - caption: "Your apply with -lock-timeout=2m asks again and again, each wait twice as long as the one before: 1, 2, 4, 8 and 16 seconds. Between tries it holds no lock, so pg-locks shows only Sam."
    send:
      - {from: you, to: pg, label: "try 1", time: "05:30:46.118"}
      - {from: you, to: pg, label: "try 2", time: "05:30:47.127"}
      - {from: you, to: pg, label: "try 3", time: "05:30:49.137"}
      - {from: you, to: pg, label: "try 4", time: "05:30:53.147"}
      - {from: you, to: pg, label: "try 5", time: "05:31:01.164"}
      - {from: you, to: pg, label: "try 6", time: "05:31:17.197"}
  - caption: "Sam's minute is up: the prompt closes without yes, the apply is canceled, and Sam's session frees the key and disconnects."
    send:
      - {from: sam, to: pg, label: "pg_advisory_unlock(1)", time: "05:31:31.001"}
    tables: {"pg-locks": {del: ["137"]}}
  - caption: "Your next try gets the lock. Your apply reads the state as Sam left it, adds the status alias, writes the new state and frees the key: 50 seconds after it started."
    send:
      - {from: you, to: pg, label: "pg_try_advisory_lock(1)", time: "05:31:33.220", color: "#2b8a3e"}
      - {from: you, to: pg, label: "INSERT INTO states (name, data)", time: "05:31:33.487"}
      - {from: you, to: pg, label: "pg_advisory_unlock(1)", time: "05:31:33.491"}
```

**Predict.** What would your apply have done without `-lock-timeout`?

**Task 3.** Add the alias `status` to the portal. In **Tests**, run **Sam reads an apply's plan for 60 s (holds the lock)**; while it runs, apply on `ctl`:

```bash on:ctl
cd /root/infra/live
sed -i 's/  aliases   = \["www"\]/  aliases   = ["www", "status"]/' main.tf
grep -A5 'module "portal"' main.tf
tofu apply -lock-timeout=2m
```

While your apply waits, run **Who holds a state lock** in **Tests**.

- `sed -i 's/…/…/'`: edits `main.tf` in place, changing the portal's alias list.
- `-lock-timeout=2m`: wait up to two minutes for the lock instead of failing at once.

### What happened

```text
== tofu_prod
 pid |   user    |    client    | key | granted | state | connected
-----+-----------+--------------+-----+---------+-------+-----------
 475 | tofu_prod | 192.168.0.11 |   1 | t       | idle  | 04:37:26
```

```text
Acquiring state lock. This may take a few moments...
  # module.portal.dns_cname_record.alias["status"] will be created
Plan: 1 to add, 0 to change, 0 to destroy.
module.portal.dns_cname_record.alias["status"]: Creation complete after 0s [id=status.lab.example.]
Apply complete! Resources: 1 added, 0 changed, 0 destroyed.
```

Your apply printed `Acquiring state lock` and stopped there until Sam's minute was up (in the run above it took 63 seconds in all); then it planned `1 to add` (`module.portal.dns_cname_record.alias["status"]`) and applied it.

`pg_locks` showed one lock, Sam's session from `192.168.0.11`, and no row for you: waiting is your client retrying, not a queue in the database.

The Predict: without `-lock-timeout`, your apply would have stopped at once with `Error acquiring the state lock` and `Workspace is already locked: default`, and changed nothing. Either way the two runs never wrote the state at the same time, which is what the lock is for: the state is one JSON document, and the second writer would have overwritten the first one's changes.

```quiz
question: "Sam's session in pg_locks shows state idle. Why does an idle session still hold the lock?"
choices:
  - text: "An advisory lock belongs to the session, not to a running query; it lasts until the session unlocks or disconnects"
    correct: true
    why: "Sam's OpenTofu took the lock, then sat at the prompt with its connection open and no query running."
  - text: "PostgreSQL releases idle locks after a timeout, it just hasn't yet"
    why: "There is no such timeout for advisory locks; only ending the session releases them."
  - text: "The lock belongs to the state row, so it lasts as long as the row exists"
    why: "The row's id is only the lock's key; the lock itself is held by a session."
```

## Summary

- A backend is where OpenTofu reads and writes the state. A shared one lets every machine that runs the code work from the same record.
- The pg backend stores the whole state as one row per workspace, in a table it creates in the database you name.
- You migrated the state from a file to a row. The six objects stayed as they were, and nothing was sent to the name server.
- The connection string sits in the code, and the password in a file on each machine. Values in the backend block are copied into the working directory and into saved plans.
- Your colleague's machine read the same six objects after its own init. A file written on one machine's disk is not shared, even when the state is.
- The backend takes an advisory lock that belongs to a database session. An idle session that stays connected keeps it.
- You ran two applies at once. The second waited for the lock because it was given a timeout, and without one it would have stopped at once and changed nothing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Backend | where OpenTofu reads and writes a root module's state | A backend keeps the state somewhere shared |
| Local backend | the default: a state file in the working directory | A backend keeps the state somewhere shared |
| State lock | stops two runs from writing the state at once | A backend keeps the state somewhere shared |
| Connection string | names the user, host and database of the backend | The connection string and the password |
| Password file | where the PostgreSQL client library looks up a password, one line per server, database and user | The connection string and the password |
| Advisory lock | a PostgreSQL lock on a number whose meaning the application decides, held by a session | Advisory locks |
| Lock timeout | how long a run keeps trying for the lock before it gives up | What the second run does |
| Migration | copying the existing state from the old backend to the new one | Part 1 — Moving the state into PostgreSQL |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tofu-infra-shared-state
```

## Security lens

- The state holds every attribute of every object: here names and addresses, elsewhere passwords and keys. Whoever can read the `states` table can read them; give the role only its own database, as `pg_hba.conf` does here.
- `sslmode=disable` sends the state and the password in the clear across the LAN. In production use `sslmode=verify-full` with a certificate the client checks; a capture of this lab's link shows why.
- `pg-locks` and PostgreSQL's connection log (`log_connections = on` on `pg`) say who held the state and when: an audit trail a file on a laptop never gives you.

## Further consideration

1. The pg backend can't break a lock for you (`tofu-troubleshooting`). Is that safer or more dangerous than a backend whose locks can be forced open?
2. Your apply waited a minute for Sam. In a pipeline that runs every hour, what lock timeout would you choose, and what should happen when it runs out?

## Reference

- [OpenTofu documentation: Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/): everyone in a team working with the same state, "Remote state is the recommended solution to this problem", remote locking (Introduction)
- Mars Hall, ["Postgres backend"](https://github.com/hashicorp/terraform/pull/19070), hashicorp/terraform pull request 19070, opened October 2018: the pg backend's motivation (Introduction)
- [OpenTofu documentation: State Storage and Locking](https://opentofu.org/docs/language/state/backends/): locking is optional for a backend (Concepts)
- [OpenTofu documentation: pg backend](https://opentofu.org/docs/language/settings/backends/pg/): the table, workspaces, advisory locks, `conn_str`, libpq variables, the warning about `-backend-config` (Concepts, Part 1)
- [OpenTofu source: internal/backend/remote-state/pg/client.go](https://github.com/opentofu/opentofu/blob/main/internal/backend/remote-state/pg/client.go): `pg_try_advisory_lock` on the row's id, the error messages (Concepts, Part 3)
- [OpenTofu documentation: Backends](https://opentofu.org/docs/language/settings/backends/configuration/) and [State locking](https://opentofu.org/docs/language/state/locking/) (Concepts)
- [OpenTofu documentation: tofu init](https://opentofu.org/docs/cli/commands/init/): `-migrate-state` (Part 1)
- [OpenTofu documentation: tofu apply](https://opentofu.org/docs/cli/commands/apply/): `-lock-timeout` (Part 3)
- [PostgreSQL 16 documentation: Advisory Locks](https://www.postgresql.org/docs/16/explicit-locking.html#ADVISORY-LOCKS) and [Advisory Lock Functions](https://www.postgresql.org/docs/16/functions-admin.html#FUNCTIONS-ADVISORY-LOCKS): session-level locks, `pg_try_advisory_lock` (Concepts, Part 3)
- [PostgreSQL 16 documentation: pg_locks](https://www.postgresql.org/docs/16/view-pg-locks.html) and [pg_stat_activity](https://www.postgresql.org/docs/16/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW) (Part 3)
- [PostgreSQL 16 documentation: The Password File](https://www.postgresql.org/docs/16/libpq-pgpass.html) and [Connection URIs](https://www.postgresql.org/docs/16/libpq-connect.html#LIBPQ-CONNSTRING-URIS) (Concepts)
- [PostgreSQL 16 documentation: pg_hba.conf](https://www.postgresql.org/docs/16/auth-pg-hba-conf.html) (Security lens)
