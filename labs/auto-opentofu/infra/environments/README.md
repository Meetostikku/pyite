# Staging and prod: workspaces, then a root and a state each

## Introduction

**Recap.** `tofu-primer` tells OpenTofu's story, and the first two steps of this series wrote a module
(`tofu-infra-modules`) and moved prod's state into PostgreSQL (`tofu-infra-shared-state`).

**The problem this lab solves.** A team wants to try a change somewhere before it reaches production: a
staging copy, built from the same code with its own values. The hard part is keeping the two apart, so
that work on staging can never write prod's state or touch prod's objects. OpenTofu offers two ways, and
its documentation says workspaces, the quick one, are "not appropriate for system decomposition or
deployments requiring separate credentials and access controls" ([OpenTofu:
Workspaces](https://opentofu.org/docs/language/state/workspaces/)). This lab tries both.

**Where the name "workspace" came from.** Terraform 0.9.0 introduced the feature in March 2017 as "state environments", a way to manage distinct sets of infrastructure from the same code ([Terraform changelog, 0.9.0](https://github.com/hashicorp/terraform/blob/v0.9.0/CHANGELOG.md)). Less than five months later, version 0.10.0 renamed it to workspaces, after feedback that the old name was confusing because "environment" already meant other things ([Terraform changelog, 0.10.0](https://github.com/hashicorp/terraform/blob/v0.10.0/CHANGELOG.md)).

**Where this lab fits.** This is the third step of the series `tofu-infra`, in the module `auto-opentofu`.
`tofu-infra-test` comes next and checks the module that both environments now call.

## Before you start

- `tofu-infra-shared-state`: prod's state is row `default` in PostgreSQL's `tofu_prod` database. This lab also assumes its lessons on backends, the state's lineage and serial, and the lock.
- The service module, from the first lab of this series: one module that makes a service's address record, its aliases and its inventory file.

## Scenario

Kestrel Water wants a staging copy of its services, in the Domain Name System (DNS) zone `stg.lab.example`, so changes are tried there first. Staging should run from the same module as prod, with its own values. You try the quick way first, a workspace, then look at what staging and prod then share, and give staging its own root module, database and credentials. Last, you roll a change out to staging alone and compare the two environments' plans.

| Node | Role | Address (lab local area network, LAN) |
|---|---|---|
| `ctl` | you: OpenTofu 1.13 | `eth1` `192.168.0.10/24` |
| `pg` | PostgreSQL 16: `tofu_prod` (user `tofu_prod`) and `tofu_staging` (user `tofu_staging`) | `eth1` `192.168.0.30/24` |
| `ns1` | BIND: `lab.example` (prod) and `stg.lab.example` (staging) | `eth1` `192.168.0.53/24` |

| Service | Prod | Staging |
|---|---|---|
| portal | `10.20.0.10` | `10.30.0.10` |
| meters | `10.20.0.20`, `10.20.0.21` | `10.30.0.20` |

## Concepts for this lab

### Workspaces

A **workspace** is a second (third, …) state for the same root module and the same backend. `tofu workspace new staging` makes one and switches to it; from then on `plan` and `apply` read and write staging's state, until you `tofu workspace select default`. The code is the same; inside it, `terraform.workspace` is the current workspace's name, so the code can pick different values (OpenTofu documentation, Workspaces). With the pg backend a workspace is one more row in the `states` table, named after it.

```text
$ tofu workspace list
  default
* staging
```

The feature was first called "state environments", which explains a common mix-up; the Introduction tells how the name changed. In this lab "environment" means staging or prod, and a workspace is only one possible way to hold one.

### What workspaces share

Everything except the state: the code, the backend, its database and its credentials. Anyone who can apply staging can apply prod by forgetting one `workspace select`; the prompt doesn't say which one you are in. The OpenTofu documentation puts it plainly: workspaces are not appropriate for deployments that need separate credentials and access controls.

Sharing is also the point of the feature. Separate folders each download their own plug-ins and modules, and each has to be updated and initialized; workspaces reuse one working copy. The documentation's typical use is a temporary copy of the infrastructure for a feature branch, tested and then destroyed ([OpenTofu: Managing Workspaces](https://opentofu.org/docs/cli/workspaces/)). For that, sharing prod's code and backend is a convenience. For a staging environment that lives as long as prod does, it is the problem.

### Separate root modules

The other way is a root module per environment, `live/` for prod and `envs/staging/` for staging, each with its own `backend` block and each calling the same `modules/service`. Each has its own state in its own place, reachable with its own credentials. The cost is a few lines of repeated module calls; the module itself is still written once.

| | Workspaces | Separate roots |
|---|---|---|
| Code | one root, values picked by `terraform.workspace` | one module, one root per environment |
| State | rows in the same table | wherever each root's backend says |
| Credentials | the same for every environment | one set per environment |
| Mistake to fear | applying in the wrong workspace | forgetting to roll a change out to every root |

In this layout a root module becomes very small: a backend, and a few module calls whose arguments are the differences between the environments. That has a useful side effect. To learn how staging differs from prod, you compare two short files, instead of searching one file for every place that asks which workspace it is in.

### Moving a state

`tofu state pull` prints the current state, as JavaScript Object Notation (JSON), to standard output; `tofu state push <file>` writes a state file into the current backend (OpenTofu documentation, state pull and state push). Pushing into an empty backend writes the state as that backend's first snapshot, so its `serial` starts again at 1, as you will see in Part 2. The `lineage` (the state's identity) is checked only against a state the backend already holds, and an empty backend has none to check against.

A run of this lab shows the result: the pushed file `staging.tfstate` carries lineage `c08596aa-…` and serial 2, and `tofu_staging` then holds the state under a new lineage, `76b14c1d-…`, with serial 1. The move keeps the objects and the addresses, not the lineage.

Because the new root calls the module with the same names (`module.portal`, `module.meters`), every address in the moved state matches the code, and the plan is empty.

Moving a state by hand is a repair, not a routine. The documentation says the push command should rarely be used, and it checks lineage and serial first for that reason ([OpenTofu: tofu state push](https://opentofu.org/docs/cli/commands/state/push/)). Here it is the right tool: the objects already exist, and only the record of them has to change its home.

## Part 1 — Staging as a workspace

### The idea

Turn the fixed values in `live/main.tf` into a map with one entry per workspace, and look the current one up. The `default` entry must hold exactly prod's values, so prod's plan stays empty.

```show
title: One table, two workspaces
text: "PostgreSQL's states table in tofu_prod, read with pg-states during Task 1: a workspace is one more row, in the same database, written with the same credentials."
simplifies: "pg-states' columns as printed. The row after workspace new is from a Dec 21 run; the row after the apply is the README's run (your serial can differ)."
scene: {type: table, from: "tofu-infra-environments, pg-states on pg, OpenTofu 1.13.12 (Dec 21 and README runs)"}
tables:
  "tofu_prod: terraform_remote_state.states":
    columns: [id, name, serial, resources, bytes]
    rows:
      - ["1", default, "2", "6", "4091"]
simulate:
  - caption: "Before Task 1 the table has one row, default: prod's state, six objects. The plan with the per-workspace map says No changes, so the row stays as it is."
    mark: {"tofu_prod: terraform_remote_state.states": {"1": info}}
  - caption: "tofu workspace new staging inserts a second row named staging: an empty state, 0 resources, 153 bytes. The id comes from a sequence, so 3, not 2, is normal."
    tables: {"tofu_prod: terraform_remote_state.states": {set: [["3", staging, "1", "0", "153"]]}}
    mark: {"tofu_prod: terraform_remote_state.states": {"3": warn}}
  - caption: "tofu apply in the staging workspace adds seven objects in stg.lab.example and writes them into row 3. Row 1, prod, is untouched, but it sits beside staging's in prod's database, behind tofu_prod's password."
    tables: {"tofu_prod: terraform_remote_state.states": {set: [["3", staging, "2", "6", "4147"]]}}
    mark: {"tofu_prod: terraform_remote_state.states": {"3": {serial: warn, resources: warn}}}
```

**Predict.** After the staging apply, which database holds staging's state, and which credentials did OpenTofu use to write it?

**Task 1.** Rewrite `live/main.tf` with the per-workspace map, check that prod's plan is empty, then create the staging workspace and apply:

```bash on:ctl
cd /root/infra/live
cat > main.tf <<'TF'
# Kestrel Water's services. The values depend on the workspace: default is prod, staging is staging.
locals {
  envs = {
    default = {
      zone          = "lab.example."
      inventory_dir = "/root/infra/out"
      portal        = ["10.20.0.10"]
      meters        = ["10.20.0.20", "10.20.0.21"]
    }
    staging = {
      zone          = "stg.lab.example."
      inventory_dir = "/root/infra/out/staging"
      portal        = ["10.30.0.10"]
      meters        = ["10.30.0.20"]
    }
  }
  env = local.envs[terraform.workspace]
}

module "portal" {
  source        = "../modules/service"
  name          = "portal"
  zone          = local.env.zone
  addresses     = local.env.portal
  aliases       = ["www", "status"]
  inventory_dir = local.env.inventory_dir
}

module "meters" {
  source        = "../modules/service"
  name          = "meters"
  zone          = local.env.zone
  addresses     = local.env.meters
  aliases       = ["readings"]
  inventory_dir = local.env.inventory_dir
}
TF
tofu plan
tofu workspace new staging
tofu apply
tofu workspace select default
```

- `local.envs[terraform.workspace]`: the entry named after the current workspace. In a workspace with no entry (say `dev`), every plan fails with an invalid index, which is a useful guard.
- The `moved` blocks from `tofu-infra-modules` are gone: prod's state already holds the new addresses.
- `tofu workspace new staging`: creates the workspace and switches to it.

Then run **State rows in PostgreSQL** in **Tests**.

### What happened

```text
== tofu_prod
 id |  name   | serial | resources | bytes
----+---------+--------+-----------+-------
  1 | default |      2 |         6 |  4091
  3 | staging |      2 |         6 |  4147
```

Prod's plan said `No changes`: the `default` entry gives the module the same values as before.

Staging's apply added seven objects, five records in `stg.lab.example` and two inventory files, and wrote them into a second row of the same table. (The `id` comes from a sequence; a gap, 3 rather than 2, is normal. Your serials depend on how many applies you ran. `resources` counts resource blocks, so the portal's two aliases, one `for_each` block, count once.)

The Predict: staging's state is in `tofu_prod`, written as `tofu_prod`. Staging can't be given weaker credentials than prod, or a database of its own, while it is a workspace of the same backend.

```quiz
question: "You are in the staging workspace and run tofu destroy, meaning to clean up staging. What protects prod?"
choices:
  - text: "Only that you are really in staging: the code, the backend and the credentials are prod's"
    correct: true
    why: "The workspace is the only thing that differs; tofu workspace show is the one place it is written."
  - text: "The staging row's lock"
    why: "A lock stops two runs at once, not a run in the wrong workspace."
  - text: "PostgreSQL refuses a destroy from the staging workspace"
    why: "PostgreSQL only stores rows; OpenTofu decides what to destroy, from the current workspace's state."
```

## Part 2 — Staging gets its own root and state

### The idea

Make `envs/staging/` a root module of its own, with its backend in database `tofu_staging` as user `tofu_staging`. `pg_hba.conf` on `pg` lets that user open only its own database. Move staging's state there instead of recreating seven objects, and make `live/` prod-only again.

```figure
type: stack
title: Where each environment's state lives, after Task 2
layers:
  - {name: root module, note: "live/ or envs/staging/"}
  - {name: backend block, note: "database and user"}
  - {name: PostgreSQL row, note: "states.default"}
hops:
  - {at: "prod", values: {root module: "live/", backend block: "tofu_prod as tofu_prod", PostgreSQL row: "tofu_prod: default"}}
  - {at: "staging", values: {root module: "envs/staging/", backend block: "tofu_staging as tofu_staging", PostgreSQL row: "tofu_staging: default"}}
```

```show
title: Pull from the workspace, push into the new root
text: "Live: PostgreSQL on pg's link. Run Task 2 and watch the state leave one database and arrive in the other."
live:
  link: pg:eth1
  filter: tcp port 5432
simulate:
  - caption: "In live/, workspace staging: tofu state pull reads row staging from tofu_prod and prints it into staging.tfstate on ctl."
    send:
      - {path: [ctl, sw1, pg], label: "SELECT data … staging", color: "#1c7ed6"}
  - caption: "In envs/staging/: tofu init connects to tofu_staging as tofu_staging and creates its states table; tofu state push writes the file as row default there."
    send:
      - {path: [ctl, sw1, pg], label: "INSERT default (tofu_staging)", color: "#e8590c"}
  - caption: "tofu plan in envs/staging: same addresses, same values: No changes. ns1 is only read."
    send:
      - {path: [ctl, sw1, ns1], label: "query stg records", color: "#1c7ed6"}
  - caption: "Back in live/: tofu workspace delete -force staging removes the row from tofu_prod and destroys nothing."
    send:
      - {path: [ctl, sw1, pg], label: "DELETE staging", color: "#c92a2a"}
```

```show
title: Staging's state changes database
text: "Task 2 step by step: the commands on ctl, and the two states tables pg-states reads on pg."
simplifies: "tofu state pull and tofu state push print nothing; their effect is shown in the tables. psql's error is cut to fit, with the host left out."
scene:
  - {type: terminal, host: "root@ctl: /root/infra", prompt: "#", from: "tofu-infra-environments, OpenTofu 1.13.12, Dec 21 run"}
  - {type: table}
tables:
  "tofu_prod: states":
    columns: [id, name, serial, resources, bytes]
    rows:
      - ["1", default, "2", "6", "4091"]
      - ["3", staging, "2", "6", "4147"]
  "tofu_staging: states":
    columns: [id, name, serial, resources, bytes]
    rows: []
simulate:
  - caption: "In live/, the staging workspace's state is pulled into a file on ctl. Nothing changes on pg yet."
    run:
      cmd: cd live && tofu workspace select staging && tofu state pull > ../staging.tfstate
      out: Switched to workspace "staging".
  - caption: "In envs/staging/, tofu init connects to tofu_staging as tofu_staging and makes its table; tofu state push writes the file there as row default, same 4147 bytes. The plan finds the same objects at the same addresses."
    run:
      cmd: cd ../envs/staging && tofu init && tofu state push ../staging.tfstate && tofu plan
      out: No changes. Your infrastructure matches the configuration.
      hl: {"No changes.": ok}
    tables: {"tofu_staging: states": {set: [["1", default, "1", "6", "4147"]]}}
    mark: {"tofu_staging: states": {"1": ok}}
  - caption: "Back in live/, workspace delete -force removes row staging from tofu_prod. It destroys nothing: the seven objects now belong to envs/staging."
    run:
      cmd: cd ../../live && tofu workspace delete -force staging && tofu workspace list
      out: "* default"
    tables: {"tofu_prod: states": {del: ["3"]}}
  - caption: "On pg, staging's user tries prod's database and pg_hba.conf turns it away: the credential that writes staging can't even open prod."
    run:
      cmd: PGPASSWORD=… psql -h 192.168.0.30 -U tofu_staging -d tofu_prod -c 'select 1'    # on pg
      out: |
        psql: error: connection to server at "192.168.0.30", port 5432 failed:
        FATAL:  pg_hba.conf rejects connection … user "tofu_staging", database "tofu_prod", no encryption
      hl: {"pg_hba.conf rejects connection": ok}
```

**Predict.** `tofu workspace delete` normally refuses a workspace whose state still has objects. Why is `-force` right here, and what would `tofu destroy` in that workspace have done instead?

**Task 2.** Pull staging's state, build `envs/staging/`, push the state into it, then make `live/` prod-only and delete the workspace:

```bash on:ctl
cd /root/infra/live
tofu workspace select staging
tofu state pull > /root/infra/staging.tfstate
tofu workspace select default
mkdir -p /root/infra/envs/staging && cd /root/infra/envs/staging
cp /root/infra/live/versions.tf /root/infra/live/outputs.tf .
cat > backend.tf <<'TF'
# Staging's state: database tofu_staging, as tofu_staging, a role that can't open tofu_prod.
terraform {
  backend "pg" {
    conn_str = "postgres://tofu_staging@pg/tofu_staging?sslmode=disable"
  }
}
TF
cat > main.tf <<'TF'
# Kestrel Water's staging services: the same module as prod, staging's values.
module "portal" {
  source        = "../../modules/service"
  name          = "portal"
  zone          = "stg.lab.example."
  addresses     = ["10.30.0.10"]
  aliases       = ["www", "status"]
  inventory_dir = "/root/infra/out/staging"
}

module "meters" {
  source        = "../../modules/service"
  name          = "meters"
  zone          = "stg.lab.example."
  addresses     = ["10.30.0.20"]
  aliases       = ["readings"]
  inventory_dir = "/root/infra/out/staging"
}
TF
tofu init
tofu state push /root/infra/staging.tfstate
tofu plan
```

```bash on:ctl
cd /root/infra/live
cat > main.tf <<'TF'
# Kestrel Water's production services: one module call each. Staging is its own root: ../envs/staging.
module "portal" {
  source    = "../modules/service"
  name      = "portal"
  addresses = ["10.20.0.10"]
  aliases   = ["www", "status"]
}

module "meters" {
  source    = "../modules/service"
  name      = "meters"
  addresses = ["10.20.0.20", "10.20.0.21"]
  aliases   = ["readings"]
}
TF
tofu plan
tofu workspace delete -force staging
tofu workspace list
```

- `cp versions.tf outputs.tf`: the providers and the `dns` provider's server are the same for both environments, and so is the `services` output, which staging's state already holds.
- `tofu state push`: writes the pulled state into `tofu_staging`. It would refuse a state with another lineage or a lower serial than the backend already holds; this one is empty.
- `tofu workspace delete -force staging`: removes the workspace's row even though its state lists objects. The objects stay: they now belong to `envs/staging`.

### What happened

```text
No changes. Your infrastructure matches the configuration.
```

```text
== tofu_prod
 id |  name   | serial | resources | bytes
----+---------+--------+-----------+-------
  1 | default |      2 |         6 |  4091

== tofu_staging
 id |  name   | serial | resources | bytes
----+---------+--------+-----------+-------
  1 | default |      1 |         6 |  4147
```

Both plans are empty, so nothing on `ns1` changed: staging's seven objects only changed who records them. The Predict: `-force` because the objects must survive; `tofu destroy` in the workspace would have deleted staging's records, and you would have made them again from `envs/staging`. Now try the separation:

```bash on:pg
PGPASSWORD=staging-state-lab-pw psql -h 192.168.0.30 -U tofu_staging -d tofu_prod -c 'select 1'
```

```text
psql: error: connection to server at "192.168.0.30", port 5432 failed: FATAL:  pg_hba.conf rejects connection for host "192.168.0.30", user "tofu_staging", database "tofu_prod", no encryption
```

```quiz
question: "envs/staging calls the module as module.portal and module.meters, the same names as in live/. Why does that matter for the move?"
choices:
  - text: "The pushed state's addresses must match the new root's code, or the plan would destroy and recreate"
    correct: true
    why: "State addresses are module.portal.…; a call named portal_staging would have needed moved blocks."
  - text: "It doesn't: OpenTofu matches objects by their DNS name"
    why: "OpenTofu matches by address in the state, never by what the object is called on the server."
  - text: "Module names must be unique across all root modules"
    why: "Each root has its own namespace; the names only matter within one state."
```

## Part 3 — A change for staging first

### The idea

Staging's records should expire quickly, 60 seconds, so a test sees a change at once. That is the module's `ttl` input, set only in `envs/staging`. Run both environments' plans side by side before you apply: staging's should list the change, prod's nothing.

The TTL (time to live) is a trade-off that the zone's owner sets. A resolver may keep the answer for that long before it must ask again, so a long value means fewer queries, and a short one means changes are seen sooner.

Request for Comments (RFC) 1034 describes the trick this Part relies on: when a change is coming, lower the TTL first, make the change, then raise it again ([RFC 1034 §3.6](https://www.rfc-editor.org/rfc/rfc1034.html#section-3.6)). In staging, where changes are the whole purpose, it can simply stay low.

```show
title: The same module, two plans
text: "Plan both environments from Tests, run after the ttl edit and before the apply, then dig after it."
simplifies: "The test cuts each plan to its summary lines; the ttl line in step 3 is from a full plan of envs/staging. The two dig commands are written as one loop; dig prints only the answer."
scene: {type: terminal, host: "root@ctl: /root/infra", prompt: "#"}
simulate:
  - caption: "Prod's root first. Its code didn't change and its records match it: No changes."
    run:
      cmd: for r in live envs/staging; do echo "=== $r"; (cd $r && tofu plan | grep …); done
      out: |
        === live
        No changes. Your infrastructure matches the configuration.
      hl: {"No changes.": ok}
      from: "tofu-infra-environments, Plan both environments, README run"
  - caption: "Staging's root: ttl = 60 on both module calls reaches all five records, and each one is replaced, not changed. The two inventory files have no TTL and are left alone."
    run:
      out: |2
        === envs/staging
          # module.meters.dns_a_record_set.this must be replaced
          # module.meters.dns_cname_record.alias["readings"] must be replaced
          # module.portal.dns_a_record_set.this must be replaced
          # module.portal.dns_cname_record.alias["status"] must be replaced
          # module.portal.dns_cname_record.alias["www"] must be replaced
        Plan: 5 to add, 0 to change, 5 to destroy.
      hl: {"must be replaced": warn, "5 to destroy": warn}
      from: "tofu-infra-environments, Plan both environments, README run"
  - caption: "Why replaced: the full plan marks ttl as forcing replacement. The dns provider can't change a record in place, so it deletes it and adds it again."
    run:
      cmd: cd envs/staging && tofu plan | grep forces
      out: |2
              ~ ttl       = 300 -> 60 # forces replacement
              ~ ttl   = 300 -> 60 # forces replacement
      hl: {"# forces replacement": warn}
      from: "tofu-infra-environments, OpenTofu 1.13.12, Dec 21 run"
  - caption: "After tofu apply in envs/staging: staging's portal answers with a TTL of 60, prod's still with 300. The change reached one environment only."
    run:
      cmd: for n in portal.stg portal; do dig +noall +answer @192.168.0.53 $n.lab.example; done
      out: |
        portal.stg.lab.example. 60      IN      A       10.30.0.10
        portal.lab.example.     300     IN      A       10.20.0.10
      hl: {"portal.stg.lab.example. 60": ok, "portal.lab.example.     300": info}
      from: "tofu-infra-environments, dig on ctl, README run"
```

**Predict.** Which of staging's seven objects will its plan touch, and will it change them in place or replace them?

**Task 3.** Set `ttl = 60` on both calls in `envs/staging/main.tf`:

```bash on:ctl
cd /root/infra/envs/staging
sed -i 's|^  inventory_dir = "/root/infra/out/staging"|&\n  ttl           = 60|' main.tf
cat main.tf
```

Run **Plan both environments** in **Tests** now, before the apply: while `tofu apply` waits for your `yes`, it holds staging's lock, and the test's plan would wait for it. Then apply staging:

```bash on:ctl
cd /root/infra/envs/staging
tofu apply
dig +noall +answer @192.168.0.53 portal.stg.lab.example
dig +noall +answer @192.168.0.53 portal.lab.example
```

- `sed … &\n  ttl …`: after each `inventory_dir` line, add a `ttl` line (`&` is the matched line).
- `dig +noall +answer`: only the answer section; the second column is the record's TTL (time to live).
- Read the plan before you type `yes`: a `must be replaced` line is a deletion first.

### What happened

```text
=== live
No changes. Your infrastructure matches the configuration.
=== envs/staging
  # module.meters.dns_a_record_set.this must be replaced
  # module.meters.dns_cname_record.alias["readings"] must be replaced
  # module.portal.dns_a_record_set.this must be replaced
  # module.portal.dns_cname_record.alias["status"] must be replaced
  # module.portal.dns_cname_record.alias["www"] must be replaced
Plan: 5 to add, 0 to change, 5 to destroy.
```

```text
portal.stg.lab.example. 60      IN      A       10.30.0.10
portal.lab.example.     300     IN      A       10.20.0.10
```

The Predict: the two A record sets and the three aliases, and all five are **replaced**, not changed: in the full plan, `ttl` is marked `# forces replacement`. The `dns` provider has no way to update a record in place, so any change to one deletes the record and adds it again (`ns1`'s update log shows a deletion and an addition for each).

Between each deletion and its addition, that name didn't resolve in staging. That is fine in staging, and exactly what you want to have seen in staging before the same edit reaches prod. The inventory files aren't touched: their content has no TTL in it.

Prod's plan stayed empty and its records still say 300: the change exists only in staging's code and state. To promote it, you would make the same edit in `live/` after staging has run with it; with separate roots that is a deliberate second change, reviewed on its own, which is the point.

```quiz
question: "A teammate fixes a bug inside modules/service. Which environments get the fix, and when?"
choices:
  - text: "Both, each at its next apply, since both roots call the same module directory"
    correct: true
    why: "A local module is read from disk at every plan; to stage a module change you would pin each root to a module version (a Git tag)."
  - text: "Only staging, because changes go to staging first"
    why: "Nothing in the code says so: both roots read ../modules/service as it is on disk."
  - text: "Neither, until tofu init -upgrade is run"
    why: "A local path module is used as it is; -upgrade matters for registry and Git modules."
```

## Summary

- A workspace is another state for the same root module and the same backend. The code, the database and the credentials stay shared.
- Workspaces fit a temporary copy, such as one for a feature branch. They don't fit environments that need separate credentials and access.
- You ran staging as a workspace first, and saw its state land in prod's database, written with prod's credentials.
- You then gave staging a root module, a database and a user of its own. That user can't open prod's database.
- You moved staging's state by pulling it from the workspace and pushing it into the new root. The addresses matched the code, so the plan was empty.
- Deleting the workspace by force removed only the record. A destroy there would have deleted staging's DNS records.
- You lowered the TTL in staging alone. Its five records were replaced, and prod's plan stayed empty.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Workspace | another state for the same root module and the same backend | Workspaces |
| Environment | in this lab, staging or prod | Workspaces |
| Separate root modules | one root per environment, each with its own backend and calling the same module | Separate root modules |
| State pull | prints the current state | Moving a state |
| State push | writes a state file into the current backend, after checking lineage and serial | Moving a state |
| Lineage | the state's identity | Moving a state |
| TTL | how long a resolver may keep an answer before it must ask again | Part 3 — A change for staging first |
| Replacement | a record is deleted and added again, because it can't be changed in place | Part 3 — A change for staging first |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tofu-infra-environments
```

## Security lens

- With separate roots, the staging credential in `~/.pgpass` opens only `tofu_staging`. Give a continuous integration (CI) runner for staging only that line, and a leaked staging secret can't change prod's state.
- The DNS side still has one Transaction Signature (TSIG) key for both zones. A key per zone, with `update-policy` granting each only its own zone, would separate them on `ns1` too.
- `pg-states` is a quick audit: a workspace you don't expect in `tofu_prod` is a state someone made outside the agreed layout.

## Further consideration

1. Prod and staging repeat two module calls. At ten environments, what would you do about the repetition, and what would you lose?
2. A change works in staging and fails in prod because prod has two meter addresses and staging one. What does that say about how alike staging must be?

## Reference

- [OpenTofu documentation: Managing Workspaces](https://opentofu.org/docs/cli/workspaces/): shared plug-in and module caches, the feature-branch use case, small root modules as the alternative (Concepts)
- [Terraform CHANGELOG, 0.9.0](https://github.com/hashicorp/terraform/blob/v0.9.0/CHANGELOG.md), March 15, 2017, and [0.10.0](https://github.com/hashicorp/terraform/blob/v0.10.0/CHANGELOG.md), August 2, 2017: state environments, renamed to workspaces (Introduction)
- [RFC 1034 §3.6](https://www.rfc-editor.org/rfc/rfc1034.html#section-3.6): the meaning of the TTL, and lowering it before a change (Part 3)
- [OpenTofu documentation: Workspaces](https://opentofu.org/docs/language/state/workspaces/): `terraform.workspace`, when workspaces fit and when not (Introduction, Concepts, Part 1)
- [OpenTofu documentation: tofu workspace](https://opentofu.org/docs/cli/commands/workspace/): `new`, `select`, `list`, `delete -force` (Parts 1 and 2)
- [OpenTofu documentation: pg backend](https://opentofu.org/docs/language/settings/backends/pg/): one row per workspace (Concepts)
- [OpenTofu documentation: tofu state pull](https://opentofu.org/docs/cli/commands/state/pull/) and [tofu state push](https://opentofu.org/docs/cli/commands/state/push/): lineage and serial checks (Concepts, Part 2)
- [PostgreSQL 16 documentation: pg_hba.conf](https://www.postgresql.org/docs/16/auth-pg-hba-conf.html): which user may open which database (Part 2)
- [RFC 1035 §3.2.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-3.2.1): the TTL field of a resource record (Part 3)
