# OpenTofu basics: provider, plan, apply, state

## Introduction

**Where this lab starts.** The reading `auto-iac-primer` tells this module's story, including how OpenTofu
was forked from Terraform. The four labs from `auto-iac-inventory` to `auto-iac-roles` used Ansible, which
logs in to a machine and changes its configuration. This lab starts the module's second tool.

**The problem this lab solves.** Some things are not configuration on a machine you log in to. They are
objects of their own, created and deleted as a whole behind an Application Programming Interface (API):
cloud servers, load balancers, Domain Name System (DNS) records. A tool for them has to remember what it
created, so it can say exactly what a change will add, modify or delete, and remove an object that is no
longer in the code. OpenTofu keeps that memory in its **state**. Here the objects are DNS names for the
routers, which nobody ever created.

**Where it came from.** Mitchell Hashimoto announced Terraform on July 28, 2014 ([Hashimoto, 2014](https://www.hashicorp.com/en/blog/terraform-announcement)).
"OpenTofu and Terraform" under Concepts sums up the fork that produced OpenTofu, and `auto-iac-primer` tells
it in full.

**Where DNS UPDATE came from.** OpenTofu changes the records with DNS UPDATE, a message a client sends to
a running name server. Request for Comments (RFC) 2136 was published in April 1997, edited by P. Vixie, with
S. Thomson of Bellcore, Y. Rekhter of Cisco and J. Bound ([RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html)).
"Why DNS needed an update message at all" under Concepts gives the problem it solved.

**Where this lab fits.** It is the fifth of the seven labs of the `auto-iac` series, in the module "Ansible
and OpenTofu, first steps". It follows `auto-iac-roles`, and `auto-iac-tofu-state` comes next: importing
records made by hand, drift, and deleting.

## Before you start

- `auto-iac-roles`: the routers have loopbacks `10.255.0.1`–`.3` and run Open Shortest Path First (OSPF), all from Ansible.
- `basics-dns`: DNS records, zones and `dig`. This lab assumes you know that a zone holds records, that an A record gives a name its address, and how to read an answer.

## Scenario

Ansible configures the routers. But when someone runs `traceroute` or reads a log, they see bare addresses: nobody ever put the routers' names in DNS. The zone `lab.example` on `ns1` holds only two records someone typed in by hand years ago. In this lab you manage DNS records for the routers with **OpenTofu**. You declare them in code, read OpenTofu's plan and apply it. Then you look at the state file, the thing that makes OpenTofu different from Ansible.

| Name to create | Type | Value | Router |
|---|---|---|---|
| `r1.lab.example` | A | `10.255.0.1` | `r1` loopback |
| `r2.lab.example` | A | `10.255.0.2` | `r2` loopback |
| `r3.lab.example` | A | `10.255.0.3` | `r3` loopback |

| Node | Role | Management address |
|---|---|---|
| `controller` | OpenTofu 1.7.2, project in `/root/iac/tofu` | `192.168.0.10` |
| `ns1` | BIND 9.18, primary for `lab.example`, accepts signed dynamic updates | `192.168.0.53` |

## Concepts for this lab

### OpenTofu and Terraform

**Terraform**, made by HashiCorp, made a simple idea popular. You describe the objects you want (servers, networks, DNS records) in files. A tool then works out the create, change and delete calls to get there.

In 2023 HashiCorp moved Terraform to the Business Source License (BSL), which is not open source. The community forked the last open version as **OpenTofu**, now under the Linux Foundation with the Mozilla Public License 2.0. PYITE uses open-source tools, so these labs use OpenTofu.

For everything in this series the two are the same: the same HashiCorp Configuration Language (HCL), the same providers, the same state file format, the same workflow. **Every `tofu` command here is the `terraform` command with the same arguments**: `tofu init` is `terraform init`, `tofu plan` is `terraform plan`.

### How it differs from Ansible

| | Ansible | OpenTofu |
|---|---|---|
| Talks to | hosts, over Secure Shell (SSH) | an Application Programming Interface (API), through a provider |
| Remembers | nothing between runs | everything it created, in the **state** |
| Before acting | `--check` asks each module | `plan` compares code, state and reality |
| Deleting | you write a task to remove it | remove it from the code; the plan deletes it |

The last row is the important one. Ansible only does what tasks say; if you delete a task, whatever it created stays. OpenTofu knows what it created (the state, explained below), so it can tell that something in the state is no longer in the code, and delete it. That makes it the natural tool for objects that are created and destroyed: cloud resources, DNS records, Internet Protocol (IP) address allocations.

### Providers, resources and the language

A **provider** is a plug-in that knows one API. This lab uses `hashicorp/dns`, which changes DNS records with **dynamic updates**, defined in Request for Comments (RFC) 2136. Dynamic updates are the standard way to add and delete records on a running DNS server without editing zone files. A **resource** is one object the provider manages, written as a block:

```hcl
resource "dns_a_record_set" "r1" {   # type, then a local name you choose
  zone      = "lab.example."         # arguments the type defines
  name      = "r1"
  addresses = ["10.255.0.1"]
  ttl       = 300
}
```

`dns_a_record_set.r1` is the resource's **address**, how you refer to it in commands. Other blocks you will meet:

- `terraform {}` pins which providers (and versions) the code needs.
- `provider "dns" {}` configures one provider.
- `variable` takes input.
- `output` prints values after `apply`.
- `moved` records that a resource was renamed (Task 2).

### Signed dynamic updates

`ns1` accepts an update only if it is signed with a shared key. The signature is a Transaction Signature (TSIG), defined in RFC 8945. It is a Hash-based Message Authentication Code (HMAC) over the message, made with a secret both sides know. The key is called `tofu`; `ns1` lets it change any name in `lab.example`. OpenTofu's DNS provider reads the key from environment variables (`DNS_UPDATE_KEYNAME`, `DNS_UPDATE_KEYALGORITHM`, `DNS_UPDATE_KEYSECRET`), so the secret never sits in a `.tf` file that goes into git; `/root/iac/secrets/dns-key.env` sets them.

**Why DNS needed an update message at all.** The abstract of RFC 2136 states the problem: DNS "was originally designed to support queries of a statically configured
database", changes were expected to be "fairly low", and "all updates were made as external edits to a
zone's Master File" ([RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html)). A change meant an edit to that file. The
UPDATE message turns it into a request a client can send over the network, which is what lets a provider
manage records without logging in to ns1.

**Why it has to be signed.** The same RFC warns, in its security considerations (§8), that without further
protection it "makes it possible for anyone who can reach an authoritative name server" to "alter the
contents of any zones on that server", and it very strongly recommends against using it that way. TSIG
is one way to authenticate such requests; the fold below says how its specification changed.

**Why a shared secret, not a public key.** RFC 8945 calls the shared-key approach "simple and efficient"
(§1.1) and "computationally much less expensive than the signatures specified in DNSSEC", the DNS Security
Extensions (§10). It also names the price. With one secret per pair of parties, "key management would become
unwieldy with the number of shared keys going up quadratically", so TSIG is "unsuitable for general
server-to-server authentication" ([RFC 8945 §1.1](https://www.rfc-editor.org/rfc/rfc8945.html#section-1.1)).
With one controller and one name server, as here, there is just one key, named tofu, held at both ends.

```mermaid
sequenceDiagram
  participant T as controller (tofu)
  participant N as ns1 (BIND)
  T->>N: query r1.lab.example A (read current state)
  N-->>T: NXDOMAIN
  T->>N: UPDATE zone lab.example: add r1 A 10.255.0.1, signed (TSIG tofu)
  N->>N: check signature and policy, write journal, serial +1
  N-->>T: NOERROR
```

<details class="deeper"><summary>Going deeper: the UPDATE message and its TSIG signature on the wire</summary>

A DNS UPDATE (RFC 2136 §2) reuses the normal DNS message, with operation code (opcode) 5 instead of
0 (query), and renames the four sections:

| Section (query name) | In an UPDATE | Here |
|---|---|---|
| Question | **Zone**: which zone to change | `lab.example. SOA` |
| Answer | **Prerequisites**: conditions that must hold, or nothing changes | none (the provider sends none) |
| Authority | **Update**: records to add or delete | `r1.lab.example. 300 A 10.255.0.1` |
| Additional | **Additional**, here carrying the signature | one TSIG record |

Deletions are encoded with special classes: class `ANY` deletes a whole record set, class `NONE`
deletes one exact record (RFC 2136 §2.5.2, §2.5.4). When the addresses of a `dns_a_record_set`
change, the `hashicorp/dns` provider deletes each old address with class `NONE` and adds each new
one, all in the same message, and the server applies an UPDATE as one unit: all of it or none.

The **TSIG record** (RFC 8945 §4.2) carries the key name (`tofu`), the algorithm (here an HMAC
with SHA-256, from the Secure Hash Algorithm (SHA) family), the **time signed** (seconds since 1970), a **fudge** (how many seconds of clock
difference are allowed, usually 300), the authentication code itself, the original
message ID and an error field. The server recomputes the code with its copy of the secret and also
checks the time, which stops an old, captured update from being replayed later. If the two clocks
differ by more than the fudge, the update fails with `BADTIME` even with the right key: on real
networks, a broken Network Time Protocol (NTP) service shows up as failed DNS updates.

**How the TSIG specification changed.** Paul Vixie, Olafur Gudmundsson, Donald E. Eastlake 3rd and Brian Wellington first specified it in RFC 2845 (May 2000), which names dynamic update requests as a use ([RFC 2845 §1.3](https://www.rfc-editor.org/rfc/rfc2845.html)). In 2017, two name server implementations that followed RFC 2845 strictly were found to have security problems related to TSIG, so RFC 2845 and its companion RFC 4635 were updated and merged into RFC 8945 (November 2020), with "no changes in interoperability" ([RFC 8945 §1.3](https://www.rfc-editor.org/rfc/rfc8945.html#section-1.3)).

</details>

### The workflow: init, plan, apply

- **`tofu init`** reads the `terraform {}` block, installs the providers into `.terraform/`, and writes `.terraform.lock.hcl`, which pins their exact versions and checksums. Here the provider comes from a mirror inside the image, so it works offline.
- **`tofu plan`** first asks each provider for the current state of every resource in the state file (the *refresh*). It compares code, state and reality, and prints what it would do: `+` create, `~` change in place, `-` destroy, `-/+` destroy and recreate. It changes nothing.
- **`tofu apply`** makes the plan again, shows it, waits for you to type `yes`, then does it and writes the new state.

### State

**State** (`terraform.tfstate`, a JavaScript Object Notation (JSON) file) maps each resource address in your code to the real object it manages, with every attribute the provider reported. Without it, OpenTofu could not tell "this record is mine and should change" from "this record is someone else's". Lab 6 is about what happens when state and reality disagree.

## Part 1 — The first resource

### From nothing to a planned change

Look at the starting point: an empty project folder, and no `r1` in the zone.

```bash on:controller
cd /root/iac/tofu
ls -la
dig @192.168.0.53 r1.lab.example | grep status
```

```text
total 8
drwxr-xr-x    2 root     root          4096 Dec  7 03:51 .
drwxr-xr-x    7 root     root          4096 Dec  7 03:51 ..
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 49815
```

Here is what Task 1 will send to `ns1`: plain queries while planning, and one signed update when applying.

```show
title: A DNS update from OpenTofu
text: "Live: DNS (port 53) on ns1's port. With an empty state, the plan sends nothing; tofu apply sends a signed UPDATE, then reads the record back."
live:
  link: ns1:eth1
  filter: port 53
  label: "DNS"
  color: "#1c7ed6"
simulate:
  - caption: "tofu plan: the state is empty, so there is nothing to refresh. The plan is worked out on controller, and no packet is sent."
    ports: {controller:eth1: {text: "plan: no packet", tone: info}}
  - caption: "tofu apply: one RFC 2136 UPDATE, signed with the TSIG key tofu. ns1 checks the signature, adds the record and bumps the zone's serial."
    send:
      - {path: [controller, sw1, ns1], label: "UPDATE add r1 (TSIG)", color: "#2b8a3e"}
      - {path: [ns1, sw1, controller], label: "NOERROR", color: "#2b8a3e"}
  - caption: "The provider reads the new record back with a query, signed too, and writes what it found into the state."
    send:
      - {path: [controller, sw1, ns1], label: "query r1 A (TSIG)", color: "#1c7ed6"}
      - {path: [ns1, sw1, controller], label: "10.255.0.1", color: "#1c7ed6"}
```

```show
title: The messages of Task 1
text: "The DNS messages between controller and ns1 during Task 1, in order. Step through them."
simplifies: "One query and its answer per step; the authority and additional sections of each answer are left out."
scene:
  type: ladder
  from: "auto-iac-tofu-basics run: tcpdump -vv port 53 on ns1 (OpenTofu 1.7.2, hashicorp/dns 3.6.2)"
  parties: [{tofu: "controller: tofu"}, {ns1: "ns1 (lab.example)"}]
simulate:
  - caption: "tofu plan with an empty state: nothing to refresh, so nothing goes on the wire."
    mark: {tofu: "plan: no packet"}
  - caption: "tofu apply sends a change request (a DNS dynamic UPDATE) for the zone lab.example.: add r1's address record (type A), signed with a shared key (TSIG)."
    send:
      - from: tofu
        to: ns1
        label: "add r1's address (UPDATE, type A)"
        pdu: {proto: DNS UPDATE, ID: "23090", Zone: lab.example., Update: r1.lab.example. A 10.255.0.1, TSIG: "tofu, hmac-sha256"}
        new: [Update]
  - caption: "ns1 checks the signature, adds the record and answers with no error. The answer is signed with the same key."
    send:
      - from: ns1
        to: tofu
        label: "done, no error (NOERROR)"
        pdu: {proto: DNS UPDATE response, ID: "23090", Rcode: NOERROR, TSIG: "tofu, hmac-sha256"}
    mark: {ns1: "r1 added"}
  - caption: "The provider reads the record back, so the state holds what ns1 really has, not what was sent."
    send:
      - {from: tofu, to: ns1, label: "query A? r1.lab.example.", pdu: {proto: DNS query, ID: "40492", Question: r1.lab.example. A, TSIG: "tofu, hmac-sha256"}}
      - {from: ns1, to: tofu, label: "answer: 10.255.0.1", at: 0.8, pdu: {proto: DNS response, ID: "40492", Answer: r1.lab.example. A 10.255.0.1}}
    mark: {tofu: "state: r1"}
  - caption: "The next tofu plan refreshes r1 from ns1 with one query, finds it equal to the code, and says No changes."
    send:
      - {from: tofu, to: ns1, label: "query A? r1.lab.example.", pdu: {proto: DNS query, ID: "52713", Question: r1.lab.example. A}}
      - {from: ns1, to: tofu, label: "answer: 10.255.0.1", at: 0.8}
    mark: {tofu: "No changes"}
```

**Predict.** `tofu plan` will compare your code with what exists. It will show one resource. With which symbol, and how many `to add`, `to change` and `to destroy`?

**Task 1.** Create `/root/iac/tofu/main.tf`, load the DNS key into your shell, then initialize, plan and apply (type `yes` when asked):

```hcl
terraform {
  required_providers {
    dns = {
      source  = "hashicorp/dns"
      version = "3.6.2"
    }
  }
}

# Where to send RFC 2136 updates. The TSIG key comes from DNS_UPDATE_KEY* in the environment.
provider "dns" {
  update {
    server = "192.168.0.53"
  }
}

resource "dns_a_record_set" "r1" {
  zone      = "lab.example."
  name      = "r1"
  addresses = ["10.255.0.1"]
  ttl       = 300
}
```

```bash on:controller
source /root/iac/secrets/dns-key.env
tofu init
tofu plan
tofu apply
dig +short @192.168.0.53 r1.lab.example
```

`tofu init` ends with a warning worth reading once:

```text
- Installing hashicorp/dns v3.6.2...
- Installed hashicorp/dns v3.6.2 (unauthenticated)
...
Warning: Incomplete lock file information for providers

Due to your customized provider installation methods, OpenTofu was forced to
calculate lock file checksums locally for the following providers:
  - hashicorp/dns
```

Then the plan:

```text
OpenTofu will perform the following actions:

  # dns_a_record_set.r1 will be created
  + resource "dns_a_record_set" "r1" {
      + addresses = [
          + "10.255.0.1",
        ]
      + id        = (known after apply)
      + name      = "r1"
      + ttl       = 300
      + zone      = "lab.example."
    }

Plan: 1 to add, 0 to change, 0 to destroy.
```

and, after `yes`:

```text
dns_a_record_set.r1: Creating...
dns_a_record_set.r1: Creation complete after 0s [id=r1.lab.example.]

Apply complete! Resources: 1 added, 0 changed, 0 destroyed.
10.255.0.1
```

### What OpenTofu remembers

```bash on:controller
ls -a
tofu state list
cat terraform.tfstate
tofu plan
```

```text
.  ..  .terraform  .terraform.lock.hcl  main.tf  terraform.tfstate
dns_a_record_set.r1
{
  "version": 4,
  "terraform_version": "1.7.2",
  "serial": 1,
  "lineage": "6b014b3c-b062-6a3d-fc88-8a7cd2e9d083",
  "outputs": {},
  "resources": [
    {
      "mode": "managed",
      "type": "dns_a_record_set",
      "name": "r1",
      "provider": "provider[\"registry.opentofu.org/hashicorp/dns\"]",
      "instances": [
        {
          "schema_version": 0,
          "attributes": {
            "addresses": [
              "10.255.0.1"
            ],
            "id": "r1.lab.example.",
            "name": "r1",
            "ttl": 300,
            "zone": "lab.example."
          },
          "sensitive_attributes": [],
          "private": "bnVsbA=="
        }
      ]
    }
  ],
  "check_results": null
}
dns_a_record_set.r1: Refreshing state... [id=r1.lab.example.]

No changes. Your infrastructure matches the configuration.
```

<details class="deeper"><summary>Going deeper: serial, lineage, and how plan decides each symbol</summary>

**The state's own header.** `serial` counts writes: every `apply` that changes the state adds one.
`lineage` is a random identifier created with the state and never changed. Together they protect
the state from mix-ups: OpenTofu refuses to replace a state with one of a different lineage (it is
another project's history), or, with a remote backend, with an older serial (someone else wrote a
newer one). `version` is the file format (4), and `terraform_version` the tool that wrote it last.

**How plan works.** OpenTofu starts each provider as a separate program and talks to it over a
local gRPC connection. For each resource it reads the code, builds a dependency graph (a resource
that uses another's attribute waits for it), asks the provider to **read** the real object by its
`id`, and then asks the provider to **plan** the change from the old values to the code's values.
The provider's schema decides the symbol: a changed attribute that can be updated in place gives
`~`, and one marked "forces replacement" gives `-/+` (destroy, then create; or the reverse with
`create_before_destroy`). Values the provider can't know until it acts are shown as `(known after
apply)`, like the `id` above.

**Why the order of plan and apply matters.** `apply` without a saved plan plans again and asks
again. If reality changed in between, you approve the new plan, not the one you reviewed earlier.

</details>

### What if the key is missing?

Change the address in `main.tf` to `10.255.0.11`, and apply from a shell without the key (`env -u` removes a variable for one command):

```bash on:controller
sed -i 's/10.255.0.1"/10.255.0.11"/' main.tf
env -u DNS_UPDATE_KEYNAME -u DNS_UPDATE_KEYALGORITHM -u DNS_UPDATE_KEYSECRET tofu apply -auto-approve
sed -i 's/10.255.0.11"/10.255.0.1"/' main.tf
```

```text
Plan: 0 to add, 1 to change, 0 to destroy.
dns_a_record_set.r1: Modifying... [id=r1.lab.example.]

Error: Error updating DNS record: 5 (REFUSED)

  with dns_a_record_set.r1,
  on main.tf line 17, in resource "dns_a_record_set" "r1":
  17: resource "dns_a_record_set" "r1" {
```

(`-auto-approve` skips the `yes` prompt; fine for a demonstration, risky in daily use.) The last `sed` puts the address back, and `tofu plan` again says `No changes`.

### What happened

`init` installed the provider. It's marked *unauthenticated*, and the lock file has a checksum for this platform only. That is because it came from a local mirror rather than the registry; the registry would also supply signed checksums for every platform.

`plan` refreshed nothing (the state was empty), saw one resource in the code, and planned one `+`. `apply` sent one signed `UPDATE` and recorded the result in `terraform.tfstate`: the address `dns_a_record_set.r1`, its `id` (`r1.lab.example.`, the name the provider uses to find it again) and every attribute.

The second `plan` refreshed `r1` from `ns1` (a plain query), found code, state and reality identical, and planned nothing.

Without the key, reading still worked, since queries need no signature, but the `UPDATE` was refused: `ns1` answered `REFUSED`, DNS response code 5. Nothing changed, and the state still says `10.255.0.1`, because OpenTofu writes the state only for what succeeded.

```quiz
question: "The first tofu plan shows one resource. With which symbol?"
choices:
  - text: "+, because the resource is in the code but not yet in the state"
    correct: true
    why: "Plan compares code, state and reality; something new to OpenTofu is an add."
  - text: "~, because the record may already exist on ns1"
    why: "OpenTofu only knows objects in its state, and the state is empty."
  - text: "-, because nothing exists yet"
    why: "- means destroy, which only applies to objects in the state but not the code."
```

```quiz
question: "Without the DNS key, apply fails with REFUSED. What is in the state afterwards?"
choices:
  - text: "The old value, because OpenTofu writes the state only for what succeeded"
    correct: true
    why: "The state records reality as OpenTofu last confirmed it, not what it tried."
  - text: "The new value, because the plan was approved"
    why: "Approval isn't success; the state follows what actually happened."
  - text: "Nothing; the state is deleted on any error"
    why: "The state is kept; only the failed change isn't recorded."
```

## Part 2 — One block for every router

### Repetition, and a rename that must not delete

Three routers would need three nearly identical blocks. HCL's `for_each` makes one block produce one *instance* per item of a map, each with its own address: `dns_a_record_set.router["r2"]`. The catch: renaming `dns_a_record_set.r1` to `dns_a_record_set.router["r1"]` looks, to OpenTofu, like deleting one resource and creating another. For a DNS record that is a brief outage; for a database it is data loss. A **`moved` block** says "this is the same object under a new address", and the plan just updates the state.

```mermaid
flowchart LR
  V["variable routers<br/>{r1, r2, r3}"] --> FE{"for_each"}
  FE --> A["router[&quot;r1&quot;]<br/>(moved from r1)"]
  FE --> B["router[&quot;r2&quot;] +"]
  FE --> C["router[&quot;r3&quot;] +"]
```

```show
title: Task 2 on the wire
text: "Live: DNS on ns1's port while you plan and apply Task 2: queries for what the state holds, then one signed UPDATE per new record."
live:
  link: ns1:eth1
  filter: port 53
  label: "DNS"
  color: "#1c7ed6"
simulate:
  - caption: "tofu plan refreshes what the state already holds: one query for r1. Nothing is changed."
    send:
      - {path: [controller, sw1, ns1], label: "query r1 A", color: "#1c7ed6"}
      - {path: [ns1, sw1, controller], label: "10.255.0.1", color: "#1c7ed6"}
  - caption: "tofu apply sends one signed UPDATE per new instance: r2 and r3. ns1 bumps its serial for each."
    send:
      - {path: [controller, sw1, ns1], label: "UPDATE add r2 (TSIG)", color: "#2b8a3e"}
      - {path: [controller, sw1, ns1], label: "UPDATE add r3 (TSIG)", color: "#2b8a3e", at: 0.5}
    ports: {ns1:eth1: {text: "serial +2", tone: ok}}
```

```show
title: plan, then apply, then state
text: "Task 2's commands next to the state file they change. Step through it."
simplifies: "Output trimmed to the resource headers and summaries; r3's plan block is left out, as in the output below."
scene:
  - {type: terminal, host: "root@controller: /root/iac/tofu", prompt: "#", from: "auto-iac-tofu-basics, Task 2 (output below)"}
  - type: table
tables:
  "terraform.tfstate":
    columns: [address, id]
    rows:
      - [dns_a_record_set.r1, r1.lab.example.]
simulate:
  - caption: "The plan with the moved block, which tells OpenTofu a resource was renamed: r1's record has moved to a new address, and two new instances will be created."
    run:
      cmd: tofu plan
      out: |2
          # dns_a_record_set.r1 has moved to dns_a_record_set.router["r1"]
          # dns_a_record_set.router["r2"] will be created
          # dns_a_record_set.router["r3"] will be created
        Plan: 2 to add, 0 to change, 0 to destroy.
      hl: {"has moved to": info, "2 to add": ok}
  - caption: "You run tofu apply. It re-files r1 under its new address in the state. No packet: it is the same record."
    tables:
      "terraform.tfstate":
        del: [dns_a_record_set.r1]
        set:
          - ['dns_a_record_set.router["r1"]', r1.lab.example.]
  - caption: "It creates r2 and r3 with one signed UPDATE each, and writes both new instances into the state."
    tables:
      "terraform.tfstate":
        set:
          - ['dns_a_record_set.router["r2"]', r2.lab.example.]
          - ['dns_a_record_set.router["r3"]', r3.lab.example.]
  - caption: "tofu state list now shows three instances of one resource, keyed by router name."
    run:
      cmd: tofu state list
      out: |
        dns_a_record_set.router["r1"]
        dns_a_record_set.router["r2"]
        dns_a_record_set.router["r3"]
      hl: {'dns_a_record_set.router["r1"]': info}
  - caption: "The output is computed from the resources, and other tools can read it as JSON."
    run:
      cmd: tofu output -json router_names
      out: '{"r1.lab.example":["10.255.0.1"],"r2.lab.example":["10.255.0.2"],"r3.lab.example":["10.255.0.3"]}'
      hl: {'"r3.lab.example":["10.255.0.3"]': ok}
```

**Predict.** The card shows the plan with the `moved` block. Without it, what would the plan say about `r1`'s record, and would `ns1` see an update for `r1`?

**Task 2.** Replace everything after the `provider` block in `main.tf` with a variable, a `for_each` resource, a `moved` block and an output. Then plan, apply, and read the outputs:

```hcl
variable "routers" {
  description = "Router name => loopback address"
  type        = map(string)
  default = {
    r1 = "10.255.0.1"
    r2 = "10.255.0.2"
    r3 = "10.255.0.3"
  }
}

resource "dns_a_record_set" "router" {
  for_each  = var.routers
  zone      = "lab.example."
  name      = each.key
  addresses = [each.value]
  ttl       = 300
}

# The record that Task 1 created as dns_a_record_set.r1 is now one instance of the for_each.
moved {
  from = dns_a_record_set.r1
  to   = dns_a_record_set.router["r1"]
}

output "router_names" {
  description = "Fully qualified name => loopback"
  value       = { for k, r in dns_a_record_set.router : "${k}.lab.example" => r.addresses }
}
```

```bash on:controller
tofu plan
tofu apply
tofu state list
tofu output -json router_names
```

```text
  # dns_a_record_set.r1 has moved to dns_a_record_set.router["r1"]
    resource "dns_a_record_set" "router" {
        id        = "r1.lab.example."
        name      = "r1"
        # (3 unchanged attributes hidden)
    }

  # dns_a_record_set.router["r2"] will be created
  + resource "dns_a_record_set" "router" {
      + addresses = [
          + "10.255.0.2",
        ]
      + id        = (known after apply)
      + name      = "r2"
      + ttl       = 300
      + zone      = "lab.example."
    }

  # dns_a_record_set.router["r3"] will be created
  ...
Plan: 2 to add, 0 to change, 0 to destroy.
```

```text
dns_a_record_set.router["r1"]
dns_a_record_set.router["r2"]
dns_a_record_set.router["r3"]
{"r1.lab.example":["10.255.0.1"],"r2.lab.example":["10.255.0.2"],"r3.lab.example":["10.255.0.3"]}
```

Then look at the whole zone (or run **Names in the lab.example zone** from **Tests**):

```bash on:controller
dig +noall +answer @192.168.0.53 lab.example AXFR
```

```text
lab.example.		300	IN	SOA	ns1.lab.example. hostmaster.lab.example. 4 3600 600 86400 300
lab.example.		300	IN	NS	ns1.lab.example.
controller.lab.example.	300	IN	A	192.168.0.10
ns1.lab.example.	300	IN	A	192.168.0.53
r1.lab.example.		300	IN	A	10.255.0.1
r2.lab.example.		300	IN	A	10.255.0.2
r3.lab.example.		300	IN	A	10.255.0.3
lab.example.		300	IN	SOA	ns1.lab.example. hostmaster.lab.example. 4 3600 600 86400 300
```

### What happened

`for_each` turned one block into three instances keyed by router name. The `moved` block let OpenTofu re-file `r1`'s record under its new address without touching `ns1`. The plan shows *has moved to*, not `-` and `+`, so it was exactly 2 adds. Outputs are values computed from the resources, printed after `apply` and readable as JSON by other tools; lab 7's pipeline could feed them to the next stage.

The zone transfer (`AXFR`, all records of a zone, allowed here from the management network) shows the serial at `4`. `ns1` incremented it once per successful update; the refused one didn't count. It also shows two records OpenTofu doesn't manage, `controller` and `ns1`. They are not in the state, so OpenTofu ignores them completely. Lab 6 deals with that.

```quiz
question: "Without the moved block, what would the plan do with r1's record when it becomes dns_a_record_set.router[\"r1\"]?"
choices:
  - text: "Destroy the old address and create the new one, a delete and an add of the same record"
    correct: true
    why: "OpenTofu tracks resources by address; a new address looks like a new object."
  - text: "Nothing, because the DNS name is the same"
    why: "OpenTofu matches by resource address in the state, not by DNS name."
  - text: "Rename the record on ns1"
    why: "DNS has no rename; and without moved, OpenTofu doesn't know the two addresses are one object."
```

```quiz
question: "The zone transfer shows controller and ns1 records. Why doesn't tofu plan mention them?"
choices:
  - text: "They aren't in the state, so OpenTofu never asks about them"
    correct: true
    why: "OpenTofu manages only what is in its code and state; everything else is invisible to it."
  - text: "They are read-only records"
    why: "They're ordinary records; OpenTofu just doesn't know about them."
  - text: "OpenTofu ignores records it can't sign"
    why: "It can sign updates for the whole zone; these simply aren't in its state."
```

## Implementation notes

- **Terraform and OpenTofu.** OpenTofu 1.7 is compatible with Terraform 1.6-era configuration and state; this lab's files work unchanged with `terraform`. The image carries the `hashicorp/dns` 3.6.2 provider in OpenTofu's local mirror (`/usr/share/terraform/plugins`), so no registry download happens in the lab.
- **Why DNS, not router configuration.** Neither FRRouting (FRR) nor the open-source SR Linux tooling has a Terraform/OpenTofu provider that configures the router through an API. We found no maintained provider for FRR, and the only SR Linux one we found is an experimental personal project. Providers for routers exist for commercial platforms (Cisco, Juniper, Arista) and controllers (Nokia's Event-Driven Automation). Rather than fake one with scripts, this series uses OpenTofu where it is genuinely strong: an API-managed object, with real read, plan, import and destroy. Ansible handles device configuration. That is how many teams split the work.
- **BIND details.** `ns1` writes dynamic updates to a journal (`lab.example.zone.jnl`) and increments the zone's serial per update. The `update-policy { grant tofu zonesub ANY; }` statement lets the key change any record type at or below `lab.example`.

## Summary

- OpenTofu is the open-source fork of Terraform. You describe the objects you want, and the tool works out the calls that create, change and delete them.
- A provider is a plug-in that knows one API, and a resource is one object it manages. In this lab the provider sends signed DNS updates to the name server.
- The name server refuses an unsigned update. The key comes from the environment, so the secret never sits in a file that goes into git.
- A plan compares code, state and reality and changes nothing. A plus sign means create, a tilde change in place, a minus sign destroy.
- The state maps each resource address to its real object. OpenTofu writes only what succeeded, so a refused update left it unchanged.
- You turned one block into three records with one loop, and a moved block gave the first record its new address without touching the name server.
- Records that OpenTofu didn't create are not in its state, so the plan never mentions them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Provider | a plug-in that knows one API | Providers, resources and the language |
| Resource | one object the provider manages, written as a block | Providers, resources and the language |
| Resource address | how you refer to a resource in commands | Providers, resources and the language |
| Dynamic update | the standard way to change records on a running DNS server without editing zone files | Providers, resources and the language |
| TSIG | the signature on an update, made with a secret both sides know | Signed dynamic updates |
| Init | installs the providers and pins their versions | The workflow: init, plan, apply |
| Refresh | the plan's first step: asking each provider for the current state of every managed object | The workflow: init, plan, apply |
| Plan | the comparison of code, state and reality, and what OpenTofu would do about it | The workflow: init, plan, apply |
| Apply | carries out the changes and writes the new state | The workflow: init, plan, apply |
| State | the file that maps each resource address to the real object it manages | State |
| Instance | one object made from a block that loops over a map, with its own address | Repetition, and a rename that must not delete |
| Moved block | says that this is the same object under a new address | Repetition, and a rename that must not delete |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check auto-iac-tofu-basics
```

## Security lens

- The TSIG key can rewrite every name in the zone: an attacker with it could point `r1.lab.example` at their own machine. Keep it out of code (environment, a secrets manager) and scope it (`update-policy` can limit a key to some names or types).
- The state file holds every attribute of every resource, and for many providers that includes passwords and keys. Treat `terraform.tfstate` as a secret: never commit it to git.
- Notice tampering: `ns1` logs each update with the key that signed it; an update not signed by `tofu` (or outside a pipeline run) is suspect.

## Further consideration

1. `tofu plan` contacted `ns1` to refresh. What would happen to the plan if `ns1` were unreachable, and why is that safer than planning from the state alone?
2. The plan you approve and the apply that runs can differ if someone changes things in between. How does saving a plan (`tofu plan -out`) and applying that file close the gap? (Lab 7 uses it.)
3. Here the state is a local file on `controller`. What goes wrong when two engineers run OpenTofu on the same project from two laptops, and what do remote state backends with locking solve?
4. Which other network objects would you rather manage with OpenTofu than with Ansible, and which never?

## Reference

- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html): DNS `UPDATE`, the message the provider sends (Concepts, Task 1); UPDATE opcode 5, the Zone/Prerequisite/Update/Additional sections, class `ANY` and `NONE` deletes, atomicity (§2, §2.5.2, §2.5.4, §3.7, Going deeper).
- [RFC 8945](https://www.rfc-editor.org/rfc/rfc8945.html): Secret Key Transaction Authentication for DNS (TSIG) (Concepts, Security lens); TSIG fields (48-bit time signed, fudge, MAC, original ID, error), `BADTIME`, recommended fudge 300 seconds (§4.2, §5.2.3, §10, Going deeper).
- [`hashicorp/dns` provider source, `resource_dns_a_record_set.go`](https://github.com/hashicorp/terraform-provider-dns/blob/main/internal/provider/resource_dns_a_record_set.go): one UPDATE with removes and inserts (Going deeper).
- [OpenTofu: Core workflow, `init`, `plan`, `apply`](https://opentofu.org/docs/intro/core-workflow/): the workflow (Concepts, Task 1).
- [OpenTofu: State](https://opentofu.org/docs/language/state/): what the state file is for (Concepts).
- [OpenTofu: `for_each`](https://opentofu.org/docs/language/meta-arguments/for_each/) and [refactoring with `moved`](https://opentofu.org/docs/language/modules/develop/refactoring/): Task 2.
- [`hashicorp/dns` provider](https://search.opentofu.org/provider/hashicorp/dns/latest): `dns_a_record_set` and the `DNS_UPDATE_*` variables (Tasks 1 and 2).
- [OpenTofu FAQ](https://opentofu.org/faq/): the fork from Terraform and its license (Concepts).
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html), again: front matter (April 1997; P. Vixie, editor, S. Thomson, Y. Rekhter, J. Bound); the abstract's "statically configured database" and "external edits to a zone's Master File"; §8, "anyone who can reach an authoritative name server" (Introduction; Concepts, why DNS needed an update message, why it has to be signed).
- [RFC 2845, Secret Key Transaction Authentication for DNS (TSIG)](https://www.rfc-editor.org/rfc/rfc2845.html), May 2000: the original TSIG specification and its authors; §1.3, secret-key MACs can authenticate DNS update requests (Going deeper: the UPDATE message).
- [RFC 8945](https://www.rfc-editor.org/rfc/rfc8945.html), again: §1.1 "simple and efficient", keys "going up quadratically", "unsuitable for general server-to-server authentication"; §1.3 the 2017 security problems and the merge of RFC 2845 and RFC 4635; §10 "computationally much less expensive" than DNSSEC signatures (Concepts; Going deeper: the UPDATE message).
- Mitchell Hashimoto, ["Terraform"](https://www.hashicorp.com/en/blog/terraform-announcement), HashiCorp blog, July 28, 2014: the launch announcement (Introduction).
