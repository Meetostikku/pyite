# Inside the state: backends, locks and drift

## Introduction

**Recap.** `tofu-primer` tells how OpenTofu began as a fork of Terraform, and why a team needs its state
in one shared place, a backend, with a lock so that two runs can't write it at once. This reading opens
that shared record and looks at each part in turn.

**What this reading is about.** OpenTofu's state ties each resource in the code to one real object, and
the documentation calls that mapping the primary purpose of state ([OpenTofu:
State](https://opentofu.org/docs/language/state/)). Everything OpenTofu plans starts from it, so a
state that is lost, overwritten or out of date is a plan that is wrong. This reading covers what a state
snapshot holds, where a backend keeps it, how the lock works, how drift shows up and why the state is a
secret.

**Where backends and locks came from.** Terraform, the tool OpenTofu was forked from, brought both in one
release. The pull request that started state locking was opened in January 2017 ([pull request
11187](https://github.com/hashicorp/terraform/pull/11187)). Terraform 0.9.0, released on 15 March 2017,
shipped it, together with remote backends. At first locking worked with the local file, Amazon Simple
Storage Service (S3, with DynamoDB holding the lock) and Consul ([Terraform changelog,
0.9.0](https://github.com/hashicorp/terraform/blob/v0.9.0/CHANGELOG.md)). The PostgreSQL backend that the
labs use came later; its story is in the section on backends.

**Where this lesson fits.** This is the second lesson of the module `auto-opentofu`, after `tofu-primer`.
It has nothing to run: the series that follows, from `tofu-infra-modules` on, puts a PostgreSQL database in
your lab, and `tofu-infra-shared-state` moves a state into it.

## Before you start

This reading goes deeper into one idea from `tofu-primer`: the state as the team's shared record. It
assumes the primer's picture (one backend, a lock, workspaces) and `auto-iac-tofu-state`'s three views of
an object (code, state, reality). NetBox, which some examples mention, is the team's record of how the network
should be. The records in the examples are Domain Name System (DNS) records. You don't need to know PostgreSQL, beyond the idea that a database holds tables made of rows.

Nothing here runs; `tofu-infra-shared-state` puts a PostgreSQL database
in your lab and you do each step there.

## The big picture

A bank keeps one ledger per account. Every teller writes in the same ledger, every page is numbered, and
only one teller holds the pen at a time. A page torn out and replaced with a page from another account's
ledger would be caught, because the pages carry the account's number.

OpenTofu's state works the same way.
The ledger is the state; the backend is the cabinet it is kept in; the page number is the **serial**, the
account number is the **lineage**, and the pen is the **lock**.

This lesson opens the cabinet: what the
state holds, how the `pg` backend keeps it in PostgreSQL, what a lock error tells you and when to break a
lock, how to move a state into a backend without losing it, how drift shows up, and why the state is a
secret.

```show
title: "The ledger, and what each part is in OpenTofu"
text: "The bank's ledger from the story, set against the state's own fields from a PYITE trial."
simplifies: "Values from one small trial state and the labs' pg backend; the lock is drawn as a key number."
scene: {type: table, from: "PYITE trial state (OpenTofu 1.13.12) and tofu-infra-shared-state's states table"}
tables:
  ledger:
    columns: [the bank, OpenTofu, an example]
    rows:
      - [the ledger, the state, "one JSON document"]
      - [the cabinet, the backend, "pg: a row in states"]
      - [the page number, serial, "1"]
      - [the account number, lineage, "59f9613d-1c97-…"]
      - [the pen, the lock, "advisory lock on id 1"]
simulate:
  - caption: "The ledger is the state: one JSON document listing every object OpenTofu manages. The cabinet it lives in is the backend; in the labs, a row of a PostgreSQL table."
    mark: {ledger: {the ledger: info, the cabinet: info}}
  - caption: "serial numbers the pages: every write that changes the state adds one, so an older copy can't silently replace a newer one."
    mark: {ledger: {the page number: ok}}
  - caption: "lineage is set once, when a new blank state is made. A snapshot from another configuration has a different one and is refused."
    mark: {ledger: {the account number: ok}}
  - caption: "Only one run holds the pen: the pg backend takes a PostgreSQL advisory lock keyed on the row's id while it works."
    mark: {ledger: {the pen: warn}}
```

```mermaid
flowchart TD
  C["code<br/>(.tf files)"] --> P["tofu plan"]
  S["state<br/>(in the backend)"] --> P
  R["reality<br/>(DNS, NetBox, files)"] -- refresh --> P
  P --> A["tofu apply"]
  A -- "writes, under the lock" --> S
  A --> R
```

## Concepts for this lesson

- **State snapshot.** The whole state at one moment: one JavaScript Object Notation (JSON) document that a backend stores and hands
  back.
- **Serial.** A number in the snapshot that goes up every time the state is written.
- **Lineage.** A random string set once, when a state is first created, and never changed after.
- **Backend.** Where OpenTofu keeps the snapshot: `local` (a file) or a shared store such as `pg`.
- **Advisory lock.** A PostgreSQL lock with a number that only the application gives meaning to; it ends
  when the database session that took it ends.
- **Refresh.** The first part of every plan: OpenTofu asks each provider for the current values of every
  object the state holds.
- **Drift.** A difference between the state (what OpenTofu last saw) and reality (what is there now),
  caused by a change outside OpenTofu.

## What a state snapshot holds

A state snapshot is a JSON document. Here is one from a PYITE trial, with one file managed by the
`hashicorp/local` provider, cut down to the parts that matter:

```json
{
  "version": 4,
  "terraform_version": "1.13.12",
  "serial": 1,
  "lineage": "59f9613d-1c97-21c1-af4a-c6ae21d6399d",
  "outputs": {
    "r1_file": {
      "value": "./out/r1.conf",
      "type": "string"
    }
  },
  "resources": [
    {
      "mode": "managed",
      "type": "local_file",
      "name": "r1",
      "provider": "provider[\"registry.opentofu.org/hashicorp/local\"]",
      "instances": [
        {
          "schema_version": 0,
          "attributes": {
            "content": "hostname r1\n",
            "directory_permission": "0777",
            "file_permission": "0777",
            "filename": "./out/r1.conf",
            "id": "36e6269df79af3c85df5e0e6d563236fded5b20b",
            ...
          },
          ...
        }
      ]
    }
  ]
}
```

- `version` is the format of the snapshot itself. `terraform_version`, despite its name, is "the version
  of OpenTofu that wrote this state file".
- `serial` counts writes. OpenTofu's source describes it as "incremented on any operation that modifies
  the State file" and "used to detect potentially conflicting updates".
- `lineage` is set "when a new, blank state file is created and then never updated". Two snapshots with
  the same lineage are two moments of one state; two with different lineages are two unrelated states.
- `outputs` are the root module's output values.
- `resources` list every resource OpenTofu manages: its `mode` (`managed`, or `data` for a data source),
  `type`, `name`, the `provider` that owns it (its full address), and, for a resource in a module, a
  `module` field such as `module.r1`.
- `instances` hold one entry per instance (one, or one per `for_each` key), and in it `attributes`: every
  value the provider reported, including the `id` the provider uses to find the object again.

Why carry a serial and a lineage at all? They let a backend catch two mistakes that look the same from
outside, because in both somebody hands it a perfectly well-formed state file. A different lineage means the
file very likely describes something else entirely. A lower serial means the backend has recorded changes
that this file has never heard of. The documentation gives those two reasons for refusing such a write
([State Storage and Locking](https://opentofu.org/docs/language/state/backends/)). Neither number says
anything about whether the contents are right; they only protect the order of the pages.

That last point is the one people forget. The attributes are everything the provider knows about the
object, not just what you wrote. For a database that can include its initial password; for a NetBox
token resource, the token. The state is a copy of all of it.

```show
title: The ledger's page numbers
text: "One state in the pg backend, read with tofu state pull after two applies, then two pushes it refuses: another project's state, and an older snapshot of its own."
simplifies: "The snapshot is cut to its lineage, serial and number of resources with jq, and the table shortens the lineage; each project manages one or two local files."
scene:
  - {type: terminal, host: "root@ctl: /root/trial/ledger", prompt: "#", from: "throwaway on tofu-infra-modules' ctl and pg, OpenTofu 1.13.12, Dec 21"}
  - {type: table}
tables:
  "the snapshot in the backend":
    columns: [field, value]
    rows:
      - [lineage, "(no state yet)"]
      - [serial, "(no state yet)"]
      - [resources, "0"]
simulate:
  - caption: "The first apply creates the state. OpenTofu gives it a new lineage, its identity for good, and serial 1."
    run:
      cmd: "tofu apply -auto-approve; tofu state pull | jq -c '{lineage,serial,resources:(.resources|length)}'"
      out: '{"lineage":"71a6cd36-8972-765c-487d-3a1c1a15665f","serial":1,"resources":1}'
      hl: {"71a6cd36-8972-765c-487d-3a1c1a15665f": info}
    tables: {"the snapshot in the backend": {set: [[lineage, "71a6cd36-…-3a1c1a15665f"], [serial, "1"], [resources, "1"]]}}
  - caption: "A second apply adds a resource. Same lineage, one page later: serial 2."
    run:
      cmd: "tofu apply -auto-approve; tofu state pull | jq -c '{lineage,serial,resources:(.resources|length)}'"
      out: '{"lineage":"71a6cd36-8972-765c-487d-3a1c1a15665f","serial":2,"resources":2}'
      hl: {"\"serial\":2": ok}
    tables: {"the snapshot in the backend": {set: [[serial, "2"], [resources, "2"]]}}
  - caption: "Someone pushes another project's state file, lineage e81cdf8b…. It isn't an older page of this ledger but another ledger, and the push is refused."
    run:
      cmd: tofu state push ../other/terraform.tfstate
      out: |
        Error: Failed to write the imported state

        cannot import state with lineage "e81cdf8b-2392-5c39-1316-ce5468f2d4da" over
        unrelated state with lineage "71a6cd36-8972-765c-487d-3a1c1a15665f"
      hl: {"unrelated state": bad}
  - caption: "A snapshot of this project saved after the first apply has the right lineage but serial 1. The backend already has page 2, which the file doesn't know about: refused too. Only -force skips these checks."
    run:
      cmd: tofu state push ../ledger-serial1.tfstate
      out: |
        Error: Failed to write the imported state

        cannot import state with serial 1 over newer state with serial 2
      hl: {"over newer state with serial 2": bad}
  - caption: "After both refusals the backend still holds page 2 of the same ledger."
    run:
      cmd: "tofu state pull | jq -c '{lineage, serial, resources: (.resources|length)}'"
      out: '{"lineage":"71a6cd36-8972-765c-487d-3a1c1a15665f","serial":2,"resources":2}'
    mark: {"the snapshot in the backend": {serial: ok}}
```

```quiz
question: "Two snapshot files have the same lineage. One has serial 3, the other serial 5. What are they?"
choices:
  - text: "Two moments of one state; the serial 5 file was written after two more operations changed it"
    correct: true
    why: "lineage is set once, when a new blank state is created, and serial goes up on every operation that modifies the state."
  - text: "Two unrelated states that happen to share a project folder"
    why: "Unrelated states have different lineages. OpenTofu refused to push another project's state for exactly that reason: unrelated state."
  - text: "Copies of the same contents, since a matching lineage means a matching snapshot"
    why: "Lineage names the state, not its contents. A different serial means writes happened in between, and OpenTofu refuses to push the older one over the newer."
```

## Where the state lives: backends

Picture two engineers who both run `apply` against the same shared state at the same moment. Each reads
the same snapshot, each adds its own new object, and each writes the snapshot back. Whoever writes last
wins, and the other's object is no longer in the record, though it still exists in the real world.

Terraform, the tool OpenTofu was forked from, added its answer in version 0.9.0. The pull request that
started it gives the purpose in one line: any command that works on the
state can use a lock to **prevent concurrent modification**. The same release brought a second
change: **remote backends**, a successor to its older "remote
state" setup, configured in files and set up by `init`.

Locking was automatic where the backend supported it. In OpenTofu, too, the lock is something the backend
provides, which is why this section and the next one belong together. The Introduction has the dates and
the first backends.

```show
title: The release that added state locking
text: "Terraform 0.9.0's state changes, and the reason the pull request gave (Terraform CHANGELOG 0.9.0; pull request 11187)."
simplifies: "Two runs and one shared state; three of the release's features, its many provider changes and the older remote-state commands are left out."
stage:
  nodes:
    a: {at: [40, 40], kind: host, label: engineer A}
    b: {at: [40, 240], kind: host, label: engineer B}
    state: {at: [300, 140], kind: server, label: shared state}
  links:
    - a-state
    - b-state
tables:
  "Terraform 0.9.0":
    columns: [change, what it did]
    rows: []
simulate:
  - caption: "The risk: two runs read the same snapshot and both write it back. The last write wins, and the other run's objects drop out of the record."
    send:
      - {from: state, to: a, label: snapshot}
      - {from: state, to: b, label: snapshot}
      - {from: a, to: state, label: write, at: 0.9}
      - {from: b, to: state, label: write (last), at: 1.5, color: "#c92a2a"}
    ports: {state:a: {text: A's object lost, tone: bad}}
    tables: {"Terraform 0.9.0": {set: [[before, "no automatic lock"]]}}
  - caption: "January 2017, pull request 11187: a lock interface, so any command that works on the state can prevent concurrent modification."
    send: [{from: a, to: state, label: Lock / Unlock}]
    ports: {state:a: null}
    tables: {"Terraform 0.9.0": {set: [[the reason, prevent concurrent writes]]}}
  - caption: "15 March 2017, 0.9.0: remote backends replace the older remote state, configured in files and set up with init (Terraform CHANGELOG 0.9.0)."
    send: [{from: a, to: state, label: init}]
    ports: {state:a: {text: remote backend, tone: info}}
    tables: {"Terraform 0.9.0": {set: [[remote backends, "configured in files, init"]]}}
  - caption: "The same release: state is locked automatically where the backend supports it, at first local, S3 with DynamoDB, and Consul. A second run can't modify it at the same time. OpenTofu's pg backend, below, does the same."
    send:
      - {from: a, to: state, label: lock + write, color: "#2b8a3e"}
      - {from: b, to: state, label: lock, at: 0.6, color: "#c92a2a", drop: state locked}
    ports: {state:a: {text: locked by A, tone: warn}}
    tables: {"Terraform 0.9.0": {set: [[state locking, automatic per backend]]}}
```

Terraform 0.9.0 also changed something you no longer notice: it stopped keeping a local cached copy of
remote state. OpenTofu still works that way, and its documentation calls it a major benefit, since secrets in the
state then never reach your disk.

There is one deliberate exception. If the write to the backend fails at
the end of an apply, OpenTofu saves the state in a local file, because losing the record of what it just
made would be worse. You then have to push that file yourself once the backend is back ([State Storage and
Locking](https://opentofu.org/docs/language/state/backends/)).

With no `backend` block, OpenTofu uses the **local** backend: a file, `terraform.tfstate`, next to the
code, locked with the operating system's file locks while a run uses it. Workspaces other than `default`
go in a folder called `terraform.tfstate.d`. The documentation notes that local state is "stored in
plain-text JSON files". Fine for one person; useless for a team (`tofu-primer`).

A **remote backend** keeps the snapshot somewhere shared. OpenTofu then holds the state in memory while it
works and doesn't write it to your disk. The labs use the `pg` backend, which "Stores the state in a
Postgres database version 10 or newer" and supports locking. It needs four things:

1. **A database that already exists.** The backend doesn't create one; the documentation's example makes
   it with `createdb tofu_backend`, one of PostgreSQL's client tools. The lab's database is ready.
2. **A `backend` block** in the `terraform` block. One per configuration, and usually almost empty:

   ```hcl
   terraform {
     backend "pg" {}
   }
   ```

3. **A connection string, kept out of the code.** The documentation recommends environment variables, so
   that the password is neither in Git nor on disk:

   ```bash
   export PG_CONN_STR="postgres://tofu@db/tofu_backend?sslmode=disable"
   read -s PGPASSWORD; export PGPASSWORD
   ```

   - `PG_CONN_STR` is the backend's `conn_str` setting: user, host and database, as a PostgreSQL address.
   - `sslmode=disable` turns off Transport Layer Security (TLS) for the connection, as in the lab, where
     the database sits on the lab's own network; across a real network you would leave TLS on.
   - `PGUSER`, `PGPASSWORD` and the other standard variables of libpq, PostgreSQL's client library, work
     too: here the password is typed, not stored.

   A value written in the block, or passed with `tofu init -backend-config=...`, is saved in plain text in
   the `.terraform` folder and in plan files, which is why the documentation steers credentials to the
   environment.
4. **`tofu init`**, which connects and makes what it needs: a schema (by default
   `terraform_remote_state`), a table in it (by default `states`) and an index on the name.

### Who wrote the pg backend, and why

The backend began with one engineer's need. Mars Hall wanted to run Terraform inside an app on Heroku, a
hosting platform whose database add-on is PostgreSQL, so he proposed a backend that kept the state there ([pull
request 19070](https://github.com/hashicorp/terraform/pull/19070)). It was part of Terraform before the fork, so
OpenTofu had it from the start.

The appeal is the same in the labs: a team that already runs PostgreSQL needs no new system for its state,
and gets logins, backups and locking that it already knows. The cost is a dependency. If that database is
down, nobody can plan or apply, so the state must not live only in a database that the same OpenTofu code is
responsible for creating.

<details class="deeper"><summary>Going deeper: how the pg backend was built and released</summary>

Mars Hall proposed it in October 2018, taking most of its design from the in-memory, S3 and
Consul backends ([pull request 19070](https://github.com/hashicorp/terraform/pull/19070)). It was merged in
February 2019 and released in Terraform 0.12.0 on 22 May 2019 ([Terraform changelog,
0.12.0](https://github.com/hashicorp/terraform/blob/v0.12.0/CHANGELOG.md)).

</details>

### One row per workspace

The table is simple. In the documentation's words, it has a serial integer `id` "used as the advisory
lock key", a `name` with a unique index, and `data`, which holds the snapshot as text. Each workspace is
one row named after it; with no workspaces, the one row is `default`. This is the table from a PYITE trial
after `tofu workspace new staging`:

```text
 id |  name   | length
----+---------+--------
  1 | default |   1354
  2 | staging |   1354
```

(`length` is the size of `data` in characters, from `select id, name, length(data) from
terraform_remote_state.states;`.) Two configurations can share one database by using two schemas:
`schema_name` (or `PG_SCHEMA_NAME`) picks it. The documentation warns that changing `schema_name` or
`table_name` later means moving the existing state by hand, and that the numbering of `id` comes from a
sequence in the `public` schema, so the database user needs access to both.

```show
title: "One state, from a file to a row, then two rows"
text: "The tofu-infra series moves prod's state into PostgreSQL, then adds a staging workspace."
simplifies: "Columns as printed by the labs' state-rows query; serials depend on how many applies were run."
scene: {type: table, from: "tofu-infra-shared-state and tofu-infra-environments runs (OpenTofu 1.13.12)"}
tables:
  "tofu_prod: terraform_remote_state.states":
    columns: [id, name, serial, resources, bytes]
    rows: []
simulate:
  - caption: "Before: the local backend, terraform.tfstate next to the code on ctl, at serial 3. The table doesn't exist yet."
  - caption: "tofu init -migrate-state connects, creates the schema and the table, and copies the state in as one row, default. Serial starts again at 1; the six objects come across unchanged."
    tables: {"tofu_prod: terraform_remote_state.states": {set: [["1", default, "1", "6", "3903"]]}}
    mark: {"tofu_prod: terraform_remote_state.states": {"1": ok}}
  - caption: "tofu workspace new staging and an apply add a second row. Its id is 3, not 2: ids come from a sequence, and a gap is normal."
    tables: {"tofu_prod: terraform_remote_state.states": {set: [["1", default, "2", "6", "4091"], ["3", staging, "2", "6", "4147"]]}}
    mark: {"tofu_prod: terraform_remote_state.states": {"3": info}}
  - caption: "Both rows sit in one database, behind one login: whoever can apply staging can read prod's state too."
    mark: {"tofu_prod: terraform_remote_state.states": {"1": warn, "3": warn}}
```

<details class="deeper"><summary>Going deeper: two OpenTofu versions on one database</summary>

The `pg` page warns that running OpenTofu releases older than 1.10 in parallel with newer ones against
the same database is unsafe, because 1.10 changed how creating a workspace is locked. The labs run one
release, 1.13.12, on every node.

The design document, a request for comments (RFC), explains the change. The lock for creating a workspace used to be one fixed number,
minus one, for the whole database, so two unrelated projects in different schemas blocked each other. The
fix was to compute the number from a hash of the schema's name and make it negative, because the positive
numbers are the state rows' own ids.

Two names can still hash to the same number; the authors accepted that
as the easiest available option. (The code in 1.13.12 mixes the table name into the hash as well, which the
design document doesn't mention ([client.go](https://github.com/opentofu/opentofu/blob/v1.13.12/internal/backend/remote-state/pg/client.go)).)

The danger with mixed versions follows directly: the old release locks
minus one, the new one locks the hash, and neither sees the other's lock ([pg locking
RFC](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20250127-PostgreSQL-Locking.md)).

</details>

```quiz
question: "Staging and prod are two separate root modules, and both use the same PostgreSQL database with the pg backend and default settings. What happens?"
choices:
  - text: "Both use the row named default in the same table, so they write over each other's state"
    correct: true
    why: "With default settings both configurations use the schema terraform_remote_state and the row default. Give each its own schema_name, or better its own database with its own credentials."
  - text: "Nothing: the pg backend keeps a separate table per folder"
    why: "The backend doesn't know which folder it runs in; the schema and the workspace name decide the row."
  - text: "The second tofu init fails because the table exists"
    why: "init finds the existing schema and table and uses them; the danger is that it succeeds."
```

## The lock, in PostgreSQL

The pg backend's lock is a PostgreSQL **advisory lock**. PostgreSQL attaches no meaning to it: an
application asks for a lock on a number, and PostgreSQL makes sure that only one session holds that number
at a time. The documentation says the backend takes one "keyed on the state ID" (the row's `id`) for state
updates, and one keyed on a hash of the schema name when it creates a state or a workspace, so that two
configurations in different schemas don't block each other. In 1.13.12 the code hashes the schema and table
names together
([client.go](https://github.com/opentofu/opentofu/blob/v1.13.12/internal/backend/remote-state/pg/client.go)).

Why this kind of lock, and not a column in the table that says "locked"? PostgreSQL's own documentation
compares the two: advisory locks are faster than a flag stored in a table, they don't bloat the table, and
the server cleans them up at the end of the session ([PostgreSQL: Advisory
Locks](https://www.postgresql.org/docs/current/explicit-locking.html#ADVISORY-LOCKS)).

The backend didn't
begin that way. Its first locking used database transactions, and an OpenTofu design document says the need
to roll transactions back caused problems and didn't fit how OpenTofu locks, so the second version moved to
locks that belong to a session ([pg locking
RFC](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20250127-PostgreSQL-Locking.md)).

"Advisory" is also a warning. The database doesn't enforce the lock; it only keeps count of who holds which
number. Someone who edits the table by hand, or runs OpenTofu with locking turned off, is not stopped. It
works like the "engaged" sign on a meeting room door: it protects you from everyone who reads it.

The useful property is how it ends. An advisory lock belongs to a database session, and it is released
when the session ends or the connection fails. If Ana's laptop crashes in the middle of an apply, her
connection drops and her lock goes with it. That is why the documentation says plainly that, for this
backend, "force-unlock is not supported": there is never a lock left behind by a dead process.

To see the
locks held at a given moment, PostgreSQL's `pg_locks` view lists them. In the PYITE trial, while an apply
waited at its `yes` prompt, the database showed:

```text
tofu_backend=# select locktype, objid, mode, granted from pg_locks where locktype='advisory';
 locktype | objid |     mode      | granted
----------+-------+---------------+---------
 advisory |     1 | ExclusiveLock | t
```

- `locktype` `advisory`: an application's lock, not one PostgreSQL took for its own tables.
- `objid` 1: the lock's number, which is the `id` of the `default` row in `states`.
- `granted` `t` (true): a session holds it.

```show
title: A crash in the middle of an apply
text: Ana's apply holds the lock when her laptop loses power. Compare the pg backend with a backend whose lock is a record that outlives the run.
simplifies: One apply and one crash; the "record" lock stands for any backend that stores its lock as data, and how such a backend stores it is left out.
stage:
  nodes:
    ana: {at: [60, 40], icon: "👤", label: Ana}
    ben: {at: [60, 240], icon: "👤", label: Ben}
    pg: {at: [420, 140], icon: "🗄", label: "pg backend"}
  links: [ana-pg, ben-pg]
tables:
  "lock on default":
    columns: [held by, how it ends]
    rows:
      - ["(nobody)", "-"]
simulate:
  - caption: "Ana's apply opens a database session and takes the advisory lock on the default row's id."
    send: [{from: ana, to: pg, label: "lock (session 1)", color: "#2b8a3e"}]
    ports: {pg:ana: {text: locked, tone: warn}}
    tables: {"lock on default": {set: [["(nobody)", "-"], ["Ana, session 1", "when session 1 ends"]]}}
  - caption: "Ana's laptop loses power. Her connection to PostgreSQL fails, the session ends, and PostgreSQL releases the advisory lock with it."
    links: {pg:ana: down}
    ports: {pg:ana: null}
    tables: {"lock on default": {del: ["Ana, session 1"]}}
  - caption: "Ben's plan takes the lock at once. No force-unlock was needed, and none is possible on this backend."
    send: [{from: ben, to: pg, label: "lock (session 2)", color: "#2b8a3e"}]
    ports: {pg:ben: {text: locked, tone: warn}}
    tables: {"lock on default": {set: [["Ben, session 2", "when session 2 ends"]]}}
  - caption: "The lock was never the risk. If Ana's apply had created an object and crashed before recording it in the state, the state doesn't know it, and Ben's plan may propose creating it again: read the plan before applying."
```

### Reading a lock error, and what to do

`tofu-primer` showed the error a second run gets while the lock is held. On backends that store the lock
as data, its `Lock Info` says who holds the lock, doing what, since when. The `pg` backend stores nothing:
its error repeats the failed run's own `Lock Info`, so the holder's session is found in `pg_locks` and
`pg_stat_activity` (its user, client address and connection time). There are three honest answers:

- **Wait.** Someone is working. Run again when they are done, or add `-lock-timeout=5m` so OpenTofu
  retries for up to that long. With a timeout too short, it still gives up; in the trial,
  `-lock-timeout=5s` failed after 5.03 seconds with the same error.
- **Ask.** If the lock is old, find who holds it (the `Who` line, or on `pg` the session's user and client
  address) and ask them before anything else.
- **Unlock your own stuck lock.** On backends whose lock can outlive the run, `tofu force-unlock <ID>`
  removes it. The documentation warns: "Be very careful with this command", because unlocking someone
  else's live lock "could cause multiple writers". It is for your own lock that failed to release, and it
  "will not modify your infrastructure". On `pg` there is nothing to unlock: find the session that holds
  it instead.

The lock ID that the unlock command asks for is a safeguard too. The documentation describes it as a
**nonce**, a value used once: it ties the unlock to one particular lock, so a command prepared for
yesterday's stuck lock can't remove the one a colleague took this morning ([State
Locking](https://opentofu.org/docs/language/state/locking/)).

The fourth answer, `-lock=false`, skips the lock for one command. The documentation calls it "dangerous
if others might concurrently run commands against the same workspace". It doesn't make the other writer
go away; it just stops you from seeing them.

```quiz
question: "An apply against the pg backend fails with Error acquiring the state lock. pg_stat_activity shows the session holding it comes from a colleague's host and connected three hours ago. What is the most likely situation?"
choices:
  - text: "Their OpenTofu is still running and connected, for example an apply waiting at its yes prompt, because a dead process's session would have released the lock"
    correct: true
    why: "pg locks end with the session; a three-hour-old lock means a live session. Ask them to answer or stop it; force-unlock doesn't apply."
  - text: "Their laptop crashed three hours ago and the lock is stuck"
    why: "A crash ends the database session, and PostgreSQL releases the advisory lock with it."
  - text: "The database has failed and needs a restart"
    why: "A failed database would give a connection error, not a lock error with a live session holding the lock."
```

## Moving a state into a backend

The first lab of the series starts with a local `terraform.tfstate`, as every OpenTofu project does.
Switching to `pg` is a change to the code (the `backend` block) and one command:

```bash
tofu init -migrate-state
```

- `init` notices the backend changed: OpenTofu "will automatically detect any changes in your
  configuration and request a reinitialization".
- `-migrate-state` copies the existing state into the new backend. It asks for confirmation;
  `-force-copy` answers yes for you.
- `-reconfigure` is the opposite: it "disregards any existing configuration, preventing migration of any
  existing state". It forgets the backend recorded in `.terraform/`, so a move from one configured
  backend to another copies nothing: the new backend starts empty, and OpenTofu would then plan to create
  everything again.

  A local `terraform.tfstate` is still noticed. In a PYITE trial, `init -reconfigure`
  from a local state to `pg` still asked "Do you want to copy existing state to the new backend?" (with
  `-input=false` it stopped instead); answered `no`, the database held no state and the next plan said
  `1 to add`.

In the PYITE trial, `tofu init -migrate-state -force-copy` printed:

```text
Initializing the backend...

Successfully configured the backend "pg"! OpenTofu will automatically
use this backend unless the backend configuration changes.

Initializing provider plugins...
- Reusing previous version of hashicorp/local from the dependency lock file
- Using previously-installed hashicorp/local v2.9.1

OpenTofu has been successfully initialized!
```

- `Successfully configured the backend "pg"!`: the state is now in the database, as the row `default`.
- `Reusing previous version ... from the dependency lock file`: the backend changed, the providers didn't.

Without `-force-copy` and with `-input=false` (as a script would run it), `init` stops instead: it
"Can't ask approval for state migration when interactive input is disabled". In the same folder, the
local `terraform.tfstate` was left empty (0 bytes), and a `terraform.tfstate.backup` with the old contents
sat next to it.

After it, a plan said `No changes`: the same resources, now read from the database. The local files are
no longer used; removing them once the migration is checked keeps anyone from reading an old copy by
mistake.

```show
title: From a local file to the pg backend
text: "Two copies of a project with one file in its local terraform.tfstate get the same backend block. One runs init -migrate-state, the other init -reconfigure."
simplifies: "init's output is cut to its key lines. Each copy writes to its own schema in the tofu_staging database; the table shows what pg-states-style queries found there."
scene:
  - {type: terminal, host: "root@ctl: /root/trial", prompt: "#", from: "throwaway on tofu-infra-modules' ctl and pg, OpenTofu 1.13.12, Dec 21"}
  - {type: table}
tables:
  "rows in the new backend's states table":
    columns: [copy, rows, next plan]
    rows: []
simulate:
  - caption: "-migrate-state with -force-copy (the yes a script can't type): the state is copied into the database as the row default. The local file is left empty, with a backup beside it."
    run:
      cmd: tofu init -migrate-state -force-copy && ls -la terraform.tfstate*
      out: |
        Successfully configured the backend "pg"! OpenTofu will automatically
        use this backend unless the backend configuration changes.
        -rw-r--r-- 1 root root    0 Dec 22 05:35 terraform.tfstate
        -rw-r--r-- 1 root root 1586 Dec 22 05:35 terraform.tfstate.backup
      hl: {"Successfully configured the backend \"pg\"!": ok}
    tables: {"rows in the new backend's states table": {set: [[-migrate-state, "default: serial 1, 1 resource", "?"]]}}
  - caption: "The next plan reads the same object from the database: No changes."
    run:
      cmd: tofu plan
      out: No changes. Your infrastructure matches the configuration.
      hl: {"No changes.": ok}
    tables: {"rows in the new backend's states table": {set: [[-migrate-state, "default: serial 1, 1 resource", No changes]]}}
  - caption: "The other copy runs -reconfigure. OpenTofu still sees the local state and asks whether to copy it (with -input=false it would stop instead). Answered no, the backend starts with no state at all."
    run:
      cmd: tofu init -reconfigure    # answered no
      out: |
        Do you want to copy existing state to the new backend?
          Pre-existing state was found while migrating the previous "local" backend to the
          newly configured "pg" backend. No existing state was found in the newly
          configured "pg" backend. Do you want to copy this state to the new "pg"
          backend? Enter "yes" to copy and "no" to start with an empty state.

          Enter a value: no
      hl: {"Do you want to copy existing state to the new backend?": warn}
    tables: {"rows in the new backend's states table": {set: [[-reconfigure, "none", "?"]]}}
  - caption: "Its plan no longer knows the file it made: one to add. For a DNS record that would be a second update, for a NetBox device a second device or an error."
    run:
      cmd: tofu plan
      out: |2
          # local_file.r1 will be created
        Plan: 1 to add, 0 to change, 0 to destroy.
      hl: {"1 to add": bad}
    tables: {"rows in the new backend's states table": {set: [[-reconfigure, "none", "1 to add"]]}}
    mark: {"rows in the new backend's states table": {-reconfigure: bad}}
```

```quiz
question: "A script switches a project from its local terraform.tfstate to the pg backend. Which command copies the state into the database without stopping for a question?"
choices:
  - text: "tofu init -migrate-state -force-copy"
    correct: true
    why: "-migrate-state copies the existing state into the new backend, and -force-copy answers the confirmation with yes. The next plan says No changes."
  - text: "tofu init -reconfigure"
    why: "-reconfigure prevents migration of existing state. In the trial, answered no, the database held no state and the next plan said 1 to add."
  - text: "tofu init -migrate-state -input=false"
    why: "With input disabled and no -force-copy, init stops: it can't ask approval for state migration when interactive input is disabled."
```

## Drift: when reality moved

Every plan begins with a **refresh**: OpenTofu asks each provider for the current values of every object in
the state, then compares code, refreshed state and reality. When someone changed an object by hand, the
plan says so before it says what it will do. In the PYITE trial, the managed file was edited by hand;
`tofu plan -detailed-exitcode` then printed (attributes cut):

```text
OpenTofu will perform the following actions:

  # local_file.r1 will be created
  + resource "local_file" "r1" {
      + content              = <<-EOT
            hostname r1
        EOT
  ...
```

and the exit status was 2. The `hashicorp/local` provider reports a file whose contents no longer match as
gone, so the plan's answer is to write it again. A refresh-only plan shows the same drift from the other
side, as news rather than as work:

```text
Note: Objects have changed outside of OpenTofu

OpenTofu detected the following changes made outside of OpenTofu since the
last "tofu apply" which may have affected this plan:

  # local_file.r1 has been deleted
  - resource "local_file" "r1" {
  ...

This is a refresh-only plan, so OpenTofu will not take any actions to undo
these. If you were expecting these changes then you can apply this plan to
record the updated values in the OpenTofu state without changing any remote
objects.
```

`-detailed-exitcode` makes the exit status mean something: 0 is success with no changes, 1 is an error,
2 is success with changes present. A nightly job that runs `tofu plan -detailed-exitcode` and raises an
alarm on 2 is a drift detector. It changes nothing; it only tells you that code and reality differ.

What to do about the drift is the question `sot-primer` asked about NetBox, and the answer has the same
shape:

- **The hand change was wrong** (nobody approved it). Run `tofu apply`: it puts back what the code says.
  This is what `auto-iac-tofu-state` did after the 3 a.m. edit.
- **The hand change was right** (an approved emergency fix). Change the code to match, review it like
  any other change, and the next plan is clean. If only the state needs to catch up, for example an
  attribute the code doesn't set, `tofu apply -refresh-only` "creates a plan whose goal is only to update
  the OpenTofu state", shows it, and asks before writing it. It never changes the real object.

The old `tofu refresh` command does the same as `apply -refresh-only -auto-approve`, without the question.
The documentation explains why that is unsafe: with wrong credentials for a provider, OpenTofu may decide
every object was deleted and remove them all from the state, with no prompt. Use `apply -refresh-only` and
read what it shows.

```show
title: One hand edit, two ways to settle it
text: "OpenTofu manages out/r1.conf. Someone edits the file by hand; a plan with -detailed-exitcode finds it, and the code wins."
simplifies: "Plans are cut to their key lines, attributes left out; the exit status is echoed after each plan."
scene: {type: terminal, host: "root@ctl: /root/trial/drift", prompt: "#", from: "throwaway on pyite/auto, OpenTofu 1.13.12, hashicorp/local 2.9.1, Dec 21"}
simulate:
  - caption: "Code, state and file agree: the plan has nothing to do, and the exit status is 0."
    run:
      cmd: tofu plan -detailed-exitcode; echo "exit $?"
      out: |
        No changes. Your infrastructure matches the configuration.
        exit 0
      hl: {"exit 0": ok}
  - caption: "Someone edits the file outside OpenTofu."
    run:
      cmd: echo "hostname r1-hacked" > out/r1.conf; cat out/r1.conf
      out: hostname r1-hacked
      hl: {"r1-hacked": warn}
  - caption: "The plan's refresh reads the file: its content no longer matches, so the local provider reports it gone, and the plan proposes to write it again. Exit status 2: success, with changes. Nothing has been written yet."
    run:
      cmd: tofu plan -detailed-exitcode; echo "exit $?"
      out: |2
          # local_file.r1 will be created
          + resource "local_file" "r1" {
              + content              = <<-EOT
                    hostname r1
                EOT
        Plan: 1 to add, 0 to change, 0 to destroy.
        exit 2
      hl: {"exit 2": warn}
  - caption: "A refresh-only plan shows the same drift as news instead of work: the file has been deleted, as far as the provider can tell."
    run:
      cmd: tofu plan -refresh-only
      out: |2
        Note: Objects have changed outside of OpenTofu
          # local_file.r1 has been deleted
        This is a refresh-only plan, so OpenTofu will not take any actions to undo
      hl: {"has been deleted": warn}
  - caption: "Nobody approved the edit, so the code wins: apply writes hostname r1 back, and the next plan exits 0. Had the edit been approved, the code would change to match instead."
    run:
      cmd: tofu apply -auto-approve; cat out/r1.conf; tofu plan -detailed-exitcode; echo "exit $?"
      out: |
        Apply complete! Resources: 1 added, 0 changed, 0 destroyed.
        hostname r1
        No changes. Your infrastructure matches the configuration.
        exit 0
      hl: {"exit 0": ok}
```

```mermaid
flowchart TD
  D["plan -detailed-exitcode<br/>exits 2: drift"] --> Q{"Was the change outside<br/>OpenTofu approved?"}
  Q -- "no, or nobody knows" --> A["tofu apply<br/>(code wins)"]
  Q -- yes --> C["change the code to match,<br/>reviewed like any change"]
  C --> R["optional: apply -refresh-only<br/>(state catches up)"]
  A --> N["next plan: No changes"]
  R --> N
```

```quiz
question: "A nightly job runs tofu plan -detailed-exitcode and has exited 2 three nights running. What does that tell you, and what has the job changed?"
choices:
  - text: "Code and reality have differed for three nights, and the job has changed nothing, because a plan only reports"
    correct: true
    why: "Exit status 2 means the plan succeeded and found changes. A plan never writes the real objects, so the drift is still there until someone decides which side is right."
  - text: "The job failed three times"
    why: "An error exits 1. Exit status 2 is a successful plan that found differences."
  - text: "The job has fixed the drift each night, and something keeps undoing it"
    why: "Only apply changes real objects; a plan reports and stops."
```

## The state commands

Now and then the state itself needs a hand: a resource renamed, an object that should no longer be
managed, a backup before a risky step. The documentation warns that "Modifying state data outside a
normal plan or apply can cause OpenTofu to lose track of managed resources", so these commands are for
deliberate repairs, with a backup first.

| Command | What it does | When |
|---|---|---|
| `tofu state list` | every resource address in the state | finding what OpenTofu manages |
| `tofu state show <address>` | one resource's attributes | reading what OpenTofu saw last |
| `tofu state mv <from> <to>` | gives an object a new address | a rename; prefer a `moved` block, which is reviewed in Git |
| `tofu state rm <address>` | forgets an object, which "will still continue to exist in the remote system" | handing an object to another tool or configuration |
| `tofu state pull` | prints the snapshot from the backend | a backup before a repair |
| `tofu state push <file>` | replaces the backend's snapshot | recovery only; refused if the lineage differs or the backend's serial is higher, unless `-force` |

After `state rm`, the object still exists but OpenTofu doesn't know it; if the code still declares it, the
next plan proposes to create it again, which fails or duplicates. `auto-iac-tofu-state` showed the other
way in, `import`, for an object made by hand.

```show
title: Forgetting against deleting
text: "OpenTofu manages r2.lab.example on ns1, and another team will take it over. Left: delete the block and apply. Right: tofu state rm, then remove the block."
simplifies: "Both sides ran in one folder, one after the other: r2 was created again before the right-hand side. Plans and applies are cut to their key lines."
scene:
  - {type: terminal, id: del, host: "delete the block", prompt: "#", from: "throwaway on tofu-infra-modules' ctl and ns1, OpenTofu 1.13.12, Dec 21"}
  - {type: terminal, id: rm, host: "tofu state rm", prompt: "#", from: "throwaway on tofu-infra-modules' ctl and ns1, OpenTofu 1.13.12, Dec 21"}
simulate:
  - caption: "Delete the block and apply: the state still holds r2 and the code no longer does, so the plan destroys it. ns1 has no r2 any more."
    run:
      del:
        cmd: rm r2.tf; tofu apply -auto-approve; dig +short r2.lab.example | wc -l
        out: |2
            # dns_a_record_set.r2 will be destroyed
            # (because dns_a_record_set.r2 is not in configuration)
          Plan: 0 to add, 0 to change, 1 to destroy.
          dns_a_record_set.r2: Destruction complete after 0s
          0
        hl: {"1 to destroy": bad}
  - caption: "Start again with r2 managed. tofu state rm forgets it, and the block goes in the same change. The plan has nothing to do and ns1 still answers for r2: the record lives on, unmanaged."
    run:
      rm:
        cmd: tofu state rm dns_a_record_set.r2; rm r2.tf; tofu plan; dig +noall +answer r2.lab.example
        out: |
          Removed dns_a_record_set.r2
          Successfully removed 1 resource instance(s).
          No changes. Your infrastructure matches the configuration.
          r2.lab.example.         300     IN      A       10.255.0.2
        hl: {"Removed dns_a_record_set.r2": ok, "10.255.0.2": ok}
  - caption: "Forget the block in the code by mistake, and the next plan wants to create r2 again: the record OpenTofu no longer knows is in the way."
    run:
      rm:
        cmd: tofu plan    # with r2.tf left in
        out: |2
            # dns_a_record_set.r2 will be created
          Plan: 1 to add, 0 to change, 0 to destroy.
        hl: {"1 to add": warn}
```

In the trial, pushing another project's state file was refused:

```text
Error: Failed to write the imported state

cannot import state with lineage "a8ae7170-6a83-8d92-785a-373526d04014" over
unrelated state with lineage "fb5d819d-1a5d-684d-7023-681322e1d975"
```

```quiz
question: "You want OpenTofu to stop managing r2's DNS record, which another team will manage from now on, without deleting the record. What do you do?"
choices:
  - text: "Remove its block from the code and tofu state rm its address, so OpenTofu forgets it and the record stays"
    correct: true
    why: "state rm removes only the binding; the object continues to exist. Deleting the block alone would make the next plan destroy it."
  - text: "Delete its block from the code and apply"
    why: "That is the OpenTofu way to delete the record: the plan destroys objects in the state that the code no longer has."
  - text: "tofu state push an older snapshot without r2"
    why: "An older snapshot has a lower serial and is refused; forced, it would also lose every later change."
```

## The state is a secret

Put the facts from this lesson together. The state holds every attribute of every object, including
passwords and tokens that providers report. An output marked `sensitive = true` is hidden on screen, but
"OpenTofu will still record sensitive values in the state". The documentation's advice is to treat the
state itself as sensitive data. In practice that means four things:

- **Access to the backend is access to the secrets.** In the labs, the PostgreSQL user that OpenTofu logs
  in with can read every row of `states`. Give it to the people and pipelines that must run OpenTofu, and
  to nobody else; prod's backend has its own credentials (`tofu-primer`).
- **Credentials stay in the environment.** `PG_CONN_STR` and `PGPASSWORD` from the environment, never in
  the `backend` block, which ends up in `.terraform` and plan files. Saved plan files deserve the same care:
  the documentation says to "treat saved plan files as potentially-sensitive artifacts".
- **Sharing outputs shares the state.** The `terraform_remote_state` data source lets one configuration
  read another's root outputs, but whoever can read those can reach the full snapshot, and it "does not
  respect the sensitivity of source state snapshots". The documentation prefers publishing the values
  somewhere separate, such as a DNS record or a NetBox object.
- **Encryption at rest.** OpenTofu can encrypt the state and plan files it writes, a feature Terraform
  doesn't have. A `terraform { encryption { ... } }` block (or the `TF_ENCRYPTION` environment variable)
  names a key provider, such as `pbkdf2`, which derives a key from a long passphrase with Password-Based
  Key Derivation Function 2 (PBKDF2), or OpenBao's transit engine, and a method; the only one is
  `aes_gcm`, Advanced Encryption Standard (AES) in Galois/Counter Mode (GCM).

  The backend then only ever
  sees ciphertext. The catch is stated plainly: "OpenTofu cannot read your state file without the correct
  key". Lose the key, lose the state.

The encryption happens in the client, before the state leaves your machine. The design document is clear about
what it is not for. It protects state and plan files at
rest. It doesn't hide secrets that commands print, it doesn't protect the state from the person running
OpenTofu, who has the key anyway, and it doesn't notice when someone puts back an older encrypted file in
place of the current one ([design
document](https://github.com/opentofu/opentofu/blob/v1.13.12/docs/state_encryption.md)). So it adds to
access control on the backend and doesn't replace it.

<details class="deeper"><summary>Going deeper: where state encryption came from</summary>

Encryption in the client was an old request. The Linux Foundation's
announcement of OpenTofu 1.6 says a community member had been trying to bring it to Terraform since 2016
([Linux Foundation, 2024](https://www.linuxfoundation.org/press/opentofu-announces-general-availability)).
It arrived in OpenTofu 1.7.0 on 30 April 2024, developed with Stephan Bartels of Interhyp and Alex Scheel
from the community ([OpenTofu 1.7.0](https://opentofu.org/blog/opentofu-1-7-0/)).

</details>

```show
title: "Where the secrets in a state end up"
text: "Every place this lesson named that holds state, or the credentials to reach it, and the rule for each."
simplifies: "Four places; a pipeline's own copies (artifacts, logs) need the same care."
scene: {type: table}
tables:
  places:
    columns: [place, holds, rule]
    rows:
      - [the backend's rows, every attribute, "?"]
      - [".terraform/, plan files", "a conn_str written in", "?"]
      - [terraform.tfstate.backup, the last local state, "?"]
      - [remote_state outputs, the whole snapshot, "?"]
simulate:
  - caption: "The backend holds every attribute of every object, sensitive outputs included. Access to it is access to the secrets."
    tables: {places: {set: [[the backend's rows, every attribute, only who must apply]]}}
    mark: {places: {the backend's rows: warn}}
  - caption: "A connection string in the backend block is saved in .terraform and in plan files. Keep it in PG_CONN_STR and PGPASSWORD instead."
    tables: {places: {set: [[".terraform/, plan files", "a conn_str written in", credentials in the environment]]}}
    mark: {places: {".terraform/, plan files": ok}}
  - caption: "After a migration, ctl keeps terraform.tfstate.backup with every attribute in it (tofu-infra-shared-state). Delete it once the backend is trusted."
    tables: {places: {set: [[terraform.tfstate.backup, the last local state, delete after migrating]]}}
    mark: {places: {terraform.tfstate.backup: ok}}
  - caption: "Reading another configuration's outputs through terraform_remote_state reaches its whole snapshot. Publish the values somewhere separate, or encrypt the state, and keep the key safe."
    tables: {places: {set: [[remote_state outputs, the whole snapshot, publish values elsewhere]]}}
    mark: {places: {remote_state outputs: ok}}
```

<details class="deeper"><summary>Going deeper: turning encryption on for an existing state</summary>

An existing state is unencrypted, so the first run with an `encryption` block must still be able to read
it. The documentation's method is a `fallback` naming the `unencrypted` method: OpenTofu reads with the
fallback when the new method fails, and writes with the new one. After every state has been written once,
the fallback is removed, and `enforced = true` refuses any unencrypted write from then on, for example a
run where the passphrase variable wasn't set.

</details>

```quiz
question: "A module's output db_password is marked sensitive = true, and tofu apply prints (sensitive value). Who can still read the password?"
choices:
  - text: "Anyone who can read the state in the backend, because sensitive values are still recorded there"
    correct: true
    why: "sensitive only hides the value on screen; the state keeps it, in clear text unless state encryption is on."
  - text: "Nobody: OpenTofu never stores sensitive values"
    why: "The documentation says OpenTofu will still record sensitive values in the state."
  - text: "Only the user who ran the apply"
    why: "The state is shared; everyone with access to the backend reads the same snapshot."
```

## Summary

- A state snapshot is one JSON document that lists every object OpenTofu manages, with every attribute the provider reported.
- The lineage names the state, and the serial counts its writes. Together they let a backend refuse another project's state, or an older copy of its own.
- The pg backend keeps one row per workspace in a PostgreSQL table. The connection string and the password stay in the environment, out of the code.
- The pg lock is an advisory lock that belongs to a database session, so it ends when the session ends. There is never a lock left behind by a dead process, and force-unlock is not supported.
- When a lock error appears, wait or ask the holder. Force-unlock is only for your own stuck lock, on a backend whose locks can outlive the run.
- Migrating copies an existing state into a new backend, and the next plan should show no changes. Starting with an empty state instead makes OpenTofu plan to create everything again.
- Every plan begins with a refresh, which is how drift shows up. Either apply the code again, or change the code to match an approved hand change.
- The state is a secret. A sensitive output is hidden on screen but still recorded, so access to the backend is access to the secrets.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| State snapshot | the whole state at one moment, as one JSON document | What a state snapshot holds |
| Serial | a number that goes up every time the state is written | What a state snapshot holds |
| Lineage | a random string set once, when a state is first created | What a state snapshot holds |
| Local backend | the default: a state file next to the code | Where the state lives: backends |
| Remote backend | a backend that keeps the snapshot somewhere shared | Where the state lives: backends |
| Advisory lock | a PostgreSQL lock on a number that only the application gives meaning to | The lock, in PostgreSQL |
| Force-unlock | removes a lock that outlived its run, on backends that store the lock as data | Reading a lock error, and what to do |
| Migration | copying the existing state into a new backend | Moving a state into a backend |
| Refresh | the first part of every plan: asking each provider for the current values of every object in the state | Drift: when reality moved |
| Drift | a difference between the state and reality, caused by a change outside OpenTofu | Drift: when reality moved |
| Refresh-only plan | a plan whose only goal is to update the state, never the real object | Drift: when reality moved |
| State encryption | encrypting state and plan files before they are written, so the backend sees only ciphertext | The state is a secret |

## Check your understanding

1. Two snapshots have the same lineage and serials 7 and 9. What is the relationship between them, and
   which one does the backend keep?

   <details class="deeper"><summary>Answer</summary>

   They are two moments of the same state; 9 was written after 7. The backend keeps 9, and a push of 7
   would be refused because its serial is lower.

   </details>

2. Where does the pg backend keep the state of a workspace called `staging`, and what locks it?

   <details class="deeper"><summary>Answer</summary>

   In the row named `staging` of the `states` table, in the schema `terraform_remote_state` unless
   `schema_name` says otherwise. A PostgreSQL advisory lock on that row's `id` guards it while a run may
   write.

   </details>

3. Why do you never need `tofu force-unlock` with the pg backend?

   <details class="deeper"><summary>Answer</summary>

   Its lock is an advisory lock tied to the database session; when the run ends or its connection fails,
   PostgreSQL releases it. A lock that is held belongs to a live session.

   </details>

4. You add a `backend "pg" {}` block to a project with a local state. Which `init` keeps your resources,
   and what would the other one do?

   <details class="deeper"><summary>Answer</summary>

   `tofu init -migrate-state` copies the state into the database. `-reconfigure` without copying (from a
   local file, answering `no` to its question) starts with an empty state, so the next plan would try to
   create everything again.

   </details>

5. Name two places a secret from a provider can end up, even if the output is marked sensitive.

   <details class="deeper"><summary>Answer</summary>

   The state (in the backend, and a `state pull` copy) and saved plan files. Credentials written in the
   backend block also land in `.terraform`.

   </details>

## Where you'll see this

- `tofu-infra-shared-state`: the state moved from a local file into PostgreSQL with `-migrate-state`,
  the row in `states`, two applies at once and the lock between them.
- `tofu-infra-environments`: one row per workspace, and prod moved to its own root and backend.
- `tofu-troubleshooting`: a stuck lock, and a plan that never settles.
- `auto-iac-tofu-state`: import, drift and destroy on a local state.
- `sot-primer`: which side to fix when the record and reality disagree.

## Reference

- Mars Hall, ["Postgres backend"](https://github.com/hashicorp/terraform/pull/19070), hashicorp/terraform pull request 19070, opened October 2018, merged February 2019; [Terraform CHANGELOG, 0.12.0](https://github.com/hashicorp/terraform/blob/v0.12.0/CHANGELOG.md), 22 May 2019: the pg backend's motivation, models and release (who wrote the pg backend).
- ["PostgreSQL Backend: Schema Based Locking"](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20250127-PostgreSQL-Locking.md), OpenTofu RFC, issue 2218 opened November 2024: transactions first, then session locks; the fixed number minus one replaced by a hash of the schema name (the lock; two OpenTofu versions); the backend's [client.go](https://github.com/opentofu/opentofu/blob/v1.13.12/internal/backend/remote-state/pg/client.go) at v1.13.12: the lock number for creating a state or workspace hashes the schema and table names.
- [OpenTofu 1.7.0 announcement](https://opentofu.org/blog/opentofu-1-7-0/), 30 April 2024: state encryption and its contributors; Linux Foundation, ["OpenTofu Announces General Availability"](https://www.linuxfoundation.org/press/opentofu-announces-general-availability), 10 January 2024: the request since 2016 (the state is a secret).
- [OpenTofu design document: State encryption](https://github.com/opentofu/opentofu/blob/v1.13.12/docs/state_encryption.md): goals and non-goals (secrets).
- HashiCorp, [Terraform CHANGELOG, 0.9.0](https://github.com/hashicorp/terraform/blob/v0.9.0/CHANGELOG.md), 15 March 2017: Remote Backends as the successor to "remote state", set up by `terraform init`; State Locking, automatic where the backend supports it (Local, S3 via DynamoDB, Consul) (Introduction; where the state lives).
- James Bardin, ["State Locking initial implementations"](https://github.com/hashicorp/terraform/pull/11187), hashicorp/terraform pull request 11187, January 2017: the `Lock`/`Unlock` interface, so that commands operating on the state can "prevent concurrent modification" (Introduction; where the state lives).
- [OpenTofu: State](https://opentofu.org/docs/language/state/): storing the bindings between remote objects and the resource instances in the configuration as "the primary purpose of OpenTofu state" (Introduction).
- [OpenTofu: pg backend](https://opentofu.org/docs/language/settings/backends/pg/): "Postgres database version 10 or newer", locking, the database must exist (`createdb`), credentials from the environment, `PG_CONN_STR` and the libpq variables, `conn_str`, `schema_name` (default `terraform_remote_state`), `table_name` (default `states`), `index_name`, the table's `id`, `name` and `data`, one row per workspace (`default`), advisory locks keyed on the state id and on a hash of the schema name, "force-unlock is not supported", `pg_locks`, the sequence in `public`, the warning about releases under 1.10 (where the state lives; the lock).
- [OpenTofu: Backend configuration](https://opentofu.org/docs/language/settings/backends/configuration/): one backend block, the local default, partial configuration with `-backend-config`, values saved in `.terraform` and plan files, environment variables for credentials, reinitialization on change (where the state lives; moving a state).
- [OpenTofu: local backend](https://opentofu.org/docs/language/settings/backends/local/) and [Workspaces (CLI)](https://opentofu.org/docs/cli/workspaces/): the file and its system locks, `terraform.tfstate.d` (where the state lives).
- [OpenTofu: State Storage and Locking](https://opentofu.org/docs/language/state/backends/): remote state not persisted to disk, `tofu state pull` (where the state lives; state commands).
- [OpenTofu source: package statefile](https://pkg.go.dev/github.com/opentofu/opentofu/internal/states/statefile) (v1.13.12): the doc comments for `Serial`, `Lineage` and `TerraformVersion` (what a snapshot holds).
- [OpenTofu: State Locking](https://opentofu.org/docs/language/state/locking/) and [tofu force-unlock](https://opentofu.org/docs/cli/commands/force-unlock/): "Be very careful with this command", "multiple writers", the lock id as a nonce, "This will not modify your infrastructure", `-force` (the lock).
- [OpenTofu: tofu plan](https://opentofu.org/docs/cli/commands/plan/) and [tofu apply](https://opentofu.org/docs/cli/commands/apply/): refresh before planning, `-refresh-only`, `-detailed-exitcode` 0/1/2, `-lock=false` "dangerous", `-lock-timeout`, saved plans as "potentially-sensitive artifacts" (the lock; drift; secrets).
- [OpenTofu: tofu refresh](https://opentofu.org/docs/cli/commands/refresh/): an alias for `apply -refresh-only -auto-approve`, unsafe with misconfigured credentials (drift).
- [OpenTofu: tofu init](https://opentofu.org/docs/cli/commands/init/): `-migrate-state`, `-force-copy`, `-reconfigure` (moving a state).
- [OpenTofu: State](https://opentofu.org/docs/cli/state/), [tofu state rm](https://opentofu.org/docs/cli/commands/state/rm/) and [tofu state push](https://opentofu.org/docs/cli/commands/state/push/): "Modifying state data outside a normal plan or apply", objects "still continue to exist in the remote system", the lineage and serial checks and `-force` (state commands).
- [OpenTofu: Sensitive Data in State](https://opentofu.org/docs/language/state/sensitive-data/) and [Output Values](https://opentofu.org/docs/language/values/outputs/): state can contain secrets, local state in plain text, treat the state as sensitive; sensitive outputs still in the state (secrets).
- [OpenTofu: The terraform_remote_state Data Source](https://opentofu.org/docs/language/state/remote-state-data/): root outputs only, access to the full snapshot, "does not respect the sensitivity", publishing data separately (secrets).
- [OpenTofu: State and Plan Encryption](https://opentofu.org/docs/language/state/encryption/): `encryption` block and `TF_ENCRYPTION`, key providers (PBKDF2, OpenBao and others), AES-GCM as the only method, "cannot read your state file without the correct key", `fallback` with `unencrypted`, `enforced` (secrets).
- [PostgreSQL: Advisory Locks](https://www.postgresql.org/docs/current/explicit-locking.html#ADVISORY-LOCKS) and [pg_locks](https://www.postgresql.org/docs/current/view-pg-locks.html): application-defined locks, session-level locks held until released or the session ends, `locktype` `advisory` (the lock).
- PYITE trial on `pyite/auto` (OpenTofu 1.13.12, hashicorp/local 2.9.1) with `pyite/netbox-db` (PostgreSQL 18.7), Dec 18 2026: the snapshot, the table rows, the `-lock-timeout` failure, the migration, the drift plan and the refused push shown (outputs labeled as examples above).
