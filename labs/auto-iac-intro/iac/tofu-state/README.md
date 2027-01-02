# OpenTofu state: import, drift and destroy

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story. In
`auto-iac-tofu-basics`, OpenTofu created the routers' Domain Name System (DNS) records from code and
wrote down what it made in its state file. This lab is about the world around that state.

**The problem this lab solves.** A real zone is never empty when automation arrives, and people still make
changes by hand. A tool that owns objects has to do three things safely: adopt an object that already
exists without recreating it, notice a change made behind its back, and delete only what it owns. All three
depend on the **state**, OpenTofu's record of which real objects belong to which blocks in the code.

**Why a state at all.** OpenTofu's documentation explains why it keeps a state instead of searching the
real objects each time. Labels on the objects themselves were tried first, but "not all resources support
tags" ([OpenTofu: Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/)). "Why a
state file, and not a search of reality?" under Concepts gives all three of its reasons.

**Where this lab fits.** It is the sixth of the seven labs of the `auto-iac` series, in the module "Ansible
and OpenTofu, first steps". It follows `auto-iac-tofu-basics`, and `auto-iac-pipeline` comes next: it joins
OpenTofu and Ansible in one pipeline.

## Before you start

- `auto-iac-tofu-basics`: `main.tf` manages `r1`–`r3.lab.example` as `dns_a_record_set.router[...]`, and you have read the state file.

From that lab you need the plan's symbols (create, change in place, destroy), the refresh, and the key that signs each update to the name server.

## Scenario

OpenTofu now manages the three router names. Two things in the zone are outside its world: `controller.lab.example`, typed into the zone file before automation existed, and whatever someone changes by hand tonight. In this lab you do three things:

1. Adopt the old record without recreating it.
2. Replay a 3 a.m. hand edit, and watch OpenTofu find and undo it.
3. Learn the hard way that OpenTofu never deletes what it doesn't know about.

| Name | Value | Managed by OpenTofu at the start? |
|---|---|---|
| `controller.lab.example` | `192.168.0.10` | no, created by hand before automation |
| `ns1.lab.example` | `192.168.0.53` | no, part of the zone's own setup |
| `r1.lab.example` … `r3.lab.example` | `10.255.0.1` … `.3` | yes (lab 5) |

Work on `controller` in `/root/iac/tofu`, with the DNS key loaded: `source /root/iac/secrets/dns-key.env`.

## Concepts for this lab

### Three views of the same object

Every plan compares three things:

```mermaid
flowchart LR
  CODE["code (.tf files)<br/>what you want"] --> PLAN{"tofu plan"}
  STATE["state (terraform.tfstate)<br/>what OpenTofu manages,<br/>as last seen"] --> PLAN
  REAL["reality (ns1)<br/>what exists now"] --> PLAN
  PLAN --> ACT["+ create, ~ change, - destroy"]
```

The **refresh** step reads reality for every object in the state and updates the state's copy. Then the plan compares code with refreshed state. Each combination means something different:

| In code | In state | In reality | Plan says |
|---|---|---|---|
| yes | no | no | `+` create |
| yes | yes | yes, different | `~` change (this is **drift**) |
| yes | yes | gone | `+` create again |
| no | yes | yes | `-` destroy |
| no | no | yes | nothing: OpenTofu never looks at it |
| yes | no | yes | `+` create, which may fail or overwrite: **import** it instead |

The last two rows are this lab. OpenTofu only ever reads the objects listed in its state, so an object outside the state is invisible: it won't be changed, reported or deleted. That protects things other teams own, and it means a hand-made object can sit there forever.

**Why a state file, and not a search of reality?** OpenTofu's documentation gives three reasons, and each
one explains a row above:

- **Mapping.** OpenTofu "requires some sort of database to map OpenTofu config to the real world". Labels on
  the objects themselves were tried first, but "not all resources support tags, and not all cloud providers
  support tags". So an object is OpenTofu's only if the state says so, which is why the hand-made record in
  the next-to-last row stays invisible.

- **Metadata.** OpenTofu "must also track metadata such as resource dependencies". When a block is gone from
  the code, the dependencies it had are gone with it, and the copy in the state is what tells OpenTofu in
  which order to destroy.

- **Performance.** For small setups OpenTofu can ask the provider about every resource, but "For larger
  infrastructures, querying every resource is too slow", and cloud providers "almost always have API rate
  limiting": a cap on how many requests their Application Programming Interface (API) answers in a period
  of time. Then "the cached state is treated as the record of truth"
  ([OpenTofu: Purpose of State](https://opentofu.org/docs/language/state/purpose/)).

The price is that the state is now something you must keep. Lose it and OpenTofu forgets what it owns; Part
2 shows what that looks like.

### Import

**Importing** adds an existing object to the state, so OpenTofu manages it from then on without recreating it. You write the resource block as usual, and tell OpenTofu which real object it is by its import **ID** (for DNS records, the fully qualified name with a trailing dot). Two ways:

- an **`import` block** in the code (`to` = address, `id` = ID). It shows up in `tofu plan` as *will be imported* and happens at `apply`, so it is reviewed like any change.
- the **`tofu import <address> <ID>`** command, which writes to the state immediately, without a plan.

After an import, the resource block must describe the object as it is, or the next plan will change it. A plan with `1 to import, 0 to change` proves the block matches.

### Drift, from OpenTofu's side

In lab 3, Ansible needed a special task to see drift. OpenTofu sees it as part of every plan, because the refresh reads each managed object through the provider's Application Programming Interface (API) and compares it with the code. The plan to undo drift is an ordinary `~` change; `tofu plan -refresh-only` shows just what changed in reality, without proposing to fix it.

### Destroying

There are three ways to delete with OpenTofu:

- Remove the resource block from the code and apply. The plan says *not in configuration*.
- `tofu destroy` deletes **everything** in this state.
- `tofu destroy -target=<address>` deletes one object, for an emergency.

Removing something from the **state** only (`tofu state rm`) is the opposite: the object stays, OpenTofu just forgets it.

<details class="deeper"><summary>Going deeper: lifecycle rules that change what a plan may do</summary>

A resource block can carry a `lifecycle` block that overrides the default behavior in the table:

- **`prevent_destroy = true`**: any plan that would destroy this resource fails with an error. Used
  for objects whose loss is expensive (a production zone's apex record, a database).
- **`ignore_changes = [ttl]`**: differences in the listed attributes are not planned as changes.
  Used when another system legitimately edits an attribute, so OpenTofu stops fighting it; but the
  attribute's drift is then invisible.
- **`create_before_destroy = true`**: when a change forces replacement, create the new object
  first, then destroy the old one, so there is never a moment with neither.
- **`replace_triggered_by`**: replace this resource when another one changes.

Two commands move objects in and out of OpenTofu's view without touching them: `tofu state rm`
(forget, keep the object) and, since OpenTofu 1.7, a `removed` block in the code that does the
same through a reviewed plan. `tofu apply -refresh-only` writes reality into the state without
changing reality: it accepts drift as the new truth, the opposite of reconciling it.

</details>

## Part 1 — Adopting what already exists

### A record from before automation

```bash on:controller
cd /root/iac/tofu
source /root/iac/secrets/dns-key.env
dig +short @192.168.0.53 controller.lab.example
tofu state list
```

```text
192.168.0.10
dns_a_record_set.router["r1"]
dns_a_record_set.router["r2"]
dns_a_record_set.router["r3"]
```

The record exists, and OpenTofu doesn't know it.

```show
title: Import reads before it writes
text: "Live: DNS on ns1's port. An import is a read; nothing is sent to ns1 that changes the zone."
live:
  link: ns1:eth1
  filter: port 53
  label: "DNS"
  color: "#1c7ed6"
simulate:
  - caption: "tofu plan with an import block: the provider looks up controller.lab.example by its ID."
    send:
      - {path: [controller, sw1, ns1], label: "query controller A", color: "#1c7ed6"}
      - {path: [ns1, sw1, controller], label: "192.168.0.10", color: "#2b8a3e"}
  - caption: "tofu apply writes the answer into terraform.tfstate. No UPDATE is sent: the record was already right."
    ports: {controller:eth1: {text: "state: + controller", tone: ok}}
```

```show
title: The state gains a row, and the zone doesn't change
text: "Task 1's plan next to the state it changes. Step through it."
simplifies: "The plan's output is trimmed to the import and its summary; the record's attributes are left out."
scene:
  - {type: terminal, host: "root@controller: /root/iac/tofu", prompt: "#", from: "auto-iac-tofu-state, Task 1 (output below)"}
  - type: table
tables:
  "tofu state list":
    columns: [address]
    rows:
      - ['dns_a_record_set.router["r1"]']
      - ['dns_a_record_set.router["r2"]']
      - ['dns_a_record_set.router["r3"]']
simulate:
  - caption: "Before Task 1: ns1 answers for controller.lab.example, but the state has only the three router records."
    run:
      cmd: dig +short @192.168.0.53 controller.lab.example
      out: "192.168.0.10"
      hl: {"192.168.0.10": info}
  - caption: "tofu plan with the import block: the provider reads controller.lab.example by its ID and compares it with the resource block."
    run:
      cmd: tofu plan
      out: |
        dns_a_record_set.controller: Preparing import... [id=controller.lab.example.]
        dns_a_record_set.controller: Refreshing state... [id=controller.lab.example.]
          # dns_a_record_set.controller will be imported
      hl: {"Preparing import...": info}
  - caption: "They match, so the plan is an import and nothing else: no add, no change."
    run:
      out: "Plan: 1 to import, 0 to add, 0 to change, 0 to destroy."
      hl: {"1 to import": ok, "0 to change": ok}
  - caption: "After apply, the state holds the record. Nothing was written to ns1."
    run:
      cmd: tofu state list
      out: |
        dns_a_record_set.controller
        dns_a_record_set.router["r1"]
        dns_a_record_set.router["r2"]
        dns_a_record_set.router["r3"]
      hl: {dns_a_record_set.controller: ok}
    tables:
      "tofu state list": {set: [[dns_a_record_set.controller]]}
```

**Predict.** The card shows the import block at work. If you wrote only the resource block, without an import, what would `tofu plan` propose for `controller.lab.example`, and why is that a risk?

**Task 1.** Create `/root/iac/tofu/imported.tf` with an import block and a resource that matches the record, then plan and apply:

```hcl
# controller.lab.example existed before OpenTofu did; this block adopts it into the state.
import {
  to = dns_a_record_set.controller
  id = "controller.lab.example."
}

resource "dns_a_record_set" "controller" {
  zone      = "lab.example."
  name      = "controller"
  addresses = ["192.168.0.10"]
  ttl       = 300
}
```

```bash on:controller
tofu plan
tofu apply
tofu state list
```

```text
dns_a_record_set.controller: Preparing import... [id=controller.lab.example.]
dns_a_record_set.router["r1"]: Refreshing state... [id=r1.lab.example.]
dns_a_record_set.router["r2"]: Refreshing state... [id=r2.lab.example.]
dns_a_record_set.router["r3"]: Refreshing state... [id=r3.lab.example.]
dns_a_record_set.controller: Refreshing state... [id=controller.lab.example.]

OpenTofu will perform the following actions:

  # dns_a_record_set.controller will be imported
    resource "dns_a_record_set" "controller" {
        addresses = [
            "192.168.0.10",
        ]
        id        = "controller.lab.example."
        name      = "controller"
        ttl       = 300
        zone      = "lab.example."
    }

Plan: 1 to import, 0 to add, 0 to change, 0 to destroy.
```

After `apply`, `tofu state list` includes `dns_a_record_set.controller`.

### What happened

The import block made OpenTofu look up `controller.lab.example.` through the provider and compare what it found with the resource block. They matched, so the plan was `1 to import, 0 to change`: adopt, don't touch. `apply` wrote the record into the state, and from now on it is refreshed, drift-checked and, if you ever delete the block, destroyed like any other. The import block can stay in the code; once the address is in the state it does nothing, and it documents where the record came from.

```quiz
question: "You write a resource block for controller.lab.example but no import. What will tofu plan propose?"
choices:
  - text: "To create it, because it isn't in the state, even though it already exists on ns1"
    correct: true
    why: "Without import, OpenTofu doesn't know the existing record is the same object."
  - text: "Nothing, because the record already matches"
    why: "OpenTofu compares with reality only for objects in its state."
  - text: "To import it automatically"
    why: "Import is always deliberate: an import block or the tofu import command."
```

```quiz
question: "What did the import block's plan, 1 to import, 0 to change, mean?"
choices:
  - text: "OpenTofu will adopt the record into its state without touching it, because it already matches the code"
    correct: true
    why: "Import reads before it writes; a match means adopt, don't touch."
  - text: "OpenTofu will recreate the record with the same value"
    why: "Nothing is recreated; only the state gains an entry."
  - text: "OpenTofu will copy the record to a new name"
    why: "Import adds the existing object to the state as is."
```

<details class="deeper"><summary>Going deeper: where state should live when more than one person runs OpenTofu</summary>

A local `terraform.tfstate` works for one person on one machine. Teams move it to a **backend**:
a shared store such as an object storage bucket, a PostgreSQL database, or a Hypertext Transfer Protocol (HTTP) service, set in
the `terraform {}` block. A good backend adds three things:

- **Locking.** `plan` and `apply` take a lock before reading the state and release it afterwards.
  A second run waits or fails with the holder's name instead of writing over the first.
- **History.** Versioned storage keeps every past state, so a bad apply can be traced and the
  state restored.
- **Protection.** The state holds every attribute the provider reported, which for many providers
  includes passwords and keys. OpenTofu 1.7 added client-side **state encryption**: the state (and
  saved plans) are encrypted with a key OpenTofu holds before they reach the backend.

The `serial` and `lineage` fields you saw in lab 5 are what let a backend refuse a stale or foreign
state. Never edit the state file by hand; the `tofu state` commands (`list`, `show`, `mv`, `rm`)
and `import`, `moved` and `removed` blocks change it safely.

</details>

## Part 2 — Drift, and what OpenTofu can't see

### The 3 a.m. edit

At 3 a.m. the on-call engineer "moved" `r2` to a new address by hand and, to keep an old script working, added a temporary name for the old one. `/opt/oncall/dns-hotfix.sh` replays exactly that with `nsupdate`, the command-line client for the same dynamic updates OpenTofu sends:

```mermaid
sequenceDiagram
  participant E as on-call (nsupdate)
  participant N as ns1
  participant T as tofu plan
  E->>N: delete r2 A, add r2 A 10.255.0.22, add r2-temp A 10.255.0.2
  T->>N: refresh r1, r2, r3, controller
  N-->>T: r2 = 10.255.0.22 (drift)
  Note over T,N: r2-temp is never asked about
```

```show
title: Drift on r2, and a name OpenTofu never sees
text: "Live: DNS on ns1's port shows the real nsupdate and tofu traffic while you do Task 2."
live:
  link: ns1:eth1
  filter: port 53
  label: "DNS"
  color: "#1c7ed6"
simulate:
  - caption: "3 a.m.: dns-hotfix.sh on controller sends one dynamic update by hand: r2 moves to 10.255.0.22, and r2-temp appears."
    send:
      - {path: [controller, sw1, ns1], label: "nsupdate (by hand)", color: "#c92a2a"}
  - caption: "tofu plan refreshes only what is in the state: controller, r1, r2, r3. It never asks about r2-temp."
    send:
      - {path: [controller, sw1, ns1], label: "query r1 r2 r3 controller", color: "#1c7ed6"}
      - {path: [ns1, sw1, controller], label: "r2 = 10.255.0.22", color: "#c92a2a"}
    ports: {controller:eth1: {text: "~ router[r2]", tone: warn}}
  - caption: "tofu apply sends one signed update that puts r2 back. r2-temp is untouched: it is outside the state."
    send:
      - {path: [controller, sw1, ns1], label: "UPDATE r2 (TSIG)", color: "#2b8a3e"}
    ports: {controller:eth1: {text: "no drift", tone: ok}}
```

```show
title: Code, state and zone, side by side
text: "Drift is the three columns disagreeing. Step through Task 2: what main.tf says, what terraform.tfstate holds, and what ns1 answers."
simplifies: "Only r2 and r2-temp; r1, r3 and controller agree in all three columns throughout."
scene:
  type: table
  from: "auto-iac-tofu-state run: tofu state show, dig, tofu plan -refresh-only (OpenTofu 1.7.2)"
tables:
  "r2 and r2-temp":
    columns: [name, main.tf, terraform.tfstate, ns1 answers]
    rows:
      - [r2, 10.255.0.2, 10.255.0.2, 10.255.0.2]
simulate:
  - caption: "Before the hotfix, code, state and zone agree on r2."
  - caption: "dns-hotfix.sh changes the zone only: r2 now answers 10.255.0.22, and a new name r2-temp answers the old address."
    tables:
      "r2 and r2-temp":
        set:
          - [r2, 10.255.0.2, 10.255.0.2, 10.255.0.22]
          - [r2-temp, "(none)", "(none)", 10.255.0.2]
    mark: {"r2 and r2-temp": {r2: {ns1 answers: bad}, r2-temp: {ns1 answers: warn}}}
  - caption: "tofu state show still says 10.255.0.2: the state is only what OpenTofu last saw. A plan re-reads it."
    mark: {"r2 and r2-temp": {r2: {terraform.tfstate: info}}}
  - caption: "tofu plan -refresh-only re-reads every object in the state and reports r2 has changed, from 10.255.0.2 to 10.255.0.22. r2-temp is not mentioned: it is not in the state."
    mark: {"r2 and r2-temp": {r2: {ns1 answers: bad, terraform.tfstate: null}, r2-temp: {terraform.tfstate: muted}}}
  - caption: "tofu plan compares that with main.tf and plans one in-place update: Plan: 0 to add, 1 to change, 0 to destroy."
    mark: {"r2 and r2-temp": {r2: {main.tf: ok}}}
  - caption: "After tofu apply, r2 agrees again in all three columns. r2-temp still answers 10.255.0.2: OpenTofu never knew it existed."
    tables:
      "r2 and r2-temp":
        set:
          - [r2, 10.255.0.2, 10.255.0.2, 10.255.0.2]
    mark: {"r2 and r2-temp": {r2: ok, r2-temp: {ns1 answers: warn}}}
```

**Predict.** The card shows the plan finding `r2` and never asking about `r2-temp`. After `apply`, what will `dig` return for `r2-temp.lab.example`, and why?

**Task 2.** Run the hotfix, confirm what it did, then let OpenTofu find and undo the drift:

```bash on:controller
/opt/oncall/dns-hotfix.sh
dig +short @192.168.0.53 r2.lab.example
dig +short @192.168.0.53 r2-temp.lab.example
tofu plan
tofu apply
```

```text
2026-12-07T03:54:58Z by hand: r2.lab.example -> 10.255.0.22, added r2-temp.lab.example
10.255.0.22
10.255.0.2
```

```text
OpenTofu used the selected providers to generate the following execution
plan. Resource actions are indicated with the following symbols:
  ~ update in-place

OpenTofu will perform the following actions:

  # dns_a_record_set.router["r2"] will be updated in-place
  ~ resource "dns_a_record_set" "router" {
      ~ addresses = [
          - "10.255.0.22",
          + "10.255.0.2",
        ]
        id        = "r2.lab.example."
        name      = "r2"
        # (2 unchanged attributes hidden)
    }

Plan: 0 to add, 1 to change, 0 to destroy.
```

After `apply`, check both names again:

```bash on:controller
dig +short @192.168.0.53 r2.lab.example
dig +short @192.168.0.53 r2-temp.lab.example
tofu plan
```

```text
10.255.0.2
10.255.0.2
No changes. Your infrastructure matches the configuration.
```

### What if the state file is lost?

Move the state aside for a moment and plan:

```bash on:controller
mv terraform.tfstate /tmp/state.bak
tofu plan | grep -E '^  #|^Plan'
mv /tmp/state.bak terraform.tfstate
```

```text
  # dns_a_record_set.controller will be imported
  # dns_a_record_set.router["r1"] will be created
  # dns_a_record_set.router["r2"] will be created
  # dns_a_record_set.router["r3"] will be created
Plan: 1 to import, 3 to add, 0 to change, 0 to destroy.
```

Never apply a plan like that. Here, "create" would happen to overwrite identical records; with a cloud provider it would build a second copy of every server, or fail on every name already taken. The `mv` back restores the state, and `tofu plan` says `No changes` again.

### What happened

The refresh read `r2`'s record, saw `10.255.0.22` where the code says `10.255.0.2`, and proposed an in-place change. That is drift detection with no extra code, because every managed object is re-read on every plan.

`r2-temp` was never mentioned: it isn't in the state, so OpenTofu never asked `ns1` about it. Reconciling drift only covers what you manage; anything created beside it survives every `apply`.

Without the state, OpenTofu lost the link between code and reality: every resource looked new. Only the import block still worked, because it says explicitly which real object it means. That is why teams keep state in a shared, versioned, locked backend, not on one laptop.

```quiz
question: "The hotfix changed r2's address to 10.255.0.22 and added r2-temp. What does tofu plan report?"
choices:
  - text: "An in-place change for r2 back to 10.255.0.2, and nothing about r2-temp"
    correct: true
    why: "Refresh re-reads every managed object; r2-temp isn't managed, so it's never looked at."
  - text: "Both, with r2-temp marked for deletion"
    why: "OpenTofu would need r2-temp in its state to delete it."
  - text: "Nothing, because the hotfix used the same key"
    why: "Who made the change doesn't matter; the refresh sees the value differs from the code."
```

```quiz
question: "Why do teams keep OpenTofu state in a shared, locked backend?"
choices:
  - text: "Without the state, every resource looks new, and two people applying at once could corrupt it"
    correct: true
    why: "The state is the link between code and reality; losing or racing it breaks that link."
  - text: "Because the state holds the provider's binary"
    why: "Providers are installed by init; the state holds resource records."
  - text: "Because plan can't run without network access"
    why: "plan needs the state; where it lives is about sharing and safety."
```

## Part 3 — Deleting the OpenTofu way

### Removing something you don't manage

`r2-temp` is a leftover nobody should rely on. You could delete it with `nsupdate`, but then nothing records that it was removed, or by whom. The OpenTofu way: bring it under management, then remove it from the code, so the deletion is a reviewed plan like any other change.

```show
title: Import, then delete the OpenTofu way
text: "Task 3's commands next to the state and the zone they change. Step through it."
simplifies: "Output trimmed to the lines that matter; the plan's attribute list is shortened to the address."
scene:
  - {type: terminal, host: "root@controller: /root/iac/tofu", prompt: "#", from: "auto-iac-tofu-state, Task 3 (output below)"}
  - type: table
tables:
  "terraform.tfstate":
    columns: [address, id]
    rows:
      - [dns_a_record_set.controller, controller.lab.example.]
      - ['dns_a_record_set.router["r2"]', r2.lab.example.]
  "lab.example (ns1)":
    columns: [name, address]
    rows:
      - [r2, 10.255.0.2]
      - [r2-temp, 10.255.0.2]
simulate:
  - caption: "r2-temp is in the zone but not in the state, so OpenTofu ignores it."
    mark: {"lab.example (ns1)": {r2-temp: warn}}
  - caption: "tofu import reads r2-temp from ns1 and writes it into the state at once, with no plan."
    run:
      cmd: tofu import dns_a_record_set.r2_temp r2-temp.lab.example.
      out: |
        dns_a_record_set.r2_temp: Importing from ID "r2-temp.lab.example."...
        dns_a_record_set.r2_temp: Import prepared!
        dns_a_record_set.r2_temp: Refreshing state... [id=r2-temp.lab.example.]
        Import successful!
      hl: {"Import successful!": ok}
    tables:
      "terraform.tfstate": {set: [[dns_a_record_set.r2_temp, r2-temp.lab.example.]]}
  - caption: "You delete r2-temp.tf. The record is in the state but not in the code, so the plan says destroy."
    run:
      cmd: rm r2-temp.tf; tofu plan
      out: |2
          # dns_a_record_set.r2_temp will be destroyed
          # (because dns_a_record_set.r2_temp is not in configuration)
        Plan: 0 to add, 0 to change, 1 to destroy.
      hl: {"not in configuration": warn, "1 to destroy": warn}
    mark: {"terraform.tfstate": {dns_a_record_set.r2_temp: warn}}
  - caption: "tofu apply sends one signed delete. ns1 removes the name, and OpenTofu drops it from the state."
    run:
      cmd: tofu apply; dig @192.168.0.53 r2-temp.lab.example | grep status
      out: ";; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 1892"
      hl: {NXDOMAIN: ok}
    tables:
      "terraform.tfstate": {del: [dns_a_record_set.r2_temp]}
      "lab.example (ns1)": {del: [r2-temp]}
```

**Predict.** The card shows the plan destroying `r2_temp` once its block is gone. What would the plan have said if you had deleted a block for a record OpenTofu never imported, and why?

**Task 3.** Import `r2-temp` with the `tofu import` command, then delete the block and apply:

```hcl
# /root/iac/tofu/r2-temp.tf, temporarily
resource "dns_a_record_set" "r2_temp" {
  zone      = "lab.example."
  name      = "r2-temp"
  addresses = ["10.255.0.2"]
  ttl       = 300
}
```

```bash on:controller
tofu import dns_a_record_set.r2_temp r2-temp.lab.example.
rm r2-temp.tf
tofu plan
tofu apply
dig @192.168.0.53 r2-temp.lab.example | grep status
```

```text
dns_a_record_set.r2_temp: Importing from ID "r2-temp.lab.example."...
dns_a_record_set.r2_temp: Import prepared!
  Prepared dns_a_record_set for import
dns_a_record_set.r2_temp: Refreshing state... [id=r2-temp.lab.example.]

Import successful!
```

```text
OpenTofu will perform the following actions:

  # dns_a_record_set.r2_temp will be destroyed
  # (because dns_a_record_set.r2_temp is not in configuration)
  - resource "dns_a_record_set" "r2_temp" {
      - addresses = [
          - "10.255.0.2",
        ] -> null
      - id        = "r2-temp.lab.example." -> null
      - name      = "r2-temp" -> null
      - ttl       = 300 -> null
      - zone      = "lab.example." -> null
    }

Plan: 0 to add, 0 to change, 1 to destroy.
```

```text
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 1892
```

### What happened

`tofu import` wrote `r2-temp` into the state straight away, with no plan. Once it was in the state and not in the code, the plan said *not in configuration* and proposed `-` destroy. `apply` carried that out with one signed delete. Removing a block from the code means "delete it" only for objects in the state; for anything else it means nothing. That asymmetry is what makes OpenTofu safe to point at a shared zone, and what makes imports a deliberate act.

```quiz
question: "After importing r2-temp, you delete its resource block. What does the plan propose?"
choices:
  - text: "Destroy r2-temp, because it is in the state but no longer in the configuration"
    correct: true
    why: "For objects in the state, removing the block means delete."
  - text: "Nothing, because the block is gone"
    why: "That's true only for objects never imported; this one is in the state."
  - text: "Import it again"
    why: "It's already in the state; there is nothing to import."
```

```quiz
question: "Why does removing a block mean nothing for a record OpenTofu never imported?"
choices:
  - text: "OpenTofu only deletes objects in its state, which keeps it safe beside records it doesn't own"
    correct: true
    why: "That asymmetry is what lets OpenTofu share a zone with hand-made records."
  - text: "DNS records can't be deleted by OpenTofu"
    why: "It deleted r2-temp with a signed update once it was in the state."
  - text: "The block was never valid"
    why: "Validity isn't the point; ownership through the state is."
```

## Implementation notes

- **Import support depends on the provider.** `hashicorp/dns` implements import for its record types (the ID is the name with a trailing dot). Not every resource can be imported: `hashicorp/local`'s `local_file`, for example, cannot (verified on OpenTofu 1.7.2: *Resource Import Not Implemented*).
- **Import blocks** arrived in Terraform 1.5 and OpenTofu 1.6. OpenTofu 1.7 also accepts `for_each` in an import block, for adopting many objects at once.
- **Terraform equivalents.** `tofu import`, `tofu state list|show|rm`, `tofu plan -refresh-only` and `tofu destroy -target` are `terraform` commands with the same names and arguments.

## Summary

- Every plan compares three views of an object: the code, the state and reality. Which of the three have it decides what the plan says.
- OpenTofu reads only the objects listed in its state. Anything else is invisible to it: not changed, not reported, not deleted.
- The state exists for three reasons: mapping code to real objects, keeping metadata such as dependencies, and performance.
- Importing adds an existing object to the state without recreating it. You adopted the old controller record with a plan of one import and no changes, which proves that the block matches.
- Drift detection is part of every plan. The plan found the hand edit on r2 and undid it, and never mentioned the temporary name added beside it.
- With the state file out of the way, OpenTofu forgot what it owns and planned to create every router record again.
- Removing a block deletes the object only if the state lists it. You imported the leftover name first and then deleted it through a plan.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Refresh | the step that reads reality for every object in the state and updates the state's copy | Three views of the same object |
| Drift | an object in the code and the state that is different in reality | Three views of the same object |
| Mapping | the state's record of which real object belongs to which block | Three views of the same object |
| Import | adding an existing object to the state, so OpenTofu manages it from then on | Import |
| Import ID | what tells OpenTofu which real object to import; for DNS records, the full name with a trailing dot | Import |
| Import block | an import written in the code, which shows up in the plan before it happens | Import |
| Refresh-only plan | shows what changed in reality, without proposing to fix it | Drift, from OpenTofu's side |
| Destroy | to delete a real object, by removing its block and applying or with the destroy command | Destroying |
| State removal | makes OpenTofu forget an object while the object stays | Destroying |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-tofu-state
```

## Security lens

- An attacker who adds a record by hand (a convincing `vpn.lab.example`) is invisible to OpenTofu, exactly like `r2-temp`. Plans only guard what is in the state.
- Notice it: compare a full zone transfer (`dig @192.168.0.53 lab.example AXFR`) against `tofu state list` on a schedule. Any name in the zone and not in the state needs an owner.
- Stop it: give the hand-edit key fewer rights than OpenTofu's (`update-policy` per name), or none, so that changes go through code review.
- The state file now lists every managed name and value; anyone who can write it can make OpenTofu destroy or overwrite them. Protect it like the key.

## Further consideration

1. Should a pipeline apply drift fixes automatically, as in Task 2, or stop and ask? Compare with the same question for Ansible in lab 3.
2. Importing hundreds of existing records by hand is slow. How would you generate the import blocks and resource code from a zone transfer?
3. `tofu destroy` removes everything in the state. Which guard rails would you put around it for a production project?
4. Two teams manage different records in the same zone with separate OpenTofu projects. What stops one team's plan from touching the other's records, and what could still go wrong?

## Reference

- [OpenTofu: Import](https://opentofu.org/docs/language/import/): import blocks and the import ID (Concepts, Task 1).
- [OpenTofu: `tofu import` command](https://opentofu.org/docs/cli/commands/import/): importing without a plan (Task 3).
- [OpenTofu: Refresh-only mode and drift](https://opentofu.org/docs/cli/commands/plan/#planning-modes): `-refresh-only` (Concepts).
- [OpenTofu: State](https://opentofu.org/docs/language/state/): why state exists and why it is sensitive (Part 2).
- [OpenTofu 1.7: What's new](https://opentofu.org/docs/v1.7/intro/whats-new/) and [Linux Foundation release announcement](https://www.linuxfoundation.org/press/opentofu-launches-1-7-release-including-long-requested-state-encryption): state encryption and the `removed` block arrived in 1.7 (Going deeper).
- [OpenTofu: `tofu destroy`](https://opentofu.org/docs/cli/commands/destroy/): destroying everything or one target (Concepts).
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html): the dynamic update `nsupdate` and the provider both send (Part 2).
- [BIND 9: `nsupdate`](https://bind9.readthedocs.io/en/latest/manpages.html#nsupdate-dynamic-dns-update-utility): the hand-edit tool in the hotfix script (Task 2).
- [OpenTofu: Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/): mapping, and tags tried first; dependency metadata for destroy order; performance, "querying every resource is too slow", API rate limiting, "the cached state is treated as the record of truth" (Introduction; Concepts, why a state file).
