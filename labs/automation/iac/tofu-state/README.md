# OpenTofu state: import, drift and destroy

## Before you start

- `auto-iac-tofu-basics`: `main.tf` manages `r1`–`r3.lab.example` as `dns_a_record_set.router[...]`, and you have read the state file.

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

Work on `controller` in `/root/iac/tofu`, with the Domain Name System (DNS) key loaded: `source /root/iac/secrets/dns-key.env`.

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

### Import

**Importing** adds an existing object to the state, so OpenTofu manages it from then on without recreating it. You write the resource block as usual, and tell OpenTofu which real object it is by its import **ID** (for DNS records, the fully qualified name with a trailing dot). Two ways:

- an **`import` block** in the code (`to` = address, `id` = ID). It shows up in `tofu plan` as *will be imported* and happens at `apply`, so it is reviewed like any change.
- the **`tofu import <address> <ID>`** command, which writes to the state immediately, without a plan.

After an import, the resource block must describe the object as it is, or the next plan will change it. A plan with `1 to import, 0 to change` proves the block matches.

### Drift, from OpenTofu's side

In lab 3, Ansible needed a special task to see drift. OpenTofu sees it as part of every plan, because the refresh reads each managed object through the provider's Application Programming Interface (API) and compares it with the code. The plan to undo drift is an ordinary `~` change; `tofu plan -refresh-only` shows just what changed in reality, without proposing to fix it.

### Destroying

There are three ways to delete with OpenTofu, from most to least common:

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
text: "Simulated, step by step. Live DNS on ns1's port shows the real nsupdate and tofu traffic."
live:
  link: ns1:eth1
  filter: port 53
  label: "DNS"
  color: "#1c7ed6"
tables:
  "lab.example (ns1)":
    columns: [name, address, "in state?"]
    rows:
      - [r2, 10.255.0.2, "yes"]
simulate:
  - caption: "3 a.m.: dns-hotfix.sh on controller sends one dynamic update by hand: r2 moves to 10.255.0.22, and r2-temp appears."
    send:
      - {path: [controller, sw1, ns1], label: "nsupdate (by hand)", color: "#c92a2a"}
    tables:
      "lab.example (ns1)":
        set:
          - [r2, 10.255.0.22, "yes"]
          - [r2-temp, 10.255.0.2, "no"]
  - caption: "tofu plan refreshes only what is in the state: controller, r1, r2, r3. It never asks about r2-temp."
    send:
      - {path: [controller, sw1, ns1], label: "query r1 r2 r3 controller", color: "#1c7ed6"}
      - {path: [ns1, sw1, controller], label: "r2 = 10.255.0.22", color: "#c92a2a"}
    ports: {controller:eth1: {text: "~ router[r2]", tone: warn}}
  - caption: "tofu apply sends one signed update that puts r2 back. r2-temp is untouched: it is outside the state."
    send:
      - {path: [controller, sw1, ns1], label: "UPDATE r2 (TSIG)", color: "#2b8a3e"}
    ports: {controller:eth1: {text: "no drift", tone: ok}}
    tables:
      "lab.example (ns1)":
        set:
          - [r2, 10.255.0.2, "yes"]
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

The refresh read `r2`'s record, saw `10.255.0.22` where the code says `10.255.0.2`, and proposed an in-place change. That is drift detection with no extra code, because every managed object is re-read on every plan. `r2-temp` was never mentioned: it isn't in the state, so OpenTofu never asked `ns1` about it. Reconciling drift only covers what you manage; anything created beside it survives every `apply`.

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
text: "Simulated, step by step: Task 3."
tables:
  "terraform.tfstate":
    columns: [address, id]
    rows:
      - [dns_a_record_set.controller, controller.lab.example.]
      - ["dns_a_record_set.router[r2]", r2.lab.example.]
simulate:
  - caption: "tofu import reads r2-temp from ns1 and writes it into the state at once, with no plan."
    send:
      - {path: [controller, sw1, ns1], label: "query r2-temp A", color: "#1c7ed6"}
      - {path: [ns1, sw1, controller], label: "10.255.0.2", color: "#1c7ed6"}
    tables:
      "terraform.tfstate":
        set:
          - [dns_a_record_set.r2_temp, r2-temp.lab.example.]
  - caption: "You delete r2-temp.tf. The record is now in the state but not in the code, so the plan says destroy."
    ports: {controller:eth1: {text: "- r2_temp", tone: warn}}
  - caption: "tofu apply sends a signed delete; ns1 removes the name, and OpenTofu drops it from the state."
    send:
      - {path: [controller, sw1, ns1], label: "UPDATE delete r2-temp", color: "#c92a2a"}
    ports: {ns1:eth1: {text: "NXDOMAIN", tone: ok}, controller:eth1: null}
    tables:
      "terraform.tfstate":
        del: [dns_a_record_set.r2_temp]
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
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136): the dynamic update `nsupdate` and the provider both send (Part 2).
- [BIND 9: `nsupdate`](https://bind9.readthedocs.io/en/latest/manpages.html#nsupdate-dynamic-dns-update-utility): the hand-edit tool in the hotfix script (Task 2).
