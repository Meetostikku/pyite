# Modules: one block of code, called once per service

## Before you start

- `auto-iac-tofu-basics`: providers, resources, `plan` and `apply`, the state file, `for_each` and a `moved` block.
- `auto-iac-tofu-state`: import, drift, and why OpenTofu only manages what is in its state.

## Scenario

Kestrel Water's production names live in the Domain Name System (DNS) zone `lab.example` on `ns1`. Its customer portal has an address record, a `www` alias, and a JavaScript Object Notation (JSON) inventory file that the monitoring system reads. All three are written out by hand in `/root/infra/live/main.tf` on `ctl`, already applied, with the state in a local file. A second service, the meter-reading application programming interface (API), needs exactly the same three things. You write them once, as a module, move the portal into it without touching a single record, and call it again for the meters.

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

Inside the module you refer to an input as `var.name`. Outside, the caller sets it as an argument of the `module` block, and reads an output as `module.portal.fqdn`.

### Addresses change when code moves into a module

OpenTofu identifies every object by its **resource address** in the state: `dns_a_record_set.portal` today. Inside a module called `portal` the same record would be `module.portal.dns_a_record_set.this`. If you only move the code, OpenTofu sees one address gone and a new one wanted, and plans to destroy the old record and create a new one. For a DNS record that is a short outage; for a database it would be data loss.

A `moved` block says "the object at this old address is now at this new one" (OpenTofu documentation, Refactoring). You met it in `auto-iac-tofu-basics` inside one root module; it works across a module boundary too. `tofu plan` then shows `has moved to` and `0 to add, 0 to change, 0 to destroy`.

### A canonical name record

A CNAME (canonical name) record makes one name an alias of another: `www.lab.example` → `portal.lab.example.`, and a resolver follows it to the portal's address (Request for Comments (RFC) 1034 §3.6.2). The target is written with a trailing dot, meaning "fully qualified, don't append the zone". The `hashicorp/dns` provider's `dns_cname_record` makes one, through the same dynamic updates (RFC 2136), signed with the Transaction Signature (TSIG) key, as the A records in `auto-iac-tofu-basics`.

## Part 1 — Writing the module

### The idea

The portal's three resources differ from the meters' only in a few values: the name, the addresses, the aliases. Those become the module's input variables; everything else stays fixed inside it. The aliases are a list, and `for_each` over it makes one CNAME per alias, so a service can have none or several.

```show
title: One module, called with different inputs
text: Step through how a call turns inputs into resources and outputs.
simplifies: The module is drawn as one box beside ctl; OpenTofu reads it from disk, nothing is sent until apply.
stage:
  nodes:
    live: {at: [60, 120], kind: server, label: "root: live/"}
    service: {at: [330, 120], kind: server, label: "modules/service"}
    ns1: {at: [600, 50], kind: server, label: DNS records}
    out: {at: [600, 200], kind: server, label: inventory file}
  links:
    - {live-service: call}
    - service-ns1
    - service-out
tables:
  "module.portal":
    columns: [input or output, value]
    rows: []
simulate:
  - caption: "The root module calls modules/service with three arguments: name, addresses, aliases."
    send:
      - {from: live, to: service, label: "name = portal"}
    tables: {"module.portal": {set: [[name, portal], [addresses, "10.20.0.10"], [aliases, www]]}}
  - caption: "Inputs it doesn't set take the variable's default: zone lab.example., ttl 300."
    tables: {"module.portal": {set: [[zone, "lab.example. (default)"], [ttl, "300 (default)"]]}}
  - caption: "The module's resources use var.name and the rest: one A record set, one CNAME per alias, one file."
    send:
      - {from: service, to: ns1, label: "A portal, CNAME www", color: "#e8590c"}
      - {from: service, to: out, label: "portal.json", color: "#e8590c"}
  - caption: "Its output fqdn goes back to the caller as module.portal.fqdn."
    send:
      - {from: service, to: live, label: "fqdn = portal.lab.example", color: "#2b8a3e"}
    tables: {"module.portal": {set: [[fqdn, "portal.lab.example (output)"]]}}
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

## Part 2 — Moving the portal into the module

### The idea

Replace the three resource blocks in `live/main.tf` with one call, and add a `moved` block for each object. Then the plan must say that nothing will be added or destroyed.

```show
title: Three objects change address, not identity
text: Step through the plan with the moved blocks in place.
simplifies: Only the state's addresses are shown; each object's attributes are unchanged and not drawn.
tables:
  "state (live)":
    columns: [address, object]
    rows:
      - [dns_a_record_set.portal, portal A]
      - [dns_cname_record.portal_www, www CNAME]
      - [local_file.portal_inventory, portal.json]
simulate:
  - caption: "tofu plan reads the moved blocks first and renames the three addresses in its working copy of the state."
    tables:
      "state (live)":
        del: [dns_a_record_set.portal, dns_cname_record.portal_www, local_file.portal_inventory]
        set:
          - [module.portal.dns_a_record_set.this, portal A]
          - ["module.portal.dns_cname_record.alias[\"www\"]", www CNAME]
          - [module.portal.local_file.inventory, portal.json]
  - caption: "It refreshes each object at its new address, from ns1 and the disk, and compares it with the module's code: the same values."
    send:
      - {path: [ctl, sw1, ns1], label: "read portal A, www CNAME", color: "#1c7ed6"}
  - caption: "Nothing to add, change or destroy. apply writes the new addresses into the state, and sends no update to ns1."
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

The Predict: without `moved`, the plan is `3 to add, 0 to change, 3 to destroy`. OpenTofu would delete `portal` and `www` on `ns1` and create them again, and for a moment nobody could resolve the portal. With them, the apply only rewrote the state. Run **DNS updates ns1 applied** in **Tests**: the only lines are the records added when the lab started; nothing was deleted. The check named Baseline watches exactly that line.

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

The Predict: three objects for the meters (`module.meters.dns_a_record_set.this`, `.dns_cname_record.alias["readings"]`, `.local_file.inventory`), nothing for the portal. Each call is its own instance of the module, with its own addresses in the state: `tofu state list` (**What OpenTofu manages (prod)** in **Tests**) shows six objects under two prefixes. A change to the module's code now reaches both services at the next apply, which is the point, and also the risk: `tofu-infra-test` gives the module tests for that reason.

```quiz
question: "A third service needs an MX record that the others don't. What is the cleanest change?"
choices:
  - text: "Give the module an optional input (default: no MX record) and make the record only when it is set"
    correct: true
    why: "Existing callers keep their behaviour because the default makes nothing; the new caller sets the input."
  - text: "Copy the module into a second directory and add the record there"
    why: "Then every fix has to be made twice, which is what the module was for."
  - text: "Add the MX record to the module for everyone"
    why: "The portal and the meters would get records they don't want at the next apply."
```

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

- [OpenTofu documentation: Modules](https://opentofu.org/docs/language/modules/) and [Module blocks](https://opentofu.org/docs/language/modules/syntax/): root and child modules, `source`, arguments, `module.<name>.<output>` (Concepts, Parts 1 and 3)
- [OpenTofu documentation: Input variables](https://opentofu.org/docs/language/values/variables/), [Output values](https://opentofu.org/docs/language/values/outputs/) and [Local values](https://opentofu.org/docs/language/values/locals/) (Part 1)
- [OpenTofu documentation: Refactoring](https://opentofu.org/docs/language/modules/develop/refactoring/): `moved` blocks, moving resources into a module, when to remove them (Concepts, Part 2)
- [OpenTofu documentation: tofu validate](https://opentofu.org/docs/cli/commands/validate/) and [tofu init](https://opentofu.org/docs/cli/commands/init/) (Part 1)
- [hashicorp/dns provider: dns_cname_record](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/resources/dns_cname_record) and [dns_a_record_set](https://registry.terraform.io/providers/hashicorp/dns/latest/docs/resources/dns_a_record_set) (Parts 1 and 3)
- [hashicorp/local provider: local_file](https://registry.terraform.io/providers/hashicorp/local/latest/docs/resources/file) (Part 1)
- [RFC 1034 §3.6.2](https://www.rfc-editor.org/rfc/rfc1034#section-3.6.2): aliases and canonical names (Concepts)
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136): dynamic updates, the API the dns provider uses (Concepts)
