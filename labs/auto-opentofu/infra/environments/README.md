# Staging and prod: workspaces, then a root and a state each

## Before you start

- `tofu-infra-shared-state`: prod's state is row `default` in PostgreSQL's `tofu_prod` database.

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

### What workspaces share

Everything except the state: the code, the backend, its database and its credentials. Anyone who can apply staging can apply prod by forgetting one `workspace select`; the prompt doesn't say which one you are in. The OpenTofu documentation puts it plainly: workspaces are not appropriate for deployments that need separate credentials and access controls.

### Separate root modules

The other way is a root module per environment, `live/` for prod and `envs/staging/` for staging, each with its own `backend` block and each calling the same `modules/service`. Each has its own state in its own place, reachable with its own credentials. The cost is a few lines of repeated module calls; the module itself is still written once.

| | Workspaces | Separate roots |
|---|---|---|
| Code | one root, values picked by `terraform.workspace` | one module, one root per environment |
| State | rows in the same table | wherever each root's backend says |
| Credentials | the same for every environment | one set per environment |
| Mistake to fear | applying in the wrong workspace | forgetting to roll a change out to every root |

### Moving a state

`tofu state pull` prints the current state, as JavaScript Object Notation (JSON), to standard output; `tofu state push <file>` writes a state file into the current backend (OpenTofu documentation, state pull and state push). Pushing into an empty backend keeps the state's `lineage` (its identity) and `serial`. Because the new root calls the module with the same names (`module.portal`, `module.meters`), every address in the moved state matches the code, and the plan is empty.

## Part 1 — Staging as a workspace

### The idea

Turn the fixed values in `live/main.tf` into a map with one entry per workspace, and look the current one up. The `default` entry must hold exactly prod's values, so prod's plan stays empty.

```show
title: One table, two workspaces
text: Step through tofu workspace new and the first staging apply.
simplifies: The state rows are drawn with their serial only; the lock taken around each write is not shown.
tables:
  "tofu_prod: states":
    columns: [id, name, serial]
    rows:
      - ["1", default, "2"]
simulate:
  - caption: "tofu workspace new staging: the pg backend takes the workspace-creation lock and inserts an empty state named staging."
    send:
      - {path: [ctl, sw1, pg], label: "INSERT staging", color: "#e8590c"}
    tables: {"tofu_prod: states": {set: [["3", staging, "0"]]}}
  - caption: "tofu apply in staging: terraform.workspace is staging, so the map gives stg.lab.example. and 10.30.0.x. Six objects to add."
    send:
      - {path: [ctl, sw1, ns1], label: "UPDATE stg.lab.example", color: "#e8590c"}
  - caption: "The new objects are written into staging's row. Row 1, prod, is untouched."
    send:
      - {path: [ctl, sw1, pg], label: "UPDATE row staging", color: "#e8590c"}
    tables: {"tofu_prod: states": {set: [["3", staging, "2"]]}}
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

Prod's plan said `No changes`: the `default` entry gives the module the same values as before. Staging's apply added six objects in `stg.lab.example` and wrote them into a second row of the same table. (The `id` comes from a sequence; a gap, 3 rather than 2, is normal. Your serials depend on how many applies you ran.) The Predict: staging's state is in `tofu_prod`, written as `tofu_prod`. Staging can't be given weaker credentials than prod, or a database of its own, while it is a workspace of the same backend.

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

Make `envs/staging/` a root module of its own, with its backend in database `tofu_staging` as user `tofu_staging`. `pg_hba.conf` on `pg` lets that user open only its own database. Move staging's state there instead of recreating six objects, and make `live/` prod-only again.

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

**Predict.** `tofu workspace delete` normally refuses a workspace whose state still has objects. Why is `-force` right here, and what would `tofu destroy` in that workspace have done instead?

**Task 2.** Pull staging's state, build `envs/staging/`, push the state into it, then make `live/` prod-only and delete the workspace:

```bash on:ctl
cd /root/infra/live
tofu workspace select staging
tofu state pull > /root/infra/staging.tfstate
tofu workspace select default
mkdir -p /root/infra/envs/staging && cd /root/infra/envs/staging
cp /root/infra/live/versions.tf .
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

- `cp versions.tf`: the providers and the `dns` provider's server are the same for both environments.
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

Both plans are empty, so nothing on `ns1` changed: staging's six objects only changed who records them. The Predict: `-force` because the objects must survive; `tofu destroy` in the workspace would have deleted staging's records, and you would have made them again from `envs/staging`. Now try the separation:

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

```show
title: The same module, two plans
text: Step through Plan both environments after the edit.
simplifies: Each plan's refresh is drawn as one query; only the plan summaries are shown.
tables:
  "plans":
    columns: [root, plan]
    rows: []
simulate:
  - caption: "live/: prod's code didn't change, its records match: No changes."
    send:
      - {path: [ctl, sw1, ns1], label: "query lab.example", color: "#1c7ed6"}
    tables: {"plans": {set: [["live (prod)", "No changes"]]}}
  - caption: "envs/staging: ttl = 60 on both calls; every staging record has ttl 300, and the dns provider can't change a TTL in place: each record must be replaced."
    send:
      - {path: [ctl, sw1, ns1], label: "query stg.lab.example", color: "#1c7ed6"}
    tables: {"plans": {set: [["envs/staging", "5 to add, 5 to destroy (replace)"]]}}
```

**Predict.** Which of staging's six objects will its plan touch, and will it change them in place or replace them?

**Task 3.** Set `ttl = 60` on both calls in `envs/staging/main.tf`, run **Plan both environments** in **Tests**, then apply staging:

```bash on:ctl
cd /root/infra/envs/staging
sed -i 's|^  inventory_dir = "/root/infra/out/staging"|&\n  ttl           = 60|' main.tf
cat main.tf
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

The Predict: the two A record sets and the three aliases, and all five are **replaced**, not changed: in the full plan, `ttl` is marked `# forces replacement`. The `dns` provider has no way to update a record in place, so any change to one deletes the record and adds it again (`ns1`'s update log shows a deletion and an addition for each). Between each deletion and its addition, that name didn't resolve in staging. That is fine in staging, and exactly what you want to have seen in staging before the same edit reaches prod. The inventory files aren't touched: their content has no TTL in it.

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

- [OpenTofu documentation: Workspaces](https://opentofu.org/docs/language/state/workspaces/): `terraform.workspace`, when workspaces fit and when not (Concepts, Part 1)
- [OpenTofu documentation: tofu workspace](https://opentofu.org/docs/cli/commands/workspace/): `new`, `select`, `list`, `delete -force` (Parts 1 and 2)
- [OpenTofu documentation: pg backend](https://opentofu.org/docs/language/settings/backends/pg/): one row per workspace (Concepts)
- [OpenTofu documentation: tofu state pull](https://opentofu.org/docs/cli/commands/state/pull/) and [tofu state push](https://opentofu.org/docs/cli/commands/state/push/): lineage and serial checks (Concepts, Part 2)
- [PostgreSQL 16 documentation: pg_hba.conf](https://www.postgresql.org/docs/16/auth-pg-hba-conf.html): which user may open which database (Part 2)
- [RFC 1035 §3.2.1](https://www.rfc-editor.org/rfc/rfc1035#section-3.2.1): the TTL field of a resource record (Part 3)
