# Inside the state: backends, locks and drift

## Before you start

This reading goes deeper into one idea from `tofu-primer`: the state as the team's shared record. It
assumes the primer's picture (one backend, a lock, workspaces) and `auto-iac-tofu-state`'s three views of
an object (code, state, reality). Nothing here runs; `tofu-infra-shared-state` puts a PostgreSQL database
in your lab and you do each step there.

## The big picture

A bank keeps one ledger per account. Every teller writes in the same ledger, every page is numbered, and
only one teller holds the pen at a time. A page torn out and replaced with a page from another account's
ledger would be caught, because the pages carry the account's number. OpenTofu's state works the same way.
The ledger is the state; the backend is the cabinet it is kept in; the page number is the **serial**, the
account number is the **lineage**, and the pen is the **lock**. This lesson opens the cabinet: what the
state holds, how the `pg` backend keeps it in PostgreSQL, what a lock error tells you and when to break a
lock, how to move a state into a backend without losing it, how drift shows up, and why the state is a
secret.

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

- **State snapshot.** The whole state at one moment: one JSON document that a backend stores and hands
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

That last point is the one people forget. The attributes are everything the provider knows about the
object, not just what you wrote. For a database that can include its initial password; for a NetBox
token resource, the token. The state is a copy of all of it.

```show
title: The ledger's page numbers
text: Follow the serial and lineage of one state through three writes and one mistaken push.
simplifies: One state and three runs; the snapshot is reduced to its serial, lineage and resource count.
stage:
  nodes:
    run: {at: [60, 140], icon: "🏗", label: tofu runs}
    be: {at: [380, 140], icon: "🗄", label: backend}
    old: {at: [700, 40], icon: "📄", label: "other project's file"}
  links: [run-be, old-be]
tables:
  "snapshot in the backend":
    columns: [field, value]
    rows:
      - [lineage, "(none yet)"]
      - [serial, "(none yet)"]
      - [resources, "0"]
simulate:
  - caption: "The first apply creates the state. OpenTofu gives it a new lineage, and the serial starts."
    send: [{from: run, to: be, label: "write: 1 resource", color: "#2b8a3e"}]
    tables: {"snapshot in the backend": {set: [[lineage, "1d86… (new)"], [serial, "1"], [resources, "1"]]}}
  - caption: "A second apply adds a resource. Same lineage; the serial goes up."
    send: [{from: run, to: be, label: "write: 2 resources", color: "#2b8a3e"}]
    tables: {"snapshot in the backend": {set: [[serial, "2"], [resources, "2"]]}}
  - caption: "Someone runs tofu state push with a state file from another project. Its lineage is different, so OpenTofu refuses: this is not an older page of this ledger, it is another ledger."
    send: [{from: old, to: be, label: "state push", color: "#c92a2a", drop: "lineage differs"}]
  - caption: "A state file of this project with a lower serial than the backend's is refused too: the backend has writes the file doesn't. Only -force overrides these checks, and it overwrites what is there."
```

## Where the state lives: backends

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

<details class="deeper"><summary>Going deeper: two OpenTofu versions on one database</summary>

The `pg` page warns that running OpenTofu releases older than 1.10 in parallel with newer ones against
the same database is unsafe, because 1.10 changed how creating a workspace is locked. The labs run one
release, 1.13.12, on every node.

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
configurations in different schemas don't block each other.

The useful property is how it ends. An advisory lock belongs to a database session, and it is released
when the session ends or the connection fails. If Ana's laptop crashes in the middle of an apply, her
connection drops and her lock goes with it. That is why the documentation says plainly that, for this
backend, "force-unlock is not supported": there is never a lock left behind by a dead process. To see the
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

`tofu-primer` showed the error a second run gets while the lock is held. Its `Lock Info` says who holds the
lock, doing what, since when. There are three honest answers:

- **Wait.** Someone is working. Run again when they are done, or add `-lock-timeout=5m` so OpenTofu
  retries for up to that long. With a timeout too short, it still gives up; in the trial,
  `-lock-timeout=5s` failed after 5.03 seconds with the same error.
- **Ask.** If the lock is old, the `Who` line says which user on which host. Ask them before anything else.
- **Unlock your own stuck lock.** On backends whose lock can outlive the run, `tofu force-unlock <ID>`
  removes it. The documentation warns: "Be very careful with this command", because unlocking someone
  else's live lock "could cause multiple writers". It is for your own lock that failed to release, and it
  "will not modify your infrastructure". On `pg` there is nothing to unlock: find the session that holds
  it instead.

The fourth answer, `-lock=false`, skips the lock for one command. The documentation calls it "dangerous
if others might concurrently run commands against the same workspace". It doesn't make the other writer
go away; it just stops you from seeing them.

```quiz
question: "An apply against the pg backend fails with Error acquiring the state lock. The Who line names a colleague's host, and the lock was created three hours ago. What is the most likely situation?"
choices:
  - text: "Their OpenTofu is still running and connected, for example an apply waiting at its yes prompt, because a dead process's session would have released the lock"
    correct: true
    why: "pg locks end with the session; a three-hour-old lock means a live session. Ask them to answer or stop it; force-unlock doesn't apply."
  - text: "Their laptop crashed three hours ago and the lock is stuck"
    why: "A crash ends the database session, and PostgreSQL releases the advisory lock with it."
  - text: "The database has failed and needs a restart"
    why: "A failed database would give a connection error, not a lock error naming a holder."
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
  existing state". The new backend starts empty, and OpenTofu would then plan to create everything again.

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
text: A project with one record in terraform.tfstate gets a backend block. Compare init with -migrate-state and with -reconfigure.
simplifies: One resource; init's prompts and output are cut to the result.
stage:
  nodes:
    f: {at: [60, 140], icon: "📄", label: terraform.tfstate}
    init: {at: [380, 140], icon: "🏗", label: tofu init}
    pg: {at: [700, 140], icon: "🗄", label: "pg: states"}
  links: [f-init, init-pg]
tables:
  "rows in states":
    columns: [name, resources]
    rows: []
simulate:
  - caption: "The code now has backend pg. tofu init sees the backend changed and that a local state exists."
    send: [{from: f, to: init, label: "1 resource", color: "#1c7ed6"}]
  - caption: "With -migrate-state, init copies the snapshot into the database as the row default. The next plan says No changes."
    send: [{from: init, to: pg, label: "copy state", color: "#2b8a3e"}]
    tables: {"rows in states": {set: [[default, "1"]]}}
  - caption: "Had it been -reconfigure instead, the row would start empty. The next plan would propose creating the record again, and for a NetBox device that means a second device or an error."
    tables: {"rows in states": {set: [[default, "0 (with -reconfigure)"]]}}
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
text: Someone edits a file OpenTofu manages. A nightly plan finds it, and a person decides which side is right.
simplifies: One object and one nightly job; the review of the decision is one step, and the provider's read is one arrow.
stage:
  nodes:
    eng: {at: [60, 40], icon: "👤", label: hand edit}
    obj: {at: [380, 40], icon: "📄", label: out/r1.conf}
    job: {at: [380, 240], icon: "🕑", label: nightly plan}
    st: {at: [700, 240], icon: "🗄", label: state}
  links: [eng-obj, obj-job, job-st]
tables:
  "r1.conf":
    columns: [where, content]
    rows:
      - [code, "hostname r1"]
      - [state, "hostname r1"]
      - [file, "hostname r1"]
simulate:
  - caption: "Someone edits the file by hand. Code and state still say hostname r1; the file doesn't."
    send: [{from: eng, to: obj, label: "edit", color: "#e8590c"}]
    tables: {"r1.conf": {set: [[file, "hostname r1-hacked"]]}}
  - caption: "The nightly tofu plan -detailed-exitcode refreshes: the provider reads the file, finds the contents no longer match, and reports it gone. The plan proposes to write it again and exits 2. Nothing is changed yet."
    send: [{from: obj, to: job, label: "refresh", color: "#c2255c"}]
    ports: {job:st: {text: "exit 2", tone: warn}}
  - caption: "Nobody approved the edit, so the code wins: tofu apply writes hostname r1 back."
    send: [{from: job, to: obj, label: "apply", color: "#2b8a3e"}]
    tables: {"r1.conf": {set: [[file, "hostname r1"]]}}
    ports: {job:st: {text: "exit 0", tone: ok}}
  - caption: "Had the edit been an approved fix, the code would change to match instead, in a reviewed commit, and the same plan would then exit 0 with nothing to do."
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
text: OpenTofu manages r2's DNS record, and another team will take it over. Compare deleting the block with state rm.
simplifies: One record; the other team's tooling is left out.
stage:
  nodes:
    code: {at: [60, 140], icon: "📝", label: code}
    st: {at: [380, 140], icon: "🗄", label: state}
    ns1: {at: [700, 140], kind: server, label: ns1}
  links: [code-st, st-ns1]
tables:
  "r2.lab.example":
    columns: [in, present]
    rows:
      - [code, "yes"]
      - [state, "yes"]
      - [ns1, "yes"]
simulate:
  - caption: "Delete the block and apply: the state still holds r2, the code doesn't, so the plan destroys it. The record is gone from ns1."
    tables: {"r2.lab.example": {set: [[code, "no"], [state, "no"], [ns1, "no (destroyed)"]]}}
    send: [{from: st, to: ns1, label: "delete r2", color: "#c92a2a"}]
  - caption: "Start again. This time tofu state rm forgets r2 and the block is removed in the same change. Nothing is sent to ns1."
    tables: {"r2.lab.example": {set: [[code, "no"], [state, "no"], [ns1, "yes (not managed)"]]}}
  - caption: "The record stays on ns1, and OpenTofu no longer knows it. Leave the block in the code by mistake and the next plan would try to create r2 again."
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
  somewhere separate, such as a DNS record, or in these labs a NetBox object.
- **Encryption at rest.** OpenTofu can encrypt the state and plan files it writes, a feature Terraform
  doesn't have. A `terraform { encryption { ... } }` block (or the `TF_ENCRYPTION` environment variable)
  names a key provider, such as `pbkdf2`, which derives a key from a long passphrase with Password-Based
  Key Derivation Function 2 (PBKDF2), or OpenBao's transit engine, and a method; the only one is
  `aes_gcm`, Advanced Encryption Standard (AES) in Galois/Counter Mode (GCM). The backend then only ever
  sees ciphertext. The catch is stated plainly: "OpenTofu cannot read your state file without the correct
  key". Lose the key, lose the state.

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

   `tofu init -migrate-state` copies the state into the database. `-reconfigure` starts with an empty
   state, so the next plan would try to create everything again.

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
- PYITE trial on `pyite/auto` (OpenTofu 1.13.12, hashicorp/local 2.9.1) with `pyite/netbox-db` (PostgreSQL 18.7), Dec 18 2026: the snapshot, the table rows, the `-lock-timeout` failure, the migration, the drift plan and the refused push shown (outputs labelled as examples above).
