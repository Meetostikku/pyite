# OpenTofu beyond one folder: providers, shared state, modules, environments and tests

## Before you start

This module starts where two labs of the Networking course stopped, and doesn't teach them again:

- `auto-iac-tofu-basics`: providers and resources, `tofu init`, `plan` and `apply`, the state file,
  `for_each`, a `moved` block and outputs, all against a DNS server.
- `auto-iac-tofu-state`: code against state against reality, `import`, drift found by a plan, and why
  OpenTofu never touches what its state doesn't hold.

It also builds on `sot-primer`: NetBox as the record of how the network should be. The labs here manage
NetBox objects with OpenTofu, next to DNS records and files.

## The big picture

In `auto-iac-tofu-basics` one person ran OpenTofu in one folder on one controller. The code, the state
file and the provider all lived there, and that was fine. Now picture the same code in a team of five, for
two copies of the network, one called staging and one called prod. Questions appear that one folder never
asked. Which provider version does everybody run? Where does the state live, so that five people don't
keep five different records? What stops two of them applying at the same moment? How do you write the
DNS and NetBox resources for a router once and use them for twenty routers? How do you keep staging's
changes away from prod? And how do you know a change works before anyone applies it?

This lesson answers each of those in turn. It has nothing to run; the labs that follow put a controller,
a DNS server, NetBox and a PostgreSQL database in your lab, offline, and you do every step there.

```mermaid
flowchart TD
  P["tofu-primer<br/>(this lesson)"] --> S["tofu-reading-state<br/>backends, locks, drift"]
  S --> M["tofu-infra-modules<br/>one module, called twice"]
  M --> H["tofu-infra-shared-state<br/>state in PostgreSQL, locked"]
  H --> E["tofu-infra-environments<br/>staging and prod"]
  E --> T["tofu-infra-test<br/>tofu test, validate, fmt"]
  T --> X["tofu-troubleshooting<br/>tickets"]
```

## Concepts for this lesson

- **Declarative.** You write the end result you want, not the steps to get there. OpenTofu's
  documentation says its configuration files "describe the end state of your infrastructure".
- **Procedural.** You write the steps, in order, and the computer runs them as written.
- **Provider.** A plug-in that knows one system's API (application programming interface), such as DNS
  updates or NetBox's REST API, and turns OpenTofu's resources into calls to it.
- **Lock file.** `.terraform.lock.hcl`: the exact provider versions a configuration uses, with
  checksums of their packages.
- **State.** OpenTofu's record of which real object belongs to which resource in the code.
- **Backend.** Where the state is kept: a local file by default, or a shared store such as a PostgreSQL
  database.
- **State lock.** A mark on the state that says "someone is changing this now"; while it is held, nobody
  else can write the state.
- **Module.** A folder of OpenTofu files used together. The folder you run `tofu` in is the **root
  module**; a module it calls is a **child module**.
- **Workspace.** One of several named states for the same code and backend.
- **Root module per environment.** Instead of workspaces, a separate folder (with its own backend
  settings) for each environment, each calling the same child modules.

## Declarative against procedural

Think of two ways to tell a decorator what you want in a room. One is a list of steps: "buy two chairs,
carry them in, put them by the window". The other is a picture: "this room has two chairs by the window".
Give the step list to the decorator twice and you get four chairs. Give the picture twice and the second
visit changes nothing, because the room already looks like the picture.

A shell script that sends a DNS update with `nsupdate` is the step list. It adds the record each time it
runs, and if the record already exists, what happens depends on how carefully the script was written. An
OpenTofu configuration is the picture. Each `tofu plan` compares the picture (your code) with its record
of what it built (the state) and with reality (what the provider reads back), and proposes only the
difference. That is why the second `tofu apply` in `auto-iac-tofu-basics` said `No changes`.

The picture also covers removal. Delete a resource block and the next plan proposes to destroy the
object, because the state still holds it and the code no longer asks for it; you saw this in
`auto-iac-tofu-state`. A step list can't do that: a step that is deleted simply stops running, and what
it once made stays.

Ansible sits in between. A playbook is a list of tasks, run in order from top to bottom, but each
module in it checks the desired state first and changes only what differs, which makes most tasks safe
to repeat (`ans-primer`). What a playbook doesn't have is a record of what it made. Remove a task and
Ansible stops touching that file or user; to remove it, you write a task that says `state: absent`.

```show
title: Running each one twice
text: A step-by-step script and an OpenTofu configuration both want the record r1.lab.example on ns1. Each runs twice.
simplifies: One record on one DNS server; how the script's update and OpenTofu's provider talk to ns1 is one arrow each, and the TSIG signature is left out.
stage:
  nodes:
    sh: {at: [60, 50], icon: "📜", label: "add-record.sh"}
    tofu: {at: [60, 230], icon: "🏗", label: OpenTofu}
    ns1: {at: [480, 140], kind: server, label: ns1}
  links: [sh-ns1, tofu-ns1]
tables:
  "r1.lab.example on ns1":
    columns: [run, records]
    rows:
      - [before, "(none)"]
simulate:
  - caption: The script runs its step, add an A record for r1. ns1 now has one.
    send: [{from: sh, to: ns1, label: "add r1 A 10.255.0.1", color: "#e8590c"}]
    tables: {"r1.lab.example on ns1": {set: [["script, run 1", "10.255.0.1"]]}}
  - caption: "The script runs again. It doesn't know what it did last time, so it sends the same step. Whether ns1 ends up with a duplicate, an error or no change depends on what the script remembered to check."
    send: [{from: sh, to: ns1, label: "add r1 A 10.255.0.1", color: "#e8590c"}]
    tables: {"r1.lab.example on ns1": {set: [["script, run 2", "depends on the script"]]}}
  - caption: "OpenTofu plans. Its state is empty and the code asks for r1, so the plan is one + (create). Apply sends one update and records the record in the state."
    send: [{from: tofu, to: ns1, label: "plan + 1, apply", color: "#1c7ed6"}]
    tables: {"r1.lab.example on ns1": {set: [["tofu, run 1", "10.255.0.1"]]}}
  - caption: "OpenTofu runs again. It reads r1 back from ns1, finds code, state and reality the same, and plans nothing. The second run is a no-op by design, not by care."
    send: [{from: tofu, to: ns1, label: "read r1", color: "#1c7ed6"}, {from: ns1, to: tofu, label: "10.255.0.1", color: "#c2255c", at: 0.6}]
    tables: {"r1.lab.example on ns1": {set: [["tofu, run 2", "10.255.0.1 (No changes)"]]}}
```

```quiz
question: "You delete the resource block for r3's DNS record from an OpenTofu configuration and run tofu plan. What does the plan propose?"
choices:
  - text: "To destroy r3's record, because the state still holds it and the code no longer asks for it"
    correct: true
    why: "The configuration is the whole picture. An object in the state with no block in the code is one the picture no longer contains, so the plan removes it."
  - text: "Nothing: OpenTofu only acts on blocks that are in the code"
    why: "That is how a list of steps behaves. OpenTofu compares the code with its state, so a missing block is a change."
  - text: "To recreate r3's record, because a missing block means the record is unknown"
    why: "OpenTofu knows the record from its state; it plans to remove it, not to make it again."
```

## Providers and the lock file

OpenTofu itself knows nothing about DNS or NetBox. In its documentation's words, it "relies on plugins
called providers to interact with cloud providers, SaaS providers, and other APIs", and each provider
"adds a set of resource types and/or data sources". Providers are released separately from OpenTofu,
with their own version numbers, so a configuration must say which ones it needs. It does that in a
`required_providers` block inside the `terraform` block:

```hcl
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
    netbox = {
      source  = "e-breuninger/netbox"
      version = "6.0.1"
    }
  }
}
```

- `dns` and `netbox` are **local names**: what the rest of this configuration calls each provider.
- `source` is the provider's address, `[<HOSTNAME>/]<NAMESPACE>/<TYPE>`. With no hostname it means the
  public registry, `registry.opentofu.org`, so `hashicorp/dns` is `registry.opentofu.org/hashicorp/dns`.
- `version` is a constraint. `"3.6.2"` allows that version only; `">= 3.6"` allows it and anything newer.
  The documentation advises a root module (the folder you run `tofu apply` in) to set both a lowest and a
  highest version, and a module meant for reuse to set only the lowest it is known to work with.

`tofu init` finds a version of each provider that fits its constraint and installs it. Normally it asks
the registry over the internet. In PYITE there is no internet at lab time, so the controller's OpenTofu
configuration file (`/etc/pyite/tofu.rc`, found through the `TF_CLI_CONFIG_FILE` variable) points
`tofu init` at a **filesystem mirror**: a folder in the image that holds exactly `hashicorp/dns` 3.6.2,
`hashicorp/local` 2.9.1 and `e-breuninger/netbox` 6.0.1. A constraint that none of those satisfies fails at
once, which is why every lab pins those versions.

### What the lock file records

A version constraint alone doesn't make two people run the same provider. With `">= 6.0"`, whoever runs
`tofu init` first gets the newest 6.x that exists that day; a colleague who runs it after a new release gets
a newer one. The **dependency lock file** fixes that. `tofu init` writes `.terraform.lock.hcl` next to the
code, and every later `init` reuses the version recorded there, "even if a newer one exists". This is
the entry from the lock file that `pyite/auto`'s mirror was built from (hashes shortened here):

```hcl
provider "registry.opentofu.org/hashicorp/local" {
  version     = "2.9.1"
  constraints = "2.9.1"
  hashes = [
    "h1:ag5Jd1Iw2FlIy7/cvsKp4nZMNZdJc/yhRjfBwAwuOd8=",
    ...
    "zh:...",
  ]
}
```

- `version` is the exact version selected.
- `constraints` are the constraints OpenTofu considered when it chose it.
- `hashes` are checksums of the provider's package. An `h1:` hash is computed from the contents of the
  package, so it fits a zip file, an unpacked folder or a mirror; a `zh:` hash is the checksum of one of
  the official zip files the registry lists. If a downloaded package matches none of them, the install
  fails: someone or something swapped the plug-in.

The documentation says plainly: "You should include this file in your version control repository". Then
an upgrade is a change to a file, reviewed like any other change (`gitops-primer`), not something that
happens to whoever runs `init` on the wrong day. To move to a newer version on purpose, you change the
constraint and run `tofu init -upgrade`, which disregards the recorded selection and picks again. The lock
file covers providers only: OpenTofu "does not remember version selections for remote modules", so a
module from a registry is pinned by an exact `version` in its `module` block.

Change a constraint without `-upgrade`, and OpenTofu refuses to guess. In a PYITE controller, with the
constraint on `hashicorp/local` changed to `">= 2.10.0"`, `tofu plan` answers:

```text
Error: Inconsistent dependency lock file

The following dependency selections recorded in the lock file are
inconsistent with the current configuration:
  - provider registry.opentofu.org/hashicorp/local: locked version selection 2.9.1 doesn't match the updated version constraints ">= 2.10.0"

To update the locked dependency selections to match a changed configuration,
run:
  tofu init -upgrade
```

Read it as: the code now asks for something the lock file doesn't hold. Either the constraint change was
a mistake (put it back) or it was intended (`init -upgrade`, then commit the new lock file). Here
`-upgrade` would still fail, because the mirror has no 2.10; the troubleshooting lab has a ticket of this
kind.

```show
title: Two laptops, one constraint, with and without a lock file
text: Ana and Ben share code that says version >= 6.0 for the NetBox provider. A newer 6.x release comes out between their two inits.
simplifies: Two people and one provider; the registry stands for wherever init installs from, and the hashes are one row.
stage:
  nodes:
    git: {at: [60, 140], icon: "🗂", label: Git repository}
    ana: {at: [380, 40], icon: "👤", label: Ana}
    ben: {at: [380, 240], icon: "👤", label: Ben}
    reg: {at: [700, 140], kind: cloud, label: registry}
  links: [git-ana, git-ben, ana-reg, ben-reg]
tables:
  "provider each one runs":
    columns: [who, version, why]
    rows: []
simulate:
  - caption: "Without a lock file in Git: Ana runs tofu init on Monday and gets the newest version that fits >= 6.0."
    send: [{from: reg, to: ana, label: "6.0.1", color: "#1c7ed6"}]
    tables: {"provider each one runs": {set: [[Ana, "6.0.1", "newest on Monday"]]}}
  - caption: "A newer 6.x is released. Ben runs tofu init on Thursday and gets that one. Same code, two providers: a plan that is clean on Ana's laptop may not be clean on Ben's."
    send: [{from: reg, to: ben, label: "newer 6.x", color: "#e8590c"}]
    tables: {"provider each one runs": {set: [[Ben, "newer 6.x", "newest on Thursday"]]}}
  - caption: "With the lock file: Ana commits .terraform.lock.hcl, which records 6.0.1 and its hashes."
    send: [{from: ana, to: git, label: "commit lock file", color: "#2b8a3e"}]
  - caption: "Ben pulls and runs tofu init. It reuses the version in the lock file, even though a newer one exists, and checks the package against the recorded hashes."
    send: [{from: git, to: ben, label: "lock: 6.0.1", color: "#2b8a3e"}, {from: reg, to: ben, label: "6.0.1", color: "#1c7ed6", at: 0.6}]
    tables: {"provider each one runs": {set: [[Ben, "6.0.1", "from the lock file"]]}}
  - caption: "Both run the same plug-in. Moving to the newer release is now a deliberate change: tofu init -upgrade, and a lock file diff in a pull request."
```

```quiz
question: "Ben's tofu init fails: the provider package doesn't match any of the checksums recorded in the lock file. The version number is the one in the lock file. What does that tell him?"
choices:
  - text: "The package he was given is not the one the team locked, even though its version number is the same, so he should find out where it came from before going on"
    correct: true
    why: "The hashes identify the package itself. A different package under the same version is exactly what the check is there to catch."
  - text: "The lock file is out of date, so he should delete it and run init again"
    why: "That throws away the check that just worked; the new lock file would trust whatever package was there."
  - text: "His version constraint is too loose"
    why: "The constraint chose the right version; the failure is about the package's contents, not its number."
```

## State as the shared record

`auto-iac-tofu-state` showed what the state is for: it ties each resource in the code to one real object,
so OpenTofu knows that `dns_a_record_set.router["r2"]` *is* the record `r2.lab.example.` on ns1. The
documentation calls this mapping the primary purpose of state. In that lab the state was a file,
`terraform.tfstate`, in the folder you worked in. For one person that is fine.

For two people it breaks. Ana and Ben each have a copy of the repository, and each has run `tofu apply`
from their own laptop. Each laptop now has its own `terraform.tfstate`, and the two disagree. Ana's says she
made the record for r4; Ben's has never heard of it. When Ben adds r5 and applies, his plan is computed
from his state, and in the worst case it proposes to make Ana's object a second time, or to remove
something she made. The documentation's answer is that "Remote state is the recommended solution to this
problem": keep the state in one shared place, a **backend**, that everyone's OpenTofu reads and writes.

A shared record raises the next problem. If Ana and Ben apply at the same second, both read the state, both
plan, and both write it back; the second write overwrites the first, and the state forgets what Ana did.
So a backend that supports it takes a **state lock** before any operation that could write the state.
While Ana holds it, Ben's OpenTofu stops with an error instead of going on. This is the error from a PYITE
trial, with the state in PostgreSQL and a second `tofu plan` started while an apply was waiting for its
`yes`:

```text
Error: Error acquiring the state lock

Error message: Workspace is already locked: default
Lock Info:
  ID:        b1f50468-0572-735f-93b9-25a19f39d4c9
  Path:
  Operation: OperationTypePlan
  Who:       root@a2c990c6d49a
  Version:   1.13.12
  Created:   2026-12-19 04:06:43.433985877 +0000 UTC
  Info:
```

- `Workspace is already locked: default`: someone holds the lock on the state named `default`.
- `ID` is the lock's own identifier, the one `tofu force-unlock` would need.
- `Operation`, `Who`, `Version` and `Created` say what the holder is doing, as which user on which host,
  with which OpenTofu, since when. That is enough to walk over and ask.

Ben can also ask OpenTofu to wait: `-lock-timeout=60s` makes it retry for up to that long before giving up.
The lab `tofu-infra-shared-state` uses the `pg` backend, which keeps the state in a PostgreSQL database
and locks it there; the next reading, `tofu-reading-state`, takes it apart.

Two more facts about state matter as soon as it is shared. It holds every attribute of every resource,
and the documentation warns that it "can contain sensitive data", such as an initial password, so access
to the backend is access to those secrets. And an output marked `sensitive = true` is hidden on screen
but still recorded in the state in clear text.

```show
title: Two people, one record
text: Ana and Ben change the same network. First each keeps a local state file, then both use one shared, locked backend.
simplifies: Two people and one change each; the DNS server and NetBox stand behind "network", and planning is one step.
stage:
  nodes:
    ana: {at: [60, 40], icon: "👤", label: "Ana"}
    ben: {at: [60, 260], icon: "👤", label: "Ben"}
    db: {at: [380, 150], icon: "🗄", label: "shared state (pg)"}
    net: {at: [700, 150], kind: cloud, label: network}
  links: [ana-db, ben-db, ana-net, ben-net]
tables:
  "what each record says":
    columns: [record, knows about]
    rows:
      - ["Ana's laptop", "r1 to r4"]
      - ["Ben's laptop", "r1 to r3"]
simulate:
  - caption: "Local state: Ana added r4 last week from her laptop. Ben's state file has never heard of it."
    send: [{from: ana, to: net, label: "apply r4", color: "#e8590c"}]
  - caption: "Ben plans from his own file. To his OpenTofu, r4 doesn't exist, so it tries to create the NetBox device r4 a second time. NetBox refuses a second device with that name in the same site, and Ben's apply fails halfway."
    send: [{from: ben, to: net, label: "create device r4", color: "#c92a2a", drop: "name taken"}]
  - caption: "Shared state: both now init against one backend. There is one record, and it knows r1 to r4."
    send: [{from: ana, to: db, label: "state", color: "#1c7ed6"}, {from: ben, to: db, label: "state", color: "#1c7ed6"}]
    tables: {"what each record says": {del: ["Ana's laptop", "Ben's laptop"], set: [["pg backend", "r1 to r4"]]}}
  - caption: "Ana starts an apply. Her OpenTofu takes the state lock before it reads the state."
    send: [{from: ana, to: db, label: "lock", color: "#2b8a3e"}]
    ports: {db:ana: {text: locked, tone: warn}}
  - caption: "Ben starts an apply a second later. His OpenTofu can't take the lock and stops with Error acquiring the state lock, naming Ana's operation."
    send: [{from: ben, to: db, label: "lock?", color: "#c92a2a", drop: "already locked"}]
  - caption: "Ana's apply writes the new state and releases the lock. Ben runs again (or waited with -lock-timeout), plans from the state Ana just wrote, and sees her change."
    send: [{from: ana, to: db, label: "write, unlock", color: "#2b8a3e"}, {from: ben, to: db, label: "lock", color: "#2b8a3e", at: 0.6}]
    ports: {db:ana: null, db:ben: {text: locked, tone: warn}}
```

```quiz
question: "Ben's apply stops with Error acquiring the state lock. The lock information names Ana, an apply, started two minutes ago. What should he do?"
choices:
  - text: "Wait for Ana's apply to finish (or rerun with -lock-timeout), then plan again from the state she wrote"
    correct: true
    why: "The lock is doing its job: Ana is writing the state now. Planning after she finishes means Ben's plan includes her change."
  - text: "Run tofu force-unlock with the lock's ID so he can carry on"
    why: "That makes two writers at once, the very thing the lock prevents. Force-unlock is for your own lock that wasn't released, not someone else's that is in use."
  - text: "Rerun with -lock=false, since his change touches different routers"
    why: "Both applies still write the whole state; the second write can drop the first one's record whatever the routers are."
```

## Modules: inputs, outputs, and one definition used many times

Every router in the labs needs the same few things: a DNS record for its loopback, and in NetBox a device
and its addresses. Written out per router, that is the same blocks with different names, repeated, and a
fix made to one copy is missed in another. A **module** is the fix: "containers for multiple resources
that are used together", in one folder, called as often as needed.

A module behaves like a function. **Input variables** are its parameters; a variable with no `default`
must be given by the caller. **Outputs** are its return values, which the caller reads as
`module.<NAME>.<OUTPUT>`. The documentation's standard layout for a minimal module is three files,
`main.tf`, `variables.tf` and `outputs.tf`, and a module used only inside one repository goes under
`modules/`. Here is a small one, adapted for this lesson from the labs' design (the labs write their own):

```hcl
# modules/router/variables.tf
variable "name" {
  description = "The router's name, e.g. r1"
  type        = string
}
variable "loopback" {
  description = "The router's loopback address"
  type        = string
}

# modules/router/main.tf
resource "dns_a_record_set" "loopback" {
  zone      = "lab.example."
  name      = var.name
  addresses = [var.loopback]
  ttl       = 300
}

# modules/router/outputs.tf
output "fqdn" {
  value = "${var.name}.lab.example"
}
```

And the root module calls it twice:

```hcl
module "r1" {
  source   = "./modules/router"
  name     = "r1"
  loopback = "10.255.0.1"
}
module "r2" {
  source   = "./modules/router"
  name     = "r2"
  loopback = "10.255.0.2"
}
output "names" {
  value = [module.r1.fqdn, module.r2.fqdn]
}
```

- `module "r1"` names this call. Each call is a separate copy with its own resources.
- `source` says where the module's files are; `./` means a folder in this repository. After adding or
  changing a `module` block you run `tofu init` again, so OpenTofu installs the module.
- `name` and `loopback` set the module's input variables for this call.
- The resources get addresses with the call's name in front: `module.r1.dns_a_record_set.loopback` and
  `module.r2.dns_a_record_set.loopback`. That is what `tofu state list` shows.

`count` and `for_each` work on a module too, so one block can call it once per router in a map, as
`auto-iac-tofu-basics` did for a single resource. The documentation also gives a warning: a module
should "raise the level of abstraction", modelling one idea built from several resources. A module that
only wraps one resource type, under that resource's name, adds a folder and nothing else.

### Moving existing objects into a module

Refactoring changes addresses, and to OpenTofu a new address is a new object. In a PYITE trial, a file
first made as `local_file.r1` and then moved into a module called `r1` gave this plan:

```text
  # local_file.r1 will be destroyed
  # (because local_file.r1 is not in configuration)
  ...
  # module.r1.local_file.this will be created
  ...
Plan: 2 to add, 0 to change, 1 to destroy.
```

For a file that is harmless. For a DNS record it is a moment with no record; for a NetBox device it is a
new device with a new number and none of its history. The `moved` block you met in `auto-iac-tofu-basics`
works across module boundaries too:

```hcl
moved {
  from = local_file.r1
  to   = module.r1.local_file.this
}
```

With it, the same trial planned `# local_file.r1 has moved to module.r1.local_file.this` and
`Plan: 1 to add, 0 to change, 0 to destroy.` (the one add being r2's new file). The documentation strongly
recommends keeping `moved` blocks once they are written, since anyone whose state still has the old
address needs them.

```show
title: A refactor into a module, with and without moved
text: The root module had local_file.r1. It is rewritten as module r1 and module r2, both calling modules/router_file.
simplifies: Two files and one module; the plans are the ones from the PYITE trial, cut to their summary lines.
stage:
  nodes:
    code: {at: [60, 140], icon: "📝", label: "new code"}
    tofu: {at: [360, 140], icon: "🏗", label: tofu plan}
    st: {at: [660, 140], icon: "🗄", label: state}
  links: [code-tofu, tofu-st]
tables:
  "state addresses":
    columns: [address, object]
    rows:
      - [local_file.r1, "./out/r1.conf"]
simulate:
  - caption: "The code now asks for module.r1.local_file.this and module.r2.local_file.this. The state holds only local_file.r1."
    send: [{from: code, to: tofu, label: "2 module calls", color: "#1c7ed6"}, {from: st, to: tofu, label: "local_file.r1", color: "#c2255c", at: 0.6}]
  - caption: "Without a moved block, the addresses don't match. The plan destroys local_file.r1 and creates both module files: 2 to add, 1 to destroy. r1's file would vanish and come back."
    ports: {tofu:st: {text: "2 add, 1 destroy", tone: bad}}
  - caption: "With moved from local_file.r1 to module.r1.local_file.this, OpenTofu re-files the existing object under its new address. No destroy."
    ports: {tofu:st: {text: "1 add, 0 destroy", tone: ok}}
    tables: {"state addresses": {del: [local_file.r1], set: [[module.r1.local_file.this, "./out/r1.conf (same object)"]]}}
  - caption: "Apply creates only r2's file. tofu state list shows module.r1.local_file.this and module.r2.local_file.this."
    send: [{from: tofu, to: st, label: "write state", color: "#2b8a3e"}]
    tables: {"state addresses": {set: [[module.r2.local_file.this, "./out/r2.conf (new)"]]}}
```

```quiz
question: "The module router is called as module \"r1\". What is the address of its DNS record in the state, and how does the root module read its fqdn output?"
choices:
  - text: "module.r1.dns_a_record_set.loopback, and module.r1.fqdn"
    correct: true
    why: "Resources inside a module are addressed with the call's name in front, and a module's outputs are read as module.<call name>.<output name>."
  - text: "dns_a_record_set.loopback, and var.fqdn"
    why: "That address would be a resource in the root module itself; and var. reads the current module's own input variables, not another module's outputs."
  - text: "router.dns_a_record_set.loopback, and router.fqdn"
    why: "The folder name doesn't appear in addresses; the name of the module block does, so two calls to one folder never collide."
```

## Environments: workspaces or separate roots

Staging is where a change is tried before it reaches prod. Both should be built from the same code, or
staging proves nothing about prod. But each needs its own values (prod's addresses, staging's addresses)
and above all its own state: an apply aimed at staging must never touch prod's record. OpenTofu offers two
ways.

**Workspaces.** A backend can hold several named states for one configuration. Every configuration
starts with one, `default`, which can't be deleted; `tofu workspace new staging` makes another and selects
it, and `tofu workspace select prod` switches. The code can read the current name as
`terraform.workspace` and pick values with it. The pg backend keeps one row per workspace: in a PYITE trial,
its table had a `default` row and a `staging` row after `tofu workspace new staging`. The
documentation describes workspaces as "technically equivalent to renaming your state file", and that is
both their charm and their limit. The selected workspace is remembered only in your working folder, so it
is easy to forget which one you are in. And all of them sit in one backend, behind the same credentials.

**Separate root modules.** One folder per environment, for example `envs/staging` and `envs/prod`. Each
has its own backend settings, its own variable values and a few `module` blocks that call the shared
modules in `modules/`. Prod's folder can point at a different database, with different credentials that
only the prod pipeline holds.

The documentation is clear about the choice. Workspaces suit "a parallel, distinct copy of a set of
infrastructure to test a set of changes", such as a short-lived copy for a branch. But "Workspaces are not
appropriate for system decomposition or deployments requiring separate credentials and access controls":
for that it recommends exactly the second pattern, re-usable modules called from a separate configuration
per deployment. That is why, in `tofu-infra-environments`, prod gets its own root and its own state.

```show
title: Staging and prod, two ways
text: One set of modules, two environments. First as two workspaces in one backend, then as two root modules with their own backends.
simplifies: Two environments and one change; the modules folder, the network and the credentials are drawn as single boxes.
stage:
  nodes:
    eng: {at: [60, 140], icon: "👤", label: engineer}
    ws: {at: [380, 40], icon: "🗄", label: "1 backend, 2 workspaces"}
    stg: {at: [380, 240], icon: "🗄", label: "staging backend"}
    prd: {at: [700, 240], icon: "🔒", label: "prod backend"}
  links: [eng-ws, eng-stg, stg-prd]
tables:
  "where the apply went":
    columns: [setup, selected, wrote]
    rows: []
simulate:
  - caption: "Workspaces: the engineer tested in staging yesterday, then switched to prod to check something, and is still in prod today."
    send: [{from: eng, to: ws, label: "workspace select prod", color: "#1c7ed6"}]
  - caption: "Today's staging change is applied. Nothing in the command says prod; the selected workspace does. The change lands in prod's row, behind the same credentials as staging."
    send: [{from: eng, to: ws, label: "tofu apply", color: "#c92a2a"}]
    tables: {"where the apply went": {set: [[workspaces, "prod (forgotten)", "prod's state"]]}}
  - caption: "Separate roots: the engineer runs tofu apply in envs/staging. That folder's backend is the staging database, whatever was done yesterday."
    send: [{from: eng, to: stg, label: "apply in envs/staging", color: "#2b8a3e"}]
    tables: {"where the apply went": {set: [["separate roots", "envs/staging folder", "staging's state"]]}}
  - caption: "Prod's root points at another database with other credentials, held only by the prod pipeline. From the staging folder, prod can't be written at all."
    send: [{from: stg, to: prd, label: "no access", color: "#c92a2a", drop: "other credentials"}]
```

```quiz
question: "Prod must be changed only by the release pipeline, never from an engineer's laptop. Which setup lets you enforce that?"
choices:
  - text: "A separate root module for prod with its own backend and credentials, held only by the pipeline"
    correct: true
    why: "Separate access needs separate backends. The documentation says workspaces are not appropriate for deployments requiring separate credentials and access controls."
  - text: "A prod workspace, with a note in the README not to select it"
    why: "Every workspace is in the same backend behind the same credentials; anyone who can write staging's state can select prod and write it."
  - text: "Either: workspaces and separate roots isolate equally"
    why: "Workspaces separate the state rows, not who may write them."
```

## Testing a configuration with tofu test

`tofu validate` checks that the code is "syntactically valid and internally consistent", without
contacting any provider or backend. `tofu fmt -check` exits non-zero if any file isn't in the standard
layout. Both are quick and belong in every pipeline (`auto-cicd`). Neither says whether the code does
what you meant: that r1's name comes out as `r1.lab.example`, or that a module refuses an empty address.

`tofu test` does. It runs test files named `*.tftest.hcl` (or `*.tofutest.hcl`), next to the code or in
a `tests` folder. Each file holds `run` blocks, and each `run` is one test case:

```hcl
# tests/router.tftest.hcl
run "names_follow_the_zone" {
  command = plan

  assert {
    condition     = module.r1.fqdn == "r1.lab.example"
    error_message = "r1's name is not in lab.example."
  }
}

run "empty_loopback_is_refused" {
  command = plan
  module {
    source = "./modules/router"
  }
  variables {
    name     = "rx"
    loopback = ""
  }
  expect_failures = [var.loopback]
}
```

- `command = plan` makes the run plan only. The default is `apply`: the test creates real objects and,
  when the file is done, destroys what it made. Against a lab DNS server that is fine; against prod it is
  not, which is why tests run against a test target.
- An `assert` has a `condition`, which must be true for the test to pass, and an `error_message` shown
  when it isn't. The condition can read resources, variables, outputs and modules of the code under test.
- `module { source = ... }` points a run at a different module, here the child module itself.
- `variables` sets input values for this run.
- `expect_failures` turns a failure into the expected result: here the module's `loopback` variable
  must have a `validation` block that rejects an empty string, and the run passes only if it does.

In a PYITE trial, a file with two runs like these printed:

```text
main.tftest.hcl... pass
  run "plan_has_name"... pass
  run "empty_content_rejected"... pass

Success! 2 passed, 0 failed.
```

Tests can also replace a provider with `mock_provider`, or one resource with `override_resource`, so a
test needs no real system at all; `tofu-infra-test` sticks to plans against the lab's own targets.

```show
title: One tofu test file, two runs
text: The test file checks the router module two ways. The second run expects a validation failure.
simplifies: Plans only, so nothing is created; the module's validation block is shown as one check.
stage:
  nodes:
    t: {at: [60, 140], icon: "🧪", label: router.tftest.hcl}
    tofu: {at: [380, 140], icon: "🏗", label: tofu test}
    mod: {at: [700, 140], icon: "📦", label: modules/router}
  links: [t-tofu, tofu-mod]
tables:
  "results":
    columns: [run, result]
    rows: []
simulate:
  - caption: "tofu test reads the file and starts the first run, names_follow_the_zone, as a plan."
    send: [{from: t, to: tofu, label: "run 1: plan", color: "#1c7ed6"}, {from: tofu, to: mod, label: "plan r1", color: "#1c7ed6", at: 0.6}]
  - caption: "The plan knows module.r1.fqdn is r1.lab.example, so the assert's condition is true. Pass."
    send: [{from: mod, to: tofu, label: "fqdn = r1.lab.example", color: "#c2255c"}]
    tables: {"results": {set: [[names_follow_the_zone, pass]]}}
  - caption: "The second run plans the module with an empty loopback. The variable's validation rejects it, which is the failure expect_failures names. Pass."
    send: [{from: tofu, to: mod, label: "loopback = \"\"", color: "#e8590c", drop: "validation"}]
    tables: {"results": {set: [[empty_loopback_is_refused, "pass (failed as expected)"]]}}
  - caption: "Someone later deletes the validation block. The second run now plans cleanly, the expected failure doesn't happen, and the run fails. The test caught the lost check before any apply."
    tables: {"results": {set: [[empty_loopback_is_refused, "fail"]]}}
```

```quiz
question: "A run block has no command line at all. What does tofu test do for it?"
choices:
  - text: "An apply: it creates the objects, checks the asserts, and destroys what it made when the file is done"
    correct: true
    why: "The default command is apply. That is what lets an assert read values only known after creation, and why it must point at a test target."
  - text: "A plan, because tests never change anything"
    why: "Only command = plan stops at the plan; without it the run applies for real."
  - text: "Only validate, like tofu validate"
    why: "tofu validate checks the code without providers; tofu test runs plans or applies through them."
```

## OpenTofu or Ansible?

Both tools manage infrastructure from text files in Git, and both can push a router configuration, so the
question comes up in every team. OpenTofu's documentation draws the line like this: "Configuration
management tools install and manage software on a machine that already exists", while "OpenTofu is not a
configuration management tool"; it works at the level of the datacenter and the services around it. A
useful way to put it for a network team:

| The job | Better fit | Why |
|---|---|---|
| Records and objects in an API that must exist, change and later be deleted: DNS records, NetBox devices and prefixes, cloud networks | OpenTofu | The state remembers what it made, so removal is part of the plan, and the plan shows every change before it happens |
| Software and settings on a machine that already exists: packages, users, a configuration file, a service | Ansible | Tasks run in order on hosts from an inventory; modules check and change one setting at a time |
| A router's running configuration, pushed and checked in steps | Ansible (`ans-play-network`, `auto-iac-templates`) | Ordered steps with checks between them; a router is a machine that already exists |
| Both from the same data | Both, reading one file (`auto-iac-pipeline`) or NetBox (`auto-sot`) | One source of truth, two tools each doing its own part |

The documentation adds that OpenTofu "is not mutually exclusive with other systems". The pattern in the
labs is common: OpenTofu makes the objects exist (a DNS name, a NetBox device), and Ansible configures
what runs on them.

```mermaid
flowchart TD
  Q{"Does the thing need a<br/>record of what was made,<br/>so it can be removed later?"}
  Q -- "yes: API objects" --> T["OpenTofu<br/>(plan, state)"]
  Q -- "no: settings on an<br/>existing machine" --> A["Ansible<br/>(tasks, inventory)"]
  T --> B["both read one source<br/>of truth"]
  A --> B
```

```quiz
question: "A team wants to create twenty prefixes in NetBox for a new site, and remove them again if the site is cancelled. Which tool fits, and why?"
choices:
  - text: "OpenTofu, because its state records the twenty prefixes it made, so cancelling the site is deleting the code and applying the plan"
    correct: true
    why: "Objects in an API that must later be removed are what state is for; the plan lists every prefix it will remove before it does."
  - text: "Ansible, because NetBox is a server that already exists"
    why: "NetBox the server exists, but the prefixes are objects in its API; removing them with Ansible needs a second playbook that lists each one with state: absent."
  - text: "Either: they keep the same records"
    why: "Ansible keeps no record of what a playbook made; OpenTofu's state is that record."
```

## Check your understanding

1. A colleague's `tofu init` picked a newer provider than yours, from the same code. What was missing
   from the repository, and what does adding it change?

   <details class="deeper"><summary>Answer</summary>

   The dependency lock file, `.terraform.lock.hcl`. With it committed, every `init` reuses the recorded
   version and checks the package's hashes; a newer version arrives only through `init -upgrade` and a
   reviewed change to the lock file.

   </details>

2. Why isn't a state file in each engineer's working folder enough for a team, even if everyone is
   careful?

   <details class="deeper"><summary>Answer</summary>

   Each file records only what was applied from that laptop, so each engineer plans from a different
   picture of what exists. A shared backend gives one record, and its lock stops two writes at once.

   </details>

3. You move a resource into a new module and the plan shows one destroy and one create for the same
   object. What do you add?

   <details class="deeper"><summary>Answer</summary>

   A `moved` block from the old address to the new one (`module.<name>.<type>.<name>`). The plan then
   re-files the object under its new address without destroying it.

   </details>

4. When are workspaces the right tool, and when are separate root modules?

   <details class="deeper"><summary>Answer</summary>

   Workspaces fit a short-lived, parallel copy of the same infrastructure, such as one for testing a branch.
   Environments that need separate credentials and access, such as staging and prod, get separate root
   modules with their own backends, calling the same modules.

   </details>

5. What can `tofu test` catch that `tofu validate` can't?

   <details class="deeper"><summary>Answer</summary>

   Whether the code does what was meant: values in the plan or after apply (an assert on a name), and
   checks that must fail (`expect_failures` on a variable's validation). Validate only checks that the code
   is well formed and consistent.

   </details>

## Where you'll see this

- `tofu-reading-state`: what a state snapshot holds, the pg backend's table and advisory locks, lock
  errors, moving state into a backend, drift, and secrets in state.
- `tofu-infra-modules`: the DNS and NetBox resources factored into one module with inputs and outputs,
  called twice, with `moved` blocks so nothing is recreated.
- `tofu-infra-shared-state`: the state moved into PostgreSQL with the `pg` backend; two applies at once,
  and the second waits on the lock.
- `tofu-infra-environments`: staging and prod from the same modules, workspaces against separate roots,
  and why prod gets its own state.
- `tofu-infra-test`: `tofu test` with assertions on the plan, `validate` and `fmt -check`; a broken
  variable makes a test fail.
- `tofu-troubleshooting`: tickets with hidden faults in locks, the lock file and plans.
- `auto-iac-tofu-basics`, `auto-iac-tofu-state`, `auto-iac-pipeline`: OpenTofu's first steps in the
  Networking course.

## Reference

- [OpenTofu: What is OpenTofu?](https://opentofu.org/docs/intro/): configuration files "describe the end state of your infrastructure"; providers; plan and apply (declarative against procedural).
- [OpenTofu: Providers](https://opentofu.org/docs/language/providers/): providers are plug-ins, each "adds a set of resource types and/or data sources", distributed separately, installed by `tofu init` (providers).
- [OpenTofu: Provider Requirements](https://opentofu.org/docs/language/providers/requirements/): `required_providers`, local names, the source address format and `registry.opentofu.org`, version constraints and the advice for root and reusable modules (providers).
- [OpenTofu: Dependency Lock File](https://opentofu.org/docs/language/files/dependency-lock/): what `.terraform.lock.hcl` records (`version`, `constraints`, `hashes`), `h1:` and `zh:`, reuse of the recorded version, `-upgrade`, checksum mismatch, "include this file in your version control repository", modules not locked (the lock file).
- [OpenTofu: CLI configuration file](https://opentofu.org/docs/cli/config/config-file/): `provider_installation`, `filesystem_mirror`, `TF_CLI_CONFIG_FILE` (the PYITE mirror).
- [OpenTofu: tofu init](https://opentofu.org/docs/cli/commands/init/): installing providers and modules, writing the lock file, `-upgrade` (providers; modules).
- [OpenTofu: State](https://opentofu.org/docs/language/state/) and [Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/): mapping configuration to real objects; "Remote state is the recommended solution to this problem" (state as the shared record).
- [OpenTofu: Remote State](https://opentofu.org/docs/language/state/remote/): a local file in a team, shared remote state (state as the shared record).
- [OpenTofu: State Locking](https://opentofu.org/docs/language/state/locking/): locking before writes, force-unlock only for your own failed unlock, "multiple writers" (state as the shared record).
- [OpenTofu: Sensitive Data in State](https://opentofu.org/docs/language/state/sensitive-data/): state "can contain sensitive data" (state as the shared record).
- [OpenTofu: Output Values](https://opentofu.org/docs/language/values/outputs/): outputs as return values, `module.<MODULE NAME>.<OUTPUT NAME>`, sensitive outputs still in the state (state; modules).
- [OpenTofu: plan](https://opentofu.org/docs/cli/commands/plan/) and [apply](https://opentofu.org/docs/cli/commands/apply/): `-lock`, `-lock-timeout` (state as the shared record).
- [OpenTofu: pg backend](https://opentofu.org/docs/language/settings/backends/pg/): state in PostgreSQL with locking, one row per workspace (state; environments).
- [OpenTofu: Modules](https://opentofu.org/docs/language/modules/), [Module Blocks](https://opentofu.org/docs/language/modules/syntax/), [Creating Modules](https://opentofu.org/docs/language/modules/develop/), [Standard Module Structure](https://opentofu.org/docs/language/modules/develop/structure/) and [Refactoring](https://opentofu.org/docs/language/modules/develop/refactoring/): modules as "containers for multiple resources that are used together", root and child modules, `source`, re-running `init`, `count` and `for_each`, addresses inside modules, "raise the level of abstraction" and thin wrappers, `main.tf`/`variables.tf`/`outputs.tf` and `modules/`, `moved` across modules and keeping old `moved` blocks (modules).
- [OpenTofu: Input Variables](https://opentofu.org/docs/language/values/variables/): `type`, `default` making a variable optional, `validation` with `condition` and `error_message` (modules; testing).
- [OpenTofu: Workspaces (language)](https://opentofu.org/docs/language/state/workspaces/) and [Workspaces (CLI)](https://opentofu.org/docs/cli/workspaces/): `default`, `terraform.workspace`, "not appropriate for system decomposition or deployments requiring separate credentials and access controls", the use case of a parallel copy for testing, separate configurations with re-usable modules, "technically equivalent to renaming your state file", the selected workspace kept in `.terraform` (environments).
- [OpenTofu: tofu test](https://opentofu.org/docs/cli/commands/test/): test file names and the `tests` folder, `run`, `command` (default `apply`), `assert`, `expect_failures`, `variables`, `module` in a run, `mock_provider`, `override_resource`, destroying what a test created (testing).
- [OpenTofu: tofu validate](https://opentofu.org/docs/cli/commands/validate/) and [tofu fmt](https://opentofu.org/docs/cli/commands/fmt/): "syntactically valid and internally consistent", no remote services; `-check` exit status (testing).
- [OpenTofu vs. Chef, Puppet, etc.](https://opentofu.org/docs/intro/vs/chef-puppet/) and [OpenTofu vs. Alternatives](https://opentofu.org/docs/intro/vs/): configuration management against OpenTofu, "not mutually exclusive with other systems" (OpenTofu or Ansible).
- [Ansible playbooks](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_intro.html): tasks in order, modules check the desired state first (declarative against procedural; OpenTofu or Ansible).
- `images/auto` in PYITE (`tofu.rc`, `tofu-check/.terraform.lock.hcl`): the filesystem mirror and the lock file entry shown (providers).
- PYITE trial on `pyite/auto` (OpenTofu 1.13.12, hashicorp/local 2.9.1, PostgreSQL 18.7, Dec 18 2026): the lock-file and state-lock errors, the refactor plans with and without `moved`, the workspace rows in the pg table and the `tofu test` output shown (outputs labelled as examples above).
