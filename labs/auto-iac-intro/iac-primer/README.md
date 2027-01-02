# Infrastructure as code: what Ansible and OpenTofu each do

## Introduction

**What infrastructure as code is.** Infrastructure as code means writing down, in text files, how your
systems should be set up, and letting a program make the real systems match. Routers, servers and Domain
Name System (DNS) records all count as infrastructure here. The files go in version control, so every
change has an author, a reason and a review, and the files, not anyone's memory, say what the network
should look like.

**The problem it solves.** A network changed by hand has no written-down target. Someone logs in, types a
change, checks it, logs out, and hopes they remembered the other routers. After a year of that, nobody can
say what a router *should* look like, only what it looks like now. Routers that ought to match drift apart
one hand edit at a time, and repeating a change safely becomes guesswork.

**Where it came from.** The idea is older than either tool in this module. In 1993 Mark Burgess, at Oslo
University, wrote the first version of CFEngine. The problem it addressed, in his words, was heterogeneity
and consistency: many different kinds of Unix machine that should all be set up alike. By 2010 he
estimated CFEngine was on more than a million machines ([Burgess, 2010](https://www.usenix.org/event/config10/burgess.pdf)).
The section "Describing, not typing" shows the idea CFEngine started from, and its card follows
CFEngine's early years.

**The two tools, and the pipeline.** Mitchell Hashimoto announced Terraform on HashiCorp's blog on July
28, 2014 ([Hashimoto, 2014](https://www.hashicorp.com/en/blog/terraform-announcement)). OpenTofu is its
open-source fork; the fold at the end of "The big picture" tells how it was forked. When Red Hat announced
on October 16, 2015 that it would acquire Ansible, Inc., its announcement singled out the property the labs
rely on: "Ansible's simple and agentless approach" ([Red Hat, 2015](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible)).
The module's last idea, the deployment pipeline, comes from software delivery. Martin Fowler calls Jez
Humble and Dave Farley's book "the foundation book" on continuous delivery ([Fowler, 2013a](https://martinfowler.com/bliki/ContinuousDelivery.html)),
and he wrote his description of the deployment pipeline with Humble's help ([Fowler, 2013b](https://martinfowler.com/bliki/DeploymentPipeline.html)).

**Where it's used today.** Ansible's documentation lists network platforms from many vendors, among them
Arista EOS, Cisco IOS and IOS XR, and Juniper Junos OS ([Ansible: Network platform options](https://docs.ansible.com/ansible/latest/network/user_guide/platform_index.html)).
Already in 2015, Red Hat's announcement said Ansible was used by "a growing number of Fortune 100
companies". OpenTofu's documentation says it manages resources on cloud platforms and other services
through their Application Programming Interfaces (APIs): "compute, storage, and networking resources", and
higher-level components such as DNS entries ([OpenTofu: What is OpenTofu?](https://opentofu.org/docs/intro/)).

**Where this lesson fits.** This reading opens the module "Ansible and OpenTofu, first steps", which comes
after the Python module (`auto-python`). It has nothing to run: it explains how each tool thinks. The seven
labs of the `auto-iac` series follow, on three FRRouting (FRR) routers and a name server:
`auto-iac-inventory`, `auto-iac-templates`, `auto-iac-idempotence` and `auto-iac-roles` with Ansible,
`auto-iac-tofu-basics` and `auto-iac-tofu-state` with OpenTofu, and `auto-iac-pipeline`, which joins both.
`auto-iac-troubleshooting` closes the module with three tickets, and `ans-primer` and `tofu-primer` take
each tool further.

## Before you start

- `auto-reading-config-as-code`: why configuration belongs in files under version control, and what drift
  is. This lesson builds on it and doesn't teach it again.
- `auto-config-as-code-frr`: a home-made push, check and roll-back script for one router. The labs of this
  module replace it with two standard tools.
- `py-reading-data-formats` (`auto-python`, optional): YAML Ain't Markup Language (YAML), structured data written for people to edit, and
  Jinja2, text with holes that data fills. The playbooks, variable files and templates in this module use them.

You also need to know:

- what an Internet Protocol (IP) address is, and how to log in to a machine over Secure Shell (SSH);
- what a Domain Name System (DNS) zone and its address (A) records hold;
- that Open Shortest Path First (OSPF) is a routing protocol whose routers become neighbors before they
  exchange routes. The roles lab sums up what it needs from OSPF.

## The big picture

A small team runs three FRR routers and a name server. Every change has been typed by hand: log in, type,
check, log out, and hope you remembered the other two routers. This module moves all of it into text files
on one machine, the controller, and lets two programs do the typing:

- **Ansible** logs in to each router and makes its configuration match a description.
- **OpenTofu**, the open-source fork of Terraform, keeps a list of objects it owns, here the routers'
  names in DNS, and creates, changes or deletes them to match the code.

```show
title: "Two tools, two kinds of object"
text: "The module's network: three routers whose configuration Ansible manages, and one name server where OpenTofu keeps a record per router."
simplifies: "The switch and the controller's own record are left out; one run of each tool."
scene:
  type: lanes
  from: "auto-iac series: inventory.yml, host_vars and main.tf of auto-iac-pipeline"
  lanes: [r1, r2, r3, ns1]
  slots: [{ans: "Ansible: frr.conf"}, {tofu: "OpenTofu: DNS record"}]
simulate:
  - caption: "Ansible logs in to each router over SSH, renders its frr.conf from the data, and makes the file on the router match."
    pins: {now: ans}
    mark: {r1.ans: {text: frr.conf, tone: info}, r2.ans: {text: frr.conf, tone: info}, r3.ans: {text: frr.conf, tone: info}, ns1.ans: muted}
  - caption: "OpenTofu never logs in to a router. It talks to ns1 only, and owns one A record per router: r1 is 10.255.0.1, r2 10.255.0.2, r3 10.255.0.3."
    pins: {now: tofu}
    mark: {ns1.tofu: {text: "3 A records", tone: info}, r1.tofu: "r1 → 10.255.0.1", r2.tofu: "r2 → 10.255.0.2", r3.tofu: "r3 → 10.255.0.3"}
  - caption: "Run either tool a second time with nothing changed, and it changes nothing: that is the whole module's first promise."
    mark: {r1.ans: ok, r2.ans: ok, r3.ans: ok, ns1.tofu: {text: "no changes", tone: ok}}
```

This reading lesson has nothing to run. It explains how each tool thinks, so that the seven labs that follow
read as one story, and so that you know which tool to reach for when something new comes along.

```mermaid
flowchart TD
  P["auto-iac-primer<br/>(this lesson)"] --> I["auto-iac-inventory<br/>which routers, how to reach them"]
  I --> T["auto-iac-templates<br/>data + one template = each config"]
  T --> D["auto-iac-idempotence<br/>ok or changed, handlers, drift"]
  D --> R["auto-iac-roles<br/>one source of truth for the fabric"]
  R --> B["auto-iac-tofu-basics<br/>plan, apply, state"]
  B --> S["auto-iac-tofu-state<br/>import, drift, destroy"]
  S --> L["auto-iac-pipeline<br/>validate, apply, verify"]
  L --> X["auto-iac-troubleshooting<br/>three tickets"]
```

<details class="deeper"><summary>Going deeper: why OpenTofu is a fork of Terraform</summary>

OpenTofu began as a fork of Terraform, made by HashiCorp. For most of its life its
source code was published under the Mozilla Public License 2.0, an open-source license: anyone
could read it, change it, and ship the changed copy.

On August 10, 2023, HashiCorp announced that it was changing its source code license from the Mozilla
Public License to the Business Source License (BSL) version 1.1, "on all future releases of HashiCorp
products". Code already released kept its old license. The BSL is not an open-source
license, and several companies that built products on Terraform did not want to depend on it.

So they took the last open version and carried on from there. That is a **fork**: a copy of a project's
code that continues as a separate project. OpenTofu's list of frequently asked questions (FAQ) names the companies that started it: Gruntwork,
Spacelift, Harness, Env0, Scalr "and others". The fork was first called OpenTF. On September 20, 2023,
the Linux Foundation announced it as OpenTofu, "an open and community-driven response to Terraform's
recently announced license change". The first stable release, OpenTofu 1.6, followed on January 10,
2024. Its code is still under the Mozilla Public License 2.0.

What this means for you in the labs:

- The command is `tofu`, not `terraform`, but much of the vocabulary is shared. The code is still in `.tf`
  files, it still starts with a `terraform {}` block, and the local state file is still called
  `terraform.tfstate` (you will see all three in `auto-iac-tofu-basics`).
- OpenTofu's FAQ says it "will work with existing state files up to those created with Terraform versions
  1.5.x", and that it "works with the current Terraform providers, but it uses a separate registry". The
  labs' DNS provider is called `hashicorp/dns` for that reason: it is the same provider, served here from
  a mirror inside the image, so nothing is downloaded.
- PYITE uses open-source tools only, and that is why this module teaches OpenTofu.

The lesson reaches past these two tools. A license is part of choosing a tool, just like its features. A
team that writes years of code for one tool depends on whoever controls it. A fork is how an open-source
community answers when it disagrees, and it works only because the old code stays open.

</details>

## Concepts for this lesson

- **Desired state.** A description of how a system should end up, not of the steps to get there. Both tools
  read one and work out the steps themselves.
- **Idempotent.** Safe to repeat. Ansible's glossary: an operation is idempotent if "the result of
  performing it once is exactly the same as the result of performing it repeatedly".
- **Control node and managed node.** The machine that runs the tool (the controller), and a machine it
  manages (a router).
- **Inventory.** Ansible's list of managed nodes, in groups, with variables per group and per host.
- **Task, play, playbook.** A task is one action ("this file has this content"); a play runs a list of
  tasks on a group of hosts; a playbook is a YAML file of plays.
- **Module.** The code a task runs, such as `ansible.builtin.template`.
- **Handler.** A task that runs only when another task asks for it, because that task changed something.
- **Provider.** OpenTofu's plug-in for one kind of system, such as DNS. It knows how to read, create, change
  and delete that system's objects.
- **Resource.** One object OpenTofu manages, such as one DNS record, written as a block in a `.tf` file.
- **Plan.** OpenTofu's proposal: what it would create, change and delete to make the real objects match
  the code.
- **State.** OpenTofu's record of which real objects belong to which resource blocks.
- **Drift.** The difference between what the code says and what the system really runs, usually after a
  change made by hand.

## Describing, not typing

A runbook says *how*: "log in to r1, type `interface eth2`, type `ip address 10.0.1.0/31`". Run it twice and
you may get an error, or two copies. A description says *what*: "r1's `eth2` has `10.0.1.0/31`". Given a
description, a tool can look at the router, compare, and do only what is missing. Run it twice and the second
run finds nothing to do.

The idea is older than either tool in this module. Mark Burgess wrote CFEngine, a configuration engine, to
set up many different kinds of Unix machine alike, and its starting point was to **document desired state,
rather than change algorithms**. A change algorithm is a runbook: steps that are right only if the machine
starts where the author thought it would. A desired state is right wherever the machine starts.

Burgess later gave the property a name, **convergence**: each run moves the machine toward the
described state, and running it again never makes things worse. He counted it as more than
idempotence (giving the same result however many times it runs), because it also says where the runs
end up. Ansible and OpenTofu inherit the same promise, and the next section shows what it looks like in
their output. The card below follows the idea through CFEngine's early years, and the Introduction
has the rest of that history.

```show
title: Desired state, not change algorithms
text: "CFEngine's starting idea, from Mark Burgess's own timeline (Cfengine: some facts, USENIX Configuration Management Summit 2010)."
simplifies: Four entries from Burgess's 2010 summary; CFEngine's later redesign around promises is left out. Three machines stand for many.
stage:
  nodes:
    cf: {at: [40, 130], kind: server, label: CFEngine}
    u1: {at: [430, 30], kind: host, label: Unix machine}
    u2: {at: [430, 130], kind: host, label: Unix machine}
    u3: {at: [430, 230], kind: host, label: Unix machine}
  links:
    - cf-u1
    - cf-u2
    - cf-u3
tables:
  "CFEngine's idea":
    columns: [when, what]
    rows: []
simulate:
  - caption: "The problem CFEngine first addressed: heterogeneity and consistency, many kinds of Unix machine that should be set up alike (Burgess, 2010)."
    ports: {u1:cf: {text: not alike, tone: warn}, u2:cf: {text: not alike, tone: warn}, u3:cf: {text: not alike, tone: warn}}
    tables: {"CFEngine's idea": {set: [[the problem, many kinds of machine]]}}
  - caption: "1993, Oslo University: CFEngine documents the desired state, rather than the change algorithm."
    send:
      - {from: cf, to: u1, label: desired state}
      - {from: cf, to: u2, label: desired state}
      - {from: cf, to: u3, label: desired state}
    ports: {u1:cf: {text: as described, tone: ok}, u2:cf: {text: as described, tone: ok}, u3:cf: {text: as described, tone: ok}}
    tables: {"CFEngine's idea": {set: [["1993", document desired state]]}}
  - caption: "1999–2002: the idea is formalized as convergence, more than idempotence: run it many times, and the system never gets worse."
    send:
      - {from: cf, to: u1, label: run again}
      - {from: cf, to: u2, label: run again}
      - {from: cf, to: u3, label: run again}
    ports: {u1:cf: {text: never worse, tone: ok}, u2:cf: {text: never worse, tone: ok}, u3:cf: {text: never worse, tone: ok}}
    tables: {"CFEngine's idea": {set: [[1999–2002, convergence]]}}
  - caption: "2010: an estimated million-plus machines run it (Burgess, 2010). The tools in this module make the same promise."
    tables: {"CFEngine's idea": {set: [["2010", a million+ machines]]}}
```

OpenTofu's introduction puts it this way: its configuration files "describe the end state of your
infrastructure". Ansible's documentation says the same of its modules: a task names the state you want, and
the module checks the current state first. That is what both tools have in common, and it is why the labs
can run the same code every night without fear.

Where they differ is in *memory*. Ansible remembers nothing between runs: each run reads the inventory and
the variables, logs in, and compares with what it finds. OpenTofu keeps a **state** file: its own record of
every object it created, so it can tell you what a change will add, change or delete before it touches
anything. The rest of this lesson follows from that one difference.

```show
title: "A hand change against a described one"
text: "The same change, a new link address on r1, made twice: by hand, then from a description."
simplifies: "One router and one setting; the real labs describe three routers and every link."
stage:
  nodes:
    you: {at: [60, 140], icon: "👤", label: you}
    ctl: {at: [300, 140], kind: server, label: controller}
    r1: {at: [560, 140], kind: router, label: r1}
  links: [you-ctl, ctl-r1]
tables:
  "r1 eth2":
    columns: [where, address]
    rows:
      - [described in a file, "none"]
      - [running on r1, "none"]
simulate:
  - caption: "By hand: you log in to r1 and type the address. r1 has it now, but no file says it should, so nobody can tell later whether it is right."
    send: [{path: [you, ctl, r1], label: "ip address 10.0.1.0/31", color: "#e8590c"}]
    tables: {"r1 eth2": {set: [[running on r1, "10.0.1.0/31"]]}}
  - caption: "From a description: you write the address into the controller's files, where it is reviewed and kept in Git."
    send: [{from: you, to: ctl, label: "edit + commit", color: "#1c7ed6"}]
    tables: {"r1 eth2": {set: [[described in a file, "10.0.1.0/31"]]}}
  - caption: "The tool compares the file with what r1 runs. They already match, so it changes nothing and reports ok."
    send: [{from: ctl, to: r1, label: "compare", color: "#1c7ed6"}]
    ports: {ctl:r1: {text: ok, tone: ok}}
  - caption: "Weeks later someone changes the address by hand. The next run compares again, finds the difference, and puts the described address back."
    send: [{from: ctl, to: r1, label: "compare → fix", color: "#2b8a3e"}]
    tables: {"r1 eth2": {set: [[running on r1, "10.0.1.0/31 (restored)"]]}}
    ports: {ctl:r1: {text: changed, tone: warn}}
```

```quiz
question: "A runbook step says: type ip address 10.0.1.0/31 on r1's eth2. What does a description of the same change say instead, and why does it matter on the second run?"
choices:
  - text: "r1's eth2 has 10.0.1.0/31; on the second run the tool finds it already there and does nothing"
    correct: true
    why: "A description names the end state, so the tool compares first and only acts on what is missing."
  - text: "The same command, saved in a file; the second run types it again"
    why: "That's a script of steps, not a description: it may error or duplicate on a second run."
  - text: "Nothing changes on the second run only because the tool remembers the first"
    why: "Ansible remembers nothing between runs: it compares with the router each time."
```

<details class="deeper"><summary>Going deeper: push and pull, agents and no agents</summary>

CFEngine and Ansible both describe a desired state. They differ in **who starts the run**, and that choice
shapes how each one behaves day to day.

CFEngine **pulls**. Every managed machine runs CFEngine's own programs, called **agents**. On each machine,
`cf-execd` is "the scheduling daemon for" `cf-agent`, "similar to cron": it starts the agent again and
again on a schedule. The agent "typically connects to a `cf-serverd` instance to request updated policy
code", fetches the latest description from a central policy server, and makes the machine match it.

CFEngine's overview says the hosts themselves are responsible for making sure "they continuously pull in
the latest policy files, or changes to them, from the policy server". It even says, of the server side,
that "It is not possible to send (push) new information to CFEngine from outside." Nobody runs CFEngine
by hand; it runs itself.

Ansible **pushes**, and it has **no agent**. Nothing of Ansible is installed on a router or server. Its
introduction says it logs in over SSH with the accounts that already exist on each machine, and it counts
the missing agent as "Low maintenance overhead by avoiding the installation of additional software". The
controller logs in, does the work, and leaves. Nothing happens on a managed node until someone, or some
job, starts a run on the controller.

Each choice has a price:

| | Pull, with an agent (CFEngine) | Push, without an agent (Ansible) |
|---|---|---|
| Who starts a run | each machine, on its own schedule | a person or a job on the controller |
| What the machine needs | the agent installed and running | a login, and Python for most modules |
| Between runs | the next scheduled run puts a hand edit back | a hand edit stays until the next run |
| Seeing the result | each machine reports on its own | one recap, on one screen, as the run ends |

That third row explains part of this module's design. Ansible only puts things right when it runs, so a
push tool needs something that runs it: the labs run the same code every night, and `auto-iac-pipeline`
runs it on every change. A drift check is only as frequent as the runs.

Routers add one more twist. Most network devices can't run Python at all. For them, Ansible's
documentation says, "the Ansible network modules are executed on the Ansible control node", and the
connection is set with the `ansible_connection` variable. Three common values: `ansible.netcommon.network_cli`
types commands at the device's command line over SSH, `ansible.netcommon.netconf` speaks NETCONF (the
Network Configuration Protocol) over SSH, and `ansible.netcommon.httpapi` talks to the device's web Application
Programming Interface (API).

The routers in this module are Linux machines that
run FRR, and they do have Python. That is why `auto-iac-inventory`'s ping "finds Python" on each router,
and why these labs can use Ansible's ordinary SSH connection, exactly as they would for a server.

</details>

## Idempotent: the second run changes nothing

Every Ansible task ends with one word: **ok** (nothing needed doing) or **changed** (it changed something).
The run ends with a recap line per host that counts them. Measured in `auto-iac-troubleshooting`, on a run
that changed something, and the run after it with nothing to do:

```console
r1                         : ok=5    changed=2    unreachable=0    failed=0    skipped=1
r1                         : ok=4    changed=0    unreachable=0    failed=0    skipped=1
```

| Field | Means |
|---|---|
| `ok` | tasks that ran and reported success, changed or not |
| `changed` | tasks that changed something on the host |
| `unreachable` | Ansible couldn't log in to the host at all |
| `failed` | tasks that ran and failed |
| `skipped` | tasks a condition (`when:`) left out |

The second run counts one task fewer under `ok` because no task notified the handler, so the reload didn't run.

`changed=0` on a run with nothing to do is what makes the report useful. If a task says "changed" on every
run, a real change and noise look the same, and nobody reads the report any more. Anything that renders
differently each run, or a command whose result Ansible can't judge, breaks this; `auto-iac-idempotence`
shows the usual causes and their cures (`changed_when:`, comparing before acting).

**Handlers** build on it. A handler is a task that runs only when notified: in Ansible's documentation,
"Handlers are tasks that only run when notified", and "By default, handlers run after all the tasks in a
particular play have been completed." The labs reload FRR from a handler, so a router reloads
only when its file really changed.

```show
title: "A template task, then its handler"
text: "Ansible renders r1's configuration, compares it with the file on r1, and reloads FRR only if it differs."
simplifies: "One task and one handler; the labs' role has a few more tasks around them."
stage:
  nodes:
    ctl: {at: [80, 140], kind: server, label: controller}
    r1: {at: [520, 140], kind: router, label: r1}
  links: [ctl-r1]
tables:
  "run on r1":
    columns: [step, result]
    rows:
      - [template task, "-"]
      - [reload handler, "-"]
simulate:
  - caption: "Ansible renders the template with r1's variables on the controller, then logs in to r1 over the Secure Shell (SSH) as netops."
    send: [{from: ctl, to: r1, label: "SSH as netops", color: "#1c7ed6"}]
  - caption: "The template module compares the rendered text with /etc/frr/intended/frr.conf on r1. First run: the file differs, so it writes it and reports changed."
    send: [{from: ctl, to: r1, label: "write frr.conf", color: "#e8590c"}]
    tables: {"run on r1": {set: [[template task, changed]]}}
  - caption: "A changed task notifies its handler. At the end of the play the handler runs frr-reload.py, and FRR runs the new configuration."
    send: [{from: ctl, to: r1, label: "frr-reload.py --reload", color: "#e8590c"}]
    tables: {"run on r1": {set: [[reload handler, "ran"]]}}
  - caption: "Second run, nothing edited: the rendered text equals the file, so the task reports ok and notifies nobody. The handler doesn't run: no reload, recap changed=0."
    send: [{from: ctl, to: r1, label: "compare only", color: "#2b8a3e"}]
    tables: {"run on r1": {set: [[template task, ok], [reload handler, "not run"]]}}
```

```quiz
question: "A run's recap says r1: ok=5 changed=2, and the next run with nothing to do says ok=4 changed=0. Why one fewer ok?"
choices:
  - text: "No task changed anything, so nothing notified the handler and the reload didn't run"
    correct: true
    why: "A handler runs only when a task that notifies it reports changed; on a quiet run it never starts, so it isn't counted."
  - text: "Ansible skips one task on the second run to save time"
    why: "Skipped tasks are counted under skipped, and the count there didn't change."
  - text: "One task failed silently"
    why: "A failed task is counted under failed, which is 0."
```

<details class="deeper"><summary>Going deeper: handlers in detail, and the reload that gets lost</summary>

A handler looks like any other task, but it sits in its own `handlers:` section and runs only when a
task names it with `notify:` and that task reports changed. Four rules from Ansible's documentation
decide how it behaves.

**One reload, however many notify it.** Ansible runs a notified handler "only once regardless of how many
tasks notify it". The labs depend on this. In `auto-iac-roles` two tasks notify the same handler,
`reload frr`: the template task, when the file changes, and the drift check, `frr-reload.py --test`, when
FRR runs something other than the file. If both report changed on one run, FRR still reloads once.

**At the end of the play, in their own order.** By default handlers run after every task in the play has
finished, and "Handlers are executed in the order they are defined in the `handlers` section", not in
the order the tasks notified them. If you need a handler to run earlier, say before a task that depends
on the reloaded service, a `meta: flush_handlers` task "triggers any handlers that have been notified at
that point in the play".

**A failure cancels them.** "By default, Ansible stops executing tasks on a host when a task fails on that
host." What about a handler that was already notified? The documentation is blunt: "by default the
handler does *not* run on that host, which may leave the host in an unexpected state."

Follow that through on r1, because it is the trap that bites in production:

1. The template task writes a new `frr.conf` to r1, reports changed, and notifies `reload frr`.
2. A later task on r1 fails. Ansible stops r1's tasks, and the notified handler never runs.
3. Now the file on r1 says one thing and FRR runs another.
4. You fix the failing task and run again. The template task compares the rendered text with the file on
   r1. They match, because the first run wrote it. The task reports ok and notifies nobody.

The reload is lost. A run with only the template task would report `changed=0` forever, while FRR still
runs the old configuration. Two cures exist. A play can set `force_handlers`: "When handlers are forced,
Ansible will run all notified handlers on all hosts, even hosts with failed tasks." Or the play can compare
what FRR really runs, not only the file. That is the labs' drift check: `frr-reload.py --test` finds the
running configuration differs from the file, reports changed, and notifies the handler again. Comparing
the thing that matters, not a copy of it, is what makes the second cure the stronger one.

</details>

```quiz
question: "On one run, the template task and the frr-reload.py --test drift check on r1 both report changed, and both notify reload frr. How many times does FRR reload on r1?"
choices:
  - text: "Once, after all the play's tasks have finished"
    correct: true
    why: "A notified handler runs only once however many tasks notify it, and by default at the end of the play."
  - text: "Twice, once right after each task"
    why: "By default handlers wait for the end of the play, not the end of each task, and a notified handler runs only once."
  - text: "Not at all, because two notifications cancel out"
    why: "Notifications only add up to one run; nothing cancels them except a failed task on that host."
```

## How Ansible does it

Ansible needs nothing on the router but SSH and Python. It is **agentless**: no program of its own stays
installed there.

Its pieces, in the order the labs add them:

1. **The inventory** says which hosts exist and how to reach them. Two variables decide the login:
   `ansible_host`, "the resolvable name or IP of the host to connect to, if it is different from the alias",
   and `ansible_user`, "The username to use when connecting (logging in) to the host" (Ansible's inventory
   guide). A value can be set for a whole group or for one host, and the more specific one wins.
2. **Variables and a template.** The data about each router (its loopback, its links) lives in YAML, and
   one Jinja2 template turns it into an FRR configuration file. Ansible's template module: "Templates are
   processed by the Jinja2 templating language."
3. **A playbook** runs tasks on a group of hosts, in order: render and put the file, check it, reload.
4. **A role** packages tasks, templates, handlers and default values so one playbook line reuses them.
5. **Check mode and diff mode** preview a run. "Check mode is just a simulation", and "In diff mode,
   Ansible provides before-and-after comparisons." `ansible-playbook site.yml --check --diff` shows every
   line a run would change, and changes none.

When Ansible can't log in, the host is **unreachable**, and its tasks never start. Two tools tell you what
Ansible would do before it does it: `ansible-inventory --host r1` prints every variable r1 ends up with, and
`-vvv` on any command prints each SSH connection, user and address included.

```show
title: "What Ansible knows about a host, and what happens when it can't log in"
text: "Three commands from auto-iac-inventory, on the controller."
simplifies: "Output as recorded in the lab, trimmed to the lines discussed (… marks a cut); ping's -o prints one line per host, r1's shown."
scene: {type: terminal, host: "root@controller: /root/iac/ansible", prompt: "#", from: "auto-iac-inventory, Part 1 and Part 2 output"}
simulate:
  - caption: "ansible-inventory --graph prints the groups and the hosts in them: three routers in the group routers."
    run:
      cmd: ansible-inventory --graph
      out: |
        @all:
          |--@ungrouped:
          |--@routers:
          |  |--r1
          |  |--r2
          |  |--r3
      hl: {"@routers:": info}
  - caption: "--host r2 prints the variables r2 ends up with after the inventory is merged: here only where to connect. The user comes from ansible.cfg (remote_user = netops)."
    run:
      cmd: ansible-inventory --host r2
      out: |
        {
            "ansible_host": "192.168.0.2"
        }
      hl: {"192.168.0.2": ok}
  - caption: "A module run on every router: ping logs in, finds Python, and answers pong. changed false: it only looked."
    run:
      cmd: ansible routers -m ping -o
      out: |
        r1 | SUCCESS => {"ansible_facts": {…},"changed": false,"ping": "pong"}
      hl: {"SUCCESS": ok, "\"ping\": \"pong\"": ok}
  - caption: "An address nothing answers on: the SSH connection fails, the host is UNREACHABLE, and no task runs on it."
    run:
      cmd: "ansible all -i 192.168.0.9, -m ping"
      out: |
        192.168.0.9 | UNREACHABLE! => {
            "changed": false,
            "msg": "Failed to connect to the host via ssh: … port 22: Host is unreachable",
            "unreachable": true
      hl: {"UNREACHABLE!": bad}
```

```quiz
question: "A playbook's recap says changed=3 on a router every night, though nobody has changed anything. Why is that a problem even if the router is fine?"
choices:
  - text: "A real change looks the same as the noise, so nobody notices when something really changes, and the handler reloads the router every night"
    correct: true
    why: "changed=0 on a run with nothing to do is what makes the recap worth reading; with a notified handler, a false changed also means a needless reload."
  - text: "It isn't; changed only means Ansible ran the task"
    why: "A task that ran and changed nothing reports ok. changed means the module changed something."
  - text: "Ansible will stop after three changes"
    why: "There is no such limit."
```

<details class="deeper"><summary>Going deeper: what really happens when one task runs on one router</summary>

"Ansible logs in and runs the task" hides several steps. Knowing them tells you where an error came from:
the controller, the SSH login, or the router.

Take the template task on r1. The template module's `src` is the "Path of a Jinja2 formatted template on the
Ansible controller", and its `dest` is the "Location to render the template to on the remote machine". So
the template and the variables stay on the controller, the text is rendered there, and r1 receives only
the finished file. A typo in the template is an error on the controller, not on the router. r1 never sees
`fabric.yml`, the template, or the other routers' data.

Most other modules really do run *on* the managed node. Ansible's developer guide describes the trip for
a module written in Python:

1. Ansible packs the module's code and its arguments into one file, "constructing a zipfile". It calls
   the result AnsiballZ.
2. "The zipfile is then Base64 encoded and wrapped in a small Python script". Base64 writes any bytes as
   plain letters and digits, so the file survives being sent as text.
3. Over SSH, Ansible "places the zipfile into a temp directory on the managed node". The directory name "is
   generated randomly".
4. The router's own Python runs the script. The module looks at the current state, acts only if it
   must. Then it writes its answer in JavaScript Object Notation (JSON), a plain-text data format: it
   "formats the data that it wants to return as a JSON string and prints the string to its stdout", the
   program's normal output.
5. On the controller, Ansible "receives the JSON string, parses it into a Python dictionary". That
   dictionary is where `ok`, `changed` and `failed` come from: the `"changed": false` in the ping output
   above is a module's own answer, read back from r1.
6. Ansible removes the temporary files from the router.

Some work never leaves the controller at all: "Action plugins always execute on the control node." The
template task is one place where both happen, rendering on the controller and the file landing on the
router.

**Many routers at once.** Ansible doesn't wait for r1 to finish before it starts on r2. It works on
several hosts in parallel, by default "using 5 forks", so with three routers all three run together. The
default strategy, called linear, "runs each task on all hosts affected by a play before starting the next
task on any host". Every router finishes task 1 before any router starts task 2.

Two other settings change
that. `serial` sets "how many hosts Ansible should manage at a single time", for a rolling change a few
routers at a time. The free strategy "allows each host to run until the end of the play as fast as it
can".

**One router fails.** "By default, Ansible stops executing tasks on a host when a task fails on that host."
The other hosts carry on. For a fabric that is not always what you want: two routers on the new
configuration and one on the old may not agree with each other. `any_errors_fatal` stops everything
instead: Ansible "finishes the fatal task on all hosts in the current batch and then stops executing the
play on all hosts". `max_fail_percentage` stops the play once enough hosts have failed, and "The
percentage set must be exceeded, not equaled."

When a run goes wrong, ask where it stopped. A template error is on the controller. `UNREACHABLE` is the
SSH login. A `failed` task with a message from the module happened on the router.

</details>

## How OpenTofu does it

OpenTofu works in a loop of four words: **write, init, plan, apply**.

The plan is the step Terraform was launched with, and its announcement made the case for it: "Execution plans show you what changes Terraform plans on
making to your infrastructure", so "you know exactly what Terraform will do" before it does it. The same post
says Terraform "automatically infers dependencies" and uses them to build resources in parallel
([Hashimoto, 2014](https://www.hashicorp.com/en/blog/terraform-announcement)). OpenTofu inherited both
ideas: the plan below, and the graph in the second fold of this section.

- **Write** resource blocks: "a DNS A record named r1 in `lab.example.`, address `10.255.0.1`".
- **Init** (`tofu init`) installs the providers the code names. In the labs they come from a local mirror,
  so nothing is downloaded.
- **Plan** (`tofu plan`) "Compares the current configuration to the prior state and noting any
  differences", then "Proposes a set of change actions that should, if applied, make the remote objects
  match the configuration." Nothing changes yet. With `-detailed-exitcode`, the exit code says it in one
  number: "0 = Succeeded with empty diff (no changes)", "1 = Error", "2 = Succeeded with non-empty diff
  (changes present)".
- **Apply** (`tofu apply`) carries the plan out and records the result in the state.

A resource record (RR) is one DNS record, and an RRset is a set of resource records with the same name, class and
type ([Request for Comments (RFC) 9499 §5](https://www.rfc-editor.org/rfc/rfc9499.html#section-5)). The provider in the labs speaks
DNS UPDATE, RFC 2136: with it "it is possible to add or delete RRs or RRsets
from a specified zone".

The name server accepts an update only when it is signed with a shared key, a
**Transaction Signature (TSIG)**. RFC 8945: TSIG is used "between DNS entities that have established a shared
secret key". The key lives outside the code, in environment variables the provider reads.

<details class="deeper"><summary>Going deeper: what a signed DNS UPDATE carries</summary>

When `tofu apply` adds r3's record, the provider doesn't edit a file on ns1. It sends ns1 one DNS
message, an UPDATE. RFC 2136 §2 gives that message four sections after the header:

| Section | What RFC 2136 says it holds |
|---|---|
| Zone | "names the zone that is to be updated by this message", here `lab.example.` |
| Prerequisite | "the starting invariants (in terms of zone content) required for this update" |
| Update | "the edits to be made": records to add, and records or names to delete |
| Additional Data | "data which may be necessary to complete, but is not part of, this update" |

**Prerequisites** are conditions the zone must meet before anything changes. RFC 2136 §2.4 lists five:
a set of records with a given name and type exists (whatever its values), exists with exactly these
values, does not exist, a name is in use, or a name is not in use. A client can say "add this record, but
only if nobody has added one with this name already."

**All or nothing.** The RFC's abstract: "UPDATE is atomic, i.e., all prerequisites must be satisfied or
else no update operations will take place." An update never leaves a zone half-changed.

**The zone's serial.** Every zone has a Start of Authority (SOA) record, the one that "marks the start of
a zone of authority" (RFC 1035). It holds the zone's serial, "the unsigned 32 bit version number of the
original copy of the zone". If an update doesn't change the serial itself, the
server "shall increment it automatically" (§3.6). You can see this in `auto-iac-tofu-basics`: after its
updates the zone transfer shows the serial at 4. ns1 counted one per successful update, and the one it
refused didn't count.

**The signature.** RFC 8945 adds a TSIG record to the message. It provides "point-to-point
authentication and integrity checking": ns1 learns that the message came from someone who holds the key,
and that nobody changed it on the way. It does not hide anything. The message still travels in the clear,
and RFC 8945 notes it "does not authenticate source data, only its transmission between two parties who
share some secret". The signature is a Hash-based Message Authentication Code (HMAC), a keyed hash. RFC 8945 recommends HMAC-SHA256 for use (HMAC, from RFC
2104, means "keyed-hashing for message authentication") and says older HMAC-SHA1 uses "SHOULD be replaced".

The TSIG record also carries the **time signed**, and a **fudge**, "the allowed time difference in
seconds". Both are part of what is signed, "in order to defend against replay attacks": someone who
records a valid update can't send it again an hour later.

The RFC's "RECOMMENDED value in most situations
is 300 seconds", and it warns that a fudge "too small may cause failures if machines are not time
synchronized". If the clocks are too far apart, ns1 answers with the error `BADTIME`, which "is an indication
that the client and server clocks are not synchronized". So an apply that suddenly fails with `BADTIME` is
a clock problem on the controller or ns1, not a problem with the code or the key.

</details>

```show
title: "plan, apply, and the state between them"
text: "OpenTofu adds r3's name: it reads what exists, proposes one change, and records what it did."
simplifies: "One record; the labs' code makes one per router from the same block."
stage:
  nodes:
    ctl: {at: [80, 140], kind: server, label: "controller (tofu)"}
    ns1: {at: [520, 140], kind: server, label: "ns1 (DNS)"}
  links: [ctl-ns1]
tables:
  "state (OpenTofu's record)":
    columns: [resource, object]
    rows:
      - ['router["r1"]', "r1.lab.example. A 10.255.0.1"]
      - ['router["r2"]', "r2.lab.example. A 10.255.0.2"]
simulate:
  - caption: "The code now has a block for r1, r2 and r3. tofu plan reads the state, then asks ns1 what each record holds now."
    send: [{from: ctl, to: ns1, label: "query r1, r2", color: "#1c7ed6"}]
  - caption: "r1 and r2 match the code. r3 is in the code but not in the state: the plan says 1 to add, 0 to change, 0 to destroy. Still nothing has changed."
    ports: {ctl:ns1: {text: "plan: +1", tone: info}}
  - caption: "tofu apply sends ns1 an update, signed with the TSIG key. ns1 checks the signature with its copy of the key and adds the record."
    send: [{from: ctl, to: ns1, label: "UPDATE add r3 (TSIG)", color: "#e8590c"}, {from: ns1, to: ctl, label: "NOERROR", color: "#2b8a3e", at: 0.8}]
  - caption: "OpenTofu writes the new record into its state. The next plan finds code, state and ns1 in agreement and proposes nothing."
    tables: {"state (OpenTofu's record)": {set: [['router["r3"]', "r3.lab.example. A 10.255.0.3"]]}}
    ports: {ctl:ns1: {text: "no changes", tone: ok}}
```

```quiz
question: "tofu plan -detailed-exitcode ends with exit code 2 in a nightly job. What does the job now know?"
choices:
  - text: "The plan worked and found changes to make: the code and the real objects differ"
    correct: true
    why: "0 is an empty diff, 1 an error, 2 a successful plan with changes present, so a job can tell drift from failure without reading the output."
  - text: "The plan failed with an error"
    why: "That's exit code 1."
  - text: "Two changes were applied"
    why: "plan applies nothing; 2 is not a count."
```

<details class="deeper"><summary>Going deeper: a graph, not a list of steps</summary>

An Ansible playbook is a list, and the list's order is the order things happen: render the file, check
it, reload. Move the reload above the render and you reload the old file. Each task is a description, but
the play around them is a sequence.

OpenTofu's code has no order like that. Its documentation: "The OpenTofu language is declarative, describing
an intended goal rather than the steps to reach that goal." And: "The ordering of blocks and the files they
are organized into are generally not significant". You could put r3's record first, or in a separate
file, and nothing would change. So how does OpenTofu know what to do first, when one object needs another?

It builds a **dependency graph**: a drawing, in memory, of every object as a point, with an arrow from each
object to the ones it needs. "OpenTofu only considers implicit and explicit relationships between
resources when determining an order of operations." There are two kinds of arrow:

- **Implicit**, from references. "References to resource attributes are turned into dependencies": if one
  block uses a value from another, the second must exist first. In `auto-iac-pipeline` the record
  resource loops over `local.fabric.routers`, a value that a `locals` block reads from `../fabric.yml`.
  That reference is an arrow: OpenTofu reads the file before it can know how many records there are.
- **Explicit**, from `depends_on`, for a need that no reference shows: "Explicit dependencies from the
  `depends_on` meta-parameter are used to create edges between resources."

Then OpenTofu walks the graph. "Graph walking is done in parallel: a node is walked as soon as all of its
dependencies are walked." r1's, r2's and r3's records need nothing from each other, so OpenTofu can work on
all three at once. There is a limit: "By default, up to 10 nodes in the graph will be processed
concurrently", and the `-parallelism` option of `plan`, `apply` and `destroy` changes it.

| | Ansible | OpenTofu |
|---|---|---|
| What sets the order | the order of tasks in the file | the arrows between objects |
| Hosts or objects at once | 5 forks by default | 10 graph nodes by default |
| Getting the order wrong | a task runs too early or too late | a missing arrow: add a reference or `depends_on` |

This is also why the two tools fit different jobs. A router's configuration is a sequence (write, check,
reload), and Ansible is good at sequences. A set of objects that refer to each other, such as a network,
its subnets and the machines in them, is a graph, and OpenTofu is built around one.

</details>

<details class="deeper"><summary>Going deeper: refresh, saved plans, and who approves an apply</summary>

**A plan starts by looking.** Before it compares anything, `tofu plan` "Reads the current state of any
already-existing remote objects to make sure that the OpenTofu state is up-to-date". This step is called
the **refresh**. It is how a plan notices the hand edit to r2's record in `auto-iac-tofu-state`: OpenTofu
asks ns1 what the record holds now, instead of trusting what the state says from last time.

You can turn the refresh off with `-refresh=false`, but the documentation warns that it "causes OpenTofu
to ignore external changes, which could result in an incomplete or incorrect plan". The opposite is
`-refresh-only`, a plan "whose goal is only to update the OpenTofu state and any root module output
values". It changes no real object. It only brings OpenTofu's record up to date with what really is there,
and you choose to accept a hand change instead of undoing it.

**A plan can be saved.** `tofu plan -out=<file>` writes the plan to a file, which "you can later execute by
passing the file to `tofu apply` as an extra argument". The difference matters for approval:

- Without a saved plan, `tofu apply` "automatically creates a new execution plan", "prompts you to
  approve that plan, and takes the indicated actions". You read the plan on screen and type `yes`.
- With a saved plan, "OpenTofu takes the actions in the saved plan without prompting you for
  confirmation". In its words, "OpenTofu considers you passing the plan file as the approval".

That is why the labs' pipeline plans in the validate stage and applies "the saved plan" in the apply stage.
The plan that passed validation is the one that runs, not a fresh plan that might differ because something
changed in between. A job with nobody at the keyboard can't answer a prompt anyway: with `-input=false`,
OpenTofu "will conservatively assume that you do not wish to apply the plan". `-auto-approve` skips the
prompt for a fresh plan, and OpenTofu's advice with it is "making sure that no one can change your
infrastructure outside of your OpenTofu workflow".

Here are the two lines from the labs' `pipeline.sh`, one in each stage:

```text
tofu plan -no-color -input=false -out=/tmp/pipeline.tfplan
tofu apply -no-color -input=false /tmp/pipeline.tfplan
```

`-no-color` "Disables terminal formatting sequences in the output", the codes a terminal turns into
colors, so the log stays plain text. `-input=false` stops OpenTofu from asking questions: on `plan` it
stops the prompts for input variables that have no value, an option "particularly useful when running
OpenTofu in non-interactive automation systems", and on `apply` it stops the approval prompt. `-out=`
names the file the plan is saved to, and `apply` is given that same file as its argument, so it carries
out the plan that validation saw.

**A saved plan is sensitive.** The plan file "_does_ contain your full configuration, all of the values
associated with planned changes". Treat it like the state, below, and keep it out of Git.

</details>

```quiz
question: "A pipeline runs tofu plan -out=tfplan in its validate stage and tofu apply tfplan in its apply stage. Why doesn't the apply stop and ask for yes?"
choices:
  - text: "Passing a saved plan file counts as the approval, so OpenTofu carries out exactly the plan that was saved"
    correct: true
    why: "OpenTofu's apply documentation: it takes the actions in the saved plan without prompting, and treats the plan file as the approval."
  - text: "Pipelines always run tofu with approval turned off for the whole machine"
    why: "There is no machine-wide switch; the saved plan file is what removes the prompt."
  - text: "tofu apply never asks for approval"
    why: "Without a saved plan it makes a new plan and prompts for approval."
```

## Drift, import, and what each tool remembers

Drift is what the code says against what is really there. Each tool finds it its own way:

| | Ansible | OpenTofu |
|---|---|---|
| Remembers between runs | nothing; every run compares afresh | the state: which objects are its own |
| Finds a hand edit | when a task compares (the labs add a drift check with `frr-reload.py --test`) | at every plan: the object differs from its block |
| An object it never made | ignores it unless a task names it | ignores it; adopt it with an `import` |
| You delete the code for something | it stays on the router; Ansible doesn't remember it | the plan proposes to destroy it, since the state still lists it |

Adopting an object made by hand is an **import**: it "lets you bring existing resources under OpenTofu
management". Until then OpenTofu leaves the object alone, because its state doesn't list it. The state, in
OpenTofu's words, is how it maps "OpenTofu config to the real world"; `auto-iac-tofu-state` walks through all
three cases.

Why a separate file, and not a label on each object saying who owns it? The same page says that was tried
first, and failed on a simple problem: "not all resources support tags, and not all cloud providers support
tags" ([OpenTofu: Purpose of State](https://opentofu.org/docs/language/state/purpose/)). A DNS record, the
object in these labs, is one of them: its fields are a name, a type, a class, a time to live, a data length and
the data, with no field for an owner ([RFC 1035 §3.2.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-3.2.1)). The cost of the choice is the file itself: it has to
be kept, protected and shared, which the fold below takes up.

```show
title: "Two hand edits at 3 a.m., and what each tool sees"
text: "On-call fixed r2 twice by hand: once in FRR (auto-iac-idempotence), once in DNS (auto-iac-tofu-state). The code still says the old values."
simplifies: "Two labs' runs side by side; the commands are named in the captions, the full output is in each lab."
scene: {type: table, from: "auto-iac-idempotence and auto-iac-tofu-state runs (OpenTofu 1.7.2)"}
tables:
  "after the hand edits":
    columns: [object, code says, really is, the tool sees]
    rows:
      - [r2 FRR config, from the template, 3am-hotfix lines, "-"]
      - [r2 DNS record, 10.255.0.2, 10.255.0.22, "-"]
      - [r2-temp DNS record, "(none)", 10.255.0.2, "-"]
simulate:
  - caption: "Ansible runs the playbook. The template task compares the rendered file with the file on r2: they match, so it reports ok and changed=0. The running configuration is not what it compared."
    tables: {"after the hand edits": {set: [[r2 FRR config, from the template, 3am-hotfix lines, "nothing (ok)"]]}}
    mark: {"after the hand edits": {r2 FRR config: {the tool sees: bad}}}
  - caption: "The lab adds a drift check (frr-reload.py --test) that compares the file with what FRR runs: now r2 reports changed and the handler reloads it."
    tables: {"after the hand edits": {set: [[r2 FRR config, from the template, 3am-hotfix lines, "drift (changed)"]]}}
    mark: {"after the hand edits": {r2 FRR config: {the tool sees: ok}}}
  - caption: "OpenTofu needs no extra check: every plan re-reads the objects in its state. It plans 1 to change, putting r2 back to 10.255.0.2."
    tables: {"after the hand edits": {set: [[r2 DNS record, 10.255.0.2, 10.255.0.22, "drift (1 to change)"]]}}
    mark: {"after the hand edits": {r2 DNS record: {the tool sees: ok}}}
  - caption: "r2-temp isn't in the state, so the plan never asks about it. Until someone imports it (or writes a block for it), OpenTofu leaves it alone."
    tables: {"after the hand edits": {set: [[r2-temp DNS record, "(none)", 10.255.0.2, nothing]]}}
    mark: {"after the hand edits": {r2-temp DNS record: {the tool sees: warn}}}
```

```quiz
question: "Someone deletes the resource block for r2's DNS record from the code. What does the next tofu plan propose, and what would Ansible do in the same situation with a deleted task?"
choices:
  - text: "OpenTofu proposes to destroy the record, because its state still lists it; Ansible does nothing to what the deleted task made, because it remembers nothing"
    correct: true
    why: "OpenTofu compares code with its state; Ansible only does what today's tasks say."
  - text: "Both remove what the deleted code made"
    why: "Only OpenTofu keeps a record of what it made."
  - text: "Neither does anything until you run a destroy command"
    why: "A plan proposes destroying objects that are in the state and no longer in the code."
```

<details class="deeper"><summary>Going deeper: the state is a shared secret, and only one may write it</summary>

Ansible's lack of memory is a weakness in the table above, but it is also a comfort: there is nothing to
lose, nothing to leak, and nothing two people can fight over. OpenTofu's state buys its powers with three
duties.

**It holds secrets.** "When using local state, state is stored in plain-text JSON files", and "The state
contains resource IDs and all resource attributes." All of them: for many providers that includes
passwords and keys, as `auto-iac-tofu-basics` warns. In these labs the state is
`/root/iac/tofu/terraform.tfstate` on the controller. Keep it out of Git, just as you keep the TSIG key out.

Two ways to protect it exist. With a remote backend, a shared store that holds the state instead of the
local file, "state is only ever held in memory when used by
OpenTofu", and is never written to the local disk. And since OpenTofu 1.7 the state itself can be
encrypted, saved plans too, with a key OpenTofu holds, before it reaches the backend
(`auto-iac-tofu-state` goes into backends in a fold of its own).

**It is the only copy of OpenTofu's memory.** Lose the file and OpenTofu forgets which records it made.
The records on ns1 are still there, but the next plan proposes to add all three again, because its state
lists none of them. This is the same case as a hand-made record: each one would have to be imported.
OpenTofu keeps a counter in the file, `serial`, that goes up by one with every write that changes it,
which `auto-iac-tofu-basics` shows.

**Two writers would break it.** Picture two engineers who each keep a copy of the state on their own
laptop. Both plan, both apply, and each copy now lists only its owner's changes. The next plan on either
laptop proposes to undo the other's work.

The cure has two parts: keep one copy, in a shared backend, and
let only one run use it at a time. That second part is **locking**. "If supported by your backend, OpenTofu
will lock your state for all operations that could write state." It happens without a word: "You won't
see any message that it is happening." And it is strict: "If state locking fails, OpenTofu will not
continue."

Sometimes a run crashes and leaves its lock behind. `tofu force-unlock` removes it, but OpenTofu's advice
is "Be very careful with this command": use it only "to unlock your own lock in the situation where
automatic unlocking failed". To make a mistake harder, "the `force-unlock` command requires a unique lock
ID", which OpenTofu prints when unlocking fails. Never force-unlock a lock you didn't take: someone else's
run may still be writing.

In this module the controller is the only machine that runs `tofu`, so a local file is enough. A
local file "works for one person on one machine", as `auto-iac-tofu-state` puts it, and that lab lists
what a team's backend adds: locking, history and protection.

</details>

## Which tool for which job

The two tools overlap, and OpenTofu's own comparison says it is "not mutually exclusive with other systems".
The labs split the work by one question: does the thing have a **life cycle** of its own, created and later
deleted as one object, or is it **configuration on a machine** that already exists?

| Job | Better fit | Why |
|---|---|---|
| A router's FRR configuration | Ansible | the router exists; Ansible logs in and makes the file match |
| A DNS record per router | OpenTofu | each record is created and deleted as one object, and the plan shows exactly which |
| Packages, users and services on servers | Ansible | configuration on machines that exist (`auto-ansible`) |
| Cloud networks, virtual machines, load balancers | OpenTofu | objects behind an API, created and destroyed as a set (`auto-opentofu`) |

```show
title: "One question sorts the jobs"
text: "Does the thing have a life cycle of its own, created and later deleted as one object? Or is it configuration on a machine that already exists?"
simplifies: "Four jobs from this module and the next two; real teams also weigh what they already run."
scene: {type: table}
tables:
  jobs:
    columns: [job, "own life cycle?", tool]
    rows:
      - [FRR config on r1, "no: r1 exists", "?"]
      - [DNS record for r3, "yes: added, later deleted", "?"]
      - [a service on a server, "no: the server exists", "?"]
      - [a cloud network, "yes: created as a set", "?"]
simulate:
  - caption: "r1 already exists; its configuration is a file that has to match. Ansible logs in and makes it match."
    tables: {jobs: {set: [[FRR config on r1, "no: r1 exists", Ansible]]}}
    mark: {jobs: {FRR config on r1: {tool: ok}}}
  - caption: "r3's record is created when r3 joins and deleted when it leaves. OpenTofu's state remembers that it made it, so deleting the block deletes the record."
    tables: {jobs: {set: [[DNS record for r3, "yes: added, later deleted", OpenTofu]]}}
    mark: {jobs: {DNS record for r3: {tool: ok}}}
  - caption: "Packages, users and services on servers that exist: Ansible again (auto-ansible)."
    tables: {jobs: {set: [[a service on a server, "no: the server exists", Ansible]]}}
    mark: {jobs: {a service on a server: {tool: ok}}}
  - caption: "Objects behind an API, made and destroyed together: OpenTofu (auto-opentofu). The two meet in one source of truth, next."
    tables: {jobs: {set: [[a cloud network, "yes: created as a set", OpenTofu]]}}
    mark: {jobs: {a cloud network: {tool: ok}}}
```

```quiz
question: "The team wants a firewall rule on each router, and a DNS name for every new customer link that is removed when the customer leaves. Which tool for which?"
choices:
  - text: "Ansible for the rule on the routers; OpenTofu for the names, since each one is created and later deleted"
    correct: true
    why: "The rule is configuration on machines that exist; the names have a life cycle that OpenTofu's state tracks, so removing the code removes the name."
  - text: "OpenTofu for both, because it keeps a state"
    why: "A state helps with objects that come and go; the routers' configuration is better made to match by Ansible."
  - text: "Ansible for both, because it can run any command"
    why: "It can, but deleting a name nobody lists any more needs a memory Ansible doesn't keep."
```

## One source of truth, one pipeline

Two tools with two copies of the router list will disagree one day: someone adds r4 to one and forgets the
other. The labs end with one file, `fabric.yml`, that both read: Ansible's role renders each router's
configuration from it, and OpenTofu makes one DNS record per router in it.

A **pipeline** then makes every change the same way, in three stages, each run only if the one before passed:

1. **Validate**, nothing changes: Ansible in check mode with diff, FRR's own parser on each rendered file
   (`vtysh -C`, a dry run), `tofu validate` and `tofu plan`.
2. **Apply**: the playbook, then the saved plan, the file that the validate stage's plan was written to.
3. **Verify**: read-only post-checks, such as OSPF neighbors Full (their maps of the network are
   synchronized), every loopback answering a ping, every
   name answering in DNS.

Each run writes one line to a history log: `PIPELINE_OK`, or `PIPELINE_REJECTED` and the stage that stopped
it. That log is what you read first when something goes wrong.

The idea comes from software delivery. Martin Fowler's description of a **deployment pipeline** explains why
the work is split into stages: a full check is slow, so "Early stages can find most problems yielding faster
feedback, while later stages provide slower and more through probing" ([Fowler, 2013b](https://martinfowler.com/bliki/DeploymentPipeline.html)).
The labs' order follows the same logic: parsing a rendered file touches nothing, so it runs before any
router or name server is changed, and a typo costs one rejected run instead of a broken router.

```show
title: "A change through validate, apply and verify"
text: "A change in fabric.yml, delivered by pipeline.sh; a typo is stopped before anything is touched."
simplifies: "The three routers are drawn as one; each stage is one step."
stage:
  nodes:
    you: {at: [50, 140], icon: "👤", label: you}
    ctl: {at: [250, 140], kind: server, label: "controller (pipeline.sh)"}
    rtr: {at: [500, 60], kind: router, label: "r1–r3"}
    ns1: {at: [500, 220], kind: server, label: ns1}
  links: [you-ctl, ctl-rtr, ctl-ns1]
tables:
  "reports/history.log":
    columns: [run, result]
    rows: []
simulate:
  - caption: "You set a link's OSPF cost in fabric.yml but type 1OO, with two letter Os, and start the pipeline."
    send: [{from: you, to: ctl, label: "cost: 1OO", color: "#e8590c"}]
  - caption: "Validate: the role renders a candidate on each router and FRR's parser rejects the line. Nothing was applied, and the run stops here."
    send: [{from: ctl, to: rtr, label: "vtysh -C (dry run)", color: "#c92a2a", drop: "parse error"}]
    tables: {"reports/history.log": {set: [[run 1, "PIPELINE_REJECTED stage=validate"]]}}
  - caption: "You fix the typo. Validate passes: check mode, the parser and tofu plan all agree the change is sound."
    send: [{from: you, to: ctl, label: "cost: 100", color: "#1c7ed6"}, {from: ctl, to: rtr, label: "--check --diff", color: "#1c7ed6", at: 0.7}]
  - caption: "Apply: the playbook writes the new configuration and the handler reloads FRR; OpenTofu applies its saved plan, here with nothing to do."
    send: [{from: ctl, to: rtr, label: "apply + reload", color: "#e8590c"}, {from: ctl, to: ns1, label: "saved plan", color: "#e8590c", at: 0.5}]
  - caption: "Verify: OSPF is Full on every link, every loopback answers, ns1 answers every name. The run is logged as a success."
    send: [{from: ctl, to: rtr, label: "post-checks", color: "#2b8a3e"}, {from: ctl, to: ns1, label: "dig", color: "#2b8a3e", at: 0.5}]
    tables: {"reports/history.log": {set: [[run 2, "PIPELINE_OK"]]}}
```

<details class="deeper"><summary>Going deeper: why check mode can't catch everything</summary>

Check mode asks each module what it *would* do. A module that can't predict its effect, such as
`ansible.builtin.command`, is skipped in check mode unless the task says `check_mode: false`. And no
module knows whether FRR will accept a line: the template module only compares text. That is why the labs'
validate stage adds FRR's own parser on a candidate file, and why the verify stage tests the network itself
after the apply. Each stage catches what the one before it can't see.

The documentation's rule is short: "Modules that do not support check mode report nothing and do
nothing." A preview from `--check` is therefore only as complete as the modules in the play. Two switches
on a single task change that:

- `check_mode: false` makes a task really run, even under `--check`. Use it only for tasks that look and
  never touch, because under `--check` the whole point is that nothing changes. The labs' drift check is
  such a task. `frr-reload.py --test` only compares the file with what FRR runs, so `auto-iac-idempotence`
  gives it `check_mode: false` and decides changed from its output with `changed_when:`. Without that, a
  check-mode run would never see a hand edit.
- `check_mode: true` makes a task a simulation even in a normal run.

A play can also ask whether it is in check mode at all: `ansible_check_mode` is "a boolean magic variable"
that "is set to `True` when Ansible runs in check mode", so a `when:` can skip a task that makes no sense
in a preview.

Diff mode has its own caution: "the `--diff` option can reveal sensitive information". A diff of a file
with a password in it prints the password into the log of the run. `diff: false` on that task keeps its
lines out of the output.

</details>

```quiz
question: "The validate stage passed and apply ran. Why does the pipeline still need a verify stage?"
choices:
  - text: "Validate proves the change is well formed and what it would alter; only a check of the running network proves it did what was meant, such as OSPF neighbors Full"
    correct: true
    why: "A change can be valid and still wrong; read-only post-checks from the source of truth catch that."
  - text: "Because apply sometimes skips routers"
    why: "If it did, the recap would say so; verify asks a different question."
  - text: "It doesn't: check mode already ran"
    why: "Check mode is a simulation of what would change, not proof of what the network does."
```

## Summary

- A description of the desired state says how a system should end up. A tool can compare it with what is there and do only what is missing, so it is safe to run twice; a list of steps is not.
- Ansible logs in over SSH, needs no agent on the router, and remembers nothing between runs. OpenTofu keeps a state file, its own record of the objects it manages.
- A run with nothing to do should report no changes. If a task says changed on every run, a real change and noise look the same.
- A handler runs only when a task that changed something notifies it, so a router reloads only when its file really changed.
- A plan compares the code with the state and the real objects and proposes changes without making any. With the detailed exit code, 0 means no changes, 1 an error, and 2 changes to make.
- OpenTofu finds a hand edit to an object it manages at every plan, and leaves alone an object its state doesn't list until you import it. Ansible finds a hand edit only where a task compares.
- Configuration on a machine that already exists fits Ansible. An object with a life cycle of its own, created and deleted as a whole, fits OpenTofu.
- One file that both tools read keeps them from disagreeing, and a pipeline makes every change in three stages: validate, apply, verify.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Desired state | a description of how a system should end up, not of the steps to get there | Concepts for this lesson |
| Idempotent | safe to repeat: doing it many times gives the same result as doing it once | Concepts for this lesson |
| Convergence | each run moves the machine toward the described state, and another run never makes things worse | Describing, not typing |
| Inventory | Ansible's list of managed nodes, in groups, with variables per group and per host | Concepts for this lesson |
| Playbook | a YAML file of plays; each play runs a list of tasks on a group of hosts | Concepts for this lesson |
| Handler | a task that runs only when another task asks for it, because that task changed something | Idempotent: the second run changes nothing |
| Check mode | a simulated run that reports what would change and changes nothing | How Ansible does it |
| Provider | OpenTofu's plug-in for one kind of system, such as DNS | Concepts for this lesson |
| Plan | OpenTofu's proposal of what to create, change and delete to match the code | How OpenTofu does it |
| State | OpenTofu's record of which real objects belong to which resource blocks | Drift, import, and what each tool remembers |
| Drift | the difference between what the code says and what the system really runs | Drift, import, and what each tool remembers |
| Import | adopting an existing object, so that OpenTofu manages it | Drift, import, and what each tool remembers |

## Check your understanding

1. A run's recap says `r3 : ok=0 changed=0 unreachable=1 failed=0`. What happened on r3, and what are the
   two values Ansible uses to log in?

   <details class="deeper"><summary>Answer</summary>

   Ansible couldn't log in, so no task ran on r3. It logs in to `ansible_host` (or the inventory name) as
   `ansible_user`; `ansible-inventory --host r3` shows what r3 ends up with, and `-vvv` shows the SSH
   connection Ansible really opened.

   </details>

2. Why does the template task report ok on the second run, and why does that keep FRR from reloading?

   <details class="deeper"><summary>Answer</summary>

   The module compares the rendered text with the file on the router and writes nothing when they match.
   A task that reports ok notifies no handler, so the reload doesn't run.

   </details>

3. `tofu plan -detailed-exitcode` exits with 2. Is that an error?

   <details class="deeper"><summary>Answer</summary>

   No: 2 means the plan succeeded and found changes to make. 0 is no changes, 1 is an error.

   </details>

4. OpenTofu's plan says it would add a record that already exists on the name server. What does that tell
   you about the state, and what is the fix that keeps the record?

   <details class="deeper"><summary>Answer</summary>

   The state doesn't list the record: someone made it outside OpenTofu. Import it (`tofu import` or an
   `import` block) so OpenTofu adopts it instead of creating it.

   </details>

5. In the labs, router configuration goes to Ansible and DNS records to OpenTofu. What is the one question
   behind that split?

   <details class="deeper"><summary>Answer</summary>

   Whether the thing is an object with a life cycle of its own, created and deleted as a whole (OpenTofu),
   or configuration on a machine that already exists (Ansible).

   </details>

## Where you'll see this

- `auto-iac-inventory`: the inventory, ad-hoc commands and facts.
- `auto-iac-templates`: variables and one Jinja2 template for every router.
- `auto-iac-idempotence`: ok and changed, check mode and diff, handlers, and drift.
- `auto-iac-roles`: `fabric.yml` and a role.
- `auto-iac-tofu-basics` and `auto-iac-tofu-state`: providers, plan, apply, state, import and drift.
- `auto-iac-pipeline`: validate, apply and verify.
- `auto-iac-troubleshooting`: three tickets from the week a new router joined the fabric.
- `ans-primer` and `tofu-primer`: each tool in depth, starting where this module stops.

## Reference

- Mark Burgess, ["Cfengine: some facts"](https://www.usenix.org/event/config10/burgess.pdf), USENIX Configuration Management Summit 2010 (slides): 1993 at Oslo University, "document desired state, rather than change algorithms"; convergence formalized 1999–2002, "more than idempotence"; run many times, "system never gets worse"; originally addressed heterogeneity and consistency; an estimated million-plus machines (Introduction; describing, not typing).
- Red Hat, ["Red Hat to Acquire IT Automation and DevOps Leader Ansible"](https://www.redhat.com/en/about/press-releases/red-hat-acquire-it-automation-and-devops-leader-ansible), press release, October 16, 2015: "Ansible's simple and agentless approach"; "a growing number of Fortune 100 companies" (Introduction).
- Mitchell Hashimoto, ["Terraform"](https://www.hashicorp.com/en/blog/terraform-announcement), HashiCorp blog, July 28, 2014: the launch announcement; execution plans, inferred dependencies, parallel creation (Introduction; how OpenTofu does it).
- [OpenTofu: Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/), again: tags tried first, "not all resources support tags" (drift and import).
- [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html#section-3.2.1), §3.2.1: the resource record's fields (drift and import).
- Martin Fowler, ["Continuous Delivery"](https://martinfowler.com/bliki/ContinuousDelivery.html), martinfowler.com, May 30, 2013: Humble and Farley's book "the foundation book" (Introduction).
- Martin Fowler, ["Deployment Pipeline"](https://martinfowler.com/bliki/DeploymentPipeline.html), martinfowler.com, May 30, 2013: stages; "Early stages can find most problems"; help from Jez Humble (Introduction; one pipeline).
- USENIX, ["Interview with CFEngine founder and CTO Mark Burgess"](https://www.usenix.org/blog/interview-cfengine-founder-and-cto-mark-burgess), 2012: Burgess wrote the first version of CFEngine in 1993 (Introduction).
- [Ansible glossary](https://docs.ansible.com/ansible/latest/reference_appendices/glossary.html): idempotency, "the result of performing it once is exactly the same as the result of performing it repeatedly" (Concepts; idempotent).
- [Ansible playbooks](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_intro.html): tasks in order; modules check the desired state first (describing, not typing).
- [Handlers: running operations on change](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_handlers.html): "Handlers are tasks that only run when notified."; run "after all the tasks in a particular play have been completed" (idempotent).
- [How to build your inventory](https://docs.ansible.com/ansible/latest/inventory_guide/intro_inventory.html): `ansible_host` and `ansible_user` (how Ansible does it).
- [ansible.builtin.template](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/template_module.html): "Templates are processed by the Jinja2 templating language."; `ansible_managed` (how Ansible does it).
- [Validating tasks: check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html): "Check mode is just a simulation."; "before-and-after comparisons" (how Ansible does it; going deeper).
- [OpenTofu: What is OpenTofu?](https://opentofu.org/docs/intro/): configuration files "describe the end state of your infrastructure" (describing, not typing); resources on cloud platforms and other services through their APIs, "compute, storage, and networking resources" and DNS entries (Introduction).
- [OpenTofu: tofu plan](https://opentofu.org/docs/cli/commands/plan/): compares the configuration with the prior state and proposes changes; `-detailed-exitcode` codes 0, 1 and 2 (how OpenTofu does it).
- [OpenTofu: Import](https://opentofu.org/docs/cli/import/): "bring existing resources under OpenTofu management" (drift and import).
- [OpenTofu: Purpose of OpenTofu State](https://opentofu.org/docs/language/state/purpose/): "map OpenTofu config to the real world" (drift and import).
- [OpenTofu vs. Alternatives](https://opentofu.org/docs/intro/vs/): "not mutually exclusive with other systems" (which tool for which job).
- [Ansible: Network platform options](https://docs.ansible.com/ansible/latest/network/user_guide/platform_index.html): network platforms from many vendors, among them Arista EOS, Cisco IOS and IOS XR, and Junos OS (Introduction).
- [RFC 2136, Dynamic Updates in the Domain Name System (DNS UPDATE)](https://www.rfc-editor.org/rfc/rfc2136.html): adding and deleting records in a zone (how OpenTofu does it).
- [RFC 9499, DNS Terminology](https://www.rfc-editor.org/rfc/rfc9499.html#section-5), §5: RR and RRset (how OpenTofu does it).
- [RFC 8945, Secret Key Transaction Authentication for DNS (TSIG)](https://www.rfc-editor.org/rfc/rfc8945.html): a shared secret between the two parties (how OpenTofu does it).
- HashiCorp, ["HashiCorp adopts Business Source License"](https://www.hashicorp.com/en/blog/hashicorp-adopts-business-source-license), August 10, 2023: from the Mozilla Public License v2.0 to the Business Source License v1.1 "on all future releases" (going deeper: why a fork).
- Linux Foundation, ["Linux Foundation Launches OpenTofu"](https://www.linuxfoundation.org/press/announcing-opentofu), September 20, 2023: formerly OpenTF, "an open and community-driven response to Terraform's recently announced license change" (going deeper: why a fork).
- Linux Foundation, ["OpenTofu Announces General Availability"](https://www.linuxfoundation.org/press/opentofu-announces-general-availability), January 10, 2024: OpenTofu 1.6 (going deeper: why a fork).
- [OpenTofu FAQ](https://opentofu.org/faq/): founding companies; state files "up to those created with Terraform versions 1.5.x"; current Terraform providers through a separate registry (going deeper: why a fork). [opentofu/opentofu on GitHub](https://github.com/opentofu/opentofu): Mozilla Public License v2.0.
- [CFEngine overview](https://docs.cfengine.com/docs/lts/overview/): `cf-agent`, `cf-serverd`, `cf-execd` "similar to cron"; hosts "continuously pull in the latest policy files"; "It is not possible to send (push) new information to CFEngine from outside." (going deeper: push and pull).
- [Introduction to Ansible](https://docs.ansible.com/ansible/latest/getting_started/introduction.html): SSH with existing credentials; "Low maintenance overhead by avoiding the installation of additional software" (going deeper: push and pull).
- [Ansible network: how network automation is different](https://docs.ansible.com/ansible/latest/network/getting_started/network_differences.html): network modules "executed on the Ansible control node"; `ansible_connection` values `network_cli`, `netconf`, `httpapi` (going deeper: push and pull).
- [Ansible module architecture and program flow](https://docs.ansible.com/ansible/latest/dev_guide/developing_program_flow_modules.html): AnsiballZ zipfile, Base64 wrapper, random temp directory, JSON on stdout, cleanup; "Action plugins always execute on the control node." (going deeper: one task).
- [Controlling playbook execution: strategies and more](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_strategies.html): linear strategy, "using 5 forks", `serial`, the free strategy (going deeper: one task).
- [Error handling in playbooks](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_error_handling.html): a failed task stops that host; notified handlers do not run on it; `force_handlers`, `any_errors_fatal`, `max_fail_percentage` "must be exceeded, not equaled" (going deeper: one task; handlers).
- [Handlers: running operations on change](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_handlers.html), again: "only once regardless of how many tasks notify it"; definition order; `meta: flush_handlers` (going deeper: handlers).
- [ansible.builtin.template](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/template_module.html), again: `src` "on the Ansible controller", `dest` "on the remote machine" (going deeper: one task).
- [Validating tasks: check mode and diff mode](https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html), again: "Modules that do not support check mode report nothing and do nothing."; `check_mode: true`/`false`; `ansible_check_mode`; `--diff` "can reveal sensitive information", `diff: false` (going deeper: check mode).
- [OpenTofu language](https://opentofu.org/docs/language/): declarative; block and file order "generally not significant"; order from relationships only (going deeper: a graph).
- [OpenTofu: Resource graph](https://opentofu.org/docs/internals/graph/): references and `depends_on` make edges; parallel walk; "up to 10 nodes" by default, `-parallelism` (going deeper: a graph).
- [OpenTofu: tofu plan](https://opentofu.org/docs/cli/commands/plan/), again: the refresh, `-refresh=false`, `-refresh-only`, `-out`, `-no-color`, `-input=false`, the saved plan's contents, parallelism default 10 (going deeper: refresh and saved plans).
- [OpenTofu: tofu apply](https://opentofu.org/docs/cli/commands/apply/): automatic plan mode prompts; a saved plan runs without a prompt, "passing the plan file as the approval"; `-input=false`; `-auto-approve` (going deeper: refresh and saved plans).
- [OpenTofu: Sensitive data in state](https://opentofu.org/docs/language/state/sensitive-data/): local state "stored in plain-text JSON files" with "all resource attributes"; remote state "only ever held in memory" (going deeper: the state).
- [OpenTofu: State locking](https://opentofu.org/docs/language/state/locking/): locks "for all operations that could write state"; "will not continue" if locking fails; `force-unlock` and its lock ID (going deeper: the state).
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html), again: §2 the four sections, §2.4 the five prerequisites, the abstract's "UPDATE is atomic", §3.6 the serial increment (going deeper: DNS UPDATE).
- [RFC 8945](https://www.rfc-editor.org/rfc/rfc8945.html), again: §1.1 authentication and integrity, §4.2 Time Signed and Fudge, §6 HMAC-SHA256 recommended and HMAC-SHA1 to be replaced, §5.2.3 and §5.4.3 BADTIME and clocks, §10 the fudge of 300 seconds (going deeper: DNS UPDATE).
- [RFC 2104, HMAC: Keyed-Hashing for Message Authentication](https://www.rfc-editor.org/rfc/rfc2104.html) (going deeper: DNS UPDATE).
- [RFC 1035, Domain Names: Implementation and Specification](https://www.rfc-editor.org/rfc/rfc1035.html): SOA "marks the start of a zone of authority"; §3.3.13 SERIAL, "the unsigned 32 bit version number of the original copy of the zone" (going deeper: DNS UPDATE).
- The `auto-iac` series in this repository: `auto-iac-roles`' two tasks that notify `reload frr`, `auto-iac-idempotence`'s drift check with `check_mode: false` and `changed_when:`, `auto-iac-pipeline`'s `pipeline.sh` plan and apply lines and its `locals` block, `auto-iac-tofu-basics`' zone serial of 4 and the state's `serial`, `auto-iac-tofu-state`'s backends fold (going deeper folds).
- FRR `vtysh --help` in `pyite/frr`: `-C, --dryrun  Check configuration for validity and exit` (one pipeline).
- Measured for this lesson in `auto-iac-troubleshooting` (ansible-core 2.17, OpenTofu 1.7, Dec 20 2026): the recap lines shown, and a plan for r3's record of 1 to add.
