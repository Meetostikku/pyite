# Modules: one block of code, called once per service

## Introduction

**Recap.** `tofu-primer` tells how OpenTofu began as a fork of Terraform and what changes when a team
shares one configuration. This lab is where the team's work starts: the same few resources, needed again and
again.

**What a module is, and the problem it solves.** OpenTofu's documentation calls modules "containers for
multiple resources that are used together" ([OpenTofu: Modules](https://opentofu.org/docs/language/modules/)).
Without them, two services that need the same records are two copies of the same code, and every fix must
be made twice. A module writes those resources once, takes the values that differ as inputs, and is called
once per service. Moving code that already runs into a module has its own problem, because the objects'
addresses change; Part 2 solves it with `moved` blocks, and a fold there tells where that block came from.

**Where it's used today.** Modules are shared as well as written. OpenTofu's public registry keeps an index
file for every module as well as every provider ([registry
design](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20231017-homebrew-like-registry-design.md)), and
GitLab, for example, can store a team's OpenTofu modules in its own registry ([GitLab
docs](https://docs.gitlab.com/user/infrastructure/iac/)).

**Where this lab fits.** This is the first of four steps in the series `tofu-infra`, in the module
`auto-opentofu`, after the readings `tofu-primer` and `tofu-reading-state`. The module you write here is the
one `tofu-infra-shared-state`, `tofu-infra-environments` and `tofu-infra-test` go on using.

## Before you start

- `auto-iac-tofu-basics`: providers, resources, `plan` and `apply`, the state file, `for_each` and a `moved` block.
- `auto-iac-tofu-state`: import, drift, and why OpenTofu only manages what is in its state.
- This module's first reading introduces modules, inputs and outputs. The Concepts section repeats the parts this lab uses.
- Domain Name System (DNS) basics: zones, address (A) records and resolvers.

## Scenario

Kestrel Water's production names live in the Domain Name System (DNS) zone `lab.example` on `ns1`. Its customer portal has an address record, a `www` alias, and a JavaScript Object Notation (JSON) inventory file that the monitoring system reads. All three are written out by hand in `/root/infra/live/main.tf` on `ctl`, already applied, with the state in a local file.

A second service, the meter-reading application programming interface (API), needs exactly the same three things. You write them once, as a module, move the portal into it without touching a single record, and call it again for the meters.

The servers behind these names aren't in the lab: only their names are. The nodes, with their addresses on the lab's local area network (LAN):

| Node | Platform | Role | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13: OpenTofu 1.13, providers `hashicorp/dns` 3.6.2 and `hashicorp/local` 2.9.1 | you work here | `eth1` `192.168.0.10/24` |
| `ctl2` | the same | Sam, a colleague (`tofu-infra-shared-state`) | `eth1` `192.168.0.11/24` |
| `pg` | Alpine: PostgreSQL 16 | OpenTofu's shared state (`tofu-infra-shared-state`) | `eth1` `192.168.0.30/24` |
| `ns1` | Alpine: BIND 9.18 | authoritative for `lab.example` and `stg.lab.example` | `eth1` `192.168.0.53/24` |
| `sw1` | Linux bridge | the lab LAN | |

## Concepts for this lab

### What a module is

Every directory of `.tf` files is a **module**. The one you run `tofu plan` in is the **root module**; `/root/infra/live` is one. A root module can **call** another module with a `module` block, pass it values, and read values back. The called module is a function for infrastructure: inputs in, resources made, outputs out (OpenTofu documentation, Modules).

| Part of a module | Block | Example in this lab |
|---|---|---|
| Inputs | `variable "name" { type = string }` | the service's name, its addresses, its aliases |
| Resources | `resource "dns_a_record_set" "this" { ... }` | the A record set, one alias record per alias, the inventory file |
| Outputs | `output "fqdn" { value = ... }` | the fully qualified domain name (FQDN) |

What does this buy? The copy-and-paste version works until the first fix, which then has to be found and made in every copy. A module gives the fix one home.

The documentation adds a test for whether a module is worth having: it should describe a new idea in your design, built from several resources. If the only name that fits is the name of the resource inside it, skip the module ([OpenTofu: Creating Modules](https://opentofu.org/docs/language/modules/develop/)). "A service, with its name, aliases and inventory entry" passes that test.

Inside the module you refer to an input as `var.name`. Outside, the caller sets it as an argument of the `module` block, and reads an output as `module.portal.fqdn`.

### Addresses change when code moves into a module

OpenTofu identifies every object by its **resource address** in the state: `dns_a_record_set.portal` today. Inside a module called `portal` the same record would be `module.portal.dns_a_record_set.this`. If you only move the code, OpenTofu sees one address gone and a new one wanted, and plans to destroy the old record and create a new one. For a DNS record that is a short outage; for a database it would be data loss.

A `moved` block says "the object at this old address is now at this new one" (OpenTofu documentation, Refactoring). You met it in `auto-iac-tofu-basics` inside one root module; it works across a module boundary too. `tofu plan` then shows `has moved to` and `0 to add, 0 to change, 0 to destroy`.

Why doesn't OpenTofu notice by itself that the two records are the same? Because the address is all it has to go on: it compares the old state with the new code address by address, so a renamed object and a deleted one look alike ([OpenTofu: Refactoring](https://opentofu.org/docs/language/modules/develop/refactoring/)). Guessing would be dangerous when a wrong guess deletes something, so you state the move.

### A canonical name record

A CNAME (canonical name) record makes one name an alias of another: `www.lab.example` → `portal.lab.example.`, and a resolver follows it to the portal's address (Request for Comments (RFC) 1034 §3.6.2). The target is written with a trailing dot, meaning "fully qualified, don't append the zone". The `hashicorp/dns` provider's `dns_cname_record` makes one, through the same dynamic updates (RFC 2136), signed with the Transaction Signature (TSIG) key, as the A records in `auto-iac-tofu-basics`.

Why an alias, and not a second address record with the same address? With two address records, a move of the portal means two edits, and forgetting one leaves the names disagreeing.

RFC 1034 designed the alias so that this can't happen: a name that holds a CNAME should hold no other data, which "ensures that the data for a canonical name and its aliases cannot be different" ([RFC 1034 §3.6.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-3.6.2)). The cost is that rule itself: a name that is an alias can't also carry records of its own.

## Part 1 — Writing the module

### The idea

The portal's three resources differ from the meters' only in a few values: the name, the addresses, the aliases. Those become the module's input variables; everything else stays fixed inside it. The aliases are a list, and `for_each` over it makes one CNAME per alias, so a service can have none or several.

```show
title: One module, called with different inputs
text: "What the root module live/ holds once it calls modules/service: each call is a box of its own, with the module's three resources and its output inside."
simplifies: "The addresses are the ones tofu state list printed after Tasks 2 and 3; each label is shortened to the resource's own name, and the module's variables are left out."
scene:
  type: tree
  from: "tofu-infra-modules, tofu state list and tofu output, OpenTofu 1.13.12, Dec 21 run"
  nodes:
    - {id: live, label: "root module: live/"}
    - {id: portal, parent: live, label: "call: module.portal"}
    - {id: pa, parent: portal, label: "A record: this", hidden: true}
    - {id: pc, parent: portal, label: "alias (CNAME): www", hidden: true}
    - {id: pf, parent: portal, label: "inventory file", hidden: true}
    - {id: po, parent: portal, label: "output: fqdn", hidden: true}
    - {id: meters, parent: live, label: "call: module.meters", hidden: true}
    - {id: ma, parent: meters, label: "A record: this", hidden: true}
    - {id: mc, parent: meters, label: "alias (CNAME): readings", hidden: true}
    - {id: mf, parent: meters, label: "inventory file", hidden: true}
simulate:
  - caption: "The root module calls modules/service once, as portal, and passes three inputs: name = portal, addresses = 10.20.0.10, aliases = www. The zone and the TTL keep their defaults."
    mark: {portal: {text: "name = portal", tone: info}}
  - caption: "Inside the call, the module's resources get addresses under module.portal: module.portal.dns_a_record_set.this, …dns_cname_record.alias[\"www\"] and …local_file.inventory. One alias in the list, so one CNAME."
    add: [pa, pc, pf]
    mark: {pc: {text: "for_each: www", tone: info}}
  - caption: "The module hands one value back: its output fqdn, read by the caller as module.portal.fqdn."
    add: [po]
    mark: {po: {text: portal.lab.example, tone: ok}}
  - caption: "Task 3 calls the same folder again, as meters, with two addresses and the alias readings. Same three resources, under their own prefix: six objects in the state, two calls, one module."
    add: [meters, ma, mc, mf]
    mark: {meters: {text: "name = meters", tone: info}, mc: {text: "for_each: readings", tone: info}}
```

**Task 1.** Create the module in `/root/infra/modules/service`, in three files:

```bash on:ctl
mkdir -p /root/infra/modules/service && cd /root/infra/modules/service
cat > variables.tf <<'TF'
variable "name" {
  description = "The service's host name in the zone, such as portal"
  type        = string
}

variable "zone" {
  description = "The DNS zone, with its trailing dot"
  type        = string
  default     = "lab.example."
}

variable "addresses" {
  description = "The service's IPv4 addresses"
  type        = list(string)
}

variable "aliases" {
  description = "Other names in the zone that point at the service (CNAME records)"
  type        = list(string)
  default     = []
}

variable "ttl" {
  description = "Time to live of every record, in seconds"
  type        = number
  default     = 300
}

variable "inventory_dir" {
  description = "Where the inventory file for the monitoring system is written"
  type        = string
  default     = "/root/infra/out"
}
TF
cat > main.tf <<'TF'
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
  }
}

locals {
  fqdn = "${var.name}.${trimsuffix(var.zone, ".")}"
}

resource "dns_a_record_set" "this" {
  zone      = var.zone
  name      = var.name
  addresses = var.addresses
  ttl       = var.ttl
}

resource "dns_cname_record" "alias" {
  for_each = toset(var.aliases)
  zone     = var.zone
  name     = each.key
  cname    = "${local.fqdn}."
  ttl      = var.ttl
}

resource "local_file" "inventory" {
  filename = "${var.inventory_dir}/${var.name}.json"
  content = jsonencode({
    name      = var.name
    fqdn      = local.fqdn
    addresses = var.addresses
  })
}
TF
cat > outputs.tf <<'TF'
output "fqdn" {
  description = "The service's fully qualified name"
  value       = local.fqdn
}

output "inventory_file" {
  description = "The inventory file written for the monitoring system"
  value       = local_file.inventory.filename
}
TF
tofu init -backend=false
tofu validate
```

| Piece | What it does |
|---|---|
| `variable` with `default` | optional input: a caller may leave it out |
| `variable` without `default` | required input: a call without it is an error |
| `required_providers` in the module | which providers the module needs; the root module configures them (`provider "dns"` stays in `live/versions.tf`) |
| `locals { fqdn = ... }` | a named value computed once and used twice; `trimsuffix` drops the zone's trailing dot |
| `resource "..." "this"` | the usual name for a module's single resource of a type |
| `tofu init -backend=false` | installs the providers from ctl's mirror so `validate` can check the module on its own, with no state |
| `tofu validate` | checks the syntax, the references and the types, without contacting `ns1` |

### What happened

```text
Success! The configuration is valid.
```

`validate` read the three files as one module: `var.name` in `main.tf` refers to the variable in `variables.tf`, and `local_file.inventory` in `outputs.tf` to the resource in `main.tf`. Files in a directory are joined; their names are only for people. Nothing has changed on `ns1`: a module does nothing until a root module calls it.

```quiz
question: "Why does the module declare required_providers but no provider \"dns\" block?"
choices:
  - text: "The caller configures providers once, and every module it calls uses that configuration"
    correct: true
    why: "Provider configuration belongs in the root module; a module says only which providers it needs, so it can be used with any server and any key."
  - text: "The dns provider needs no configuration"
    why: "It needs the update server; live/versions.tf sets it, and the TSIG key comes from the environment."
  - text: "OpenTofu ignores provider blocks inside modules"
    why: "It doesn't ignore them, but a module with its own provider block can't be used with for_each or count, so modules leave it to the caller."
```

The split between naming a provider and configuring it has a practical reason. Each object in the state remembers which provider configuration made it, because OpenTofu needs that configuration again to refresh the object, and to destroy it after its block has left the code.

If the configuration lived inside the module, deleting the module call would delete the means of cleaning up after it. So configurations belong to the root and are shared with the modules below, while each module still declares which provider versions it can work with ([OpenTofu: Providers Within Modules](https://opentofu.org/docs/language/modules/develop/providers/)).

## Part 2 — Moving the portal into the module

### The idea

Replace the three resource blocks in `live/main.tf` with one call, and add a `moved` block for each object. Then the plan must say that nothing will be added or destroyed.

<details class="deeper"><summary>Going deeper: where the moved block came from</summary>

The block came with Terraform 1.1.0 on December 8, 2021. Before it, everyone who used a shared module had to move the objects in their own state by hand after an upgrade ([Terraform changelog, 1.1.0](https://github.com/hashicorp/terraform/blob/v1.1.0/CHANGELOG.md)).

</details>

```show
title: Three objects change address, not identity
text: "Task 2's plan with the moved blocks in place: the same three objects, filed under new names in the state."
simplifies: "The plan is cut to its moved lines and summary; the refresh lines are left out. The table keeps the module.portal. prefix out of the last column."
scene:
  - {type: terminal, host: "root@ctl: /root/infra/live", prompt: "#"}
  - {type: table}
tables:
  "where the state files each object":
    columns: [object, before (top level), "after (in module.portal)"]
    rows:
      - [the portal's address record, dns_a_record_set.portal, "-"]
      - [the www alias, dns_cname_record.portal_www, "-"]
      - [the inventory file, local_file.portal_inventory, "-"]
simulate:
  - caption: "Before the change, the state lists the portal's three objects at the top level of live/."
    run:
      cmd: tofu state list
      out: |
        dns_a_record_set.portal
        dns_cname_record.portal_www
        local_file.portal_inventory
      from: "tofu-infra-modules, OpenTofu 1.13.12, Dec 21 run"
  - caption: "The plan reads the moved blocks first: each old address is the object now at the new one. It says \"has moved to\" three times and asks for nothing on ns1."
    run:
      cmd: tofu plan
      out: |2
          # dns_a_record_set.portal has moved to module.portal.dns_a_record_set.this
          # dns_cname_record.portal_www has moved to module.portal.dns_cname_record.alias["www"]
          # local_file.portal_inventory has moved to module.portal.local_file.inventory
      hl: {"has moved to": info}
      from: "tofu-infra-modules, OpenTofu 1.13.12, README run of Task 2"
    tables:
      "where the state files each object":
        set:
          - [the portal's address record, dns_a_record_set.portal, dns_a_record_set.this]
          - [the www alias, dns_cname_record.portal_www, "dns_cname_record.alias[\"www\"]"]
          - [the inventory file, local_file.portal_inventory, local_file.inventory]
  - caption: "Nothing to add, change or destroy: the objects are the same, so are their values. The apply only rewrites the state."
    run:
      out: "Plan: 0 to add, 0 to change, 0 to destroy."
      hl: {"0 to add, 0 to change, 0 to destroy": ok}
      from: "tofu-infra-modules, OpenTofu 1.13.12, README run of Task 2"
  - caption: "After the apply, the state lists the three objects under module.portal. ns1's update log has no deletion: the records were never touched."
    run:
      cmd: tofu state list
      out: |
        module.portal.dns_a_record_set.this
        module.portal.dns_cname_record.alias["www"]
        module.portal.local_file.inventory
      hl: {"module.portal.": ok}
      from: "tofu-infra-modules, OpenTofu 1.13.12, Dec 21 run"
```

**Predict.** Without the `moved` blocks, what would `tofu plan` propose for the portal, and what would `ns1` see during the apply?

**Task 2.** Rewrite `live/main.tf` to call the module, with a `moved` block per object, then plan and apply:

```bash on:ctl
cd /root/infra/live
cat > main.tf <<'TF'
# Kestrel Water's production services: one module call each.
module "portal" {
  source    = "../modules/service"
  name      = "portal"
  addresses = ["10.20.0.10"]
  aliases   = ["www"]
}

# The portal's three objects were top-level resources before the module existed; these blocks tell OpenTofu
# they are the same objects at their new addresses, so it moves them in the state instead of recreating them.
moved {
  from = dns_a_record_set.portal
  to   = module.portal.dns_a_record_set.this
}

moved {
  from = dns_cname_record.portal_www
  to   = module.portal.dns_cname_record.alias["www"]
}

moved {
  from = local_file.portal_inventory
  to   = module.portal.local_file.inventory
}
TF
tofu init
tofu plan
tofu apply
```

- `source = "../modules/service"`: a local path, relative to this directory. `tofu init` is needed again because the root has a new module call; it records where the module is.
- `module.portal.dns_cname_record.alias["www"]`: the instance of the `for_each` resource for the key `www`.

### What happened

```text
  # dns_a_record_set.portal has moved to module.portal.dns_a_record_set.this
  # dns_cname_record.portal_www has moved to module.portal.dns_cname_record.alias["www"]
  # local_file.portal_inventory has moved to module.portal.local_file.inventory

Plan: 0 to add, 0 to change, 0 to destroy.
```

The Predict: without `moved`, the plan is `3 to add, 0 to change, 3 to destroy`. OpenTofu would delete `portal` and `www` on `ns1` and create them again, and for a moment nobody could resolve the portal.

With them, the apply only rewrote the state. Run **DNS updates ns1 applied** in **Tests**: the only lines are the records added when the lab started; nothing was deleted. The check named Baseline watches exactly that line.

```quiz
question: "You applied the moved blocks. Can you delete them from main.tf now?"
choices:
  - text: "Yes, once every copy of the state that had the old addresses has been applied; keeping them a while is safer for anyone still on old state"
    correct: true
    why: "A moved block only acts when the old address is in the state. In this state it no longer is, but a colleague's state, or another environment's, might still hold it."
  - text: "No, OpenTofu needs them on every run to find the objects"
    why: "After the apply the state holds the new addresses, so a plan without the blocks finds everything."
  - text: "Yes, and the plan will then move the objects back"
    why: "There is nothing to move back to: the old addresses are gone from both the code and the state."
```

## Part 3 — Calling it again

### The idea

The meter-reading service needs the same records with other values: two addresses, and the alias `readings`. That is one more `module` block. The root module can also pass the module's outputs on as its own, so `tofu output` lists every service's name.

```show
title: The second call's updates reach ns1
text: "Live: DNS on ns1's link. Run Task 3 and watch the dynamic updates for the meters arrive."
live:
  link: ns1:eth1
  filter: DNS
simulate:
  - caption: "The plan reads the portal's records again (refresh): queries, no change."
    send:
      - {path: [ctl, sw1, ns1], label: "query portal, www", color: "#1c7ed6"}
  - caption: "apply sends one signed update for the meters' A record set, with both addresses."
    send:
      - {path: [ctl, sw1, ns1], label: "UPDATE meters A", color: "#e8590c"}
      - {path: [ns1, sw1, ctl], label: "NOERROR", color: "#2b8a3e", at: 1.2}
  - caption: "Then one for the readings alias. The inventory file is written on ctl itself, so nothing crosses the LAN for it."
    send:
      - {path: [ctl, sw1, ns1], label: "UPDATE readings CNAME", color: "#e8590c"}
      - {path: [ns1, sw1, ctl], label: "NOERROR", color: "#2b8a3e", at: 1.2}
```

**Predict.** How many objects will the plan add for the meters, and how many will it change for the portal?

**Task 3.** Add the second call and a root output, then apply:

```bash on:ctl
cd /root/infra/live
cat >> main.tf <<'TF'

module "meters" {
  source    = "../modules/service"
  name      = "meters"
  addresses = ["10.20.0.20", "10.20.0.21"]
  aliases   = ["readings"]
}
TF
cat > outputs.tf <<'TF'
output "services" {
  description = "Each service's fully qualified name, from the module's output"
  value = {
    portal = module.portal.fqdn
    meters = module.meters.fqdn
  }
}
TF
tofu init
tofu apply
dig +short @192.168.0.53 meters.lab.example
dig +short @192.168.0.53 readings.lab.example CNAME
```

### What happened

```text
Plan: 3 to add, 0 to change, 0 to destroy.
...
Outputs:

services = {
  "meters" = "meters.lab.example"
  "portal" = "portal.lab.example"
}
```

The Predict: three objects for the meters (`module.meters.dns_a_record_set.this`, `.dns_cname_record.alias["readings"]`, `.local_file.inventory`), nothing for the portal. Each call is its own instance of the module, with its own addresses in the state: `tofu state list` (**What OpenTofu manages (prod)** in **Tests**) shows six objects under two prefixes.

A change to the module's code now reaches both services at the next apply, which is the point, and also the risk: `tofu-infra-test` gives the module tests for that reason.

```quiz
question: "A third service needs an MX record that the others don't. What is the cleanest change?"
choices:
  - text: "Give the module an optional input (default: no MX record) and make the record only when it is set"
    correct: true
    why: "Existing callers keep their behavior because the default makes nothing; the new caller sets the input."
  - text: "Copy the module into a second directory and add the record there"
    why: "Then every fix has to be made twice, which is what the module was for."
  - text: "Add the MX record to the module for everyone"
    why: "The portal and the meters would get records they don't want at the next apply."
```

## Summary

- A module is a directory of code files that works like a function: inputs go in, resources are made, and outputs come back.
- A module is worth having when it describes a new idea in your design, built from several resources. It gives each fix one home.
- You wrote one module for a service's address record, its aliases and its inventory file, and validated it without contacting the name server.
- Providers are configured once, in the root module. A module says only which providers it needs.
- OpenTofu knows an object by its address in the state, so moving code into a module looks like a deletion and a creation. A moved block says that it is the same object.
- You moved the portal's three objects into the module, and the name server saw no deletion.
- You called the same module again for the meters. That added three objects under their own prefix and changed nothing for the portal.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Module | a directory of OpenTofu files, called with inputs and read through outputs | What a module is |
| Root module | the module you run the plan in | What a module is |
| Input variable | a value the caller passes in; without a default, it is required | Part 1 — Writing the module |
| Output | a value the module hands back to its caller | What a module is |
| Local value | a named value computed once inside the module and used again | Part 1 — Writing the module |
| Resource address | the name that identifies each object in the state | Addresses change when code moves into a module |
| Moved block | says that the object at an old address is now at a new one | Addresses change when code moves into a module |
| CNAME record | makes one name an alias of another | A canonical name record |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check tofu-infra-modules
```

## Security lens

- A module runs with the caller's credentials: here, the TSIG key that may change any name in `lab.example`. Read a module's resources before you call it, as you would read a script before running it with sudo.
- A module from outside your team is code you pull in. Pin it to a version (a Git tag or a registry version), never to a moving branch, so a change upstream can't reach production by itself.
- `ns1`'s update log is the record of what changed in DNS. Compare it with the plans that were approved: an update that no plan explains is a change made outside OpenTofu.

## Further consideration

1. The module writes the inventory file on `ctl`'s disk. What happens to it when two people run the same code on two machines, and what would you use instead?
2. When does a module become too generic: at what point is a `module` block with fifteen arguments harder to read than the resources it replaces?

## Reference

- [OpenTofu documentation: Creating Modules](https://opentofu.org/docs/language/modules/develop/): when to write a module, thin wrappers (Concepts)
- [OpenTofu documentation: Providers Within Modules](https://opentofu.org/docs/language/modules/develop/providers/): configurations in the root, requirements in each module, the reference kept in the state (Part 1)
- [Terraform CHANGELOG, 1.1.0](https://github.com/hashicorp/terraform/blob/v1.1.0/CHANGELOG.md), December 8, 2021: moved blocks (Part 2)
- [OpenTofu documentation: Modules](https://opentofu.org/docs/language/modules/) and [Module blocks](https://opentofu.org/docs/language/modules/syntax/): root and child modules, `source`, arguments, `module.<name>.<output>`; modules as "containers for multiple resources that are used together" (Introduction, Concepts, Parts 1 and 3)
- [OpenTofu documentation: Input variables](https://opentofu.org/docs/language/values/variables/), [Output values](https://opentofu.org/docs/language/values/outputs/) and [Local values](https://opentofu.org/docs/language/values/locals/) (Part 1)
- [OpenTofu documentation: Refactoring](https://opentofu.org/docs/language/modules/develop/refactoring/): `moved` blocks, moving resources into a module, when to remove them (Concepts, Part 2)
- [OpenTofu documentation: tofu validate](https://opentofu.org/docs/cli/commands/validate/) and [tofu init](https://opentofu.org/docs/cli/commands/init/) (Part 1)
- [hashicorp/dns provider: dns_cname_record](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/resources/dns_cname_record) and [dns_a_record_set](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/resources/dns_a_record_set) (Parts 1 and 3)
- [hashicorp/local provider: local_file](https://registry.terraform.io/providers/hashicorp/local/latest/docs/resources/file) (Part 1)
- RLRabinowitz, ["Homebrew-like Registry Design"](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20231017-homebrew-like-registry-design.md), OpenTofu RFC: one index file per provider and module (Introduction)
- GitLab, [Infrastructure as Code with OpenTofu and GitLab](https://docs.gitlab.com/user/infrastructure/iac/): storing and using OpenTofu modules (Introduction)
- [RFC 1034 §3.6.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-3.6.2): aliases and canonical names (Concepts)
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html): dynamic updates, the API the dns provider uses (Concepts)
