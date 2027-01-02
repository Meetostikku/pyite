# OpenTofu beyond one folder: providers, shared state, modules, environments and tests

## Introduction

**What OpenTofu is, and the problem it solves.** OpenTofu is an infrastructure-as-code tool: its
configuration files "describe the end state of your infrastructure", and it works out and makes the changes
that get there ([What is OpenTofu?](https://opentofu.org/docs/intro/)). The problem it was built for is
that one application's infrastructure is spread across providers: servers from one company,
Domain Name System (DNS) from another, a database from a third. Terraform, the tool OpenTofu comes from, described all of it as
code, worked out the order from the dependencies, and **showed an execution plan of what it would change
before changing anything**. That plan is the `tofu plan` you use.

**Where it came from.** On 28 July 2014 Mitchell Hashimoto of HashiCorp announced Terraform, "a tool for safely and
efficiently building, combining, and launching infrastructure"
([Hashimoto, 2014](https://www.hashicorp.com/blog/terraform-announcement)). Until 2023 Terraform was open
source, under the Mozilla Public License 2.0. On 10 August 2023 HashiCorp moved all its future releases to
the Business Source License 1.1, which does not allow them in a product that competes with HashiCorp
([HashiCorp, 2023](https://www.hashicorp.com/blog/hashicorp-adopts-business-source-license)).

**The fork.** Users and companies who built on Terraform published a manifesto asking for a return to an
open-source license. The manifesto had no response by 25 August, and its signers made a public fork of the
code ([OpenTofu Manifesto](https://opentofu.org/manifesto/)). On 20 September 2023 the Linux Foundation
launched the fork as OpenTofu ([Linux Foundation, 2023](https://www.linuxfoundation.org/press/announcing-opentofu)),
and on 10 January 2024 it was declared ready for general use ([Linux Foundation,
2024](https://www.linuxfoundation.org/press/opentofu-announces-general-availability)). The card "From
Terraform to OpenTofu", in the section on declarative code below, steps through the dates.

Why would a license change matter to a team that never sells software? The manifesto's worry was
uncertainty. It called the new terms vague: they turn on what counts as competing with HashiCorp, and every
company would have to judge that for itself, now and after any later change to the terms or to HashiCorp's
products. That is a risk under tools that people had already built their infrastructure on.

The fork's second decision was who should own it. The manifesto's answer was the Linux Foundation: it says
that arrangement keeps the tool open and neutral, "not at the whim of any one company" ([OpenTofu
Manifesto](https://opentofu.org/manifesto/)).

Decisions are split in a similar spirit. A core team picks
features and fixes, a steering committee decides the big changes, and major changes to the core go through a
public request for comments (RFC). Several of those documents are cited in this module, because they record
why a feature works as it does.

**Where it's used today.** On 23 April 2025 the project was also accepted into the Cloud Native
Computing Foundation (CNCF), at its Sandbox level ([CNCF](https://www.cncf.io/projects/opentofu/)). At
general availability the Linux Foundation named Cloudflare, Buildkite, GitLab and Oracle among its
corporate backers and technology partners ([Linux Foundation,
2024](https://www.linuxfoundation.org/press/opentofu-announces-general-availability)). GitLab's
documentation now uses OpenTofu for its infrastructure-as-code examples: GitLab can keep OpenTofu's state,
host a registry of OpenTofu modules, show OpenTofu's results in merge requests (GitLab's pull requests), and add validate, plan and
apply jobs to a pipeline ([GitLab docs](https://docs.gitlab.com/user/infrastructure/iac/)).

**Where this lesson fits.** This is the first lesson of the module `auto-opentofu` (OpenTofu in depth), in
the Automation area. It starts where `auto-iac-tofu-basics` and `auto-iac-tofu-state` left one person
running OpenTofu in one folder, and asks what changes for a team. The reading `tofu-reading-state`, the
series `tofu-infra` (`tofu-infra-modules` to `tofu-infra-test`) and the tickets of `tofu-troubleshooting`
put each answer in a lab.

## Before you start

This module starts where two labs of `auto-iac-intro` stopped, and doesn't teach them again:

- `auto-iac-tofu-basics`: providers and resources, `tofu init`, `plan` and `apply`, the state file,
  `for_each`, a `moved` block and outputs, all against a DNS server.
- `auto-iac-tofu-state`: code against state against reality, `import`, drift found by a plan, and why
  OpenTofu never touches what its state doesn't hold.

It also builds on `sot-primer`: NetBox as the record of how the network should be. Some examples here
use NetBox objects; the labs that follow manage DNS records and inventory files.

You should also know what a commit and a pull request are in Git, what a DNS zone and an address record are, and
what an Ansible playbook does, because the lesson compares OpenTofu with Ansible.

## The big picture

In `auto-iac-tofu-basics` one person ran OpenTofu in one folder on one controller. The code, the state
file and the provider all lived there, and that was fine. Now picture the same code in a team of five, for
two copies of the network, one called staging and one called prod. Questions appear that one folder never
asked.

Which provider version does everybody run? Where does the state live, so that five people don't
keep five different records? What stops two of them applying at the same moment? How do you write the
DNS and NetBox resources for a router once and use them for twenty routers? How do you keep staging's
changes away from prod? And how do you know a change works before anyone applies it?

```show
title: "Six questions one folder never asked"
text: "The team's questions, and where in this module each one is answered."
simplifies: "One line per answer; each lab has the details."
scene: {type: table}
tables:
  questions:
    columns: [question, answer, lab]
    rows:
      - ["which provider version?", "version constraints, lock file", this lesson]
      - ["one record, not five?", state in PostgreSQL, tofu-infra-shared-state]
      - ["two applies at once?", the backend's lock, tofu-infra-shared-state]
      - ["write it once, use twenty?", a module with inputs, tofu-infra-modules]
      - ["keep staging off prod?", one state per environment, tofu-infra-environments]
      - ["works before apply?", tofu test, tofu-infra-test]
simulate:
  - caption: "Five people, five laptops: the same code must mean the same providers. Version constraints and the lock file pin them."
    mark: {questions: {"which provider version?": info}}
  - caption: "The state moves off one disk into a shared backend, and the backend's lock lets only one apply write at a time."
    mark: {questions: {"one record, not five?": info, "two applies at once?": info}}
  - caption: "The DNS and NetBox resources for one router become a module, called once per router."
    mark: {questions: {"write it once, use twenty?": info}}
  - caption: "Staging and prod get a state each, and tofu test checks the code before anyone applies it."
    mark: {questions: {"keep staging off prod?": info, "works before apply?": ok}}
```

This lesson answers each of those in turn. It has nothing to run; the labs that follow put a controller,
a DNS server and a PostgreSQL database in your lab, offline, and you do every step there.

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
  updates or NetBox's Representational State Transfer (REST) API, and turns OpenTofu's resources into calls to it.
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

### Where OpenTofu comes from, and why its files say `terraform`

The Introduction tells how OpenTofu began as a fork of Terraform. So OpenTofu reads the same language: the `terraform` block, `.terraform.lock.hcl` and
`terraform.tfstate` are names kept from before the fork, and providers keep names such as
`hashicorp/dns`. The card below steps through the dates.

```show
title: From Terraform to OpenTofu
text: "The dates behind the tool, and why its files still say terraform (HashiCorp blog 2014 and 2023, the OpenTofu Manifesto, Linux Foundation 2023 and 2024)."
simplifies: "Five dates; the details of the Business Source License and the OpenTF name the fork used for its first weeks are left out."
stage:
  nodes:
    hashicorp: {at: [40, 40], icon: "🏢", label: HashiCorp}
    terraform: {at: [260, 40], icon: "🔧", label: Terraform}
    users: {at: [480, 40], icon: "👥", label: users and companies}
    lf: {at: [260, 240], icon: "🤝", label: Linux Foundation}
    tofu: {at: [480, 240], icon: "🔧", label: OpenTofu}
  links:
    - hashicorp-terraform
    - terraform-users
    - {users-tofu: fork}
    - lf-tofu
tables:
  "the tool":
    columns: [date, what happened]
    rows: []
simulate:
  - caption: "28 July 2014: HashiCorp announces Terraform. Infrastructure across several providers, written as code, with an execution plan shown before anything changes (HashiCorp blog, 2014)."
    send:
      - {from: hashicorp, to: terraform, label: announced}
      - {from: terraform, to: users, label: execution plan, at: 0.8}
    ports: {terraform:hashicorp: {text: MPL 2.0, tone: ok}}
    tables: {"the tool": {set: [[28 July 2014, Terraform announced]]}}
  - caption: "10 August 2023: HashiCorp moves future releases from the Mozilla Public License 2.0 to the Business Source License 1.1 (HashiCorp blog, 2023)."
    send: [{from: hashicorp, to: terraform, label: BSL 1.1, color: "#c92a2a"}]
    ports: {terraform:hashicorp: {text: BSL 1.1, tone: bad}}
    tables: {"the tool": {set: [[10 August 2023, license changed to BSL 1.1]]}}
  - caption: "25 August 2023: the manifesto's request goes unanswered, and its signers make a public fork (OpenTofu Manifesto)."
    send:
      - {path: [users, terraform, hashicorp], label: manifesto, color: "#e8590c", drop: no response}
      - {from: users, to: tofu, label: public fork, at: 1.2}
    tables: {"the tool": {set: [[25 August 2023, public fork]]}}
  - caption: "20 September 2023: the Linux Foundation launches OpenTofu, with neutral governance (Linux Foundation, 2023)."
    send: [{from: lf, to: tofu, label: launch, color: "#2b8a3e"}]
    ports: {tofu:lf: {text: launched, tone: ok}}
    tables: {"the tool": {set: [[20 September 2023, OpenTofu launched]]}}
  - caption: "10 January 2024: OpenTofu is generally available (Linux Foundation, 2024). The language, the lock file and the providers carry over, which is why the files still say terraform."
    send: [{from: tofu, to: users, label: same language, color: "#2b8a3e"}]
    ports: {tofu:users: {text: generally avail., tone: ok}}
    tables: {"the tool": {set: [[10 January 2024, generally available]]}}
```

```show
title: Running each one twice
text: "A shell script that sends one nsupdate, and an OpenTofu configuration with one record, each run twice against ns1. Then one line of the script is changed."
simplifies: "The script adds r9, OpenTofu manages r1, so the two don't touch each other's record. tofu apply's output is cut to its plan and summary lines, and dig's server and type are left out; the TSIG key comes from the environment."
scene:
  - {type: terminal, id: sh, host: "add-record.sh (nsupdate)", prompt: "$", from: "throwaway on tofu-infra-modules' ctl and ns1 (BIND 9.18), Dec 21"}
  - {type: terminal, id: tofu, host: "OpenTofu: one record", prompt: "$", from: "throwaway on tofu-infra-modules' ctl, OpenTofu 1.13.12, Dec 21"}
simulate:
  - caption: "First run of each. The script sends its step, add r9 A 10.255.0.9. OpenTofu's state is empty and the code asks for r1, so its plan is one create."
    run:
      sh: {cmd: sh add-record.sh, out: nsupdate exit 0}
      tofu:
        cmd: tofu apply -auto-approve
        out: |2
            # dns_a_record_set.r1 will be created
          Plan: 1 to add, 0 to change, 0 to destroy.
          Apply complete! Resources: 1 added, 0 changed, 0 destroyed.
        hl: {"1 to add": info}
  - caption: "Second run. The script doesn't know what it did, so it sends the same step again; this time DNS itself drops the identical record, which is luck, not the script's care. OpenTofu reads r1 back, finds code, state and ns1 the same, and plans nothing."
    run:
      sh:
        cmd: sh add-record.sh; dig +noall +answer r9.lab.example
        out: |
          nsupdate exit 0
          r9.lab.example.         300     IN      A       10.255.0.9
      tofu:
        cmd: tofu apply -auto-approve
        out: |
          dns_a_record_set.r1: Refreshing state... [id=r1.lab.example.]
          No changes. Your infrastructure matches the configuration.
        hl: {"No changes.": ok}
  - caption: "Someone changes the script's address to 10.255.0.99 and runs it. The step only says add, so ns1 now has both addresses. A step list never removes what an earlier version of it made; OpenTofu's state is how it knows what to remove."
    run:
      sh:
        cmd: sh add-record.sh; dig +noall +answer r9.lab.example    # now 10.255.0.99
        out: |
          nsupdate exit 0
          r9.lab.example.         300     IN      A       10.255.0.99
          r9.lab.example.         300     IN      A       10.255.0.9
        hl: {"10.255.0.99": warn}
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

Each entry answers two questions for OpenTofu, where the plug-in comes from and which versions will do, and
gives it a name to use in the rest of the code:

- `dns` and `netbox` are **local names**: what the rest of this configuration calls each provider.
- `source` is the provider's address, `[<HOSTNAME>/]<NAMESPACE>/<TYPE>`. With no hostname it means the
  public registry (a directory of providers, explained below), `registry.opentofu.org`, so `hashicorp/dns` is `registry.opentofu.org/hashicorp/dns`.
- `version` is a constraint. `"3.6.2"` allows that version only; `">= 3.6"` allows it and anything newer.
  The documentation advises a root module (the folder you run `tofu apply` in) to set both a lowest and a
  highest version, and a module meant for reuse to set only the lowest it is known to work with.

`tofu init` finds a version of each provider that fits its constraint and installs it. Normally it asks
the registry over the internet. In PYITE there is no internet at lab time, so the controller's OpenTofu
configuration file (`/etc/pyite/tofu.rc`, found through the `TF_CLI_CONFIG_FILE` variable) points
`tofu init` at a **filesystem mirror**: a folder in the image that holds exactly `hashicorp/dns` 3.6.2,
`hashicorp/local` 2.9.1 and `e-breuninger/netbox` 6.0.1. A constraint that none of those satisfies fails at
once, which is why every lab pins those versions.

### Why providers are separate programs

It would be simpler to ship the support for DNS, NetBox and every cloud together with the tool, and
Terraform once did. The cost is that a fix to one provider has to wait for a release of the whole tool.
Terraform 0.10.0 took the providers out of the main download: they got their own releases
and version numbers, and the init command began to install them ([Terraform changelog,
0.10.0](https://github.com/hashicorp/terraform/blob/v0.10.0/CHANGELOG.md)). OpenTofu inherited that split.
It is also why init is a step you can't skip.

A provider doesn't run inside OpenTofu either. The plug-in library that Terraform used, and that OpenTofu
still uses, starts each plug-in as a process of its own and talks to it by remote procedure call (RPC), a
way of calling a function in another program.

Its authors list what that buys: a plug-in that crashes
doesn't take the main program down, a plug-in sees only what it is handed and not the whole program's
memory, and installing one means putting a file in the right place. They name the price too, which is speed:
a library loaded into the same process would be much faster, but they say they never needed it
([go-plugin](https://github.com/hashicorp/go-plugin)).

The split has one more consequence, and the rest of this section is about it. Once plug-ins have versions of
their own, "the same code" no longer means "the same behavior". Somebody has to write down which plug-in
goes with the code.

<details class="deeper"><summary>Going deeper: when providers became separate downloads</summary>

Terraform 0.10.0, which took the providers out of the main download, came out on
2 August 2017 ([Terraform changelog,
0.10.0](https://github.com/hashicorp/terraform/blob/v0.10.0/CHANGELOG.md)).

</details>

### Where the registry's answers come from

After the fork, OpenTofu needed a registry of its own, a directory that turns a provider's name into a list
of versions, download addresses and checksums. The design that OpenTofu's repository records as its stable
registry proposal borrowed from Homebrew, the package manager: one public Git repository with an index file per provider and module, changed by reviewed
contributions, and a simple layer that serves those files ([registry
RFC](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20231017-homebrew-like-registry-design.md)).
What the registry says about a provider can therefore be read, and its history checked, by anyone.

A directory like this is only useful if its answers don't change. The registry's policy treats a published
version as fixed: its files and checksums are never altered in place, and a buggy release is answered with a
new version, not a quiet replacement. Removal is kept for exceptional cases such as malicious code or a
leaked secret ([registry policy](https://github.com/opentofu/registry/blob/main/POLICY.md)). The lock file
below lets you check that promise yourself instead of trusting it.

<details class="deeper"><summary>Going deeper: who proposed the registry</summary>

The registry proposal was written by the contributor RLRabinowitz in October 2023 ([registry
RFC](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20231017-homebrew-like-registry-design.md)).

</details>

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

Notice what the checksums do and don't promise. The documentation calls the approach **trust on first use**:
you decide, by whatever means you like, that the package is good on the day you add it, and from then on
OpenTofu raises an error if the same version ever arrives with different contents ([Dependency Lock
File](https://opentofu.org/docs/language/files/dependency-lock/)). It can't tell you that the first copy was
honest. It is like photographing a delivery on arrival: the picture proves later whether something was
swapped, not whether the shop sent the right thing.

The lock file is younger than the version constraint: before it existed, each install took the newest
version that the constraint allowed (the fold below has the date). The upgrade option still tells
OpenTofu to disregard the recorded selection and pick the newest version that fits ([Dependency Lock
File](https://opentofu.org/docs/language/files/dependency-lock/)). The trade-off is that nothing
moves by itself any more, and that includes security fixes. A team that locks its providers also has to plan
when it unlocks them.

<details class="deeper"><summary>Going deeper: when the lock file arrived</summary>

Terraform 0.14.0 added it on 2 December 2020. Its changelog says init writes the file so that
Terraform can make the same version selections in future ([Terraform changelog,
0.14.0](https://github.com/hashicorp/terraform/blob/v0.14.0/CHANGELOG.md)).

</details>

The documentation says plainly: "You should include this file in your version control repository". Then
an upgrade is a change to a file, reviewed like any other change (`gitops-primer`), not something that
happens to whoever runs `init` on the wrong day.

To move to a newer version on purpose, you change the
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

```show
title: tofu init, before and after the lock file
text: "A folder whose code asks for the NetBox provider at >= 6.0, initialized once with no lock file, then copied with only its code and the lock file and initialized again."
simplifies: "init's output is cut to the provider lines; its warning that the hashes cover only linux_arm64 (a filesystem mirror) is left out. The mirror holds one 6.x, so both inits get 6.0.1: the second says why."
scene: {type: terminal, host: "root@ctl: /root/trial/lock", prompt: "#", from: "throwaway on pyite/auto (filesystem mirror), OpenTofu 1.13.12, Dec 21"}
simulate:
  - caption: "No lock file yet. init finds the versions that match the constraint and installs the newest it can reach, 6.0.1, then writes .terraform.lock.hcl."
    run:
      cmd: tofu init
      out: |
        - Finding e-breuninger/netbox versions matching ">= 6.0.0"...
        - Installing e-breuninger/netbox v6.0.1...
        - Installed e-breuninger/netbox v6.0.1 (unauthenticated)

        OpenTofu has created a lock file .terraform.lock.hcl to record the provider
        selections it made above. Include this file in your version control repository
      hl: {"Finding e-breuninger/netbox versions matching": info, "created a lock file": ok}
  - caption: "The lock file records the exact version chosen, the constraint it was chosen under, and a hash of the package. This is the file that goes into Git."
    run:
      cmd: cat .terraform.lock.hcl
      out: |
        provider "registry.opentofu.org/e-breuninger/netbox" {
          version     = "6.0.1"
          constraints = ">= 6.0.0"
          hashes = [
            "h1:ed5qAq5O9JkzQWqGKUPQ2cFkl+kUW8GpRxf6v/8QVoc=",
          ]
        }
      hl: {"version     = \"6.0.1\"": ok}
  - caption: "A colleague's copy: the code and the lock file, nothing else. init doesn't look for the newest version any more; it reuses the one in the lock file, and checks the package against its hash."
    run:
      cmd: tofu init    # in a fresh folder with versions.tf and .terraform.lock.hcl
      out: |
        - Reusing previous version of e-breuninger/netbox from the dependency lock file
        - Installing e-breuninger/netbox v6.0.1...
        - Installed e-breuninger/netbox v6.0.1 (unauthenticated)
      hl: {"Reusing previous version": ok}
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
something she made.

The documentation's answer is that "Remote state is the recommended solution to this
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
- `Operation`, `Who`, `Version` and `Created` describe a lock request: what, as which user on which host,
  with which OpenTofu, since when. With the `pg` backend they are the values of the run that just failed,
  your own: here `OperationTypePlan`, although the holder was an apply. The holder is found in the
  database instead, and `tofu-reading-state` shows how.

Ben can also ask OpenTofu to wait: `-lock-timeout=60s` makes it retry for up to that long before giving up.
The lab `tofu-infra-shared-state` uses the `pg` backend, which keeps the state in a PostgreSQL database
and locks it there; the next reading, `tofu-reading-state`, takes it apart.

Two more facts about state matter as soon as it is shared. It holds every attribute of every resource,
and the documentation warns that it "can contain sensitive data", such as an initial password, so access
to the backend is access to those secrets. And an output marked `sensitive = true` is hidden on screen
but still recorded in the state in clear text.

```show
title: Two people, one record
text: "Ana and Ben share one state in PostgreSQL. Ana starts an apply and sits at its yes prompt; Ben runs a plan, then an apply that waits. Every arrow is one statement in PostgreSQL's log."
simplifies: "Ana and Ben stand for Sam on ctl2 and you on ctl in tofu-infra-shared-state's run, with log_statement = all switched on. The second key each try also takes and frees at once (for new workspaces) is left out; so are the replies, except where OpenTofu printed one."
scene:
  type: ladder
  parties: [{ana: "Ana: tofu apply"}, {pg: "pg backend"}, {ben: "Ben: plan, apply"}]
  from: "tofu-infra-shared-state, pg's log (log_statement = all), OpenTofu 1.13.12, Dec 21 run"
simulate:
  - caption: "Ana's apply takes the state's lock before it reads the state: advisory lock 1, the id of the row default. It keeps it while she reads the plan."
    send:
      - {from: ana, to: pg, label: "pg_try_advisory_lock(1)", time: "05:30:31.034"}
    mark: {ana: "holds the lock"}
  - caption: "Ben runs tofu plan. The lock is taken, so OpenTofu stops at once with Error acquiring the state lock. Its Lock Info describes Ben's own request (a plan, root@ctl): the pg backend can't say who holds the lock."
    send:
      - {from: ben, to: pg, label: "pg_try_advisory_lock(1)", time: "05:30:43.678"}
      - {from: pg, to: ben, label: "Workspace is already locked: default", color: "#c92a2a",
         pdu: {proto: OpenTofu Lock Info, ID: 2bf264ee-6de1-44ca-8733-f836452ad3fc, Operation: OperationTypePlan, Who: root@ctl, Version: 1.13.12}}
  - caption: "Ben runs tofu apply -lock-timeout=2m instead. It tries again and again, each wait twice the last (1, 2, 4, 8, 16 s), holding nothing in between."
    send:
      - {from: ben, to: pg, label: "try 1", time: "05:30:46.118"}
      - {from: ben, to: pg, label: "try 2", time: "05:30:47.127"}
      - {from: ben, to: pg, label: "try 3", time: "05:30:49.137"}
      - {from: ben, to: pg, label: "tries 4 to 6", time: "05:30:53.147"}
  - caption: "Ana closes the prompt without yes. Her apply is canceled and frees the lock."
    send:
      - {from: ana, to: pg, label: "pg_advisory_unlock(1)", time: "05:31:31.001"}
    mark: {ana: null}
  - caption: "Ben's next try gets it. His apply reads the state as Ana left it, writes the new one and frees the lock. The two never wrote the state at the same time."
    send:
      - {from: ben, to: pg, label: "pg_try_advisory_lock(1)", time: "05:31:33.220", color: "#2b8a3e"}
      - {from: ben, to: pg, label: "INSERT INTO states (name, data)", time: "05:31:33.487"}
      - {from: ben, to: pg, label: "pg_advisory_unlock(1)", time: "05:31:33.491"}
```

```quiz
question: "Ben's apply stops with Error acquiring the state lock. He asks around, and Ana says her apply started two minutes ago. What should he do?"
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

Every router needs the same few things: a DNS record for its loopback, and in NetBox a device and its
addresses. Written out per router, that is the same blocks with different names, repeated, and a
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

The aim is to let you talk about the network in terms of its design, "a router", instead of its smallest
parts, "a record, a device, two addresses".

The documentation also advises keeping the tree of modules flat,
with one level of children under the root. A module is handed what it depends on; it doesn't create a
private copy. So the root can wire the same modules together in different ways ([Module
Composition](https://opentofu.org/docs/language/modules/develop/composition/)).

The price of modules is
distance: to learn what a call really makes, a reader has to open another folder, and the documentation
warns that over-using modules can make a configuration harder to understand and maintain ([Creating
Modules](https://opentofu.org/docs/language/modules/develop/)).

`count` and `for_each` work on a module too, so one block can call it once per router in a map, as
`auto-iac-tofu-basics` did for a single resource. The documentation also gives a warning: a module
should "raise the level of abstraction", modeling one idea built from several resources. A module that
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

Before this block existed, the fix was a command typed by hand against the state, and everybody who used a
shared module had to type it after upgrading. The block lets the module's author
write the move down once, in the code, so each user's next plan carries it out ([Terraform changelog,
1.1.0](https://github.com/hashicorp/terraform/blob/v1.1.0/CHANGELOG.md)). It also means the move is reviewed
with the change that caused it.

<details class="deeper"><summary>Going deeper: when the moved block arrived</summary>

It arrived in Terraform 1.1.0, on 8 December 2021 ([Terraform changelog,
1.1.0](https://github.com/hashicorp/terraform/blob/v1.1.0/CHANGELOG.md)).

</details>

With it, the same trial planned `# local_file.r1 has moved to module.r1.local_file.this` and
`Plan: 1 to add, 0 to change, 0 to destroy.` (the one add being r2's new file). The documentation strongly
recommends keeping `moved` blocks once they are written, since anyone whose state still has the old
address needs them.

```show
title: A refactor into a module, with and without moved
text: "The lab tofu-infra-modules moves the portal's three resources into module.portal. The same plan, run once without the moved blocks and once with them."
simplifies: "Both plans are cut to their action lines and summary. Without moved is a run on a copy of the lab's folder; with moved is the lab's own Task 2."
scene:
  - {type: terminal, id: without, host: "without moved blocks", prompt: "#", from: "tofu-infra-modules, a copy of live/, OpenTofu 1.13.12, Dec 21 run"}
  - {type: terminal, id: with, host: "with moved blocks", prompt: "#", from: "tofu-infra-modules, Task 2, OpenTofu 1.13.12, README run"}
simulate:
  - caption: "Without moved, the old addresses are in the state and not in the code, and the new ones the other way round. To OpenTofu that is three objects to destroy and three new ones to create."
    run:
      without:
        cmd: tofu plan
        out: |2
            # dns_a_record_set.portal will be destroyed
            # (because dns_a_record_set.portal is not in configuration)
            # dns_cname_record.portal_www will be destroyed
            # local_file.portal_inventory will be destroyed
            # module.portal.dns_a_record_set.this will be created
            # module.portal.dns_cname_record.alias["www"] will be created
            # module.portal.local_file.inventory will be created
          Plan: 3 to add, 0 to change, 3 to destroy.
        hl: {"3 to destroy": bad}
  - caption: "With a moved block per object, OpenTofu re-files the same objects under their new addresses. Nothing is destroyed, so ns1 never loses the portal's name."
    run:
      with:
        cmd: tofu plan
        out: |2
            # dns_a_record_set.portal has moved to module.portal.dns_a_record_set.this
            # dns_cname_record.portal_www has moved to module.portal.dns_cname_record.alias["www"]
            # local_file.portal_inventory has moved to module.portal.local_file.inventory

          Plan: 0 to add, 0 to change, 0 to destroy.
        hl: {"has moved to": ok, "0 to destroy": ok}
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
its table had a `default` row and a `staging` row after `tofu workspace new staging`.

The documentation describes workspaces as "technically equivalent to renaming your state file", and that is
both their charm and their limit. The selected workspace is remembered only in your working folder, so it
is easy to forget which one you are in. And all of them sit in one backend, behind the same credentials.

What workspaces save is effort. Every working folder has its own copy of the plug-ins and modules, and has
to be updated and initialized separately; workspaces share one working copy and one set of downloads
([Managing Workspaces](https://opentofu.org/docs/cli/workspaces/)). That is a good bargain for a copy you
will throw away next week, and a poor one for prod, where the separation is what you want to pay for.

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

<details class="deeper"><summary>Going deeper: how young tofu test is</summary>

It is fairly young. OpenTofu's first stable release, 1.6, in January 2024, listed a testing
feature among its main additions ([Linux Foundation,
2024](https://www.linuxfoundation.org/press/opentofu-announces-general-availability)).

</details>

```show
title: One tofu test file, four runs
text: "The module test of tofu-infra-test: two runs check values in the plan, two expect a variable's validation to fail. Then the same file against the module before its validation rules existed."
simplifies: "Plan runs against mock providers, so nothing is created. The second output is cut to the first failing run."
scene: {type: terminal, host: "root@ctl: modules/service", prompt: "#", from: "tofu-infra-test, Tasks 2 and 3, OpenTofu 1.13.12, README run"}
simulate:
  - caption: "The first two runs plan the module and their asserts hold: the name comes out as portal.lab.example, and as portal.stg.lab.example in staging's zone."
    run:
      cmd: tofu test
      out: |
        tests/service.tftest.hcl... pass
          run "names_in_the_default_zone"... pass
          run "names_in_the_staging_zone"... pass
      hl: {"names_in_the_default_zone\"... pass": ok}
  - caption: "The other two set ttl = 5 and name = Portal, and list the variable in expect_failures. Each variable's validation refuses its value, which is what the run asked for: both pass."
    run:
      out: |2
          run "ttl_too_short_is_refused"... pass
          run "name_with_capitals_is_refused"... pass

        Success! 4 passed, 0 failed.
      hl: {"4 passed, 0 failed": ok}
  - caption: "Before the validation rules existed, ttl = 5 planned without complaint, and that is the failure: the test caught a missing check before any apply."
    run:
      cmd: tofu test    # before the validation blocks
      out: |2
          run "ttl_too_short_is_refused"... fail

        Error: Missing expected failure
        The checkable object, var.ttl, was expected to report an error but did not.
      hl: {"Missing expected failure": bad}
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

The documentation adds that OpenTofu "is not mutually exclusive with other systems". In the
labs, OpenTofu makes the objects exist (a DNS name, a NetBox device), and Ansible configures
what runs on them.

```show
title: "Which tool, job by job"
text: "The four jobs in the table, and the question that sorts them: does something have to remember what was made, so it can be removed later?"
simplifies: "Four jobs from the labs; teams also weigh what they already run."
scene:
  type: lanes
  lanes: [{tofu: OpenTofu}, {ans: Ansible}]
  slots: [{dns: DNS record}, {nb: NetBox device}, {svc: a service}, {rtr: router config}]
simulate:
  - caption: "A DNS record and a NetBox device are objects in an API, created and one day deleted. OpenTofu's state remembers them, so deleting the code deletes them."
    pins: {now: nb}
    mark: {tofu.dns: {text: state + plan, tone: ok}, tofu.nb: {text: state + plan, tone: ok}, ans.dns: muted, ans.nb: muted}
  - caption: "A service on a server that already exists is settings to make match, in order: Ansible's tasks."
    pins: {now: svc}
    mark: {ans.svc: {text: tasks in order, tone: ok}, tofu.svc: muted}
  - caption: "A router's running configuration, pushed and checked in steps: Ansible again."
    pins: {now: rtr}
    mark: {ans.rtr: {text: push and check, tone: ok}, tofu.rtr: muted}
  - caption: "Both can read the same source of truth: OpenTofu makes the objects exist, Ansible configures what runs on them."
    mark: {tofu.dns: {text: one source of truth, tone: info}, ans.rtr: {text: one source of truth, tone: info}}
```

```mermaid
flowchart TD
  Q{"Does the thing need a<br/>record of what was made,<br/>so it can be removed later?"}
  Q -- "yes: API objects" --> T["OpenTofu<br/>(plan, state)"]
  Q -- "no: settings on an<br/>existing machine" --> A["Ansible<br/>(tasks, inventory)"]
  T --> B["both read one source<br/>of truth"]
  A --> B
```

```quiz
question: "A team wants to create twenty prefixes in NetBox for a new site, and remove them again if the site is canceled. Which tool fits, and why?"
choices:
  - text: "OpenTofu, because its state records the twenty prefixes it made, so canceling the site is deleting the code and applying the plan"
    correct: true
    why: "Objects in an API that must later be removed are what state is for; the plan lists every prefix it will remove before it does."
  - text: "Ansible, because NetBox is a server that already exists"
    why: "NetBox the server exists, but the prefixes are objects in its API; removing them with Ansible needs a second playbook that lists each one with state: absent."
  - text: "Either: they keep the same records"
    why: "Ansible keeps no record of what a playbook made; OpenTofu's state is that record."
```

## Summary

- An OpenTofu configuration describes the end result, not the steps. Each plan compares the code with the state and with reality and proposes only the difference, including the removal of what the code no longer asks for.
- Providers are separate programs with their own versions. The version constraint says which versions are allowed, and the lock file records the exact one chosen, with checksums of its package.
- The lock file belongs in Git. A newer provider then arrives as a reviewed change, not by accident of who ran init on which day.
- A team needs one shared state. With a state on each laptop, each person plans from a different picture of what exists.
- The state lock lets one run at a time write the state. A second run stops with an error or waits, so neither overwrites the other's record.
- A module is one definition used many times, with input variables going in and outputs coming back. When existing objects move into a module, a moved block keeps them from being destroyed and created again.
- Workspaces separate only the state. Environments that need their own credentials and access, such as prod, get a root module and a backend each.
- A test file checks that the code does what was meant, which validation can't. OpenTofu fits objects that must later be removed, and Ansible fits settings on machines that already exist.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Declarative | you write the end result you want, not the steps to get there | Declarative against procedural |
| Provider | a plug-in that knows one system's API and turns resources into calls to it | Providers and the lock file |
| Version constraint | the rule in the code that says which versions of a provider will do | Providers and the lock file |
| Registry | a directory that turns a provider's name into versions, download addresses and checksums | Where the registry's answers come from |
| Lock file | the exact provider versions a configuration uses, with checksums of their packages | What the lock file records |
| Trust on first use | you decide the first copy is good, and a later copy with different contents raises an error | What the lock file records |
| State | OpenTofu's record of which real object belongs to which resource in the code | State as the shared record |
| Backend | where the state is kept: a local file by default, or a shared store | State as the shared record |
| State lock | a mark that says someone is changing the state now, so nobody else can write it | State as the shared record |
| Module | a folder of OpenTofu files used together, with inputs and outputs | Modules: inputs, outputs, and one definition used many times |
| Workspace | one of several named states for the same code and backend | Environments: workspaces or separate roots |
| Run block | one test case in a test file; it plans or applies the code and checks conditions | Testing a configuration with tofu test |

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
- `tofu-infra-modules`: a service's DNS records and inventory file factored into one module with inputs
  and outputs, called twice, with `moved` blocks so nothing is recreated.
- `tofu-infra-shared-state`: the state moved into PostgreSQL with the `pg` backend; two applies at once,
  and the second waits on the lock.
- `tofu-infra-environments`: staging and prod from the same modules, workspaces against separate roots,
  and why prod gets its own state.
- `tofu-infra-test`: `tofu test` with assertions on the plan, `validate` and `fmt -check`; a broken
  variable makes a test fail.
- `tofu-troubleshooting`: tickets with hidden faults in locks, the lock file and plans.
- `auto-iac-tofu-basics`, `auto-iac-tofu-state`, `auto-iac-pipeline`: OpenTofu's first steps in
  `auto-iac-intro`.

## Reference

- [Terraform CHANGELOG, 0.10.0](https://github.com/hashicorp/terraform/blob/v0.10.0/CHANGELOG.md), 2 August 2017: providers released separately and installed by init, version constraints (why providers are separate programs).
- [Terraform CHANGELOG, 0.14.0](https://github.com/hashicorp/terraform/blob/v0.14.0/CHANGELOG.md), 2 December 2020: the lock file, and the earlier behavior of always taking the newest allowed version (the lock file).
- [Terraform CHANGELOG, 1.1.0](https://github.com/hashicorp/terraform/blob/v1.1.0/CHANGELOG.md), 8 December 2021: moved blocks, so users of a shared module don't move state by hand (modules).
- [Terraform CHANGELOG, 1.6.0](https://github.com/hashicorp/terraform/blob/v1.6.0/CHANGELOG.md), 4 October 2023: the test command leaves its experimental phase (testing).
- HashiCorp, [go-plugin README](https://github.com/hashicorp/go-plugin): plug-ins as subprocesses over RPC, the benefits, and the performance given up; OpenTofu 1.13.12 lists the library in its [go.mod](https://github.com/opentofu/opentofu/blob/v1.13.12/go.mod) (why providers are separate programs).
- RLRabinowitz, ["Homebrew-like Registry Design"](https://github.com/opentofu/opentofu/blob/v1.13.12/rfc/20231017-homebrew-like-registry-design.md), OpenTofu RFC, issue opened 17 October 2023: one Git repository of index files and a serving layer (the registry).
- [OpenTofu Registry README](https://github.com/opentofu/registry) and [policy](https://github.com/opentofu/registry/blob/main/POLICY.md): the repository of registry metadata; version immutability and the exceptions (the registry).
- [OpenTofu FAQ](https://opentofu.org/faq/): the core team, the steering committee and the public RFC process (where OpenTofu comes from).
- Cloud Native Computing Foundation, [OpenTofu project page](https://www.cncf.io/projects/opentofu/): accepted on 23 April 2025 at the Sandbox level (Introduction).
- [OpenTofu: Creating Modules](https://opentofu.org/docs/language/modules/develop/): the warning against over-using modules (modules).
- [OpenTofu: Module Composition](https://opentofu.org/docs/language/modules/develop/composition/): a flat module tree, modules that receive their dependencies (modules).
- Mitchell Hashimoto, ["Terraform"](https://www.hashicorp.com/blog/terraform-announcement), HashiCorp blog, 28 July 2014: "a tool for safely and efficiently building, combining, and launching infrastructure"; infrastructure across several providers as code; dependencies inferred; execution plans before changes (Introduction).
- HashiCorp, ["HashiCorp adopts Business Source License"](https://www.hashicorp.com/blog/hashicorp-adopts-business-source-license), 10 August 2023: future releases move from MPL 2.0 to BSL 1.1; no use in a competitive offering (Introduction).
- [The OpenTofu Manifesto](https://opentofu.org/manifesto/): the request to return to an open-source license, a public fork after no response by August 25 (Introduction).
- Linux Foundation, ["Linux Foundation Launches OpenTofu"](https://www.linuxfoundation.org/press/announcing-opentofu), 20 September 2023, and ["OpenTofu Announces General Availability"](https://www.linuxfoundation.org/press/opentofu-announces-general-availability), 10 January 2024: general availability, the 1.6 testing feature, corporate backers and technology partners (Introduction; testing).
- [OpenTofu: What is OpenTofu?](https://opentofu.org/docs/intro/): configuration files "describe the end state of your infrastructure"; providers; plan and apply (Introduction; declarative against procedural).
- GitLab, [Infrastructure as Code with OpenTofu and GitLab](https://docs.gitlab.com/user/infrastructure/iac/): GitLab as OpenTofu state storage, a module registry, the merge request integration, and the OpenTofu CI/CD component with validate, plan and apply (Introduction).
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
- PYITE trial on `pyite/auto` (OpenTofu 1.13.12, hashicorp/local 2.9.1, PostgreSQL 18.7, Dec 18 2026): the lock-file and state-lock errors, the refactor plans with and without `moved`, the workspace rows in the pg table and the `tofu test` output shown (outputs labeled as examples above).
